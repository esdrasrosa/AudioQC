import Foundation

/// Estatísticas de nível, ruído, clipping, DC e estéreo, atualizadas em
/// quadros de 50 ms. Tudo em tempo real e sem alocação no caminho quente.
public final class LevelAnalyzer {
    public let sampleRate: Double
    public let channelCount: Int
    private let frameSize: Int
    private var framePos = 0

    // acumuladores do quadro atual
    private var sumSq = [0.0, 0.0]
    private var sum = [0.0, 0.0]
    private var peak = [0.0, 0.0]
    private var sumLR = 0.0
    private var sumMid = 0.0
    private var sumSide = 0.0

    // clipping: sequência de amostras consecutivas no limite
    public var clipThreshold = 0.9989   // ≈ -0.01 dBFS
    public var clipMinRun = 3
    private var clipRun = [0, 0]
    public private(set) var clipEvents = 0
    public private(set) var clippedSamples = 0

    // janelas deslizantes em quadros de 50 ms
    private let historyFrames: Int           // 30 s
    private var frameRMSdB: [Double]         // max(L,R) RMS por quadro, dBFS
    private var framePos30 = 0
    private var framesFilled = 0

    // médias exponenciais (constante de tempo ~400 ms) para correlação/balanço
    private var eLL = 0.0, eRR = 0.0, eLR = 0.0, eMid = 0.0, eSide = 0.0
    private let alpha: Double
    // média longa (desde o reset) para estéreo
    private var tLL = 0.0, tRR = 0.0, tLR = 0.0, tMid = 0.0, tSide = 0.0
    private var negCorrFrames = 0, activeFrames = 0

    // DC (média ~1 s)
    private var dc = [0.0, 0.0]
    private let dcAlpha: Double

    public private(set) var samplePeakMax = [0.0, 0.0]
    public private(set) var lastFramePeak = [0.0, 0.0]
    public private(set) var lastFrameRMS = [0.0, 0.0]

    /// Chamado ao fim de cada quadro de 50 ms.
    public var onFrame: (() -> Void)?

    public init(sampleRate: Double, channelCount: Int) {
        self.sampleRate = sampleRate
        self.channelCount = channelCount
        frameSize = max(1, Int(sampleRate * 0.05))
        historyFrames = 600
        frameRMSdB = Array(repeating: -200, count: historyFrames)
        alpha = 1 - exp(-0.05 / 0.4)
        dcAlpha = 1 - exp(-0.05 / 1.0)
    }

    public func reset() {
        framePos = 0
        sumSq = [0, 0]; sum = [0, 0]; peak = [0, 0]; sumLR = 0; sumMid = 0; sumSide = 0
        clipRun = [0, 0]; clipEvents = 0; clippedSamples = 0
        frameRMSdB = Array(repeating: -200, count: historyFrames)
        framePos30 = 0; framesFilled = 0
        eLL = 0; eRR = 0; eLR = 0; eMid = 0; eSide = 0
        tLL = 0; tRR = 0; tLR = 0; tMid = 0; tSide = 0
        negCorrFrames = 0; activeFrames = 0
        dc = [0, 0]; samplePeakMax = [0, 0]; lastFramePeak = [0, 0]; lastFrameRMS = [0, 0]
    }

    public func process(left: UnsafeBufferPointer<Float>, right: UnsafeBufferPointer<Float>?) {
        let stereo = channelCount == 2 && right != nil
        for i in 0..<left.count {
            let l = Double(left[i])
            let r = stereo ? Double(right![i]) : l
            sumSq[0] += l * l; sum[0] += l
            let al = abs(l)
            if al > peak[0] { peak[0] = al }
            trackClip(0, al)
            if stereo {
                sumSq[1] += r * r; sum[1] += r
                let ar = abs(r)
                if ar > peak[1] { peak[1] = ar }
                trackClip(1, ar)
            }
            sumLR += l * r
            let mid = 0.5 * (l + r), side = 0.5 * (l - r)
            sumMid += mid * mid; sumSide += side * side
            framePos += 1
            if framePos == frameSize { finishFrame(stereo: stereo) }
        }
    }

    @inline(__always)
    private func trackClip(_ c: Int, _ a: Double) {
        if a >= clipThreshold {
            clipRun[c] += 1
            if clipRun[c] == clipMinRun { clipEvents += 1; clippedSamples += clipMinRun }
            else if clipRun[c] > clipMinRun { clippedSamples += 1 }
        } else {
            clipRun[c] = 0
        }
    }

    private func finishFrame(stereo: Bool) {
        let n = Double(frameSize)
        let chs = stereo ? 2 : 1
        var maxRMS = 0.0
        for c in 0..<2 {
            let src = c < chs ? c : 0
            let ms = sumSq[src] / n
            lastFrameRMS[c] = sqrt(ms)
            lastFramePeak[c] = peak[src]
            if peak[src] > samplePeakMax[c] { samplePeakMax[c] = peak[src] }
            dc[c] += (sum[src] / n - dc[c]) * dcAlpha
            maxRMS = max(maxRMS, ms)
        }
        frameRMSdB[framePos30] = powerToDB(maxRMS)
        framePos30 = (framePos30 + 1) % historyFrames
        framesFilled = min(framesFilled + 1, historyFrames)

        let ll = stereo ? sumSq[0] / n : sumSq[0] / n
        let rr = stereo ? sumSq[1] / n : ll
        let lr = sumLR / n
        eLL += (ll - eLL) * alpha; eRR += (rr - eRR) * alpha; eLR += (lr - eLR) * alpha
        eMid += (sumMid / n - eMid) * alpha; eSide += (sumSide / n - eSide) * alpha
        if powerToDB(maxRMS) > -60 {
            tLL += ll; tRR += rr; tLR += lr; tMid += sumMid / n; tSide += sumSide / n
            activeFrames += 1
            if lr / max(sqrt(ll * rr), 1e-20) < 0 { negCorrFrames += 1 }
        }

        sumSq = [0, 0]; sum = [0, 0]; peak = [0, 0]; sumLR = 0; sumMid = 0; sumSide = 0
        framePos = 0
        onFrame?()
    }

    // MARK: - Leituras

    /// Correlação de fase instantânea (−1…+1), suavizada ~400 ms.
    public var correlation: Double {
        let d = sqrt(eLL * eRR)
        return d > 1e-12 ? max(-1, min(1, eLR / d)) : 1
    }
    /// Correlação média desde o reset (só trechos com sinal).
    public var averageCorrelation: Double {
        let d = sqrt(tLL * tRR)
        return d > 1e-12 ? max(-1, min(1, tLR / d)) : 1
    }
    /// Fração do tempo com correlação negativa.
    public var negativeCorrelationRatio: Double {
        activeFrames > 0 ? Double(negCorrFrames) / Double(activeFrames) : 0
    }
    /// Balanço L/R (dB, positivo = esquerda mais alta), instantâneo e médio.
    public var balanceDB: Double { powerToDB(eLL, floor: -150) - powerToDB(eRR, floor: -150) }
    public var averageBalanceDB: Double { powerToDB(tLL, floor: -150) - powerToDB(tRR, floor: -150) }
    /// Largura estéreo: energia Side relativa à Mid (dB). −∞ = mono.
    public var sideToMidDB: Double { powerToDB(eSide, floor: -150) - powerToDB(eMid, floor: -150) }
    public var averageSideToMidDB: Double { powerToDB(tSide, floor: -150) - powerToDB(tMid, floor: -150) }
    /// Perda de energia ao somar para mono (dB, 0 = sem perda, −3 = descorrelacionado).
    public var monoCompatibilityDB: Double {
        let mono = 2 * tMid               // ((l+r)²/2) = 2·mid²
        let st = tLL + tRR
        return st > 0 ? powerToDB(mono / st, floor: -60) : 0
    }
    public var dcOffset: [Double] { dc }

    /// Percentil do RMS de 50 ms nos últimos 30 s (ignora silêncio digital).
    public func rmsPercentile(_ p: Double) -> Double? {
        var v: [Double] = []
        v.reserveCapacity(framesFilled)
        for i in 0..<framesFilled where frameRMSdB[i] > -140 { v.append(frameRMSdB[i]) }
        guard v.count >= 20 else { return nil }
        v.sort()
        return v[min(v.count - 1, Int(p * Double(v.count - 1)))]
    }

    /// Estimativa do piso de ruído: percentil 5 do RMS de 50 ms (dBFS).
    public var noiseFloorDBFS: Double? { rmsPercentile(0.05) }
    /// Faixa útil de sinal: P95 − P5 (dB) — aproximação de SNR do programa.
    public var signalToNoiseDB: Double? {
        guard let lo = rmsPercentile(0.05), let hi = rmsPercentile(0.95) else { return nil }
        return hi - lo
    }
    /// Fator de crista (pico − RMS) nos últimos 30 s (dB).
    public var crestFactorDB: Double? {
        guard let hi = rmsPercentile(0.95) else { return nil }
        return ampToDB(samplePeakMax.max() ?? 0) - hi
    }
    /// Silêncio digital (RMS < −140 dBFS) no último quadro.
    public var isDigitalSilence: Bool { (lastFrameRMS.max() ?? 0) < 1e-7 }
}
