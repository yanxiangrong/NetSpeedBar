import Foundation

struct ProxyTraffic {
    var up: Double = 0        // bytes/sec
    var down: Double = 0      // bytes/sec
}

struct ProxyStatus {
    var connected: Bool = false
    var traffic: ProxyTraffic = ProxyTraffic()
    var uploadTotal: Double = 0
    var downloadTotal: Double = 0
    var connectionCount: Int = 0
    var memory: Double = 0            // bytes
    var version: String = ""
    var mode: String = ""             // "rule" / "global" / "direct"（来自 /configs）
    var lastError: String = ""
}

/// 通过 SSE 长连接订阅 mihomo /traffic，并周期性拉取 /connections、/memory、/version。
final class ProxyMonitor {

    private(set) var status = ProxyStatus()
    var onUpdate: (() -> Void)?

    private var sseThread: Thread?
    private var sseFD: Int32 = -1
    private var running = false
    private var pollTimer: Timer?
    private let lock = NSLock()

    private var config: ProxyClient.Config

    init(settings: Settings) {
        self.config = ProxyClient.config(from: settings)
    }

    func updateConfig(_ settings: Settings) {
        let newConfig = ProxyClient.config(from: settings)
        // 配置未变化时不重启，避免无关设置（如电池布局）触发 SSE 重连
        guard newConfig != config else { return }
        self.config = newConfig
        if running {
            restart()
        }
    }

    // MARK: - Lifecycle

    func start(pollInterval: TimeInterval) {
        guard !running else { return }
        running = true
        startSSE()
        startPolling(pollInterval)
        pollOnce()
    }

    func stop() {
        running = false
        pollTimer?.invalidate()
        pollTimer = nil
        if sseFD >= 0 {
            close(sseFD)
            sseFD = -1
        }
        sseThread = nil
        lock.lock()
        status.connected = false
        lock.unlock()
    }

    private func restart() {
        stop()
        // 由外部再次 start；此处仅关闭旧连接
        running = true
        startSSE()
        pollOnce()
    }

    // MARK: - SSE stream (/traffic)

    private func startSSE() {
        let thread = Thread { [weak self] in
            self?.runSSELoop()
        }
        thread.stackSize = 512 * 1024
        thread.name = "ProxyMonitor.SSE"
        sseThread = thread
        thread.start()
    }

    private func runSSELoop() {
        while running {
            guard let fd = ProxyClient.connect(config.transport) else {
                setConnected(false, error: "connect failed")
                sleepBackoff()
                continue
            }
            sseFD = fd
            guard ProxyClient.sendRequest(fd, method: "GET", path: "/traffic", config: config) else {
                close(fd); sseFD = -1
                setConnected(false, error: "request failed")
                sleepBackoff()
                continue
            }

            // 读取并跳过响应头
            var headerDone = false
            var buffer = Data()
            var buf = [UInt8](repeating: 0, count: 2048)

            while running {
                let n = read(fd, &buf, buf.count)
                if n <= 0 { break }
                buffer.append(contentsOf: buf[0..<n])

                if !headerDone {
                    if let range = buffer.range(of: Data("\r\n\r\n".utf8)) {
                        headerDone = true
                        setConnected(true, error: "")
                        buffer.removeSubrange(0..<range.upperBound)
                    } else {
                        continue
                    }
                }
                // 逐行解析 JSON（mihomo 每行发一个 {"up":..,"down":..}）
                processTrafficBuffer(&buffer)
            }

            if sseFD >= 0 { close(sseFD); sseFD = -1 }
            setConnected(false, error: "stream closed")
            if running { sleepBackoff() }
        }
    }

    private func processTrafficBuffer(_ buffer: inout Data) {
        // 支持裸 JSON 行，也支持 chunked（先尝试按行分割）
        while let nl = buffer.firstIndex(of: 0x0A) {
            let lineData = buffer.subdata(in: buffer.startIndex..<nl)
            buffer.removeSubrange(buffer.startIndex...nl)
            let trimmed = lineData.filter { $0 != 0x0D } // 去 CR
            guard let start = trimmed.firstIndex(of: 0x7B) else { continue } // '{'
            let jsonData = Data(trimmed[start...])
            if let obj = try? JSONSerialization.jsonObject(with: jsonData) as? [String: Any] {
                let up = (obj["up"] as? NSNumber)?.doubleValue ?? 0
                let down = (obj["down"] as? NSNumber)?.doubleValue ?? 0
                lock.lock()
                status.traffic = ProxyTraffic(up: up, down: down)
                status.connected = true
                lock.unlock()
                notify()
            }
        }
    }

    private func sleepBackoff() {
        // 简单固定退避
        for _ in 0..<20 { if !running { return }; Thread.sleep(forTimeInterval: 0.1) }
    }

    // MARK: - Polling (/connections, /memory, /version)

    private func startPolling(_ interval: TimeInterval) {
        pollTimer?.invalidate()
        let timer = Timer(timeInterval: max(1.0, interval), repeats: true) { [weak self] _ in
            self?.pollOnce()
        }
        RunLoop.main.add(timer, forMode: .common)
        pollTimer = timer
    }

    private func pollOnce() {
        let cfg = config
        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let self = self else { return }
            var connCount = 0
            var memory: Double = 0
            var upTotal: Double = 0
            var downTotal: Double = 0
            var version = ""
            var mode = ""

            if let conns = ProxyClient.get(path: "/connections", config: cfg) as? [String: Any] {
                if let arr = conns["connections"] as? [[String: Any]] {
                    connCount = arr.count
                }
                upTotal = (conns["uploadTotal"] as? NSNumber)?.doubleValue ?? 0
                downTotal = (conns["downloadTotal"] as? NSNumber)?.doubleValue ?? 0
                if let m = conns["memory"] as? NSNumber { memory = m.doubleValue }
            }
            if memory == 0, let mem = ProxyClient.get(path: "/memory", config: cfg) as? [String: Any] {
                memory = (mem["inuse"] as? NSNumber)?.doubleValue ?? 0
            }
            if let ver = ProxyClient.get(path: "/version", config: cfg) as? [String: Any] {
                version = (ver["version"] as? String) ?? ""
            }
            if let cfgs = ProxyClient.get(path: "/configs", config: cfg) as? [String: Any] {
                mode = (cfgs["mode"] as? String) ?? ""
                // TUN 模式：/configs 的 tun.enable
                if let tun = cfgs["tun"] as? [String: Any], (tun["enable"] as? NSNumber)?.boolValue == true {
                    mode = "tun"
                }
            }

            self.lock.lock()
            self.status.connectionCount = connCount
            self.status.memory = memory
            self.status.uploadTotal = upTotal
            self.status.downloadTotal = downTotal
            if !version.isEmpty { self.status.version = version }
            if !mode.isEmpty { self.status.mode = mode }
            self.lock.unlock()
            self.notify()
        }
    }

    /// 供菜单「Test Connection」使用
    func testConnection(completion: @escaping (Bool, String) -> Void) {
        let cfg = config
        DispatchQueue.global(qos: .userInitiated).async {
            if let ver = ProxyClient.get(path: "/version", config: cfg) as? [String: Any],
               let version = ver["version"] as? String {
                DispatchQueue.main.async { completion(true, version) }
            } else {
                DispatchQueue.main.async { completion(false, "") }
            }
        }
    }

    // MARK: - Snapshot / helpers

    func snapshot() -> ProxyStatus {
        lock.lock(); defer { lock.unlock() }
        return status
    }

    private func setConnected(_ connected: Bool, error: String) {
        lock.lock()
        status.connected = connected
        if !connected {
            status.traffic = ProxyTraffic()
            status.lastError = error
        }
        lock.unlock()
        notify()
    }

    private func notify() {
        DispatchQueue.main.async { [weak self] in
            self?.onUpdate?()
        }
    }
}
