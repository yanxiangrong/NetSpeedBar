import Foundation

/// 数字整数位补齐：不足 minIntDigits 时在前面补空格右对齐（等宽字体下可实现稳定对齐）。
/// 只统计小数点前、去掉正负号后的整数部分位数；非数字（如 "--"）原样返回。
func padIntegerDigits(_ s: String, minIntDigits: Int) -> String {
    guard minIntDigits > 1 else { return s }
    var body = s
    if let first = body.first, first == "-" || first == "+" {
        body = String(body.dropFirst())
    }
    let intPart = body.split(separator: ".", maxSplits: 1, omittingEmptySubsequences: false).first ?? ""
    guard intPart.allSatisfy({ $0.isNumber }), !intPart.isEmpty else { return s }
    let digits = intPart.count
    if digits >= minIntDigits { return s }
    return String(repeating: " ", count: minIntDigits - digits) + s
}

/// 自动精度：整数部分为 1 位（<10）时显示 1 位小数；≥2 位时不显示小数。
/// 结果恒为可见 3 字符宽（不足前补空格右对齐），数值上限 999（溢出封顶）。
/// 负数保留符号，按绝对值套用同一规则。
func formatAutoPrecision(_ value: Double) -> String {
    let neg = value < 0
    let v = abs(value)
    let sign = neg ? "-" : ""
    // 四舍五入到 1 位小数后仍是个位数 → 显示一位小数（"0.0".."9.9"）
    if (v * 10).rounded() / 10 < 10 {
        return sign + String(format: "%.1f", v)
    }
    // ≥10：整数显示，封顶 999；不足 3 字符前补空格（" 42" / "128" / "999"）
    let n = min(999, Int(v.rounded()))
    let s = sign + String(n)
    return s.count < 3 ? String(repeating: " ", count: 3 - s.count) + s : s
}

/// 通用数字格式化：decimals < 0 → 自动精度（3 字符、封顶 999）；否则定点小数 + 整数位补齐。
func formatNumber(_ value: Double, decimals: Int, intDigits: Int) -> String {
    if decimals < 0 { return formatAutoPrecision(value) }
    return padIntegerDigits(String(format: "%.\(max(0, min(decimals, 3)))f", value), minIntDigits: intDigits)
}

enum SpeedFormatter {

    static func formatSpeed(_ bytesPerSecond: Double) -> String {
        let kb = bytesPerSecond / 1024
        if kb < 1 {
            return String(format: "%.1f KB/s", kb)
        }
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

    private static func formatSpeedComponents(_ bytesPerSecond: Double, decimals: Int) -> (number: String, unit: String) {
        let kb = bytesPerSecond / 1024
        func fmt(_ v: Double) -> String {
            decimals < 0 ? formatAutoPrecision(v) : String(format: "%.\(max(0, min(decimals, 3)))f", v)
        }
        if kb < 1024 {
            return (fmt(kb), "KB/s")
        }
        let mb = kb / 1024
        if mb < 1024 {
            return (fmt(mb), "MB/s")
        }
        let gb = mb / 1024
        return (fmt(gb), "GB/s")
    }

    static func paddedSpeedComponents(_ bytesPerSecond: Double, decimals: Int = 1, intDigits: Int = 1) -> (number: String, unit: String) {
        let (num0, unit) = formatSpeedComponents(bytesPerSecond, decimals: decimals)
        // 整数位补齐由 intDigits 控制；上下行对齐由渲染层的列宽处理，跨帧抖动由 lockedImage 处理。
        // 不再强制补齐到固定 numberWidth/unitWidth，避免在图像边缘留下多余空白（组件间隙偏大）。
        let num = decimals < 0 ? num0 : padIntegerDigits(num0, minIntDigits: intDigits)
        return (num, unit)
    }
}
