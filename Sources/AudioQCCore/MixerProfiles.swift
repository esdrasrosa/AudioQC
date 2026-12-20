import Foundation

/// Ajuste de EQ sugerido por um achado, independente da mesa.
public struct EQHint: Codable, Sendable, Hashable {
    public enum Filter: String, Codable, Sendable {
        case peak       // sino (paramétrico)
        case lowShelf   // prateleira de graves
        case highShelf  // prateleira de agudos
        case highPass   // filtro de graves (HPF / LOW CUT)
    }
    public var filter: Filter
    public var frequencyHz: Double
    /// Positivo = subir, negativo = cortar. Ignorado no highPass.
    public var gainDB: Double
    public var q: Double
    /// Em qual canal mexer, em palavras ("voz", "master", "violão/teclado").
    public var channel: String

    public init(_ filter: Filter, _ hz: Double, gain: Double = 0, q: Double = 1, channel: String) {
        self.filter = filter
        frequencyHz = hz
        gainDB = gain
        self.q = q
        self.channel = channel
    }

    /// Faixa aproximada afetada (para desenhar no RTA).
    public var affectedRange: ClosedRange<Double> {
        switch filter {
        case .highPass, .lowShelf: return 20...frequencyHz
        case .highShelf: return frequencyHz...20_000
        case .peak:
            let half = pow(2, 1 / (2 * max(0.3, q)))   // ±meia largura em oitavas ≈ 1/(2Q)
            return (frequencyHz / half)...(frequencyHz * half)
        }
    }
}

/// Ajuste de dinâmica sugerido (compressor, limitador, gate, de-esser), com valores de partida.
public struct DynHint: Codable, Sendable, Hashable {
    public enum Kind: String, Codable, Sendable {
        case limiter, compressor, gate, deEsser
    }
    public var kind: Kind
    public var channel: String
    public var thresholdDB: Double?
    public var ratio: Double?
    public var attackMs: Double?
    public var releaseMs: Double?
    /// Ganho de compensação (make-up) após o compressor.
    public var makeupDB: Double?
    /// Teto do limitador (dBTP/dBFS).
    public var ceilingDB: Double?
    /// Quanto o medidor de redução (GR) deve mostrar.
    public var targetGRdB: ClosedRange<Double>?
    /// Como chegar no ajuste final a partir dos valores de partida.
    public var note: String?

    public init(_ kind: Kind, channel: String, threshold: Double? = nil, ratio: Double? = nil, attack: Double? = nil,
                release: Double? = nil, makeup: Double? = nil, ceiling: Double? = nil, gr: ClosedRange<Double>? = nil,
                note: String? = nil) {
        self.kind = kind; self.channel = channel; self.note = note
        thresholdDB = threshold; self.ratio = ratio; attackMs = attack; releaseMs = release
        makeupDB = makeup; ceilingDB = ceiling; targetGRdB = gr
    }

    static func n(_ v: Double, _ unit: String) -> String {
        (v == v.rounded() ? String(format: "%.0f", v) : String(format: "%.1f", v)) + unit
    }
    /// Valores no formato genérico ("razão 3:1, limiar −18 dB…").
    public var valuesText: String {
        var p: [String] = []
        if let t = thresholdDB { p.append("limiar (threshold) " + DynHint.n(t, " dB").replacingOccurrences(of: "-", with: "−")) }
        if let r = ratio { p.append(r >= 20 ? "razão máxima (∞:1)" : "razão " + DynHint.n(r, ":1")) }
        if let a = attackMs { p.append("ataque " + DynHint.n(a, " ms")) }
        if let r = releaseMs { p.append("release " + DynHint.n(r, " ms")) }
        if let c = ceilingDB { p.append("teto " + DynHint.n(c, " dB").replacingOccurrences(of: "-", with: "−")) }
        if let m = makeupDB, m != 0 { p.append("ganho (make-up) +" + DynHint.n(m, " dB")) }
        if let g = targetGRdB { p.append("redução (GR) de \(Int(g.lowerBound))–\(Int(g.upperBound)) dB nos picos") }
        var out = p.joined(separator: ", ")
        if let note { out += out.isEmpty ? note : ". " + note }
        return out
    }
}

/// Uma banda do EQ de canal de uma mesa.
public struct MixerBand: Codable, Sendable, Hashable {
    public var name: String          // como aparece na mesa ("LO-MID")
    public var minHz: Double
    public var maxHz: Double
    /// Faixa em que essa banda costuma ser usada (para escolher qual banda indicar).
    public var typicalLowHz: Double
    public var typicalHighHz: Double
    public var sweepable: Bool       // a frequência pode ser escolhida
}

/// Como é o EQ e a dinâmica de uma mesa e como chegar neles.
public struct MixerProfile: Codable, Sendable, Identifiable, Hashable {
    public var id: String
    public var name: String
    public var shortName: String
    public var bands: [MixerBand]
    public var gainRangeDB: Double          // ± ganho máximo por banda
    public var hasQ: Bool
    public var hpfRangeHz: ClosedRange<Double>?
    /// Como abrir o EQ de um canal.
    public var openEQ: String
    /// Como ligar o filtro de graves de um canal.
    public var openHPF: String
    public var qName: String
    /// Compressor de canal: onde fica e como se chamam os controles.
    public var compressor: String?
    /// Limitador no master (ou como improvisar um).
    public var limiter: String?
    public var gate: String?
    public var deEsser: String?
    /// Valores ainda não conferidos numa mesa real.
    public var needsValidation: Bool

    static let obsLimiter = "no OBS: Áudio → ⚙ do microfone/mesa → Filtros → + Limitador (Limite −1 dB, Liberação 60 ms)"
    static let obsCompressor = "no OBS: Filtros → + Compressor (Proporção, Limiar, Ataque, Liberação, Ganho de saída)"
    static let obsGate = "no OBS: Filtros → + Porta de ruído (Noise Gate): limiar de fechamento ~6 dB abaixo do de abertura"

    public static let generic = MixerProfile(
        id: "generica", name: "Não sei / outra mesa", shortName: "Mesa",
        bands: [
            MixerBand(name: "LOW", minHz: 20, maxHz: 20_000, typicalLowHz: 20, typicalHighHz: 150, sweepable: true),
            MixerBand(name: "LOW-MID", minHz: 20, maxHz: 20_000, typicalLowHz: 150, typicalHighHz: 1_000, sweepable: true),
            MixerBand(name: "HI-MID", minHz: 20, maxHz: 20_000, typicalLowHz: 1_000, typicalHighHz: 5_000, sweepable: true),
            MixerBand(name: "HIGH", minHz: 20, maxHz: 20_000, typicalLowHz: 5_000, typicalHighHz: 20_000, sweepable: true),
        ],
        gainRangeDB: 15, hasQ: true, hpfRangeHz: 20...400,
        openEQ: "abra o EQ do canal", openHPF: "ligue o LOW CUT/HPF do canal", qName: "Q",
        compressor: "compressor do canal na mesa, ou \(obsCompressor)",
        limiter: "limitador do master na mesa, ou \(obsLimiter)",
        gate: "gate/expansor do canal na mesa, ou \(obsGate)",
        deEsser: nil, needsValidation: false)

    /// Behringer X32 / Midas M32. Telas conferidas por prints do usuário (firmware 2.x e 4.x).
    public static let x32 = MixerProfile(
        id: "x32", name: "Behringer X32 / Midas M32", shortName: "X32",
        bands: [
            MixerBand(name: "Low (1)", minHz: 20, maxHz: 20_000, typicalLowHz: 20, typicalHighHz: 150, sweepable: true),
            MixerBand(name: "Low Mid (2)", minHz: 20, maxHz: 20_000, typicalLowHz: 150, typicalHighHz: 1_000, sweepable: true),
            MixerBand(name: "High Mid (3)", minHz: 20, maxHz: 20_000, typicalLowHz: 1_000, typicalHighHz: 6_000, sweepable: true),
            MixerBand(name: "High (4)", minHz: 20, maxHz: 20_000, typicalLowHz: 6_000, typicalHighHz: 20_000, sweepable: true),
        ],
        gainRangeDB: 15, hasQ: true, hpfRangeHz: 20...400,
        openEQ: "aperte SEL no canal e abra a aba 'eq' na tela (ou VIEW na seção EQUALIZER); escolha a banda e use os knobs Freq, Gain, Q e Mode embaixo da tela. No X32-Edit: canal → EQ",
        openHPF: "aperte SEL no canal → aba 'eq': o knob 'Lo Cut' fica embaixo à esquerda; ligue o botão Lo Cut e ajuste a frequência",
        qName: "Q",
        compressor: "SEL no canal → aba 'dyn' (ou VIEW na seção DYNAMICS): Mode COMP, knobs Thr, Ratio, Attack, Release, Gain; ligue o botão COMP",
        limiter: "SEL no MAIN LR → aba 'dyn': Mode COMP com Ratio no máximo, Knee 0, Attack curto: funciona como limitador. Não é true-peak: mantenha também um limitador no OBS (Limite −1 dB)",
        gate: "SEL no canal → aba 'gate': Mode GATE (ou EXP 3:1, mais suave), knobs Thr, Range, Attack, Hold, Release; ligue o botão GATE",
        deEsser: "a X32 não tem de-esser no canal: use o efeito De-Esser do rack de FX como insert na voz, ou a banda High Mid (3) com Q estreito",
        needsValidation: true)

    /// Soundcraft Ui24R / Ui16 / Ui12. Telas conferidas por prints do usuário.
    public static let ui24 = MixerProfile(
        id: "ui24r", name: "Soundcraft Ui24R / Ui16 / Ui12", shortName: "Ui24R",
        bands: [
            MixerBand(name: "ponto 1 (verde)", minHz: 20, maxHz: 22_000, typicalLowHz: 20, typicalHighHz: 150, sweepable: true),
            MixerBand(name: "ponto 2 (vermelho)", minHz: 20, maxHz: 22_000, typicalLowHz: 150, typicalHighHz: 1_000, sweepable: true),
            MixerBand(name: "ponto 3 (roxo)", minHz: 20, maxHz: 22_000, typicalLowHz: 1_000, typicalHighHz: 6_000, sweepable: true),
            MixerBand(name: "ponto 4 (amarelo)", minHz: 20, maxHz: 22_000, typicalLowHz: 6_000, typicalHighHz: 22_000, sweepable: true),
        ],
        gainRangeDB: 20, hasQ: true, hpfRangeHz: 20...1_000,
        openEQ: "no tablet/navegador, escolha o canal embaixo e toque em EDIT → aba EQ; toque no ponto numerado e ajuste os faders FREQ, Q e GAIN à direita (ou arraste o ponto)",
        openHPF: "EDIT → aba EQ: arraste o ponto azul da esquerda (HPF) até a frequência indicada",
        qName: "Q",
        compressor: "EDIT → aba COMP (dbx): Threshold, Ratio, Attack, Release e Gain",
        limiter: "canal MASTER → EDIT → aba COMP com Ratio no máximo e Attack rápido, como limitador; mantenha também um limitador no OBS (Limite −1 dB)",
        gate: "EDIT → aba GATE: Threshold, Attack, Hold, Release e Depth (profundidade)",
        deEsser: "EDIT → aba EQ → botão DE-ESSER (embaixo); ligue e ajuste até os 'S' ficarem macios",
        needsValidation: true)

    /// Mesa analógica pequena com 3 bandas fixas (LOW / MID / HIGH), comum em igrejas.
    public static let analog3 = MixerProfile(
        id: "analogica3", name: "Analógica 3 bandas (LOW / MID / HIGH)", shortName: "Mesa",
        bands: [
            MixerBand(name: "LOW", minHz: 80, maxHz: 80, typicalLowHz: 20, typicalHighHz: 250, sweepable: false),
            MixerBand(name: "MID", minHz: 2_500, maxHz: 2_500, typicalLowHz: 250, typicalHighHz: 5_000, sweepable: false),
            MixerBand(name: "HIGH", minHz: 12_000, maxHz: 12_000, typicalLowHz: 5_000, typicalHighHz: 20_000, sweepable: false),
        ],
        gainRangeDB: 15, hasQ: false, hpfRangeHz: 75...100,
        openEQ: "use os knobs de EQ da faixa do canal (HIGH em cima, MID no meio, LOW embaixo)",
        openHPF: "aperte o botão LOW CUT (ou '75 Hz'/'80 Hz') da faixa do canal, se a mesa tiver",
        qName: "",
        compressor: "se a faixa tiver o knob COMP, gire até ~metade; senão \(obsCompressor)",
        limiter: obsLimiter,
        gate: obsGate,
        deEsser: nil, needsValidation: false)

    public static let all: [MixerProfile] = [.generic, .x32, .ui24, .analog3]
    public static func byID(_ id: String?) -> MixerProfile { all.first { $0.id == id } ?? .generic }

    /// Banda indicada para uma frequência.
    public func band(for hz: Double) -> MixerBand {
        bands.first { hz >= $0.typicalLowHz && hz < $0.typicalHighHz } ?? (hz < 1000 ? bands.first! : bands.last!)
    }

    /// Ajuste em poucas palavras ("LOW MID: FREQ ~180 Hz, GAIN −3 dB, Q ~1.0") e como chegar até ele na mesa.
    public func setting(_ h: EQHint) -> (what: String, howTo: String) {
        func hz(_ v: Double) -> String {
            v >= 1000 ? String(format: "%.1f kHz", v / 1000).replacingOccurrences(of: ".0 kHz", with: " kHz") : String(format: "%.0f Hz", v)
        }
        let g = max(-gainRangeDB, min(gainRangeDB, h.gainDB))
        let gainText = String(format: "%@%.0f dB", g > 0 ? "+" : "−", abs(g))
        let ch = h.channel.hasPrefix("Canal") || h.channel.hasPrefix("MAIN") ? h.channel : "canal: \(h.channel)"

        if h.filter == .highPass {
            guard let r = hpfRangeHz else { return ("Baixe um pouco o LOW (\(ch)); esta mesa não tem filtro de graves.", openEQ) }
            let f = max(r.lowerBound, min(r.upperBound, h.frequencyHz))
            return (bands.first?.sweepable == false ? "LOW CUT ligado (\(ch))" : "LOW CUT/HPF ligado em ~\(hz(f)) (\(ch))", openHPF)
        }
        let b = band(for: h.frequencyHz)
        if !b.sweepable {
            let dir = g < 0 ? "para a esquerda (menos)" : "para a direita (mais)"
            let exact = abs(log2(h.frequencyHz / b.minHz)) < 1
            return ("Gire o \(b.name) \(dir), uns \(String(format: "%.0f", abs(g))) dB (\(ch))" +
                    (exact ? "" : " — não há controle exato em \(hz(h.frequencyHz)); o \(b.name) é o mais próximo, vá devagar"),
                    openEQ)
        }
        var what: String
        switch h.filter {
        case .highShelf where id == Self.x32.id:
            what = "High (4) com Mode HShv: Freq ~\(hz(h.frequencyHz)), Gain \(gainText)"
        case .lowShelf where id == Self.x32.id:
            what = "Low (1) com Mode LShv: Freq ~\(hz(h.frequencyHz)), Gain \(gainText)"
        default:
            what = "\(b.name.prefix(1).uppercased() + b.name.dropFirst()): Freq ~\(hz(h.frequencyHz)), Gain \(gainText)"
            if hasQ && h.filter == .peak { what += String(format: ", %@ ~%.1f", qName, h.q) }
        }
        what += " (\(ch))"
        return (what, openEQ)
    }

    public func instruction(_ d: DynHint) -> String {
        let s = setting(d)
        return "\(shortName): \(s.what). Onde: \(s.howTo)."
    }

    /// Instrução completa numa frase.
    public func instruction(_ h: EQHint) -> String {
        let s = setting(h)
        return "\(shortName): \(s.what). Onde: \(s.howTo)."
    }

    /// Dinâmica no vocabulário desta mesa: o que ligar, com quais valores e onde fica.
    public func setting(_ d: DynHint) -> (what: String, howTo: String) {
        let v: String = d.valuesText
        let ch: String = d.channel
        var what: String
        var howTo: String
        switch d.kind {
        case .limiter:
            what = "Limitador (" + ch + "): " + v
            howTo = limiter ?? MixerProfile.obsLimiter
        case .compressor:
            what = "Compressor (" + ch + "): " + v
            howTo = compressor ?? MixerProfile.obsCompressor
        case .gate:
            what = "Gate (" + ch + "): " + v
            howTo = gate ?? MixerProfile.obsGate
        case .deEsser:
            if let de = deEsser {
                what = "De-esser (" + ch + ")"
                howTo = de
            } else {
                what = "Sem de-esser nesta mesa: baixe 3 dB em ~6,5 kHz (" + ch + ")"
                howTo = openEQ
            }
        }
        return (what, howTo)
    }
}
