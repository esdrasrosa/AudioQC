import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// Pedido HTTP já lido (método, caminho, parâmetros, cabeçalhos, corpo e quem pediu).
public struct HTTPRequest: Sendable {
    public var method: String
    public var path: String
    public var query: [String: String]
    public var headers: [String: String]     // nomes em minúsculas
    public var body: Data
    public var peerIP: String
    /// Pedido feito no próprio computador (127.0.0.1), não por outro aparelho da rede.
    public var isLocal: Bool { peerIP == "127.0.0.1" }
}

/// Servidor HTTP mínimo para o painel no celular. **Só leitura**: serve a página e o status em JSON,
/// nada mais. Exige o código de acesso (vai no link/QR) para não expor o painel a qualquer um no Wi-Fi.
public final class DashboardServer: @unchecked Sendable {
    public let port: UInt16
    public let accessKey: String
    private var listener: NetSocket?
    /// Controles (só do próprio computador): o app/motor decide o que cada ação faz.
    /// Recebe pedidos /api/... que não sejam /api/status; devolve nil para "não encontrado".
    public var controlHandler: (@Sendable (HTTPRequest) -> Response?)?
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
        guard let s = NetSocket.listen(port: port) else {
            return "A porta \(port) já está em uso (outro programa ou outro AudioQC aberto)."
        }
        lock.lock(); listener = s; running = true; lock.unlock()
        let t = Thread { [weak self] in self?.acceptLoop() }
        t.name = "Painel HTTP"
        t.start()
        return nil
    }

    public func stop() {
        lock.lock()
        running = false
        let l = listener
        listener = nil
        lock.unlock()
        l?.close()
    }

    private func acceptLoop() {
        while isRunning {
            lock.lock(); let l = listener; lock.unlock()
            guard let l, l.isOpen else { break }
            guard let (c, peer) = l.accept() else {
                if !isRunning { break }
                Thread.sleep(forTimeInterval: 0.01)
                continue
            }
            queue.async { [weak self] in self?.handle(c, ip: peer.text) }
        }
    }

    // MARK: HTTP

    private func handle(_ c: NetSocket, ip: String) {
        defer { c.close() }
        c.setReceiveTimeout(ms: 3000)
        // cabeçalhos
        var req = Data()
        var headerEnd: Range<Data.Index>?
        while req.count < 16_384, headerEnd == nil {
            guard let d = c.receive() else { break }
            req.append(d)
            headerEnd = req.range(of: Data("\r\n\r\n".utf8))
        }
        guard let he = headerEnd, let headText = String(data: req[..<he.lowerBound], encoding: .utf8) else { return }
        let lines = headText.components(separatedBy: "\r\n")
        let parts = lines.first?.split(separator: " ") ?? []
        guard parts.count >= 2 else { return }
        var headers: [String: String] = [:]
        for l in lines.dropFirst() {
            guard let i = l.firstIndex(of: ":") else { continue }
            headers[l[..<i].lowercased()] = l[l.index(after: i)...].trimmingCharacters(in: .whitespaces)
        }
        // corpo (só pedidos pequenos: controles em JSON)
        var body = Data(req[he.upperBound...])
        let length = min(Int(headers["content-length"] ?? "0") ?? 0, 256_000)
        while body.count < length, let d = c.receive() { body.append(d) }
        if body.count > length { body = body.prefix(length) }
        let target = String(parts[1])
        let comps = URLComponents(string: target)
        var query: [String: String] = [:]
        for q in comps?.queryItems ?? [] { query[q.name] = q.value ?? "" }
        let request = HTTPRequest(method: String(parts[0]), path: comps?.path ?? target, query: query,
                                  headers: headers, body: body, peerIP: ip)
        let response = route(request)
        send(c, response)
    }

    /// Decide a resposta: página e status para todos (com código); controles só no próprio computador.
    func route(_ r: HTTPRequest) -> Response {
        let authorized = DashboardServer.constantTimeEquals(r.query["k"] ?? "", accessKey)
        if r.path.hasPrefix("/api/"), r.path != "/api/status" {
            // controles: precisam do código, de vir do próprio computador e do cabeçalho do AudioQC
            // (o cabeçalho impede que outro site aberto no navegador dispare ações)
            guard authorized, r.isLocal, r.headers["x-audioqc"] == "1" else {
                return Response(status: "403 Forbidden", type: "application/json", body: Data("{\"erro\":\"so no proprio computador\"}".utf8))
            }
            if let h = controlHandler, let resp = h(r) { return resp }
            return Response(status: "404 Not Found", type: "application/json", body: Data("{\"erro\":\"acao desconhecida\"}".utf8))
        }
        return DashboardServer.route(method: r.method, target: r.path + (r.query["k"].map { "?k=" + ($0.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "") } ?? ""),
                                     key: accessKey) { [weak self] in
            guard let self else { return Data("{}".utf8) }
            self.lock.lock(); defer { self.lock.unlock() }
            self.viewers[r.peerIP] = Date()
            return self.statusJSON
        }
    }

    public struct Response: Sendable {
        public var status: String; public var type: String; public var body: Data
        public init(status: String, type: String, body: Data) { self.status = status; self.type = type; self.body = body }
        public static func json(_ obj: Data, status: String = "200 OK") -> Response {
            Response(status: status, type: "application/json; charset=utf-8", body: obj)
        }
    }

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

    private func send(_ c: NetSocket, _ r: Response) {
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
        c.sendAll(out)
    }
}

/// Endereços IPv4 do computador na rede local (para montar o link do celular).
public enum LocalNetwork {
    public struct Address: Sendable, Hashable { public let interface: String; public let ip: String }

    public static func ipv4Addresses() -> [Address] {
        #if os(Windows)
        return primaryAddress().map { [$0] } ?? []
        #else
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
        let list = Array(Set(out)).sorted { (rank($0), $0.ip) < (rank($1), $1.ip) }
        return list.isEmpty ? (primaryAddress().map { [$0] } ?? []) : list
        #endif
    }

    /// Endereço que o sistema usaria para sair para a rede (UDP "connect" não envia nada).
    public static func primaryAddress() -> Address? {
        guard let s = NetSocket.udp(), let a = NetSocket.Address("192.0.2.1", port: 9) else { return nil }
        defer { s.close() }
        guard s.connect(to: a), let local = s.localAddress(), local.text != "0.0.0.0", !local.text.hasPrefix("127.") else { return nil }
        return Address(interface: "rede", ip: local.text)
    }
}

