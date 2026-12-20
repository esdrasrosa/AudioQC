// XCTest só existe com o Xcode completo; sem ele, use `audioqc selftest`.
#if canImport(XCTest)
import XCTest
@testable import AudioQCCore
@testable import AudioQCAI

final class AudioQCCoreTests: XCTestCase {
    let fs = 48_000.0

    func sine(_ freq: Double, amp: Double, seconds: Double, phase: Double = 0, fs: Double = 48_000) -> [Float] {
        (0..<Int(seconds * fs)).map { Float(amp * sin(2 * .pi * freq * Double($0) / fs + phase)) }
    }

    func run(_ l: [Float], _ r: [Float]?, fs: Double = 48_000) -> AudioAnalyzer {
        let a = AudioAnalyzer(sampleRate: fs, channelCount: r == nil ? 1 : 2)
        var pos = 0
        while pos < l.count {
            let end = min(l.count, pos + 512)
            a.process(left: Array(l[pos..<end]), right: r.map { Array($0[pos..<end]) })
            pos = end
        }
        return a
    }

    /// Coeficientes K-weighting em 48 kHz devem bater com a BS.1770-4.
    func testKWeightingCoefficients48k() {
        let p = KWeighting.preFilter(sampleRate: 48_000)
        XCTAssertEqual(p.b0, 1.53512485958697, accuracy: 1e-6)
        XCTAssertEqual(p.b1, -2.69169618940638, accuracy: 1e-6)
        XCTAssertEqual(p.b2, 1.19839281085285, accuracy: 1e-6)
        XCTAssertEqual(p.a1, -1.69065929318241, accuracy: 1e-6)
        XCTAssertEqual(p.a2, 0.73248077421585, accuracy: 1e-6)
        let r = KWeighting.rlbFilter(sampleRate: 48_000)
        XCTAssertEqual(r.a1, -1.99004745483398, accuracy: 1e-6)
        XCTAssertEqual(r.a2, 0.99007225036621, accuracy: 1e-6)
    }

    /// EBU Tech 3341 caso 1: seno 1 kHz estéreo a −23 dBFS → −23.0 LUFS (±0.1).
    func testEBU3341Case1() {
        let amp = pow(10, -23.0 / 20)
        let s = sine(1000, amp: amp, seconds: 20)
        let a = run(s, s)
        XCTAssertEqual(a.loudness.integrated, -23, accuracy: 0.1)
        XCTAssertEqual(a.loudness.momentary, -23, accuracy: 0.1)
        XCTAssertEqual(a.loudness.shortTerm, -23, accuracy: 0.1)
    }

    /// EBU Tech 3341 caso 2: −33 dBFS → −33.0 LUFS.
    func testEBU3341Case2() {
        let amp = pow(10, -33.0 / 20)
        let s = sine(1000, amp: amp, seconds: 20)
        XCTAssertEqual(run(s, s).loudness.integrated, -33, accuracy: 0.1)
    }

    /// Gating: 10 s a −36, 60 s a −23, 10 s a −36 → −23 LUFS (EBU 3341 caso 3, simplificado).
    func testGating() {
        let lo = sine(1000, amp: pow(10, -36.0 / 20), seconds: 10)
        let hi = sine(1000, amp: pow(10, -23.0 / 20), seconds: 60)
        let s = lo + hi + lo
        XCTAssertEqual(run(s, s).loudness.integrated, -23, accuracy: 0.1)
    }

    /// EBU Tech 3342 caso 1: alternância 20 s a −20 / 20 s a −30 dBFS → LRA 10 LU (±1).
    func testLRA() {
        let a = sine(1000, amp: pow(10, -20.0 / 20), seconds: 20)
        let b = sine(1000, amp: pow(10, -30.0 / 20), seconds: 20)
        let s = a + b
        XCTAssertEqual(run(s, s).loudness.loudnessRange, 10, accuracy: 1)
    }

    /// True peak: seno em fs/4 com fase 45° — amostras em 0.707, pico real 1.0 (≈ 0 dBTP).
    func testTruePeakDetectsInterSamplePeak() {
        let s = sine(12_000, amp: 1.0, seconds: 1, phase: .pi / 4)
        let a = run(s, s)
        let sp = a.snapshot().samplePeakDBFS.max()!
        let tp = a.snapshot().maxTruePeakDBTP
        XCTAssertEqual(sp, -3.01, accuracy: 0.05)
        XCTAssertEqual(tp, 0, accuracy: 0.6)
        XCTAssertGreaterThan(tp - sp, 2.4)
    }

    func testTruePeakLowFrequencyMatchesSamplePeak() {
        let s = sine(997, amp: 0.5, seconds: 1)
        let tp = run(s, s).snapshot().maxTruePeakDBTP
        XCTAssertEqual(tp, -6.02, accuracy: 0.1)
    }

    func testCorrelationAndPhase() {
        let s = sine(440, amp: 0.3, seconds: 3)
        XCTAssertEqual(run(s, s).snapshot().averageCorrelation, 1, accuracy: 0.01)
        let inv = s.map { -$0 }
        let a = run(s, inv)
        XCTAssertEqual(a.snapshot().averageCorrelation, -1, accuracy: 0.01)
        XCTAssertTrue(a.drainAlerts().contains { $0.kind == .phase })
    }

    func testBalance() {
        let s = sine(440, amp: 0.3, seconds: 3)
        let r = s.map { $0 * Float(pow(10, -6.0 / 20)) }
        XCTAssertEqual(run(s, r).snapshot().averageBalanceDB, 6, accuracy: 0.1)
    }

    func testSilenceAlert() {
        let s = sine(440, amp: 0.3, seconds: 2) + [Float](repeating: 0, count: Int(4 * fs))
        let a = run(s, s)
        XCTAssertTrue(a.drainAlerts().contains { $0.kind == .silence })
    }

    func testClippingDetection() {
        let s = sine(100, amp: 2.0, seconds: 1).map { max(-1, min(1, $0)) }
        let a = run(s, s)
        XCTAssertGreaterThan(a.snapshot().clipEvents, 50)
    }

    func testNoiseFloorEstimate() {
        // voz simulada (tons em rajadas) sobre ruído branco a −60 dBFS RMS
        var rng = SystemRandomNumberGenerator()
        let n = Int(20 * fs)
        let noiseAmp = pow(10, -60.0 / 20) * sqrt(3.0) // uniforme: RMS = A/√3
        var s = (0..<n).map { _ in Float(Double.random(in: -noiseAmp...noiseAmp, using: &rng)) }
        for i in 0..<n where (i / Int(fs / 2)) % 2 == 0 {
            s[i] += Float(0.2 * sin(2 * .pi * 300 * Double(i) / fs))
        }
        let nf = run(s, s).snapshot().noiseFloorDBFS!
        XCTAssertEqual(nf, -60, accuracy: 1.5)
    }

    func testSpectrumBandsAndHum() {
        // seno 1 kHz a 0 dBFS deve ler ~0 dB na banda de 1 kHz
        let sp = SpectrumAnalyzer(sampleRate: fs)
        let s = sine(1000, amp: 1, seconds: 8192 / fs)
        let snap = sp.analyze(left: s, right: s, hopSeconds: 0.1)
        let idx = thirdOctaveCenters.firstIndex(of: 1000)!
        XCTAssertEqual(snap.rtaMid[idx], 0, accuracy: 0.5)

        // live com pausas: zumbido de 60 Hz contínuo, programa em 2 de cada 3 quadros
        XCTAssertEqual(humScenario(hum: true, pauses: true), 60)
        // nota de baixo de 55–65 Hz sem pausas não pode virar "zumbido"
        XCTAssertNil(humScenario(hum: false, pauses: false, bassNote: 58))
    }

    func humScenario(hum: Bool, pauses: Bool, bassNote: Double? = nil) -> Double? {
        let sp = SpectrumAnalyzer(sampleRate: fs)
        var rng = SystemRandomNumberGenerator()
        var snap: SpectrumSnapshot?
        for frame in 0..<90 {
            let program = !pauses || frame % 3 != 0
            let x: [Float] = (0..<8192).map { i in
                let t = Double(i + frame * 8192) / 48_000
                var v = Double.random(in: -0.001...0.001, using: &rng)
                if hum { v += 0.01 * sin(2 * .pi * 60 * t) + 0.005 * sin(2 * .pi * 180 * t) }
                if program {
                    v += 0.2 * sin(2 * .pi * 220 * t) + 0.1 * sin(2 * .pi * 660 * t) + Double.random(in: -0.05...0.05, using: &rng)
                    if let b = bassNote { v += 0.3 * sin(2 * .pi * b * t) }
                }
                return Float(v)
            }
            snap = sp.analyze(left: x, right: x, hopSeconds: 0.17)
        }
        return snap?.hum?.fundamentalHz
    }

    func testReferenceComparisonFindsLouderBass() {
        func mix(bassGain: Double) -> SpectrumSnapshot {
            let sp = SpectrumAnalyzer(sampleRate: fs)
            var rng = SystemRandomNumberGenerator()
            var snap: SpectrumSnapshot!
            for frame in 0..<40 {
                let x: [Float] = (0..<8192).map { i in
                    let t = Double(i + frame * 8192) / 48_000
                    var v = bassGain * 0.2 * sin(2 * .pi * 82 * t)               // baixo
                    for h in 1...12 { v += 0.05 / Double(h) * sin(2 * .pi * 200 * Double(h) * t) } // voz
                    v += Double.random(in: -0.01...0.01, using: &rng)            // pratos/ar
                    return Float(v)
                }
                snap = sp.analyze(left: x, right: x, hopSeconds: 0.17)
            }
            return snap
        }
        let goodSpec = mix(bassGain: 1)
        let meter = run(sine(1000, amp: 0.1, seconds: 1), nil).snapshot()
        let ref = MixReference(name: "boa", kind: .music, meter: meter, spectrum: goodSpec)
        let deltas = ref.compare(mix(bassGain: 2))
        let grave = deltas.first { $0.region == "Grave" }!.deltaDB
        let medio = deltas.first { $0.region == "Médio" }!.deltaDB
        XCTAssertEqual(grave, 6, accuracy: 1)
        XCTAssertEqual(medio, 0, accuracy: 1)
    }

    func testBandwidthDetectsLowpass() {
        // ruído branco filtrado com passa-baixas de ~8 kHz (média móvel em cascata não; use FFT trick):
        // gera soma de senos até 8 kHz
        let sp = SpectrumAnalyzer(sampleRate: fs)
        var rng = SystemRandomNumberGenerator()
        let freqs = stride(from: 50.0, to: 8000, by: 37.0).map { $0 }
        let phases = freqs.map { _ in Double.random(in: 0..<(2 * .pi), using: &rng) }
        var snap: SpectrumSnapshot!
        for blk in 0..<8 {
            let x: [Float] = (0..<8192).map { i in
                let t = Double(i + blk * 8192) / 48_000
                var v = 0.0
                for (k, f) in freqs.enumerated() { v += sin(2 * .pi * f * t + phases[k]) }
                return Float(v * 0.005)
            }
            snap = sp.analyze(left: x, right: x, hopSeconds: 0.17)
        }
        XCTAssertLessThan(snap.effectiveBandwidthHz, 9_500)
        XCTAssertGreaterThan(snap.effectiveBandwidthHz, 7_000)
    }

    func testWAVRoundTrip() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("aqc-test.wav")
        let s = sine(440, amp: 1.2, seconds: 0.1)
        try WAV.writeFloat32(url: url, sampleRate: fs, channels: [s, s])
        let back = try WAV.read(url: url)
        XCTAssertEqual(back.sampleRate, fs)
        XCTAssertEqual(back.channels.count, 2)
        XCTAssertEqual(back.channels[1][100], s[100])
    }

    func testDiagnosticsAndReport() {
        // áudio baixo (−30 LUFS) → achado de loudness abaixo do alvo
        let s = sine(1000, amp: pow(10, -30.0 / 20), seconds: 15)
        let a = run(s, s)
        let f = Diagnostics.evaluate(meter: a.snapshot(), spectrum: nil, target: .youtube, kind: .music)
        XCTAssertTrue(f.contains { $0.category == "Loudness" && $0.title.contains("abaixo") })
        let live = Diagnostics.evaluate(meter: a.snapshot(), spectrum: nil, target: .youtube, kind: .music, live: true)
        let sum = Diagnostics.operatorSummary(live)
        XCTAssertEqual(sum.status, .warning)
        XCTAssertTrue(sum.steps.first?.problem.contains("BAIXO") ?? false)
        XCTAssertTrue(sum.steps.first?.text.contains("MASTER") ?? false)
        let rep = AnalysisReport(reason: "teste", source: "unit", kind: .music, target: .youtube,
                                 meter: a.snapshot(), spectrum: nil, history: a.history, alerts: [], findings: f)
        let json = rep.json()
        XCTAssertTrue(json.contains("integratedLUFS"))
        XCTAssertLessThanOrEqual(rep.last30s.count, 32)
    }

    func testStemLevelsAndReference() {
        func stems(bass: Float) -> [StemKind: (left: [Float], right: [Float]?)] {
            let fs = 44_100.0, n = Int(fs * 15)
            var v = [Float](repeating: 0, count: n), b = v, o = v
            for i in 0..<n {
                let t = Double(i) / fs
                v[i] = Float(0.2 * sin(2 * .pi * 440 * t) + 0.1 * sin(2 * .pi * 880 * t))
                b[i] = bass * Float(0.25 * sin(2 * .pi * 82.4 * t))
                o[i] = Float(0.08 * sin(2 * .pi * 330 * t))
            }
            return [.vocals: (v, v), .bass: (b, b), .other: (o, o)]
        }
        let good = StemAnalyzer.analyze(stems: stems(bass: 1), sampleRate: 44_100)
        let loud = StemAnalyzer.analyze(stems: stems(bass: 2), sampleRate: 44_100)
        XCTAssertEqual(loud.stem(.bass)!.loudnessLUFS - good.stem(.bass)!.loudnessLUFS, 6.02, accuracy: 0.1)
        var ref = MixReference(name: "boa", kind: .music, meter: AudioAnalyzer(sampleRate: 44_100, channelCount: 2).snapshot(),
                               spectrum: SpectrumAnalyzer(sampleRate: 44_100).analyze(left: [Float](repeating: 0, count: 8192),
                                                                                       right: [Float](repeating: 0, count: 8192), hopSeconds: 0.1))
        ref.stemsRelativeLU = good.relativeLevels
        let f = Diagnostics.stemFindings(loud, kind: .music, reference: ref)
        XCTAssertEqual(f.count, 1)
        XCTAssertTrue(f.first?.operatorTitle?.hasPrefix("Baixo") ?? false)
    }
}
#endif
