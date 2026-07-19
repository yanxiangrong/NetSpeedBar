import Foundation
import IOKit
import IOKit.ps

struct PowerSample {
    let timestamp: CFAbsoluteTime
    let batteryWatts: Double  // 电池充/放电功率（绝对值）
    let adapterWatts: Double  // 充电器（适配器）输入功率
    let systemWatts: Double   // 整机实时负载功率
    let percentage: Int       // 电量百分比 0...100
    let isCharging: Bool      // 是否正在充电（电流流入电池）
    let isAdapterConnected: Bool  // 充电器是否已连接（不区分是否满电）
    let isPresent: Bool       // 是否存在电池源

    /// 按所选来源取瞬时功率（绝对值）
    func watts(for metric: PowerMetric) -> Double {
        switch metric {
        case .battery: return batteryWatts
        case .adapter: return adapterWatts
        case .system: return systemWatts
        }
    }
}

enum PowerMonitor {

    /// 是否有电池（台式机 Mac Mini/Studio/Pro 返回 false）
    static var hasBattery: Bool {
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef]
        else { return false }
        for source in sources {
            guard let desc = IOPSGetPowerSourceDescription(blob, source)?.takeUnretainedValue() as? [String: Any] else { continue }
            if let type = desc[kIOPSTypeKey] as? String, type == kIOPSInternalBatteryType {
                return true
            }
        }
        return false
    }

    /// 从 AppleSmartBattery 的 PowerTelemetryData 读取整机/适配器/电池功率（单位 mW → W）
    /// 返回带符号的电池功率：本机约定 >0 为充电（吸收），<0 为放电（输出）。
    private static func telemetryWatts() -> (batterySigned: Double, adapter: Double, systemLoad: Double)? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }

        var props: Unmanaged<CFMutableDictionary>?
        guard IORegistryEntryCreateCFProperties(service, &props, kCFAllocatorDefault, 0) == KERN_SUCCESS,
              let dict = props?.takeRetainedValue() as? [String: Any],
              let telemetry = dict["PowerTelemetryData"] as? [String: Any]
        else { return nil }

        // 这些值单位为 mW，BatteryPower 可能为负
        let batteryMW = (telemetry["BatteryPower"] as? NSNumber)?.doubleValue
        let adapterMW = (telemetry["SystemPowerIn"] as? NSNumber)?.doubleValue
        let systemMW = (telemetry["SystemLoad"] as? NSNumber)?.doubleValue

        guard batteryMW != nil || adapterMW != nil || systemMW != nil else { return nil }
        return (
            batterySigned: (batteryMW ?? 0) / 1000.0,
            adapter: abs(adapterMW ?? 0) / 1000.0,
            systemLoad: abs(systemMW ?? 0) / 1000.0
        )
    }

    static func snapshot() -> PowerSample? {
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef]
        else { return nil }

        for source in sources {
            guard let desc = IOPSGetPowerSourceDescription(blob, source)?.takeUnretainedValue() as? [String: Any] else { continue }
            // 只处理内置电池源
            if let type = desc[kIOPSTypeKey] as? String, type != kIOPSInternalBatteryType {
                continue
            }

            // Current: mA（放电为负），Voltage: mV —— 作为电池功率的回退计算
            let current = (desc[kIOPSCurrentKey] as? NSNumber)?.doubleValue ?? 0
            let voltage = (desc[kIOPSVoltageKey] as? NSNumber)?.doubleValue ?? 0
            let batteryWattsFallback = abs(current * voltage) / 1_000_000.0

            // 电量百分比：优先用系统给的 Current Capacity（配合 IsPercentage）
            let currentCap = (desc[kIOPSCurrentCapacityKey] as? NSNumber)?.doubleValue ?? 0
            let maxCap = (desc[kIOPSMaxCapacityKey] as? NSNumber)?.doubleValue ?? 100
            let percentage: Int
            if maxCap > 0 {
                percentage = Int((currentCap / maxCap * 100).rounded())
            } else {
                percentage = 0
            }

            // 充电状态：电流为正表示流入电池
            let isChargingFlag = (desc[kIOPSIsChargingKey] as? Bool) ?? (current > 0)
            // 充电器连接状态：外部电源接入（满电也算接着）
            let powerSourceState = desc[kIOPSPowerSourceStateKey] as? String
            let isAdapterConnectedFlag = powerSourceState == kIOPSACPowerValue

            // 三种功率来源：优先 AppleSmartBattery 遥测，缺失则回退
            let tel = telemetryWatts()
            // 电池功率取幅值（充/放电都显示为正）
            let batteryWatts = tel.map { abs($0.batterySigned) } ?? batteryWattsFallback
            let adapterWatts = tel?.adapter ?? 0
            // 整机实时消耗 = 适配器输入 − 电池带符号功率。
            // 本机遥测约定 BatteryPower 充电为正（吸收）、放电为负（输出）：
            //   充电时电池吸收的功率来自适配器，需从输入里扣除；
            //   放电时电池向系统补充功率，需叠加到输入上。
            // 该式恰好等于遥测里的 SystemLoad，故直接采用 SystemLoad 亦可。
            let systemWatts = tel.map { max(0, $0.adapter - $0.batterySigned) } ?? 0

            return PowerSample(
                timestamp: CFAbsoluteTimeGetCurrent(),
                batteryWatts: batteryWatts,
                adapterWatts: adapterWatts,
                systemWatts: systemWatts,
                percentage: max(0, min(100, percentage)),
                isCharging: isChargingFlag,
                isAdapterConnected: isAdapterConnectedFlag,
                isPresent: true
            )
        }

        return nil
    }

    // MARK: - Low Power Mode

    /// 当前是否处于低电量模式（读取 pmset -g）
    static func isLowPowerMode() -> Bool {
        guard let out = runCommand("/usr/bin/pmset", ["-g"]) else { return false }
        // 输出形如： lowpowermode         1
        for line in out.components(separatedBy: "\n") where line.contains("lowpowermode") {
            return line.contains("1")
        }
        return false
    }

    /// 切换低电量模式。需要管理员权限（通过 osascript 提权执行 pmset）。
    static func setLowPowerMode(_ enabled: Bool) {
        let value = enabled ? "1" : "0"
        let script = "do shell script \"pmset -a lowpowermode \(value)\" with administrator privileges"
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        task.arguments = ["-e", script]
        try? task.run()
    }

    // MARK: - Top Energy Apps

    struct EnergyApp {
        let name: String
        let cpuPercent: Double
    }

    /// 按 CPU 占用排序的耗电 App（近似“能耗”排名，取每个 App 主进程聚合）
    static func topEnergyApps(limit: Int = 5) -> [EnergyApp] {
        // ps 输出：%CPU 与 命令名。按进程名聚合累加 %CPU。
        guard let out = runCommand("/bin/ps", ["-Aceo", "%cpu,comm"]) else { return [] }
        var totals: [String: Double] = [:]
        for line in out.components(separatedBy: "\n").dropFirst() {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { continue }
            // 首个空白前是 %CPU，其余是命令名
            guard let spaceIdx = trimmed.firstIndex(of: " ") else { continue }
            let cpuStr = String(trimmed[trimmed.startIndex..<spaceIdx])
            let name = String(trimmed[trimmed.index(after: spaceIdx)...]).trimmingCharacters(in: .whitespaces)
            guard let cpu = Double(cpuStr), !name.isEmpty else { continue }
            totals[name, default: 0] += cpu
        }
        return totals
            .map { EnergyApp(name: $0.key, cpuPercent: $0.value) }
            .filter { $0.cpuPercent > 0.5 }
            .sorted { $0.cpuPercent > $1.cpuPercent }
            .prefix(limit)
            .map { $0 }
    }

    // MARK: - Shell helper

    private static func runCommand(_ path: String, _ args: [String]) -> String? {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: path)
        task.arguments = args
        let pipe = Pipe()
        task.standardOutput = pipe
        task.standardError = Pipe()
        do {
            try task.run()
        } catch {
            return nil
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit()
        return String(data: data, encoding: .utf8)
    }
}
