import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {

    private var statusBarController: StatusBarController!

    func applicationDidFinishLaunching(_ notification: Notification) {
        Settings.shared.registerDefaults()
        // 应用用户设置的系统菜单栏项间距（写入全局域，供本进程状态项生效）
        Settings.applySystemItemSpacing(Settings.shared.systemItemSpacing)
        statusBarController = StatusBarController()

        // 启动后延迟 3 秒后台静默检查更新，避免与应用启动阶段抢占网络与主线程
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) {
            AppUpdater.shared.checkForUpdates(interactive: false)
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        statusBarController?.shutdown()
    }
}
