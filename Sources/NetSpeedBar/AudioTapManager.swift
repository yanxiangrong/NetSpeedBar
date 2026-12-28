import Foundation
import CoreAudio

/// 管理 Core Audio Process Tap 与 HAL Aggregate Audio Device 的音频捕获
/// 支持 macOS 14.2+ 原生无驱动捕获系统播放声音（stereo global process tap）
final class AudioTapManager: @unchecked Sendable {

    static var isSupported: Bool {
        if #available(macOS 14.2, *) {
            return true
        }
        return false
    }

    let ringBuffer: AudioRingBuffer
    private(set) var isRunning: Bool = false
    private(set) var isPaused: Bool = false
    private(set) var sampleRate: Double = 48000.0
    var onSampleRateChange: ((Double) -> Void)?
    /// 静音暂停后检测到其他应用重新开始音频输出时回调（主线程）
    var onOutputActivityDetected: (() -> Void)?
    /// 静音暂停后发现仍有应用占用输出设备（如静音通话）并已自动恢复捕获时回调（主线程）
    var onSilencePauseAborted: (() -> Void)?
    fileprivate var channelCount: UInt32 = 2
    fileprivate let monoBuffer: UnsafeMutablePointer<Float>
    fileprivate let monoCapacity: Int = 8192

    private let workQueue = DispatchQueue(label: "com.netspeedbar.audiotap", qos: .utility)
    private var restartWorkItem: DispatchWorkItem?
    private var desiredRunning: Bool = false
    private var monitoringOutputActivity: Bool = false
    private var pauseGeneration: UInt64 = 0

    private var tapID: AudioObjectID = AudioObjectID(kAudioObjectUnknown)
    private var aggregateDeviceID: AudioObjectID = AudioObjectID(kAudioObjectUnknown)
    private var ioProcID: AudioDeviceIOProcID?

    private var defaultDeviceListener: AudioObjectPropertyListenerBlock?
    private var runningSomewhereListener: AudioObjectPropertyListenerBlock?
    private var monitoredOutputDeviceID: AudioObjectID = AudioObjectID(kAudioObjectUnknown)

    init(ringBuffer: AudioRingBuffer) {
        self.ringBuffer = ringBuffer
        self.monoBuffer = .allocate(capacity: 8192)
        self.monoBuffer.initialize(repeating: 0, count: 8192)
    }

    deinit {
        workQueue.sync {
            restartWorkItem?.cancel()
            restartWorkItem = nil
            unregisterRunningSomewhereListenerOnQueue()
            unregisterDeviceChangeListenerOnQueue()
            cleanupHardwareOnQueue()
        }
        monoBuffer.deinitialize(count: monoCapacity)
        monoBuffer.deallocate()
    }

    /// 启动系统音频捕获（在后台队列执行 CoreAudio IPC，避免蓝牙设备切换时阻塞主线程）
    func start() {
        guard #available(macOS 14.2, *) else { return }

        Self.checkAndRequestPermissionIfNeeded { [weak self] granted in
            if granted {
                self?.restart()
            }
        }

        workQueue.async { [weak self] in
            guard let self else { return }
            self.pauseGeneration &+= 1
            self.desiredRunning = true
            self.isPaused = false
            self.monitoringOutputActivity = false
            self.unregisterRunningSomewhereListenerOnQueue()
            self.registerDeviceChangeListenerOnQueue()
            guard !self.isRunning else { return }
            _ = self.startOnQueue()
        }
    }

    /// 暂停系统音频捕获并释放聚合设备与 PreventUserIdleSystemSleep 断言。
    /// - Parameter monitorOutputActivity: true 表示因长时间静音暂停，会在 0.5s 后检测输出设备是否空闲，
    ///   空闲时仅监听 kAudioDevicePropertyDeviceIsRunningSomewhere（零休眠断言），有声音再自动唤醒。
    func pause(monitorOutputActivity: Bool) {
        workQueue.async { [weak self] in
            guard let self, self.desiredRunning else { return }
            self.pauseGeneration &+= 1
            let gen = self.pauseGeneration
            self.restartWorkItem?.cancel()
            self.restartWorkItem = nil
            self.unregisterRunningSomewhereListenerOnQueue()
            self.isPaused = true
            self.monitoringOutputActivity = false
            self.isRunning = false
            self.cleanupHardwareOnQueue()
            self.ringBuffer.reset()

            guard monitorOutputActivity else { return }

            // 等待 CoreAudio 完成聚合设备卸载，否则自身设备会让 DeviceIsRunningSomewhere 仍为 1
            self.workQueue.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                guard let self,
                      self.pauseGeneration == gen,
                      self.isPaused,
                      self.desiredRunning else { return }
                if Self.isDefaultOutputDeviceRunningSomewhere() {
                    // 仍有应用占用音频输出（例如静音会议），立即恢复避免漏掉取消静音
                    self.isPaused = false
                    self.monitoringOutputActivity = false
                    if #available(macOS 14.2, *) {
                        _ = self.startOnQueue()
                    }
                    let cb = self.onSilencePauseAborted
                    DispatchQueue.main.async { cb?() }
                } else {
                    self.monitoringOutputActivity = true
                    self.registerRunningSomewhereListenerOnQueue()
                }
            }
        }
    }

    /// 从暂停状态恢复系统音频捕获
    func resume() {
        guard #available(macOS 14.2, *) else { return }
        workQueue.async { [weak self] in
            guard let self, self.desiredRunning else { return }
            self.pauseGeneration &+= 1
            self.isPaused = false
            self.monitoringOutputActivity = false
            self.unregisterRunningSomewhereListenerOnQueue()
            self.registerDeviceChangeListenerOnQueue()
            guard !self.isRunning else { return }
            _ = self.startOnQueue()
        }
    }

    /// 停止系统音频捕获并销毁聚合设备及 Tap（后台队列异步执行）
    func stop() {
        workQueue.async { [weak self] in
            guard let self else { return }
            self.pauseGeneration &+= 1
            self.desiredRunning = false
            self.isPaused = false
            self.monitoringOutputActivity = false
            self.restartWorkItem?.cancel()
            self.restartWorkItem = nil
            self.unregisterRunningSomewhereListenerOnQueue()
            self.unregisterDeviceChangeListenerOnQueue()
            guard self.isRunning || self.tapID != AudioObjectID(kAudioObjectUnknown) else { return }
            self.isRunning = false
            self.cleanupHardwareOnQueue()
            self.ringBuffer.reset()
        }
    }

    /// 重启捕获（在默认音频输出设备切换后防抖并异步执行，防止蓝牙握手阻塞 UI）
    func restart() {
        workQueue.async { [weak self] in
            guard let self, self.desiredRunning else { return }
            if self.isPaused {
                if self.monitoringOutputActivity {
                    self.registerRunningSomewhereListenerOnQueue()
                    if Self.isDefaultOutputDeviceRunningSomewhere() {
                        self.handleOutputActivityOnQueue()
                    }
                }
                return
            }
            self.restartWorkItem?.cancel()
            let item = DispatchWorkItem { [weak self] in
                guard let self, self.desiredRunning, !self.isPaused else { return }
                guard #available(macOS 14.2, *) else { return }
                self.isRunning = false
                self.cleanupHardwareOnQueue()
                self.ringBuffer.reset()
                _ = self.startOnQueue()
            }
            self.restartWorkItem = item
            // 蓝牙耳机连接瞬间 CoreAudio 会连续触发多次设备变更且正在建立 A2DP 通道，
            // 延迟 350ms 合并重建请求，避开蓝牙握手锁争用高峰
            self.workQueue.asyncAfter(deadline: .now() + 0.35, execute: item)
        }
    }

    @available(macOS 14.2, *)
    private func startOnQueue() -> Bool {
        // 1. 创建全局系统音频 Tap（排除本进程音频）
        let tapDesc = CATapDescription(stereoGlobalTapButExcludeProcesses: [])
        tapDesc.uuid = UUID()
        tapDesc.isPrivate = true
        tapDesc.muteBehavior = .unmuted

        var createdTapID = AudioObjectID(kAudioObjectUnknown)
        var status = AudioHardwareCreateProcessTap(tapDesc, &createdTapID)
        guard status == noErr, createdTapID != AudioObjectID(kAudioObjectUnknown) else {
            return false
        }
        self.tapID = createdTapID

        // 2. 获取 Tap 的 UID
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioTapPropertyUID,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var tapUID: Unmanaged<CFString>?
        var propSize = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        status = AudioObjectGetPropertyData(createdTapID, &addr, 0, nil, &propSize, &tapUID)
        let uidString = (tapUID?.takeRetainedValue() as String?) ?? tapDesc.uuid.uuidString

        // 3. 获取系统当前默认输出设备 UID，用于作为主子设备提供时钟同步
        let outputUID = Self.defaultOutputDeviceUID()
        let aggregateUID = "NetSpeedBar.AudioTap." + UUID().uuidString

        var aggregateDesc: [String: Any] = [
            kAudioAggregateDeviceNameKey: "NetSpeedBarAudioTap",
            kAudioAggregateDeviceUIDKey: aggregateUID,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceTapListKey: [
                [
                    kAudioSubTapDriftCompensationKey: true,
                    kAudioSubTapUIDKey: uidString
                ]
            ]
        ]

        if !outputUID.isEmpty {
            aggregateDesc[kAudioAggregateDeviceMainSubDeviceKey] = outputUID
            aggregateDesc[kAudioAggregateDeviceSubDeviceListKey] = [
                [
                    kAudioSubDeviceUIDKey: outputUID
                ]
            ]
        }

        var createdAggregateID = AudioObjectID(kAudioObjectUnknown)
        status = AudioHardwareCreateAggregateDevice(aggregateDesc as CFDictionary, &createdAggregateID)
        guard status == noErr, createdAggregateID != AudioObjectID(kAudioObjectUnknown) else {
            AudioHardwareDestroyProcessTap(createdTapID)
            self.tapID = AudioObjectID(kAudioObjectUnknown)
            return false
        }
        self.aggregateDeviceID = createdAggregateID

        // 4. 查询流格式（采样率、通道数）
        var formatAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreamFormat,
            mScope: kAudioObjectPropertyScopeInput,
            mElement: kAudioObjectPropertyElementMain
        )
        var asbd = AudioStreamBasicDescription()
        var asbdSize = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        if AudioObjectGetPropertyData(createdAggregateID, &formatAddr, 0, nil, &asbdSize, &asbd) == noErr {
            if asbd.mSampleRate > 0 {
                self.sampleRate = asbd.mSampleRate
                let newRate = asbd.mSampleRate
                let cb = self.onSampleRateChange
                DispatchQueue.main.async {
                    cb?(newRate)
                }
            }
            if asbd.mChannelsPerFrame > 0 { self.channelCount = asbd.mChannelsPerFrame }
        }

        // 5. 注册 IO 回调
        let clientData = Unmanaged.passUnretained(self).toOpaque()
        var proc: AudioDeviceIOProcID?
        status = AudioDeviceCreateIOProcID(createdAggregateID, audioTapIOProc, clientData, &proc)
        guard status == noErr, let validProc = proc else {
            cleanupHardwareOnQueue()
            return false
        }
        self.ioProcID = validProc

        // 6. 启动音频设备
        status = AudioDeviceStart(createdAggregateID, validProc)
        guard status == noErr else {
            cleanupHardwareOnQueue()
            return false
        }

        self.isRunning = true
        return true
    }

    private func cleanupHardwareOnQueue() {
        if let proc = ioProcID, aggregateDeviceID != AudioObjectID(kAudioObjectUnknown) {
            AudioDeviceStop(aggregateDeviceID, proc)
            AudioDeviceDestroyIOProcID(aggregateDeviceID, proc)
            ioProcID = nil
        }
        if aggregateDeviceID != AudioObjectID(kAudioObjectUnknown) {
            AudioHardwareDestroyAggregateDevice(aggregateDeviceID)
            aggregateDeviceID = AudioObjectID(kAudioObjectUnknown)
        }
        if #available(macOS 14.2, *), tapID != AudioObjectID(kAudioObjectUnknown) {
            AudioHardwareDestroyProcessTap(tapID)
            tapID = AudioObjectID(kAudioObjectUnknown)
        }
    }

    private func registerDeviceChangeListenerOnQueue() {
        guard defaultDeviceListener == nil else { return }
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            self?.restart()
        }
        defaultDeviceListener = block
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &addr, workQueue, block)
    }

    private func unregisterDeviceChangeListenerOnQueue() {
        if let block = defaultDeviceListener {
            var addr = AudioObjectPropertyAddress(
                mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &addr, workQueue, block)
            defaultDeviceListener = nil
        }
    }

    private func registerRunningSomewhereListenerOnQueue() {
        unregisterRunningSomewhereListenerOnQueue()
        let devID = Self.defaultOutputDeviceID()
        guard devID != AudioObjectID(kAudioObjectUnknown), devID != 0 else { return }
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyDeviceIsRunningSomewhere,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            guard let self, self.isPaused, self.monitoringOutputActivity else { return }
            if Self.isDefaultOutputDeviceRunningSomewhere() {
                self.handleOutputActivityOnQueue()
            }
        }
        monitoredOutputDeviceID = devID
        runningSomewhereListener = block
        AudioObjectAddPropertyListenerBlock(devID, &addr, workQueue, block)
    }

    private func unregisterRunningSomewhereListenerOnQueue() {
        if let block = runningSomewhereListener, monitoredOutputDeviceID != AudioObjectID(kAudioObjectUnknown) {
            var addr = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyDeviceIsRunningSomewhere,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            AudioObjectRemovePropertyListenerBlock(monitoredOutputDeviceID, &addr, workQueue, block)
        }
        runningSomewhereListener = nil
        monitoredOutputDeviceID = AudioObjectID(kAudioObjectUnknown)
    }

    private func handleOutputActivityOnQueue() {
        guard desiredRunning, isPaused, monitoringOutputActivity else { return }
        pauseGeneration &+= 1
        isPaused = false
        monitoringOutputActivity = false
        unregisterRunningSomewhereListenerOnQueue()
        if #available(macOS 14.2, *), !isRunning {
            _ = startOnQueue()
        }
        let cb = onOutputActivityDetected
        DispatchQueue.main.async { cb?() }
    }

    private static func defaultOutputDeviceID() -> AudioDeviceID {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var defID = AudioDeviceID(0)
        var defSize = UInt32(MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &defSize, &defID) == noErr else {
            return AudioObjectID(kAudioObjectUnknown)
        }
        return defID
    }

    private static func isDefaultOutputDeviceRunningSomewhere() -> Bool {
        let defID = defaultOutputDeviceID()
        guard defID != AudioObjectID(kAudioObjectUnknown), defID != 0 else { return false }
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyDeviceIsRunningSomewhere,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var running: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectGetPropertyData(defID, &addr, 0, nil, &size, &running) == noErr else {
            return false
        }
        return running != 0
    }

    private static func defaultOutputDeviceUID() -> String {
        let defID = defaultOutputDeviceID()
        guard defID != AudioObjectID(kAudioObjectUnknown), defID != 0 else { return "" }
        var uidAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyDeviceUID,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var uidCF: Unmanaged<CFString>?
        var s = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(defID, &uidAddr, 0, nil, &s, &uidCF) == noErr else {
            return ""
        }
        return (uidCF?.takeRetainedValue() as String?) ?? ""
    }

    private static var hasRequestedPermission = false
    private static func checkAndRequestPermissionIfNeeded(completion: @escaping (Bool) -> Void) {
        guard !hasRequestedPermission else { return }
        hasRequestedPermission = true

        guard let handle = dlopen("/System/Library/PrivateFrameworks/TCC.framework/Versions/A/TCC", RTLD_NOW) else {
            completion(true)
            return
        }
        typealias PreflightFunc = @convention(c) (CFString, CFDictionary?) -> Int
        typealias RequestFunc = @convention(c) (CFString, CFDictionary?, @escaping (Bool) -> Void) -> Void

        let preflightSym = dlsym(handle, "TCCAccessPreflight")
        let requestSym = dlsym(handle, "TCCAccessRequest")

        guard let preflightSym, let requestSym else {
            completion(true)
            return
        }

        let preflight = unsafeBitCast(preflightSym, to: PreflightFunc.self)
        let request = unsafeBitCast(requestSym, to: RequestFunc.self)

        let status = preflight("kTCCServiceAudioCapture" as CFString, nil)
        if status == 0 {
            completion(true)
        } else {
            request("kTCCServiceAudioCapture" as CFString, nil) { granted in
                completion(granted)
            }
        }
    }
}

// MARK: - CoreAudio Realtime IOProc (No malloc / No lock contention / No UI calls)

private func audioTapIOProc(
    inDevice: AudioObjectID,
    inNow: UnsafePointer<AudioTimeStamp>,
    inInputData: UnsafePointer<AudioBufferList>,
    inInputTime: UnsafePointer<AudioTimeStamp>,
    outOutputData: UnsafeMutablePointer<AudioBufferList>,
    inOutputTime: UnsafePointer<AudioTimeStamp>,
    inClientData: UnsafeMutableRawPointer?
) -> OSStatus {
    guard let clientData = inClientData else { return noErr }
    let manager = Unmanaged<AudioTapManager>.fromOpaque(clientData).takeUnretainedValue()

    let bufferList = inInputData.pointee
    let numBuffers = bufferList.mNumberBuffers
    guard numBuffers > 0 else { return noErr }

    if numBuffers == 1 {
        // 单个缓冲区（立体声交织或者单声道）
        let buf = bufferList.mBuffers
        guard let data = buf.mData else { return noErr }
        let floats = data.assumingMemoryBound(to: Float.self)
        let channels = Int(manager.channelCount)

        if channels >= 2 {
            let totalFloats = Int(buf.mDataByteSize) / MemoryLayout<Float>.size
            let frames = totalFloats / channels
            let count = min(frames, manager.monoCapacity)
            let mono = manager.monoBuffer
            for i in 0..<count {
                mono[i] = (floats[i * channels] + floats[i * channels + 1]) * 0.5
            }
            manager.ringBuffer.write(mono, count: count)
        } else {
            let frames = Int(buf.mDataByteSize) / MemoryLayout<Float>.size
            let count = min(frames, manager.monoCapacity)
            manager.ringBuffer.write(floats, count: count)
        }
    } else {
        // 多个缓冲区（左右声道分离）
        withUnsafePointer(to: bufferList.mBuffers) { buffersPtr in
            let buf0 = buffersPtr[0]
            let buf1 = buffersPtr[1]
            guard let data0 = buf0.mData, let data1 = buf1.mData else { return }
            let ptr0 = data0.assumingMemoryBound(to: Float.self)
            let ptr1 = data1.assumingMemoryBound(to: Float.self)
            let frames = Int(buf0.mDataByteSize) / MemoryLayout<Float>.size
            let count = min(frames, manager.monoCapacity)
            let mono = manager.monoBuffer
            for i in 0..<count {
                mono[i] = (ptr0[i] + ptr1[i]) * 0.5
            }
            manager.ringBuffer.write(mono, count: count)
        }
    }

    return noErr
}
