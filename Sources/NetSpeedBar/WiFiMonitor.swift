import Foundation
import CoreWLAN
import CoreLocation

struct WiFiSample {
    let timestamp: CFAbsoluteTime
    let isPresent: Bool      // 有 Wi-Fi 硬件
    let isPoweredOn: Bool     // Wi-Fi 开关是否打开
    let isConnected: Bool     // 是否已连接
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

    static func snapshot() -> WiFiSample? {
        guard let iface = client.interface(), iface.interfaceName != nil else {
            return nil
        }
        let poweredOn = iface.powerOn()
        let rssi = iface.rssiValue()
        let channel = iface.wlanChannel()
        let connected = poweredOn && rssi != 0 && channel != nil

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

        let security = connected ? securityString(iface.security()) : nil

        return WiFiSample(
            timestamp: CFAbsoluteTimeGetCurrent(),
            isPresent: true,
            isPoweredOn: poweredOn,
            isConnected: connected,
            rssi: rssi,
            signalBars: connected ? rssiToBars(rssi) : 0,
            signalPercent: connected ? rssiToPercent(rssi) : 0,
            ssid: iface.ssid(),
            txRate: iface.transmitRate(),
            channelInfo: connected ? channelInfo : nil,
            security: security
        )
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
        guard let iface = client.interface() else { return false }
        do { try iface.setPower(on); return true }
        catch { return false }
    }

    @discardableResult
    static func disconnect() -> Bool {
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

/// CoreWLAN 事件监听：Wi-Fi 电源/连接/链路质量(RSSI) 变化时回调，
/// 用系统事件替代定时轮询。回调统一派发到主队列。
final class WiFiEventMonitor: NSObject, CWEventDelegate {

    private let client = CWWiFiClient.shared()
    private var running = false
    private let onChange: () -> Void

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
            running = true
        } catch {
            // 监听失败（权限/硬件）时静默；调用方仍可手动刷新
            running = false
        }
    }

    func stop() {
        guard running else { return }
        try? client.stopMonitoringAllEvents()
        client.delegate = nil
        running = false
    }

    private func notify() {
        DispatchQueue.main.async { [weak self] in self?.onChange() }
    }

    // MARK: CWEventDelegate
    func powerStateDidChangeForWiFiInterface(withName interfaceName: String) { notify() }
    func ssidDidChangeForWiFiInterface(withName interfaceName: String) { notify() }
    func linkDidChangeForWiFiInterface(withName interfaceName: String) { notify() }
    func linkQualityDidChangeForWiFiInterface(withName interfaceName: String, rssi: Int, transmitRate: Double) { notify() }
}
