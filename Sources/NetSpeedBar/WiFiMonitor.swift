import Foundation
import CoreWLAN
import CoreLocation
import SystemConfiguration
import Network

/// Wi-Fi 异常类型（已开机但链路/网络存在异常）
enum WiFiIssue: Equatable {
    case noIP               // L2 已关联但 DHCP 超时未获取 IP
    case selfAssignedIP     // 自分配 IP (169.254.x.x)，无法获取 DHCP
    case captivePortal      // 需要网页认证（Captive Portal）
    case noInternet         // 已获取 IP 但网络路径不可达
    case serviceInactive    // Wi-Fi 网络服务未激活
    case connectFailed      // 最近一次主动连接失败
    case subsystemError     // CoreWLAN 系统子系统连接中断
}

/// Wi-Fi 完整状态机
enum WiFiConnectionState: Equatable {
    case off
    case disconnected
    case connecting
    case connected
    case warning(WiFiIssue)
}

struct WiFiSample {
    let timestamp: CFAbsoluteTime
    let isPresent: Bool      // 有 Wi-Fi 硬件
    let isPoweredOn: Bool     // Wi-Fi 开关是否打开
    let isConnected: Bool     // L2 是否已关联
    let state: WiFiConnectionState
    let ipAddress: String?
    let errorMessage: String?
    let rssi: Int             // dBm
    let signalBars: Int       // 0...4
    let signalPercent: Int    // 0...100
    let ssid: String?
    let txRate: Double        // Mbps
    let channelInfo: String?
    let security: String?
}

/// 附近网络（扫描结果）
struct WiFiNetwork {
    let ssid: String
    let rssi: Int
    let signalBars: Int
    let isSecure: Bool
    let network: CWNetwork
}

enum WiFiMonitor {

    private static let client = CWWiFiClient.shared()
    private static let dynamicStore = SCDynamicStoreCreate(nil, "NetSpeedBar.WiFiMonitor" as CFString, nil, nil)
    private static let stateLock = NSLock()

    // 状态追踪（用于在轮询/事件间判别连接中、DHCP 超时、连接失败等）
    private static var isAssociating = false
    private static var associatingSSID: String?
    private static var lastConnectError: (message: String, timestamp: CFAbsoluteTime)?
    private static var l2ConnectedSince: CFAbsoluteTime?
    private static var poweredOnSince: CFAbsoluteTime?
    private static var validIPSince: CFAbsoluteTime?
    private static var subsystemInterrupted = false
    private static var pathStatus: NWPath.Status = .satisfied

    /// DHCP 获取 IP 的等待宽限期（秒），超时视为 noIP 异常
    private static let dhcpTimeout: TimeInterval = 12.0
    /// 刚拿到 IP 后等待路由/Path 稳定的宽限期（秒），避免短暂闪现无网络警告
    private static let pathSettleGrace: TimeInterval = 2.0
    /// 刚开机时等待 Network Service 激活的宽限期（秒）
    private static let serviceActiveGrace: TimeInterval = 1.5
    /// 主动连接失败提示在状态栏/菜单中保留的时长（秒）
    private static let connectErrorTTL: TimeInterval = 12.0

    /// 是否有 Wi-Fi 硬件
    static var hasWiFi: Bool {
        client.interface()?.interfaceName != nil
    }

    static func rssiToBars(_ rssi: Int) -> Int {
        switch rssi {
        case let r where r >= -50: return 4
        case -60 ... -51: return 3
        case -70 ... -61: return 2
        case -80 ... -71: return 1
        default: return 0
        }
    }

    static func rssiToPercent(_ rssi: Int) -> Int {
        max(0, min(100, 2 * (rssi + 100)))
    }

    static func updatePathStatus(_ status: NWPath.Status) {
        stateLock.lock()
        pathStatus = status
        stateLock.unlock()
    }

    static func setSubsystemInterrupted(_ interrupted: Bool) {
        stateLock.lock()
        subsystemInterrupted = interrupted
        stateLock.unlock()
    }

    static func beginConnecting(ssid: String?) {
        stateLock.lock()
        isAssociating = true
        associatingSSID = ssid
        lastConnectError = nil
        stateLock.unlock()
    }

    static func endConnecting(error: String?) {
        stateLock.lock()
        isAssociating = false
        associatingSSID = nil
        if let error = error, !error.isEmpty {
            lastConnectError = (error, CFAbsoluteTimeGetCurrent())
        } else {
            lastConnectError = nil
        }
        stateLock.unlock()
    }

    static func clearConnectError() {
        stateLock.lock()
        lastConnectError = nil
        stateLock.unlock()
    }

    private struct DynamicNetworkInfo {
        var airPortBusy = false
        var airPortBusyUI = false
        var validIP: String?
        var selfAssignedIP: String?
        var isCaptivePortal = false
        var primaryInterface: String?

        var hasValidIP: Bool { validIP != nil }
        var isSelfAssigned: Bool { selfAssignedIP != nil && validIP == nil }
    }

    private static func readDynamicInfo(interfaceName: String) -> DynamicNetworkInfo {
        var info = DynamicNetworkInfo()
        guard let store = dynamicStore else { return info }

        func dict(_ key: String) -> [String: Any]? {
            SCDynamicStoreCopyValue(store, key as CFString) as? [String: Any]
        }

        if let ap = dict("State:/Network/Interface/\(interfaceName)/AirPort") {
            info.airPortBusy = (ap["Busy"] as? Bool) ?? false
            info.airPortBusyUI = (ap["BusyUI"] as? Bool) ?? false
        }

        var validIPv4: String?
        if let v4 = dict("State:/Network/Interface/\(interfaceName)/IPv4"),
           let addrs = v4["Addresses"] as? [String] {
            validIPv4 = addrs.first { !$0.hasPrefix("169.254.") && $0 != "0.0.0.0" }
            info.selfAssignedIP = addrs.first { $0.hasPrefix("169.254.") }
        }

        var validIPv6: String?
        if let v6 = dict("State:/Network/Interface/\(interfaceName)/IPv6"),
           let addrs = v6["Addresses"] as? [String] {
            validIPv6 = addrs.first { !$0.lowercased().hasPrefix("fe80:") && $0 != "::1" }
        }

        info.validIP = validIPv4 ?? validIPv6

        if let captive = dict("State:/Network/Interface/\(interfaceName)/CaptiveNetwork") {
            let waiting = (captive["WaitingOnUI"] as? Bool) ?? false
            let stage = (captive["Stage"] as? String) ?? ""
            info.isCaptivePortal = waiting || stage.caseInsensitiveCompare("Captive") == .orderedSame
        }

        if let globalV4 = dict("State:/Network/Global/IPv4") {
            info.primaryInterface = globalV4["PrimaryInterface"] as? String
        }

        return info
    }

    static func snapshot() -> WiFiSample? {
        guard let iface = client.interface(), let ifName = iface.interfaceName else {
            return nil
        }
        let now = CFAbsoluteTimeGetCurrent()
        let poweredOn = iface.powerOn()
        let serviceActive = iface.serviceActive()
        let rssi = iface.rssiValue()
        let channel = iface.wlanChannel()
        let l2Connected = poweredOn && rssi != 0 && channel != nil
        let dyn = readDynamicInfo(interfaceName: ifName)

        var channelInfo: String?
        if let ch = channel {
            let band: String
            switch ch.channelBand {
            case .band2GHz: band = "2.4 GHz"
            case .band5GHz: band = "5 GHz"
            case .band6GHz: band = "6 GHz"
            default: band = ""
            }
            channelInfo = band.isEmpty ? "\(ch.channelNumber)" : "\(ch.channelNumber) (\(band))"
        }

        // 加密方式（CWInterface.security）会触发 CoreWiFi currentScanResult 同步 XPC，
        // 菜单栏图标并不使用该字段，改为点开 Wi-Fi 下拉菜单时按需通过 currentSecurity() 查询。
        let security: String? = nil

        stateLock.lock()
        if poweredOn {
            if poweredOnSince == nil { poweredOnSince = now }
        } else {
            poweredOnSince = nil
            lastConnectError = nil
        }

        if l2Connected {
            if l2ConnectedSince == nil { l2ConnectedSince = now }
        } else {
            l2ConnectedSince = nil
        }

        if l2Connected && dyn.hasValidIP {
            if validIPSince == nil { validIPSince = now }
            lastConnectError = nil
        } else {
            validIPSince = nil
        }

        // 过期清理连接错误
        if let err = lastConnectError, now - err.timestamp >= connectErrorTTL {
            lastConnectError = nil
        }

        let associating = isAssociating
        let pendingSSID = associatingSSID
        let connectErr = lastConnectError?.message
        let interrupted = subsystemInterrupted
        let l2Duration = l2ConnectedSince.map { now - $0 } ?? 0
        let powerDuration = poweredOnSince.map { now - $0 } ?? 0
        let ipDuration = validIPSince.map { now - $0 } ?? 0
        let curPathStatus = pathStatus
        stateLock.unlock()

        let state: WiFiConnectionState
        var errorMessage: String? = nil

        if !poweredOn {
            state = .off
        } else if interrupted {
            state = .warning(.subsystemError)
        } else if associating || (!l2Connected && (dyn.airPortBusy || dyn.airPortBusyUI)) {
            state = .connecting
        } else if !serviceActive && (l2Connected || powerDuration >= serviceActiveGrace) {
            state = .warning(.serviceInactive)
        } else if l2Connected {
            if dyn.isCaptivePortal {
                state = .warning(.captivePortal)
            } else if dyn.isSelfAssigned {
                state = .warning(.selfAssignedIP)
            } else if !dyn.hasValidIP {
                state = (l2Duration >= dhcpTimeout) ? .warning(.noIP) : .connecting
            } else if curPathStatus == .unsatisfied && ipDuration >= pathSettleGrace
                        && (dyn.primaryInterface == nil || dyn.primaryInterface == ifName) {
                // 仅当 Wi-Fi 是主接口或系统无主接口时才判定为无网络，避免 VPN/TUN 误报
                state = .warning(.noInternet)
            } else {
                state = .connected
            }
        } else if let err = connectErr {
            state = .warning(.connectFailed)
            errorMessage = err
        } else {
            state = .disconnected
        }

        return WiFiSample(
            timestamp: now,
            isPresent: true,
            isPoweredOn: poweredOn,
            isConnected: l2Connected,
            state: state,
            ipAddress: l2Connected ? (dyn.validIP ?? dyn.selfAssignedIP) : nil,
            errorMessage: errorMessage,
            rssi: rssi,
            signalBars: l2Connected ? rssiToBars(rssi) : 0,
            signalPercent: l2Connected ? rssiToPercent(rssi) : 0,
            ssid: iface.ssid() ?? (associating ? pendingSSID : nil),
            txRate: iface.transmitRate(),
            channelInfo: l2Connected ? channelInfo : nil,
            security: security
        )
    }

    /// 按需查询当前已连接 Wi-Fi 的加密方式（仅在打开下拉菜单时调用，避免事件刷新期主线程同步 XPC）。
    static func currentSecurity() -> String? {
        guard let iface = client.interface(), iface.powerOn(), iface.rssiValue() != 0, iface.wlanChannel() != nil else {
            return nil
        }
        return securityString(iface.security())
    }

    private static func securityString(_ security: CWSecurity) -> String {
        switch security {
        case .none: return "Open"
        case .WEP: return "WEP"
        case .wpaPersonal, .wpaPersonalMixed: return "WPA Personal"
        case .wpa2Personal: return "WPA2 Personal"
        case .wpa3Personal: return "WPA3 Personal"
        case .wpa3Transition: return "WPA3 Transition"
        case .personal: return "Personal"
        case .enterprise, .wpaEnterprise, .wpaEnterpriseMixed, .wpa2Enterprise, .wpa3Enterprise: return "Enterprise"
        case .dynamicWEP: return "Dynamic WEP"
        default: return "Secured"
        }
    }

    // MARK: - Write operations

    @discardableResult
    static func setPower(_ on: Bool) -> Bool {
        clearConnectError()
        guard let iface = client.interface() else { return false }
        do { try iface.setPower(on); return true }
        catch { return false }
    }

    @discardableResult
    static func disconnect() -> Bool {
        clearConnectError()
        guard let iface = client.interface() else { return false }
        iface.disassociate()
        return true
    }

    /// 扫描附近网络（需定位权限；未授权返回空并置 error）
    static func scan() -> [WiFiNetwork] {
        guard let iface = client.interface() else { return [] }
        do {
            let networks = try iface.scanForNetworks(withSSID: nil)
            let mapped = networks.compactMap { net -> WiFiNetwork? in
                guard let ssid = net.ssid, !ssid.isEmpty else { return nil }
                return WiFiNetwork(
                    ssid: ssid,
                    rssi: net.rssiValue,
                    signalBars: rssiToBars(net.rssiValue),
                    isSecure: net.supportsSecurity(.wpa2Personal) || net.supportsSecurity(.wpa3Personal) || net.supportsSecurity(.wpaPersonal),
                    network: net
                )
            }
            // 按信号强度排序，同 SSID 去重（取最强）
            var best: [String: WiFiNetwork] = [:]
            for n in mapped {
                if let existing = best[n.ssid], existing.rssi >= n.rssi { continue }
                best[n.ssid] = n
            }
            return best.values.sorted { $0.rssi > $1.rssi }
        } catch {
            return []
        }
    }

    /// 连接到指定网络（可能需要密码）
    @discardableResult
    static func connect(to network: CWNetwork, password: String?) -> (ok: Bool, error: String?) {
        guard let iface = client.interface() else { return (false, "No Wi-Fi interface") }
        do {
            try iface.associate(to: network, password: password)
            return (true, nil)
        } catch {
            return (false, error.localizedDescription)
        }
    }

    static var currentSSID: String? {
        client.interface()?.ssid()
    }

    // MARK: - Location permission (for scan/SSID)

    static var locationAuthorized: Bool {
        let status = CLLocationManager().authorizationStatus
        return status == .authorizedAlways
    }
}

private final class WeakWiFiMonitorBox {
    weak var monitor: WiFiEventMonitor?
    init(_ monitor: WiFiEventMonitor) { self.monitor = monitor }
}

/// CoreWLAN + SCDynamicStore + NWPathMonitor 事件监听：
/// Wi-Fi 电源/连接/关联Busy/DHCP/IP/CaptivePortal/路径可用性变化时回调，
/// 用系统事件替代定时轮询。回调统一派发到主队列。
final class WiFiEventMonitor: NSObject, CWEventDelegate {

    private let client = CWWiFiClient.shared()
    private var running = false
    private let onChange: () -> Void
    private var dynamicStore: SCDynamicStore?
    private let monitorQueue = DispatchQueue(label: "com.netspeedbar.wifi-events", qos: .utility)
    private var pathMonitor: NWPathMonitor?

    init(onChange: @escaping () -> Void) {
        self.onChange = onChange
        super.init()
    }

    func start() {
        guard !running else { return }
        client.delegate = self
        do {
            try client.startMonitoringEvent(with: .powerDidChange)
            try client.startMonitoringEvent(with: .ssidDidChange)
            try client.startMonitoringEvent(with: .linkDidChange)
            try client.startMonitoringEvent(with: .linkQualityDidChange)
            try client.startMonitoringEvent(with: .modeDidChange)
            running = true
        } catch {
            // 监听失败（权限/硬件）时静默；SCDynamicStore / NWPathMonitor 仍可工作
            running = true
        }
        startDynamicStoreMonitor()
        startPathMonitor()
    }

    func stop() {
        guard running else { return }
        try? client.stopMonitoringAllEvents()
        client.delegate = nil
        if let store = dynamicStore {
            SCDynamicStoreSetDispatchQueue(store, nil)
            dynamicStore = nil
        }
        pathMonitor?.cancel()
        pathMonitor = nil
        running = false
    }

    private func startDynamicStoreMonitor() {
        guard let ifName = client.interface()?.interfaceName else { return }
        let box = WeakWiFiMonitorBox(self)
        let boxPtr = Unmanaged.passRetained(box).toOpaque()
        var ctx = SCDynamicStoreContext(
            version: 0,
            info: boxPtr,
            retain: { info in
                UnsafeRawPointer(Unmanaged<WeakWiFiMonitorBox>.fromOpaque(info).retain().toOpaque())
            },
            release: { info in
                Unmanaged<WeakWiFiMonitorBox>.fromOpaque(info).release()
            },
            copyDescription: nil
        )
        let store = SCDynamicStoreCreate(nil, "NetSpeedBar.WiFiEventMonitor" as CFString, { _, _, info in
            guard let info = info else { return }
            let box = Unmanaged<WeakWiFiMonitorBox>.fromOpaque(info).takeUnretainedValue()
            box.monitor?.notify()
        }, &ctx)
        Unmanaged<WeakWiFiMonitorBox>.fromOpaque(boxPtr).release()

        guard let store = store else { return }
        let keys = [
            "State:/Network/Interface/\(ifName)/AirPort",
            "State:/Network/Interface/\(ifName)/IPv4",
            "State:/Network/Interface/\(ifName)/IPv6",
            "State:/Network/Interface/\(ifName)/CaptiveNetwork",
            "State:/Network/Interface/\(ifName)/Link",
            "State:/Network/Global/IPv4",
        ] as CFArray
        SCDynamicStoreSetNotificationKeys(store, keys, nil)
        SCDynamicStoreSetDispatchQueue(store, monitorQueue)
        dynamicStore = store
    }

    private func startPathMonitor() {
        let pm = NWPathMonitor(requiredInterfaceType: .wifi)
        pm.pathUpdateHandler = { [weak self] path in
            WiFiMonitor.updatePathStatus(path.status)
            self?.notify()
        }
        pm.start(queue: monitorQueue)
        pathMonitor = pm
    }

    private func notify() {
        DispatchQueue.main.async { [weak self] in self?.onChange() }
    }

    // MARK: CWEventDelegate
    func clientConnectionInterrupted() {
        WiFiMonitor.setSubsystemInterrupted(true)
        notify()
    }
    func clientConnectionInvalidated() {
        WiFiMonitor.setSubsystemInterrupted(true)
        notify()
    }
    func powerStateDidChangeForWiFiInterface(withName interfaceName: String) {
        WiFiMonitor.setSubsystemInterrupted(false)
        notify()
    }
    func ssidDidChangeForWiFiInterface(withName interfaceName: String) {
        WiFiMonitor.setSubsystemInterrupted(false)
        notify()
    }
    func linkDidChangeForWiFiInterface(withName interfaceName: String) {
        WiFiMonitor.setSubsystemInterrupted(false)
        notify()
    }
    func linkQualityDidChangeForWiFiInterface(withName interfaceName: String, rssi: Int, transmitRate: Double) {
        WiFiMonitor.setSubsystemInterrupted(false)
        notify()
    }
    func modeDidChangeForWiFiInterface(withName interfaceName: String) {
        WiFiMonitor.setSubsystemInterrupted(false)
        notify()
    }
}
