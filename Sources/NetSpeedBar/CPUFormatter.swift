import Foundation

enum CPUFormatter {

    static func formatCPU(_ percentage: Double) -> String {
        String(format: "%3.0f%%", min(percentage, 100))
    }
}
