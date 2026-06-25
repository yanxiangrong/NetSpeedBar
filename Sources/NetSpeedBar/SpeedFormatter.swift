import Foundation

enum SpeedFormatter {

    static func formatSpeed(_ bytesPerSecond: Double) -> String {
        if bytesPerSecond < 1024 {
            return String(format: "%d B/s", Int(bytesPerSecond))
        }
        let kb = bytesPerSecond / 1024
        if kb < 100 {
            return String(format: "%.1f KB/s", kb)
        }
        if kb < 1024 {
            return String(format: "%d KB/s", Int(kb))
        }
        let mb = kb / 1024
        if mb < 100 {
            return String(format: "%.1f MB/s", mb)
        }
        if mb < 1024 {
            return String(format: "%d MB/s", Int(mb))
        }
        let gb = mb / 1024
        return String(format: "%.1f GB/s", gb)
    }

    static func formatBytes(_ bytes: UInt64) -> String {
        let b = Double(bytes)
        if b < 1024 {
            return String(format: "%d B", Int(b))
        }
        let kb = b / 1024
        if kb < 1024 {
            return String(format: "%.1f KB", kb)
        }
        let mb = kb / 1024
        if mb < 1024 {
            return String(format: "%.1f MB", mb)
        }
        let gb = mb / 1024
        if gb < 1024 {
            return String(format: "%.2f GB", gb)
        }
        let tb = gb / 1024
        return String(format: "%.2f TB", tb)
    }

    private static let numberWidth = 4
    private static let unitWidth = 4

    private static func formatSpeedComponents(_ bytesPerSecond: Double) -> (number: String, unit: String) {
        if bytesPerSecond < 1024 {
            return (String(format: "%d", Int(bytesPerSecond)), "B/s")
        }
        let kb = bytesPerSecond / 1024
        if kb < 100 {
            return (String(format: "%.1f", kb), "KB/s")
        }
        if kb < 1024 {
            return (String(format: "%d", Int(kb)), "KB/s")
        }
        let mb = kb / 1024
        if mb < 100 {
            return (String(format: "%.1f", mb), "MB/s")
        }
        if mb < 1024 {
            return (String(format: "%d", Int(mb)), "MB/s")
        }
        let gb = mb / 1024
        return (String(format: "%.1f", gb), "GB/s")
    }

    static func formatSpeedPadded(_ bytesPerSecond: Double) -> String {
        let (num, unit) = formatSpeedComponents(bytesPerSecond)
        let paddedNum = num.count < numberWidth
            ? String(repeating: " ", count: numberWidth - num.count) + num
            : num
        let paddedUnit = unit.count < unitWidth
            ? String(repeating: " ", count: unitWidth - unit.count) + unit
            : unit
        return "\(paddedNum) \(paddedUnit)"
    }
}
