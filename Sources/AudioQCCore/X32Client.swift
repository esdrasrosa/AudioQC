import Foundation

/// Conexão UDP com uma X32/M32. **Somente leitura**: só envia consultas (endereço sem valor),
/// /xinfo, /xremote e o pedido de medidores. Qualquer outra mensagem é recusada antes de sair.
public final class X32Client: @unchecked Sendable {
    public enum Status: Equatable, Sendable {
        case idle, connecting, connected, noResponse, failed(String)
    }

    public let host: String
    public let port: UInt16
    private var sock: NetSocket?
    private var addr: NetSocket.Address?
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
        let s = sock
        sock = nil
        lock.unlock()
        s?.close()
    }

    private func setStatus(_ s: Status) {
        lock.lock(); _status = s; lock.unlock()
        onUpdate?()
    }

    private func openSocket() -> Bool {
        guard let a = NetSocket.Address(host, port: port) else {
            setStatus(.failed("Endereço IP inválido: \(host)"))
            return false
        }
        guard let s = NetSocket.udp() else { setStatus(.failed("Não consegui abrir a conexão de rede.")); return false }
        s.setReceiveTimeout(ms: 200)
        lock.lock(); sock = s; addr = a; lock.unlock()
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
        lock.lock(); let s = sock; let a = addr; lock.unlock()
        guard let s, let a else { return false }
        return s.send(m.encoded(), to: a)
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
            if i % 40 == 39 { Thread.sleep(forTimeInterval: 0.015) }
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
            Thread.sleep(forTimeInterval: 0.2)
        }
    }

    // MARK: recepção

    private func receiveLoop() {
        var lastNotify = Date.distantPast
        while isRunning {
            lock.lock(); let s = sock; lock.unlock()
            guard let s, s.isOpen else { break }
            guard let (data, _) = s.receiveFrom() else { continue }
            guard let m = OSCMessage.decode(data) else { continue }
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
        guard let s = NetSocket.udp(), let a = NetSocket.Address(broadcast, port: port) else { return [] }
        defer { s.close() }
        s.enableBroadcast()
        s.setReceiveTimeout(ms: 200)
        s.send(OSCMessage("/xinfo").encoded(), to: a)
        var found = Set<Found>()
        let end = Date().addingTimeInterval(timeout)
        while Date() < end {
            guard let (data, _) = s.receiveFrom(max: 2048), let m = OSCMessage.decode(data), m.address == "/xinfo" else { continue }
            let v = m.args.compactMap { if case .string(let x) = $0 { return x }; return nil }
            if v.count >= 4 { found.insert(Found(ip: v[0], name: v[1], model: v[2], firmware: v[3])) }
        }
        return found.sorted { $0.ip < $1.ip }
    }
}

