import Foundation
import Network

extension Notification.Name {
    static let lyricsServerStatusDidChange = Notification.Name("LyricsServerStatusDidChange")
}

// MARK: - Protocol v2 Models

/// 逐字/逐段歌词时间片（offsetMs 相对所在行 startMs）
struct LyricWord: Equatable {
    let text: String
    let offsetMs: Double
    let durationMs: Double
}

/// 单行时间轴歌词（startMs 为绝对毫秒位置）
struct LyricLine: Equatable {
    let startMs: Double
    let durationMs: Double?
    let text: String
    let words: [LyricWord]?
}

/// 整首歌的时间轴（桌面歌词协议 v2）
struct LyricTimeline: Equatable {
    let title: String
    let artist: String
    let album: String
    let titleKey: String?
    let artistKey: String?
    let albumKey: String?
    let lines: [LyricLine]

    init(title: String, artist: String, album: String, lines: [LyricLine]) {
        self.title = title
        self.artist = artist
        self.album = album
        self.titleKey = Self.normalizeKey(title)
        self.artistKey = Self.normalizeKey(artist)
        self.albumKey = Self.normalizeKey(album)
        self.lines = lines.enumerated()
            .sorted { a, b in
                if a.element.startMs != b.element.startMs {
                    return a.element.startMs < b.element.startMs
                }
                return a.offset < b.offset
            }
            .map(\.element)
    }

    static func normalizeKey(_ raw: String?) -> String? {
        guard let s = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty else {
            return nil
        }
        return s.lowercased()
    }

    /// 用 title、artist、album 绑定系统当前曲目；空字段表示未知（通配）。
    func matches(_ sample: NowPlayingSample) -> Bool {
        if let k = titleKey, k != Self.normalizeKey(sample.title) { return false }
        if let k = artistKey, k != Self.normalizeKey(sample.artist) { return false }
        if let k = albumKey, k != Self.normalizeKey(sample.album) { return false }
        return true
    }
}

/// 单段逐字高亮进度
struct ActiveWordProgress: Equatable {
    let text: String
    let progress: Double // 0...1
}

/// 当前时刻解析出的歌词显示状态
struct ActiveLyric: Equatable {
    let text: String
    /// 整行进度 0...1（无 words 时用于整行擦除；有 words 时作为回退）
    let progress: Double
    /// 有 words 时每个时间片独立的高亮进度
    let words: [ActiveWordProgress]?
    /// 播放中且当前行仍有未完成的高亮进度时为 true（驱动 30fps 刷新；完成后自动停表省电）
    let isDynamicProgress: Bool
}

// MARK: - Timeline Store

/// 歌词时间轴存储（主线程访问）。
/// 播放位置是唯一时钟：暂停、倍速与跳转全部直接跟随系统 Now Playing 外推位置。
struct LyricsStore {
    private(set) var activeTimeline: LyricTimeline?
    private(set) var stagedTimeline: LyricTimeline?

    /// 最近一次实际显示文本变化时间戳（用于非歌词滚动模式）
    private(set) var lastDisplayedText: String?
    private(set) var lastDisplayedChangedAt: CFAbsoluteTime = 0

    var hasTimeline: Bool { activeTimeline != nil }

    /// 接收新的 v2 时间轴：
    /// - 当前曲目信息尚未到达（nil）或暂不匹配时先放入 stagedTimeline，等待匹配后自动启用；
    /// - 已匹配当前曲目时立即生效。
    mutating func setTimeline(_ timeline: LyricTimeline, currentSample: NowPlayingSample?) {
        guard let sample = currentSample else {
            activeTimeline = nil
            stagedTimeline = timeline.lines.isEmpty ? nil : timeline
            NSLog("LyricsV2: staged (no current track) title='%@' artist='%@' album='%@' lines=%d",
                  timeline.title, timeline.artist, timeline.album, timeline.lines.count)
            return
        }
        if !timeline.matches(sample) {
            stagedTimeline = timeline.lines.isEmpty ? nil : timeline
            NSLog("LyricsV2: staged (mismatch) msg=('%@'|'%@'|'%@') cur=('%@'|'%@'|'%@') lines=%d",
                  timeline.title, timeline.artist, timeline.album,
                  sample.title, sample.artist, sample.album, timeline.lines.count)
            return
        }
        activeTimeline = timeline.lines.isEmpty ? nil : timeline
        stagedTimeline = nil
        NSLog("LyricsV2: activated title='%@' artist='%@' album='%@' lines=%d",
              timeline.title, timeline.artist, timeline.album, timeline.lines.count)
    }

    mutating func clear() {
        activeTimeline = nil
        stagedTimeline = nil
    }

    /// 同步系统 Now Playing 更新。返回歌词绑定状态是否发生变化。
    mutating func handleNowPlayingUpdate(_ sample: NowPlayingSample?) -> Bool {
        guard let sample = sample else {
            let hadActive = activeTimeline != nil
            activeTimeline = nil
            // 保留 stagedTimeline 以防短暂空态后马上进入新曲目
            return hadActive
        }

        if let staged = stagedTimeline, staged.matches(sample) {
            activeTimeline = staged.lines.isEmpty ? nil : staged
            stagedTimeline = nil
            NSLog("LyricsV2: promoted staged title='%@' lines=%d", sample.title, activeTimeline?.lines.count ?? 0)
            return true
        }

        if let active = activeTimeline, !active.matches(sample) {
            activeTimeline = nil
            return true
        }

        return false
    }

    /// 按系统外推播放位置计算当前应显示的歌词及高亮进度。
    /// 首行开始前或遇到空文本行时返回 nil（回退显示歌名）。
    func activeLyricState(for sample: NowPlayingSample?, at now: CFAbsoluteTime = CFAbsoluteTimeGetCurrent()) -> ActiveLyric? {
        guard let sample = sample, let timeline = activeTimeline, timeline.matches(sample) else {
            return nil
        }
        guard !timeline.lines.isEmpty else { return nil }

        let positionMs = sample.extrapolatedElapsed(at: now) * 1000.0
        var foundIndex: Int?
        for (idx, line) in timeline.lines.enumerated() {
            if line.startMs <= positionMs {
                foundIndex = idx
            } else {
                break
            }
        }
        guard let idx = foundIndex else { return nil }
        let line = timeline.lines[idx]
        guard !line.text.isEmpty else { return nil }

        let isAdvancing = sample.isPlaying && sample.rate > 0.01

        // 有 words 时，每段独立计算高亮
        if let words = line.words, !words.isEmpty {
            var wordProgresses: [ActiveWordProgress] = []
            wordProgresses.reserveCapacity(words.count)
            var anyIncomplete = false
            var maxEndOffsetMs: Double = 0
            for word in words {
                let elapsedMs = positionMs - line.startMs - word.offsetMs
                let p: Double
                if word.durationMs <= 0 {
                    p = elapsedMs >= 0 ? 1.0 : 0.0
                    if elapsedMs < 0 { anyIncomplete = true }
                } else {
                    p = min(max(elapsedMs / word.durationMs, 0), 1)
                    if elapsedMs < word.durationMs { anyIncomplete = true }
                }
                wordProgresses.append(ActiveWordProgress(text: word.text, progress: p))
                let endOff = word.offsetMs + max(0, word.durationMs)
                if endOff > maxEndOffsetMs { maxEndOffsetMs = endOff }
            }
            let fallbackSpan = line.durationMs.flatMap { $0 > 0 ? $0 : nil } ?? (maxEndOffsetMs > 0 ? maxEndOffsetMs : 5000.0)
            let fallbackProgress = min(max((positionMs - line.startMs) / fallbackSpan, 0), 1)
            return ActiveLyric(
                text: line.text,
                progress: fallbackProgress,
                words: wordProgresses,
                isDynamicProgress: isAdvancing && anyIncomplete
            )
        }

        // 无 words 时按整行擦除：
        // 行时长优先取 durationMs，其次取下一行起点差，末行取歌曲结束位置差，未知时用 5000ms
        let lineDurationMs: Double
        if let explicit = line.durationMs, explicit > 0 {
            lineDurationMs = explicit
        } else if idx + 1 < timeline.lines.count, timeline.lines[idx + 1].startMs > line.startMs {
            lineDurationMs = timeline.lines[idx + 1].startMs - line.startMs
        } else if sample.duration > 0, (sample.duration * 1000.0) > line.startMs {
            lineDurationMs = sample.duration * 1000.0 - line.startMs
        } else {
            lineDurationMs = 5000.0
        }

        let progress = lineDurationMs > 0 ? min(max((positionMs - line.startMs) / lineDurationMs, 0), 1) : 1.0
        return ActiveLyric(
            text: line.text,
            progress: progress,
            words: nil,
            isDynamicProgress: isAdvancing && progress < 1.0
        )
    }

    func activeLyric(for sample: NowPlayingSample?, at now: CFAbsoluteTime = CFAbsoluteTimeGetCurrent()) -> String? {
        activeLyricState(for: sample, at: now)?.text
    }

    /// 返回距离下一行 startMs 切换的延迟秒数（用于精确调度单次 Timer）。
    func delayUntilNextLine(for sample: NowPlayingSample?, at now: CFAbsoluteTime = CFAbsoluteTimeGetCurrent()) -> TimeInterval? {
        guard let sample = sample,
              sample.isPlaying,
              sample.rate > 0.01,
              let timeline = activeTimeline,
              timeline.matches(sample) else {
            return nil
        }

        let positionMs = sample.extrapolatedElapsed(at: now) * 1000.0
        guard let next = timeline.lines.first(where: { $0.startMs > positionMs }) else {
            return nil
        }
        let deltaSeconds = ((next.startMs - positionMs) / 1000.0) / sample.rate
        return max(0.03, deltaSeconds)
    }

    mutating func recordDisplayedText(_ text: String, at now: CFAbsoluteTime = CFAbsoluteTimeGetCurrent()) -> CFAbsoluteTime {
        if lastDisplayedText != text {
            lastDisplayedText = text
            lastDisplayedChangedAt = now
        }
        return lastDisplayedChangedAt
    }
}

// MARK: - Protocol v2 Parser

private enum LyricsV2Parser {
    static func parseTimeline(from obj: [String: Any]) -> Result<LyricTimeline, LyricsProtocolError> {
        if let versionVal = obj["version"] {
            guard let v = (versionVal as? NSNumber)?.intValue, v == 2 else {
                return .failure(LyricsProtocolError(message: "unsupported protocol version"))
            }
        }

        guard let rawLines = obj["lines"] as? [Any] else {
            return .failure(LyricsProtocolError(message: "missing or invalid lines array"))
        }

        let title = (obj["title"] as? String) ?? ""
        let artist = (obj["artist"] as? String) ?? ""
        let album = (obj["album"] as? String) ?? ""

        var lines: [LyricLine] = []
        lines.reserveCapacity(rawLines.count)

        for (idx, item) in rawLines.enumerated() {
            guard let dict = item as? [String: Any] else {
                return .failure(LyricsProtocolError(message: "line[\(idx)] must be an object"))
            }
            guard let startMs = finiteNumber(dict["startMs"]), startMs >= 0 else {
                return .failure(LyricsProtocolError(message: "line[\(idx)] invalid startMs"))
            }

            let durationMs: Double?
            if let rawDur = dict["durationMs"], !(rawDur is NSNull) {
                guard let d = finiteNumber(rawDur), d >= 0 else {
                    return .failure(LyricsProtocolError(message: "line[\(idx)] invalid durationMs"))
                }
                durationMs = d
            } else {
                durationMs = nil
            }

            let text = (dict["text"] as? String) ?? ""

            var parsedWords: [LyricWord]? = nil
            if let rawWords = dict["words"], !(rawWords is NSNull) {
                guard let wordArr = rawWords as? [Any] else {
                    return .failure(LyricsProtocolError(message: "line[\(idx)].words must be an array"))
                }
                var words: [LyricWord] = []
                words.reserveCapacity(wordArr.count)
                for (wIdx, wItem) in wordArr.enumerated() {
                    guard let wDict = wItem as? [String: Any],
                          let wText = wDict["text"] as? String,
                          let offsetMs = finiteNumber(wDict["offsetMs"]),
                          let wDurationMs = finiteNumber(wDict["durationMs"]),
                          wDurationMs >= 0 else {
                        return .failure(LyricsProtocolError(message: "line[\(idx)].words[\(wIdx)] invalid"))
                    }
                    words.append(LyricWord(text: wText, offsetMs: offsetMs, durationMs: wDurationMs))
                }
                if !words.isEmpty {
                    parsedWords = words
                }
            }

            lines.append(LyricLine(startMs: startMs, durationMs: durationMs, text: text, words: parsedWords))
        }

        return .success(LyricTimeline(title: title, artist: artist, album: album, lines: lines))
    }

    private static func finiteNumber(_ raw: Any?) -> Double? {
        guard let num = raw as? NSNumber else { return nil }
        // Reject JSON booleans (NSNumber wraps Bool as CFBoolean)
        if CFGetTypeID(num) == CFBooleanGetTypeID() { return nil }
        let val = num.doubleValue
        return val.isFinite ? val : nil
    }
}

private struct LyricsProtocolError: Error {
    let message: String
}

// MARK: - Local WebSocket Server

/// 桌面歌词协议 v2 WebSocket 服务端。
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
        case setTimeline(LyricTimeline)
        case clear
    }

    private static let maxPayloadBytes = 512 * 1024
    private static let maxConnections = 16

    private let queue = DispatchQueue(label: "com.yanxiangrong.NetSpeedBar.lyricsWS")
    private var listener: NWListener?
    private var listeningPort: UInt16?
    private var connections: [ObjectIdentifier: NWConnection] = [:]

    private var lastStateJSON: String?
    private var lastBroadcastSignature: String?
    private var lastBroadcastSample: NowPlayingSample?

    /// 收到协议指令时在主线程回调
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

    /// 当 Now Playing 状态变更时调用；仅在切歌、播放状态变化或大幅 seek 时广播。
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
        guard let data = raw.data(using: .utf8),
              let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            sendError("invalid json", over: connection)
            return
        }

        let type = (obj["type"] as? String)?.lowercased() ?? ""
        switch type {
        case "lyrics":
            switch LyricsV2Parser.parseTimeline(from: obj) {
            case .success(let timeline):
                dispatchCommand(.setTimeline(timeline))
                sendText(#"{"type":"ok"}"#, over: connection)
            case .failure(let err):
                sendError(err.message, over: connection)
            }
        case "clear":
            dispatchCommand(.clear)
            sendText(#"{"type":"ok"}"#, over: connection)
        case "ping":
            sendText(#"{"type":"pong"}"#, over: connection)
        case "getstate", "state":
            if let stateJSON = lastStateJSON {
                sendText(stateJSON, over: connection)
            }
        default:
            sendError("unsupported message type", over: connection)
        }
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

    private func sendError(_ message: String, over connection: NWConnection) {
        let payload: [String: Any] = ["type": "error", "message": message]
        if let data = try? JSONSerialization.data(withJSONObject: payload),
           let str = String(data: data, encoding: .utf8) {
            sendText(str, over: connection)
        } else {
            sendText(#"{"type":"error","message":"internal error"}"#, over: connection)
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
