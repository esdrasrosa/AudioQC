import Foundation
import AudioQCCore

/// audioqc painel <arquivo.wav> [--porta 8320] [--mesa x32|ui24r|analogica3] [--x32-sim] [--chave abc]
/// Toca o arquivo em tempo real pelo motor de medição e serve o painel do celular (demonstração/teste).
func runPainelCommand(_ args: [String]) -> Int32 {
    setvbuf(stdout, nil, _IOLBF, 0)   // mostra o link na hora, mesmo redirecionado
    func opt(_ n: String) -> String? { args.firstIndex(of: n).flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil } }
    guard args.count >= 2, !args[1].hasPrefix("--") else {
        print("uso: audioqc painel <arquivo.wav> [--porta 8320] [--mesa x32] [--x32-sim] [--chave codigo]")
        return 2
    }
    let audio: WAVAudio
    do { audio = try WAV.read(url: URL(fileURLWithPath: args[1])) } catch { print("erro: \(error)"); return 1 }
    let port = opt("--porta").flatMap(UInt16.init) ?? 8320
    var mixer = MixerProfile.byID(opt("--mesa"))
    let target = LoudnessTarget.livestream
    let kind = ContentKind.mixed

    // X32 simulada (opcional)
    var x32: X32Client?
    var sim: X32Simulator?
    if args.contains("--x32-sim") {
        let simPort = UInt16(30000 + Int.random(in: 0..<20000))
        let s = X32Simulator(port: simPort)
        guard s.start() else { print("Não consegui ligar a X32 simulada."); return 1 }
        sim = s
        let c = X32Client(host: "127.0.0.1", port: simPort)
        c.start()
        x32 = c
        if mixer.id == MixerProfile.generic.id { mixer = .x32 }
    }

    let server = DashboardServer(port: port, accessKey: opt("--chave") ?? DashboardServer.newKey())
    if let err = server.start() { print(err); return 1 }
    print("Painel no ar. Abra no navegador (mesma rede):")
    print("  http://127.0.0.1:\(port)/?k=\(server.accessKey)")
    for u in server.urls() { print("  \(u)") }
    print("Ctrl+C para sair.\n")

    let chCount = min(2, audio.channels.count)
    let left = audio.channels[0], right = chCount == 2 ? audio.channels[1] : nil
    var round = 0
    var alertLog: [AlertEvent] = []
    // referência opcional para a aba Referência (--ref ref.json)
    let reference = opt("--ref").flatMap { try? MixReference.load(from: URL(fileURLWithPath: $0)) }
    while true {
        // toca o arquivo em tempo real, em loop
        let analyzer = AudioAnalyzer(sampleRate: audio.sampleRate, channelCount: chCount)
        let spec = SpectrumAnalyzer(sampleRate: audio.sampleRate, fftSize: analyzer.spectrumSize)
        var specSnap: SpectrumSnapshot?
        let block = Int(audio.sampleRate / 10)          // 100 ms
        var pos = 0
        var lastPublish = Date.distantPast
        while pos < left.count {
            let end = min(left.count, pos + block)
            left[pos..<end].withUnsafeBufferPointer { l in
                if let right { right[pos..<end].withUnsafeBufferPointer { r in analyzer.process(left: l, right: r) } }
                else { analyzer.process(left: l, right: nil) }
            }
            if analyzer.elapsedSeconds * audio.sampleRate >= Double(analyzer.spectrumSize) {
                let (sl, sr) = analyzer.spectrumInput()
                specSnap = spec.analyze(left: sl, right: sr, hopSeconds: 0.1)
            }
            alertLog += analyzer.drainAlerts()
            if alertLog.count > 50 { alertLog.removeFirst(alertLog.count - 50) }
            pos = end
            if Date().timeIntervalSince(lastPublish) >= 0.5 {
                let snap = analyzer.snapshot()
                let xs = x32?.state
                var findings = Diagnostics.evaluate(meter: snap, spectrum: specSnap, target: target, kind: kind, live: true, reference: reference)
                if let xs, xs.isConnectedRecently {
                    findings = (Diagnostics.mixerFindings(xs, kind: kind) + findings).sorted { $0.severity > $1.severity }
                }
                let summary = Diagnostics.operatorSummary(findings)
                let detail = DashboardDetail.make(meter: snap, spectrum: specSnap, findings: findings, reference: reference,
                                                  stems: nil, history: analyzer.history, alerts: alertLog, mixer: mixer,
                                                  linker: xs.map { ChannelLinker(map: ChannelMap(), mixer: $0) })
                server.update(DashboardStatus.make(running: true, source: "demo: \((args[1] as NSString).lastPathComponent)",
                                                   meter: snap, summary: summary, target: target, mixer: mixer, x32: xs).with(detail: detail))
                lastPublish = Date()
            }
            Thread.sleep(forTimeInterval: 0.1)
        }
        round += 1
        _ = sim
    }
}
