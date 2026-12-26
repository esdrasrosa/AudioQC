#if os(macOS)
import Foundation
import SwiftUI
import AppKit
import CoreAudio
import AudioQCCore
import AudioQCAI

enum SourceSelection: Hashable, Codable {
    case system
    case app(String)                       // groupKey (bundle ID)
    case input(uid: String, firstChannel: Int, stereo: Bool)
}

struct AppSettings: Codable {
    var source: SourceSelection = .system
    var targetName: String = LoudnessTarget.livestream.name
    var kind: ContentKind = .mixed
    var autoAI = true
    var autoAICooldown: Double = 120
    var calibrationDB: Double = 0
    var forceMono = false
    var claude = ClaudeConfig()
    var thresholds = AlertThresholds()
    /// Para quem são as dicas (app e Claude).
    var audience: Audience = .operador
    /// Equipamento e instrumentos/canais da live — o Claude usa para nomear canais.
    var setup: String = ""
    /// Mesa de som (perfil de EQ/dinâmica usado nas dicas).
    var mixerID: String = MixerProfile.generic.id
    /// IP da X32/M32 na rede (leitura pela rede, Fase 1).
    var x32Host: String = ""
    var x32AutoConnect = false
    /// Abre o resumo do canal que estiver com SEL apertado na mesa.
    var x32FollowSelect = true
    /// DE/PARA instrumento ↔ canal da mesa (escolhas manuais; o resto é pelo nome do canal).
    var channelMap = ChannelMap()
    /// Demucs de 6 partes: separa também guitarra e piano (mais lento).
    var demucsSixStems = false
    /// Painel no celular (página na rede local, só leitura).
    var dashboardEnabled = false
    var dashboardPort = 8320
    /// Código de acesso que vai no link/QR (fica salvo para o QR continuar valendo).
    var dashboardKey = DashboardServer.newKey()

    init() {}

    // Decodifica campo a campo: preferências de versões antigas continuam valendo.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = AppSettings()
        source = (try? c.decodeIfPresent(SourceSelection.self, forKey: .source)) ?? d.source
        targetName = (try? c.decodeIfPresent(String.self, forKey: .targetName)) ?? d.targetName
        kind = (try? c.decodeIfPresent(ContentKind.self, forKey: .kind)) ?? d.kind
        autoAI = (try? c.decodeIfPresent(Bool.self, forKey: .autoAI)) ?? d.autoAI
        autoAICooldown = (try? c.decodeIfPresent(Double.self, forKey: .autoAICooldown)) ?? d.autoAICooldown
        calibrationDB = (try? c.decodeIfPresent(Double.self, forKey: .calibrationDB)) ?? d.calibrationDB
        forceMono = (try? c.decodeIfPresent(Bool.self, forKey: .forceMono)) ?? d.forceMono
        claude = (try? c.decodeIfPresent(ClaudeConfig.self, forKey: .claude)) ?? d.claude
        thresholds = (try? c.decodeIfPresent(AlertThresholds.self, forKey: .thresholds)) ?? d.thresholds
        audience = (try? c.decodeIfPresent(Audience.self, forKey: .audience)) ?? d.audience
        setup = (try? c.decodeIfPresent(String.self, forKey: .setup)) ?? d.setup
        mixerID = (try? c.decodeIfPresent(String.self, forKey: .mixerID)) ?? d.mixerID
        x32Host = (try? c.decodeIfPresent(String.self, forKey: .x32Host)) ?? d.x32Host
        x32AutoConnect = (try? c.decodeIfPresent(Bool.self, forKey: .x32AutoConnect)) ?? d.x32AutoConnect
        x32FollowSelect = (try? c.decodeIfPresent(Bool.self, forKey: .x32FollowSelect)) ?? d.x32FollowSelect
        channelMap = (try? c.decodeIfPresent(ChannelMap.self, forKey: .channelMap)) ?? d.channelMap
        demucsSixStems = (try? c.decodeIfPresent(Bool.self, forKey: .demucsSixStems)) ?? d.demucsSixStems
        dashboardEnabled = (try? c.decodeIfPresent(Bool.self, forKey: .dashboardEnabled)) ?? d.dashboardEnabled
        dashboardPort = (try? c.decodeIfPresent(Int.self, forKey: .dashboardPort)) ?? d.dashboardPort
        dashboardKey = (try? c.decodeIfPresent(String.self, forKey: .dashboardKey)) ?? d.dashboardKey
    }
}

struct AIEntry: Identifiable {
    let id = UUID()
    let date = Date()
    let reason: String
    var text: String
    var isError = false
    var pending = false
}

@MainActor
final class AppModel: ObservableObject {
    // Estado publicado para a UI
    @Published var isRunning = false
    @Published var statusText = "Parado"
    @Published var meter: MeterSnapshot?
    @Published var spectrum: SpectrumSnapshot?
    @Published var history: [MetricSample] = []
    @Published var findings: [Finding] = []
    @Published var alerts: [AlertEvent] = []
    @Published var aiLog: [AIEntry] = []
    @Published var aiBusy = false
    @Published var apps: [AppAudioSource] = []
    @Published var inputs: [InputDevice] = []
    @Published var userNote = ""
    @Published var operatorSummary: OperatorSummary?
    @Published var reference: MixReference?
    @Published var lastCopied: Date?
    @Published var referenceBusy = false
    @Published var referenceStatus: String?
    /// Leitura do áudio de referência importado (o que ele tem, o que não copiar).
    @Published var referenceReading: [String] = []
    /// Última análise por instrumento (Demucs) e seus achados.
    @Published var stemReport: StemReport?
    @Published var stemBusy = false
    @Published var stemStatus: String?
    /// Mesa X32 conectada pela rede (somente leitura).
    @Published var x32State: X32State?
    @Published var x32Status: X32Client.Status = .idle
    @Published var x32Searching = false
    @Published var x32Found: [X32Client.Found] = []
    var x32Client: X32Client?
    var x32LastUIUpdate = Date.distantPast
    /// Painel no celular.
    var dashboard: DashboardServer?
    var dashboardTimer: Timer?
    @Published var dashboardURLs: [String] = []
    @Published var dashboardViewers = 0
    @Published var dashboardError: String?
    /// Aba do lado direito da janela grande (a janelinha pode escolher ao abrir).
    @Published var sidePanelTab: Int?
    @Published var settings: AppSettings { didSet { persist(); applyLiveSettings() } }

    var mixer: MixerProfile { MixerProfile.byID(settings.mixerID) }
    var target: LoudnessTarget { LoudnessTarget.all.first { $0.name == settings.targetName } ?? .youtube }

    let engine = CaptureEngine()
    private lazy var tap = ProcessTapCapture(engine: engine)
    private lazy var input = InputDeviceCapture(engine: engine)
    private var spectrumAnalyzer: SpectrumAnalyzer?
    private var timer: Timer?
    private var lastSpectrum = Date.distantPast
    private var lastFindings = Date.distantPast
    private var lastAutoAI = Date.distantPast
    private let claude: ClaudeClient

    init() {
        if let data = UserDefaults.standard.data(forKey: "settings"),
           let s = try? JSONDecoder().decode(AppSettings.self, from: data) {
            settings = s
        } else {
            settings = AppSettings()
        }
        claude = ClaudeClient(apiKeyProvider: {
            KeychainStore.load() ?? ProcessInfo.processInfo.environment["ANTHROPIC_API_KEY"]
        })
        refreshSources()
        reference = try? MixReference.load(from: Self.referenceURL)
        if settings.dashboardEnabled {
            DispatchQueue.main.async { [weak self] in self?.startDashboard() }
        }
        if settings.x32AutoConnect && !settings.x32Host.isEmpty {
            DispatchQueue.main.async { [weak self] in self?.connectX32() }
        }
    }

    static var supportDir: URL {
        let d = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("AudioQC")
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }
    static var referenceURL: URL { supportDir.appendingPathComponent("referencia.json") }

    /// Salva o som atual (precisa de ~30 s de áudio) como "live de referência".
    func saveReference(name: String) -> String {
        guard let m = meter, let s = spectrum, s.ltasSeconds >= 20 else {
            return "Deixe tocar pelo menos 30 segundos de um trecho que está soando bem e tente de novo."
        }
        let ref = MixReference(name: name.isEmpty ? "Referência" : name, kind: settings.kind, meter: m, spectrum: s)
        do {
            try ref.save(to: Self.referenceURL)
            reference = ref
            return "Referência '\(ref.name)' salva (\(Int(s.ltasSeconds)) s de som)."
        } catch {
            return "Erro ao salvar: \(error)"
        }
    }

    func clearReference() {
        try? FileManager.default.removeItem(at: Self.referenceURL)
        reference = nil
        referenceReading = []
        referenceStatus = nil
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(settings) { UserDefaults.standard.set(data, forKey: "settings") }
    }

    private func applyLiveSettings() {
        engine.calibrationGain = Float(pow(10, settings.calibrationDB / 20))
        engine.setThresholds(settings.thresholds)
        claude.config = settings.claude
    }

    func refreshSources() {
        apps = AudioDevices.audioApps()
        inputs = AudioDevices.inputDevices()
    }

    var sourceLabel: String {
        switch settings.source {
        case .system: return "Áudio do sistema"
        case .app(let key): return apps.first { $0.groupKey == key }?.name ?? key
        case .input(let uid, let ch, let st):
            let name = inputs.first { $0.uid == uid }?.name ?? "Entrada"
            return st ? "\(name) (\(ch + 1)-\(ch + 2))" : "\(name) (\(ch + 1))"
        }
    }

    // MARK: - Captura

    func toggle() { isRunning ? stop() : start() }

    func start() {
        stop()
        applyLiveSettings()
        engine.forceMono = settings.forceMono
        do {
            let (rate, chs): (Double, Int)
            switch settings.source {
            case .system:
                (rate, chs) = try tap.start(.systemWide, thresholds: settings.thresholds)
            case .app(let key):
                refreshSources()
                guard let app = apps.first(where: { $0.groupKey == key }) else {
                    throw CAError.message("App não encontrado/sem áudio: \(key)")
                }
                (rate, chs) = try tap.start(.processes(app.processObjectIDs), thresholds: settings.thresholds)
            case .input(let uid, let ch, let stereo):
                guard let dev = inputs.first(where: { $0.uid == uid }) else {
                    throw CAError.message("Dispositivo de entrada não encontrado")
                }
                (rate, chs) = try input.start(device: dev.id, firstChannel: ch, stereo: stereo, thresholds: settings.thresholds)
            }
            spectrumAnalyzer = SpectrumAnalyzer(sampleRate: rate, fftSize: 8192)
            isRunning = true
            statusText = "\(sourceLabel) · \(Int(rate)) Hz · \(engine.channelCount == 2 ? "estéreo" : "mono")"
            _ = chs
            let t = Timer(timeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.tick() }
            }
            t.tolerance = 0.005
            RunLoop.main.add(t, forMode: .common)
            timer = t
        } catch {
            statusText = "Erro: \(error)"
            isRunning = false
        }
    }

    func stop() {
        timer?.invalidate(); timer = nil
        tap.stop(); input.stop()
        engine.teardown()
        isRunning = false
        if !statusText.hasPrefix("Erro") { statusText = "Parado" }
    }

    func resetMeasurement() {
        _ = engine.withAnalyzer { $0.reset() }
        spectrumAnalyzer?.resetLTAS()
        alerts.removeAll()
        findings.removeAll()
        operatorSummary = nil
    }

    // MARK: - Laço de UI (30 Hz)

    private func tick() {
        let now = Date()
        let needSpectrum = now.timeIntervalSince(lastSpectrum) >= 0.1
        let result = engine.withAnalyzer { a -> (MeterSnapshot, [AlertEvent], [MetricSample], ([Float], [Float])?) in
            (a.snapshot(), a.drainAlerts(), a.history, needSpectrum ? a.spectrumInput() : nil)
        }
        guard let result else { return }
        let (snap, newAlerts, hist, specInput) = result
        meter = snap
        history = hist
        if let specInput, let sa = spectrumAnalyzer {
            spectrum = sa.analyze(left: specInput.0, right: specInput.1, hopSeconds: now.timeIntervalSince(lastSpectrum) > 1 ? 0.1 : now.timeIntervalSince(lastSpectrum))
            lastSpectrum = now
        }
        if now.timeIntervalSince(lastFindings) >= 1 {
            findings = Diagnostics.evaluate(meter: snap, spectrum: spectrum, target: target, kind: settings.kind,
                                            live: true, reference: reference)
            // achados por instrumento valem por 10 minutos (depois a mix já pode ter mudado)
            if let st = stemReport, now.timeIntervalSince(st.createdAt) < 600 {
                findings = (Diagnostics.stemFindings(st, kind: settings.kind, reference: reference, linker: channelLinker)
                            + findings).sorted { $0.severity > $1.severity }
            }
            if let x = x32State, x.isConnectedRecently {
                findings = (Diagnostics.mixerFindings(x, kind: settings.kind) + findings).sorted { $0.severity > $1.severity }
            }
            operatorSummary = Diagnostics.operatorSummary(findings)
            lastFindings = now
        }
        if !newAlerts.isEmpty {
            alerts.append(contentsOf: newAlerts)
            if alerts.count > 200 { alerts.removeFirst(alerts.count - 200) }
            if settings.autoAI, let trigger = newAlerts.first(where: { $0.triggersAI }),
               now.timeIntervalSince(lastAutoAI) >= settings.autoAICooldown, !aiBusy {
                lastAutoAI = now
                analyzeNow(reason: "Gatilho automático: \(trigger.kind.rawValue) — \(trigger.message)")
            }
        }
    }

    // MARK: - IA

    func makeReport(reason: String) -> AnalysisReport? {
        guard let snap = meter else { return nil }
        return AnalysisReport(reason: reason, source: sourceLabel, kind: settings.kind, target: target,
                              meter: snap, spectrum: spectrum, history: history,
                              alerts: alerts, findings: findings,
                              userNote: userNote.isEmpty ? nil : userNote,
                              audience: settings.audience, setup: settings.setup, reference: reference)
            .withStems(stemReport)
            .withMixer(settings.mixerID == MixerProfile.generic.id ? nil : mixer.name)
            .withMixerChannels(x32State.flatMap { $0.isConnectedRecently ? $0.reportLines : nil })
    }

    /// Copia o pedido completo (instruções + métricas) para colar numa conversa no claude.ai.
    /// Funciona sem chave de API.
    func copyForClaude() {
        guard let report = makeReport(reason: "Copiado para colar no claude.ai") else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(PromptBuilder.clipboard(report), forType: .string)
        lastCopied = Date()
    }

    func openClaudeWebsite() {
        if let url = URL(string: "https://claude.ai/new") { NSWorkspace.shared.open(url) }
    }

    func analyzeNow(reason: String = "Solicitado pelo usuário (botão Analisar agora)") {
        guard let report = makeReport(reason: reason) else { return }
        var entry = AIEntry(reason: reason, text: "Analisando…")
        entry.pending = true
        aiLog.insert(entry, at: 0)
        let id = entry.id
        aiBusy = true
        claude.config = settings.claude
        let client = claude
        Task {
            var text: String, isError = false
            do { text = try await client.analyze(report) }
            catch { text = "\(error)"; isError = true }
            await MainActor.run {
                if let i = self.aiLog.firstIndex(where: { $0.id == id }) {
                    self.aiLog[i].text = text
                    self.aiLog[i].isError = isError
                    self.aiLog[i].pending = false
                }
                self.aiBusy = false
            }
        }
    }

    func copyReportJSON() {
        guard let report = makeReport(reason: "Exportado") else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(report.json(), forType: .string)
    }

    /// Salva os últimos 30 s (buffer circular na RAM) como WAV float 32.
    func exportRecentAudio() {
        guard let grabbed = engine.withAnalyzer({ a in (a.recentAudio(), a.sampleRate, a.channelCount) }) else { return }
        let (audio, rate, chs) = grabbed
        guard !audio.left.isEmpty else { return }
        let dir = FileManager.default.urls(for: .musicDirectory, in: .userDomainMask)[0].appendingPathComponent("AudioQC")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let f = DateFormatter(); f.dateFormat = "yyyyMMdd-HHmmss"
        let url = dir.appendingPathComponent("AudioQC-\(f.string(from: Date())).wav")
        do {
            try WAV.writeFloat32(url: url, sampleRate: rate, channels: chs == 2 ? [audio.left, audio.right] : [audio.left])
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } catch {
            statusText = "Erro ao salvar WAV: \(error)"
        }
    }
}
#endif
