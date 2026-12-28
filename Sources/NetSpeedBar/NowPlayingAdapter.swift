import AppKit

/// mediaremote-adapter helper 客户端。
///
/// macOS 15.4+ 的 mediaremoted 会校验调用方的 `com.apple.mediaremote.now-playing-read-access`
/// entitlement，普通第三方 App 直连 MediaRemote 私有框架拿不到 Now Playing 数据。
/// 这里改用平台二进制 `/usr/bin/perl` 运行 adapter 脚本（动态加载随包分发的
/// MediaRemoteAdapter.framework），通过 `stream` 命令以 JSON 行流式接收状态变更。
/// 所有状态在主线程维护，helper 意外退出后自动延时重启。
enum NowPlayingAdapter {

    private static let restartDelay: TimeInterval = 3

    private static let isoFormatterFractional: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    private static let isoFormatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    private static var process: Process?
    private static var stdoutHandle: FileHandle?
    private static var generation = 0
    private static var onUpdate: ((NowPlayingSample?) -> Void)?
    /// 一次性发送命令的 helper 进程（发送后状态变化经主 stream 回调自动回传）
    private static var commandProcesses: [Process] = []

    /// 向正在播放的应用发送 MediaRemote 控制命令。
    /// command 取值见 MRACommand：kMRATogglePlayPause=2、kMRAPreviousTrack=5、kMRANextTrack=4 等。
    static func send(command: Int) {
        guard isAvailable, let paths = helperPaths else { return }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
        p.arguments = [paths.script, paths.framework, "send", "\(command)"]
        p.standardOutput = Pipe()
        p.standardError = Pipe()
        commandProcesses.append(p)
        p.terminationHandler = { proc in
            DispatchQueue.main.async {
                commandProcesses.removeAll { $0 === proc }
            }
        }
        do {
            try p.run()
        } catch {
            NSLog("NowPlayingAdapter: send command %d failed: %@", command, error.localizedDescription)
            commandProcesses.removeAll { $0 === p }
        }
    }

    private static var lineBuffer = Data()
    private static var state: [String: Any] = [:]
    private static var artworkImage: NSImage?
    private static var artworkKey: String?
    private static var lastElapsedKey: String?
    private static var lastElapsedAnchorTimestamp: CFAbsoluteTime = 0

    // 播放时钟防抖锚点：Chrome 等播放器会周期性推送延迟 150~400ms 的 timestamp，
    // 若直接覆盖锚点会导致进度与 LRC 卡拉 OK 在句中突然回退或前跳。
    private static var stableClockTrackKey: String?
    private static var stableClockRate: Double = 0
    private static var stableClockTimestamp: CFAbsoluteTime = 0
    private static var stableClockElapsed: Double = 0
    private static var pendingDriftCount: Int = 0
    private static var pendingDriftSign: Int = 0

    private static var helperPaths: (script: String, framework: String)? {
        guard let base = Bundle.main.resourceURL?.appendingPathComponent("mediaremote-adapter") else { return nil }
        let script = base.appendingPathComponent("mediaremote-adapter.pl").path
        let framework = base.appendingPathComponent("MediaRemoteAdapter.framework").path
        guard FileManager.default.fileExists(atPath: script),
              FileManager.default.fileExists(atPath: framework + "/MediaRemoteAdapter")
        else { return nil }
        return (script, framework)
    }

    /// perl 与随包 helper 资源是否齐备
    static var isAvailable: Bool {
        FileManager.default.isExecutableFile(atPath: "/usr/bin/perl") && helperPaths != nil
    }

    // MARK: - 生命周期

    /// 启动（或复用已在运行的）helper；状态变更在主线程回调。资源缺失时静默不启动。
    static func start(onUpdate: @escaping (NowPlayingSample?) -> Void) {
        if let p = process, p.isRunning {
            self.onUpdate = onUpdate
            return
        }
        stop()
        guard isAvailable, let paths = helperPaths else { return }
        generation += 1
        self.onUpdate = onUpdate
        spawn(paths: paths, generation: generation)
    }

    /// 停止 helper 并丢弃未消费的更新。
    static func stop() {
        generation += 1
        onUpdate = nil
        lineBuffer.removeAll()
        state = [:]
        artworkImage = nil
        artworkKey = nil
        lastElapsedKey = nil
        lastElapsedAnchorTimestamp = 0
        stableClockTrackKey = nil
        stableClockRate = 0
        stableClockTimestamp = 0
        stableClockElapsed = 0
        pendingDriftCount = 0
        pendingDriftSign = 0
        stdoutHandle?.readabilityHandler = nil
        stdoutHandle = nil
        let p = process
        process = nil
        p?.terminate()
    }

    // MARK: - Helper 进程

    private static func spawn(paths: (script: String, framework: String), generation gen: Int) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
        p.arguments = [paths.script, paths.framework, "stream", "--debounce=150", "--micros"]
        let out = Pipe()
        let err = Pipe()
        p.standardOutput = out
        p.standardError = err
        p.terminationHandler = { proc in
            DispatchQueue.main.async { handleTermination(proc, generation: gen) }
        }
        do {
            try p.run()
        } catch {
            NSLog("NowPlayingAdapter: failed to start helper: %@", error.localizedDescription)
            return
        }
        NSLog("NowPlayingAdapter: helper started pid=%d", p.processIdentifier)
        process = p

        let oh = out.fileHandleForReading
        stdoutHandle = oh
        oh.readabilityHandler = { h in
            let data = h.availableData
            if data.isEmpty {
                h.readabilityHandler = nil
                return
            }
            DispatchQueue.main.async { handleStdout(data, generation: gen) }
        }
        err.fileHandleForReading.readabilityHandler = { h in
            let data = h.availableData
            if data.isEmpty {
                h.readabilityHandler = nil
                return
            }
            guard let text = String(data: data, encoding: .utf8) else { return }
            DispatchQueue.main.async {
                guard gen == generation else { return }
                for line in text.split(separator: "\n") where !line.isEmpty {
                    NSLog("NowPlayingAdapter: helper: %@", String(line))
                }
            }
        }
    }

    private static func handleTermination(_ proc: Process, generation gen: Int) {
        guard gen == generation, process === proc else { return }
        stdoutHandle?.readabilityHandler = nil
        stdoutHandle = nil
        process = nil
        lineBuffer.removeAll()
        NSLog("NowPlayingAdapter: helper exited (status=%d), restarting in %.0fs",
              proc.terminationStatus, restartDelay)
        DispatchQueue.main.asyncAfter(deadline: .now() + restartDelay) {
            guard gen == generation, isAvailable, let paths = helperPaths else { return }
            spawn(paths: paths, generation: gen)
        }
    }

    // MARK: - 输出解析

    private static func handleStdout(_ data: Data, generation gen: Int) {
        guard gen == generation else { return }
        let t0 = CFAbsoluteTimeGetCurrent()
        lineBuffer.append(data)
        while let nl = lineBuffer.firstIndex(of: 0x0A) {
            let line = Data(lineBuffer[lineBuffer.startIndex..<nl])
            lineBuffer.removeSubrange(lineBuffer.startIndex...nl)
            guard !line.isEmpty else { continue }
            handleLine(line, generation: gen)
        }
        let ms = (CFAbsoluteTimeGetCurrent() - t0) * 1000
        if ms > 30 {
            NSLog("NetSpeedBar: slow adapter stdout %.1fms (%d bytes)",
                  ms, Int32(data.count))
        }
    }

    private static func handleLine(_ data: Data, generation gen: Int) {
        guard gen == generation else { return }
        guard let obj = try? JSONSerialization.jsonObject(with: data) else {
            let preview = String(data: data.prefix(200), encoding: .utf8) ?? "?"
            NSLog("NowPlayingAdapter: unparseable line: %@", preview)
            return
        }
        if obj is NSNull {
            state = [:]
            clearArtwork()
            emit(nil, generation: gen)
            return
        }
        guard let dict = obj as? [String: Any],
              let payload = dict["payload"] as? [String: Any]
        else { return }

        if (dict["diff"] as? Bool) == true {
            for (key, value) in payload {
                if value is NSNull {
                    state.removeValue(forKey: key)
                } else {
                    state[key] = value
                }
            }
        } else {
            state = payload
        }
        updateArtworkCache()
        emit(composeSample(), generation: gen)
    }

    private static func updateArtworkCache() {
        if let b64 = state["artworkData"] as? String {
            guard b64 != artworkKey else { return }
            artworkKey = b64
            artworkImage = nil
            let key = b64
            let gen = generation
            // 解码 + 缩放放到后台线程：否则大图会在主线程（菜单栏/菜单首次绘制）才解码，
            // 表现为点击菜单卡顿
            DispatchQueue.global(qos: .userInitiated).async {
                let t0 = CFAbsoluteTimeGetCurrent()
                let img = Data(base64Encoded: key).flatMap(makeDisplayArtwork)
                let ms = (CFAbsoluteTimeGetCurrent() - t0) * 1000
                if ms > 30 {
                    NSLog("NetSpeedBar: artwork decode off-main %.1fms", ms)
                }
                DispatchQueue.main.async {
                    guard gen == generation, artworkKey == key else { return }
                    artworkImage = img
                    emit(composeSample(), generation: gen)
                }
            }
        } else {
            clearArtwork()
        }
    }

    /// 后台栅格化封面：强制完成 JPEG/PNG 解码，并缩到菜单实际用到的尺寸以内。
    private static func makeDisplayArtwork(_ data: Data) -> NSImage? {
        guard let src = NSImage(data: data) else { return nil }
        let size = src.size
        guard size.width >= 1, size.height >= 1 else { return src }
        let maxDim: CGFloat = 512
        let scale = min(1, maxDim / max(size.width, size.height))
        let target = NSSize(width: max(1, (size.width * scale).rounded()),
                            height: max(1, (size.height * scale).rounded()))
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil,
                                         pixelsWide: Int(target.width),
                                         pixelsHigh: Int(target.height),
                                         bitsPerSample: 8,
                                         samplesPerPixel: 4,
                                         hasAlpha: true,
                                         isPlanar: false,
                                         colorSpaceName: .deviceRGB,
                                         bytesPerRow: 0,
                                         bitsPerPixel: 0)
        else { return src }
        rep.size = target
        NSGraphicsContext.saveGraphicsState()
        if let ctx = NSGraphicsContext(bitmapImageRep: rep) {
            NSGraphicsContext.current = ctx
            src.draw(in: NSRect(origin: .zero, size: target))
        }
        NSGraphicsContext.restoreGraphicsState()
        let out = NSImage(size: target)
        out.addRepresentation(rep)
        return out
    }

    private static func clearArtwork() {
        artworkKey = nil
        artworkImage = nil
    }

    private static func composeSample() -> NowPlayingSample? {
        guard !state.isEmpty,
              let title = state["title"] as? String, !title.isEmpty
        else { return nil }

        let artist = state["artist"] as? String ?? ""
        let album = state["album"] as? String ?? ""
        let duration: Double
        if let dm = (state["durationMicros"] as? NSNumber)?.doubleValue {
            duration = dm / 1_000_000.0
        } else {
            duration = (state["duration"] as? NSNumber)?.doubleValue ?? 0
        }
        let elapsed: Double
        if let em = (state["elapsedTimeMicros"] as? NSNumber)?.doubleValue {
            elapsed = em / 1_000_000.0
        } else {
            elapsed = (state["elapsedTime"] as? NSNumber)?.doubleValue ?? 0
        }
        let isPlaying = jsonBool(state["playing"]) ?? false
        let rate = (state["playbackRate"] as? NSNumber)?.doubleValue ?? (isPlaying ? 1 : 0)

        // 优先使用 --micros 的微秒级 timestampEpochMicros；其次兼容 ISO8601（含小数秒）；
        // 若均缺失，按 (title|elapsed|playing) 缓存锚点时间，避免无关 diff/封面解码把进度往回拽。
        let timestamp: CFAbsoluteTime
        if let tm = (state["timestampEpochMicros"] as? NSNumber)?.doubleValue {
            timestamp = (tm / 1_000_000.0) - 978307200.0
            lastElapsedKey = nil
        } else if let str = state["timestamp"] as? String,
                  let date = isoFormatterFractional.date(from: str) ?? isoFormatter.date(from: str) {
            timestamp = date.timeIntervalSinceReferenceDate
            lastElapsedKey = nil
        } else if let epoch = (state["timestamp"] as? NSNumber)?.doubleValue {
            timestamp = epoch - 978307200.0
            lastElapsedKey = nil
        } else {
            let key = "\(title)|\(elapsed)|\(isPlaying ? 1 : 0)"
            if key == lastElapsedKey, lastElapsedAnchorTimestamp > 0 {
                timestamp = lastElapsedAnchorTimestamp
            } else {
                let now = CFAbsoluteTimeGetCurrent()
                lastElapsedKey = key
                lastElapsedAnchorTimestamp = now
                timestamp = now
            }
        }

        var pid: Int32 = 0
        if let n = state["processIdentifier"] as? NSNumber {
            pid = n.int32Value
        } else if let bid = state["bundleIdentifier"] as? String {
            pid = NSRunningApplication.runningApplications(withBundleIdentifier: bid).first?.processIdentifier ?? 0
        }
        let appName = (pid > 0 ? NSRunningApplication(processIdentifier: pid)?.localizedName : nil)
            ?? state["bundleIdentifier"] as? String
            ?? ""

        let clockTrackKey = "\(title)|\(artist)|\(duration)"
        let finalTimestamp: CFAbsoluteTime
        let finalElapsed: Double
        if isPlaying, rate > 0.01 {
            if stableClockTrackKey == clockTrackKey, abs(stableClockRate - rate) < 0.01 {
                let expected = stableClockElapsed + (timestamp - stableClockTimestamp) * rate
                let err = elapsed - expected
                if abs(err) >= 0.8 {
                    // 真实 seek（>= 0.8s）：立即重建锚点
                    stableClockTimestamp = timestamp
                    stableClockElapsed = elapsed
                    pendingDriftCount = 0
                    pendingDriftSign = 0
                } else if abs(err) >= 0.08 {
                    let sign = err > 0 ? 1 : -1
                    if sign == pendingDriftSign {
                        pendingDriftCount += 1
                    } else {
                        pendingDriftSign = sign
                        pendingDriftCount = 1
                    }
                    // 连续 3 次同向偏差才认为是真实漂移/缓冲卡顿，平滑修正 25%；单次尖峰直接忽略
                    if pendingDriftCount >= 3 {
                        let corrected = expected + err * 0.25
                        stableClockTimestamp = timestamp
                        stableClockElapsed = corrected
                        pendingDriftCount = 0
                        pendingDriftSign = 0
                    }
                } else {
                    pendingDriftCount = 0
                    pendingDriftSign = 0
                }
                finalTimestamp = stableClockTimestamp
                finalElapsed = stableClockElapsed
            } else {
                stableClockTrackKey = clockTrackKey
                stableClockRate = rate
                stableClockTimestamp = timestamp
                stableClockElapsed = elapsed
                pendingDriftCount = 0
                pendingDriftSign = 0
                finalTimestamp = timestamp
                finalElapsed = elapsed
            }
        } else {
            stableClockTrackKey = nil
            stableClockRate = 0
            pendingDriftCount = 0
            pendingDriftSign = 0
            finalTimestamp = timestamp
            finalElapsed = elapsed
        }

        return NowPlayingSample(
            timestamp: finalTimestamp,
            title: title,
            artist: artist,
            album: album,
            artwork: artworkImage,
            duration: duration,
            elapsed: finalElapsed,
            rate: rate,
            isPlaying: isPlaying,
            appPID: pid,
            appDisplayName: appName
        )
    }

    private static func jsonBool(_ value: Any?) -> Bool? {
        if value is NSNull { return nil }
        if let b = value as? Bool { return b }
        if let n = value as? NSNumber { return n.boolValue }
        return nil
    }

    private static func emit(_ sample: NowPlayingSample?, generation gen: Int) {
        guard gen == generation else { return }
        onUpdate?(sample)
    }
}
