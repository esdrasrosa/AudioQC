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
         audioqc x32 <ip|procurar>   (lê a mesa X32/M32 pela rede, só leitura)
         audioqc painel <arquivo.wav> [--x32-sim]  (demonstração do painel no celular)
         audioqc <arquivo.wav> [--target youtube|spotify|apple|podcast|live|ebu|atsc]
                 [--kind music|speech|mixed] [--operador] [--setup "voz, violão, baixo…"]
                 [--salvar-ref ref.json] [--ref ref.json]
                 [--mesa x32|ui24r|analogica3] [--stems | --stems-dir pasta] [--json] [--prompt] [--ai] [--model ID]

      --operador     resumo em linguagem simples para quem opera a live (e Claude no mesmo tom)
      --salvar-ref   salva a "impressão digital" deste áudio como referência de som bom
      --ref          compara com uma referência salva (graves/voz/agudos a mais ou a menos)
      --prompt       imprime o texto pronto para colar numa conversa no claude.ai
      --stems        separa voz/bateria/baixo/outros com o Demucs e mede cada um
                     (trecho do meio do arquivo; --stems-seconds N, padrão 60; --python caminho)
      --mesa ID      traduz as dicas de EQ para a sua mesa: x32 | ui24r | analogica3
      --guitarra     como --stems, mas separa também guitarra e piano (modelo de 6 partes, mais lento)
      --canais "voz=1,2 baixo=4 guitarra=7"   DE/PARA: em que canal da mesa está cada instrumento
      --stems-dir D  usa stems já separados (D/vocals.wav, drums.wav, bass.wav, other.wav)

    """.data(using: .utf8)!)
    exit(2)
}

if CommandLine.arguments.dropFirst().first == "selftest" { exit(runSelfTest()) }
if CommandLine.arguments.dropFirst().first == "ajuda" {
    print(HelpContent.markdown, terminator: "")
    exit(0)
}
if CommandLine.arguments.dropFirst().first == "qr", CommandLine.arguments.count > 2 {
    for r in QRCode.rows(CommandLine.arguments[2]) { print(r) }
    exit(0)
}
if CommandLine.arguments.dropFirst().first == "motor" {
    exit(runMotorCommand(Array(CommandLine.arguments.dropFirst())))
}
if CommandLine.arguments.dropFirst().first == "painel" {
    exit(runPainelCommand(Array(CommandLine.arguments.dropFirst())))
}
if let c = CommandLine.arguments.dropFirst().first, c == "x32" || c == "x32-sim" {
    exit(runX32Command(Array(CommandLine.arguments.dropFirst())))
}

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
var wantStems = false
var sixStems = false
var channelMap = ChannelMap()
var mixer: MixerProfile?
var stemsDir: String?
var stemsSeconds = 60.0
var pythonPath: String?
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
    case "--mesa", "--mixer":
        i += 1
        guard i < args.count, let p = MixerProfile.all.first(where: { $0.id == args[i].lowercased() }) else { usage() }
        mixer = p
    case "--stems": wantStems = true
    case "--guitarra", "--6stems": wantStems = true; sixStems = true
    case "--canais":
        i += 1
        guard i < args.count else { usage() }
        channelMap = ChannelMap.parse(args[i])
    case "--stems-dir":
        i += 1
        guard i < args.count else { usage() }
        stemsDir = args[i]
    case "--stems-seconds":
        i += 1
        guard i < args.count, let v = Double(args[i]), v >= 10 else { usage() }
        stemsSeconds = v
    case "--python":
        i += 1
        guard i < args.count else { usage() }
        pythonPath = args[i]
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
let offline = OfflineAnalyzer(sampleRate: audio.sampleRate, channelCount: chCount)
offline.feed(left: audio.channels[0], right: chCount == 2 ? audio.channels[1] : nil)
let analyzer = offline.analyzer
let specSnap = offline.spectrumSnapshot
let alerts = offline.alerts
let snap = analyzer.snapshot()
var reference: MixReference?
if let refPath {
    do { reference = try MixReference.load(from: URL(fileURLWithPath: refPath)) }
    catch { FileHandle.standardError.write("erro ao ler referência: \(error)\n".data(using: .utf8)!); exit(1) }
}
var stemReport: StemReport?
if let stemsDir {
    do {
        let (st, rate) = try DemucsRunner.loadStems(dir: URL(fileURLWithPath: stemsDir))
        stemReport = StemAnalyzer.analyze(stems: st, sampleRate: rate, model: "stems próprios")
    } catch { FileHandle.standardError.write("erro nos stems: \(error.localizedDescription)\n".data(using: .utf8)!); exit(1) }
} else if wantStems {
    let runner = DemucsRunner(pythonPath: pythonPath, model: sixStems ? "htdemucs_6s" : "htdemucs")
    let total = audio.channels[0].count
    let n = min(total, Int(stemsSeconds * audio.sampleRate))
    let start = (total - n) / 2
    let l = Array(audio.channels[0][start..<start + n])
    let r = chCount == 2 ? Array(audio.channels[1][start..<start + n]) : nil
    FileHandle.standardError.write(String(format: "Separando instrumentos com o Demucs (%.0f s do meio do arquivo)…\n", Double(n) / audio.sampleRate).data(using: .utf8)!)
    let t0 = Date()
    do { stemReport = try runner.analyze(left: l, right: r, sampleRate: audio.sampleRate) }
    catch { FileHandle.standardError.write("\(error.localizedDescription)\n".data(using: .utf8)!); exit(1) }
    FileHandle.standardError.write(String(format: "Demucs levou %.0f s.\n", Date().timeIntervalSince(t0)).data(using: .utf8)!)
}
if let saveRef {
    guard let specSnap else { FileHandle.standardError.write("áudio curto demais para referência\n".data(using: .utf8)!); exit(1) }
    var ref = MixReference(name: (path as NSString).lastPathComponent, kind: kind, meter: snap, spectrum: specSnap)
    ref.stemsRelativeLU = stemReport?.relativeLevels
    do { try ref.save(to: URL(fileURLWithPath: saveRef)); print("Referência salva em \(saveRef)" + (stemReport != nil ? " (com níveis por instrumento)" : "")) }
    catch { FileHandle.standardError.write("erro ao salvar: \(error)\n".data(using: .utf8)!); exit(1) }
}
var findings = Diagnostics.evaluate(meter: snap, spectrum: specSnap, target: target, kind: kind,
                                    live: false, reference: reference)
if let stemReport {
    let linker = channelMap.isEmpty ? nil : ChannelLinker(map: channelMap, mixer: nil)
    findings = (Diagnostics.stemFindings(stemReport, kind: kind, reference: reference, linker: linker) + findings)
        .sorted { $0.severity > $1.severity }
}
var report = AnalysisReport(reason: "Análise de arquivo", source: (path as NSString).lastPathComponent,
                            kind: kind, target: target, meter: snap, spectrum: specSnap,
                            history: analyzer.history, alerts: alerts, findings: findings,
                            audience: operatorMode ? .operador : .tecnico, setup: setup, reference: reference)
report.stems = stemReport
report.mixer = mixer?.name

if wantJSON { print(report.json()); exit(0) }
if wantPrompt { print(PromptBuilder.clipboard(report)); exit(0) }

func printStems() {
    guard let st = stemReport else { return }
    print(String(format: "\nINSTRUMENTOS (%@, %.0f s) — em relação à mix:", st.model, st.seconds))
    for m in st.stems {
        let v = m.relativeToMixLU
        let bar = v.isFinite ? String(repeating: "█", count: max(0, Int((v + 20) / 1))) : ""
        let name = m.kind.shortLabel.padding(toLength: 8, withPad: " ", startingAt: 0)
        guard m.loudnessLUFS.isFinite else { print("  " + name + "   não toca neste trecho"); continue }
        print("  " + name + String(format: "%6.1f LU  (%5.1f LUFS, ativo %3.0f%%) ", v, m.loudnessLUFS, m.activity * 100) + bar)
    }
    if let vta = st.vocalToAccompanimentLU { print(String(format: "  Voz − acompanhamento: %+.1f LU", vta)) }
}

if operatorMode {
    printStems()
    let sum = Diagnostics.operatorSummary(findings)
    let light = ["ok": "🟢", "info": "🟢", "warning": "🟡", "critical": "🔴"][sum.status.rawValue] ?? ""
    print("\n\(light) \(sum.headline)\n")
    for (n, st) in sum.steps.enumerated() {
        print("\(n + 1). \(st.problem)")
        print("   → \(st.text)")
        if let eq = st.eq { print("   🎛  \((mixer ?? .generic).instruction(eq))") }
        if let dyn = st.dyn { print("   🎚  \((mixer ?? .generic).instruction(dyn))") }
        if let c = st.check { print("   ✓ Deu certo quando: \(c)") }
        print("")
    }
    if !sum.fine.isEmpty { print("Não mexa: " + sum.fine.joined(separator: " · ")) }
    if !wantAI { exit(0) }
}

if !operatorMode {
printTechnical()
printStems()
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
