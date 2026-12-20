import Foundation

/// Analisa um áudio inteiro (arquivo, download) em blocos, com o mesmo motor do tempo real.
/// Alimente com `feed` quantas vezes quiser e chame `finish()` no fim.
public final class OfflineAnalyzer {
    public let sampleRate: Double
    public let analyzer: AudioAnalyzer
    private let spectrum: SpectrumAnalyzer
    private let hop: Int
    private var sinceFFT = 0
    public private(set) var spectrumSnapshot: SpectrumSnapshot?
    public private(set) var alerts: [AlertEvent] = []

    public init(sampleRate: Double, channelCount: Int) {
        self.sampleRate = sampleRate
        analyzer = AudioAnalyzer(sampleRate: sampleRate, channelCount: min(2, max(1, channelCount)))
        spectrum = SpectrumAnalyzer(sampleRate: sampleRate, fftSize: analyzer.spectrumSize)
        hop = Int(sampleRate * 0.1)   // uma FFT a cada 100 ms para o LTAS
    }

    public var seconds: Double { analyzer.elapsedSeconds }

    public func feed(left: UnsafeBufferPointer<Float>, right: UnsafeBufferPointer<Float>?) {
        let chunk = 1024
        var pos = 0
        while pos < left.count {
            let end = min(left.count, pos + chunk)
            let l = UnsafeBufferPointer(rebasing: left[pos..<end])
            let r = right.map { UnsafeBufferPointer(rebasing: $0[pos..<end]) }
            analyzer.process(left: l, right: r)
            sinceFFT += end - pos
            if sinceFFT >= hop && analyzer.elapsedSeconds * sampleRate >= Double(analyzer.spectrumSize) {
                let (sl, sr) = analyzer.spectrumInput()
                spectrumSnapshot = spectrum.analyze(left: sl, right: sr, hopSeconds: Double(sinceFFT) / sampleRate)
                sinceFFT = 0
            }
            alerts += analyzer.drainAlerts()
            pos = end
        }
    }

    public func feed(left: [Float], right: [Float]?) {
        left.withUnsafeBufferPointer { l in
            if let right { right.withUnsafeBufferPointer { r in feed(left: l, right: r) } }
            else { feed(left: l, right: nil) }
        }
    }

    public func finish() -> (meter: MeterSnapshot, spectrum: SpectrumSnapshot?) {
        (analyzer.snapshot(), spectrumSnapshot)
    }
}

public extension MixReference {
    /// Referência a partir de um áudio inteiro já analisado (arquivo ou link).
    static func fromFile(name: String, kind: ContentKind, analysis: OfflineAnalyzer) -> MixReference? {
        let (m, s) = analysis.finish()
        guard let s, s.ltasSeconds >= 10 else { return nil }
        return MixReference(name: name, kind: kind, meter: m, spectrum: s)
    }
}
