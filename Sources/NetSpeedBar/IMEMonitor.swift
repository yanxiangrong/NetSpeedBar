import Foundation
import Carbon
import AppKit

/// 一个可选中的输入法（键盘布局 / 输入源）
struct IMESource {
    let id: String          // input source ID，如 "com.apple.keylayout.ABC"
    let localizedName: String
    let shortName: String   // 菜单栏用的简短名/缩写
    let isSelectable: Bool
    let ref: TISInputSource
}

/// 当前输入法快照
struct IMESample {
    let timestamp: CFAbsoluteTime
    let id: String
    let localizedName: String
    let shortName: String
    let isCJK: Bool
}

/// 通过 Carbon Text Input Sources API 读取/切换输入法，并监听系统输入法切换事件。
enum IMEMonitor {

    // MARK: - Read

    static func snapshot() -> IMESample? {
        guard let source = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue() else { return nil }
        let id = property(source, kTISPropertyInputSourceID) ?? ""
        let name = property(source, kTISPropertyLocalizedName) ?? id
        return IMESample(
            timestamp: CFAbsoluteTimeGetCurrent(),
            id: id,
            localizedName: name,
            shortName: shortName(for: id, localizedName: name),
            isCJK: isCJK(id: id)
        )
    }

    /// 当前输入源的系统图标（与系统菜单栏一致）。可能为空。
    static func currentIconImage() -> NSImage? {
        guard let source = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue() else { return nil }
        return iconImage(for: source)
    }

    /// 读取某个输入源的系统图标：优先 IconImageURL，回退 IconRef。
    static func iconImage(for source: TISInputSource) -> NSImage? {
        if let ptr = TISGetInputSourceProperty(source, kTISPropertyIconImageURL) {
            let url = Unmanaged<CFURL>.fromOpaque(ptr).takeUnretainedValue() as URL
            if let img = NSImage(contentsOf: url) { return img }
            // 有些输入源提供的是不带扩展名/多分辨率的 URL，尝试同目录 .tiff/.png
            for ext in ["tiff", "png", "icns"] {
                let alt = url.deletingPathExtension().appendingPathExtension(ext)
                if let img = NSImage(contentsOf: alt) { return img }
            }
        }
        return nil
    }

    /// 列出所有可选中的键盘输入源（可用于切换菜单）
    static func selectableSources() -> [IMESource] {
        let filter: [CFString: Any] = [
            kTISPropertyInputSourceCategory: kTISCategoryKeyboardInputSource as Any
        ]
        guard let cfList = TISCreateInputSourceList(filter as CFDictionary, false)?.takeRetainedValue() else { return [] }
        let count = CFArrayGetCount(cfList)
        var result: [IMESource] = []
        for i in 0..<count {
            let raw = CFArrayGetValueAtIndex(cfList, i)
            let source = unsafeBitCast(raw, to: TISInputSource.self)
            let selectable = boolProperty(source, kTISPropertyInputSourceIsSelectCapable)
            let enabled = boolProperty(source, kTISPropertyInputSourceIsEnabled)
            guard selectable && enabled else { continue }
            let id = property(source, kTISPropertyInputSourceID) ?? ""
            let name = property(source, kTISPropertyLocalizedName) ?? id
            result.append(IMESource(
                id: id,
                localizedName: name,
                shortName: shortName(for: id, localizedName: name),
                isSelectable: true,
                ref: source
            ))
        }
        return result
    }

    // MARK: - Write

    @discardableResult
    static func select(_ source: IMESource) -> Bool {
        return TISSelectInputSource(source.ref) == noErr
    }
    /// 在已启用的可选输入源之间循环切换到下一个
    @discardableResult
    static func selectNext() -> Bool {
        let sources = selectableSources()
        guard sources.count > 1 else { return false }
        let currentID = snapshot()?.id
        let idx = sources.firstIndex(where: { $0.id == currentID }) ?? -1
        let next = sources[(idx + 1) % sources.count]
        return select(next)
    }

    // MARK: - Helpers

    private static func property(_ source: TISInputSource, _ key: CFString) -> String? {
        guard let ptr = TISGetInputSourceProperty(source, key) else { return nil }
        let cf = Unmanaged<CFString>.fromOpaque(ptr).takeUnretainedValue()
        return cf as String
    }

    private static func boolProperty(_ source: TISInputSource, _ key: CFString) -> Bool {
        guard let ptr = TISGetInputSourceProperty(source, key) else { return false }
        let cf = Unmanaged<CFBoolean>.fromOpaque(ptr).takeUnretainedValue()
        return CFBooleanGetValue(cf)
    }

    private static func isCJK(id: String) -> Bool {
        let lower = id.lowercased()
        return lower.contains("pinyin") || lower.contains("chinese") || lower.contains("shuangpin")
            || lower.contains("wubi") || lower.contains("cangjie") || lower.contains("zhuyin")
            || lower.contains("japanese") || lower.contains("kotoeri") || lower.contains(".inputmethod.")
            || lower.contains("korean") || lower.contains("hangul") || lower.contains("tcim") || lower.contains("scim")
    }

    /// 生成用于菜单栏的简短标识
    private static func shortName(for id: String, localizedName: String) -> String {
        let lower = id.lowercased()
        if lower.contains("keylayout.abc") || lower.contains("keylayout.us") || lower.contains(".us") {
            return "A"
        }
        if lower.contains("pinyin") || lower.contains("shuangpin") { return "拼" }
        if lower.contains("wubi") { return "五" }
        if lower.contains("cangjie") { return "倉" }
        if lower.contains("zhuyin") { return "注" }
        if lower.contains("chinese") || lower.contains("tcim") || lower.contains("scim") { return "中" }
        if lower.contains("japanese") || lower.contains("kotoeri") { return "あ" }
        if lower.contains("korean") || lower.contains("hangul") { return "한" }
        // 回退：本地化名首字符
        return String(localizedName.prefix(2))
    }

    // MARK: - Palettes (Emoji & Keyboard Viewer)

    /// 打开“表情与符号”面板（等同菜单“显示表情与符号”）
    static func showEmojiPalette() {
        NSApp.orderFrontCharacterPalette(nil)
    }

    /// 打开“键盘检视器”（虚拟键盘）。通过选中对应的 palette 输入源实现。
    @discardableResult
    static func showKeyboardViewer() -> Bool {
        let filter: [CFString: Any] = [
            kTISPropertyInputSourceType: kTISTypeKeyboardViewer as Any
        ]
        guard let cfList = TISCreateInputSourceList(filter as CFDictionary, false)?.takeRetainedValue(),
              CFArrayGetCount(cfList) > 0 else { return false }
        let raw = CFArrayGetValueAtIndex(cfList, 0)
        let source = unsafeBitCast(raw, to: TISInputSource.self)
        return TISSelectInputSource(source) == noErr
    }

    // MARK: - Notifications

    /// 监听系统输入法切换通知，回调在主线程执行。返回一个用于注销的 token。
    static func addObserver(_ handler: @escaping () -> Void) -> NSObjectProtocol {
        let center = DistributedNotificationCenter.default()
        return center.addObserver(
            forName: NSNotification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String),
            object: nil,
            queue: .main
        ) { _ in handler() }
    }

    static func removeObserver(_ token: NSObjectProtocol) {
        DistributedNotificationCenter.default().removeObserver(token)
    }
}
