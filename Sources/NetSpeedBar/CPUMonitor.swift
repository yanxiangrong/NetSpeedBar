import Foundation
import Darwin

struct CPUSnapshot {
    let timestamp: CFAbsoluteTime
    let user: UInt64
    let system: UInt64
    let idle: UInt64
    let nice: UInt64
}

struct PerCoreCPUSnapshot {
    let timestamp: CFAbsoluteTime
    let cores: [(user: UInt64, system: UInt64, idle: UInt64, nice: UInt64)]
}

enum CPUMonitor {

    static func snapshot() -> CPUSnapshot? {
        let host = mach_host_self()
        var info = host_cpu_load_info_data_t()
        var count = mach_msg_type_number_t(
            MemoryLayout<host_cpu_load_info_data_t>.stride / MemoryLayout<integer_t>.stride
        )
        let result = withUnsafeMutablePointer(to: &info) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPtr in
                host_statistics(host, HOST_CPU_LOAD_INFO, intPtr, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        return CPUSnapshot(
            timestamp: CFAbsoluteTimeGetCurrent(),
            user: UInt64(info.cpu_ticks.0),
            system: UInt64(info.cpu_ticks.1),
            idle: UInt64(info.cpu_ticks.2),
            nice: UInt64(info.cpu_ticks.3)
        )
    }

    static func perCoreSnapshot() -> PerCoreCPUSnapshot? {
        let host = mach_host_self()
        var cpuCount: natural_t = 0
        var cpuInfo: processor_info_array_t?
        var cpuInfoCount: mach_msg_type_number_t = 0

        let result = host_processor_info(host, PROCESSOR_CPU_LOAD_INFO, &cpuCount, &cpuInfo, &cpuInfoCount)
        guard result == KERN_SUCCESS, let info = cpuInfo else { return nil }

        var cores: [(user: UInt64, system: UInt64, idle: UInt64, nice: UInt64)] = []
        for i in 0..<Int(cpuCount) {
            let base = i * Int(CPU_STATE_MAX)
            cores.append((
                user: UInt64(info[base + Int(CPU_STATE_USER)]),
                system: UInt64(info[base + Int(CPU_STATE_SYSTEM)]),
                idle: UInt64(info[base + Int(CPU_STATE_IDLE)]),
                nice: UInt64(info[base + Int(CPU_STATE_NICE)])
            ))
        }

        vm_deallocate(mach_task_self_, vm_address_t(bitPattern: info), vm_size_t(cpuInfoCount) * vm_size_t(MemoryLayout<integer_t>.stride))

        return PerCoreCPUSnapshot(timestamp: CFAbsoluteTimeGetCurrent(), cores: cores)
    }

    static func perCoreUsage(previous: PerCoreCPUSnapshot, current: PerCoreCPUSnapshot) -> [Double] {
        let count = min(previous.cores.count, current.cores.count)
        var usages: [Double] = []
        for i in 0..<count {
            let prev = previous.cores[i]
            let cur = current.cores[i]
            let dUser = cur.user - prev.user
            let dSystem = cur.system - prev.system
            let dIdle = cur.idle - prev.idle
            let dNice = cur.nice - prev.nice
            let total = dUser + dSystem + dIdle + dNice
            if total > 0 {
                usages.append(Double(dUser + dSystem + dNice) / Double(total) * 100)
            } else {
                usages.append(0)
            }
        }
        return usages
    }

    struct CoreTopology {
        let pCoreCount: Int
        let eCoreCount: Int
    }

    static let topology: CoreTopology = {
        var pCount = 0
        var eCount = 0
        var size = 0

        if sysctlbyname("hw.perflevel0.logicalcpu", nil, &size, nil, 0) == 0 {
            var val = 0
            sysctlbyname("hw.perflevel0.logicalcpu", &val, &size, nil, 0)
            pCount = val
        }
        if sysctlbyname("hw.perflevel1.logicalcpu", nil, &size, nil, 0) == 0 {
            var val = 0
            sysctlbyname("hw.perflevel1.logicalcpu", &val, &size, nil, 0)
            eCount = val
        }

        return CoreTopology(pCoreCount: pCount, eCoreCount: eCount)
    }()

    static var hasHeterogeneousCores: Bool {
        topology.pCoreCount > 0 && topology.eCoreCount > 0
    }

    static func usage(previous: CPUSnapshot, current: CPUSnapshot) -> Double {
        let dUser = current.user - previous.user
        let dSystem = current.system - previous.system
        let dIdle = current.idle - previous.idle
        let dNice = current.nice - previous.nice
        let total = dUser + dSystem + dIdle + dNice
        guard total > 0 else { return 0 }
        return Double(dUser + dSystem + dNice) / Double(total) * 100
    }
}
