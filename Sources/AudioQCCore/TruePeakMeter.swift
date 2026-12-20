import Foundation

/// True Peak por sobreamostragem 4× (polifásico, 12 taps por fase),
/// conforme a ideia do Anexo 2 da ITU-R BS.1770-4.
/// Para fs ≥ 176.4 kHz usa 2×/1× como recomenda a norma.
public final class TruePeakMeter {
    public let channelCount: Int
    public let oversampling: Int
    private let taps = 12
    private var phases: [[Double]]
    private var history: [[Double]]   // por canal, buffer circular de `taps`
    private var pos = 0

    /// Pico verdadeiro máximo desde o reset (linear), por canal.
    public private(set) var maxTruePeak: [Double]
    /// Pico verdadeiro do bloco atual (zerado por `takeWindowPeak`).
    private var windowPeak: [Double]

    public init(sampleRate: Double, channelCount: Int) {
        self.channelCount = channelCount
        if sampleRate >= 176_400 { oversampling = 1 }
        else if sampleRate >= 88_200 { oversampling = 2 }
        else { oversampling = 4 }
        phases = TruePeakMeter.designPhases(oversampling: oversampling, taps: taps)
        history = Array(repeating: Array(repeating: 0, count: taps), count: channelCount)
        maxTruePeak = Array(repeating: 0, count: channelCount)
        windowPeak = Array(repeating: 0, count: channelCount)
    }

    /// Sinc janelado (Hann) dividido em `L` fases; cada fase normalizada para ganho DC = 1.
    static func designPhases(oversampling L: Int, taps: Int) -> [[Double]] {
        let center = Double(taps / 2)          // atraso de grupo em amostras de entrada
        let half = center + 0.5
        var out: [[Double]] = []
        for p in 0..<L {
            var h = [Double](repeating: 0, count: taps)
            for k in 0..<taps {
                let d = center - Double(k) - Double(p) / Double(L)
                let sinc = d == 0 ? 1.0 : sin(Double.pi * d) / (Double.pi * d)
                let w = abs(d) < half ? 0.5 + 0.5 * cos(Double.pi * d / half) : 0
                h[k] = sinc * w
            }
            let s = h.reduce(0, +)
            out.append(h.map { $0 / s })
        }
        return out
    }

    public func reset() {
        for c in 0..<channelCount {
            history[c] = Array(repeating: 0, count: taps)
            maxTruePeak[c] = 0
            windowPeak[c] = 0
        }
        pos = 0
    }

    public func process(left: UnsafeBufferPointer<Float>, right: UnsafeBufferPointer<Float>?) {
        let n = left.count
        for i in 0..<n {
            history[0][pos] = Double(left[i])
            if channelCount == 2, let right { history[1][pos] = Double(right[i]) }
            for c in 0..<channelCount {
                var peak = windowPeak[c]
                for p in 0..<oversampling {
                    let h = phases[p]
                    var acc = 0.0
                    // x[n-k] está em history[(pos - k) mod taps]
                    var idx = pos
                    for k in 0..<taps {
                        acc += h[k] * history[c][idx]
                        idx = idx == 0 ? taps - 1 : idx - 1
                    }
                    let a = abs(acc)
                    if a > peak { peak = a }
                }
                windowPeak[c] = peak
            }
            pos = (pos + 1) % taps
        }
        for c in 0..<channelCount where windowPeak[c] > maxTruePeak[c] {
            maxTruePeak[c] = windowPeak[c]
        }
    }

    /// Retorna o pico verdadeiro acumulado desde a última chamada e zera a janela.
    public func takeWindowPeak() -> [Double] {
        let p = windowPeak
        for c in 0..<channelCount { windowPeak[c] = 0 }
        return p
    }

    public var maxTruePeakDBTP: Double { ampToDB(maxTruePeak.max() ?? 0) }
}
