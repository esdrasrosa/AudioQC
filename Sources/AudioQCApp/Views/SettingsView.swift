#if os(macOS)
import SwiftUI
import AudioQCCore
import AudioQCAI

struct SettingsView: View {
    @EnvironmentObject var model: AppModel
    @State private var apiKey = KeychainStore.load() ?? ""
    @State private var saved = false

    var body: some View {
        TabView {
            Form {
                Section("Minha mesa de som") {
                    Picker("Mesa", selection: $model.settings.mixerID) {
                        ForEach(MixerProfile.all) { Text($0.name).tag($0.id) }
                    }
                    Text("As dicas de EQ, compressor, limitador e gate passam a dizer em qual botão/tela da sua mesa mexer.")
                        .font(.caption2).foregroundStyle(.secondary)
                    if model.mixer.needsValidation {
                        Text("Perfil em validação: se algum nome de botão ou caminho não bater com a sua mesa, use ⋯ → Relatar problema.")
                            .font(.caption2).foregroundStyle(.orange)
                    }
                }
                Section("Quem vai ler as dicas") {
                    Picker("Linguagem", selection: $model.settings.audience) {
                        ForEach(Audience.allCases) { Text($0.rawValue).tag($0) }
                    }
                    Text("Setup da live (equipamento e canais) — o Claude usa para dizer em qual canal mexer:")
                        .font(.caption)
                    TextEditor(text: $model.settings.setup)
                        .font(.caption).frame(height: 60)
                        .overlay(RoundedRectangle(cornerRadius: 4).stroke(.quaternary))
                    Text("Ex.: Mesa Behringer X32 → USB → OBS. Canais: 1 voz pastor (Shure SM58), 2 voz backing, 3 violão, 4 baixo (direct), 5 teclado, 6–8 bateria.")
                        .font(.caption2).foregroundStyle(.secondary)
                }
            }
            .tabItem { Label("Geral", systemImage: "person.2") }

            DashboardSettingsView()
                .tabItem { Label("Celular", systemImage: "iphone") }

            Form {
                Section("Claude") {
                    Picker("Backend", selection: $model.settings.claude.backend) {
                        ForEach(ClaudeConfig.Backend.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    if model.settings.claude.backend == .api {
                        SecureField("Chave da API (sk-ant-…)", text: $apiKey)
                        HStack {
                            Button("Salvar no Keychain") { saved = KeychainStore.save(apiKey) }
                            if saved { Text("Salvo").foregroundStyle(.green).font(.caption) }
                        }
                        Text("Sem chave salva, usa ANTHROPIC_API_KEY do ambiente.").font(.caption).foregroundStyle(.secondary)
                        TextField("Modelo", text: $model.settings.claude.model)
                        Picker("Esforço", selection: $model.settings.claude.effort) {
                            ForEach(["low", "medium", "high", "xhigh", "max"], id: \.self) { Text($0).tag($0) }
                        }
                    } else {
                        TextField("Caminho do 'claude' (vazio = procurar)", text: $model.settings.claude.cliPath)
                        Text("Usa sua sessão do Claude Code: `claude -p`.").font(.caption).foregroundStyle(.secondary)
                    }
                    Text("Sem chave nem Claude Code? Use o botão 'Copiar para o Claude' na aba Claude e cole numa conversa no claude.ai.")
                        .font(.caption).foregroundStyle(.secondary)
                    Toggle("Análise automática nos gatilhos", isOn: $model.settings.autoAI)
                    Stepper("Intervalo mínimo entre análises automáticas: \(Int(model.settings.autoAICooldown)) s",
                            value: $model.settings.autoAICooldown, in: 30...1800, step: 30)
                }
            }
            .tabItem { Label("IA", systemImage: "sparkles") }

            Form {
                Section("Gatilhos") {
                    stepper("Silêncio por", $model.settings.thresholds.silenceSeconds, 1...30, 1, "s")
                    stepper("Teto de True Peak", $model.settings.thresholds.truePeakDBTP, -6...0, 0.5, "dBTP")
                    stepper("Short-term mínimo", $model.settings.thresholds.lowShortTermLUFS, -40 ... -10, 1, "LUFS")
                    stepper("…sustentado por", $model.settings.thresholds.lowSustainSeconds, 1...30, 1, "s")
                    stepper("Correlação mínima", $model.settings.thresholds.negativeCorrelation, -1...0.5, 0.1, "")
                }
                Section("Medição") {
                    stepper("Calibração de entrada", $model.settings.calibrationDB, -12...12, 0.1, "dB")
                    Toggle("Forçar mono (soma L+R)", isOn: $model.settings.forceMono)
                    Text("Calibre comparando um tom de referência com um medidor confiável (ex.: Youlean, Insight).")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .tabItem { Label("Medição", systemImage: "gauge") }
        }
        .padding()
        .frame(width: 560, height: 420)
    }

    private func stepper(_ title: String, _ value: Binding<Double>, _ range: ClosedRange<Double>, _ step: Double, _ unit: String) -> some View {
        Stepper("\(title): \(String(format: step < 1 ? "%.1f" : "%.0f", value.wrappedValue)) \(unit)",
                value: value, in: range, step: step)
    }
}
#endif
