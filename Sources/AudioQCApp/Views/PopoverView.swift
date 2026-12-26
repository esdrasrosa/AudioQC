#if os(macOS)
import SwiftUI
import AudioQCCore

struct SourcePicker: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        Menu {
            Button("Áudio do sistema (tudo)") { select(.system) }
            Section("Apps tocando áudio") {
                ForEach(model.apps) { app in
                    Button((app.isPlaying ? "▶︎ " : "") + app.name) { select(.app(app.groupKey)) }
                }
            }
            Section("Placas / entradas") {
                ForEach(model.inputs) { dev in
                    if dev.inputChannels >= 2 {
                        ForEach(Array(stride(from: 0, to: dev.inputChannels - 1, by: 2)), id: \.self) { ch in
                            Button("\(dev.name) — canais \(ch + 1)-\(ch + 2)") {
                                select(.input(uid: dev.uid, firstChannel: ch, stereo: true))
                            }
                        }
                    }
                    ForEach(0..<min(dev.inputChannels, 8), id: \.self) { ch in
                        Button("\(dev.name) — canal \(ch + 1) (mono)") {
                            select(.input(uid: dev.uid, firstChannel: ch, stereo: false))
                        }
                    }
                }
            }
            Divider()
            Button("Atualizar lista") { model.refreshSources() }
        } label: {
            Label(model.sourceLabel, systemImage: "music.note.list")
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
    }

    private func select(_ s: SourceSelection) {
        model.settings.source = s
        if model.isRunning { model.start() }
    }
}

struct MetersSection: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        let m = model.meter
        let t = model.target
        VStack(spacing: 6) {
            LoudnessBar(label: "M", value: m?.momentaryLUFS ?? -.infinity, target: t.integratedLUFS, tolerance: t.toleranceLU + 2)
            LoudnessBar(label: "S", value: m?.shortTermLUFS ?? -.infinity, target: t.integratedLUFS, tolerance: t.toleranceLU + 1)
            LoudnessBar(label: "I", value: m?.integratedLUFS ?? -.infinity, target: t.integratedLUFS, tolerance: t.toleranceLU)
            Grid(horizontalSpacing: 6, verticalSpacing: 6) {
                GridRow {
                    Tile(title: "Integrated", value: fmt(m?.integratedLUFS), unit: "LUFS",
                         color: targetColor(m?.integratedLUFS ?? -.infinity, target: t.integratedLUFS, tol: t.toleranceLU),
                         help: "Alvo \(t.name)")
                    Tile(title: "True Peak máx", value: fmt(m?.maxTruePeakDBTP, 2), unit: "dBTP",
                         color: (m?.maxTruePeakDBTP ?? -100) > t.truePeakMaxDBTP ? .red : .primary,
                         help: "L/R: " + (m?.truePeakDBTP.map { fmt($0, 2) }.joined(separator: " / ") ?? "—"))
                    Tile(title: "LRA", value: fmt(m?.loudnessRangeLU), unit: "LU", help: "Loudness Range (EBU 3342)")
                }
                GridRow {
                    Tile(title: "PLR", value: fmt(m?.plrDB), unit: "dB", help: "Peak-to-Loudness Ratio: TPmáx − Integrated")
                    Tile(title: "Piso de ruído", value: fmt(m?.noiseFloorDBFS, 0), unit: "dBFS", help: "Percentil 5 do RMS de 50 ms (30 s)")
                    Tile(title: "Clipping", value: "\(m?.clipEvents ?? 0)", unit: "ev.",
                         color: (m?.clipEvents ?? 0) > 0 ? .red : .primary)
                }
                if m?.channelCount == 2 {
                    GridRow {
                        Tile(title: "Balanço L/R", value: fmt(m?.balanceDB), unit: "dB")
                        Tile(title: "Largura S/M", value: fmt(m?.sideToMidDB), unit: "dB")
                        Tile(title: "Soma mono", value: fmt(m?.monoCompatibilityDB), unit: "dB",
                             color: (m?.monoCompatibilityDB ?? 0) < -4.5 ? .orange : .primary)
                    }
                }
            }
            if m?.channelCount == 2 { CorrelationMeter(value: m?.correlation ?? 1) }
        }
    }
}

struct FindingsList: View {
    let findings: [Finding]
    var limit = 6
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(findings.prefix(limit)) { f in
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: icon(f.severity)).foregroundStyle(color(f.severity))
                    VStack(alignment: .leading, spacing: 1) {
                        Text(f.title).font(.caption.weight(.semibold))
                        Text(f.suggestion).font(.caption2).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .help(f.detail)
            }
            if findings.isEmpty { Text("Aguardando sinal…").font(.caption).foregroundStyle(.secondary) }
        }
    }
    func icon(_ s: Severity) -> String {
        switch s { case .ok: "checkmark.circle.fill"; case .info: "info.circle"; case .warning: "exclamationmark.triangle.fill"; case .critical: "xmark.octagon.fill" }
    }
    func color(_ s: Severity) -> Color {
        switch s { case .ok: .green; case .info: .blue; case .warning: .orange; case .critical: .red }
    }
}

struct AIPanel: View {
    @EnvironmentObject var model: AppModel
    var maxHeight: CGFloat = 220
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                TextField("Observação (ex.: 'voz no OBS, mic dinâmico')", text: $model.userNote)
                    .textFieldStyle(.roundedBorder).font(.caption)
                Button {
                    model.analyzeNow()
                } label: {
                    if model.aiBusy { ProgressView().controlSize(.small) } else { Label("Analisar agora", systemImage: "sparkles") }
                }
                .disabled(model.aiBusy || model.meter == nil)
            }
            HStack(spacing: 8) {
                Button {
                    model.copyForClaude()
                } label: { Label("Copiar para o Claude", systemImage: "doc.on.doc") }
                .disabled(model.meter == nil)
                .help("Copia instruções + medições. Cole numa conversa no claude.ai — não precisa de chave de API.")
                Button { model.openClaudeWebsite() } label: { Label("Abrir claude.ai", systemImage: "safari") }
                if let t = model.lastCopied, Date().timeIntervalSince(t) < 8 {
                    Text("Copiado! Cole (⌘V) no claude.ai").font(.caption).foregroundStyle(.green)
                }
            }
            .buttonStyle(.bordered).controlSize(.small)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    ForEach(model.aiLog) { e in
                        VStack(alignment: .leading, spacing: 3) {
                            Text("\(e.date.formatted(date: .omitted, time: .standard)) · \(e.reason)")
                                .font(.caption2).foregroundStyle(.secondary)
                            if let md = try? AttributedString(markdown: e.text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)) {
                                Text(md).font(.caption).foregroundStyle(e.isError ? .red : .primary).textSelection(.enabled)
                            } else {
                                Text(e.text).font(.caption).textSelection(.enabled)
                            }
                        }
                    }
                }
            }
            .frame(maxHeight: maxHeight)
        }
    }
}

/// Linha única de medidores para a aba Operador (sem números técnicos demais).
struct CompactMeters: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        let m = model.meter
        let t = model.target
        VStack(spacing: 4) {
            LoudnessBar(label: "S", value: m?.shortTermLUFS ?? -.infinity, target: t.integratedLUFS, tolerance: t.toleranceLU + 1)
            HistoryGraph(history: model.history, target: t.integratedLUFS).frame(height: 44)
        }
    }
}

struct PopoverView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.openWindow) private var openWindow
    @State private var tab = -1

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                SourcePicker()
                Spacer()
                Button { model.resetMeasurement() } label: { Image(systemName: "arrow.counterclockwise") }
                    .help("Zerar medição (Integrated, LRA, picos)")
                Button { model.toggle() } label: {
                    Image(systemName: model.isRunning ? "stop.circle.fill" : "record.circle")
                        .foregroundStyle(model.isRunning ? .red : .accentColor)
                }
                .help(model.isRunning ? "Parar" : "Iniciar captura")
                HelpButton(compact: true)
                QuitButton(compact: true)
            }
            .buttonStyle(.borderless)
            Text(model.statusText).font(.caption2).foregroundStyle(.secondary).lineLimit(2)

            if currentTab != 3 {
                MetersSection()
                HistoryGraph(history: model.history, target: model.target.integratedLUFS).frame(height: 70)
            } else {
                CompactMeters()
            }

            Picker("", selection: $tab) {
                Text("Operador").tag(3); Text("RTA").tag(0); Text("Instr.").tag(4); Text("Técnico").tag(1); Text("Claude").tag(2)
            }.pickerStyle(.segmented).labelsHidden()
            .onAppear { if tab == -1 { tab = model.settings.audience == .operador ? 3 : 0 } }

            switch currentTab {
            case 3:
                OperatorView()
            case 0:
                RTAView(spectrum: model.spectrum, hints: Array(Set(model.findings.compactMap(\.eq))), mixer: model.mixer).frame(height: 120)
                if let s = model.spectrum {
                    HStack {
                        Text("Banda efetiva \(fmt(s.effectiveBandwidthHz / 1000)) kHz")
                        if let h = s.hum { Text("· Zumbido \(Int(h.fundamentalHz)) Hz").foregroundStyle(.orange) }
                        Spacer()
                        Text("LTAS \(Int(s.ltasSeconds)) s · L azul / R vermelho")
                    }.font(.caption2).foregroundStyle(.secondary)
                }
            case 1:
                ScrollView { FindingsList(findings: model.findings, limit: 12).frame(maxWidth: .infinity, alignment: .leading) }
                    .frame(height: 260)
            case 4:
                ScrollView { InstrumentsView().frame(maxWidth: .infinity, alignment: .leading) }
                    .frame(height: 300)
            default:
                AIPanel()
            }
            Button {
                // abre a mesma aba na janela grande
                model.sidePanelTab = [3: 0, 0: 0, 4: 4, 1: 2, 2: 3][currentTab] ?? 0
                openWindow(id: "main")
                NSApp.activate(ignoringOtherApps: true)
            } label: {
                Label("Abrir na janela grande", systemImage: "arrow.up.left.and.arrow.down.right")
            }
            .buttonStyle(.link).font(.caption)

            Divider()
            HStack {
                Picker("Alvo", selection: $model.settings.targetName) {
                    ForEach(LoudnessTarget.all) { Text($0.name).tag($0.name) }
                }.labelsHidden().frame(maxWidth: 190)
                Picker("Tipo", selection: $model.settings.kind) {
                    ForEach(ContentKind.allCases) { Text($0.rawValue).tag($0) }
                }.labelsHidden().frame(maxWidth: 130)
                Spacer()
                Menu {
                    Button("Abrir janela grande") { openWindow(id: "main"); NSApp.activate(ignoringOtherApps: true) }
                    Button("Painel no celular (QR code)…") { openWindow(id: "celular"); NSApp.activate(ignoringOtherApps: true) }
                    Button("Como funciona…") { openWindow(id: "ajuda"); NSApp.activate(ignoringOtherApps: true) }
                    Button("Salvar últimos 30 s (WAV)") { model.exportRecentAudio() }
                    Button("Copiar relatório JSON") { model.copyReportJSON() }
                    SettingsLink { Text("Preferências…") }
                    Divider()
                    Button("Relatar validação (copia as medições)…") { model.reportOnGitHub(template: "validacao.yml") }
                    Button("Relatar problema (copia as informações)…") { model.reportOnGitHub(template: "problema.yml") }
                    Text("AudioQC \(AppInfo.version)")
                    Divider()
                    Button("Sair") { NSApp.terminate(nil) }
                } label: { Image(systemName: "ellipsis.circle") }
                    .menuStyle(.borderlessButton).fixedSize()
            }
        }
        .padding(12)
    }

    private var currentTab: Int { tab == -1 ? (model.settings.audience == .operador ? 3 : 0) : tab }
}

/// Lado direito da janela grande: uma aba por vez, com a altura toda.
struct SidePanel: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker("", selection: Binding(get: { current }, set: { model.sidePanelTab = $0 })) {
                Text("Operador").tag(0)
                Text("Referência").tag(1)
                Text("Instrumentos").tag(4)
                Text("Mesa").tag(5)
                Text("Técnico").tag(2)
                Text("Claude").tag(3)
            }
            .pickerStyle(.segmented).labelsHidden()
            switch current {
            case 0:
                OperatorView(maxStepsHeight: .infinity)
                Spacer(minLength: 0)
            case 1:
                HStack {
                    Text(model.reference.map { "Comparando com: \($0.name)" } ?? "Sem referência")
                        .font(.headline).lineLimit(1)
                    Spacer()
                    SaveReferenceButton()
                }
                ScrollView { ReferenceCompareView().frame(maxWidth: .infinity, alignment: .leading) }
            case 2:
                ScrollView { FindingsList(findings: model.findings, limit: 40) }
            case 4:
                ScrollView { InstrumentsView().frame(maxWidth: .infinity, alignment: .leading) }
            case 5:
                MixerView()
            default:
                AIPanel(maxHeight: .infinity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var current: Int { model.sidePanelTab ?? (model.settings.audience == .operador ? 0 : 2) }
}

/// Abre a tela do painel no celular (QR code); mostra quantos aparelhos estão vendo.
struct CelularButton: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button {
            openWindow(id: "celular")
            NSApp.activate(ignoringOtherApps: true)
        } label: {
            Label(model.dashboard == nil ? "Celular" : "Celular (\(model.dashboardViewers))", systemImage: "iphone")
        }
        .help("Painel no celular: QR code para ver no celular ou tablet")
    }
}

/// Botão visível para fechar o app (o AudioQC fica na barra de menus, então fechar a janela não o encerra).
struct QuitButton: View {
    @EnvironmentObject var model: AppModel
    var compact: Bool

    var body: some View {
        Group {
            if compact {
                Button { confirmQuit() } label: { Image(systemName: "power") }
            } else {
                Button { confirmQuit() } label: { Label("Fechar AudioQC", systemImage: "power") }
            }
        }
        .help("Fechar o AudioQC")
    }

    /// Alerta nativo: funciona também dentro da janelinha da barra de menus.
    private func confirmQuit() {
        NSApp.activate(ignoringOtherApps: true)
        let a = NSAlert()
        a.messageText = "Fechar o AudioQC?"
        a.informativeText = model.isRunning ? "A medição para. A live e a mesa não são afetadas." : "A live e a mesa não são afetadas."
        a.addButton(withTitle: "Fechar")
        a.addButton(withTitle: "Cancelar")
        a.alertStyle = .warning
        if a.runModal() == .alertFirstButtonReturn {
            model.disconnectX32()
            model.stopDashboard()
            if model.isRunning { model.stop() }
            NSApp.terminate(nil)
        }
    }
}

struct MainWindowView: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        HSplitView {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        SourcePicker()
                        Spacer()
                        Button(model.isRunning ? "Parar" : "Iniciar") { model.toggle() }
                        Button("Zerar") { model.resetMeasurement() }
                        CelularButton()
                        Button { NSApp.keyWindow?.toggleFullScreen(nil) } label: {
                            Label("Tela cheia", systemImage: "arrow.up.left.and.arrow.down.right")
                        }
                        .help("Liga/desliga a tela cheia (também: ⌃⌘F)")
                        HelpButton(compact: false)
                        QuitButton(compact: false)
                    }
                    Text(model.statusText).font(.caption).foregroundStyle(.secondary)
                    MetersSection()
                    Text("Loudness — últimos 60 s").font(.headline)
                    HistoryGraph(history: model.history, target: model.target.integratedLUFS, seconds: 60).frame(height: 140)
                    Text("RTA 1/3 oitava").font(.headline)
                    RTAView(spectrum: model.spectrum, hints: Array(Set(model.findings.compactMap(\.eq))), mixer: model.mixer).frame(height: 200)
                    if let tb = model.spectrum?.tonalBalance {
                        Text("Balanço tonal (LTAS)").font(.headline)
                        TonalBalanceView(balance: tb)
                    }
                    Text("Alertas").font(.headline)
                    ForEach(model.alerts.suffix(15).reversed()) { a in
                        Text(String(format: "%6.1f s  ", a.time) + "\(a.kind.rawValue): \(a.message)")
                            .font(.caption.monospaced())
                    }
                }.padding()
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }
            .frame(minWidth: 460, maxWidth: .infinity, maxHeight: .infinity)
            SidePanel()
                .padding()
                .frame(minWidth: 420, idealWidth: 520, maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        // a janela ocupa o espaço todo, com o conteúdo a partir do topo (sem centralizar quando uma aba é curta)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}
#endif
