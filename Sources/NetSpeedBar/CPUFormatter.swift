import Foundation

enum CPUFormatter {

    static func formatCPU(_ percentage: Double) -> String {
        String(format: "%3.0f%%", min(percentage, 100))
    }

    /// 仅数字部分（不含 %），按指定小数位格式化
    static func formatCPUNumber(_ percentage: Double, decimals: Int) -> String {
        let d = max(0, min(decimals, 3))
        return String(format: "%.\(d)f", min(percentage, 100))
    }
}
