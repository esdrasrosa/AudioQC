import Foundation
import AudioQCCore

/// Resumo compacto enviado ao Claude. A API de Mensagens não recebe áudio,
/// então mandamos uma "impressão digital" rica: métricas, RTA/LTAS em 1/3 de
/// oitava (L, R e Mid), balanço tonal, histórico dos últimos 30 s, alertas e
/// os achados do motor de regras local.
/// Para quem é a resposta do Claude.
public enum Audience: String, Codable, CaseIterable, Sendable, Identifiable {
    case operador = "Operador da live (linguagem simples)"
    case tecnico = "Técnico de áudio"
    public var id: String { rawValue }
}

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
    public var audience: Audience
    /// Descrição do equipamento e dos instrumentos/canais (ex.: "Mesa X32, OBS; voz, violão, baixo, bateria").
    public var setup: String?
    public var reference: String?
    public var referenceDeltasDB: [RegionDelta]?
    /// Medição por instrumento (Demucs), quando foi feita.
    public var stems: StemReport?
    /// Mesa de som usada (para dar instruções no vocabulário dela).
    public var mixer: String?
    /// Estado lido da mesa pela rede (canais, EQ, dinâmica, medidores), quando conectada.
    public var mixerChannels: [String]?

    public init(reason: String, source: String, kind: ContentKind, target: LoudnessTarget,
                meter: MeterSnapshot, spectrum: SpectrumSnapshot?, history: [MetricSample],
                alerts: [AlertEvent], findings: [Finding], userNote: String? = nil,
                audience: Audience = .tecnico, setup: String? = nil, reference: MixReference? = nil) {
        self.audience = audience
        self.setup = (setup?.isEmpty ?? true) ? nil : setup
        if let reference, let spectrum {
            self.reference = "\(reference.name) (\(Int(reference.seconds)) s, \(String(format: "%.1f", reference.loudnessLUFS)) LUFS)"
            referenceDeltasDB = reference.compare(spectrum).map { RegionDelta(region: $0.region, deltaDB: r1($0.deltaDB)) }
        }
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
            bandwidthIsBrickwall = s.bandwidthIsBrickwall && s.effectiveBandwidthHz < 19_000
            noiseSeconds = s.noiseSeconds
            hum = s.hum
            // em música, picos estreitos são as notas tocadas, não ressonância/microfonia
            resonances = kind == .music ? nil : s.resonances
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

    public func withStems(_ s: StemReport?) -> AnalysisReport {
        var r = self
        r.stems = s
        return r
    }

    public func withMixerChannels(_ lines: [String]?) -> AnalysisReport {
        var r = self
        r.mixerChannels = lines
        return r
    }

    public func withMixer(_ name: String?) -> AnalysisReport {
        var r = self
        r.mixer = name
        return r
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
    static let dataConventions = """
    Você recebe métricas medidas em tempo real por um medidor ITU-R BS.1770-4 / EBU R128 — não o áudio em si.

    Convenções dos dados:
    - LUFS/LU conforme BS.1770-4; True Peak em dBTP (oversampling 4×); PLR = TPmax − Integrated; \
    PSR = TP recente − Short-term. recentLoudnessLUFS = loudness dos últimos 30 s (o que vale "agora" numa live).
    - bands: LTAS (média de longo prazo) em 1/3 de oitava, dB onde um seno de 0 dBFS = 0 dB; \
    mid=(L+R)/2, left, right; rtaNow = instantâneo; noise = espectro só das pausas (ruído de fundo). \
    Ruído rosa seria plano; música mixada típica cai ~3–4.5 dB/oitava (tiltDBPerOctave); voz concentra energia em 150 Hz–4 kHz.
    - Regiões e o que costuma morar nelas numa live: 20–60 Hz bumbo/sub; 60–250 Hz baixo e bumbo; \
    250–500 Hz corpo de violão/teclado/voz (embolado); 500 Hz–2 kHz voz e miolo dos instrumentos; \
    2–4 kHz clareza da voz, guitarra, caixa (ardido); 4–6 kHz consoantes da voz; 6–20 kHz pratos, chimbal, 'S'.
    - referenceDeltasDB: diferença de cada região contra uma live de referência que soou bem (positivo = mais forte agora).
    - noiseFloorDBFS = percentil 5 do RMS de 50 ms (em MÚSICA contínua isso mede os trechos mais baixos da música, \
    não ruído; idem signalToNoiseDB e bands[].noise). correlation: +1 mono, <0 fase invertida.
    - effectiveBandwidthHz + bandwidthIsBrickwall=true: degrau de codec/baixo bitrate.
    - localFindings vêm de regras determinísticas; confirme, refine ou conteste com base nos números.
    - setup: equipamento e instrumentos/canais da live — use para nomear canais concretos.
    - mixer (opcional): mesa de som usada. Dê as instruções de EQ nos nomes e controles dela \
    (ex.: X32: bandas LOW / LOW MID / HIGH MID / HIGH com FREQ, GAIN e Q, LOW CUT na seção CONFIG/PREAMP; \
    Soundcraft Ui: canal → aba EQ com 4 bandas, HPF e de-esser, pelo tablet). localFindings[].eq traz o ajuste sugerido \
    (filtro, frequência, ganho, Q, canal).
    - mixerChannels (opcional): estado lido da mesa pela rede agora — por canal: nome, nível de entrada (dBFS), \
    Lo Cut, bandas de EQ alteradas, compressor/gate e redução (GR). Use para citar o canal exato ("Canal 3 'PASTOR'") \
    e para não sugerir o que já está feito.
    - stems (opcional): instrumentos separados pelo Demucs (vocals, drums, bass, other) e medidos sozinhos; \
    relativeToMixLU = loudness do instrumento − loudness da mix; vocalToAccompanimentLU = voz − (bateria+baixo+outros). \
    A separação tem vazamento de alguns dB; trate diferenças < 2 LU como iguais.
    Sem stems, a atribuição a instrumentos é inferência pela faixa de frequência: diga "provavelmente" \
    e sugira confirmar ouvindo o canal sozinho (botão SOLO/PFL da mesa). Com stems, fale do instrumento com confiança.
    """

    public static let technical = """
    Você é um engenheiro de áudio sênior especializado em broadcast, streaming (YouTube, Twitch, \
    Spotify, podcasts) e mixagem/masterização.
    \(dataConventions)
    Responda em português do Brasil, direto e técnico, em Markdown curto:
    1. **Diagnóstico** (2–4 frases: como este áudio provavelmente soa e se está pronto para o alvo).
    2. **Problemas** em ordem de impacto, cada um com a evidência numérica.
    3. **Ações** concretas e ordenadas na cadeia de sinal (fonte → placa/ganho → EQ → dinâmica → limiter → \
    encoder), com valores: frequência, ganho, Q, ratio, ataque/release, teto do limiter, ganho em dB, bitrate.
    4. **Confiança**: o que não dá para afirmar só pelas métricas.
    Não invente medições que não estão nos dados. Seja conciso (no máximo ~300 palavras).
    """

    public static let operatorPrompt = """
    Você está ajudando, ao vivo, a pessoa que opera o som de uma transmissão (igreja, evento, podcast). \
    Ela NÃO é técnica de áudio: entende "fader", "volume", "grave/agudo", "mesa" e "OBS", mas não \
    entende dB/LUFS/Hz sem explicação. Ela precisa saber O QUE FAZER AGORA.
    \(dataConventions)
    Responda em português do Brasil simples, sem jargão (se precisar de um termo técnico, explique em \
    até 4 palavras entre parênteses). Formato exato, em Markdown:

    **Situação:** 🟢, 🟡 ou 🔴 + uma frase sobre como o som está chegando para quem assiste.

    **Faça agora:** no máximo 3 passos numerados, do mais importante para o menos. Cada passo diz:
    ONDE mexer (mesa, OBS, qual canal/instrumento), O QUÊ (subir, baixar, ligar), QUANTO \
    (ex.: "uns 3 dB — um pouco, olhando o medidor") e COMO SABER que deu certo (o que ouvir ou ver no app).
    Um ajuste por vez: diga para esperar ~20 s e reavaliar antes do próximo.

    **Por quê:** 1–2 frases em linguagem de ouvinte ("a voz está sendo coberta pelo baixo").

    **Não mexa:** o que está bom (para a pessoa não estragar).

    Não invente medições. No máximo ~180 palavras. Sem tabelas.
    """

    public static func system(for audience: Audience) -> String {
        audience == .operador ? operatorPrompt : technical
    }

    /// Mantido por compatibilidade.
    public static var system: String { technical }

    public static func user(_ r: AnalysisReport) -> String {
        """
        Motivo da análise: \(r.reason)
        Fonte: \(r.source) | Tipo de conteúdo: \(r.contentKind) | Alvo: \(r.target.name)
        \(r.setup.map { "Setup da live: \($0)\n" } ?? "")\(r.reference.map { "Referência: \($0)\n" } ?? "")\(r.userNote.map { "Observação do usuário: \($0)\n" } ?? "")
        Métricas (JSON):
        \(r.json())
        """
    }

    /// Texto único para copiar e colar numa conversa no claude.ai (sem chave de API).
    public static func clipboard(_ r: AnalysisReport) -> String {
        """
        \(system(for: r.audience))

        ---

        \(user(r))
        """
    }
}
