import AppKit

/// GitHub Release 自动更新检查与安装器
final class AppUpdater {

    static let shared = AppUpdater()

    private let repoOwner = "yanxiangrong"
    private let repoName = "NetSpeedBar"
    private var isChecking = false

    struct ReleaseInfo {
        let tag: String
        let version: String
        let name: String
        let releaseNotes: String
        let htmlURL: URL
        let downloadURL: URL?
        let assetName: String?
    }

    /// 当前应用运行版本（Info.plist 中的 CFBundleShortVersionString，退化为 1.0.0）
    static var currentVersion: String {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "1.0.0"
    }

    // MARK: - 公共接口

    /// 检查更新。
    /// - Parameter interactive: 为 true 时，即使没有新版或遇到错误也会弹出对话框提示；为 false 则静默只在有新版时提示。
    func checkForUpdates(interactive: Bool) {
        guard !isChecking else { return }
        isChecking = true

        fetchLatestRelease { [weak self] result in
            guard let self = self else { return }
            self.isChecking = false

            switch result {
            case .success(let release):
                if self.isNewer(release.version, than: Self.currentVersion) {
                    self.showUpdateAvailableAlert(release: release)
                } else if interactive {
                    self.showUpToDateAlert()
                }
            case .failure(let error):
                if interactive {
                    self.showErrorAlert(error: error)
                }
            }
        }
    }

    // MARK: - 网络请求

    private func fetchLatestRelease(completion: @escaping (Result<ReleaseInfo, Error>) -> Void) {
        let urlString = "https://api.github.com/repos/\(repoOwner)/\(repoName)/releases/latest"
        guard let url = URL(string: urlString) else {
            completion(.failure(NSError(domain: "AppUpdater", code: -1, userInfo: [NSLocalizedDescriptionKey: "Invalid URL"])))
            return
        }

        var request = URLRequest(url: url)
        request.setValue("application/vnd.github.v3+json", forHTTPHeaderField: "Accept")
        request.setValue("NetSpeedBar-Updater", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 15

        URLSession.shared.dataTask(with: request) { data, response, error in
            if let error = error {
                DispatchQueue.main.async { completion(.failure(error)) }
                return
            }

            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode), let data = data else {
                let code = (response as? HTTPURLResponse)?.statusCode ?? -1
                let err = NSError(domain: "AppUpdater", code: code, userInfo: [NSLocalizedDescriptionKey: "HTTP error: \(code)"])
                DispatchQueue.main.async { completion(.failure(err)) }
                return
            }

            do {
                guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let tag = json["tag_name"] as? String,
                      let htmlURLString = json["html_url"] as? String,
                      let htmlURL = URL(string: htmlURLString) else {
                    throw NSError(domain: "AppUpdater", code: -2, userInfo: [NSLocalizedDescriptionKey: "Invalid JSON response"])
                }

                let cleanVersion = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
                let name = (json["name"] as? String) ?? tag
                let body = (json["body"] as? String) ?? ""

                // 优先寻找 macOS 的 zip asset
                var downloadURL: URL?
                var assetName: String?
                if let assets = json["assets"] as? [[String: Any]] {
                    for asset in assets {
                        if let aName = asset["name"] as? String,
                           let dlStr = asset["browser_download_url"] as? String,
                           aName.hasSuffix(".zip") {
                            assetName = aName
                            downloadURL = URL(string: dlStr)
                            if aName.localizedCaseInsensitiveContains("macOS") {
                                break
                            }
                        }
                    }
                }

                let release = ReleaseInfo(
                    tag: tag,
                    version: cleanVersion,
                    name: name,
                    releaseNotes: body,
                    htmlURL: htmlURL,
                    downloadURL: downloadURL,
                    assetName: assetName
                )
                DispatchQueue.main.async { completion(.success(release)) }
            } catch {
                DispatchQueue.main.async { completion(.failure(error)) }
            }
        }.resume()
    }

    // MARK: - 版本比对

    /// 基于语义化版本比较 v1 是否严格大于 v2
    func isNewer(_ v1: String, than v2: String) -> Bool {
        let parts1 = v1.split(separator: "-")[0].split(separator: ".").compactMap { Int($0) }
        let parts2 = v2.split(separator: "-")[0].split(separator: ".").compactMap { Int($0) }

        let count = max(parts1.count, parts2.count)
        for i in 0..<count {
            let p1 = i < parts1.count ? parts1[i] : 0
            let p2 = i < parts2.count ? parts2[i] : 0
            if p1 > p2 { return true }
            if p1 < p2 { return false }
        }
        return false
    }

    // MARK: - UI 交互

    private func showUpToDateAlert() {
        let alert = NSAlert()
        alert.messageText = L("You're up to date!")
        alert.informativeText = String(format: L("NetSpeedBar %@ is currently the newest version available."), Self.currentVersion)
        alert.alertStyle = .informational
        alert.addButton(withTitle: L("OK"))
        activateAndShow(alert)
    }

    private func showErrorAlert(error: Error) {
        let alert = NSAlert()
        alert.messageText = L("Update Check Failed")
        alert.informativeText = error.localizedDescription
        alert.alertStyle = .warning
        alert.addButton(withTitle: L("OK"))
        activateAndShow(alert)
    }

    private func showUpdateAvailableAlert(release: ReleaseInfo) {
        let alert = NSAlert()
        alert.messageText = String(format: L("NetSpeedBar %@ is available!"), release.version)

        var details = String(format: L("You are currently running version %@."), Self.currentVersion)
        if !release.releaseNotes.isEmpty {
            let notesPreview = release.releaseNotes.count > 400
                ? String(release.releaseNotes.prefix(400)) + "…"
                : release.releaseNotes
            details += "\n\n" + L("Release Notes:") + "\n" + notesPreview
        }
        alert.informativeText = details
        alert.alertStyle = .informational

        if release.downloadURL != nil {
            alert.addButton(withTitle: L("Download & Install"))
            alert.addButton(withTitle: L("View Release Page"))
            alert.addButton(withTitle: L("Later"))
        } else {
            alert.addButton(withTitle: L("View Release Page"))
            alert.addButton(withTitle: L("Later"))
        }

        activateAndShow(alert) { response in
            if release.downloadURL != nil {
                switch response {
                case .alertFirstButtonReturn:
                    self.downloadAndInstall(release: release)
                case .alertSecondButtonReturn:
                    NSWorkspace.shared.open(release.htmlURL)
                default:
                    break
                }
            } else {
                if response == .alertFirstButtonReturn {
                    NSWorkspace.shared.open(release.htmlURL)
                }
            }
        }
    }

    private func activateAndShow(_ alert: NSAlert, completion: ((NSApplication.ModalResponse) -> Void)? = nil) {
        NSApp.activate(ignoringOtherApps: true)
        let response = alert.runModal()
        completion?(response)
    }

    // MARK: - 下载与安装

    private func downloadAndInstall(release: ReleaseInfo) {
        guard let downloadURL = release.downloadURL else {
            NSWorkspace.shared.open(release.htmlURL)
            return
        }

        // 显示进度提示窗口
        let progressAlert = NSAlert()
        progressAlert.messageText = String(format: L("Downloading NetSpeedBar %@…"), release.version)
        progressAlert.informativeText = L("Please wait while the update is being downloaded.")
        let indicator = NSProgressIndicator(frame: NSRect(x: 0, y: 0, width: 280, height: 20))
        indicator.isIndeterminate = true
        indicator.startAnimation(nil)
        progressAlert.accessoryView = indicator
        progressAlert.addButton(withTitle: L("Cancel"))

        var downloadTask: URLSessionDownloadTask?
        var isCancelled = false

        let session = URLSession(configuration: .default)
        downloadTask = session.downloadTask(with: downloadURL) { [weak self] tempURL, _, error in
            guard let self = self else { return }
            DispatchQueue.main.async {
                // 关闭进度框
                if let window = NSApp.keyWindow, window.sheets.contains(where: { $0.className.contains("Alert") }) {
                    NSApp.stopModal()
                } else {
                    NSApp.stopModal()
                }

                if isCancelled { return }

                if let error = error {
                    self.showErrorAlert(error: error)
                    return
                }

                guard let tempURL = tempURL else {
                    self.showErrorAlert(error: NSError(domain: "AppUpdater", code: -3, userInfo: [NSLocalizedDescriptionKey: "Download failed"]))
                    return
                }

                self.extractAndInstall(from: tempURL, newVersion: release.version)
            }
        }

        downloadTask?.resume()

        // 模态显示进度，直到下载完成 stopModal 或用户点取消
        let res = progressAlert.runModal()
        if res == .alertFirstButtonReturn {
            isCancelled = true
            downloadTask?.cancel()
        }
    }

    private func extractAndInstall(from zipURL: URL, newVersion: String) {
        let fileManager = FileManager.default
        let tempDir = fileManager.temporaryDirectory.appendingPathComponent(UUID().uuidString)

        do {
            try fileManager.createDirectory(at: tempDir, withIntermediateDirectories: true)
        } catch {
            showErrorAlert(error: error)
            return
        }

        // 解压 zip 到 tempDir
        let ditto = Process()
        ditto.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        ditto.arguments = ["-x", "-k", zipURL.path, tempDir.path]

        do {
            try ditto.run()
            ditto.waitUntilExit()
            if ditto.terminationStatus != 0 {
                throw NSError(domain: "AppUpdater", code: Int(ditto.terminationStatus), userInfo: [NSLocalizedDescriptionKey: "Failed to unzip archive"])
            }
        } catch {
            showErrorAlert(error: error)
            try? fileManager.removeItem(at: tempDir)
            return
        }

        // 定位解压出的 NetSpeedBar.app
        let extractedAppURL = tempDir.appendingPathComponent("NetSpeedBar.app")
        guard fileManager.fileExists(atPath: extractedAppURL.path) else {
            showErrorAlert(error: NSError(domain: "AppUpdater", code: -4, userInfo: [NSLocalizedDescriptionKey: "NetSpeedBar.app not found in archive"]))
            try? fileManager.removeItem(at: tempDir)
            return
        }

        // 移除解压产物的隔离属性，避免 Gatekeeper 弹窗拦截
        let xattr = Process()
        xattr.executableURL = URL(fileURLWithPath: "/usr/bin/xattr")
        xattr.arguments = ["-dr", "com.apple.quarantine", extractedAppURL.path]
        try? xattr.run()
        xattr.waitUntilExit()

        // 当前运行应用的位置
        let currentAppURL = Bundle.main.bundleURL

        // 生成替换并重启的 bash 独立脚本，并在后台执行
        let scriptPath = tempDir.appendingPathComponent("install_and_restart.sh").path
        let currentPID = ProcessInfo.processInfo.processIdentifier

        let script = """
        #!/bin/bash
        PID=\(currentPID)
        SRC="\(extractedAppURL.path)"
        DEST="\(currentAppURL.path)"
        TEMP_DIR="\(tempDir.path)"

        # 等待宿主进程退出
        while kill -0 "$PID" 2>/dev/null; do
            sleep 0.2
        done

        # 尝试直接复制替换；若无写权限则通过 AppleScript 提权
        if rm -rf "$DEST" 2>/dev/null && cp -R "$SRC" "$DEST" 2>/dev/null; then
            xattr -dr com.apple.quarantine "$DEST" 2>/dev/null || true
            open "$DEST"
        else
            osascript -e "do shell script \\"rm -rf \\\\\\"$DEST\\\\\\" && cp -R \\\\\\"$SRC\\\\\\" \\\\\\"$DEST\\\\\\" && xattr -dr com.apple.quarantine \\\\\\"$DEST\\\\\\"\\" with administrator privileges"
            open "$DEST"
        fi

        rm -rf "$TEMP_DIR"
        """

        do {
            try script.write(toFile: scriptPath, atomically: true, encoding: .utf8)
            try fileManager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptPath)

            // 启动独立脚本
            let launcher = Process()
            launcher.executableURL = URL(fileURLWithPath: "/bin/bash")
            launcher.arguments = [scriptPath]
            try launcher.run()

            // 优雅退出当前进程
            NSApp.terminate(nil)
        } catch {
            showErrorAlert(error: error)
            try? fileManager.removeItem(at: tempDir)
        }
    }
}
