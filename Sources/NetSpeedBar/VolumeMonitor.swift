import Foundation
import CoreAudio
import AudioToolbox

enum OutputDeviceKind: Equatable {
    case builtInSpeaker
    case headphones        // 有线耳机 / 3.5mm 耳机口 / USB 耳机
    case airpods           // AirPods (1/2/3/4)
    case airpodsPro        // AirPods Pro
    case airpodsMax        // AirPods Max
    case beatsHeadphones   // Beats 头戴式 / 通用 Beats
    case beatsEarbuds      // Beats 入耳式
    case homepod           // HomePod
    case homepodMini       // HomePod mini
    case bluetoothSpeaker  // 蓝牙音箱
    case bluetooth         // 蓝牙耳机 / 通用蓝牙音频设备
    case usb               // USB 音频设备 / DAC / 外置音箱
    case hdmi              // HDMI 显示器 / 电视
    case displayPort       // DisplayPort / Thunderbolt 显示器
    case airplay           // AirPlay
    case virtual           // 虚拟 / 聚合设备
    case other

    /// 是否使用喇叭波形图标（`speaker.wave.3.fill` variableValue / `speaker.slash.fill`）
    var isSpeakerGlyph: Bool {
        switch self {
        case .builtInSpeaker, .virtual, .other:
            return true
        default:
            return false
        }
    }

    /// 优先使用的 SF Symbol 候选列表（按兼容性依次回退，适配 macOS 13+）
    var symbolCandidates: [String] {
        switch self {
        case .builtInSpeaker:
            return ["speaker.wave.3.fill", "speaker.wave.2.fill"]
        case .headphones:
            return ["headphones"]
        case .airpods:
            return ["airpods", "headphones"]
        case .airpodsPro:
            return ["airpodspro", "headphones"]
        case .airpodsMax:
            return ["airpodsmax", "headphones"]
        case .beatsHeadphones:
            return ["beats.headphones", "headphones"]
        case .beatsEarbuds:
            return ["beats.earphones", "earbuds", "headphones"]
        case .homepod:
            return ["homepod.fill", "hifispeaker.fill"]
        case .homepodMini:
            return ["homepodmini.fill", "hifispeaker.fill"]
        case .bluetoothSpeaker:
            return ["hifispeaker.fill", "speaker.wave.2.fill"]
        case .bluetooth:
            return ["headphones"]
        case .usb:
            return ["hifispeaker.fill", "speaker.wave.2.fill"]
        case .hdmi:
            return ["tv.fill", "display"]
        case .displayPort:
            return ["display"]
        case .airplay:
            return ["airplayaudio", "speaker.wave.2.fill"]
        case .virtual:
            return ["speaker.wave.3.fill", "speaker.wave.2.fill"]
        case .other:
            return ["speaker.wave.3.fill", "speaker.wave.2.fill"]
        }
    }

    /// 设备类型的可读名称（用于下拉菜单详情）
    var displayName: String {
        switch self {
        case .builtInSpeaker:   return L("Built-in Speakers")
        case .headphones:       return L("Headphones")
        case .airpods:          return "AirPods"
        case .airpodsPro:       return "AirPods Pro"
        case .airpodsMax:       return "AirPods Max"
        case .beatsHeadphones:  return L("Beats Headphones")
        case .beatsEarbuds:     return L("Beats Earbuds")
        case .homepod:          return "HomePod"
        case .homepodMini:      return "HomePod mini"
        case .bluetoothSpeaker: return L("Bluetooth Speaker")
        case .bluetooth:        return L("Bluetooth Headphones")
        case .usb:              return L("USB Audio")
        case .hdmi:             return "HDMI"
        case .displayPort:      return "DisplayPort"
        case .airplay:          return "AirPlay"
        case .virtual:          return L("Virtual Audio")
        case .other:            return L("Audio Output")
        }
    }
}

struct VolumeSample {
    let timestamp: CFAbsoluteTime
    let isPresent: Bool
    let deviceID: AudioDeviceID
    let kind: OutputDeviceKind
    let deviceName: String
    let volume: Double          // 0.0...1.0
    let isMuted: Bool
    let hasVolumeControl: Bool
    let isVolumeSettable: Bool
    let sampleRate: Double
    var volumePercent: Int { Int((volume * 100).rounded()) }
    var effectivelyMuted: Bool {
        if isMuted { return true }
        return hasVolumeControl && volume <= 0.0001
    }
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
        let hasVol = hasVolumeControl(dev)
        let settable = hasVol && isVolumeSettable(dev)
        let volume = hasVol ? readVolume(dev) : 0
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
            hasVolumeControl: hasVol,
            isVolumeSettable: settable,
            sampleRate: rate
        )
    }

    static func hasVolumeControl(_ dev: AudioDeviceID) -> Bool {
        var addr = address(kAudioDevicePropertyVolumeScalar, kAudioObjectPropertyScopeOutput, kAudioObjectPropertyElementMain)
        if AudioObjectHasProperty(dev, &addr) { return true }
        for ch in [UInt32(1), UInt32(2)] {
            var a = address(kAudioDevicePropertyVolumeScalar, kAudioObjectPropertyScopeOutput, ch)
            if AudioObjectHasProperty(dev, &a) { return true }
        }
        return false
    }

    static func hasMuteControl(_ dev: AudioDeviceID) -> Bool {
        var addr = address(kAudioDevicePropertyMute, kAudioObjectPropertyScopeOutput, kAudioObjectPropertyElementMain)
        return AudioObjectHasProperty(dev, &addr)
    }

    static func isMuteSettable(_ dev: AudioDeviceID) -> Bool {
        var addr = address(kAudioDevicePropertyMute, kAudioObjectPropertyScopeOutput, kAudioObjectPropertyElementMain)
        var settable = DarwinBoolean(false)
        return AudioObjectHasProperty(dev, &addr)
            && AudioObjectIsPropertySettable(dev, &addr, &settable) == noErr
            && settable.boolValue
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
        let uid = stringProperty(dev, kAudioDevicePropertyDeviceUID) ?? ""
        let modelUID = stringProperty(dev, kAudioDevicePropertyModelUID) ?? ""

        var addr = address(kAudioDevicePropertyTransportType, kAudioObjectPropertyScopeGlobal)
        var transport = UInt32(0)
        var size = UInt32(MemoryLayout<UInt32>.size)
        AudioObjectGetPropertyData(dev, &addr, 0, nil, &size, &transport)

        // 1. 优先识别 Apple 蓝牙音频产品 ID（用户重命名设备后仍可准确识别）
        if let appleKind = appleBluetoothKind(from: modelUID) {
            return (appleKind, name)
        }

        // 2. 根据设备名 / UID 识别特定 Apple 设备（AirPods / HomePod / Beats）
        if let namedKind = specificAppleKind(name: name, uid: uid, modelUID: modelUID) {
            return (namedKind, name)
        }

        // 3. 按传输类型与数据源分类（模拟 macOS 声音菜单设备识别逻辑）
        let kind: OutputDeviceKind
        switch transport {
        case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE:
            kind = nameLooksLikeSpeaker(name) ? .bluetoothSpeaker : .bluetooth
        case kAudioDeviceTransportTypeUSB:
            kind = nameLooksLikeHeadphones(name) ? .headphones : .usb
        case kAudioDeviceTransportTypeHDMI:
            kind = .hdmi
        case kAudioDeviceTransportTypeDisplayPort, kAudioDeviceTransportTypeThunderbolt:
            kind = .displayPort
        case kAudioDeviceTransportTypeAirPlay:
            kind = .airplay
        case kAudioDeviceTransportTypeVirtual, kAudioDeviceTransportTypeAggregate, kAudioDeviceTransportTypeAutoAggregate:
            kind = .virtual
        case kAudioDeviceTransportTypeBuiltIn:
            if builtInDataSourceIsHeadphone(dev)
                || uid.localizedCaseInsensitiveContains("headphone")
                || modelUID.localizedCaseInsensitiveContains("headphone")
                || nameLooksLikeHeadphones(name) {
                kind = .headphones
            } else {
                kind = .builtInSpeaker
            }
        default:
            kind = .other
        }
        return (kind, name)
    }

    /// 解析蓝牙设备的 CoreAudio `kAudioDevicePropertyModelUID`（格式如 `"4C 2014"` 或 `"76 8212"`）识别 Apple 耳机型号。
    private static func appleBluetoothKind(from modelUID: String) -> OutputDeviceKind? {
        let tokens = modelUID
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .split(whereSeparator: { $0 == " " || $0 == ":" || $0 == "-" })
            .map(String.init)
        guard tokens.count >= 2 else { return nil }

        let vendorToken = tokens[0].lowercased()
        let productToken = tokens[1].lowercased()

        let productID: UInt32?
        if vendorToken == "4c" || vendorToken == "004c" || vendorToken == "0x4c" || vendorToken == "0x004c" {
            let clean = productToken.hasPrefix("0x") ? String(productToken.dropFirst(2)) : productToken
            productID = UInt32(clean, radix: 16)
        } else if vendorToken == "76" {
            productID = UInt32(productToken, radix: 10)
        } else {
            return nil
        }

        guard let pid = productID else { return nil }
        switch pid {
        // AirPods Max (Lightning / USB-C)
        case 0x200A, 0x201F:
            return .airpodsMax
        // AirPods Pro (1 / 2 Lightning / 2 USB-C / 3)
        case 0x200E, 0x2014, 0x2024, 0x2027:
            return .airpodsPro
        // AirPods (1 / 2 / 3 / 4 / 4 ANC)
        case 0x2002, 0x200F, 0x2013, 0x2019, 0x201B:
            return .airpods
        // Beats Headphones
        case 0x2006, 0x2009, 0x200C, 0x2017, 0x2025:
            return .beatsHeadphones
        // Beats Earbuds
        case 0x2005, 0x200B, 0x200D, 0x2010, 0x2011, 0x2012, 0x2016, 0x201C, 0x2026:
            return .beatsEarbuds
        default:
            return nil
        }
    }

    private static func specificAppleKind(name: String, uid: String, modelUID: String) -> OutputDeviceKind? {
        let combined = "\(name) \(uid) \(modelUID)".lowercased()
        if combined.contains("airpods max") { return .airpodsMax }
        if combined.contains("airpods pro") { return .airpodsPro }
        if combined.contains("airpods") { return .airpods }
        if combined.contains("homepod mini") { return .homepodMini }
        if combined.contains("homepod") { return .homepod }

        if combined.contains("powerbeats")
            || combined.contains("studio buds")
            || combined.contains("fit pro")
            || combined.contains("beats flex")
            || combined.contains("beatsx")
            || combined.contains("solo buds") {
            return .beatsEarbuds
        }
        if combined.contains("beats solo")
            || combined.contains("beats studio")
            || combined.contains("beats pro")
            || combined.contains("beats ep") {
            return .beatsHeadphones
        }
        return nil
    }

    private static func nameLooksLikeHeadphones(_ name: String) -> Bool {
        let lower = name.lowercased()
        let keywords = ["headphone", "headset", "earphone", "earbud", "earbuds", "iem", "耳机", "耳麦", "头戴"]
        return keywords.contains(where: { lower.contains($0) })
    }

    private static func nameLooksLikeSpeaker(_ name: String) -> Bool {
        let lower = name.lowercased()
        let keywords = ["speaker", "soundbar", "soundlink", "boom", "marshall", "jbl ", "bose mini", "echo ", "音箱", "音响", "低音炮"]
        return keywords.contains(where: { lower.contains($0) })
    }

    private static func readOutputDataSource(_ dev: AudioDeviceID) -> UInt32? {
        var addr = address(kAudioDevicePropertyDataSource, kAudioObjectPropertyScopeOutput, kAudioObjectPropertyElementMain)
        var sourceID = UInt32(0)
        var size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectHasProperty(dev, &addr),
              AudioObjectGetPropertyData(dev, &addr, 0, nil, &size, &sourceID) == noErr else {
            return nil
        }
        return sourceID
    }

    private static func builtInDataSourceIsHeadphone(_ dev: AudioDeviceID) -> Bool {
        guard let sourceID = readOutputDataSource(dev) else { return false }
        // 'hdpn' = headphone
        let hdpn: UInt32 = 0x6864706e
        return sourceID == hdpn
    }

    private static func stringProperty(_ dev: AudioDeviceID, _ selector: AudioObjectPropertySelector) -> String? {
        var addr = address(selector, kAudioObjectPropertyScopeGlobal)
        guard AudioObjectHasProperty(dev, &addr) else { return nil }
        var val: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        if AudioObjectGetPropertyData(dev, &addr, 0, nil, &size, &val) == noErr,
           let cf = val?.takeRetainedValue() {
            return cf as String
        }
        return nil
    }

    static func deviceName(_ dev: AudioDeviceID) -> String {
        stringProperty(dev, kAudioObjectPropertyName) ?? "Output"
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

        let listeners: [(AudioObjectPropertySelector, AudioObjectPropertyScope, AudioObjectPropertyElement)] = [
            (kAudioDevicePropertyVolumeScalar, kAudioObjectPropertyScopeOutput, kAudioObjectPropertyElementMain),
            (kAudioDevicePropertyVolumeScalar, kAudioObjectPropertyScopeOutput, 1),
            (kAudioDevicePropertyVolumeScalar, kAudioObjectPropertyScopeOutput, 2),
            (kAudioDevicePropertyMute, kAudioObjectPropertyScopeOutput, kAudioObjectPropertyElementMain),
            (kAudioDevicePropertyDataSource, kAudioObjectPropertyScopeOutput, kAudioObjectPropertyElementMain),
            (kAudioObjectPropertyName, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain),
        ]
        for (sel, scope, elem) in listeners {
            var addr = AudioObjectPropertyAddress(
                mSelector: sel,
                mScope: scope,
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
