import Foundation
import AudioQCCore
import AudioQCAI

// audioqc — analisa um arquivo WAV offline com o mesmo motor do app.
//
//   audioqc arquivo.wav [--target youtube|spotify|apple|podcast|live|ebu|atsc]
//                       [--kind music|speech|mixed] [--json] [--prompt] [--ai]
//
// Dica para testar transmissões do YouTube:
//   yt-dlp -x --audio-format wav -o 'yt.%(ext)s' <URL>
//   ffmpeg -i yt.wav -ar 48000 -c:a pcm_f32le yt48.wav   # opcional

func usage() -> Never {
    FileHandle.standardError.write("""
    uso: audioqc selftest            (verifica o motor de medição)
         audioqc <arquivo.wav> [--target youtube|spotify|apple|podcast|live|ebu|atsc]
                 [--kind music|speech|mixed] [--operador] [--setup "voz, violão, baixo…"]
                 [--salvar-ref ref.json] [--ref ref.json]
                 [--json] [--prompt] [--ai] [--model ID]

      --operador     resumo em linguagem simples para quem opera a live (e Claude no mesmo tom)
      --salvar-ref   salva a "impressão digital" deste áudio como referência de som bom
      --ref          compara com uma referência salva (graves/voz/agudos a mais ou a menos)
      --prompt       imprime o texto pronto para colar numa conversa no claude.ai

    """.data(using: .utf8)!)
    exit(2)
}

if CommandLine.arguments.dropFirst().first == "selftest" { exit(runSelfTest()) }

var args = Array(CommandLine.arguments.dropFirst())
guard let path = args.first, !path.hasPrefix("--") else { usage() }
args.removeFirst()

var target = LoudnessTarget.youtube
var kind = ContentKind.mixed
var wantJSON = false, wantPrompt = false, wantAI = false
var model: String?
var operatorMode = false
var setup: String?
var saveRef: String?
var refPath: String?
var i = 0
while i < args.count {
    switch args[i] {
    case "--target":
        i += 1
        guard i < args.count else { usage() }
        target = ["youtube": .youtube, "spotify": .spotify, "apple": .appleMusic, "podcast": .podcast,
                  "live": .livestream, "ebu": .ebuR128, "atsc": .atscA85][args[i]] ?? target
    case "--kind":
        i += 1
        guard i < args.count else { usage() }
        kind = ["music": .music, "speech": .speech, "mixed": .mixed][args[i]] ?? kind
    case "--operador", "--operator": operatorMode = true
    case "--setup":
        i += 1
        guard i < args.count else { usage() }
        setup = args[i]
    case "--salvar-ref", "--save-ref":
        i += 1
        guard i < args.count else { usage() }
        saveRef = args[i]
    case "--ref":
        i += 1
        guard i < args.count else { usage() }
        refPath = args[i]
    case "--json": wantJSON = true
    case "--prompt": wantPrompt = true
    case "--ai": wantAI = true
    case "--model":
        i += 1
        guard i < args.count else { usage() }
        model = args[i]
    default: usage()
    }
    i += 1
}

let audio: WAVAudio
do { audio = try WAV.read(url: URL(fileURLWithPath: path)) }
catch { FileHandle.standardError.write("erro: \(error)\n".data(using: .utf8)!); exit(1) }

let chCount = min(2, audio.channels.count)
let analyzer = AudioAnalyzer(sampleRate: audio.sampleRate, channelCount: chCount)
let spectrum = SpectrumAnalyzer(sampleRate: audio.sampleRate, fftSize: analyzer.spectrumSize)
let left = audio.channels[0]
let right = chCount == 2 ? audio.channels[1] : nil
let chunk = 1024
let hop = Int(audio.sampleRate * 0.1)   // uma FFT a cada 100 ms para o LTAS
var sinceFFT = 0
var specSnap: SpectrumSnapshot?
var alerts: [AlertEvent] = []
var pos = 0
while pos < left.count {
    let end = min(left.count, pos + chunk)
    left[pos..<end].withUnsafeBufferPointer { l in
        if let right {
            right[pos..<end].withUnsafeBufferPointer { r in analyzer.process(left: l, right: r) }
        } else {
            analyzer.process(left: l, right: nil)
        }
    }
    sinceFFT += end - pos
    if sinceFFT >= hop && analyzer.elapsedSeconds * audio.sampleRate >= Double(analyzer.spectrumSize) {
        let (l, r) = analyzer.spectrumInput()
        specSnap = spectrum.analyze(left: l, right: r, hopSeconds: Double(sinceFFT) / audio.sampleRate)
        sinceFFT = 0
    }
    alerts += analyzer.drainAlerts()
    pos = end
}

let snap = analyzer.snapshot()
var reference: MixReference?
if let refPath {
    do { reference = try MixReference.load(from: URL(fileURLWithPath: refPath)) }
    catch { FileHandle.standardError.write("erro ao ler referência: \(error)\n".data(using: .utf8)!); exit(1) }
}
if let saveRef {
    guard let specSnap else { FileHandle.standardError.write("áudio curto demais para referência\n".data(using: .utf8)!); exit(1) }
    let ref = MixReference(name: (path as NSString).lastPathComponent, kind: kind, meter: snap, spectrum: specSnap)
    do { try ref.save(to: URL(fileURLWithPath: saveRef)); print("Referência salva em \(saveRef)") }
    catch { FileHandle.standardError.write("erro ao salvar: \(error)\n".data(using: .utf8)!); exit(1) }
}
let findings = Diagnostics.evaluate(meter: snap, spectrum: specSnap, target: target, kind: kind,
                                    live: false, reference: reference)
let report = AnalysisReport(reason: "Análise de arquivo", source: (path as NSString).lastPathComponent,
                            kind: kind, target: target, meter: snap, spectrum: specSnap,
                            history: analyzer.history, alerts: alerts, findings: findings,
                            audience: operatorMode ? .operador : .tecnico, setup: setup, reference: reference)

if wantJSON { print(report.json()); exit(0) }
if wantPrompt { print(PromptBuilder.clipboard(report)); exit(0) }

if operatorMode {
    let sum = Diagnostics.operatorSummary(findings)
    let light = ["ok": "🟢", "info": "🟢", "warning": "🟡", "critical": "🔴"][sum.status.rawValue] ?? ""
    print("\n\(light) \(sum.headline)\n")
    for (n, st) in sum.steps.enumerated() {
        print("\(n + 1). \(st.problem)")
        print("   → \(st.text)")
        if let c = st.check { print("   ✓ Deu certo quando: \(c)") }
        print("")
    }
    if !sum.fine.isEmpty { print("Não mexa: " + sum.fine.joined(separator: " · ")) }
    if !wantAI { exit(0) }
}

if !operatorMode {
printTechnical()
}

func f(_ x: Double, _ d: Int = 1) -> String { x.isFinite ? String(format: "%.\(d)f", x) : "−∞" }

func printTechnical() {
    print("""
    == AudioQC: \((path as NSString).lastPathComponent) ==
    \(Int(audio.sampleRate)) Hz, \(audio.channels.count) canal(is), \(f(snap.elapsedSeconds)) s — alvo: \(target.name)

    LOUDNESS   Integrated \(f(snap.integratedLUFS)) LUFS   LRA \(f(snap.loudnessRangeLU)) LU
               Max M \(f(snap.maxMomentaryLUFS)) / Max S \(f(snap.maxShortTermLUFS)) LUFS
    PICOS      True Peak \(snap.truePeakDBTP.map { f($0, 2) }.joined(separator: " / ")) dBTP   Sample \(snap.samplePeakDBFS.map { f($0, 2) }.joined(separator: " / ")) dBFS
    DINÂMICA   PLR \(f(snap.plrDB)) dB   Crest \(snap.crestFactorDB.map { f($0) } ?? "—") dB
    RUÍDO      Piso \(snap.noiseFloorDBFS.map { f($0) } ?? "—") dBFS   Faixa sinal/ruído \(snap.signalToNoiseDB.map { f($0) } ?? "—") dB   Clipping \(snap.clipEvents)
    ESTÉREO    Correlação média \(f(snap.averageCorrelation, 2))   Balanço \(f(snap.averageBalanceDB)) dB   S/M \(f(snap.averageSideToMidDB)) dB   Mono \(f(snap.monoCompatibilityDB)) dB
    """)
    if let s = specSnap {
        print("ESPECTRO   Inclinação \(f(s.tonalBalance.tiltDBPerOctave)) dB/oit   Banda efetiva \(f(s.effectiveBandwidthHz / 1000)) kHz" +
              (s.hum.map { "   Zumbido \(Int($0.fundamentalHz)) Hz" } ?? ""))
        print("           " + s.tonalBalance.regions.map { "\($0.name) \(f($0.relativeDB))" }.joined(separator: " · "))
        print("\nRTA (LTAS 1/3 oit, Mid):")
        for (idx, fc) in thirdOctaveCenters.enumerated() where fc < audio.sampleRate / 2 {
            let v = s.ltasMid[idx]
            let bar = String(repeating: "█", count: max(0, Int((v + 80) / 2)))
            print(String(format: "%7.0f Hz %6.1f dB ", fc, v) + bar)
        }
    }
    print("\nDIAGNÓSTICO LOCAL:")
    for x in findings {
        let icon = ["ok": "✅", "info": "ℹ️ ", "warning": "⚠️ ", "critical": "⛔"][x.severity.rawValue] ?? ""
        print("\(icon) [\(x.category)] \(x.title)\n     \(x.detail)\n     → \(x.suggestion)")
    }
}

if wantAI {
    var cfg = ClaudeConfig()
    if let model { cfg.model = model }
    let client = ClaudeClient(config: cfg)
    print("\nCLAUDE (\(cfg.model)):")
    let sem = DispatchSemaphore(value: 0)
    Task {
        do { print(try await client.analyze(report)) }
        catch { print("erro: \(error)") }
        sem.signal()
    }
    sem.wait()
}
