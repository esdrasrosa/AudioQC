import Foundation

/// Protocolo de rede (OSC, UDP 10023) das mesas Behringer X32 / Midas M32 — somente leitura.
/// Faixas e endereços conferidos no "Unofficial X32 OSC Protocol" (P. Maillot) e no python-x32.
public enum X32 {
    public static let port: UInt16 = 10023
    public static let channelCount = 32
    /// Aux In 1…8 (ex.: playback/computador pela USB). Internamente são os "canais" 33…40,
    /// a mesma numeração que a X32 usa no SEL (/-stat/selidx 32…39).
    public static let auxInCount = 8
    public static let lastNumber = channelCount + auxInCount
    public static func auxIn(_ n: Int) -> String { String(format: "/auxin/%02d", n) }

    /// Endereços lidos de cada Aux In (não tem Lo Cut, compressor nem gate na X32).
    public static func auxInQueries(_ n: Int) -> [String] {
        let c = auxIn(n)
        var q = ["\(c)/config/name", "\(c)/mix/on", "\(c)/mix/fader", "\(c)/preamp/trim", "\(c)/eq/on"]
        for b in 1...4 { q += ["\(c)/eq/\(b)/type", "\(c)/eq/\(b)/f", "\(c)/eq/\(b)/g", "\(c)/eq/\(b)/q"] }
        return q
    }

    // MARK: conversões (a mesa manda floats normalizados 0…1)
    public static func logf(_ x: Float, _ lo: Double, _ hi: Double) -> Double { lo * pow(hi / lo, Double(min(max(x, 0), 1))) }
    public static func linf(_ x: Float, _ lo: Double, _ hi: Double) -> Double { lo + (hi - lo) * Double(min(max(x, 0), 1)) }
    public static func normLog(_ v: Double, _ lo: Double, _ hi: Double) -> Float { Float(log(v / lo) / log(hi / lo)) }
    public static func normLin(_ v: Double, _ lo: Double, _ hi: Double) -> Float { Float((v - lo) / (hi - lo)) }

    public static let eqTypes = ["LCut", "LShv", "PEQ", "VEQ", "HShv", "HCut"]
    public static let ratios: [Double] = [1.1, 1.3, 1.5, 2, 2.5, 3, 4, 5, 7, 10, 20, 100]
    public static let hpSlopes = [12, 18, 24]

    public static func ch(_ n: Int) -> String { String(format: "/ch/%02d", n) }

    /// Endereços lidos de cada canal (1…32).
    public static func channelQueries(_ n: Int) -> [String] {
        let c = ch(n)
        var q = ["\(c)/config/name", "\(c)/mix/on", "\(c)/mix/fader", "\(c)/preamp/hpon", "\(c)/preamp/hpf", "\(c)/preamp/hpslope",
                 "\(c)/eq/on", "\(c)/dyn/on", "\(c)/dyn/thr", "\(c)/dyn/ratio", "\(c)/dyn/attack", "\(c)/dyn/release",
                 "\(c)/dyn/mgain", "\(c)/gate/on", "\(c)/gate/thr", "\(c)/gate/range"]
        for b in 1...4 { q += ["\(c)/eq/\(b)/type", "\(c)/eq/\(b)/f", "\(c)/eq/\(b)/g", "\(c)/eq/\(b)/q"] }
        return q
    }

    /// Master (MAIN LR): 6 bandas de EQ e compressor.
    public static let mainQueries: [String] = {
        var q = ["/main/st/mix/on", "/main/st/mix/fader", "/main/st/eq/on", "/main/st/dyn/on", "/main/st/dyn/thr",
                 "/main/st/dyn/ratio", "/main/st/dyn/attack", "/main/st/dyn/release", "/main/st/dyn/mgain"]
        for b in 1...6 { q += ["/main/st/eq/\(b)/type", "/main/st/eq/\(b)/f", "/main/st/eq/\(b)/g", "/main/st/eq/\(b)/q"] }
        return q
    }()

    public static var allQueries: [String] {
        ["/xinfo", "/-stat/selidx"] + (1...channelCount).flatMap(channelQueries) + (1...auxInCount).flatMap(auxInQueries) + mainQueries
    }

    /// Pedido de medidores: /meters/1 = 32 entradas + 32 reduções do gate + 32 do compressor.
    public static let metersRequest = OSCMessage("/meters", [.string("/meters/1")])
    /// /meters/0: 32 entradas, 8 Aux In (posições 32…39), 8 retornos de FX, 16 buses e 6 matrizes.
    public static let metersAuxRequest = OSCMessage("/meters", [.string("/meters/0")])
    /// Pede à mesa para avisar mudanças por ~10 s (renovar a cada 9 s).
    public static let xremote = OSCMessage("/xremote")
}

public struct X32EQBand: Codable, Sendable, Equatable {
    public var type = 2           // índice em X32.eqTypes (PEQ)
    public var frequencyHz = 1000.0
    public var gainDB = 0.0
    public var q = 2.0
    public var typeName: String { X32.eqTypes.indices.contains(type) ? X32.eqTypes[type] : "?" }
    public var isNeutral: Bool { abs(gainDB) < 0.3 && type != 0 && type != 5 }
}

public struct X32Channel: Codable, Sendable, Equatable, Identifiable {
    public var id: Int { number }
    public var number: Int          // 1…32 (0 = master)
    public var name = ""
    public var muted = false
    public var faderLevel: Double = 0          // 0…1 (0.75 ≈ 0 dB)
    public var hpOn = false
    public var hpfHz = 20.0
    public var hpSlope = 12
    public var eqOn = true
    public var bands: [X32EQBand] = Array(repeating: X32EQBand(), count: 4)
    public var compOn = false
    public var compThresholdDB = 0.0
    public var compRatio = 3.0
    public var compAttackMs = 10.0
    public var compReleaseMs = 100.0
    public var compMakeupDB = 0.0
    public var gateOn = false
    public var gateThresholdDB = -80.0
    public var gateRangeDB = 60.0
    // medidores (atualizados ~20×/s)
    public var meterDB = -120.0       // entrada, dBFS
    public var peakHoldDB = -120.0    // máximo recente
    public var gateGRDB = 0.0         // redução do gate (dB, ≥ 0)
    public var compGRDB = 0.0         // redução do compressor (dB, ≥ 0)
    public var clipCount = 0

    public init(number: Int, bandCount: Int = 4) {
        self.number = number
        bands = Array(repeating: X32EQBand(), count: bandCount)
    }

    public var label: String {
        let n = name.trimmingCharacters(in: .whitespaces)
        if number == 0 { return "MAIN LR" }
        let base = isAuxIn ? "Aux In \(number - X32.channelCount)" : "Canal \(number)"
        return n.isEmpty ? base : "\(base) '\(n)'"
    }

    /// Fader em dB (curva de 4 segmentos da X32).
    public var faderDB: Double {
        let f = faderLevel
        if f >= 0.5 { return f * 40 - 30 }
        if f >= 0.25 { return f * 80 - 50 }
        if f >= 0.0625 { return f * 160 - 70 }
        return f <= 0 ? -.infinity : f * 480 - 90
    }

    public var isActive: Bool { !muted && peakHoldDB > -60 }
    /// Aux In (33…40 = Aux In 1…8): só TRIM, EQ e fader na X32.
    public var isAuxIn: Bool { number > X32.channelCount }
    public var trimDB = 0.0
    /// "7" para canal, "A7" para Aux In 7.
    public var shortNumber: String { number == 0 ? "LR" : isAuxIn ? "A\(number - X32.channelCount)" : "\(number)" }

    /// Resumo do EQ, compressor e filtro ("Lo Cut 101 Hz · Low Mid 497 Hz −3.0 dB · Comp 3:1").
    public var summary: String {
        var p: [String] = []
        if number > 0 && !isAuxIn { p.append(hpOn ? "Lo Cut \(Int(hpfHz.rounded())) Hz" : "Lo Cut desligado") }
        if isAuxIn && abs(trimDB) >= 0.5 { p.append(String(format: "Trim %@%.1f dB", trimDB >= 0 ? "+" : "−", abs(trimDB))) }
        if !eqOn { p.append("EQ desligado") } else {
            let names = bands.count == 6 ? ["Low", "Low 2", "Low Mid", "High Mid", "High 2", "High"] : ["Low", "Low Mid", "High Mid", "High"]
            for (i, b) in bands.enumerated() where !b.isNeutral {
                let f = b.frequencyHz >= 1000 ? String(format: "%.1f kHz", b.frequencyHz / 1000) : String(format: "%.0f Hz", b.frequencyHz)
                p.append(String(format: "%@ %@ %@%.1f dB", names[i], f, b.gainDB >= 0 ? "+" : "−", abs(b.gainDB)))
            }
        }
        if compOn { p.append(String(format: "Comp %@:1 (thr %.0f)", X32Channel.fmtRatio(compRatio), compThresholdDB)) }
        if gateOn { p.append(String(format: "Gate (thr %.0f)", gateThresholdDB)) }
        return p.joined(separator: " · ")
    }

    static func fmtRatio(_ r: Double) -> String { r == r.rounded() ? String(format: "%.0f", r) : String(format: "%.1f", r) }
}

/// Estado da mesa como o app o conhece.
public struct X32State: Codable, Sendable {
    public var ip = ""
    public var deviceName = ""
    public var model = ""
    public var firmware = ""
    public var channels: [X32Channel] = (1...X32.channelCount).map { X32Channel(number: $0) }
    public var auxIns: [X32Channel] = (1...X32.auxInCount).map { X32Channel(number: X32.channelCount + $0) }
    /// Canais 1…32 e Aux In 1…8 (o master fica em `main`).
    public var allChannels: [X32Channel] { channels + auxIns }
    public func channel(_ n: Int) -> X32Channel? {
        if n == 0 { return main }
        if (1...X32.channelCount).contains(n) { return channels[n - 1] }
        if n > X32.channelCount && n <= X32.lastNumber { return auxIns[n - X32.channelCount - 1] }
        return nil
    }
    public var main = X32Channel(number: 0, bandCount: 6)
    public var lastMeterUpdate: Date?
    public var parametersRead = 0
    /// Canal com o SEL apertado na mesa (1…32), se for um canal de entrada.
    public var selectedChannel: Int?
    public var selectionChangedAt: Date?
    /// DE/PARA instrumento ↔ canal (escolhas do usuário; o resto é pelo nome).
    public var channelMap = ChannelMap()

    /// Instrumento do canal, respeitando o DE/PARA.
    public func role(of c: X32Channel) -> ChannelRole? {
        c.number == 0 ? nil : channelMap.role(ofChannel: c.number, name: c.name)
    }

    public init() {}

    /// Aplica uma resposta/atualização da mesa. Devolve true se reconheceu o endereço.
    @discardableResult
    public mutating func apply(_ m: OSCMessage, now: Date = Date()) -> Bool {
        let a = m.address
        if a == "/xinfo" {
            let s = m.args.compactMap { if case .string(let v) = $0 { return v }; return nil }
            if s.count >= 4 { ip = s[0]; deviceName = s[1]; model = s[2]; firmware = s[3] }
            return true
        }
        if a == "/meters/1", let b = m.blob { applyMeters(b, now: now); return true }
        if a == "/meters/0", let b = m.blob { applyAuxMeters(b, now: now); return true }
        if a == "/-stat/selidx" {
            let idx = m.int ?? -1
            let sel: Int? = (0..<X32.lastNumber).contains(idx) ? idx + 1 : nil   // 32…39 = Aux In
            if sel != selectedChannel { selectedChannel = sel; selectionChangedAt = now }
            return true
        }
        let parts = a.split(separator: "/").map(String.init)
        guard parts.count >= 3 else { return false }
        if parts[0] == "ch", let n = Int(parts[1]), (1...X32.channelCount).contains(n) {
            guard apply(&channels[n - 1], Array(parts.dropFirst(2)), m) else { return false }
        } else if parts[0] == "auxin", let n = Int(parts[1]), (1...X32.auxInCount).contains(n) {
            guard apply(&auxIns[n - 1], Array(parts.dropFirst(2)), m) else { return false }
        } else if parts[0] == "main", parts[1] == "st" {
            guard apply(&main, Array(parts.dropFirst(2)), m) else { return false }
        } else { return false }
        parametersRead += 1
        return true
    }

    private func apply(_ c: inout X32Channel, _ p: [String], _ m: OSCMessage) -> Bool {
        let f = m.float ?? 0
        let i = m.int ?? 0
        switch p {
        case ["config", "name"]: c.name = m.string ?? ""
        case ["mix", "on"]: c.muted = i == 0
        case ["mix", "fader"]: c.faderLevel = Double(f)
        case ["preamp", "trim"]: c.trimDB = X32.linf(f, -12, 12)
        case ["preamp", "hpon"]: c.hpOn = i != 0
        case ["preamp", "hpf"]: c.hpfHz = X32.logf(f, 20, 400)
        case ["preamp", "hpslope"]: c.hpSlope = X32.hpSlopes[min(max(i, 0), 2)]
        case ["eq", "on"]: c.eqOn = i != 0
        case ["dyn", "on"]: c.compOn = i != 0
        case ["dyn", "thr"]: c.compThresholdDB = X32.linf(f, -60, 0)
        case ["dyn", "ratio"]: c.compRatio = X32.ratios[min(max(i, 0), X32.ratios.count - 1)]
        case ["dyn", "attack"]: c.compAttackMs = X32.linf(f, 0, 120)
        case ["dyn", "release"]: c.compReleaseMs = X32.logf(f, 5, 4000)
        case ["dyn", "mgain"]: c.compMakeupDB = X32.linf(f, 0, 24)
        case ["gate", "on"]: c.gateOn = i != 0
        case ["gate", "thr"]: c.gateThresholdDB = X32.linf(f, -80, 0)
        case ["gate", "range"]: c.gateRangeDB = X32.linf(f, 3, 60)
        default:
            guard p.count == 3, p[0] == "eq", let b = Int(p[1]), (1...c.bands.count).contains(b) else { return false }
            switch p[2] {
            case "type": c.bands[b - 1].type = i
            case "f": c.bands[b - 1].frequencyHz = X32.logf(f, 20, 20_000)
            case "g": c.bands[b - 1].gainDB = X32.linf(f, -15, 15)
            case "q": c.bands[b - 1].q = X32.logf(f, 10, 0.3)
            default: return false
            }
        }
        return true
    }

    /// Blob de /meters/1: int32 (quantidade, little-endian) + floats little-endian lineares (1.0 = 0 dBFS).
    private mutating func applyMeters(_ b: Data, now: Date) {
        let bytes = [UInt8](b)
        guard bytes.count >= 4 else { return }
        func f(_ k: Int) -> Float? {
            let o = 4 + 4 * k
            guard o + 4 <= bytes.count else { return nil }
            let u = UInt32(bytes[o]) | UInt32(bytes[o + 1]) << 8 | UInt32(bytes[o + 2]) << 16 | UInt32(bytes[o + 3]) << 24
            return Float(bitPattern: u)
        }
        func db(_ v: Float) -> Double { v > 1e-6 ? 20 * log10(Double(v)) : -120 }
        for k in 0..<X32.channelCount {
            guard let lv = f(k) else { break }
            var c = channels[k]
            c.meterDB = db(lv)
            // pico com queda lenta (~10 dB/s a 20 atualizações/s)
            c.peakHoldDB = max(c.meterDB, c.peakHoldDB - 0.5)
            if c.meterDB > -0.5 { c.clipCount += 1 }
            if let g = f(32 + k) { c.gateGRDB = max(0, -db(g)) }
            if let d = f(64 + k) { c.compGRDB = max(0, -db(d)) }
            channels[k] = c
        }
        lastMeterUpdate = now
    }

    /// Blob de /meters/0: as posições 32…39 são os Aux In 1…8.
    private mutating func applyAuxMeters(_ b: Data, now: Date) {
        let bytes = [UInt8](b)
        for k in 0..<X32.auxInCount {
            let o = 4 + 4 * (X32.channelCount + k)
            guard o + 4 <= bytes.count else { break }
            let u = UInt32(bytes[o]) | UInt32(bytes[o + 1]) << 8 | UInt32(bytes[o + 2]) << 16 | UInt32(bytes[o + 3]) << 24
            let v = Float(bitPattern: u)
            var c = auxIns[k]
            c.meterDB = v > 1e-6 ? 20 * log10(Double(v)) : -120
            c.peakHoldDB = max(c.meterDB, c.peakHoldDB - 0.5)
            if c.meterDB > -0.5 { c.clipCount += 1 }
            auxIns[k] = c
        }
        lastMeterUpdate = now
    }
}

// MARK: - Canais por instrumento (pelo nome do canal na mesa)

public enum ChannelRole: String, CaseIterable, Sendable {
    case voice, bass, drums, keys, acoustic, guitar, playback

    /// Pedaços de nome que costumam aparecer na fita da mesa.
    var keywords: [String] {
        switch self {
        case .voice: return ["voz", "vox", "vocal", "voc", "pastor", "pr ", "pra", "prega", "lead", "back", "bv", "coro", "canto", "mic", "mc", "pulpito", "púlpito", "lider", "líder", "min"]
        case .bass: return ["baixo", "bass", "bx", "contrabaixo"]
        case .drums: return ["kick", "bumbo", "bd", "caixa", "snare", "sn", "tom", "surdo", "oh", "over", "hh", "hat", "chimbal", "bat", "drum", "perc", "cajon"]
        case .keys: return ["tecl", "key", "piano", "pno", "synth", "sint", "org", "pad", "kb"]
        case .acoustic: return ["violao", "violão", "vl", "ac gtr", "acgtr", "acoust", "nylon", "viola"]
        case .guitar: return ["guit", "gtr", "gt ", "gt.", "eg"]
        case .playback: return ["pb", "play", "vs", "click", "pc", "notebook", "multitrack", "spotify", "usb", "midia", "mídia", "media", "video", "vídeo", "mac", "comp", "yt", "youtube", "som pc"]
        }
    }

    public static func detect(_ name: String) -> ChannelRole? {
        let n = " " + name.lowercased().folding(options: .diacriticInsensitive, locale: nil) + " "
        // a ordem importa: "ac gtr" é violão antes de "gtr" ser guitarra
        for role in [ChannelRole.acoustic, .bass, .drums, .keys, .guitar, .playback, .voice] {
            for k in role.keywords {
                let key = k.folding(options: .diacriticInsensitive, locale: nil)
                if key.count <= 3 {
                    // siglas curtas só valem como palavra inteira ("bx", "oh", "pr")
                    let t = key.trimmingCharacters(in: .whitespaces)
                    let words = n.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
                    if words.contains(where: { $0 == t || ($0.hasPrefix(t) && $0.dropFirst(t.count).allSatisfy(\.isNumber)) }) { return role }
                } else if n.contains(key) { return role }
            }
        }
        return nil
    }
}

public extension X32State {
    /// Canais da mesa que correspondem ao "canal" citado numa dica ("voz", "baixo/bumbo, ou master"…).
    func channels(for hintChannel: String) -> [X32Channel] {
        let h = hintChannel.lowercased()
        var roles: [ChannelRole] = []
        if h.contains("voz") || h.contains("microfone") { roles.append(.voice) }
        if h.contains("baixo") { roles.append(.bass) }
        if h.contains("bumbo") || h.contains("bateria") || h.contains("pratos") || h.contains("overhead") { roles.append(.drums) }
        if h.contains("teclado") { roles.append(.keys) }
        if h.contains("violão") { roles.append(.acoustic) }
        if h.contains("guitarra") { roles.append(.guitar) }
        let found = allChannels.filter { c in
            guard let r = role(of: c) else { return false }
            return roles.contains(r) && !c.muted
        }
        // "bumbo" sozinho: prefira o canal do bumbo dentro da bateria
        let kickWords = ["kick", "bumbo", "bd"]
        if h.contains("bumbo"), let kick = found.first(where: { c in kickWords.contains { c.name.lowercased().contains($0) } }) {
            return [kick] + found.filter { role(of: $0) == .bass }
        }
        return found
    }

    /// Uma linha por canal em uso, para o relatório do Claude.
    var reportLines: [String] {
        var out = allChannels.filter { !$0.muted && (!$0.name.isEmpty || $0.peakHoldDB > -60) }.map { c in
            let lvl = c.peakHoldDB > -100 ? String(format: "pico %.0f dBFS", c.peakHoldDB) : "sem sinal"
            let gr = c.compOn ? String(format: ", GR comp %.0f dB", c.compGRDB) : ""
            return "\(c.label): \(lvl)\(gr) · \(c.summary)"
        }
        out.append("MAIN LR: " + main.summary + (main.compOn ? "" : " · compressor desligado"))
        return out
    }

    var isConnectedRecently: Bool { lastMeterUpdate.map { Date().timeIntervalSince($0) < 3 } ?? false }
}

// MARK: - Diagnóstico a partir do estado da mesa

public extension Diagnostics {
    /// Achados que só a mesa conta: canal saturando no ganho, voz sem Lo Cut, compressão exagerada, master sem limitador.
    static func mixerFindings(_ x: X32State, kind: ContentKind) -> [Finding] {
        var f: [Finding] = []
        func add(_ sev: Severity, _ title: String, _ detail: String, _ sug: String, _ op: Op) {
            f.append(Finding(severity: sev, category: "Mesa", title: title, detail: detail, suggestion: sug,
                             operatorTitle: op.title, operatorAction: op.action, operatorCheck: op.check,
                             eq: op.eq, dyn: op.dyn))
        }
        guard x.lastMeterUpdate != nil || x.parametersRead > 0 else { return [] }

        for c in x.allChannels {
            // 1) saturação na entrada (antes do fader): ganho de pré alto demais
            if c.clipCount > 0 && c.peakHoldDB > -1 && c.isAuxIn {
                add(.critical, "\(c.label) saturando na entrada",
                    String(format: "Medidor do Aux In em %.1f dBFS (%d vez(es) perto de 0).", c.peakHoldDB, c.clipCount),
                    "Baixe o volume na origem (player/computador) ou o TRIM do Aux In até picos em −10…−6 dBFS.",
                    Op(title: "\(c.label) (playback/computador) está estourando",
                       action: "Baixe o volume no player ou no computador que manda o som pela USB (ou o TRIM do \(c.label) na X32) até o medidor parar de chegar no vermelho. Depois compense no fader.",
                       check: "O medidor do Aux In não acende mais em vermelho."))
            } else if c.clipCount > 0 && c.peakHoldDB > -1 {
                add(.critical, "\(c.label) saturando na entrada",
                    String(format: "Medidor de entrada em %.1f dBFS (%d vez(es) perto de 0).", c.peakHoldDB, c.clipCount),
                    "Reduza o ganho de pré (headamp) até picos em −10…−6 dBFS.",
                    Op(title: "\(c.label) está estourando no ganho",
                       action: "Na X32: aperte SEL no \(c.label) e gire o GAIN (seção CONFIG/PREAMP) para a esquerda até o medidor do canal parar de chegar no vermelho (picos em −10 a −6). Depois compense no fader.",
                       check: "O medidor do canal não acende mais em vermelho."))
            }
            let role = x.role(of: c)
            // 2) voz sem Lo Cut (só canais em uso)
            if role == .voice && !c.muted && (!c.hpOn || c.hpfHz < 60) && c.peakHoldDB > -50 {
                add(.info, "\(c.label) sem Lo Cut",
                    c.hpOn ? String(format: "Lo Cut em %.0f Hz (baixo para voz).", c.hpfHz) : "Filtro de graves desligado num microfone de voz.",
                    "Lo Cut 80–120 Hz em microfones de voz.",
                    Op(title: "\(c.label): falta o filtro de graves",
                       action: "Ligue o Lo Cut do canal em ~100 Hz: tira ronco, batidas no pedestal e o grave que embola com o baixo.",
                       eq: EQHint(.highPass, 100, channel: c.label)))
            }
            // 3) compressão exagerada
            if c.compOn && c.compGRDB > 12 && c.isActive {
                add(.warning, "\(c.label) com compressão pesada",
                    String(format: "Redução de %.0f dB agora (ratio %@:1, thr %.0f dB).", c.compGRDB, X32Channel.fmtRatio(c.compRatio), c.compThresholdDB),
                    "Suba o threshold até 3–6 dB de redução.",
                    Op(title: "\(c.label) comprimido demais (som 'apertado')",
                       action: String(format: "Na aba 'dyn' do canal, suba o Thr (hoje %.0f dB) até a redução (GR) ficar em 3–6 dB.", c.compThresholdDB),
                       dyn: DynHint(.compressor, channel: c.label, ratio: c.compRatio, gr: 3...6,
                                    note: String(format: "Hoje: thr %.0f dB, redução %.0f dB", c.compThresholdDB, c.compGRDB))))
            }
            // 4) gate fechando no meio da fala (redução grande enquanto há sinal forte)
            if c.gateOn && c.gateGRDB > 20 && c.meterDB > -30 && role == .voice {
                add(.info, "\(c.label): gate fechando com voz",
                    String(format: "Gate reduzindo %.0f dB com sinal em %.0f dBFS.", c.gateGRDB, c.meterDB),
                    "Baixe o threshold do gate ou use EXP com range menor.",
                    Op(title: "\(c.label): o gate está cortando a voz",
                       action: String(format: "Na aba 'gate' do canal, baixe o Thr (hoje %.0f dB) uns 6 dB ou diminua o Range para 10–15 dB.", c.gateThresholdDB)))
            }
        }
        // 5) master sem compressor/limitador
        if !x.main.compOn && x.parametersRead > 0 {
            add(.info, "MAIN LR sem compressor/limitador",
                "O compressor do master está desligado.",
                "Use o dyn do MAIN LR como limitador (ratio alto, attack curto) para segurar picos.",
                Op(title: "O master está sem proteção contra estouros",
                   action: "Ligue o compressor do MAIN LR como limitador (ratio 100, attack 1 ms, Thr até reduzir só os picos).",
                   dyn: DynHint(.limiter, channel: "MAIN LR", ratio: 100, attack: 1, release: 60, ceiling: -1, gr: 1...3)))
        }
        return f.sorted { $0.severity > $1.severity }
    }
}
