#if os(macOS)
import Foundation
import AudioQCCore

/// Ponte entre a thread de áudio (fontes de captura) e a UI.
/// Aplica calibração, desentrelaça e alimenta o `AudioAnalyzer` sob lock.
final class CaptureEngine: @unchecked Sendable {
    private let lock = NSLock()
    private var analyzer: AudioAnalyzer?
    private var scratchL = [Float](repeating: 0, count: 16_384)
    private var scratchR = [Float](repeating: 0, count: 16_384)
    /// Ganho de calibração linear (ex.: compensar mixdown do tap).
    var calibrationGain: Float = 1
    var forceMono = false

    private(set) var sampleRate: Double = 0
    private(set) var channelCount: Int = 0

    func configure(sampleRate: Double, channels: Int, thresholds: AlertThresholds) {
        lock.lock(); defer { lock.unlock() }
        let chs = forceMono ? 1 : min(2, max(1, channels))
        let a = AudioAnalyzer(sampleRate: sampleRate, channelCount: chs)
        a.thresholds = thresholds
        analyzer = a
        self.sampleRate = sampleRate
        channelCount = chs
    }

    func teardown() {
        lock.lock(); analyzer = nil; lock.unlock()
    }

    /// Chamado na thread de áudio. `stride` = distância entre amostras do mesmo canal.
    func feed(left: UnsafePointer<Float>, leftStride: Int,
              right: UnsafePointer<Float>?, rightStride: Int, frames: Int) {
        lock.lock(); defer { lock.unlock() }
        guard let analyzer else { return }
        let g = calibrationGain
        let mono = analyzer.channelCount == 1
        var done = 0
        while done < frames {
            let n = min(frames - done, scratchL.count)
            for i in 0..<n {
                let l = left[(done + i) * leftStride] * g
                let r = (right?[(done + i) * rightStride] ?? left[(done + i) * leftStride]) * g
                if mono {
                    scratchL[i] = right == nil ? l : 0.5 * (l + r)
                } else {
                    scratchL[i] = l; scratchR[i] = r
                }
            }
            scratchL.withUnsafeBufferPointer { lp in
                let l = UnsafeBufferPointer(rebasing: lp[0..<n])
                if mono {
                    analyzer.process(left: l, right: nil)
                } else {
                    scratchR.withUnsafeBufferPointer { rp in
                        analyzer.process(left: l, right: UnsafeBufferPointer(rebasing: rp[0..<n]))
                    }
                }
            }
            done += n
        }
    }

    /// Acesso exclusivo ao analisador (thread principal).
    func withAnalyzer<T>(_ body: (AudioAnalyzer) -> T) -> T? {
        lock.lock(); defer { lock.unlock() }
        return analyzer.map(body)
    }

    func setThresholds(_ t: AlertThresholds) {
        lock.lock(); analyzer?.thresholds = t; lock.unlock()
    }
}
#endif
