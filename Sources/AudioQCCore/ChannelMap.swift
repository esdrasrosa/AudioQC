import Foundation

/// DE/PARA entre instrumentos e canais da mesa.
/// Automático pelo nome do canal; o usuário pode escolher (ou digitar) quais canais são cada instrumento.
public struct ChannelMap: Codable, Sendable, Equatable {
    /// Canais escolhidos à mão por instrumento (chave = ChannelRole.rawValue). Lista vazia = "nenhum canal".
    public var manual: [String: [Int]] = [:]

    public init(manual: [String: [Int]] = [:]) { self.manual = manual }

    public var isEmpty: Bool { manual.isEmpty }

    /// Instrumento de um canal: escolha manual > reconhecimento pelo nome.
    public func role(ofChannel n: Int, name: String) -> ChannelRole? {
        for r in ChannelRole.allCases where manual[r.rawValue]?.contains(n) == true { return r }
        guard let detected = ChannelRole.detect(name) else { return nil }
        // se o usuário definiu à mão os canais desse instrumento e este não está entre eles, não é
        if manual[detected.rawValue] != nil { return nil }
        return detected
    }

    /// Canais de um instrumento (manual, ou pelos nomes da mesa conectada).
    public func channels(for role: ChannelRole, in x: X32State?) -> [Int] {
        if let m = manual[role.rawValue] { return m }
        guard let x else { return [] }
        return x.allChannels.filter { !$0.muted && self.role(ofChannel: $0.number, name: $0.name) == role }.map(\.number)
    }

    /// Define à mão os canais de um instrumento (nil = volta ao automático).
    public mutating func set(_ role: ChannelRole, channels: [Int]?) {
        if let channels { manual[role.rawValue] = Array(Set(channels.filter { (1...X32.lastNumber).contains($0) })).sorted() }
        else { manual.removeValue(forKey: role.rawValue) }
    }

    /// Escolhe o instrumento de um canal (nil = automático pelo nome; `.none` explícito = nenhum).
    public mutating func assign(channel n: Int, to role: ChannelRole?, in x: X32State?) {
        // tira o canal de qualquer lista manual
        for r in ChannelRole.allCases {
            if var list = manual[r.rawValue], let i = list.firstIndex(of: n) { list.remove(at: i); manual[r.rawValue] = list }
        }
        guard let role else { return }
        // a lista do instrumento passa a ser manual, começando pelo que já era automático
        var list = manual[role.rawValue] ?? channels(for: role, in: x)
        if !list.contains(n) { list.append(n) }
        manual[role.rawValue] = list.sorted()
    }

    // MARK: texto ("voz=1,2 baixo=4 guitarra=7")

    public var text: String {
        ChannelRole.allCases.compactMap { r in
            manual[r.rawValue].map { "\(r.key)=" + ($0.isEmpty ? "-" : $0.map(String.init).joined(separator: ",")) }
        }.joined(separator: " ")
    }

    /// Lê "voz=1,2 baixo=4 guitarra=7,8 teclado=-" (separado por espaço ou ponto e vírgula).
    public static func parse(_ s: String) -> ChannelMap {
        var m = ChannelMap()
        for part in s.split(whereSeparator: { $0 == " " || $0 == ";" || $0 == "\n" }) {
            let kv = part.split(separator: "=", maxSplits: 1).map { String($0).trimmingCharacters(in: .whitespaces) }
            guard kv.count == 2, let r = ChannelRole(key: kv[0]) else { continue }
            let nums = kv[1].split(separator: ",").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
            m.set(r, channels: nums)
        }
        return m
    }
}

public extension ChannelRole {
    /// Nome curto em português para digitar ("voz", "baixo", "guitarra"…).
    var key: String {
        switch self {
        case .voice: return "voz"
        case .bass: return "baixo"
        case .drums: return "bateria"
        case .keys: return "teclado"
        case .acoustic: return "violao"
        case .guitar: return "guitarra"
        case .playback: return "playback"
        }
    }

    init?(key: String) {
        let k = key.lowercased().folding(options: .diacriticInsensitive, locale: nil)
        let aliases: [String: ChannelRole] = [
            "voz": .voice, "vozes": .voice, "vocal": .voice, "vox": .voice,
            "baixo": .bass, "bass": .bass, "bateria": .drums, "drums": .drums, "bat": .drums,
            "teclado": .keys, "teclados": .keys, "piano": .keys, "keys": .keys,
            "violao": .acoustic, "violoes": .acoustic, "guitarra": .guitar, "guitarras": .guitar, "gtr": .guitar,
            "playback": .playback, "pb": .playback, "pc": .playback,
        ]
        guard let r = aliases[k] else { return nil }
        self = r
    }
}

public extension StemKind {
    /// Que canais da mesa correspondem a este instrumento separado pelo Demucs.
    func roles(separatedGuitarPiano: Bool) -> [ChannelRole] {
        switch self {
        case .vocals: return [.voice]
        case .drums: return [.drums]
        case .bass: return [.bass]
        case .guitar: return [.guitar, .acoustic]
        case .piano: return [.keys]
        case .other: return separatedGuitarPiano ? [.playback] : [.acoustic, .keys, .guitar]
        }
    }
}

/// Liga os instrumentos detectados aos canais da mesa para as dicas citarem o canal certo.
public struct ChannelLinker: Sendable {
    public var map: ChannelMap
    public var mixer: X32State?

    public init(map: ChannelMap, mixer: X32State?) {
        self.map = map
        self.mixer = mixer
    }

    public func channelNumbers(for roles: [ChannelRole]) -> [Int] {
        var seen = Set<Int>()
        return roles.flatMap { map.channels(for: $0, in: mixer) }.filter { seen.insert($0).inserted }
    }

    /// "Canal 4 'BAIXO' (fader −3.0 dB)" / "Canal 1 'PASTOR' e Canal 2 'BV 1'" / "Canal 4" (sem mesa conectada).
    public func describe(_ numbers: [Int]) -> String? {
        guard !numbers.isEmpty else { return nil }
        let parts: [String] = numbers.prefix(4).map { n in
            guard let c = mixer?.channel(n) else { return n > X32.channelCount ? "Aux In \(n - X32.channelCount)" : "Canal \(n)" }
            let f = c.faderDB
            let fader = numbers.count == 1 && f.isFinite ? String(format: " (fader hoje %@%.1f dB)", f >= 0 ? "+" : "−", abs(f)) : ""
            return c.label + fader
        }
        let extra = numbers.count > 4 ? " e mais \(numbers.count - 4)" : ""
        if parts.count == 1 { return parts[0] + extra }
        return parts.dropLast().joined(separator: ", ") + " e " + parts.last! + extra
    }

    /// Frase para "abaixe/suba ___": "o fader do Canal 4 'BAIXO' (fader hoje −3.0 dB)".
    public func faderPhrase(for stem: StemKind, separatedGuitarPiano: Bool) -> String? {
        let nums = channelNumbers(for: stem.roles(separatedGuitarPiano: separatedGuitarPiano))
        guard let d = describe(nums) else { return nil }
        return (nums.count == 1 ? "o fader do " : "os faders de ") + d
    }
}
