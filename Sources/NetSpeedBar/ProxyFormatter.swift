import Foundation

/// 把字节/秒格式化为紧凑的速率字符串（复用网速组件的风格）
enum ProxyFormatter {

    static func rate(_ bytesPerSec: Double) -> String {
        let bitsPerSec = bytesPerSec * 8
        return "\(value(bytesPerSec))\(unit(bitsPerSec))"
    }

    /// 数值部分（保留菜单栏紧凑度）。decimals < 0 → 自动精度（3 字符、封顶 999）。
    static func value(_ bytesPerSec: Double, decimals: Int = 1) -> String {
        let kb = bytesPerSec / 1024
        let mb = kb / 1024
        let v: Double = mb >= 1 ? mb : (kb >= 1 ? kb : 0.0)
        if decimals < 0 { return formatAutoPrecision(v) }
        return String(format: "%.\(max(0, min(decimals, 3)))f", v)
    }

    static func unit(_ bitsPerSec: Double) -> String {
        // 用字节口径判断单位
        let bytesPerSec = bitsPerSec / 8
        let kb = bytesPerSec / 1024
        let mb = kb / 1024
        if mb >= 1 { return "M/s" }
        if kb >= 1 { return "K/s" }
        return "B/s"
    }

    /// 总量（bytes）人类可读
    static func bytes(_ bytes: Double) -> String {
        let units = ["B", "KB", "MB", "GB", "TB"]
        var value = bytes
        var idx = 0
        while value >= 1024 && idx < units.count - 1 {
            value /= 1024; idx += 1
        }
        return String(format: value >= 100 || idx == 0 ? "%.0f %@" : "%.2f %@", value, units[idx])
    }
}
