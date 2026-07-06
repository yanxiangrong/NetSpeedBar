import Foundation

/// 时钟格式化：根据设置开关拼装 dateFormat，或使用自定义格式串。
/// DateFormatter 创建昂贵，缓存实例，仅在设置变化时 rebuild。
final class ClockFormatter {

    private let formatter = DateFormatter()
    private var cachedFormat: String = ""

    init() {
        formatter.locale = Locale.autoupdatingCurrent
        formatter.calendar = Calendar.autoupdatingCurrent
        rebuild()
    }

    /// 设置变化时调用，重新计算 dateFormat
    func rebuild() {
        formatter.dateFormat = Self.buildFormat()
        cachedFormat = formatter.dateFormat
    }

    /// 拼装 Unicode dateFormat 字符串（不含闪烁处理）
    static func buildFormat() -> String {
        let s = Settings.shared
        let custom = s.clockCustomFormat.trimmingCharacters(in: .whitespaces)
        if !custom.isEmpty {
            return custom
        }

        // 时间部分
        var timeFmt = s.clockUse24Hour ? "HH:mm" : "h:mm"
        if s.clockShowSeconds {
            timeFmt += ":ss"
        }
        if !s.clockUse24Hour && s.clockShowAMPM {
            timeFmt += " a"
        }

        // 日期/星期部分
        var datePieces: [String] = []
        if s.clockShowWeekday { datePieces.append("EEE") }
        if s.clockShowDate {
            // 随 locale 的月/日顺序
            let template = DateFormatter.dateFormat(fromTemplate: "Md", options: 0, locale: Locale.autoupdatingCurrent) ?? "M/d"
            datePieces.append(template)
        }

        let dateFmt = datePieces.joined(separator: " ")

        if dateFmt.isEmpty {
            return timeFmt
        }
        // 双行模式用换行符分隔日期与时间
        if s.clockLayoutStyle == .vertical {
            return "\(dateFmt)\n\(timeFmt)"
        } else {
            return "\(dateFmt) \(timeFmt)"
        }
    }

    /// 返回当前时间的显示文本；flashOff=true 时把分隔符 ":" 替换为空格（闪烁）
    func string(from date: Date, flashOff: Bool) -> String {
        var text = formatter.string(from: date)
        if text.isEmpty {
            // 自定义格式非法兜底：回退到简单时间
            let fallback = DateFormatter()
            fallback.locale = Locale.autoupdatingCurrent
            fallback.dateFormat = "HH:mm"
            text = fallback.string(from: date)
        }
        if flashOff {
            text = text.replacingOccurrences(of: ":", with: " ")
        }
        return text
    }

    /// 预览文本（用于设置面板）
    static func previewText() -> String {
        let f = ClockFormatter()
        return f.string(from: Date(), flashOff: false)
    }
}
