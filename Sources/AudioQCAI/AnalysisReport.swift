import Foundation
import AudioQCCore

/// Resumo compacto enviado ao Claude. A API de Mensagens não recebe áudio,
/// então mandamos uma "impressão digital" rica: métricas, RTA/LTAS em 1/3 de
/// oitava (L, R e Mid), balanço tonal, histórico dos últimos 30 s, alertas e
/// os achados do motor de regras local.
public struct AnalysisReport: Codable, Sendable {
    public struct HistoryPoint: Codable, Sendable {
        public var t: Double; public var M: Double; public var S: Double; public var TP: Double; public var corr: Double
    }
    public struct BandRow: Codable, Sendable {
        public var hz: Double; public var mid: Double; public var left: Double; public var right: Double; public var rtaNow: Double
        /// LTAS só das pausas (espectro do ruído de fundo), quando disponível.
        public var noise: Double?
    }

    public var reason: String
    public var source: String
    public var contentKind: String
    public var target: LoudnessTarget
    public var meter: MeterSnapshot
    public var bands: [BandRow]?
    public var tonalBalance: TonalBalance?
    public var effectiveBandwidthHz: Double?
    public var bandwidthIsBrickwall: Bool?
    public var noiseSeconds: Double?
    public var hum: HumDetection?
    public var resonances: [ResonancePeak]?
    public var ltasSeconds: Double?
    public var last30s: [HistoryPoint]
    public var recentAlerts: [AlertEvent]
    public var localFindings: [Finding]
    public var userNote: String?

    public init(reason: String, source: String, kind: ContentKind, target: LoudnessTarget,
                meter: MeterSnapshot, spectrum: SpectrumSnapshot?, history: [MetricSample],
                alerts: [AlertEvent], findings: [Finding], userNote: String? = nil) {
        self.reason = reason
        self.source = source
        contentKind = kind.rawValue
        self.target = target
        self.meter = meter
        if let s = spectrum {
            bands = thirdOctaveCenters.indices.compactMap { i in
                guard thirdOctaveCenters[i] < s.sampleRate / 2 else { return nil }
                return BandRow(hz: thirdOctaveCenters[i], mid: r1(s.ltasMid[i]), left: r1(s.ltasLeft[i]),
                               right: r1(s.ltasRight[i]), rtaNow: r1(s.rtaMid[i]),
                               noise: s.noiseBands.map { r1($0[i]) })
            }
            tonalBalance = s.tonalBalance
            effectiveBandwidthHz = s.effectiveBandwidthHz
            bandwidthIsBrickwall = s.bandwidthIsBrickwall
            noiseSeconds = s.noiseSeconds
            hum = s.hum
            resonances = s.resonances
            ltasSeconds = s.ltasSeconds
        }
        // 1 ponto por segundo nos últimos 30 s
        let cutoff = (history.last?.t ?? 0) - 30
        var pts: [HistoryPoint] = []
        var nextT = cutoff
        for h in history where h.t >= nextT {
            pts.append(HistoryPoint(t: r1(h.t), M: r1(h.momentary), S: r1(h.shortTerm), TP: r1(h.truePeak), corr: (h.correlation * 100).rounded() / 100))
            nextT = h.t + 1
        }
        last30s = pts
        recentAlerts = Array(alerts.suffix(20))
        localFindings = findings
        self.userNote = userNote
    }

    public func json() -> String {
        let enc = JSONEncoder()
        enc.outputFormatting = [.sortedKeys]
        enc.nonConformingFloatEncodingStrategy = .convertToString(positiveInfinity: "inf", negativeInfinity: "-inf", nan: "nan")
        return String(data: (try? enc.encode(self)) ?? Data(), encoding: .utf8) ?? "{}"
    }
}

private func r1(_ x: Double) -> Double { x.isFinite ? (x * 10).rounded() / 10 : -200 }

public enum PromptBuilder {
    public static let system = """
    Você é um engenheiro de áudio sênior especializado em broadcast, streaming (YouTube, Twitch, \
    Spotify, podcasts) e mixagem/masterização. Você recebe métricas medidas em tempo real por um \
    medidor ITU-R BS.1770-4 / EBU R128 — não o áudio em si.

    Convenções dos dados:
    - LUFS/LU conforme BS.1770-4; True Peak em dBTP (oversampling 4×); PLR = TPmax − Integrated; \
    PSR = TP recente − Short-term.
    - bands: LTAS (média de longo prazo) em bandas de 1/3 de oitava, em dB onde um seno de 0 dBFS = 0 dB; \
    mid=(L+R)/2, left, right; rtaNow = instantâneo. Ruído rosa seria plano; música mixada típica cai \
    ~3–4.5 dB/oitava (tiltDBPerOctave), voz concentra energia em 150 Hz–4 kHz.
    - noiseFloorDBFS = percentil 5 do RMS de 50 ms (estimativa do piso nas pausas).
    - correlation: +1 mono, 0 descorrelacionado, <0 fase invertida. monoCompatibilityDB: perda ao somar mono.
    - bands[].noise: espectro só das pausas (ruído de fundo: chiado, ronco, zumbido), quando houve pausas.
    - effectiveBandwidthHz: limite superior do conteúdo; bandwidthIsBrickwall=true indica degrau abrupto     (codec com perdas/baixo bitrate, Bluetooth, reamostragem) — YouTube/Opus costuma cortar ~16–20 kHz.
    - localFindings vêm de regras determinísticas; confirme, refine ou conteste com base nos números.

    Responda em português do Brasil, direto e técnico, em Markdown curto:
    1. **Diagnóstico** (2–4 frases: como este áudio provavelmente soa e se está pronto para o alvo).
    2. **Problemas** em ordem de impacto, cada um com a evidência numérica.
    3. **Ações** concretas e ordenadas na cadeia de sinal (fonte → placa/ganho → EQ → dinâmica → limiter → \
    encoder), com valores: frequência, ganho, Q, ratio, ataque/release, teto do limiter, ganho em dB, bitrate.
    4. **Confiança**: o que não dá para afirmar só pelas métricas.
    Não invente medições que não estão nos dados. Seja conciso (no máximo ~300 palavras).
    """

    public static func user(_ r: AnalysisReport) -> String {
        """
        Motivo da análise: \(r.reason)
        Fonte: \(r.source) | Tipo de conteúdo: \(r.contentKind) | Alvo: \(r.target.name)
        \(r.userNote.map { "Observação do usuário: \($0)\n" } ?? "")
        Métricas (JSON):
        \(r.json())
        """
    }
}
