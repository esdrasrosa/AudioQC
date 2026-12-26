import Foundation

/// Instrumentos separados pelo Demucs (htdemucs: 4 stems; htdemucs_6s: + guitarra e piano).
public enum StemKind: String, Codable, CaseIterable, Sendable, Identifiable {
    case vocals, drums, bass, guitar, piano, other
    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .vocals: return "Voz"
        case .drums: return "Bateria"
        case .bass: return "Baixo"
        case .guitar: return "Guitarra/violão"
        case .piano: return "Piano/teclado"
        case .other: return "Outros (violão, teclado, guitarra…)"
        }
    }
    public var shortLabel: String {
        switch self {
        case .vocals: return "Voz"
        case .drums: return "Bateria"
        case .bass: return "Baixo"
        case .guitar: return "Guitarra"
        case .piano: return "Piano"
        case .other: return "Outros"
        }
    }
}

public struct StemMetrics: Codable, Sendable, Identifiable {
    public var id: String { kind.rawValue }
    public var kind: StemKind
    /// Loudness do instrumento sozinho (BS.1770, gated), LUFS.
    public var loudnessLUFS: Double
    /// Loudness do instrumento menos o da mix inteira (LU). 0 = sozinho já é tão alto quanto a mix.
    public var relativeToMixLU: Double
    /// Fração do tempo em que o instrumento está presente (> −50 LUFS momentary).
    public var activity: Double
    public var truePeakDBTP: Double
    public var tonalBalance: TonalBalance?
}

/// Resultado da análise por instrumento.
public struct StemReport: Codable, Sendable {
    public var createdAt: Date
    public var seconds: Double
    public var mixLoudnessLUFS: Double
    public var stems: [StemMetrics]
    /// Voz − (bateria+baixo+outros) em LU. Positivo = voz na frente.
    public var vocalToAccompanimentLU: Double?
    public var model: String

    public func stem(_ k: StemKind) -> StemMetrics? { stems.first { $0.kind == k } }

    /// Loudness relativo à mix por instrumento (para salvar na referência).
    public var relativeLevels: [String: Double] {
        Dictionary(uniqueKeysWithValues: stems.filter { $0.loudnessLUFS.isFinite }.map { ($0.kind.rawValue, $0.relativeToMixLU) })
    }
}

public enum StemAnalyzer {
    /// Mede cada instrumento. `stems[k]` = (L, R?) na mesma taxa de amostragem.
    public static func analyze(stems: [StemKind: (left: [Float], right: [Float]?)],
                               sampleRate: Double, model: String = "htdemucs") -> StemReport {
        let chs = stems.values.first?.right == nil ? 1 : 2
        let n = stems.values.map { $0.left.count }.min() ?? 0

        func measure(_ l: [Float], _ r: [Float]?) -> (lufs: Double, activity: Double, tp: Double) {
            let a = AudioAnalyzer(sampleRate: sampleRate, channelCount: r == nil ? 1 : 2, clipSeconds: 1)
            var pos = 0
            while pos < n {
                let end = min(n, pos + 4096)
                l[pos..<end].withUnsafeBufferPointer { lp in
                    if let r {
                        r[pos..<end].withUnsafeBufferPointer { rp in a.process(left: lp, right: rp) }
                    } else {
                        a.process(left: lp, right: nil)
                    }
                }
                pos = end
            }
            let blocks = a.loudness.gatingBlocks
            let active = blocks.isEmpty ? 0 : Double(blocks.filter { powerToLUFS($0) > -50 }.count) / Double(blocks.count)
            return (a.loudness.integrated, active, a.truePeak.maxTruePeakDBTP)
        }

        func tonal(_ l: [Float], _ r: [Float]?) -> TonalBalance? {
            let size = 8192
            guard n >= size else { return nil }
            let sp = SpectrumAnalyzer(sampleRate: sampleRate, fftSize: size)
            var snap: SpectrumSnapshot?
            var pos = 0
            while pos + size <= n {
                let lw = Array(l[pos..<pos + size])
                let rw = r.map { Array($0[pos..<pos + size]) } ?? lw
                snap = sp.analyze(left: lw, right: rw, hopSeconds: Double(size / 2) / sampleRate)
                pos += size / 2
            }
            return (snap?.ltasSeconds ?? 0) > 1 ? snap?.tonalBalance : nil
        }

        // mix = soma dos stems (o Demucs reconstrói a mix por soma)
        var mixL = [Float](repeating: 0, count: n)
        var mixR: [Float]? = chs == 2 ? [Float](repeating: 0, count: n) : nil
        var accL = [Float](repeating: 0, count: n)
        var accR: [Float]? = chs == 2 ? [Float](repeating: 0, count: n) : nil
        for (k, s) in stems {
            for i in 0..<n {
                mixL[i] += s.left[i]
                if k != .vocals { accL[i] += s.left[i] }
                if let r = s.right {
                    mixR?[i] += r[i]
                    if k != .vocals { accR?[i] += r[i] }
                }
            }
        }
        let mix = measure(mixL, mixR)
        var out: [StemMetrics] = []
        for k in StemKind.allCases {
            guard let s = stems[k] else { continue }
            let m = measure(s.left, s.right)
            out.append(StemMetrics(kind: k, loudnessLUFS: m.lufs,
                                   relativeToMixLU: m.lufs.isFinite && mix.lufs.isFinite ? m.lufs - mix.lufs : -.infinity,
                                   activity: m.activity, truePeakDBTP: m.tp,
                                   tonalBalance: k == .vocals ? tonal(s.left, s.right) : nil))
        }
        var vta: Double?
        if let v = out.first(where: { $0.kind == .vocals }), v.loudnessLUFS.isFinite, v.activity > 0.2 {
            let acc = measure(accL, accR).lufs
            if acc.isFinite { vta = v.loudnessLUFS - acc }
        }
        return StemReport(createdAt: Date(), seconds: Double(n) / sampleRate, mixLoudnessLUFS: mix.lufs,
                          stems: out, vocalToAccompanimentLU: vta, model: model)
    }
}

// MARK: - Diagnóstico por instrumento

public extension Diagnostics {
    /// Achados a partir da separação por instrumento. Faixas de referência são
    /// heurísticas de mix ao vivo; com uma referência salva, a comparação direta tem prioridade.
    static func stemFindings(_ r: StemReport, kind: ContentKind, reference: MixReference? = nil,
                             linker: ChannelLinker? = nil) -> [Finding] {
        var f: [Finding] = []
        let sixStems = r.stem(.guitar) != nil || r.stem(.piano) != nil
        /// "o fader do Canal 4 'BAIXO' (fader hoje −3.0 dB)" quando o DE/PARA conhece o canal; senão o texto genérico.
        func fader(_ k: StemKind, _ generic: String) -> String {
            linker?.faderPhrase(for: k, separatedGuitarPiano: sixStems) ?? generic
        }
        func add(_ sev: Severity, _ title: String, _ detail: String, _ sug: String, _ op: Op) {
            f.append(Finding(severity: sev, category: "Instrumentos", title: title, detail: detail, suggestion: sug,
                             operatorTitle: op.title, operatorAction: op.action, operatorCheck: op.check, eq: op.eq))
        }
        let refLevels = reference?.stemLevels

        // 1) Comparação com a referência (mais confiável)
        if let refLevels {
            let usable = r.stems.filter { $0.loudnessLUFS.isFinite && $0.activity > 0.2 && refLevels[$0.kind.rawValue] != nil }
            // Diferença em relação à mix muda TODOS os instrumentos quando um só sobe (a mix sobe junto).
            // Supõe que a maioria ficou igual: desconta a mediana das diferenças.
            let raw = usable.map { $0.relativeToMixLU - refLevels[$0.kind.rawValue]! }.sorted()
            let offset = raw.isEmpty ? 0 : raw.count % 2 == 1 ? raw[raw.count / 2] : (raw[raw.count / 2 - 1] + raw[raw.count / 2]) / 2
            for s in usable {
                let ref = refLevels[s.kind.rawValue]!
                let d = s.relativeToMixLU - ref - offset
                guard abs(d) >= 2.5 else { continue }
                let up = d > 0
                add(abs(d) >= 4 ? .warning : .info,
                    String(format: "%@ %+.1f dB vs. referência", s.kind.shortLabel, d),
                    String(format: "%@: %.1f LU em relação à mix (referência: %.1f; demais instrumentos como referência).", s.kind.label, s.relativeToMixLU, ref),
                    String(format: "%@ o %@ ~%.0f dB.", up ? "Abaixe" : "Suba", s.kind.shortLabel.lowercased(), abs(d)),
                    Op(title: String(format: "%@ está %.0f dB %@ do que na referência", s.kind.shortLabel, abs(d), up ? "mais alto" : "mais baixo"),
                       action: String(format: "%@ %@ cerca de %.0f dB.", up ? "Abaixe" : "Suba",
                                      fader(s.kind, s.kind == .other ? "o fader do instrumento mais forte (violão/teclado/guitarra)"
                                                    : "o fader d\(s.kind == .drums ? "a" : "o") \(s.kind.shortLabel.lowercased())"),
                                      abs(d).rounded()),
                       check: "Rode 'Analisar instrumentos' de novo: a diferença fica abaixo de 2 dB."))
            }
        }

        // 2) Voz × acompanhamento
        if refLevels == nil, let vta = r.vocalToAccompanimentLU {
            let (lo, hi): (Double, Double) = kind == .music ? (-3, 4) : (4, 30)
            if vta < lo {
                add(vta < lo - 3 ? .warning : .info,
                    String(format: "Voz %.1f LU %@ o acompanhamento", abs(vta), vta < 0 ? "abaixo de" : "acima de"),
                    String(format: "Voz − (bateria+baixo+outros) = %.1f LU; faixa usual para %@: %.0f a %.0f.", vta, kind.rawValue, lo, hi),
                    String(format: "Suba a voz ~%.0f dB ou baixe o acompanhamento.", lo - vta),
                    Op(title: "A voz está enterrada (os instrumentos cobrem a voz)",
                       action: String(format: "Suba %@ uns %.0f dB. Se já estiver alto, baixe um pouco os instrumentos mais fortes (veja as barras abaixo).", fader(.vocals, "o fader da voz"), max(1, (lo - vta).rounded())),
                       check: "Dá para entender todas as palavras no fone."))
            } else if vta > hi && kind == .music {
                add(.info,
                    String(format: "Voz %.1f LU acima do acompanhamento", vta),
                    "Voz muito à frente da banda.", "Baixe a voz 2 dB ou suba a banda.",
                    Op(title: "A voz está muito na frente da banda",
                       action: "Baixe a voz uns 2 dB (ou suba um pouco a banda) — a música fica mais 'cheia'.",
                       check: "Voz clara, mas a banda acompanha junto."))
            }
        }

        // 3) Faixas típicas por instrumento (sem referência)
        if refLevels == nil {
            if let b = r.stem(.bass), b.activity > 0.3, b.loudnessLUFS.isFinite {
                if b.relativeToMixLU > -3 {
                    add(.warning, String(format: "Baixo forte: %.1f LU da mix", b.relativeToMixLU),
                        "O baixo sozinho tem quase o loudness da mix inteira.", "Baixe o baixo 2–4 dB ou corte grave do EQ.",
                        Op(title: "O baixo está alto demais",
                           action: "Abaixe \(fader(.bass, "o fader do baixo")) uns 3 dB. Se o som continuar pesado, baixe o grave (LOW) do canal do baixo.",
                           check: "A voz e os outros instrumentos aparecem mais."))
                } else if b.relativeToMixLU < -16 && kind == .music {
                    add(.info, String(format: "Baixo fraco: %.1f LU da mix", b.relativeToMixLU),
                        "Pouca presença do baixo.", "Suba o baixo 2–3 dB.",
                        Op(title: "O baixo quase não aparece", action: "Suba \(fader(.bass, "o fader do baixo")) uns 2–3 dB."))
                }
            }
            if let d = r.stem(.drums), d.activity > 0.3, d.relativeToMixLU > -1.5 {
                add(.warning, String(format: "Bateria dominante: %.1f LU da mix", d.relativeToMixLU),
                    "A bateria sozinha tem o loudness da mix.", "Baixe a bateria 2–3 dB ou comprima.",
                    Op(title: "A bateria está alta demais",
                       action: "Abaixe \(fader(.drums, "os canais/grupo da bateria")) uns 2–3 dB (principalmente caixa e pratos).",
                       check: "A voz fica mais clara nos refrões."))
            }
            for k in [StemKind.guitar, .piano] {
                guard let g = r.stem(k), g.activity > 0.3, let v = r.stem(.vocals), v.activity > 0.3,
                      g.loudnessLUFS - v.loudnessLUFS > 3 else { continue }
                add(.info, String(format: "%@ %.1f LU acima da voz", k.shortLabel, g.loudnessLUFS - v.loudnessLUFS),
                    "\(k.label) mais alto que a voz.", "Baixe \(k.shortLabel.lowercased()) 2–3 dB.",
                    Op(title: "\(k == .guitar ? "A guitarra/violão" : "O piano/teclado") está mais alto que a voz",
                       action: "Baixe \(fader(k, "o fader d\(k == .guitar ? "a guitarra" : "o teclado")")) uns 2–3 dB.",
                       check: "A voz volta a ficar na frente."))
            }
            if !sixStems, let o = r.stem(.other), o.activity > 0.3, let v = r.stem(.vocals), v.activity > 0.3,
               o.loudnessLUFS - v.loudnessLUFS > 3 {
                add(.info, String(format: "Instrumentos harmônicos %.1f LU acima da voz", o.loudnessLUFS - v.loudnessLUFS),
                    "Violão/teclado/guitarra mais altos que a voz.", "Baixe o instrumento mais forte 2 dB.",
                    Op(title: "Violão/teclado/guitarra mais altos que a voz",
                       action: "Baixe uns 2 dB o instrumento que está mais na cara (ouça cada um no SOLO/PFL para achar)."))
            }
        }

        // 4) Timbre da voz isolada
        if let v = r.stem(.vocals), v.activity > 0.3, let tb = v.tonalBalance {
            let reg = Dictionary(uniqueKeysWithValues: tb.regions.map { ($0.name, $0.relativeDB) })
            if let low = reg["Grave"], let mid = reg["Médio"], low - mid > 6 {
                add(.info, String(format: "Voz com grave em excesso (60–250 Hz %.0f dB acima de 500 Hz–2 kHz)", low - mid),
                    "Efeito proximidade ou falta de HPF na voz.", "HPF 80–100 Hz e corte 2–3 dB em ~200 Hz na voz.",
                    Op(title: "A voz está 'abafada/embolada' (grave demais)",
                       action: "No canal da voz: ligue o LOW CUT/HPF e baixe um pouco o grave (LOW).",
                       check: "A voz fica mais clara sem ficar fina.",
                       eq: EQHint(.peak, 200, gain: -3, q: 1, channel: "voz")))
            }
            if let pres = reg["Presença"], let mid = reg["Médio"], pres - mid > 0 {
                add(.info, "Voz com agudos/sibilância fortes", "Presença acima dos médios na voz isolada.",
                    "De-esser ou −2 dB em 5–7 kHz na voz.",
                    Op(title: "A voz está estridente / chiando nos 'S'",
                       action: "Baixe um pouco o agudo (HI) do canal da voz.",
                       eq: EQHint(.peak, 6500, gain: -3, q: 2, channel: "voz")))
            } else if tb.tiltDBPerOctave < -11 {
                add(.info, String(format: "Voz escura (inclinação %.1f dB/oit)", tb.tiltDBPerOctave),
                    "Pouca presença na voz isolada.", "+2 dB em 3–5 kHz na voz.",
                    Op(title: "A voz está sem clareza",
                       action: "Suba um pouco o médio-agudo/agudo (HI-MID/HI) da voz. Confira se o microfone aponta para a boca.",
                       eq: EQHint(.peak, 3500, gain: 2, q: 1, channel: "voz")))
            }
        }
        return f.sorted { $0.severity > $1.severity }
    }
}

public extension MixReference {
    /// Níveis relativos por instrumento guardados na referência (se havia análise por instrumento).
    var stemLevels: [String: Double]? { stemsRelativeLU }
}
