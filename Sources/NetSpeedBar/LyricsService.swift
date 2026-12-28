import Foundation
import Network

extension Notification.Name {
    static let lyricsServerStatusDidChange = Notification.Name("LyricsServerStatusDidChange")
}

/// 单行时间轴歌词
struct LRCLine: Equatable {
    let time: TimeInterval
    let text: String
}

/// LRC 歌词解析器（支持 [mm:ss.xx]、[mm:ss.xxx]、[mm:ss:xx]、[mm:ss]、同行多时间戳、[offset:±ms]）
enum LRCParser {
    private static let timestampRegex = try! NSRegularExpression(pattern: #"\[(\d{1,3}):(\d{2})(?:[.:](\d{1,3}))?\]"#)
    private static let offsetRegex = try! NSRegularExpression(pattern: #"\[offset:([+-]?\d+)\]"#, options: [.caseInsensitive])
    private static let metadataPrefixes = ["ti:", "ar:", "al:", "au:", "by:", "re:", "ve:", "length:", "offset:"]

    static func parse(_ raw: String) -> (lines: [LRCLine], offsetMs: Double) {
        var offsetMs: Double = 0
        var entries: [(index: Int, line: LRCLine)] = []
        var order = 0

        for rawLine in raw.components(separatedBy: .newlines) {
            let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }

            let nsLine = trimmed as NSString
            let fullRange = NSRange(location: 0, length: nsLine.length)

            if let match = offsetRegex.firstMatch(in: trimmed, range: fullRange),
               let value = Double(nsLine.substring(with: match.range(at: 1))) {
                offsetMs = value
                continue
            }

            let matches = timestampRegex.matches(in: trimmed, range: fullRange)
            guard !matches.isEmpty else {
                // 跳过元数据标签行（如 [ti:xxx]）
                if trimmed.hasPrefix("[") && trimmed.hasSuffix("]") {
                    let inner = trimmed.dropFirst().dropLast().lowercased()
                    if metadataPrefixes.contains(where: { inner.hasPrefix($0) }) {
                        continue
                    }
                }
                continue
            }

            let lastEnd = matches.last!.range.location + matches.last!.range.length
            let text = lastEnd < nsLine.length
                ? nsLine.substring(from: lastEnd).trimmingCharacters(in: .whitespaces)
                : ""

            for match in matches {
                let minStr = nsLine.substring(with: match.range(at: 1))
                let secStr = nsLine.substring(with: match.range(at: 2))
                guard let minutes = Double(minStr), let seconds = Double(secStr) else { continue }

                var fraction: Double = 0
                if match.range(at: 3).location != NSNotFound {
                    let fracStr = nsLine.substring(with: match.range(at: 3))
                    if let fracVal = Double(fracStr) {
                        switch fracStr.count {
                        case 1: fraction = fracVal / 10.0
                        case 2: fraction = fracVal / 100.0
                        default: fraction = fracVal / 1000.0
                        }
                    }
                }

                let time = minutes * 60.0 + seconds + fraction
                // 空文本时间戳保留作为占位（用于清除上一句歌词，比如间奏）
                entries.append((order, LRCLine(time: time, text: text)))
                order += 1
            }
        }

        entries.sort {
            if $0.line.time != $1.line.time {
                return $0.line.time < $1.line.time
            }
            return $0.index < $1.index
        }

        return (entries.map(\.line), offsetMs)
    }

    static func looksLikeLRC(_ text: String) -> Bool {
        let range = NSRange(location: 0, length: (text as NSString).length)
        return timestampRegex.firstMatch(in: text, range: range) != nil
    }
}

/// 当前激活歌词（含可选卡拉 OK 进度 0...1）
struct ActiveLyric: Equatable {
    let text: String
    /// 0...1；nil 表示无进度信息（整句高亮显示）
    let progress: Double?
    /// 是否由本地时间外推驱动（true 时需要定时器平滑刷新；false 表示静态值）
    let isDynamicProgress: Bool
}

/// 当前歌词状态（主线程访问）
struct LyricsStore {
    private(set) var singleLine: String?
    private(set) var singleLineProgress: Double?
    private(set) var singleLineDuration: TimeInterval?
    private(set) var singleLineStartElapsed: TimeInterval = 0
    private(set) var singleLineReceivedAt: CFAbsoluteTime = 0

    private(set) var lrcLines: [LRCLine] = []
    private(set) var lrcOffsetSeconds: TimeInterval = 0
    private(set) var trackTitleKey: String?
    private(set) var lastSampleTitleKey: String?
    private(set) var lastSampleElapsed: TimeInterval = 0
    private(set) var lastSampleIsPlaying: Bool = false
    private(set) var lastSampleRate: Double = 1.0

    /// 最近一次实际显示歌词内容变化的时间戳（用于滚动从头开始）
    private(set) var lastDisplayedText: String?
    private(set) var lastDisplayedChangedAt: CFAbsoluteTime = 0

    /// 卡拉 OK 进度平滑状态（避免多次推送/播控时钟微小偏差导致进度硬跳）
    private var smoothLineKey: String?
    private var smoothProgress: Double?
    private var smoothUpdatedAt: CFAbsoluteTime = 0

    var hasLRC: Bool { !lrcLines.isEmpty }

    private static func normalizeKey(_ title: String?) -> String? {
        guard let title = title?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty else {
            return nil
        }
        return title.lowercased()
    }

    private mutating func resetSmoothing() {
        smoothLineKey = nil
        smoothProgress = nil
        smoothUpdatedAt = 0
    }

    mutating func setSingleLine(
        _ text: String?,
        title: String?,
        progress: Double? = nil,
        elapsed: TimeInterval? = nil,
        duration: TimeInterval? = nil,
        now: CFAbsoluteTime = CFAbsoluteTimeGetCurrent()
    ) {
        let cleaned = text?.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let cleaned = cleaned, !cleaned.isEmpty else {
            clear()
            return
        }

        let normalizedTitle = Self.normalizeKey(title)
        let isSameLine = lrcLines.isEmpty
            && singleLine == cleaned
            && (normalizedTitle == nil || trackTitleKey == nil || normalizedTitle == trackTitleKey)

        lrcLines.removeAll()
        lrcOffsetSeconds = 0

        if isSameLine {
            if let titleKey = normalizedTitle {
                trackTitleKey = titleKey
            }
            if let duration = duration, duration > 0.01 {
                let targetElapsed = max(0, elapsed ?? 0)
                if let curDuration = singleLineDuration, curDuration > 0.01 {
                    let rate = lastSampleRate > 0.01 ? lastSampleRate : 1.0
                    let curElapsed = lastSampleIsPlaying
                        ? singleLineStartElapsed + max(0, (now - singleLineReceivedAt) * rate)
                        : singleLineStartElapsed
                    // 同句重复推送且偏差 < 0.25s 时直接忽略重同步，避免打断本地平滑时钟
                    if abs(targetElapsed - curElapsed) < 0.25 && abs(duration - curDuration) < 0.2 {
                        return
                    }
                }
                singleLineDuration = duration
                singleLineStartElapsed = targetElapsed
                singleLineReceivedAt = now
                singleLineProgress = nil
                return
            }
            if let progress = progress {
                let clamped = min(max(progress, 0), 1)
                let curDisplayed = smoothProgress ?? singleLineProgress
                // 忽略同句内微小的向后抖动（< 8%）
                if let prev = curDisplayed, clamped < prev && (prev - clamped) < 0.08 {
                    return
                }
                singleLineDuration = nil
                singleLineStartElapsed = 0
                singleLineReceivedAt = now
                singleLineProgress = clamped
                return
            }
            // 同句再次推送但不带进度字段时，保留现有进度状态避免闪烁
            return
        }

        singleLine = cleaned
        trackTitleKey = normalizedTitle
        resetSmoothing()
        if let duration = duration, duration > 0.01 {
            singleLineDuration = duration
            singleLineStartElapsed = max(0, elapsed ?? 0)
            singleLineReceivedAt = now
            singleLineProgress = nil
        } else if let progress = progress {
            singleLineDuration = nil
            singleLineStartElapsed = 0
            singleLineReceivedAt = now
            singleLineProgress = min(max(progress, 0), 1)
        } else {
            singleLineDuration = nil
            singleLineStartElapsed = 0
            singleLineReceivedAt = now
            singleLineProgress = nil
        }
    }

    mutating func setLRC(_ lines: [LRCLine], offsetMs: Double, title: String?) {
        let normalizedTitle = lines.isEmpty ? nil : Self.normalizeKey(title)
        let isSameTrack = !lrcLines.isEmpty
            && lrcLines == lines
            && (normalizedTitle == nil || trackTitleKey == nil || normalizedTitle == trackTitleKey)
        singleLine = nil
        singleLineProgress = nil
        singleLineDuration = nil
        singleLineStartElapsed = 0
        singleLineReceivedAt = 0
        lrcLines = lines
        lrcOffsetSeconds = offsetMs / 1000.0
        trackTitleKey = normalizedTitle
        if !isSameTrack {
            resetSmoothing()
        }
    }

    mutating func clear() {
        singleLine = nil
        singleLineProgress = nil
        singleLineDuration = nil
        singleLineStartElapsed = 0
        singleLineReceivedAt = 0
        lrcLines.removeAll()
        lrcOffsetSeconds = 0
        trackTitleKey = nil
        resetSmoothing()
    }

    /// 同步 Now Playing 更新；若切歌且新歌名与歌词绑定歌名不匹配，则自动清空旧歌词。
    /// 返回是否发生了状态变化。
    mutating func handleNowPlayingUpdate(_ sample: NowPlayingSample?, now: CFAbsoluteTime = CFAbsoluteTimeGetCurrent()) -> Bool {
        guard let sample = sample else {
            let hadData = singleLine != nil || !lrcLines.isEmpty
            clear()
            lastSampleTitleKey = nil
            lastSampleElapsed = 0
            lastSampleIsPlaying = false
            lastSampleRate = 1.0
            return hadData
        }

        let newKey = Self.normalizeKey(sample.title)
        let newElapsed = sample.extrapolatedElapsed(at: now)
        var changed = false

        // 单行定时歌词在暂停/恢复切换时用本地当前时间冻结或续跑，避免旧 sample.timestamp 引发跳变
        if singleLineDuration != nil {
            if lastSampleIsPlaying && !sample.isPlaying {
                let dt = max(0, (now - singleLineReceivedAt) * max(0.01, lastSampleRate))
                singleLineStartElapsed += dt
                singleLineReceivedAt = now
            } else if !lastSampleIsPlaying && sample.isPlaying {
                singleLineReceivedAt = now
            }
        }

        if newKey != lastSampleTitleKey {
            // 切歌：如果当前歌词显式绑定了新歌名（WS 先于 MediaRemote 到达的竞态），则保留
            if let bound = trackTitleKey, bound == newKey {
                // keep
            } else if singleLine != nil || !lrcLines.isEmpty {
                clear()
                changed = true
            }
            lastSampleTitleKey = newKey
        } else if singleLine != nil, lastSampleElapsed > 10, newElapsed < 3 {
            // 同一首歌被拖回开头重播：清除单行歌词，避免前奏仍显示副歌
            clear()
            changed = true
        }

        lastSampleElapsed = newElapsed
        lastSampleIsPlaying = sample.isPlaying
        lastSampleRate = sample.rate > 0.01 ? sample.rate : 1.0
        return changed
    }

    private func rawLyricState(for sample: NowPlayingSample?, at now: CFAbsoluteTime) -> (lineKey: String, text: String, progress: Double?, isDynamic: Bool)? {
        guard let sample = sample else { return nil }

        // 若歌词绑定了歌名，确保与当前播放曲目一致
        if let bound = trackTitleKey, bound != Self.normalizeKey(sample.title) {
            return nil
        }

        if !lrcLines.isEmpty {
            let elapsed = sample.extrapolatedElapsed(at: now) - lrcOffsetSeconds
            var foundIndex: Int?
            for (idx, line) in lrcLines.enumerated() {
                if line.time <= elapsed {
                    foundIndex = idx
                } else {
                    break
                }
            }
            guard let idx = foundIndex else { return nil }
            let current = lrcLines[idx]
            guard !current.text.isEmpty else { return nil }

            let nextTime: TimeInterval? = (idx + 1 < lrcLines.count) ? lrcLines[idx + 1].time : nil
            let endTime: TimeInterval
            if let nextTime = nextTime, nextTime > current.time {
                endTime = nextTime
            } else if sample.duration > current.time {
                endTime = sample.duration
            } else {
                endTime = current.time + 5.0
            }
            let span = endTime - current.time
            let progress = span > 0.01 ? min(max((elapsed - current.time) / span, 0), 1) : 1.0
            let dynamic = sample.isPlaying && sample.rate > 0.01 && progress < 1.0
            return ("lrc:\(idx):\(current.text)", current.text, progress, dynamic)
        }

        if let line = singleLine, !line.isEmpty {
            if let duration = singleLineDuration, duration > 0.01 {
                let rate = sample.rate > 0.01 ? sample.rate : 1.0
                let currentElapsed: TimeInterval
                if sample.isPlaying {
                    currentElapsed = singleLineStartElapsed + max(0, (now - singleLineReceivedAt) * rate)
                } else {
                    currentElapsed = singleLineStartElapsed
                }
                let progress = min(max(currentElapsed / duration, 0), 1)
                let dynamic = sample.isPlaying && progress < 1.0
                return ("single:\(line)", line, progress, dynamic)
            }
            if let progress = singleLineProgress {
                return ("single:\(line)", line, min(max(progress, 0), 1), false)
            }
            return ("single:\(line)", line, nil, false)
        }
        return nil
    }

    /// 对目标进度做平滑与微小回退忽略（纯函数，无副作用）。
    private func smoothedProgress(lineKey: String, target: Double, baseDynamic: Bool, at now: CFAbsoluteTime) -> (value: Double, isAnimating: Bool) {
        guard smoothLineKey == lineKey, let prev = smoothProgress else {
            return (target, baseDynamic)
        }

        let delta = target - prev
        let absDelta = abs(delta)

        // 大幅跳转（真 seek / 切段）：直接落到目标位置
        if absDelta > 0.35 {
            return (target, baseDynamic)
        }
        // 微小向后抖动（< 8%）：忽略回退，保持当前视觉进度
        if delta < 0 && absDelta < 0.08 {
            return (prev, baseDynamic)
        }
        // 正常播放节奏下的小幅前移（LRC/定时模式放宽到 6% 以覆盖 1s 左右快歌短句，静态推送保持 2.5%）：直接跟随，无滞后
        let passThrough = baseDynamic ? 0.06 : 0.025
        if delta >= 0 && delta <= passThrough {
            return (target, baseDynamic)
        }
        // 中小幅不一致：按指数平滑过渡（时间常数 ~0.10s，约 0.3s 收敛）
        let dt = smoothUpdatedAt > 0 ? max(0, min(now - smoothUpdatedAt, 0.25)) : 0.033
        let alpha = 1.0 - exp(-dt / 0.10)
        let next = min(max(prev + delta * alpha, 0), 1)
        let stillConverging = abs(target - next) >= 0.004
        if !stillConverging {
            return (target, baseDynamic)
        }
        return (next, true)
    }

    /// 计算当前时刻应显示的歌词与卡拉 OK 进度（无副作用，可安全多次读取）。
    func activeLyricState(for sample: NowPlayingSample?, at now: CFAbsoluteTime = CFAbsoluteTimeGetCurrent()) -> ActiveLyric? {
        guard let raw = rawLyricState(for: sample, at: now) else { return nil }
        guard let target = raw.progress else {
            return ActiveLyric(text: raw.text, progress: nil, isDynamicProgress: false)
        }
        let smoothed = smoothedProgress(lineKey: raw.lineKey, target: target, baseDynamic: raw.isDynamic, at: now)
        return ActiveLyric(text: raw.text, progress: smoothed.value, isDynamicProgress: smoothed.isAnimating)
    }

    /// 计算并提交本帧实际渲染的歌词进度（每帧渲染调用一次）。
    mutating func resolveAndCommitLyricState(for sample: NowPlayingSample?, at now: CFAbsoluteTime = CFAbsoluteTimeGetCurrent()) -> ActiveLyric? {
        guard let raw = rawLyricState(for: sample, at: now) else {
            resetSmoothing()
            return nil
        }
        guard let target = raw.progress else {
            smoothLineKey = raw.lineKey
            smoothProgress = nil
            smoothUpdatedAt = now
            return ActiveLyric(text: raw.text, progress: nil, isDynamicProgress: false)
        }
        let smoothed = smoothedProgress(lineKey: raw.lineKey, target: target, baseDynamic: raw.isDynamic, at: now)
        smoothLineKey = raw.lineKey
        smoothProgress = smoothed.value
        smoothUpdatedAt = now
        return ActiveLyric(text: raw.text, progress: smoothed.value, isDynamicProgress: smoothed.isAnimating)
    }

    /// 计算当前时刻应显示的歌词文本；无歌词、间奏空白或刚开始播放（早于首句时间戳）时返回 nil，回退显示歌名。
    func activeLyric(for sample: NowPlayingSample?, at now: CFAbsoluteTime = CFAbsoluteTimeGetCurrent()) -> String? {
        activeLyricState(for: sample, at: now)?.text
    }

    /// 若当前为 LRC 同步模式且正在播放，返回距离下一句歌词切换的延迟秒数（用于精确调度单次 Timer）。
    func delayUntilNextLRCLine(for sample: NowPlayingSample?, at now: CFAbsoluteTime = CFAbsoluteTimeGetCurrent()) -> TimeInterval? {
        guard !lrcLines.isEmpty,
              let sample = sample,
              sample.isPlaying,
              sample.rate > 0.01 else { return nil }

        if let bound = trackTitleKey, bound != Self.normalizeKey(sample.title) {
            return nil
        }

        let elapsed = sample.extrapolatedElapsed(at: now) - lrcOffsetSeconds
        guard let next = lrcLines.first(where: { $0.time > elapsed }) else { return nil }
        let delta = (next.time - elapsed) / sample.rate
        return max(0.05, delta)
    }

    /// 记录实际渲染出来的文本，当文本切换时刷新时间戳（用于滚动模式从头开始）。
    mutating func recordDisplayedText(_ text: String, at now: CFAbsoluteTime = CFAbsoluteTimeGetCurrent()) -> CFAbsoluteTime {
        if lastDisplayedText != text {
            lastDisplayedText = text
            lastDisplayedChangedAt = now
        }
        return lastDisplayedChangedAt
    }
}

/// 监听 127.0.0.1 的本地 WebSocket 服务，供外部脚本/插件推送歌词。
///
/// 仅绑定 IPv4 回环地址（127.0.0.1），使用系统原生 Network.framework，无第三方依赖。
final class LyricsWebSocketServer {
    static let shared = LyricsWebSocketServer()

    enum Status: Equatable {
        case stopped
        case starting(port: UInt16)
        case listening(port: UInt16, clients: Int)
        case failed(port: UInt16, message: String)
    }

    enum IncomingCommand {
        case setLyric(text: String?, title: String?, progress: Double?, elapsed: TimeInterval?, duration: TimeInterval?)
        case setLRC(lines: [LRCLine], offsetMs: Double, title: String?)
        case clear
    }

    private static let maxPayloadBytes = 512 * 1024
    private static let maxConnections = 16

    private let queue = DispatchQueue(label: "com.yanxiangrong.NetSpeedBar.lyricsWS")
    private var listener: NWListener?
    private var listeningPort: UInt16?
    private var connections: [ObjectIdentifier: NWConnection] = [:]

    /// 缓存最近一次播控状态快照（供新连接握手时立即下发）
    private var lastStateJSON: String?
    private var lastBroadcastSignature: String?
    private var lastBroadcastSample: NowPlayingSample?

    /// 收到歌词更新指令时在主线程回调
    var onCommand: ((IncomingCommand) -> Void)?

    /// 当前服务状态（主线程可读）
    private(set) var status: Status = .stopped {
        didSet {
            if status != oldValue {
                NotificationCenter.default.post(name: .lyricsServerStatusDidChange, object: self)
            }
        }
    }

    private init() {}

    func start(port: Int) {
        let clamped = UInt16(max(1024, min(65535, port)))
        queue.async { [weak self] in
            self?.startOnQueue(port: clamped)
        }
    }

    func stop() {
        queue.async { [weak self] in
            self?.stopOnQueue()
        }
    }

    /// 当 Now Playing 状态变更时调用；仅在切歌、播放状态变化或大幅 seek 时广播，避免高频唤醒。
    func handleNowPlayingUpdate(_ sample: NowPlayingSample?, activeLyric: String?) {
        let json = Self.makeStateJSON(sample: sample, activeLyric: activeLyric)
        queue.async { [weak self] in
            guard let self = self else { return }
            self.lastStateJSON = json

            let shouldBroadcast = self.shouldBroadcast(newSample: sample)
            self.lastBroadcastSample = sample
            self.lastBroadcastSignature = Self.trackSignature(sample)

            guard shouldBroadcast, !self.connections.isEmpty else { return }
            self.broadcastOnQueue(json)
        }
    }

    private func startOnQueue(port: UInt16) {
        if listener != nil, listeningPort == port {
            return
        }
        stopOnQueue()

        guard let nwPort = NWEndpoint.Port(rawValue: port) else {
            updateStatus(.failed(port: port, message: "Invalid port"))
            return
        }

        let tcpOptions = NWProtocolTCP.Options()
        let wsOptions = NWProtocolWebSocket.Options()
        wsOptions.autoReplyPing = true
        wsOptions.maximumMessageSize = Self.maxPayloadBytes

        let params = NWParameters(tls: nil, tcp: tcpOptions)
        params.allowLocalEndpointReuse = true
        params.requiredLocalEndpoint = NWEndpoint.hostPort(host: .ipv4(.loopback), port: nwPort)
        params.defaultProtocolStack.applicationProtocols.insert(wsOptions, at: 0)

        do {
            let newListener = try NWListener(using: params)
            self.listener = newListener
            self.listeningPort = port
            updateStatus(.starting(port: port))

            newListener.stateUpdateHandler = { [weak self, weak newListener] state in
                guard let self = self, let newListener = newListener, self.listener === newListener else { return }
                switch state {
                case .ready:
                    self.updateStatus(.listening(port: port, clients: self.connections.count))
                case .failed(let error):
                    self.stopListenerOnly()
                    self.updateStatus(.failed(port: port, message: error.localizedDescription))
                case .cancelled:
                    break
                default:
                    break
                }
            }

            newListener.newConnectionHandler = { [weak self, weak newListener] connection in
                guard let self = self, let newListener = newListener, self.listener === newListener else {
                    connection.cancel()
                    return
                }
                self.acceptConnection(connection)
            }

            newListener.start(queue: queue)
        } catch {
            self.listener = nil
            self.listeningPort = nil
            updateStatus(.failed(port: port, message: error.localizedDescription))
        }
    }

    private func stopListenerOnly() {
        listener?.stateUpdateHandler = nil
        listener?.newConnectionHandler = nil
        listener?.cancel()
        listener = nil
        listeningPort = nil
    }

    private func stopOnQueue() {
        guard listener != nil || !connections.isEmpty else {
            updateStatus(.stopped)
            return
        }
        stopListenerOnly()
        for (_, conn) in connections {
            conn.stateUpdateHandler = nil
            conn.cancel()
        }
        connections.removeAll()
        lastStateJSON = nil
        lastBroadcastSignature = nil
        lastBroadcastSample = nil
        updateStatus(.stopped)
    }

    private func acceptConnection(_ connection: NWConnection) {
        if connections.count >= Self.maxConnections {
            connection.cancel()
            return
        }

        let id = ObjectIdentifier(connection)
        connections[id] = connection

        connection.stateUpdateHandler = { [weak self] state in
            guard let self = self else { return }
            switch state {
            case .ready:
                self.refreshListeningStatus()
                if let stateJSON = self.lastStateJSON {
                    self.sendText(stateJSON, over: connection)
                }
                self.receiveNext(on: connection, id: id)
            case .failed, .cancelled:
                self.removeConnection(id: id)
            default:
                break
            }
        }

        connection.start(queue: queue)
    }

    private func removeConnection(id: ObjectIdentifier) {
        guard let conn = connections.removeValue(forKey: id) else { return }
        conn.stateUpdateHandler = nil
        conn.cancel()
        refreshListeningStatus()
    }

    private func refreshListeningStatus() {
        guard let port = listeningPort, listener != nil else { return }
        updateStatus(.listening(port: port, clients: connections.count))
    }

    private func updateStatus(_ newStatus: Status) {
        DispatchQueue.main.async { [weak self] in
            self?.status = newStatus
        }
    }

    private func receiveNext(on connection: NWConnection, id: ObjectIdentifier) {
        connection.receiveMessage { [weak self] content, context, isComplete, error in
            guard let self = self else { return }
            if error != nil {
                self.removeConnection(id: id)
                return
            }

            if let metadata = context?.protocolMetadata(definition: NWProtocolWebSocket.definition) as? NWProtocolWebSocket.Metadata {
                if metadata.opcode == .close {
                    self.removeConnection(id: id)
                    return
                }
                if (metadata.opcode == .text || metadata.opcode == .binary),
                   isComplete,
                   let data = content,
                   data.count <= Self.maxPayloadBytes,
                   let raw = String(data: data, encoding: .utf8) {
                    self.handleMessage(raw, from: connection)
                }
            } else if isComplete,
                      let data = content,
                      data.count <= Self.maxPayloadBytes,
                      let raw = String(data: data, encoding: .utf8) {
                self.handleMessage(raw, from: connection)
            }

            if self.connections[id] != nil {
                self.receiveNext(on: connection, id: id)
            }
        }
    }

    private func handleMessage(_ raw: String, from connection: NWConnection) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)

        // JSON 对象格式
        if trimmed.hasPrefix("{"), let data = trimmed.data(using: .utf8) {
            guard let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
                sendText(#"{"type":"error","message":"invalid json"}"#, over: connection)
                return
            }

            let type = (obj["type"] as? String)?.lowercased() ?? ""
            let title = obj["title"] as? String

            switch type {
            case "ping":
                sendText(#"{"type":"pong"}"#, over: connection)
                return
            case "getstate", "state":
                if let stateJSON = lastStateJSON {
                    sendText(stateJSON, over: connection)
                }
                return
            case "clear":
                dispatchCommand(.clear)
                sendText(#"{"type":"ok"}"#, over: connection)
                return
            default:
                break
            }

            if (obj["clear"] as? Bool) == true {
                dispatchCommand(.clear)
                sendText(#"{"type":"ok"}"#, over: connection)
                return
            }

            // LRC 全量歌词（按 NowPlaying 进度本地同步）
            if type == "lrc" || obj["lrc"] is String {
                let rawLRC = (obj["lrc"] as? String) ?? (obj["text"] as? String) ?? ""
                let parsed = LRCParser.parse(rawLRC)
                let extraOffsetMs = (obj["offset"] as? NSNumber)?.doubleValue ?? 0
                dispatchCommand(.setLRC(lines: parsed.lines, offsetMs: parsed.offsetMs + extraOffsetMs, title: title))
                sendText(#"{"type":"ok","lines":\#(parsed.lines.count)}"#, over: connection)
                return
            }

            // 单行歌词（可选 progress: 0...1，或 duration/elapsed 支持本地平滑推进）
            if obj.keys.contains("lyric") || obj.keys.contains("text") || type == "lyric" {
                let text = (obj["lyric"] as? String) ?? (obj["text"] as? String)
                let progress = (obj["progress"] as? NSNumber)?.doubleValue
                let duration: TimeInterval?
                if let d = (obj["duration"] as? NSNumber)?.doubleValue {
                    duration = d
                } else if let dMs = (obj["durationMs"] as? NSNumber)?.doubleValue {
                    duration = dMs / 1000.0
                } else {
                    duration = nil
                }
                let elapsed: TimeInterval?
                if let e = (obj["elapsed"] as? NSNumber)?.doubleValue {
                    elapsed = e
                } else if let eMs = (obj["elapsedMs"] as? NSNumber)?.doubleValue {
                    elapsed = eMs / 1000.0
                } else {
                    elapsed = nil
                }
                dispatchCommand(.setLyric(text: text, title: title, progress: progress, elapsed: elapsed, duration: duration))
                sendText(#"{"type":"ok"}"#, over: connection)
                return
            }

            sendText(#"{"type":"error","message":"unsupported payload"}"#, over: connection)
            return
        }

        // 纯文本格式：若含 LRC 时间戳则按 LRC 解析，否则按单行歌词处理；空串清空歌词
        if trimmed.isEmpty {
            dispatchCommand(.clear)
        } else if LRCParser.looksLikeLRC(trimmed) {
            let parsed = LRCParser.parse(trimmed)
            dispatchCommand(.setLRC(lines: parsed.lines, offsetMs: parsed.offsetMs, title: nil))
        } else {
            dispatchCommand(.setLyric(text: trimmed, title: nil, progress: nil, elapsed: nil, duration: nil))
        }
        sendText(#"{"type":"ok"}"#, over: connection)
    }

    private func dispatchCommand(_ command: IncomingCommand) {
        DispatchQueue.main.async { [weak self] in
            self?.onCommand?(command)
        }
    }

    private func broadcastOnQueue(_ text: String) {
        for (_, conn) in connections {
            sendText(text, over: conn)
        }
    }

    private func sendText(_ text: String, over connection: NWConnection) {
        guard let data = text.data(using: .utf8) else { return }
        let meta = NWProtocolWebSocket.Metadata(opcode: .text)
        let context = NWConnection.ContentContext(identifier: "lyricsText", metadata: [meta])
        connection.send(content: data, contentContext: context, isComplete: true, completion: .idempotent)
    }

    private static func trackSignature(_ sample: NowPlayingSample?) -> String {
        guard let s = sample else { return "none" }
        return "\(s.isPlaying ? 1 : 0)|\(s.title)|\(s.artist)|\(s.album)"
    }

    private func shouldBroadcast(newSample: NowPlayingSample?) -> Bool {
        let sig = Self.trackSignature(newSample)
        if sig != lastBroadcastSignature { return true }
        guard let old = lastBroadcastSample, let new = newSample, new.isPlaying else { return false }
        let expected = old.extrapolatedElapsed(at: new.timestamp)
        return abs(new.elapsed - expected) > 2.0
    }

    private static func makeStateJSON(sample: NowPlayingSample?, activeLyric: String?) -> String {
        var payload: [String: Any] = [
            "type": "state",
            "isPlaying": sample?.isPlaying ?? false,
        ]
        if let s = sample {
            payload["title"] = s.title
            payload["artist"] = s.artist
            payload["album"] = s.album
            payload["duration"] = s.duration
            payload["elapsed"] = s.extrapolatedElapsed()
            payload["rate"] = s.rate
            payload["app"] = s.appDisplayName
        }
        if let lyric = activeLyric {
            payload["lyric"] = lyric
        }
        guard let data = try? JSONSerialization.data(withJSONObject: payload),
              let str = String(data: data, encoding: .utf8) else {
            return #"{"type":"state","isPlaying":false}"#
        }
        return str
    }
}
