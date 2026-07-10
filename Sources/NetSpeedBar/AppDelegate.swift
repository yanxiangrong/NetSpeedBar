import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {

    private var statusBarController: StatusBarController!

    func applicationDidFinishLaunching(_ notification: Notification) {
        Settings.shared.registerDefaults()
        // 应用用户设置的系统菜单栏项间距（写入全局域，供本进程状态项生效）
        Settings.applySystemItemSpacing(Settings.shared.systemItemSpacing)
        statusBarController = StatusBarController()
    }
}
