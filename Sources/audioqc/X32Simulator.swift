import Foundation
import AudioQCCore
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// X32 de mentira para testar a leitura sem uma mesa de verdade.
/// Responde às consultas com um cenário de igreja e manda medidores como a mesa real.
final class X32Simulator: @unchecked Sendable {
    let port: UInt16
    private var fd: Int32 = -1
    private let lock = NSLock()
    private var running = false
    private(set) var writeAttempts: [String] = []
    private(set) var queriesAnswered = 0

    /// Cenário: nome, Lo Cut ligado/freq, compressor, redução do comp (dB), nível de entrada (dBFS), mudo.
    struct Ch { var name: String; var hpOn = true; var hpf = 100.0; var comp = false; var compGR = 0.0; var level = -20.0; var muted = false
                var eq2: (f: Double, g: Double, q: Double) = (500, 0, 2) }
    /// Aux In 1…8: o 7 é o playback do computador pela USB, chegando quente.
    let auxIns: [Ch] = {
        var a = (1...8).map { _ in Ch(name: "", hpOn: false, hpf: 20, level: -120, muted: true) }
        a[6] = Ch(name: "PC PLAYBACK", hpOn: false, hpf: 20, level: -2.0)
        return a
    }()

    let channels: [Ch] = {
        var c = (1...32).map { _ in Ch(name: "", hpOn: false, hpf: 20, level: -120, muted: true) }
        c[0] = Ch(name: "PASTOR", hpOn: false, hpf: 20, comp: true, compGR: 4, level: -18)        // voz sem Lo Cut
        c[1] = Ch(name: "BV 1", hpOn: true, hpf: 110, comp: true, compGR: 15, level: -16)          // comprimido demais
        c[2] = Ch(name: "VIOLAO", hpOn: true, hpf: 90, level: -22, eq2: (280, -3, 1.4))
        c[3] = Ch(name: "BAIXO", hpOn: true, hpf: 35, level: -0.2)                                // saturando
        c[4] = Ch(name: "KICK", hpOn: true, hpf: 40, level: -12)
        c[5] = Ch(name: "TECLADO", hpOn: true, hpf: 60, level: -20)
        return c
    }()

    init(port: UInt16) { self.port = port }

    func start() -> Bool {
        let s = socket(AF_INET, Int32(SIM_SOCK_DGRAM), 0)
        guard s >= 0 else { return false }
        var on: Int32 = 1
        setsockopt(s, SOL_SOCKET, SO_REUSEADDR, &on, socklen_t(MemoryLayout<Int32>.size))
        var tv = timeval(tv_sec: 0, tv_usec: 100_000)
        setsockopt(s, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        var a = sockaddr_in()
        a.sin_family = sa_family_t(AF_INET)
        a.sin_port = port.bigEndian
        a.sin_addr.s_addr = INADDR_ANY
        let ok = withUnsafePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(s, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }
        guard ok == 0 else { close(s); return false }
        fd = s
        running = true
        Thread { [weak self] in self?.loop() }.start()
        return true
    }

    func stop() { lock.lock(); running = false; lock.unlock() }

    private func reply(_ m: OSCMessage, to peer: sockaddr_in) {
        var p = peer
        let d = m.encoded()
        _ = d.withUnsafeBytes { buf in
            withUnsafePointer(to: &p) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                sendto(fd, buf.baseAddress, d.count, 0, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }
        }
    }

    private func value(for address: String) -> OSCMessage.Arg? {
        let p = address.split(separator: "/").map(String.init)
        if p.first == "main" {
            switch p.dropFirst(2).joined(separator: "/") {
            case "dyn/on": return .int(0)
            case "mix/on", "eq/on": return .int(1)
            case "mix/fader": return .float(0.75)
            default: return p.count >= 4 && p[2] == "eq" ? defaultEQ(p.last!) : .float(0)
            }
        }
        if p.count >= 3, p[0] == "auxin", let n = Int(p[1]), (1...8).contains(n) {
            let c = auxIns[n - 1]
            switch p.dropFirst(2).joined(separator: "/") {
            case "config/name": return .string(c.name)
            case "mix/on": return .int(c.muted ? 0 : 1)
            case "mix/fader": return .float(0.75)
            case "preamp/trim": return .float(0.5)
            case "eq/on": return .int(1)
            default: return p.count == 5 && p[2] == "eq" ? defaultEQ(p[4]) : nil
            }
        }
        guard p.count >= 3, p[0] == "ch", let n = Int(p[1]), (1...32).contains(n) else { return nil }
        let c = channels[n - 1]
        switch p.dropFirst(2).joined(separator: "/") {
        case "config/name": return .string(c.name)
        case "mix/on": return .int(c.muted ? 0 : 1)
        case "mix/fader": return .float(0.75)
        case "preamp/hpon": return .int(c.hpOn ? 1 : 0)
        case "preamp/hpf": return .float(X32.normLog(c.hpf, 20, 400))
        case "preamp/hpslope": return .int(0)
        case "eq/on": return .int(1)
        case "dyn/on": return .int(c.comp ? 1 : 0)
        case "dyn/thr": return .float(X32.normLin(-24, -60, 0))
        case "dyn/ratio": return .int(6)            // 4:1
        case "dyn/attack": return .float(X32.normLin(10, 0, 120))
        case "dyn/release": return .float(X32.normLog(100, 5, 4000))
        case "dyn/mgain": return .float(X32.normLin(3, 0, 24))
        case "gate/on": return .int(0)
        case "gate/thr": return .float(0)
        case "gate/range": return .float(1)
        case "eq/2/f": return .float(X32.normLog(c.eq2.f, 20, 20_000))
        case "eq/2/g": return .float(X32.normLin(c.eq2.g, -15, 15))
        case "eq/2/q": return .float(X32.normLog(c.eq2.q, 10, 0.3))
        default: return p.count == 5 && p[2] == "eq" ? defaultEQ(p[4]) : nil
        }
    }

    private func defaultEQ(_ field: String) -> OSCMessage.Arg {
        switch field {
        case "type": return .int(2)
        case "f": return .float(X32.normLog(1000, 20, 20_000))
        case "g": return .float(0.5)
        default: return .float(X32.normLog(2, 10, 0.3))
        }
    }

    /// /meters/0: 32 entradas + 8 Aux In + 8 FX + 16 buses + 6 matrizes = 70 valores.
    private func meters0Blob() -> Data {
        var d = Data()
        func le32(_ u: UInt32) { withUnsafeBytes(of: u.littleEndian) { d.append(contentsOf: $0) } }
        le32(70)
        for c in channels { le32(Float(c.muted ? 0 : pow(10, c.level / 20)).bitPattern) }
        for a in auxIns { le32(Float(a.muted ? 0 : pow(10, a.level / 20)).bitPattern) }
        for _ in 0..<30 { le32(Float(0).bitPattern) }
        return d
    }

    private func metersBlob() -> Data {
        var d = Data()
        func le32(_ u: UInt32) { withUnsafeBytes(of: u.littleEndian) { d.append(contentsOf: $0) } }
        le32(96)
        for c in channels { le32(Float(c.muted ? 0 : pow(10, c.level / 20)).bitPattern) }           // entradas
        for _ in channels { le32(Float(1).bitPattern) }                                              // gate: sem redução
        for c in channels { le32(Float(pow(10, -c.compGR / 20)).bitPattern) }                         // compressor
        return d
    }

    private func loop() {
        var buf = [UInt8](repeating: 0, count: 4096)
        var meterPeer: sockaddr_in?
        var meterUntil = Date.distantPast
        var lastMeter = Date.distantPast
        var lastSel = -1
        while true {
            lock.lock(); let r = running; lock.unlock()
            guard r else { break }
            var peer = sockaddr_in()
            var len = socklen_t(MemoryLayout<sockaddr_in>.size)
            let n = withUnsafeMutablePointer(to: &peer) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { recvfrom(fd, &buf, buf.count, 0, $0, &len) } }
            if n > 0, let m = OSCMessage.decode(Data(buf[0..<n])) {
                switch m.address {
                case "/xinfo":
                    reply(OSCMessage("/xinfo", [.string("127.0.0.1"), .string("X32-SIMULADA"), .string("X32"), .string("4.06")]), to: peer)
                case "/xremote": break
                case "/-stat/selidx":
                    // muda o SEL a cada 6 s entre os canais com nome (para a demonstração)
                    let named = channels.indices.filter { !channels[$0].name.isEmpty }
                    let k = named[Int(Date().timeIntervalSince1970 / 6) % named.count]
                    reply(OSCMessage("/-stat/selidx", [.int(Int32(k))]), to: peer)
                case "/meters":
                    meterPeer = peer
                    meterUntil = Date().addingTimeInterval(10)
                default:
                    if !m.args.isEmpty {
                        lock.lock(); writeAttempts.append(m.address); lock.unlock()   // tentativa de alterar a mesa
                    } else if let v = value(for: m.address) {
                        reply(OSCMessage(m.address, [v]), to: peer)
                        lock.lock(); queriesAnswered += 1; lock.unlock()
                    }
                }
            }
            if let mp = meterPeer, Date() < meterUntil {
                // como a mesa real com /xremote: avisa quando o SEL muda
                let named = channels.indices.filter { !channels[$0].name.isEmpty }
                let k = named[Int(Date().timeIntervalSince1970 / 6) % named.count]
                if k != lastSel {
                    reply(OSCMessage("/-stat/selidx", [.int(Int32(k))]), to: mp)
                    lastSel = k
                }
            }
            if let mp = meterPeer, Date() < meterUntil, Date().timeIntervalSince(lastMeter) > 0.05 {
                reply(OSCMessage("/meters/1", [.blob(metersBlob())]), to: mp)
                reply(OSCMessage("/meters/0", [.blob(meters0Blob())]), to: mp)
                lastMeter = Date()
            }
        }
        close(fd)
    }
}

#if canImport(Glibc)
private let SIM_SOCK_DGRAM = Int32(SOCK_DGRAM.rawValue)
#else
private let SIM_SOCK_DGRAM = SOCK_DGRAM
#endif
