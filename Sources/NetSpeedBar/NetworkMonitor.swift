import Foundation
import Darwin

struct InterfaceStats {
    let name: String
    let bytesIn: UInt64
    let bytesOut: UInt64
}

struct NetworkSnapshot {
    let timestamp: CFAbsoluteTime
    let interfaces: [InterfaceStats]

    var totalBytesIn: UInt64 {
        interfaces.reduce(0) { $0 + $1.bytesIn }
    }

    var totalBytesOut: UInt64 {
        interfaces.reduce(0) { $0 + $1.bytesOut }
    }
}

final class NetworkMonitor {

    static let displayPrefixes = ["en", "bridge", "utun", "ppp", "ipsec"]

    static func snapshot() -> NetworkSnapshot {
        var mib: [Int32] = [CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0]
        var len: Int = 0

        guard sysctl(&mib, UInt32(mib.count), nil, &len, nil, 0) == 0, len > 0 else {
            return NetworkSnapshot(timestamp: CFAbsoluteTimeGetCurrent(), interfaces: [])
        }

        let buf = UnsafeMutablePointer<UInt8>.allocate(capacity: len)
        defer { buf.deallocate() }

        guard sysctl(&mib, UInt32(mib.count), buf, &len, nil, 0) == 0 else {
            return NetworkSnapshot(timestamp: CFAbsoluteTimeGetCurrent(), interfaces: [])
        }

        var interfaces: [InterfaceStats] = []
        var ptr = buf
        let end = buf.advanced(by: len)

        while ptr < end {
            let msgHdr = ptr.withMemoryRebound(to: if_msghdr.self, capacity: 1) { $0 }
            let msgLen = Int(msgHdr.pointee.ifm_msglen)
            guard msgLen > 0 else { break }

            if Int32(msgHdr.pointee.ifm_type) == RTM_IFINFO2 {
                let ifm2 = ptr.withMemoryRebound(to: if_msghdr2.self, capacity: 1) { $0.pointee }
                let data = ifm2.ifm_data

                var nameBuf = [CChar](repeating: 0, count: Int(IFNAMSIZ))
                if if_indextoname(UInt32(ifm2.ifm_index), &nameBuf) != nil {
                    let name = String(cString: nameBuf)
                    let stats = InterfaceStats(
                        name: name,
                        bytesIn: UInt64(data.ifi_ibytes),
                        bytesOut: UInt64(data.ifi_obytes)
                    )
                    interfaces.append(stats)
                }
            }

            ptr = ptr.advanced(by: msgLen)
        }

        return NetworkSnapshot(timestamp: CFAbsoluteTimeGetCurrent(), interfaces: interfaces)
    }

    static func isDisplayInterface(_ name: String) -> Bool {
        displayPrefixes.contains { name.hasPrefix($0) }
    }
}
