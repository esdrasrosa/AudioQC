import Foundation

/// Bandas de 1/3 de oitava (ISO 266), 20 Hz – 20 kHz.
public let thirdOctaveCenters: [Double] = [
    20, 25, 31.5, 40, 50, 63, 80, 100, 125, 160, 200, 250, 315, 400, 500, 630, 800,
    1000, 1250, 1600, 2000, 2500, 3150, 4000, 5000, 6300, 8000, 10000, 12500, 16000, 20000,
]

public struct TonalBalance: Codable, Sendable {
    public struct Region: Codable, Sendable {
        public var name: String
        public var lowHz: Double
        public var highHz: Double
        /// Energia da região em relação à energia total (dB).
        public var relativeDB: Double
    }
    public var regions: [Region]
    /// Inclinação espectral (dB/oitava) do LTAS entre 100 Hz e 10 kHz,
    /// medida em bandas de 1/3 de oitava (ruído rosa = 0 dB/oit).
    public var tiltDBPerOctave: Double
}

public struct HumDetection: Codable, Sendable {
    public var fundamentalHz: Double      // 50 ou 60
    public var prominenceDB: Double       // quanto o pico se destaca da vizinhança
    public var harmonicsFound: Int
}

public struct ResonancePeak: Codable, Sendable {
    public var frequencyHz: Double
    public var prominenceDB: Double
}

/// Resultado de uma análise espectral (instantânea + média de longo prazo).
public struct SpectrumSnapshot: Codable, Sendable {
    public var sampleRate: Double
    public var fftSize: Int
    /// RTA instantâneo 1/3 oit (dBFS por banda; seno 0 dBFS = 0 dB) — L, R e Mid.
    public var rtaLeft: [Double]
    public var rtaRight: [Double]
    public var rtaMid: [Double]
    /// Média de longo prazo (LTAS) por banda — Mid, L e R.
    public var ltasMid: [Double]
    public var ltasLeft: [Double]
    public var ltasRight: [Double]
    /// Espectro instantâneo (Mid) em dB, reduzido para desenho (~256 pontos log).
    public var displayCurve: [Double]
    public var displayFrequencies: [Double]
    public var tonalBalance: TonalBalance
    /// Frequência acima da qual o LTAS cai > 50 dB abaixo do pico (indica corte de codec).
    public var effectiveBandwidthHz: Double
    public var hum: HumDetection?
    public var resonances: [ResonancePeak]
    /// Diferença L−R por banda (LTAS, dB) — desequilíbrio estéreo dependente de frequência.
    public var lrDifferenceByBand: [Double]
    public var ltasSeconds: Double
    /// Espectro do ruído: LTAS só dos trechos mais baixos (pausas), 1/3 oit, dB.
    /// nil enquanto não houver pausas suficientes.
    public var noiseBands: [Double]?
    public var noiseSeconds: Double
    /// true se a banda efetiva veio de um degrau abrupto (corte de codec/filtro).
    public var bandwidthIsBrickwall: Bool
}

/// Analisador de espectro com RTA 1/3 de oitava, LTAS, balanço tonal,
/// detecção de zumbido (50/60 Hz) e de corte de banda (codec).
public final class SpectrumAnalyzer {
    public let sampleRate: Double
    public let fftSize: Int
    private let fft: FFT
    private let window: [Double]
    private let windowNorm: Double
    /// Largura de banda equivalente de ruído da janela (bins) — corrige somas por banda.
    private let enbw: Double
    private let bandBins: [(Int, Int)]
    private let binHz: Double

    // LTAS: média acumulada (potência) por bin, para Mid/L/R
    private var ltasBinsMid: [Double]
    private var ltasBinsL: [Double]
    private var ltasBinsR: [Double]
    private var ltasFrames = 0
    private var ltasActiveSeconds = 0.0
    /// Frames abaixo deste nível (dBFS RMS) não entram no LTAS (silêncio).
    public var ltasGateDBFS = -60.0

    // LTAS das pausas (quadros perto do piso de ruído)
    private var quietBins: [Double]
    private var quietFrames = 0
    private var quietSeconds = 0.0
    private var recentRMS: [Double] = []

    public init(sampleRate: Double, fftSize: Int = 8192) {
        self.sampleRate = sampleRate
        self.fftSize = fftSize
        fft = FFT(size: fftSize)
        window = (0..<fftSize).map { 0.5 - 0.5 * cos(2 * Double.pi * Double($0) / Double(fftSize)) }
        let wsum = window.reduce(0, +)
        // Normaliza para um seno de amplitude 1 resultar em 0 dB (potência de pico do bin)
        windowNorm = 4.0 / (wsum * wsum)
        enbw = Double(fftSize) * window.reduce(0) { $0 + $1 * $1 } / (wsum * wsum)
        binHz = sampleRate / Double(fftSize)
        let nyq = fftSize / 2
        bandBins = thirdOctaveCenters.map { fc in
            let lo = fc * pow(2, -1.0 / 6), hi = fc * pow(2, 1.0 / 6)
            let a = max(1, Int((lo / (sampleRate / Double(fftSize))).rounded(.up)))
            let b = min(nyq, Int((hi / (sampleRate / Double(fftSize))).rounded(.down)))
            return (a, max(a, b))
        }
        ltasBinsMid = Array(repeating: 0, count: nyq + 1)
        ltasBinsL = ltasBinsMid
        ltasBinsR = ltasBinsMid
        quietBins = ltasBinsMid
    }

    public func resetLTAS() {
        for i in ltasBinsMid.indices { ltasBinsMid[i] = 0; ltasBinsL[i] = 0; ltasBinsR[i] = 0 }
        ltasFrames = 0
        ltasActiveSeconds = 0
        for i in quietBins.indices { quietBins[i] = 0 }
        quietFrames = 0; quietSeconds = 0
        recentRMS.removeAll()
    }

    /// Analisa as últimas `fftSize` amostras. `hopSeconds` = tempo desde a última chamada,
    /// usado para contabilizar a duração do LTAS.
    public func analyze(left: [Float], right: [Float], hopSeconds: Double) -> SpectrumSnapshot {
        precondition(left.count == fftSize && right.count == fftSize)
        var l = [Double](repeating: 0, count: fftSize)
        var r = l, m = l
        var rms = 0.0
        for i in 0..<fftSize {
            let lv = Double(left[i]), rv = Double(right[i])
            rms += lv * lv + rv * rv
            l[i] = lv * window[i]; r[i] = rv * window[i]; m[i] = 0.5 * (lv + rv) * window[i]
        }
        rms = rms / Double(2 * fftSize)
        let pl = fft.powerSpectrum(l).map { $0 * windowNorm }
        let pr = fft.powerSpectrum(r).map { $0 * windowNorm }
        let pm = fft.powerSpectrum(m).map { $0 * windowNorm }

        if powerToDB(rms) > ltasGateDBFS {
            ltasFrames += 1
            ltasActiveSeconds += hopSeconds
            let k = 1.0 / Double(ltasFrames)
            for i in pm.indices {
                ltasBinsMid[i] += (pm[i] - ltasBinsMid[i]) * k
                ltasBinsL[i] += (pl[i] - ltasBinsL[i]) * k
                ltasBinsR[i] += (pr[i] - ltasBinsR[i]) * k
            }
        }
        // Quadro "de pausa": até 3 dB acima do percentil 10 do RMS recente (≈ 30 s),
        // e não silêncio digital. É onde o ruído de fundo/zumbido aparece.
        let rmsDB = powerToDB(rms)
        if rmsDB > -140 {
            recentRMS.append(rmsDB)
            if recentRMS.count > 300 { recentRMS.removeFirst(recentRMS.count - 300) }
            if recentRMS.count >= 30 {
                let sorted = recentRMS.sorted()
                let p10 = sorted[sorted.count / 10]
                let p90 = sorted[sorted.count * 9 / 10]
                // só faz sentido se houver dinâmica (pausas reais), não música contínua
                if rmsDB <= p10 + 3 && p90 - p10 > 10 {
                    quietFrames += 1
                    quietSeconds += hopSeconds
                    let k = 1.0 / Double(quietFrames)
                    for i in pm.indices { quietBins[i] += (pm[i] - quietBins[i]) * k }
                }
            }
        }

        let ltasSource = ltasFrames > 0 ? ltasBinsMid : pm
        let ltasL = ltasFrames > 0 ? ltasBinsL : pl
        let ltasR = ltasFrames > 0 ? ltasBinsR : pr

        let ltasMidBands = bands(ltasSource)
        let ltasLBands = bands(ltasL)
        let ltasRBands = bands(ltasR)
        let (curve, freqs) = displayCurve(pm)
        let haveQuiet = quietFrames >= 10
        let bw = effectiveBandwidth(ltasSource)

        return SpectrumSnapshot(
            sampleRate: sampleRate,
            fftSize: fftSize,
            rtaLeft: bands(pl),
            rtaRight: bands(pr),
            rtaMid: bands(pm),
            ltasMid: ltasMidBands,
            ltasLeft: ltasLBands,
            ltasRight: ltasRBands,
            displayCurve: curve,
            displayFrequencies: freqs,
            tonalBalance: tonalBalance(ltasSource, bandsDB: ltasMidBands),
            effectiveBandwidthHz: bw.hz,
            // Zumbido só nas pausas: nota grave sustentada (baixo) também é uma linha espectral,
            // mas some nas pausas; zumbido de rede continua.
            hum: haveQuiet ? detectHum(quietBins) : nil,
            resonances: detectResonances(ltasSource),
            lrDifferenceByBand: zip(ltasLBands, ltasRBands).map { $0 - $1 },
            ltasSeconds: ltasActiveSeconds,
            noiseBands: haveQuiet ? bands(quietBins) : nil,
            noiseSeconds: quietSeconds,
            bandwidthIsBrickwall: bw.brickwall
        )
    }

    private func bands(_ p: [Double]) -> [Double] {
        bandBins.map { (a, b) in
            var s = 0.0
            if a <= b && b < p.count { for k in a...b { s += p[k] } }
            return powerToDB(s / enbw, floor: -140)
        }
    }

    private func displayCurve(_ p: [Double], points: Int = 256) -> ([Double], [Double]) {
        let fMin = 20.0, fMax = min(20_000, sampleRate / 2)
        var curve: [Double] = [], freqs: [Double] = []
        curve.reserveCapacity(points); freqs.reserveCapacity(points)
        for i in 0..<points {
            let f0 = fMin * pow(fMax / fMin, Double(i) / Double(points))
            let f1 = fMin * pow(fMax / fMin, Double(i + 1) / Double(points))
            let a = max(1, Int(f0 / binHz)), b = max(a, min(p.count - 1, Int(f1 / binHz)))
            var mx = 0.0
            for k in a...b { mx = max(mx, p[k]) }
            curve.append(powerToDB(mx, floor: -140))
            freqs.append(sqrt(f0 * f1))
        }
        return (curve, freqs)
    }

    private func sum(_ p: [Double], _ lo: Double, _ hi: Double) -> Double {
        let a = max(1, Int(lo / binHz)), b = min(p.count - 1, Int(hi / binHz))
        guard a <= b else { return 0 }
        var s = 0.0
        for k in a...b { s += p[k] }
        return s
    }

    private func tonalBalance(_ p: [Double], bandsDB: [Double]) -> TonalBalance {
        let defs: [(String, Double, Double)] = [
            ("Sub-grave", 20, 60), ("Grave", 60, 250), ("Médio-grave", 250, 500),
            ("Médio", 500, 2000), ("Médio-agudo", 2000, 4000), ("Presença", 4000, 6000),
            ("Brilho", 6000, 20000),
        ]
        let total = sum(p, 20, min(20000, sampleRate / 2))
        let regions = defs.map { (name, lo, hi) in
            TonalBalance.Region(name: name, lowHz: lo, highHz: hi,
                                relativeDB: total > 0 ? powerToDB(sum(p, lo, min(hi, sampleRate / 2)) / total, floor: -120) : -120)
        }
        // regressão linear (dB vs. oitavas) nas bandas 100 Hz – 10 kHz
        var xs: [Double] = [], ys: [Double] = []
        for (i, fc) in thirdOctaveCenters.enumerated() where fc >= 100 && fc <= 10000 && fc < sampleRate / 2 {
            xs.append(log2(fc / 1000)); ys.append(bandsDB[i])
        }
        var slope = 0.0
        if xs.count > 2 {
            let mx = xs.reduce(0, +) / Double(xs.count), my = ys.reduce(0, +) / Double(ys.count)
            var num = 0.0, den = 0.0
            for i in xs.indices { num += (xs[i] - mx) * (ys[i] - my); den += (xs[i] - mx) * (xs[i] - mx) }
            slope = den > 0 ? num / den : 0
        }
        return TonalBalance(regions: regions, tiltDBPerOctave: slope)
    }

    private func smoothedDB(_ p: [Double]) -> [Double] {
        p.map { powerToDB($0, floor: -160) }
    }

    /// Nível médio (dB) numa janela de ±1/12 oitava em torno de `hz`.
    private func level(_ p: [Double], _ hz: Double) -> Double {
        let a = max(1, Int(hz * pow(2, -1.0 / 12) / binHz))
        let b = min(p.count - 1, Int(hz * pow(2, 1.0 / 12) / binHz))
        guard a <= b else { return -160 }
        var s = 0.0
        for k in a...b { s += p[k] }
        return powerToDB(s / Double(b - a + 1), floor: -160)
    }

    /// Banda efetiva. Primeiro procura um degrau abrupto (≥ 20 dB em 1/3 de oitava,
    /// com tudo acima dele baixo) — assinatura de codec com perdas/passa-baixas.
    /// Sem degrau, usa a última frequência a menos de 50 dB do pico do espectro.
    private func effectiveBandwidth(_ p: [Double]) -> (hz: Double, brickwall: Bool) {
        let nyq = sampleRate / 2
        var freqs: [Double] = []
        var f = 2000.0
        while f < nyq * 0.97 { freqs.append(f); f *= pow(2, 1.0 / 24) }
        guard freqs.count > 8 else { return (0, false) }
        let lv = freqs.map { level(p, $0) }
        guard let peak = (0..<p.count).dropFirst(Int(30 / binHz)).map({ powerToDB(p[$0], floor: -160) }).max(),
              peak > -130 else { return (0, false) }
        // degrau: do topo para baixo
        let step = 8 // 1/3 oit = 8 passos de 1/24
        var i = freqs.count - 1 - step
        while i >= 0 {
            let below = lv[i], above = lv[i + step]
            let restMax = lv[(i + step)...].max() ?? above
            if below - above >= 20 && restMax <= below - 15 && below > peak - 80 {
                // refina: último ponto ainda a menos de 10 dB de `below`
                var j = i
                while j + 1 < freqs.count && lv[j + 1] > below - 10 { j += 1 }
                return (freqs[j], true)
            }
            i -= 1
        }
        let threshold = peak - 50
        var last = 0.0
        for (k, fr) in freqs.enumerated() where lv[k] > threshold { last = fr }
        return (last > 0 ? last : 2000, false)
    }

    /// Prominência (dB) de um bin em relação à mediana da vizinhança (±1/3 oit, excluindo ±3 bins).
    private func prominence(_ db: [Double], at hz: Double) -> (Double, Double) {
        let center = Int((hz / binHz).rounded())
        guard center > 4 && center < db.count - 4 else { return (0, hz) }
        // procura o pico em ±1 bin (frequência da rede varia um pouco)
        var best = center
        for k in (center - 1)...(center + 1) where db[k] > db[best] { best = k }
        // o pico achado precisa estar perto da frequência pedida (evita 50 Hz "achar" 60 Hz)
        if abs(Double(best) * binHz - hz) > max(binHz * 1.01, hz * 0.02) { return (0, hz) }
        let span = max(6, Int(Double(best) * 0.12))
        var neigh: [Double] = []
        for k in max(1, best - span)...min(db.count - 1, best + span) where abs(k - best) > 3 {
            neigh.append(db[k])
        }
        neigh.sort()
        let median = neigh.isEmpty ? db[best] : neigh[neigh.count / 2]
        return (db[best] - median, Double(best) * binHz)
    }

    private func detectHum(_ p: [Double]) -> HumDetection? {
        let db = smoothedDB(p)
        var best: HumDetection?
        for f0 in [50.0, 60.0] {
            let (prom, _) = prominence(db, at: f0)
            var harmonics = 0
            for h in 2...6 {
                let (ph, _) = prominence(db, at: f0 * Double(h))
                if ph > 10 { harmonics += 1 }
            }
            // zumbido: fundamental destacada ou série harmônica consistente (ex.: 100/120/180 Hz)
            let score = max(prom, harmonics >= 2 ? 10 : 0)
            if score > 12 || harmonics >= 3 {
                let cand = HumDetection(fundamentalHz: f0, prominenceDB: prom, harmonicsFound: harmonics)
                if best == nil || cand.prominenceDB + Double(cand.harmonicsFound) * 3 >
                    best!.prominenceDB + Double(best!.harmonicsFound) * 3 { best = cand }
            }
        }
        return best
    }

    /// Ressonâncias estreitas no LTAS (picos > 10 dB acima da vizinhança, 80 Hz – 12 kHz).
    private func detectResonances(_ p: [Double]) -> [ResonancePeak] {
        let db = smoothedDB(p)
        var peaks: [ResonancePeak] = []
        var hz = 80.0
        while hz < min(12_000, sampleRate / 2 * 0.9) {
            let (prom, f) = prominence(db, at: hz)
            if prom > 10 {
                if let last = peaks.last, abs(last.frequencyHz - f) / f < 0.03 {
                    if prom > last.prominenceDB { peaks[peaks.count - 1] = ResonancePeak(frequencyHz: f, prominenceDB: prom) }
                } else {
                    peaks.append(ResonancePeak(frequencyHz: f, prominenceDB: prom))
                }
            }
            hz *= pow(2, 1.0 / 24)
        }
        return Array(peaks.sorted { $0.prominenceDB > $1.prominenceDB }.prefix(6))
    }
}
