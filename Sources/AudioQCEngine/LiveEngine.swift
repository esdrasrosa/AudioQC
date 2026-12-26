import Foundation
import AudioQCCore
import AudioQCAI

/// Preferências do motor (salvas em JSON).
public struct EngineSettings: Codable, Sendable {
    public var inputID: String?
    public var targetName = LoudnessTarget.livestream.name
    public var kind: ContentKind = .mixed
    public var mixerID = MixerProfile.generic.id
    public var x32Host = ""
    public var x32AutoConnect = false
    public var channelMap = ChannelMap()
    public var dashboardPort = 8320
    public var dashboardKey = DashboardServer.newKey()
    public var demucsSixStems = false
    public var audience: Audience = .operador
    public var setup = ""
    /// Começa a medir assim que o programa abre.
    public var autoStart = true

    public init() {}

    // decodifica campo a campo: preferências de versões antigas continuam valendo
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = EngineSettings()
        func v<T: Decodable>(_ k: CodingKeys, _ def: T) -> T { (try? c.decodeIfPresent(T.self, forKey: k)) ?? def }
        inputID = (try? c.decodeIfPresent(String.self, forKey: .inputID)) ?? nil
        targetName = v(.targetName, d.targetName); kind = v(.kind, d.kind); mixerID = v(.mixerID, d.mixerID)
        x32Host = v(.x32Host, d.x32Host); x32AutoConnect = v(.x32AutoConnect, d.x32AutoConnect)
        channelMap = v(.channelMap, d.channelMap); dashboardPort = v(.dashboardPort, d.dashboardPort)
        dashboardKey = v(.dashboardKey, d.dashboardKey); demucsSixStems = v(.demucsSixStems, d.demucsSixStems)
        audience = v(.audience, d.audience); setup = v(.setup, d.setup); autoStart = v(.autoStart, d.autoStart)
    }
}

/// O AudioQC sem janelas: mede, diagnostica, lê a mesa e serve a interface web (com controles locais).
/// É o que roda no Windows; no Mac o app nativo continua com a própria interface.
public final class LiveEngine: @unchecked Sendable {
    public let dataDir: URL
    public let provider: AudioInputProvider
    public private(set) var settings: EngineSettings
    public let server: DashboardServer

    private let lock = NSLock()
    private var input: AudioInput?
    private var analyzer: AudioAnalyzer?
    private var spectrum: SpectrumAnalyzer?
    private var spec: SpectrumSnapshot?
    private var meter: MeterSnapshot?
    private var findings: [Finding] = []
    private var summary: OperatorSummary?
    private var alerts: [AlertEvent] = []
    private var x32: X32Client?
    private var reference: MixReference?
    private var stems: StemReport?
    private var stemStatus: String?
    private var stemBusy = false
    private var lastFindings = Date.distantPast
    private var statusText = "Parado"
    private var ticking = false

    public var isRunning: Bool { lock.lock(); defer { lock.unlock() }; return input != nil }
    public var target: LoudnessTarget { LoudnessTarget.all.first { $0.name == settings.targetName } ?? .livestream }
    public var mixer: MixerProfile { MixerProfile.byID(settings.mixerID) }

    public init(dataDir: URL, provider: AudioInputProvider) {
        self.dataDir = dataDir
        self.provider = provider
        try? FileManager.default.createDirectory(at: dataDir, withIntermediateDirectories: true)
        let s = (try? Data(contentsOf: dataDir.appendingPathComponent("config.json")))
            .flatMap { try? JSONDecoder().decode(EngineSettings.self, from: $0) } ?? EngineSettings()
        settings = s
        server = DashboardServer(port: UInt16(clamping: s.dashboardPort), accessKey: s.dashboardKey)
        reference = try? MixReference.load(from: referenceURL)
        server.controlHandler = { [weak self] req in self?.handle(req) }
        save()
    }

    /// Pasta padrão das preferências (%APPDATA%\AudioQC no Windows, ~/Library/Application Support/AudioQC no Mac).
    public static var defaultDataDir: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory())
        return base.appendingPathComponent("AudioQC")
    }

    var referenceURL: URL { dataDir.appendingPathComponent("referencia.json") }

    private func save() {
        let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let d = try? enc.encode(settings) { try? d.write(to: dataDir.appendingPathComponent("config.json")) }
    }

    private func update(_ change: (inout EngineSettings) -> Void) {
        lock.lock(); change(&settings); lock.unlock()
        save()
    }

    // MARK: ciclo de vida

    /// Liga a página e (se configurado) a medição e a mesa. Devolve erro do servidor, se houver.
    @discardableResult
    public func boot() -> String? {
        let err = server.start()
        startTicking()
        if settings.autoStart { _ = start() }
        if settings.x32AutoConnect && !settings.x32Host.isEmpty { connectX32(settings.x32Host) }
        return err
    }

    public func shutdown() {
        stop()
        disconnectX32()
        server.stop()
        lock.lock(); ticking = false; lock.unlock()
    }

    /// Link da página no próprio computador (com o código de acesso).
    public var localURL: String { "http://127.0.0.1:\(server.port)/?k=\(server.accessKey)" }

    @discardableResult
    public func start() -> String? {
        stop()
        do {
            let inp = try provider.open(id: settings.inputID)
            let a = AudioAnalyzer(sampleRate: inp.sampleRate, channelCount: inp.channelCount)
            let sp = SpectrumAnalyzer(sampleRate: inp.sampleRate, fftSize: a.spectrumSize)
            lock.lock(); analyzer = a; spectrum = sp; spec = nil; input = inp; alerts = []
            statusText = "\(inp.name) · \(Int(inp.sampleRate)) Hz · \(inp.channelCount == 2 ? "estéreo" : "mono")"
            lock.unlock()
            try inp.start { [weak self] l, r in
                guard let self else { return }
                self.lock.lock(); self.analyzer?.process(left: l, right: r); self.lock.unlock()
            }
            return nil
        } catch {
            lock.lock(); input = nil; statusText = "Não consegui abrir a fonte de áudio: \(error.localizedDescription)"; lock.unlock()
            return error.localizedDescription
        }
    }

    public func stop() {
        lock.lock(); let i = input; input = nil; statusText = "Parado"; lock.unlock()
        i?.stop()
    }

    public func reset() {
        lock.lock(); analyzer?.reset(); alerts = []; spec = nil; lock.unlock()
    }

    // MARK: laço (10×/s)

    private func startTicking() {
        lock.lock(); guard !ticking else { lock.unlock(); return }; ticking = true; lock.unlock()
        Thread { [weak self] in
            while let s = self, s.isTicking {
                s.tick()
                Thread.sleep(forTimeInterval: 0.1)
            }
        }.start()
    }

    private var isTicking: Bool { lock.lock(); defer { lock.unlock() }; return ticking }

    func tick() {
        lock.lock()
        let running = input != nil
        var snap: MeterSnapshot?, specIn: ([Float], [Float])?, newAlerts: [AlertEvent] = [], hist: [MetricSample] = []
        if running, let a = analyzer {
            snap = a.snapshot(); newAlerts = a.drainAlerts(); hist = a.history
            if a.elapsedSeconds * a.sampleRate >= Double(a.spectrumSize) { specIn = a.spectrumInput() }
        }
        let sa = spectrum
        lock.unlock()

        var sp: SpectrumSnapshot?
        if let specIn, let sa { sp = sa.analyze(left: specIn.0, right: specIn.1, hopSeconds: 0.1) }
        let x = x32?.state
        var xs = x; xs?.channelMap = settings.channelMap
        let now = Date()

        lock.lock()
        if let snap { meter = snap }
        if let sp { spec = sp }
        alerts.append(contentsOf: newAlerts)
        if alerts.count > 200 { alerts.removeFirst(alerts.count - 200) }
        let doFindings = now.timeIntervalSince(lastFindings) >= 1
        let m = meter, s = spec, ref = reference, st = stems, al = alerts
        lock.unlock()

        if doFindings {
            var f: [Finding] = []
            if running, let m {
                f = Diagnostics.evaluate(meter: m, spectrum: s, target: target, kind: settings.kind, live: true, reference: ref)
            }
            if let st, now.timeIntervalSince(st.createdAt) < 600 {
                f = (Diagnostics.stemFindings(st, kind: settings.kind, reference: ref, linker: linker(xs)) + f)
            }
            if let xs, xs.isConnectedRecently { f = Diagnostics.mixerFindings(xs, kind: settings.kind) + f }
            f.sort { $0.severity > $1.severity }
            let sum = Diagnostics.operatorSummary(f)
            lock.lock(); findings = f; summary = sum; lastFindings = now; lock.unlock()
        }
        publish(xs: xs, history: hist, alerts: al)
    }

    func linker(_ xs: X32State?) -> ChannelLinker? {
        let x = (xs?.isConnectedRecently ?? false) ? xs : nil
        guard x != nil || !settings.channelMap.isEmpty else { return nil }
        return ChannelLinker(map: settings.channelMap, mixer: x)
    }

    private func publish(xs: X32State?, history: [MetricSample], alerts: [AlertEvent]) {
        lock.lock()
        let running = input != nil, m = meter, s = spec, f = findings, sum = summary, ref = reference, st = stems
        let source = statusText
        lock.unlock()
        let detail = DashboardDetail.make(meter: m, spectrum: s, findings: f, reference: ref, stems: st,
                                          history: history, alerts: alerts, mixer: mixer, linker: linker(xs))
        server.update(DashboardStatus.make(running: running, source: source, meter: m, summary: sum,
                                           target: target, mixer: mixer, x32: xs).with(detail: detail))
    }

    // MARK: mesa

    public func connectX32(_ host: String) {
        disconnectX32()
        let h = host.trimmingCharacters(in: .whitespaces)
        update { $0.x32Host = h; if $0.mixerID == MixerProfile.generic.id { $0.mixerID = MixerProfile.x32.id } }
        let c = X32Client(host: h)
        c.start()
        lock.lock(); x32 = c; lock.unlock()
    }

    public func disconnectX32() {
        lock.lock(); let c = x32; x32 = nil; lock.unlock()
        c?.stop()
    }

    // MARK: referência e instrumentos

    func saveReference(name: String) -> String {
        lock.lock(); let m = meter, s = spec; lock.unlock()
        guard let m, let s, s.ltasSeconds >= 20 else { return "Deixe tocar pelo menos 30 segundos de um trecho que está soando bem e tente de novo." }
        var ref = MixReference(name: name.isEmpty ? "Referência" : name, kind: settings.kind, meter: m, spectrum: s)
        lock.lock(); ref.stemsRelativeLU = stems?.relativeLevels; lock.unlock()
        do {
            try ref.save(to: referenceURL)
            lock.lock(); reference = ref; lock.unlock()
            return "Referência '\(ref.name)' salva."
        } catch { return "Erro ao salvar: \(error.localizedDescription)" }
    }

    func clearReference() {
        try? FileManager.default.removeItem(at: referenceURL)
        lock.lock(); reference = nil; lock.unlock()
    }

    func analyzeStems() -> String {
        lock.lock()
        guard !stemBusy else { lock.unlock(); return "Já está analisando." }
        guard let a = analyzer, input != nil else { lock.unlock(); return "Comece a medição e deixe tocar uns 30 s de música." }
        let audio = a.recentAudio(seconds: 30), rate = a.sampleRate, chs = a.channelCount
        lock.unlock()
        guard Double(audio.left.count) >= rate * 10 else { return "Pouco áudio ainda: deixe tocar pelo menos 10 s." }
        let runner = DemucsRunner(model: settings.demucsSixStems ? "htdemucs_6s" : "htdemucs")
        guard runner.isInstalled else { return DemucsRunner.installHint }
        lock.lock(); stemBusy = true; stemStatus = "Separando os instrumentos… (leva 30 s a 1 min)"; lock.unlock()
        Thread { [weak self] in
            let r = Result { try runner.analyze(left: audio.left, right: chs == 2 ? audio.right : nil, sampleRate: rate) }
            guard let self else { return }
            self.lock.lock()
            self.stemBusy = false
            switch r {
            case .success(let rep): self.stems = rep; self.stemStatus = "Instrumentos medidos."
            case .failure(let e): self.stemStatus = e.localizedDescription
            }
            self.lock.unlock()
        }.start()
        return "Separando os instrumentos… (leva 30 s a 1 min)"
    }

    /// Texto pronto para colar no claude.ai (instruções + medições).
    func claudeText() -> String? {
        lock.lock(); let m = meter, s = spec, f = findings, al = alerts, ref = reference, st = stems
        let hist = analyzer?.history ?? [], src = statusText; lock.unlock()
        guard let m else { return nil }
        var xs = x32?.state; xs?.channelMap = settings.channelMap
        let rep = AnalysisReport(reason: "Copiado para colar no claude.ai", source: src, kind: settings.kind, target: target,
                                 meter: m, spectrum: s, history: hist, alerts: al, findings: f,
                                 audience: settings.audience, setup: settings.setup, reference: ref)
            .withStems(st)
            .withMixer(settings.mixerID == MixerProfile.generic.id ? nil : mixer.name)
            .withMixerChannels(xs.flatMap { $0.isConnectedRecently ? $0.reportLines : nil })
        return PromptBuilder.clipboard(rep)
    }

    // MARK: controles (só do próprio computador)

    public struct EngineState: Codable, Sendable {
        public var running: Bool
        public var source: String
        public var inputs: [InputDescriptor]
        public var inputID: String?
        public var targets: [String]
        public var targetName: String
        public var kinds: [String]
        public var kind: String
        public var mixers: [[String]]          // [id, nome]
        public var mixerID: String
        public var x32Host: String
        public var x32Status: String
        public var x32AutoConnect: Bool
        public var channelMap: String
        public var referenceName: String?
        public var stemStatus: String?
        public var stemBusy: Bool
        public var demucsInstalled: Bool
        public var demucsSixStems: Bool
        public var phoneURLs: [String]
        /// QR do primeiro endereço (linhas de "0"/"1").
        public var qr: [String]
        public var viewers: Int
        public var autoStart: Bool
        public var audience: String
        public var setup: String
    }

    public func state() -> EngineState {
        lock.lock()
        let running = input != nil, src = statusText, refName = reference?.name, ss = stemStatus, busy = stemBusy
        let st = x32?.status
        lock.unlock()
        let x32Text: String
        switch st {
        case .none: x32Text = "Desconectado"
        case .some(.connecting): x32Text = "Conectando…"
        case .some(.connected): x32Text = "Conectado (somente leitura)"
        case .some(.noResponse): x32Text = "Sem resposta da mesa — confira o IP e o cabo de rede"
        case .some(.failed(let m)): x32Text = m
        case .some(.idle): x32Text = "Desconectado"
        }
        return EngineState(
            running: running, source: src, inputs: provider.list(), inputID: settings.inputID,
            targets: LoudnessTarget.all.map(\.name), targetName: settings.targetName,
            kinds: ContentKind.allCases.map(\.rawValue), kind: settings.kind.rawValue,
            mixers: MixerProfile.all.map { [$0.id, $0.name] }, mixerID: settings.mixerID,
            x32Host: settings.x32Host, x32Status: x32Text, x32AutoConnect: settings.x32AutoConnect,
            channelMap: settings.channelMap.text, referenceName: refName, stemStatus: ss, stemBusy: busy,
            demucsInstalled: DemucsRunner(model: "htdemucs").isInstalled, demucsSixStems: settings.demucsSixStems,
            phoneURLs: server.urls(), qr: server.urls().first.map { QRCode.rows($0) } ?? [], viewers: server.activeViewers, autoStart: settings.autoStart,
            audience: settings.audience.rawValue, setup: settings.setup)
    }

    struct Action: Decodable { var action: String; var value: String? }
    struct Reply: Encodable { var ok: Bool; var message: String?; var text: String?; var state: EngineState }

    func handle(_ r: HTTPRequest) -> DashboardServer.Response? {
        let enc = JSONEncoder()
        func reply(_ ok: Bool, _ msg: String? = nil, text: String? = nil) -> DashboardServer.Response {
            .json((try? enc.encode(Reply(ok: ok, message: msg, text: text, state: state()))) ?? Data("{}".utf8))
        }
        switch (r.method, r.path) {
        case ("GET", "/api/state"):
            return .json((try? enc.encode(state())) ?? Data("{}".utf8))
        case ("POST", "/api/control"):
            guard let a = try? JSONDecoder().decode(Action.self, from: r.body) else { return reply(false, "Pedido inválido.") }
            let v = a.value ?? ""
            switch a.action {
            case "start": update { $0.autoStart = true }; let e = start(); return reply(e == nil, e)
            case "stop": update { $0.autoStart = false }; stop(); return reply(true)
            case "reset": reset(); return reply(true)
            case "input":
                update { $0.inputID = v.isEmpty ? nil : v }
                let e = isRunning ? start() : nil
                return reply(e == nil, e)
            case "target":
                guard LoudnessTarget.all.contains(where: { $0.name == v }) else { return reply(false, "Alvo desconhecido.") }
                update { $0.targetName = v }; return reply(true)
            case "kind":
                guard let k = ContentKind(rawValue: v) else { return reply(false, "Tipo desconhecido.") }
                update { $0.kind = k }; return reply(true)
            case "mixer":
                guard MixerProfile.all.contains(where: { $0.id == v }) else { return reply(false, "Mesa desconhecida.") }
                update { $0.mixerID = v }; return reply(true)
            case "x32Connect":
                guard NetSocket.Address(v.trimmingCharacters(in: .whitespaces), port: X32.port) != nil else { return reply(false, "IP inválido.") }
                connectX32(v); return reply(true)
            case "x32Disconnect": disconnectX32(); return reply(true)
            case "x32Discover":
                let found = X32Client.discover()
                if let f = found.first { connectX32(f.ip); return reply(true, "Encontrada: \(f.name) em \(f.ip).") }
                return reply(false, "Nenhuma X32/M32 respondeu. Informe o IP (na mesa: SETUP → network).")
            case "x32AutoConnect": update { $0.x32AutoConnect = v == "1" }; return reply(true)
            case "channelMap": update { $0.channelMap = ChannelMap.parse(v) }; return reply(true)
            case "saveReference": let m = saveReference(name: v); return reply(m.hasPrefix("Referência"), m)
            case "clearReference": clearReference(); return reply(true)
            case "analyzeStems": let m = analyzeStems(); return reply(!m.contains("Comece") && !m.contains("Pouco") && !m.contains("não está instalado"), m)
            case "demucsSixStems": update { $0.demucsSixStems = v == "1" }; return reply(true)
            case "audience":
                guard let au = Audience(rawValue: v) else { return reply(false) }
                update { $0.audience = au }; return reply(true)
            case "setup": update { $0.setup = String(v.prefix(2000)) }; return reply(true)
            case "claudeText":
                guard let t = claudeText() else { return reply(false, "Comece a medição primeiro.") }
                return reply(true, nil, text: t)
            default: return reply(false, "Ação desconhecida.")
            }
        default:
            return nil
        }
    }
}
