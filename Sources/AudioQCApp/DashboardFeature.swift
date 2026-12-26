#if os(macOS)
import Foundation
import SwiftUI
import AppKit
import CoreImage
import CoreImage.CIFilterBuiltins
import AudioQCCore

extension AppModel {
    func startDashboard() {
        stopDashboard()
        let port = UInt16(clamping: max(1024, min(65_000, settings.dashboardPort)))
        let s = DashboardServer(port: port, accessKey: settings.dashboardKey)
        if let err = s.start() {
            dashboardError = err
            settings.dashboardEnabled = false
            return
        }
        dashboard = s
        dashboardError = nil
        dashboardURLs = s.urls()
        publishDashboard()
        // atualiza o painel 2×/s, com ou sem medição rodando
        dashboardTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.publishDashboard() }
        }
    }

    func stopDashboard() {
        dashboardTimer?.invalidate()
        dashboardTimer = nil
        dashboard?.stop()
        dashboard = nil
        dashboardURLs = []
        dashboardViewers = 0
    }

    func setDashboard(enabled: Bool) {
        settings.dashboardEnabled = enabled
        enabled ? startDashboard() : stopDashboard()
    }

    /// Troca o código de acesso (o QR antigo para de funcionar).
    func newDashboardKey() {
        settings.dashboardKey = DashboardServer.newKey()
        if settings.dashboardEnabled { startDashboard() }
    }

    func publishDashboard() {
        guard let d = dashboard else { return }
        let detail = DashboardDetail.make(meter: meter, spectrum: spectrum, findings: findings, reference: reference,
                                          stems: stemReport, history: history, alerts: alerts, mixer: mixer, linker: channelLinker)
        d.update(DashboardStatus.make(running: isRunning, source: sourceLabel, meter: meter, summary: operatorSummary,
                                      target: target, mixer: mixer, x32: x32State).with(detail: detail))
        let v = d.activeViewers
        if v != dashboardViewers { dashboardViewers = v }
        let urls = d.urls()
        if urls != dashboardURLs { dashboardURLs = urls }   // o Wi-Fi pode mudar
    }
}

/// QR code nativo (CoreImage), sem serviço externo.
func qrImage(_ text: String, size: CGFloat = 180) -> NSImage? {
    let f = CIFilter.qrCodeGenerator()
    f.message = Data(text.utf8)
    f.correctionLevel = "M"
    guard let out = f.outputImage else { return nil }
    let scale = size / out.extent.width
    let img = out.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
    let rep = NSCIImageRep(ciImage: img)
    let ns = NSImage(size: rep.size)
    ns.addRepresentation(rep)
    return ns
}

struct DashboardSettingsView: View {
    @EnvironmentObject var model: AppModel
    @State private var copied = false
    /// Aba em que o painel abre no celular ("" = resumo, "#problemas" = só os canais com problema).
    @State private var openTab = ""

    var body: some View {
        Form {
            Section("Painel no celular") {
                Text("Abra esta tela pelo botão 📱 Celular da janela grande ou em ⋯ → Painel no celular.")
                    .font(.caption2).foregroundStyle(.secondary)
                Toggle("Ligar o painel na rede local", isOn: Binding(get: { model.settings.dashboardEnabled },
                                                                    set: { model.setDashboard(enabled: $0) }))
                Text("Qualquer celular, tablet ou computador no mesmo Wi-Fi abre o painel no navegador: semáforo, volume, o que fazer e os canais da mesa. É só leitura: ninguém muda nada por ele.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if let e = model.dashboardError {
                    Text(e).font(.caption).foregroundStyle(.red)
                }
            }
            if model.dashboard != nil {
                Section("Abrir no celular") {
                    Picker("O QR abre em", selection: $openTab) {
                        Text("Resumo").tag("")
                        Text("Problemas da mesa").tag("#problemas")
                        Text("Canais").tag("#canais")
                    }
                    .pickerStyle(.segmented)
                    Text("'Problemas da mesa' mostra só os canais com anomalia, em letra grande: bom para deixar um celular do lado de quem toca e avisar o time pelo talkback.")
                        .font(.caption2).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    if let base = model.dashboardURLs.first {
                        let url = base + openTab
                        HStack(alignment: .top, spacing: 16) {
                            if let img = qrImage(url) {
                                Image(nsImage: img).interpolation(.none).resizable().frame(width: 170, height: 170)
                                    .padding(6).background(Color.white).clipShape(RoundedRectangle(cornerRadius: 8))
                            }
                            VStack(alignment: .leading, spacing: 8) {
                                Text("Aponte a câmera do celular para o código.").font(.callout)
                                Text(url).font(.caption.monospaced()).textSelection(.enabled)
                                HStack {
                                    Button(copied ? "Copiado ✓" : "Copiar link") {
                                        NSPasteboard.general.clearContents()
                                        NSPasteboard.general.setString(url, forType: .string)
                                        copied = true
                                    }
                                    Button("Abrir aqui") { if let u = URL(string: url) { NSWorkspace.shared.open(u) } }
                                }
                                Label(model.dashboardViewers == 0 ? "Nenhum aparelho com o painel aberto"
                                      : "\(model.dashboardViewers) aparelho(s) com o painel aberto",
                                      systemImage: "iphone").font(.caption)
                                if model.dashboardURLs.count > 1 {
                                    Text("Outros endereços deste computador:").font(.caption2).foregroundStyle(.secondary)
                                    ForEach(model.dashboardURLs.dropFirst(), id: \.self) {
                                        Text($0).font(.caption2.monospaced()).textSelection(.enabled)
                                    }
                                }
                            }
                        }
                    } else {
                        Text("Este computador não está em nenhuma rede. Conecte no Wi-Fi ou cabo da igreja.").font(.caption).foregroundStyle(.orange)
                    }
                    Button("Gerar novo código de acesso") { model.newDashboardKey() }
                        .font(.caption)
                    Text("O celular precisa estar na MESMA rede deste computador. Se o macOS perguntar se o AudioQC pode aceitar conexões de entrada, clique em Permitir.")
                        .font(.caption2).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .formStyle(.grouped)
    }
}
#endif
