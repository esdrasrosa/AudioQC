import Foundation

/// Um ponto do histórico (a cada 100 ms).
public struct MetricSample: Codable, Sendable {
    public var t: Double              // segundos desde o início
    public var momentary: Double
    public var shortTerm: Double
    public var truePeak: Double       // dBTP do bloco de 100 ms
    public var correlation: Double
    public var balanceDB: Double
}

public enum AlertKind: String, Codable, Sendable, CaseIterable {
    case silence = "Silêncio"
    case truePeakOver = "True Peak acima do teto"
    case tooQuiet = "Nível muito baixo"
    case tooLoud = "Nível muito alto"
    case phase = "Correlação de fase negativa"
    case clipping = "Clipping"
    case dcOffset = "DC offset"
    case channelImbalance = "Desequilíbrio L/R"
}

public struct AlertEvent: Codable, Sendable, Identifiable {
    public var id = UUID()
    public var kind: AlertKind
    public var time: Double
    public var message: String
    /// Sugere disparar a análise por IA automaticamente.
    public var triggersAI: Bool
}

/// Limiar dos gatilhos automáticos.
public struct AlertThresholds: Codable, Sendable {
    public var silenceSeconds = 3.0
    public var silenceLUFS = -60.0
    public var truePeakDBTP = -1.0
    public var lowShortTermLUFS = -24.0
    public var lowSustainSeconds = 3.0
    public var highShortTermLUFS = -8.0
    public var negativeCorrelation = 0.0
    public var negativeCorrelationSeconds = 1.0
    public var cooldownSeconds = 10.0
    public init() {}
}

/// Retrato instantâneo de todas as métricas no domínio do tempo.
public struct MeterSnapshot: Codable, Sendable {
    public var sampleRate: Double
    public var channelCount: Int
    public var elapsedSeconds: Double
    public var momentaryLUFS: Double
    public var shortTermLUFS: Double
    public var integratedLUFS: Double
    /// Loudness integrado (com gating) só dos últimos 30 s — "como está a live agora".
    public var recentLoudnessLUFS: Double?
    public var loudnessRangeLU: Double
    public var maxMomentaryLUFS: Double
    public var maxShortTermLUFS: Double
    public var truePeakDBTP: [Double]          // por canal, máximo desde o reset
    public var truePeakRecentDBTP: Double      // máximo nos últimos ~3 s
    public var samplePeakDBFS: [Double]
    public var rmsDBFS: [Double]               // último quadro de 50 ms
    public var plrDB: Double                   // Peak-to-Loudness Ratio (TPmax − I)
    public var psrDB: Double                   // Peak-to-Short-term Ratio
    public var crestFactorDB: Double?
    public var noiseFloorDBFS: Double?
    public var signalToNoiseDB: Double?
    public var correlation: Double
    public var averageCorrelation: Double
    public var negativeCorrelationRatio: Double
    public var balanceDB: Double
    public var averageBalanceDB: Double
    public var sideToMidDB: Double
    public var averageSideToMidDB: Double
    public var monoCompatibilityDB: Double
    public var dcOffset: [Double]
    public var clipEvents: Int
    public var clippedSamples: Int
    public var silenceSeconds: Double
    public var isSilent: Bool

    public var maxTruePeakDBTP: Double { truePeakDBTP.max() ?? -200 }
}

/// Orquestra todos os medidores. Alimente com `process` (thread de áudio)
/// e leia com `snapshot()`/`spectrumInput()` protegendo com um lock externo.
public final class AudioAnalyzer {
    public let sampleRate: Double
    public let channelCount: Int
    public let loudness: LoudnessMeter
    public let truePeak: TruePeakMeter
    public let levels: LevelAnalyzer
    public var thresholds = AlertThresholds()

    // histórico de 100 ms (últimos 60 s)
    public private(set) var history: [MetricSample] = []
    public let historyCapacity = 600
    private var samplesProcessed: Int = 0
    private var maxM = -Double.infinity, maxS = -Double.infinity
    private var recentTP = [Double](repeating: 0, count: 30) // 3 s de blocos de 100 ms
    private var recentTPPos = 0

    // detecção de eventos
    private var silenceRun = 0.0
    private var lowRun = 0.0
    private var negCorrRun = 0.0
    private var lastAlert: [AlertKind: Double] = [:]
    private var lastClipEvents = 0
    private var imbalanceRun = 0.0
    private var imbalanceSign = 0.0
    public private(set) var pendingAlerts: [AlertEvent] = []

    // buffers circulares de áudio: espectro (FFT) e exportação (WAV)
    public let spectrumSize: Int
    private var specL: [Float], specR: [Float]
    private var specPos = 0
    public let clipSeconds: Double
    private var clipL: [Float], clipR: [Float]
    private var clipPos = 0
    private var clipFilled = 0

    public init(sampleRate: Double, channelCount: Int, spectrumSize: Int = 8192, clipSeconds: Double = 30) {
        self.sampleRate = sampleRate
        self.channelCount = channelCount
        loudness = LoudnessMeter(sampleRate: sampleRate, channelCount: channelCount)
        truePeak = TruePeakMeter(sampleRate: sampleRate, channelCount: channelCount)
        levels = LevelAnalyzer(sampleRate: sampleRate, channelCount: channelCount)
        self.spectrumSize = spectrumSize
        specL = Array(repeating: 0, count: spectrumSize)
        specR = specL
        self.clipSeconds = clipSeconds
        let clipLen = Int(sampleRate * clipSeconds)
        clipL = Array(repeating: 0, count: clipLen)
        clipR = clipL
        history.reserveCapacity(historyCapacity)
        loudness.onSubBlock = { [unowned self] m, s in self.onSubBlock(m, s) }
    }

    public func reset() {
        loudness.reset(); truePeak.reset(); levels.reset()
        history.removeAll(keepingCapacity: true)
        samplesProcessed = 0
        maxM = -.infinity; maxS = -.infinity
        recentTP = Array(repeating: 0, count: 30); recentTPPos = 0
        silenceRun = 0; lowRun = 0; negCorrRun = 0
        lastAlert = [:]; lastClipEvents = 0
        pendingAlerts.removeAll()
        clipFilled = 0
    }

    public var elapsedSeconds: Double { Double(samplesProcessed) / sampleRate }

    /// Alimenta o analisador. `right` nil = mono.
    public func process(left: UnsafeBufferPointer<Float>, right: UnsafeBufferPointer<Float>?) {
        let r = channelCount == 2 ? right : nil
        // TP primeiro: o callback de sub-bloco do loudness lê a janela de pico.
        truePeak.process(left: left, right: r)
        levels.process(left: left, right: r)
        loudness.process(left: left, right: r)
        samplesProcessed += left.count
        for i in 0..<left.count {
            let lv = left[i], rv = r?[i] ?? lv
            specL[specPos] = lv; specR[specPos] = rv
            specPos = specPos + 1 == spectrumSize ? 0 : specPos + 1
            clipL[clipPos] = lv; clipR[clipPos] = rv
            clipPos = clipPos + 1 == clipL.count ? 0 : clipPos + 1
        }
        clipFilled = min(clipFilled + left.count, clipL.count)
    }

    /// Conveniência para arrays.
    public func process(left: [Float], right: [Float]?) {
        left.withUnsafeBufferPointer { l in
            if let right {
                right.withUnsafeBufferPointer { r in process(left: l, right: r) }
            } else {
                process(left: l, right: nil)
            }
        }
    }

    private func onSubBlock(_ m: Double, _ s: Double) {
        let t = elapsedSeconds
        let tpBlock = ampToDB(truePeak.takeWindowPeak().max() ?? 0)
        recentTP[recentTPPos] = pow(10, tpBlock / 20)
        recentTPPos = (recentTPPos + 1) % recentTP.count
        if m.isFinite { maxM = max(maxM, m) }
        if s.isFinite && t >= 3 { maxS = max(maxS, s) }
        let corr = levels.correlation
        if history.count == historyCapacity { history.removeFirst() }
        history.append(MetricSample(t: t, momentary: m, shortTerm: s, truePeak: tpBlock,
                                    correlation: corr, balanceDB: levels.balanceDB))
        detectEvents(t: t, m: m, s: s, tp: tpBlock, corr: corr)
    }

    private func emit(_ kind: AlertKind, _ t: Double, _ msg: String, ai: Bool) {
        if let last = lastAlert[kind], t - last < thresholds.cooldownSeconds { return }
        lastAlert[kind] = t
        pendingAlerts.append(AlertEvent(kind: kind, time: t, message: msg, triggersAI: ai))
        if pendingAlerts.count > 200 { pendingAlerts.removeFirst(pendingAlerts.count - 200) }
    }

    private func detectEvents(t: Double, m: Double, s: Double, tp: Double, corr: Double) {
        let dt = 0.1
        let th = thresholds
        // silêncio
        if !m.isFinite || m < th.silenceLUFS { silenceRun += dt } else { silenceRun = 0 }
        if silenceRun >= th.silenceSeconds && silenceRun < th.silenceSeconds + dt * 1.5 {
            emit(.silence, t, String(format: "Áudio mudo há %.0f s (M < %.0f LUFS)", silenceRun, th.silenceLUFS), ai: true)
        }
        let hasSignal = silenceRun == 0
        // true peak
        if tp > th.truePeakDBTP {
            emit(.truePeakOver, t, String(format: "True Peak %.2f dBTP (teto %.1f)", tp, th.truePeakDBTP), ai: true)
        }
        // nível baixo sustentado
        if hasSignal && t >= 3 && s < th.lowShortTermLUFS { lowRun += dt } else { lowRun = 0 }
        if lowRun >= th.lowSustainSeconds && lowRun < th.lowSustainSeconds + dt * 1.5 {
            emit(.tooQuiet, t, String(format: "Short-term %.1f LUFS abaixo de %.0f por %.0f s", s, th.lowShortTermLUFS, lowRun), ai: true)
        }
        if hasSignal && t >= 3 && s > th.highShortTermLUFS {
            emit(.tooLoud, t, String(format: "Short-term %.1f LUFS (muito alto/esmagado)", s), ai: false)
        }
        // fase
        if channelCount == 2 && hasSignal && corr < th.negativeCorrelation { negCorrRun += dt } else { negCorrRun = 0 }
        if negCorrRun >= th.negativeCorrelationSeconds && negCorrRun < th.negativeCorrelationSeconds + dt * 1.5 {
            emit(.phase, t, String(format: "Correlação %.2f por %.1f s — risco de cancelamento em mono", corr, negCorrRun), ai: true)
        }
        // clipping
        if levels.clipEvents > lastClipEvents {
            emit(.clipping, t, "\(levels.clipEvents - lastClipEvents) evento(s) de clipping (amostras em 0 dBFS consecutivas)", ai: true)
            lastClipEvents = levels.clipEvents
        }
        // DC
        if let dcMax = levels.dcOffset.map(abs).max(), dcMax > 0.01 {
            emit(.dcOffset, t, String(format: "DC offset de %.1f%% FS", dcMax * 100), ai: false)
        }
        // desequilíbrio
        // (o estéreo da música alterna L/R o tempo todo; só avisa se o MESMO lado ficar mais alto por 10 s)
        let b = levels.balanceDB
        if channelCount == 2 && hasSignal && abs(b) > 3 && abs(b) < 100 {
            let sgn: Double = b > 0 ? 1 : -1
            imbalanceRun = sgn == imbalanceSign ? imbalanceRun + dt : dt
            imbalanceSign = sgn
        } else {
            imbalanceRun = 0
        }
        if t > 5 && imbalanceRun >= 10 && imbalanceRun < 10 + dt * 1.5 {
            emit(.channelImbalance, t, String(format: "Balanço L/R %+.1f dB há 10 s (%@ mais alto)", b, b > 0 ? "esquerdo" : "direito"), ai: false)
        }
    }

    /// Retira os alertas pendentes.
    public func drainAlerts() -> [AlertEvent] {
        let a = pendingAlerts
        pendingAlerts.removeAll(keepingCapacity: true)
        return a
    }

    public func snapshot() -> MeterSnapshot {
        let tp = truePeak.maxTruePeak.map { ampToDB($0) }
        let tpMax = tp.max() ?? -200
        let I = loudness.integrated
        let S = loudness.shortTerm
        let recent = ampToDB(recentTP.max() ?? 0)
        let chs = channelCount
        return MeterSnapshot(
            sampleRate: sampleRate,
            channelCount: chs,
            elapsedSeconds: elapsedSeconds,
            momentaryLUFS: loudness.momentary,
            shortTermLUFS: S,
            integratedLUFS: I,
            recentLoudnessLUFS: recentLoudness(),
            loudnessRangeLU: loudness.loudnessRange,
            maxMomentaryLUFS: maxM,
            maxShortTermLUFS: maxS,
            truePeakDBTP: tp,
            truePeakRecentDBTP: recent,
            samplePeakDBFS: levels.samplePeakMax.prefix(chs).map { ampToDB($0) },
            rmsDBFS: levels.lastFrameRMS.prefix(chs).map { ampToDB($0) },
            plrDB: I.isFinite ? tpMax - I : 0,
            psrDB: S.isFinite ? recent - S : 0,
            crestFactorDB: levels.crestFactorDB,
            noiseFloorDBFS: levels.noiseFloorDBFS,
            signalToNoiseDB: levels.signalToNoiseDB,
            correlation: levels.correlation,
            averageCorrelation: levels.averageCorrelation,
            negativeCorrelationRatio: levels.negativeCorrelationRatio,
            balanceDB: levels.balanceDB,
            averageBalanceDB: levels.averageBalanceDB,
            sideToMidDB: levels.sideToMidDB,
            averageSideToMidDB: levels.averageSideToMidDB,
            monoCompatibilityDB: levels.monoCompatibilityDB,
            dcOffset: Array(levels.dcOffset.prefix(chs)),
            clipEvents: levels.clipEvents,
            clippedSamples: levels.clippedSamples,
            silenceSeconds: silenceRun,
            isSilent: silenceRun >= 0.5
        )
    }

    /// Integrated (BS.1770, gates −70/−10) dos últimos 30 s.
    public func recentLoudness(seconds: Double = 30) -> Double? {
        let blocks = loudness.gatingBlocks.suffix(Int(seconds * 10))
        guard blocks.count >= 30 else { return nil }
        let v = LoudnessMeter.gatedLoudness(Array(blocks), relativeGateLU: -10)
        return v.isFinite ? v : nil
    }

    /// Cópia das últimas `spectrumSize` amostras (ordem cronológica) para FFT.
    public func spectrumInput() -> (left: [Float], right: [Float]) {
        let n = spectrumSize
        var l = [Float](repeating: 0, count: n), r = l
        for i in 0..<n {
            let j = (specPos + i) % n
            l[i] = specL[j]; r[i] = specR[j]
        }
        return (l, r)
    }

    /// Cópia dos últimos `seconds` de áudio (para exportar WAV).
    public func recentAudio(seconds: Double? = nil) -> (left: [Float], right: [Float]) {
        let want = min(clipFilled, Int(sampleRate * (seconds ?? clipSeconds)))
        let n = clipL.count
        var l = [Float](repeating: 0, count: want), r = l
        let start = (clipPos - want + n) % n
        for i in 0..<want {
            let j = (start + i) % n
            l[i] = clipL[j]; r[i] = clipR[j]
        }
        return (l, r)
    }
}
