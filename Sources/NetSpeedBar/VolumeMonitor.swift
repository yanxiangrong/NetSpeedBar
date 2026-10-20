import Foundation
import CoreAudio
import AudioToolbox

enum OutputDeviceKind {
    case builtInSpeaker, headphones, bluetooth, usb, hdmi, displayPort, airplay, other
}

struct VolumeSample {
    let timestamp: CFAbsoluteTime
    let isPresent: Bool
    let deviceID: AudioDeviceID
    let kind: OutputDeviceKind
    let deviceName: String
    let volume: Double        // 0.0...1.0
    let isMuted: Bool
    let sampleRate: Double
    var volumePercent: Int { Int((volume * 100).rounded()) }
    var effectivelyMuted: Bool { isMuted || volume <= 0.0001 }
}

struct OutputDevice {
    let id: AudioDeviceID
    let name: String
    let kind: OutputDeviceKind
}

enum VolumeMonitor {

    // MARK: - Property address helpers

    private static func address(_ selector: AudioObjectPropertySelector,
                                _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal,
                                _ element: AudioObjectPropertyElement = kAudioObjectPropertyElementMain) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: element)
    }

    static var defaultOutputDevice: AudioDeviceID {
        var addr = address(kAudioHardwarePropertyDefaultOutputDevice)
        var dev = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &dev)
        return dev
    }

    static var hasOutputDevice: Bool {
        defaultOutputDevice != AudioDeviceID(kAudioObjectUnknown)
    }

    // MARK: - Read

    static func snapshot() -> VolumeSample? {
        let dev = defaultOutputDevice
        guard dev != AudioDeviceID(kAudioObjectUnknown) else { return nil }

        let (kind, name) = deviceKindAndName(dev)
        let volume = readVolume(dev)
        let muted = readMute(dev)
        let rate = readSampleRate(dev)

        return VolumeSample(
            timestamp: CFAbsoluteTimeGetCurrent(),
            isPresent: true,
            deviceID: dev,
            kind: kind,
            deviceName: name,
            volume: volume,
            isMuted: muted,
            sampleRate: rate
        )
    }

    static func readVolume(_ dev: AudioDeviceID) -> Double {
        // 主通道
        var addr = address(kAudioDevicePropertyVolumeScalar, kAudioObjectPropertyScopeOutput, kAudioObjectPropertyElementMain)
        if AudioObjectHasProperty(dev, &addr) {
            var vol = Float32(0)
            var size = UInt32(MemoryLayout<Float32>.size)
            if AudioObjectGetPropertyData(dev, &addr, 0, nil, &size, &vol) == noErr {
                return Double(vol)
            }
        }
        // 回退到 L/R 通道均值
        var total: Float32 = 0
        var count: Float32 = 0
        for ch in [UInt32(1), UInt32(2)] {
            var a = address(kAudioDevicePropertyVolumeScalar, kAudioObjectPropertyScopeOutput, ch)
            if AudioObjectHasProperty(dev, &a) {
                var vol = Float32(0)
                var size = UInt32(MemoryLayout<Float32>.size)
                if AudioObjectGetPropertyData(dev, &a, 0, nil, &size, &vol) == noErr {
                    total += vol; count += 1
                }
            }
        }
        return count > 0 ? Double(total / count) : 0
    }

    static func readMute(_ dev: AudioDeviceID) -> Bool {
        var addr = address(kAudioDevicePropertyMute, kAudioObjectPropertyScopeOutput, kAudioObjectPropertyElementMain)
        guard AudioObjectHasProperty(dev, &addr) else { return false }
        var muted = UInt32(0)
        var size = UInt32(MemoryLayout<UInt32>.size)
        AudioObjectGetPropertyData(dev, &addr, 0, nil, &size, &muted)
        return muted != 0
    }

    static func readSampleRate(_ dev: AudioDeviceID) -> Double {
        var addr = address(kAudioDevicePropertyNominalSampleRate, kAudioObjectPropertyScopeGlobal)
        var rate = Float64(0)
        var size = UInt32(MemoryLayout<Float64>.size)
        AudioObjectGetPropertyData(dev, &addr, 0, nil, &size, &rate)
        return rate
    }

    static func isVolumeSettable(_ dev: AudioDeviceID) -> Bool {
        var addr = address(kAudioDevicePropertyVolumeScalar, kAudioObjectPropertyScopeOutput, kAudioObjectPropertyElementMain)
        var settable = DarwinBoolean(false)
        if AudioObjectHasProperty(dev, &addr), AudioObjectIsPropertySettable(dev, &addr, &settable) == noErr {
            return settable.boolValue
        }
        // 检查通道
        for ch in [UInt32(1), UInt32(2)] {
            var a = address(kAudioDevicePropertyVolumeScalar, kAudioObjectPropertyScopeOutput, ch)
            if AudioObjectHasProperty(dev, &a), AudioObjectIsPropertySettable(dev, &a, &settable) == noErr, settable.boolValue {
                return true
            }
        }
        return false
    }

    // MARK: - Device type / name

    static func deviceKindAndName(_ dev: AudioDeviceID) -> (OutputDeviceKind, String) {
        let name = deviceName(dev)

        var addr = address(kAudioDevicePropertyTransportType, kAudioObjectPropertyScopeGlobal)
        var transport = UInt32(0)
        var size = UInt32(MemoryLayout<UInt32>.size)
        AudioObjectGetPropertyData(dev, &addr, 0, nil, &size, &transport)

        var kind: OutputDeviceKind
        switch transport {
        case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE:
            kind = .bluetooth
        case kAudioDeviceTransportTypeUSB:
            kind = .usb
        case kAudioDeviceTransportTypeHDMI:
            kind = .hdmi
        case kAudioDeviceTransportTypeDisplayPort:
            kind = .displayPort
        case kAudioDeviceTransportTypeAirPlay:
            kind = .airplay
        case kAudioDeviceTransportTypeBuiltIn:
            // 内置：区分扬声器/耳机口
            kind = builtInDataSourceIsHeadphone(dev) ? .headphones : .builtInSpeaker
        default:
            kind = .other
        }
        // AirPods 名称匹配
        if name.localizedCaseInsensitiveContains("airpods") {
            kind = .bluetooth
        }
        return (kind, name)
    }

    private static func builtInDataSourceIsHeadphone(_ dev: AudioDeviceID) -> Bool {
        var addr = address(kAudioDevicePropertyDataSource, kAudioObjectPropertyScopeOutput, kAudioObjectPropertyElementMain)
        var sourceID = UInt32(0)
        var size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectHasProperty(dev, &addr),
              AudioObjectGetPropertyData(dev, &addr, 0, nil, &size, &sourceID) == noErr else {
            return false
        }
        // 'hdpn' = headphone
        let hdpn: UInt32 = 0x6864706e
        return sourceID == hdpn
    }

    static func deviceName(_ dev: AudioDeviceID) -> String {
        var addr = address(kAudioObjectPropertyName, kAudioObjectPropertyScopeGlobal)
        var name: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        if AudioObjectGetPropertyData(dev, &addr, 0, nil, &size, &name) == noErr,
           let cf = name?.takeRetainedValue() {
            return cf as String
        }
        return "Output"
    }

    // MARK: - Write

    @discardableResult
    static func setVolume(_ value: Double, device: AudioDeviceID) -> Bool {
        let clamped = Float32(max(0, min(1, value)))
        var addr = address(kAudioDevicePropertyVolumeScalar, kAudioObjectPropertyScopeOutput, kAudioObjectPropertyElementMain)
        var settable = DarwinBoolean(false)
        if AudioObjectHasProperty(device, &addr), AudioObjectIsPropertySettable(device, &addr, &settable) == noErr, settable.boolValue {
            var v = clamped
            return AudioObjectSetPropertyData(device, &addr, 0, nil, UInt32(MemoryLayout<Float32>.size), &v) == noErr
        }
        // 分别写 L/R
        var wroteAny = false
        for ch in [UInt32(1), UInt32(2)] {
            var a = address(kAudioDevicePropertyVolumeScalar, kAudioObjectPropertyScopeOutput, ch)
            var s = DarwinBoolean(false)
            if AudioObjectHasProperty(device, &a), AudioObjectIsPropertySettable(device, &a, &s) == noErr, s.boolValue {
                var v = clamped
                if AudioObjectSetPropertyData(device, &a, 0, nil, UInt32(MemoryLayout<Float32>.size), &v) == noErr {
                    wroteAny = true
                }
            }
        }
        return wroteAny
    }

    @discardableResult
    static func setMute(_ muted: Bool, device: AudioDeviceID) -> Bool {
        var addr = address(kAudioDevicePropertyMute, kAudioObjectPropertyScopeOutput, kAudioObjectPropertyElementMain)
        guard AudioObjectHasProperty(device, &addr) else { return false }
        var val = UInt32(muted ? 1 : 0)
        return AudioObjectSetPropertyData(device, &addr, 0, nil, UInt32(MemoryLayout<UInt32>.size), &val) == noErr
    }

    @discardableResult
    static func setDefaultOutputDevice(_ device: AudioDeviceID) -> Bool {
        var addr = address(kAudioHardwarePropertyDefaultOutputDevice)
        var dev = device
        return AudioObjectSetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, UInt32(MemoryLayout<AudioDeviceID>.size), &dev) == noErr
    }

    static func listOutputDevices() -> [OutputDevice] {
        var addr = address(kAudioHardwarePropertyDevices)
        var size = UInt32(0)
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size) == noErr else { return [] }
        let count = Int(size) / MemoryLayout<AudioDeviceID>.size
        var ids = [AudioDeviceID](repeating: 0, count: count)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &ids) == noErr else { return [] }

        return ids.compactMap { id -> OutputDevice? in
            guard hasOutputStreams(id) else { return nil }
            let (kind, name) = deviceKindAndName(id)
            return OutputDevice(id: id, name: name, kind: kind)
        }
    }

    private static func hasOutputStreams(_ dev: AudioDeviceID) -> Bool {
        var addr = address(kAudioDevicePropertyStreams, kAudioObjectPropertyScopeOutput)
        var size = UInt32(0)
        guard AudioObjectGetPropertyDataSize(dev, &addr, 0, nil, &size) == noErr else { return false }
        return size > 0
    }

    // MARK: - Listeners

    private static let listenerQueue = DispatchQueue(label: "com.netspeedbar.volumemonitor", qos: .utility)

    /// 异步采样默认输出设备音量，完成后切回主线程回调，避免蓝牙握手期间 CoreAudio IPC 阻塞主线程
    static func snapshotAsync(_ completion: @escaping (VolumeSample?) -> Void) {
        listenerQueue.async {
            let sample = snapshot()
            DispatchQueue.main.async {
                completion(sample)
            }
        }
    }

    /// 注册默认设备/音量/静音变化监听：
    /// - 监听回调在后台串行队列触发并采样
    /// - 当默认输出设备变化（如连接/断开蓝牙耳机）时自动重新绑定新设备的音量与静音监听
    static func startObserving(onChange: @escaping (VolumeSample?) -> Void) -> VolumeObserverToken {
        let token = VolumeObserverToken(queue: listenerQueue, onChange: onChange)
        token.start()
        return token
    }
}

final class VolumeObserverToken: @unchecked Sendable {
    private let queue: DispatchQueue
    private let onChange: (VolumeSample?) -> Void
    private var defaultDeviceBlock: AudioObjectPropertyListenerBlock?
    private var deviceListeners: [(AudioObjectID, AudioObjectPropertyAddress, AudioObjectPropertyListenerBlock)] = []
    private var currentDeviceID: AudioDeviceID = AudioDeviceID(kAudioObjectUnknown)
    private var stopped = false

    init(queue: DispatchQueue, onChange: @escaping (VolumeSample?) -> Void) {
        self.queue = queue
        self.onChange = onChange
    }

    func start() {
        queue.async { [weak self] in
            guard let self, !self.stopped else { return }
            var defAddr = AudioObjectPropertyAddress(
                mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            let defBlock: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
                guard let self, !self.stopped else { return }
                self.rebindDeviceListenersOnQueue()
                let sample = VolumeMonitor.snapshot()
                let cb = self.onChange
                DispatchQueue.main.async { cb(sample) }
            }
            if AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &defAddr, self.queue, defBlock) == noErr {
                self.defaultDeviceBlock = defBlock
            }
            self.rebindDeviceListenersOnQueue()
            let initial = VolumeMonitor.snapshot()
            let cb = self.onChange
            DispatchQueue.main.async { cb(initial) }
        }
    }

    func stop() {
        queue.async { [weak self] in
            guard let self, !self.stopped else { return }
            self.stopped = true
            if let defBlock = self.defaultDeviceBlock {
                var defAddr = AudioObjectPropertyAddress(
                    mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                    mScope: kAudioObjectPropertyScopeGlobal,
                    mElement: kAudioObjectPropertyElementMain
                )
                AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &defAddr, self.queue, defBlock)
                self.defaultDeviceBlock = nil
            }
            self.removeDeviceListenersOnQueue()
        }
    }

    private func rebindDeviceListenersOnQueue() {
        let newDev = VolumeMonitor.defaultOutputDevice
        guard newDev != currentDeviceID else { return }
        removeDeviceListenersOnQueue()
        currentDeviceID = newDev
        guard newDev != AudioDeviceID(kAudioObjectUnknown) else { return }

        let propBlock: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            guard let self, !self.stopped else { return }
            let sample = VolumeMonitor.snapshot()
            let cb = self.onChange
            DispatchQueue.main.async { cb(sample) }
        }

        let selectors: [(AudioObjectPropertySelector, AudioObjectPropertyElement)] = [
            (kAudioDevicePropertyVolumeScalar, kAudioObjectPropertyElementMain),
            (kAudioDevicePropertyVolumeScalar, 1),
            (kAudioDevicePropertyVolumeScalar, 2),
            (kAudioDevicePropertyMute, kAudioObjectPropertyElementMain),
        ]
        for (sel, elem) in selectors {
            var addr = AudioObjectPropertyAddress(
                mSelector: sel,
                mScope: kAudioObjectPropertyScopeOutput,
                mElement: elem
            )
            if AudioObjectHasProperty(newDev, &addr),
               AudioObjectAddPropertyListenerBlock(newDev, &addr, queue, propBlock) == noErr {
                deviceListeners.append((newDev, addr, propBlock))
            }
        }
    }

    private func removeDeviceListenersOnQueue() {
        for (obj, addr, block) in deviceListeners {
            var a = addr
            AudioObjectRemovePropertyListenerBlock(obj, &a, queue, block)
        }
        deviceListeners.removeAll()
        currentDeviceID = AudioDeviceID(kAudioObjectUnknown)
    }
}
