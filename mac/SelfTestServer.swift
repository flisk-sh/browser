import Cocoa
import Darwin

// Throwaway loopback HTTP server for the download checks (SelfTestPress_toolbar.swift). The checks need a real attachment
// response so the browser's own WKWebView download path makes the row. The toolbar checks also use these HTML routes:
//   /toolbar-page   a short page for navigation history
//   /toolbar-loading   an unfinished HTML response that keeps WKWebView loading
//   /file   a 256 KB attachment, sent at once: the row runs briefly, then finishes
//   /slow   an attachment that trickles 16 KB every 0.2 s for as long as the client keeps reading: the row stays running
// It listens on 127.0.0.1 only, serves nothing else, and stop() closes the listener and every connection. It uses plain
// sockets on background threads: a Network.framework listener left the main run loop stalled in this app.
final class SelfTestFileServer {
    private let lock = NSLock()
    private var clients: [Int32] = []
    private var stopped = false
    private(set) var port: UInt16 = 0

    /// Nil when the loopback socket cannot be bound.
    init?() {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        var yes: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = 0
        addr.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))
        let bound = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        guard bound == 0, listen(fd, 8) == 0 else { close(fd); return nil }
        var got = sockaddr_in()
        var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafeMutablePointer(to: &got) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(fd, $0, &len) }
        }
        port = UInt16(bigEndian: got.sin_port)
        DispatchQueue.global(qos: .utility).async { self.acceptLoop(fd) }
    }

    func url(_ path: String) -> URL { URL(string: "http://127.0.0.1:\(port)\(path)")! }

    /// Closes the listener and every open connection.
    func stop() {
        lock.lock()
        guard !stopped else { return lock.unlock() }
        stopped = true
        let open = clients
        lock.unlock()
        // A blocked accept() returns only for a connection, so wake it; acceptLoop sees `stopped` and closes the listener.
        let wake = socket(AF_INET, SOCK_STREAM, 0)
        if wake >= 0 {
            var addr = sockaddr_in()
            addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            addr.sin_family = sa_family_t(AF_INET)
            addr.sin_port = port.bigEndian
            addr.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))
            _ = withUnsafePointer(to: &addr) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(wake, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
            }
            close(wake)
        }
        for c in open { shutdown(c, SHUT_RDWR) }
    }

    private func isStopped() -> Bool { lock.lock(); defer { lock.unlock() }; return stopped }

    private func acceptLoop(_ fd: Int32) {
        while true {
            let c = accept(fd, nil, nil)
            if isStopped() {
                if c >= 0 { close(c) }
                close(fd)
                return
            }
            if c < 0 { close(fd); return }
            var timeout = timeval(tv_sec: 5, tv_usec: 0)
            setsockopt(c, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
            lock.lock(); clients.append(c); lock.unlock()
            DispatchQueue.global(qos: .utility).async { self.serve(c) }
        }
    }

    private func serve(_ c: Int32) {
        var buf = [UInt8](repeating: 0, count: 4096)
        let n = read(c, &buf, buf.count)
        let request = n > 0 ? String(decoding: buf[0..<n], as: UTF8.self) : ""
        let line = request.components(separatedBy: "\r\n").first ?? ""
        if line.hasPrefix("GET /toolbar-loading ") {
            if sendAll(c, Array("HTTP/1.1 200 OK\r\nContent-Type: text/html\r\nContent-Length: 1048576\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n<!doctype html><title>Loading</title>".utf8)) {
                let chunk = [UInt8](repeating: 0x20, count: 1024)
                while !isStopped() && sendAll(c, chunk) { usleep(200_000) }
            }
        } else if line.hasPrefix("GET /toolbar-page ") {
            let body = "<!doctype html><title>Toolbar fixture</title>"
            _ = sendAll(c, Array("HTTP/1.1 200 OK\r\nContent-Type: text/html\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n\(body)".utf8))
        } else if line.hasPrefix("GET /slow ") {
            if sendAll(c, Array(head(name: "selftest-slow.bin", length: 50 * 1024 * 1024).utf8)) {
                let chunk = [UInt8](repeating: 0x42, count: 16 * 1024)
                while sendAll(c, chunk) { usleep(200_000) }
            }
        } else if line.hasPrefix("GET /file ") {
            let body = [UInt8](repeating: 0x41, count: 256 * 1024)
            _ = sendAll(c, Array(head(name: "selftest-download.bin", length: body.count).utf8) + body)
        } else {
            _ = sendAll(c, Array("HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\nConnection: close\r\n\r\n".utf8))
        }
        lock.lock(); clients.removeAll { $0 == c }; lock.unlock()
        close(c)
    }

    private func head(name: String, length: Int) -> String {
        "HTTP/1.1 200 OK\r\nContent-Type: application/octet-stream\r\n" +
        "Content-Disposition: attachment; filename=\"\(name)\"\r\n" +
        "Content-Length: \(length)\r\nConnection: close\r\n\r\n"
    }

    /// Writes every byte, or returns false when the client has gone away.
    private func sendAll(_ c: Int32, _ bytes: [UInt8]) -> Bool {
        bytes.withUnsafeBytes { p -> Bool in
            var sent = 0
            while sent < bytes.count {
                let w = send(c, p.baseAddress! + sent, bytes.count - sent, MSG_NOSIGNAL)
                if w <= 0 { return false }
                sent += w
            }
            return true
        }
    }
}

extension SelfTest {
    /// Navigates the current tab to a fixture route and waits until the newest download row reaches `state`. Then `body`
    /// gets the row and a `finish` that removes the row and its file, stops the server, and calls `done`. A row that never
    /// reaches `state` ends the check with that failure, after the same cleanup.
    static func withFixtureDownload(_ app: App, slow: Bool, state: DownloadItem.State, _ done: @escaping Done,
                                    _ body: @escaping (DownloadItem, @escaping Done) -> Void) {
        guard let server = SelfTestFileServer() else { return done(.fail("local download server did not start")) }
        let before = DownloadManager.shared.items.count
        var row: DownloadItem?
        let finish: Done = { o in
            server.stop()
            if let r = row {
                if let u = r.destination { try? FileManager.default.removeItem(at: u) }
                DownloadManager.shared.forget(r)
            }
            done(o)
        }
        app.tab.web.load(URLRequest(url: server.url(slow ? "/slow" : "/file")))
        expect(within: 10, {
            guard DownloadManager.shared.items.count > before, let r = DownloadManager.shared.items.first else { return false }
            return r.state == state
        }, pass: "fixture download row reached \(state)", fail: "fixture download did not reach \(state) within 10s") { o in
            if DownloadManager.shared.items.count > before { row = DownloadManager.shared.items.first }
            guard case .pass = o, let r = row else { return finish(o) }
            body(r, finish)
        }
    }
}
