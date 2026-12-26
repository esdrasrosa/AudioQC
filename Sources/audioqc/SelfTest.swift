import Foundation
import AudioQCCore
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

// Autoteste sem XCTest: roda com o Command Line Tools da Apple (sem Xcode).
// Mesmas verificações de Tests/AudioQCCoreTests (EBU Tech 3341/3342, true peak,
// fase, balanço, silêncio, clipping, ruído, espectro).

private var failures = 0
private var passed = 0

private func expect(_ name: String, _ value: Double, _ expected: Double, _ tol: Double) {
    let ok = value.isFinite && abs(value - expected) <= tol
    if ok { passed += 1 } else { failures += 1 }
    let label = name.padding(toLength: 44, withPad: " ", startingAt: 0)
    print("\(ok ? "✅" : "❌") \(label)" + String(format: "%9.3f  (esperado %.3f ± %.2g)", value, expected, tol))
}

private func expectTrue(_ name: String, _ cond: Bool) {
    if cond { passed += 1 } else { failures += 1 }
    print("\(cond ? "✅" : "❌") \(name)")
}

private func sine(_ f: Double, amp: Double, seconds: Double, phase: Double = 0, fs: Double = 48_000) -> [Float] {
    (0..<Int(seconds * fs)).map { Float(amp * sin(2 * .pi * f * Double($0) / fs + phase)) }
}

private func run(_ l: [Float], _ r: [Float]?, fs: Double = 48_000) -> AudioAnalyzer {
    let a = AudioAnalyzer(sampleRate: fs, channelCount: r == nil ? 1 : 2)
    var pos = 0
    while pos < l.count {
        let end = min(l.count, pos + 512)
        a.process(left: Array(l[pos..<end]), right: r.map { Array($0[pos..<end]) })
        pos = end
    }
    return a
}

func runSelfTest() -> Int32 {
    let fs = 48_000.0
    print("AudioQC selftest\n")

    let p = KWeighting.preFilter(sampleRate: fs), r = KWeighting.rlbFilter(sampleRate: fs)
    expect("K-weighting b0 (BS.1770-4)", p.b0, 1.53512485958697, 1e-6)
    expect("K-weighting a1", p.a1, -1.69065929318241, 1e-6)
    expect("RLB a2", r.a2, 0.99007225036621, 1e-6)

    let s23 = sine(1000, amp: pow(10, -23.0 / 20), seconds: 20)
    let a23 = run(s23, s23)
    expect("EBU 3341 #1: −23 dBFS → Integrated", a23.loudness.integrated, -23, 0.1)
    expect("EBU 3341 #1: Momentary", a23.loudness.momentary, -23, 0.1)
    expect("EBU 3341 #1: Short-term", a23.loudness.shortTerm, -23, 0.1)

    let s33 = sine(1000, amp: pow(10, -33.0 / 20), seconds: 20)
    expect("EBU 3341 #2: −33 dBFS → Integrated", run(s33, s33).loudness.integrated, -33, 0.1)

    let lo = sine(1000, amp: pow(10, -36.0 / 20), seconds: 10)
    let hi = sine(1000, amp: pow(10, -23.0 / 20), seconds: 60)
    let g = lo + hi + lo
    expect("Gating (−36/−23/−36) → Integrated", run(g, g).loudness.integrated, -23, 0.1)

    let lraSig = sine(1000, amp: 0.1, seconds: 20) + sine(1000, amp: pow(10, -30.0 / 20), seconds: 20)
    expect("EBU 3342 #1: LRA", run(lraSig, lraSig).loudness.loudnessRange, 10, 1)

    let isp = sine(12_000, amp: 1, seconds: 1, phase: .pi / 4)
    let ai = run(isp, isp).snapshot()
    expect("Inter-sample: sample peak (dBFS)", ai.samplePeakDBFS.max()!, -3.01, 0.05)
    expect("Inter-sample: true peak (dBTP)", ai.maxTruePeakDBTP, 0, 0.6)
    let lf = sine(997, amp: 0.5, seconds: 1)
    expect("True peak 997 Hz a −6 dBFS", run(lf, lf).snapshot().maxTruePeakDBTP, -6.02, 0.1)

    let s = sine(440, amp: 0.3, seconds: 3)
    expect("Correlação L = R", run(s, s).snapshot().averageCorrelation, 1, 0.01)
    let inv = run(s, s.map { -$0 })
    expect("Correlação L = −R", inv.snapshot().averageCorrelation, -1, 0.01)
    expectTrue("Alerta de fase disparado", inv.drainAlerts().contains { $0.kind == .phase })
    expect("Balanço R −6 dB", run(s, s.map { $0 * 0.501187 }).snapshot().averageBalanceDB, 6, 0.1)

    let sil = sine(440, amp: 0.3, seconds: 2) + [Float](repeating: 0, count: Int(4 * fs))
    expectTrue("Alerta de silêncio > 3 s", run(sil, sil).drainAlerts().contains { $0.kind == .silence })
    let clip = sine(100, amp: 2, seconds: 1).map { max(-1, min(1, $0)) }
    expectTrue("Clipping detectado", run(clip, clip).snapshot().clipEvents > 50)

    var rng = SystemRandomNumberGenerator()
    let n = Int(20 * fs), na = pow(10, -60.0 / 20) * sqrt(3.0)
    var nz = (0..<n).map { _ in Float(Double.random(in: -na...na, using: &rng)) }
    for i in 0..<n where (i / Int(fs / 2)) % 2 == 0 { nz[i] += Float(0.2 * sin(2 * .pi * 300 * Double(i) / fs)) }
    expect("Piso de ruído −60 dBFS", run(nz, nz).snapshot().noiseFloorDBFS ?? -999, -60, 1.5)

    let sp = SpectrumAnalyzer(sampleRate: fs)
    let k1 = sine(1000, amp: 1, seconds: 8192 / fs)
    let snap = sp.analyze(left: k1, right: k1, hopSeconds: 0.1)
    expect("RTA: seno 1 kHz 0 dBFS na banda de 1 kHz", snap.rtaMid[thirdOctaveCenters.firstIndex(of: 1000)!], 0, 0.5)

    expectTrue("Zumbido de 60 Hz detectado nas pausas", humScenario(hum: true, pauses: true) == 60)
    expectTrue("Nota de baixo (58 Hz) não vira zumbido", humScenario(hum: false, pauses: false, bassNote: 58) == nil)
    let deltas = referenceScenario()
    expect("Referência: baixo 2× → Grave (dB)", deltas.grave, 6, 1)
    expect("Referência: baixo 2× → Médio (dB)", deltas.medio, 0, 1)

    let sp3 = SpectrumAnalyzer(sampleRate: fs)
    let freqs = stride(from: 50.0, to: 8000, by: 37.0).map { $0 }
    let ph = freqs.map { _ in Double.random(in: 0..<(2 * .pi), using: &rng) }
    var bw = 0.0
    for b in 0..<8 {
        let x: [Float] = (0..<8192).map { i in
            let t = Double(i + b * 8192) / fs
            var v = 0.0
            for (k, f) in freqs.enumerated() { v += sin(2 * .pi * f * t + ph[k]) }
            return Float(v * 0.005)
        }
        bw = sp3.analyze(left: x, right: x, hopSeconds: 0.17).effectiveBandwidthHz
    }
    expect("Corte de banda em 8 kHz (kHz)", bw / 1000, 8.2, 1.2)

    let quiet = sine(1000, amp: pow(10, -30.0 / 20), seconds: 15)
    let qa = run(quiet, quiet)
    let sum = Diagnostics.operatorSummary(Diagnostics.evaluate(meter: qa.snapshot(), spectrum: nil, target: .youtube, kind: .music, live: true))
    expectTrue("Operador: live a −30 LUFS → 'som BAIXO, suba o MASTER'",
               sum.status == .warning && (sum.steps.first?.problem.contains("BAIXO") ?? false) && (sum.steps.first?.text.contains("MASTER") ?? false))

    stemChecks()
    balanceAlertChecks()
    mixerChecks()
    x32Checks()
    dashboardChecks()

    let url = FileManager.default.temporaryDirectory.appendingPathComponent("audioqc-selftest.wav")
    let w = sine(440, amp: 1.2, seconds: 0.1)
    if (try? WAV.writeFloat32(url: url, sampleRate: fs, channels: [w, w])) != nil,
       let back = try? WAV.read(url: url) {
        expectTrue("WAV float32 ida e volta", back.channels.count == 2 && back.channels[1][100] == w[100])
    } else {
        expectTrue("WAV float32 ida e volta", false)
    }

    print("\n\(passed) ok, \(failures) falha(s)")
    return failures == 0 ? 0 : 1
}

private func humScenario(hum: Bool, pauses: Bool, bassNote: Double? = nil) -> Double? {
    let sp = SpectrumAnalyzer(sampleRate: 48_000)
    var rng = SystemRandomNumberGenerator()
    var snap: SpectrumSnapshot?
    for frame in 0..<90 {
        let program = !pauses || frame % 3 != 0
        var x = [Float](repeating: 0, count: 8192)
        for i in 0..<8192 {
            let t = Double(i + frame * 8192) / 48_000
            var v: Double = Double.random(in: -0.001...0.001, using: &rng)
            if hum {
                v += 0.01 * sin(2 * Double.pi * 60 * t)
                v += 0.005 * sin(2 * Double.pi * 180 * t)
            }
            if program {
                v += 0.2 * sin(2 * Double.pi * 220 * t)
                v += 0.1 * sin(2 * Double.pi * 660 * t)
                v += Double.random(in: -0.05...0.05, using: &rng)
                if let b = bassNote { v += 0.3 * sin(2 * Double.pi * b * t) }
            }
            x[i] = Float(v)
        }
        snap = sp.analyze(left: x, right: x, hopSeconds: 0.17)
    }
    return snap?.hum?.fundamentalHz
}

private func referenceScenario() -> (grave: Double, medio: Double) {
    func mix(_ bassGain: Double) -> SpectrumSnapshot {
        let sp = SpectrumAnalyzer(sampleRate: 48_000)
        var rng = SystemRandomNumberGenerator()
        var snap: SpectrumSnapshot!
        for frame in 0..<40 {
            var x = [Float](repeating: 0, count: 8192)
            for i in 0..<8192 {
                let t = Double(i + frame * 8192) / 48_000
                var v: Double = bassGain * 0.2 * sin(2 * Double.pi * 82 * t)
                for h in 1...12 {
                    let hh = Double(h)
                    v += 0.05 / hh * sin(2 * Double.pi * 200 * hh * t)
                }
                v += Double.random(in: -0.01...0.01, using: &rng)
                x[i] = Float(v)
            }
            snap = sp.analyze(left: x, right: x, hopSeconds: 0.17)
        }
        return snap
    }
    let meter = run(sine(1000, amp: 0.1, seconds: 1), nil).snapshot()
    let ref = MixReference(name: "boa", kind: .music, meter: meter, spectrum: mix(1))
    let d = ref.compare(mix(2))
    return (d.first { $0.region == "Grave" }?.deltaDB ?? .nan, d.first { $0.region == "Médio" }?.deltaDB ?? .nan)
}

/// Instrumentos sintéticos (sem Demucs): confere a medição por instrumento e a comparação com a referência.
func syntheticStems(vocal: Double = 1, bass: Double = 1, seconds: Double = 20, fs: Double = 44_100) -> [StemKind: (left: [Float], right: [Float]?)] {
    let n = Int(seconds * fs)
    var v = [Float](repeating: 0, count: n), d = v, b = v, o = v
    var seed: UInt32 = 12345
    func rnd() -> Float { seed = seed &* 1_664_525 &+ 1_013_904_223; return Float(seed >> 8) / Float(1 << 24) * 2 - 1 }
    for i in 0..<n {
        let t = Double(i) / fs
        // voz: harmônicos de 220 Hz com vibrato e frases (3 s cantando, 1 s pausa)
        let sing = t.truncatingRemainder(dividingBy: 4) < 3 ? 1.0 : 0.0
        var x = 0.0
        for h in 1...12 { x += sin(2 * .pi * 220 * Double(h) * t + 0.3 * sin(2 * .pi * 5 * t)) / Double(h) }
        v[i] = Float(0.22 * vocal * sing * x)
        // bateria: ruído com decaimento a cada 0,5 s
        let ph = t.truncatingRemainder(dividingBy: 0.5)
        d[i] = Float(0.5 * exp(-ph * 25)) * rnd()
        // baixo: 82 Hz
        b[i] = Float(0.25 * bass * sin(2 * .pi * 82.4 * t))
        // outros: acorde
        o[i] = Float(0.06 * (sin(2 * .pi * 330 * t) + sin(2 * .pi * 415 * t) + sin(2 * .pi * 494 * t)))
    }
    return [.vocals: (v, v), .drums: (d, d), .bass: (b, b), .other: (o, o)]
}

private func stemChecks() {
    let fs = 44_100.0
    let a = StemAnalyzer.analyze(stems: syntheticStems(), sampleRate: fs)
    let b = StemAnalyzer.analyze(stems: syntheticStems(bass: 2), sampleRate: fs)
    let la = a.stem(.bass)?.loudnessLUFS ?? .nan, lb = b.stem(.bass)?.loudnessLUFS ?? .nan
    expect("Instrumentos: baixo ×2 mede +6 dB (LU)", lb - la, 6.02, 0.15)
    expect("Instrumentos: voz igual nos dois (LU)",
           (b.stem(.vocals)?.loudnessLUFS ?? .nan) - (a.stem(.vocals)?.loudnessLUFS ?? .nan), 0, 0.05)
    expectTrue("Instrumentos: voz ativa ~75% do tempo", abs((a.stem(.vocals)?.activity ?? 0) - 0.75) < 0.12)

    // referência com os níveis da mix boa → mix com baixo +6 dB
    var ref = MixReference(name: "boa", kind: .music, meter: AudioAnalyzer(sampleRate: fs, channelCount: 2).snapshot(),
                           spectrum: SpectrumAnalyzer(sampleRate: fs).analyze(left: [Float](repeating: 0, count: 8192),
                                                                               right: [Float](repeating: 0, count: 8192), hopSeconds: 0.1))
    ref.stemsRelativeLU = a.relativeLevels
    let fb = Diagnostics.stemFindings(b, kind: .music, reference: ref)
    expectTrue("Instrumentos: aponta 'Baixo mais alto que na referência'",
               fb.contains { ($0.operatorTitle ?? "").hasPrefix("Baixo") && ($0.operatorTitle ?? "").contains("mais alto") })
    expectTrue("Instrumentos: não acusa voz/bateria na mix boa",
               Diagnostics.stemFindings(a, kind: .music, reference: ref).isEmpty)

    let buried = StemAnalyzer.analyze(stems: syntheticStems(vocal: 0.2), sampleRate: fs)
    expectTrue("Instrumentos: voz −14 dB → 'voz enterrada'",
               Diagnostics.stemFindings(buried, kind: .music).contains { ($0.operatorTitle ?? "").contains("enterrada") })
    print(String(format: "   (mix boa: voz %+.1f, bateria %+.1f, baixo %+.1f, outros %+.1f LU da mix; voz−acomp. %+.1f LU)",
                 a.stem(.vocals)?.relativeToMixLU ?? .nan, a.stem(.drums)?.relativeToMixLU ?? .nan,
                 a.stem(.bass)?.relativeToMixLU ?? .nan, a.stem(.other)?.relativeToMixLU ?? .nan,
                 a.vocalToAccompanimentLU ?? .nan))
}

private func mixerChecks() {
    let mud = EQHint(.peak, 280, gain: -3, q: 1.4, channel: "violão")
    expectTrue("Mesa X32: 280 Hz cai na banda Low Mid (2)", MixerProfile.x32.setting(mud).what.hasPrefix("Low Mid (2): Freq ~280 Hz, Gain −3 dB"))
    expectTrue("Mesa Ui24R: 280 Hz cai no ponto 2 (vermelho)", MixerProfile.ui24.setting(mud).what.hasPrefix("Ponto 2 (vermelho)"))
    expectTrue("Mesa analógica: 280 Hz → MID ou LOW com aviso de aproximação",
               MixerProfile.analog3.setting(mud).what.contains("o MID é o mais próximo"))
    let hpf = MixerProfile.x32.setting(EQHint(.highPass, 90, channel: "voz"))
    expectTrue("Mesa X32: HPF → Lo Cut na aba eq", hpf.what.contains("90 Hz") && hpf.howTo.contains("Lo Cut"))
    expectTrue("Mesa Ui24R: de-esser existe", MixerProfile.ui24.setting(DynHint(.deEsser, channel: "voz")).howTo.contains("DE-ESSER"))
    let comp = MixerProfile.x32.setting(DynHint(.compressor, channel: "voz", threshold: -18, ratio: 3, attack: 10, release: 100))
    expectTrue("Mesa X32: compressor com valores e aba dyn",
               comp.what.contains("razão 3:1") && comp.what.contains("−18 dB") && comp.howTo.contains("'dyn'"))
}

private func x32Checks() {
    // OSC ida e volta
    let m = OSCMessage("/ch/01/eq/2/f", [.float(0.5), .int(3), .string("abc"), .blob(Data([1, 2, 3]))])
    expectTrue("OSC: codifica e decodifica", OSCMessage.decode(m.encoded()) == m)
    expectTrue("X32: cliente recusa mensagem que altera a mesa", !X32Client.isReadOnly(OSCMessage("/ch/01/mix/fader", [.float(0.8)])))
    expect("X32: Lo Cut normalizado → Hz", X32.logf(X32.normLog(101, 20, 400), 20, 400), 101, 0.01)
    expectTrue("X32: nome 'PASTOR' = voz, 'AC GTR' = violão, 'BX' = baixo, 'OH L' = bateria",
               ChannelRole.detect("PASTOR") == .voice && ChannelRole.detect("AC GTR") == .acoustic
               && ChannelRole.detect("BX") == .bass && ChannelRole.detect("OH L") == .drums)

    // leitura completa contra a X32 simulada
    let port = UInt16(20000 + Int.random(in: 0..<20000))
    let sim = X32Simulator(port: port)
    guard sim.start() else { expectTrue("X32 simulada abriu a porta", false); return }
    defer { sim.stop() }
    let client = X32Client(host: "127.0.0.1", port: port)
    client.start()
    let deadline = Date().addingTimeInterval(4)
    while Date() < deadline && (client.state.parametersRead < X32.allQueries.count - 2 || client.state.lastMeterUpdate == nil) {
        Thread.sleep(forTimeInterval: 0.1)
    }
    let st = client.state
    client.stop()
    expectTrue("X32 simulada: leu todos os parâmetros (\(st.parametersRead))", st.parametersRead >= X32.allQueries.count - 2)
    expectTrue("X32 simulada: nomes e Lo Cut", st.channels[0].name == "PASTOR" && !st.channels[0].hpOn && Int(st.channels[1].hpfHz.rounded()) == 110)
    expect("X32 simulada: EQ do violão (Low Mid, dB)", st.channels[2].bands[1].gainDB, -3, 0.01)
    expect("X32 simulada: medidor do baixo (dBFS)", st.channels[3].meterDB, -0.2, 0.05)
    expect("X32 simulada: redução do compressor do BV (dB)", st.channels[1].compGRDB, 15, 0.1)
    let f = Diagnostics.mixerFindings(st, kind: .mixed)
    expectTrue("X32 simulada: acha baixo saturando, BV comprimido, pastor sem Lo Cut e master sem limitador",
               f.contains { $0.title.contains("'BAIXO' saturando") } && f.contains { $0.title.contains("'BV 1' com compressão") }
               && f.contains { $0.title.contains("'PASTOR' sem Lo Cut") } && f.contains { $0.title.contains("MAIN LR") })
    expectTrue("X32 simulada: dica 'voz' encontra o canal do pastor e do BV", st.channels(for: "voz").map(\.number) == [1, 2])
    expectTrue("X32 simulada: sabe qual canal está com SEL", (1...6).contains(st.selectedChannel ?? 0))
    let pastorTips = ChannelAdvisor.tips(st.channels[0]).map(\.title)
    let bvTips = ChannelAdvisor.tips(st.channels[1]).map(\.title)
    let violaoTips = ChannelAdvisor.tips(st.channels[2]).map(\.title)
    expectTrue("Canal PASTOR: sugere ligar o Lo Cut; não sugere compressor (já ligado)",
               pastorTips.contains { $0.hasPrefix("Ligue o Lo Cut") } && !pastorTips.contains { $0.hasPrefix("Ligue o compressor") })
    expectTrue("Canal BV 1: acusa compressão pesada e não pede Lo Cut (já em 110 Hz)",
               bvTips.contains("Compressão pesada") && !bvTips.contains { $0.contains("Lo Cut") })
    expectTrue("Canal VIOLAO: EQ já mexido → não repete a dica de corte de 250 Hz", !violaoTips.contains("Violão embolado?"))
    expectTrue("Canal BAIXO: ganho alto demais", ChannelAdvisor.tips(st.channels[3]).first?.title == "Ganho alto demais")
    // DE/PARA
    var map = ChannelMap.parse("voz=1 baixo=4 guitarra=7,8 teclado=-")
    expectTrue("DE/PARA: lê 'voz=1 baixo=4 guitarra=7,8 teclado=-'",
               map.manual["voice"] == [1] && map.manual["bass"] == [4] && map.manual["guitar"] == [7, 8] && map.manual["keys"] == [])
    expectTrue("DE/PARA: escolha manual vence o nome (BV 1 deixa de ser voz)",
               map.role(ofChannel: 2, name: "BV 1") == nil && map.role(ofChannel: 7, name: "XYZ") == .guitar)
    var st2 = st
    st2.channelMap = ChannelMap()
    st2.channelMap.assign(channel: 6, to: .guitar, in: st2)        // TECLADO passa a ser guitarra
    expectTrue("DE/PARA: canal reatribuído pela tela (TECLADO → guitarra, sai do teclado)",
               st2.role(of: st2.channels[5]) == .guitar && !st2.channelMap.channels(for: .keys, in: st2).contains(6)
               && st2.channelMap.channels(for: .guitar, in: st2) == [6])
    let linker = ChannelLinker(map: ChannelMap(), mixer: st)
    let phrase = linker.faderPhrase(for: .bass, separatedGuitarPiano: false) ?? ""
    expectTrue("DE/PARA: dica do baixo cita o canal e o fader da mesa", phrase.contains("Canal 4 'BAIXO'") && phrase.contains("fader hoje"))
    let bassUp = StemAnalyzer.analyze(stems: syntheticStems(bass: 2), sampleRate: 44_100)
    var refMap = MixReference(name: "boa", kind: .music, meter: AudioAnalyzer(sampleRate: 44_100, channelCount: 2).snapshot(),
                              spectrum: SpectrumAnalyzer(sampleRate: 44_100).analyze(left: [Float](repeating: 0, count: 8192),
                                                                                       right: [Float](repeating: 0, count: 8192), hopSeconds: 0.1))
    refMap.stemsRelativeLU = StemAnalyzer.analyze(stems: syntheticStems(), sampleRate: 44_100).relativeLevels
    let linked = Diagnostics.stemFindings(bassUp, kind: .music, reference: refMap, linker: linker)
    expectTrue("DE/PARA: 'Baixo 6 dB acima' → 'Abaixe o fader do Canal 4 'BAIXO''",
               linked.contains { ($0.operatorAction ?? "").hasPrefix("Abaixe o fader do Canal 4 'BAIXO'") })
    let aux7 = st.auxIns[6]
    expectTrue("Aux In: leu 'PC PLAYBACK' no Aux In 7 (número 39) como playback",
               aux7.name == "PC PLAYBACK" && aux7.number == 39 && st.role(of: aux7) == .playback && aux7.label == "Aux In 7 'PC PLAYBACK'")
    expect("Aux In: medidor do Aux In 7 (dBFS)", aux7.meterDB, -2.0, 0.05)
    let auxTips = ChannelAdvisor.tips(aux7, in: st).map(\.title)
    expectTrue("Aux In: avisa playback alto e não pede Lo Cut/compressor que ele não tem",
               auxTips.contains("Playback/computador alto demais") && !auxTips.contains { $0.contains("Lo Cut") || $0.contains("compressor") })
    expectTrue("Aux In: resumo sem compressor/gate", !ChannelAdvisor.details(aux7).contains { $0.hasPrefix("Compressor") || $0.hasPrefix("Gate") })
    expectTrue("DE/PARA: 'playback=39' liga o Aux In 7", ChannelMap.parse("playback=39").channels(for: .playback, in: st) == [39])
    let issues = DashboardStatus.issues(st, mixer: .x32)
    expectTrue("Painel 'Problemas': inclui o Aux In do playback", issues.contains { $0.channel == "Aux In 7 'PC PLAYBACK'" })
    expectTrue("Painel 'Problemas': baixo crítico primeiro, BV comprimido e master sem limitador",
               issues.first?.channel == "Canal 4 'BAIXO'" && issues.first?.severity == "critical"
               && issues.contains { $0.channel == "Canal 2 'BV 1'" } && issues.contains { $0.channel == "MAIN LR" }
               && !issues.contains { $0.severity == "info" })
    map = ChannelMap()
    expectTrue("Resumo do canal: EQ, compressor e gate", ChannelAdvisor.details(st.channels[1]).contains { $0.hasPrefix("Compressor: ligado") }
               && ChannelAdvisor.details(st.channels[1]).contains { $0.hasPrefix("Gate:") })
    Thread.sleep(forTimeInterval: 0.2)
    expectTrue("X32 simulada: nenhuma tentativa de alterar a mesa", sim.writeAttempts.isEmpty)
}

private func dashboardChecks() {
    let ok = DashboardServer.route(method: "GET", target: "/?k=abc", key: "abc") { Data() }
    let no = DashboardServer.route(method: "GET", target: "/api/status?k=errado", key: "abc") { Data() }
    let post = DashboardServer.route(method: "POST", target: "/api/status?k=abc", key: "abc") { Data() }
    expectTrue("Painel: página com código, 403 sem código, 405 para POST",
               ok.status.hasPrefix("200") && no.status.hasPrefix("403") && post.status.hasPrefix("405"))
    // servidor de verdade numa porta livre
    let port = UInt16(40000 + Int.random(in: 0..<20000))
    let srv = DashboardServer(port: port, accessKey: "k1")
    guard srv.start() == nil else { expectTrue("Painel: servidor abriu a porta", false); return }
    defer { srv.stop() }
    var st = DashboardStatus.make(running: true, source: "teste", meter: nil, summary: nil, target: .livestream, mixer: .x32, x32: nil)
    st.headline = "Teste <b>sem HTML</b>"
    srv.update(st)
    let body = httpGet(port: port, path: "/api/status?k=k1")
    expectTrue("Painel: servidor responde o status em JSON", body.contains("\"headline\"") && body.contains("Teste <b>sem HTML") && body.hasPrefix("HTTP/1.1 200"))
    // telas completas: RTA, achados, histórico e setas de EQ vão no JSON
    let tone = sine(1000, amp: 0.3, seconds: 12)
    let ta = run(tone, tone)
    let sp = SpectrumAnalyzer(sampleRate: 48_000)
    let (sl, sr) = ta.spectrumInput()
    let snapS = sp.analyze(left: sl, right: sr, hopSeconds: 0.1)
    let fnd = [Finding(severity: .info, category: "Tonalidade", title: "teste", detail: "", suggestion: "",
                       eq: EQHint(.peak, 280, gain: -3, q: 1.4, channel: "voz"))]
    let det = DashboardDetail.make(meter: ta.snapshot(), spectrum: snapS, findings: fnd, reference: nil, stems: nil,
                                   history: ta.history, alerts: [], mixer: .x32, linker: nil)
    expectTrue("Interface web: RTA com 1/3 de oitava, seta 'Low Mid (2)' e histórico",
               det.rta.count == det.bandsHz.count && det.bandsHz.count >= 28 && det.hints.first?.band == "Low Mid (2)"
               && det.hints.first?.kind == "cut" && !det.history.isEmpty && det.zones.count == 4)
    expectTrue("Painel: página põe dados só como texto (sem innerHTML)",
               !DashboardPage.html.contains("innerHTML") && DashboardPage.html.contains("textContent"))
}

/// GET HTTP mínimo por socket (sem URLSession, que no Linux fica em outro módulo).
private func httpGet(port: UInt16, path: String) -> String {
    #if canImport(Glibc)
    let s = socket(AF_INET, Int32(SOCK_STREAM.rawValue), 0)
    #else
    let s = socket(AF_INET, SOCK_STREAM, 0)
    #endif
    guard s >= 0 else { return "" }
    defer { close(s) }
    var tv = timeval(tv_sec: 3, tv_usec: 0)
    setsockopt(s, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
    var a = sockaddr_in()
    a.sin_family = sa_family_t(AF_INET)
    a.sin_port = port.bigEndian
    inet_pton(AF_INET, "127.0.0.1", &a.sin_addr)
    let c = withUnsafePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(s, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }
    guard c == 0 else { return "" }
    let req = Array("GET \(path) HTTP/1.1\r\nHost: 127.0.0.1\r\n\r\n".utf8)
    _ = req.withUnsafeBufferPointer { write(s, $0.baseAddress, $0.count) }
    var out = [UInt8](), buf = [UInt8](repeating: 0, count: 4096)
    while true {
        let n = read(s, &buf, buf.count)
        if n <= 0 { break }
        out += buf[0..<n]
    }
    return String(decoding: out, as: UTF8.self)
}

private func balanceAlertChecks() {
    func alerts(_ gainL: (Double) -> Double, seconds: Double = 20) -> Int {
        let fs = 48_000.0, n = Int(fs * seconds)
        var l = [Float](repeating: 0, count: n), r = l
        for i in 0..<n {
            let t = Double(i) / fs
            let x = 0.2 * sin(2 * .pi * 300 * t)
            l[i] = Float(x * pow(10, gainL(t) / 20)); r[i] = Float(x)
        }
        let a = run(l, r)
        return a.drainAlerts().filter { $0.kind == .channelImbalance }.count
    }
    expectTrue("L/R: estéreo que alterna de lado a cada 2 s não dispara alerta",
               alerts({ t in Int(t / 2) % 2 == 0 ? 5 : -5 }) == 0)
    expectTrue("L/R: esquerdo 5 dB mais alto o tempo todo dispara alerta", alerts({ _ in 5 }) >= 1)
}
