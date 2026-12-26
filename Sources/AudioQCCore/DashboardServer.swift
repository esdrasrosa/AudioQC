import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// Servidor HTTP mínimo para o painel no celular. **Só leitura**: serve a página e o status em JSON,
/// nada mais. Exige o código de acesso (vai no link/QR) para não expor o painel a qualquer um no Wi-Fi.
public final class DashboardServer: @unchecked Sendable {
    public let port: UInt16
    public let accessKey: String
    private var fd: Int32 = -1
    private let lock = NSLock()
    private var running = false
    private var statusJSON = Data("{}".utf8)
    private var viewers: [String: Date] = [:]
    /// Quando cada problema de canal apareceu (para mostrar "há 2 min").
    private var issueFirstSeen: [String: Date] = [:]
    private let queue = DispatchQueue(label: "painel.http", attributes: .concurrent)

    public init(port: UInt16 = 8320, accessKey: String = DashboardServer.newKey()) {
        self.port = port
        self.accessKey = accessKey
    }

    deinit { stop() }

    /// Código curto e legível (sem 0/O/1/I).
    public static func newKey() -> String {
        let alphabet = Array("abcdefghjkmnpqrstuvwxyz23456789")
        return String((0..<8).map { _ in alphabet.randomElement()! })
    }

    /// Atualize com o JSON mais recente (o servidor nunca chama o app; só lê este valor).
    public func update(_ status: DashboardStatus) {
        var st = status
        let now = st.updatedAt
        lock.lock()
        let ids = Set(st.issues.map(\.id))
        issueFirstSeen = issueFirstSeen.filter { ids.contains($0.key) }
        for i in st.issues.indices {
            let first = issueFirstSeen[st.issues[i].id] ?? now
            issueFirstSeen[st.issues[i].id] = first
            st.issues[i].sinceSeconds = max(0, now.timeIntervalSince(first)).rounded()
        }
        lock.unlock()
        let d = st.json()
        lock.lock(); statusJSON = d; lock.unlock()
    }

    /// Aparelhos que abriram o painel nos últimos 10 s.
    public var activeViewers: Int {
        lock.lock(); defer { lock.unlock() }
        let limit = Date().addingTimeInterval(-10)
        return viewers.values.filter { $0 > limit }.count
    }

    public var isRunning: Bool { lock.lock(); defer { lock.unlock() }; return running }

    /// Links para abrir no celular (um por endereço de rede do computador).
    public func urls() -> [String] {
        LocalNetwork.ipv4Addresses().map { "http://\($0.ip):\(port)/?k=\(accessKey)" }
    }

    // MARK: ciclo de vida

    @discardableResult
    public func start() -> String? {
        let s = socket(AF_INET, Int32(STREAM_VALUE), 0)
        guard s >= 0 else { return "Não consegui abrir a conexão de rede." }
        var on: Int32 = 1
        setsockopt(s, SOL_SOCKET, SO_REUSEADDR, &on, socklen_t(MemoryLayout<Int32>.size))
        var a = sockaddr_in()
        a.sin_family = sa_family_t(AF_INET)
        a.sin_port = port.bigEndian
        a.sin_addr.s_addr = INADDR_ANY
        let b = withUnsafePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(s, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }
        guard b == 0, listen(s, 16) == 0 else {
            close(s)
            return "A porta \(port) já está em uso (outro programa ou outro AudioQC aberto)."
        }
        lock.lock(); fd = s; running = true; lock.unlock()
        let t = Thread { [weak self] in self?.acceptLoop() }
        t.name = "Painel HTTP"
        t.start()
        return nil
    }

    public func stop() {
        lock.lock()
        running = false
        let f = fd
        fd = -1
        lock.unlock()
        if f >= 0 { shutdown(f, Int32(SHUT_RDWR)); close(f) }
    }

    private func acceptLoop() {
        while isRunning {
            lock.lock(); let s = fd; lock.unlock()
            guard s >= 0 else { break }
            var peer = sockaddr_in()
            var len = socklen_t(MemoryLayout<sockaddr_in>.size)
            let c = withUnsafeMutablePointer(to: &peer) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { accept(s, $0, &len) } }
            guard c >= 0 else { if !isRunning { break }; usleep(10_000); continue }
            var ipBuf = [CChar](repeating: 0, count: 64)
            var inAddr = peer.sin_addr
            inet_ntop(AF_INET, &inAddr, &ipBuf, socklen_t(ipBuf.count))
            let ip = ipBuf.withUnsafeBufferPointer { String(cString: $0.baseAddress!) }
            queue.async { [weak self] in self?.handle(c, ip: ip) }
        }
    }

    // MARK: HTTP

    private func handle(_ c: Int32, ip: String) {
        defer { close(c) }
        #if canImport(Darwin)
        var on: Int32 = 1
        setsockopt(c, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        #endif
        var tv = timeval(tv_sec: 3, tv_usec: 0)
        setsockopt(c, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        var req = [UInt8]()
        var buf = [UInt8](repeating: 0, count: 4096)
        while req.count < 16_384 {
            let n = recv(c, &buf, buf.count, 0)
            if n <= 0 { break }
            req += buf[0..<n]
            if req.count >= 4, req.suffix(4) == [13, 10, 13, 10] { break }
            if let s = String(bytes: req, encoding: .utf8), s.contains("\r\n\r\n") { break }
        }
        guard let text = String(bytes: req, encoding: .utf8),
              let line = text.split(separator: "\r\n", maxSplits: 1).first else { return }
        let parts = line.split(separator: " ")
        guard parts.count >= 2 else { return }
        let method = String(parts[0])
        let target = String(parts[1])
        let response = DashboardServer.route(method: method, target: target, key: accessKey) { [weak self] in
            guard let self else { return Data("{}".utf8) }
            self.lock.lock(); defer { self.lock.unlock() }
            self.viewers[ip] = Date()
            return self.statusJSON
        }
        send(c, response)
    }

    public struct Response { public var status: String; public var type: String; public var body: Data }

    /// Rotas: "/" (página), "/api/status" (JSON). Tudo mais: 404. Só GET/HEAD.
    public static func route(method: String, target: String, key: String, status: () -> Data) -> Response {
        guard method == "GET" || method == "HEAD" else {
            return Response(status: "405 Method Not Allowed", type: "text/plain; charset=utf-8", body: Data("Somente leitura.".utf8))
        }
        let comps = URLComponents(string: target)
        let path = comps?.path ?? target
        let k = comps?.queryItems?.first { $0.name == "k" }?.value ?? ""
        let authorized = constantTimeEquals(k, key)
        switch path {
        case "/", "/painel":
            guard authorized else {
                return Response(status: "403 Forbidden", type: "text/html; charset=utf-8", body: Data(DashboardPage.locked.utf8))
            }
            return Response(status: "200 OK", type: "text/html; charset=utf-8", body: Data(DashboardPage.html.utf8))
        case "/api/status":
            guard authorized else { return Response(status: "403 Forbidden", type: "application/json", body: Data("{\"erro\":\"codigo\"}".utf8)) }
            return Response(status: "200 OK", type: "application/json; charset=utf-8", body: status())
        default:
            return Response(status: "404 Not Found", type: "text/plain; charset=utf-8", body: Data("Não encontrado".utf8))
        }
    }

    static func constantTimeEquals(_ a: String, _ b: String) -> Bool {
        let x = Array(a.utf8), y = Array(b.utf8)
        guard x.count == y.count else { return false }
        return zip(x, y).reduce(UInt8(0)) { $0 | ($1.0 ^ $1.1) } == 0
    }

    private func send(_ c: Int32, _ r: Response) {
        let head = "HTTP/1.1 \(r.status)\r\n" +
            "Content-Type: \(r.type)\r\n" +
            "Content-Length: \(r.body.count)\r\n" +
            "Cache-Control: no-store\r\n" +
            "X-Content-Type-Options: nosniff\r\n" +
            "X-Frame-Options: DENY\r\n" +
            "Referrer-Policy: no-referrer\r\n" +
            "Content-Security-Policy: default-src 'self'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; connect-src 'self'\r\n" +
            "Connection: close\r\n\r\n"
        var out = Data(head.utf8)
        out.append(r.body)
        var sent = 0
        out.withUnsafeBytes { p in
            while sent < out.count {
                #if canImport(Glibc)
                let n = Glibc.send(c, p.baseAddress! + sent, out.count - sent, Int32(MSG_NOSIGNAL))
                #else
                let n = Darwin.send(c, p.baseAddress! + sent, out.count - sent, 0)
                #endif
                if n <= 0 { break }
                sent += n
            }
        }
    }
}

/// Endereços IPv4 do computador na rede local (para montar o link do celular).
public enum LocalNetwork {
    public struct Address: Sendable, Hashable { public let interface: String; public let ip: String }

    public static func ipv4Addresses() -> [Address] {
        var out: [Address] = []
        var ifap: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifap) == 0, let first = ifap else { return [] }
        defer { freeifaddrs(ifap) }
        var p: UnsafeMutablePointer<ifaddrs>? = first
        while let i = p {
            defer { p = i.pointee.ifa_next }
            guard let sa = i.pointee.ifa_addr, sa.pointee.sa_family == sa_family_t(AF_INET) else { continue }
            let flags = Int32(i.pointee.ifa_flags)
            guard flags & Int32(IFF_UP) != 0, flags & Int32(IFF_LOOPBACK) == 0 else { continue }
            var host = [CChar](repeating: 0, count: 64)
            sa.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { sin in
                var addr = sin.pointee.sin_addr
                inet_ntop(AF_INET, &addr, &host, socklen_t(host.count))
            }
            let ip = host.withUnsafeBufferPointer { String(cString: $0.baseAddress!) }
            let name = String(cString: i.pointee.ifa_name)
            if ip.hasPrefix("169.254.") { continue }          // sem DHCP
            out.append(Address(interface: name, ip: ip))
        }
        // Wi-Fi/Ethernet de rede privada primeiro
        func rank(_ a: Address) -> Int {
            let priv = a.ip.hasPrefix("192.168.") || a.ip.hasPrefix("10.") || a.ip.range(of: #"^172\.(1[6-9]|2\d|3[01])\."#, options: .regularExpression) != nil
            return (priv ? 0 : 2) + (a.interface.hasPrefix("en") || a.interface.hasPrefix("eth") || a.interface.hasPrefix("wl") ? 0 : 1)
        }
        return Array(Set(out)).sorted { (rank($0), $0.ip) < (rank($1), $1.ip) }
    }
}

#if canImport(Glibc)
private let STREAM_VALUE = Int32(SOCK_STREAM.rawValue)
#else
private let STREAM_VALUE = SOCK_STREAM
#endif
