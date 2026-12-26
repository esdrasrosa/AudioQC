import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// Conexão UDP com uma X32/M32. **Somente leitura**: só envia consultas (endereço sem valor),
/// /xinfo, /xremote e o pedido de medidores. Qualquer outra mensagem é recusada antes de sair.
public final class X32Client: @unchecked Sendable {
    public enum Status: Equatable, Sendable {
        case idle, connecting, connected, noResponse, failed(String)
    }

    public let host: String
    public let port: UInt16
    private var fd: Int32 = -1
    private var addr = sockaddr_in()
    private let lock = NSLock()
    private var _state = X32State()
    private var _status: Status = .idle
    private var running = false
    private var lastReply: Date?
    private var receiver: Thread?
    private var sender: Thread?

    /// Chamado (em thread de rede) quando algo muda; use para atualizar a interface.
    public var onUpdate: (@Sendable () -> Void)?

    public init(host: String, port: UInt16 = X32.port) {
        self.host = host
        self.port = port
    }

    deinit { stop() }

    public var state: X32State { lock.lock(); defer { lock.unlock() }; return _state }
    public var status: Status { lock.lock(); defer { lock.unlock() }; return _status }

    // MARK: ciclo de vida

    public func start() {
        lock.lock()
        guard !running else { lock.unlock(); return }
        running = true
        _status = .connecting
        lock.unlock()
        guard openSocket() else { return }
        let r = Thread { [weak self] in self?.receiveLoop() }
        r.name = "X32 receive"
        r.start()
        receiver = r
        let s = Thread { [weak self] in self?.sendLoop() }
        s.name = "X32 send"
        s.start()
        sender = s
    }

    public func stop() {
        lock.lock()
        running = false
        let f = fd
        fd = -1
        lock.unlock()
        if f >= 0 { close(f) }
    }

    private func setStatus(_ s: Status) {
        lock.lock(); _status = s; lock.unlock()
        onUpdate?()
    }

    private func openSocket() -> Bool {
        let s = socket(AF_INET, Int32(SOCK_DGRAM_VALUE), 0)
        guard s >= 0 else { setStatus(.failed("Não consegui abrir a conexão de rede.")); return false }
        var tv = timeval(tv_sec: 0, tv_usec: 200_000)
        setsockopt(s, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        var a = sockaddr_in()
        a.sin_family = sa_family_t(AF_INET)
        a.sin_port = port.bigEndian
        guard inet_pton(AF_INET, host, &a.sin_addr) == 1 else {
            close(s)
            setStatus(.failed("Endereço IP inválido: \(host)"))
            return false
        }
        lock.lock(); fd = s; addr = a; lock.unlock()
        return true
    }

    // MARK: envio (somente leitura)

    /// Mensagens permitidas: consulta sem valor, ou os pedidos de assinatura/medidores.
    public static func isReadOnly(_ m: OSCMessage) -> Bool {
        if m.args.isEmpty { return true }
        return m.address == "/meters" && m.args.count == 1 && m.string?.hasPrefix("/meters/") == true
    }

    @discardableResult
    func send(_ m: OSCMessage) -> Bool {
        guard X32Client.isReadOnly(m) else { return false }   // nunca altera a mesa
        lock.lock(); let f = fd; var a = addr; lock.unlock()
        guard f >= 0 else { return false }
        let d = m.encoded()
        let n = d.withUnsafeBytes { buf in
            withUnsafePointer(to: &a) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    sendto(f, buf.baseAddress, d.count, 0, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
        }
        return n == d.count
    }

    private var isRunning: Bool { lock.lock(); defer { lock.unlock() }; return running }

    private func sendLoop() {
        // 1) identifica a mesa
        send(OSCMessage("/xinfo"))
        // 2) lê todos os parâmetros, em lotes para não afogar a mesa
        let queries = X32.allQueries
        for (i, q) in queries.enumerated() {
            guard isRunning else { return }
            send(OSCMessage(q))
            if i % 40 == 39 { usleep(15_000) }
        }
        // 3) assina mudanças e medidores (a mesa esquece em 10 s: renova a cada 9 s)
        var lastRenew = Date.distantPast
        while isRunning {
            if Date().timeIntervalSince(lastRenew) >= 9 {
                send(X32.xremote)
                send(X32.metersRequest)
                send(X32.metersAuxRequest)
                send(OSCMessage("/xinfo"))
                send(OSCMessage("/-stat/selidx"))
                lastRenew = Date()
            }
            lock.lock(); let lr = lastReply; let st = _status; lock.unlock()
            if let lr, Date().timeIntervalSince(lr) > 5, st == .connected { setStatus(.noResponse) }
            if lr == nil, st == .connecting, Date().timeIntervalSince(lastRenew) > 3 { setStatus(.noResponse) }
            usleep(200_000)
        }
    }

    // MARK: recepção

    private func receiveLoop() {
        var buf = [UInt8](repeating: 0, count: 65_536)
        var lastNotify = Date.distantPast
        while isRunning {
            lock.lock(); let f = fd; lock.unlock()
            guard f >= 0 else { break }
            let n = recv(f, &buf, buf.count, 0)
            guard n > 0 else { continue }
            guard let m = OSCMessage.decode(Data(buf[0..<n])) else { continue }
            lock.lock()
            let known = _state.apply(m)
            if known {
                lastReply = Date()
                if _status != .connected { _status = .connected }
            }
            lock.unlock()
            // avisa a interface no máximo ~10×/s
            if known, Date().timeIntervalSince(lastNotify) > 0.1 {
                lastNotify = Date()
                onUpdate?()
            }
        }
    }

    // MARK: descoberta na rede

    public struct Found: Sendable, Hashable { public let ip: String; public let name: String; public let model: String; public let firmware: String }

    /// Procura mesas na rede local enviando /xinfo em broadcast (como o Companion faz).
    public static func discover(timeout: Double = 1.5, broadcast: String = "255.255.255.255", port: UInt16 = X32.port) -> [Found] {
        let s = socket(AF_INET, Int32(SOCK_DGRAM_VALUE), 0)
        guard s >= 0 else { return [] }
        defer { close(s) }
        var on: Int32 = 1
        setsockopt(s, SOL_SOCKET, SO_BROADCAST, &on, socklen_t(MemoryLayout<Int32>.size))
        var tv = timeval(tv_sec: 0, tv_usec: 200_000)
        setsockopt(s, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        var a = sockaddr_in()
        a.sin_family = sa_family_t(AF_INET)
        a.sin_port = port.bigEndian
        inet_pton(AF_INET, broadcast, &a.sin_addr)
        let d = OSCMessage("/xinfo").encoded()
        _ = d.withUnsafeBytes { buf in
            withUnsafePointer(to: &a) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    sendto(s, buf.baseAddress, d.count, 0, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
        }
        var found = Set<Found>()
        var buf = [UInt8](repeating: 0, count: 2048)
        let end = Date().addingTimeInterval(timeout)
        while Date() < end {
            let n = recv(s, &buf, buf.count, 0)
            guard n > 0, let m = OSCMessage.decode(Data(buf[0..<n])), m.address == "/xinfo" else { continue }
            let v = m.args.compactMap { if case .string(let x) = $0 { return x }; return nil }
            if v.count >= 4 { found.insert(Found(ip: v[0], name: v[1], model: v[2], firmware: v[3])) }
        }
        return found.sorted { $0.ip < $1.ip }
    }
}

#if canImport(Glibc)
private let SOCK_DGRAM_VALUE = Int32(SOCK_DGRAM.rawValue)
#else
private let SOCK_DGRAM_VALUE = SOCK_DGRAM
#endif
