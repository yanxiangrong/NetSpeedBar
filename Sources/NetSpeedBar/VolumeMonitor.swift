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

    /// 注册默认设备/音量/静音变化监听，回调切主线程
    static func addListeners(_ handler: @escaping () -> Void) -> [(AudioObjectID, AudioObjectPropertyAddress, AudioObjectPropertyListenerBlock)] {
        var registered: [(AudioObjectID, AudioObjectPropertyAddress, AudioObjectPropertyListenerBlock)] = []
        let queue = DispatchQueue.main
        let block: AudioObjectPropertyListenerBlock = { _, _ in
            DispatchQueue.main.async { handler() }
        }

        var defAddr = address(kAudioHardwarePropertyDefaultOutputDevice)
        if AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &defAddr, queue, block) == noErr {
            registered.append((AudioObjectID(kAudioObjectSystemObject), defAddr, block))
        }

        let dev = defaultOutputDevice
        if dev != AudioDeviceID(kAudioObjectUnknown) {
            var volAddr = address(kAudioDevicePropertyVolumeScalar, kAudioObjectPropertyScopeOutput, kAudioObjectPropertyElementMain)
            if AudioObjectAddPropertyListenerBlock(dev, &volAddr, queue, block) == noErr {
                registered.append((dev, volAddr, block))
            }
            var muteAddr = address(kAudioDevicePropertyMute, kAudioObjectPropertyScopeOutput, kAudioObjectPropertyElementMain)
            if AudioObjectAddPropertyListenerBlock(dev, &muteAddr, queue, block) == noErr {
                registered.append((dev, muteAddr, block))
            }
        }
        return registered
    }

    static func removeListeners(_ listeners: [(AudioObjectID, AudioObjectPropertyAddress, AudioObjectPropertyListenerBlock)]) {
        for (obj, addr, block) in listeners {
            var a = addr
            AudioObjectRemovePropertyListenerBlock(obj, &a, DispatchQueue.main, block)
        }
    }
}
