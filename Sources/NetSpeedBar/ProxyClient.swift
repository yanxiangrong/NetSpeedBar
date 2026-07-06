import Foundation

/// 与 mihomo (Clash 内核) 的 RESTful API 通信。
/// 支持 Unix domain socket 与 TCP 两种传输，手写 HTTP/1.1 以支持 SSE 流。
enum ProxyClient {

    enum Transport: Equatable {
        case unix(path: String)
        case tcp(host: String, port: UInt16)
    }

    struct Config: Equatable {
        let transport: Transport
        let secret: String
        /// 用于 TCP 时的 Host 头；unix socket 用占位符
        let hostHeader: String
    }

    // MARK: - Config from Settings

    static func config(from settings: Settings) -> Config {
        switch settings.proxyControllerMode {
        case .unixSocket:
            return Config(transport: .unix(path: settings.proxySocketPath),
                          secret: settings.proxySecret,
                          hostHeader: "localhost")
        case .tcp:
            let (host, port) = parseURL(settings.proxyControllerURL)
            return Config(transport: .tcp(host: host, port: port),
                          secret: settings.proxySecret,
                          hostHeader: "\(host):\(port)")
        }
    }

    static func parseURL(_ urlString: String) -> (String, UInt16) {
        var s = urlString
        if let range = s.range(of: "://") { s = String(s[range.upperBound...]) }
        if let slash = s.firstIndex(of: "/") { s = String(s[..<slash]) }
        let parts = s.split(separator: ":", maxSplits: 1)
        let host = parts.first.map(String.init) ?? "127.0.0.1"
        let port = parts.count > 1 ? (UInt16(parts[1]) ?? 9090) : 9090
        return (host, port)
    }

    // MARK: - Socket connection

    /// 建立并连接 socket，返回文件描述符。失败返回 nil。
    static func connect(_ transport: Transport) -> Int32? {
        switch transport {
        case .unix(let path):
            return connectUnix(path)
        case .tcp(let host, let port):
            return connectTCP(host, port)
        }
    }

    private static func connectUnix(_ path: String) -> Int32? {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let pathBytes = path.utf8CString
        guard pathBytes.count <= MemoryLayout.size(ofValue: addr.sun_path) else { close(fd); return nil }
        withUnsafeMutablePointer(to: &addr.sun_path) { ptr in
            ptr.withMemoryRebound(to: CChar.self, capacity: pathBytes.count) { dst in
                pathBytes.withUnsafeBufferPointer { src in
                    dst.update(from: src.baseAddress!, count: src.count)
                }
            }
        }
        let size = socklen_t(MemoryLayout<sockaddr_un>.size)
        let result = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(fd, $0, size)
            }
        }
        if result < 0 { close(fd); return nil }
        return fd
    }

    private static func connectTCP(_ host: String, _ port: UInt16) -> Int32? {
        var hints = addrinfo(ai_flags: 0, ai_family: AF_UNSPEC, ai_socktype: SOCK_STREAM,
                             ai_protocol: 0, ai_addrlen: 0, ai_canonname: nil, ai_addr: nil, ai_next: nil)
        var res: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host, String(port), &hints, &res) == 0, let info = res else { return nil }
        defer { freeaddrinfo(res) }

        var ptr: UnsafeMutablePointer<addrinfo>? = info
        while let cur = ptr {
            let fd = socket(cur.pointee.ai_family, cur.pointee.ai_socktype, cur.pointee.ai_protocol)
            if fd >= 0 {
                if Darwin.connect(fd, cur.pointee.ai_addr, cur.pointee.ai_addrlen) == 0 {
                    return fd
                }
                close(fd)
            }
            ptr = cur.pointee.ai_next
        }
        return nil
    }

    // MARK: - Low-level IO

    static func writeAll(_ fd: Int32, _ data: [UInt8]) -> Bool {
        var offset = 0
        data.withUnsafeBufferPointer { buf in
            while offset < data.count {
                let n = write(fd, buf.baseAddress!.advanced(by: offset), data.count - offset)
                if n <= 0 { break }
                offset += n
            }
        }
        return offset == data.count
    }

    static func sendRequest(_ fd: Int32, method: String, path: String, config: Config, extraHeaders: [String: String] = [:], body: String? = nil) -> Bool {
        var lines = ["\(method) \(path) HTTP/1.1"]
        lines.append("Host: \(config.hostHeader)")
        if !config.secret.isEmpty {
            lines.append("Authorization: Bearer \(config.secret)")
        }
        for (k, v) in extraHeaders { lines.append("\(k): \(v)") }
        if let body = body {
            lines.append("Content-Type: application/json")
            lines.append("Content-Length: \(body.utf8.count)")
        }
        lines.append("Connection: close")
        var request = lines.joined(separator: "\r\n") + "\r\n\r\n"
        if let body = body { request += body }
        return writeAll(fd, Array(request.utf8))
    }

    // MARK: - One-shot GET (returns parsed JSON body)

    /// 同步发起一次 GET，读取完整响应体并按 JSON 解析。
    static func get(path: String, config: Config, timeout: TimeInterval = 3.0) -> Any? {
        guard let fd = connect(config.transport) else { return nil }
        defer { close(fd) }
        setTimeout(fd, timeout)

        guard sendRequest(fd, method: "GET", path: path, config: config) else { return nil }

        var data = Data()
        var buf = [UInt8](repeating: 0, count: 4096)
        while true {
            let n = read(fd, &buf, buf.count)
            if n <= 0 { break }
            data.append(contentsOf: buf[0..<n])
        }
        guard let bodyData = extractBody(data) else { return nil }
        return try? JSONSerialization.jsonObject(with: bodyData)
    }

    private static func setTimeout(_ fd: Int32, _ seconds: TimeInterval) {
        var tv = timeval(tv_sec: Int(seconds), tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
    }

    /// 从完整 HTTP 响应中剥离头部，处理 chunked 编码。
    static func extractBody(_ data: Data) -> Data? {
        guard let headerRange = data.range(of: Data("\r\n\r\n".utf8)) else { return nil }
        let headerData = data.subdata(in: 0..<headerRange.lowerBound)
        let bodyData = data.subdata(in: headerRange.upperBound..<data.count)
        let header = String(decoding: headerData, as: UTF8.self).lowercased()
        if header.contains("transfer-encoding: chunked") {
            return dechunk(bodyData)
        }
        return bodyData
    }

    static func dechunk(_ data: Data) -> Data {
        var result = Data()
        var index = data.startIndex
        while index < data.endIndex {
            guard let crlf = data.range(of: Data("\r\n".utf8), in: index..<data.endIndex) else { break }
            let sizeLine = String(decoding: data.subdata(in: index..<crlf.lowerBound), as: UTF8.self)
            let hexPart = sizeLine.split(separator: ";").first.map(String.init) ?? sizeLine
            guard let size = Int(hexPart.trimmingCharacters(in: .whitespaces), radix: 16), size > 0 else { break }
            let chunkStart = crlf.upperBound
            let chunkEnd = data.index(chunkStart, offsetBy: size, limitedBy: data.endIndex) ?? data.endIndex
            result.append(data.subdata(in: chunkStart..<chunkEnd))
            // 跳过 chunk 后的 CRLF
            index = data.index(chunkEnd, offsetBy: 2, limitedBy: data.endIndex) ?? data.endIndex
        }
        return result
    }
}
