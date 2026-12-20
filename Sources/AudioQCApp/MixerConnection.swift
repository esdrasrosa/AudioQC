#if os(macOS)
import Foundation
import SwiftUI
import AudioQCCore

// MARK: - Conexão com a X32 (somente leitura)

extension AppModel {
    var x32Connected: Bool { x32State?.isConnectedRecently == true || x32Status == .connected }

    func connectX32(host: String? = nil) {
        let h = (host ?? settings.x32Host).trimmingCharacters(in: .whitespaces)
        guard !h.isEmpty else { x32Status = .failed("Informe o IP da mesa ou use Procurar."); return }
        disconnectX32()
        settings.x32Host = h
        if settings.mixerID != MixerProfile.x32.id { settings.mixerID = MixerProfile.x32.id }
        let c = X32Client(host: h)
        c.onUpdate = { [weak self, weak c] in
            guard let c else { return }
            let st = c.state, status = c.status
            Task { @MainActor in
                guard let self, self.x32Client === c else { return }
                // a interface não precisa de mais que ~8 atualizações por segundo
                if Date().timeIntervalSince(self.x32LastUIUpdate) > 0.12 || status != self.x32Status {
                    self.x32State = st
                    self.x32Status = status
                    self.x32LastUIUpdate = Date()
                }
            }
        }
        x32Client = c
        x32Status = .connecting
        c.start()
    }

    func disconnectX32() {
        x32Client?.onUpdate = nil
        x32Client?.stop()
        x32Client = nil
        x32Status = .idle
        x32State = nil
    }

    func discoverX32() {
        x32Searching = true
        x32Found = []
        Task.detached(priority: .userInitiated) {
            let found = X32Client.discover()
            await MainActor.run {
                self.x32Searching = false
                self.x32Found = found
                if found.count == 1 { self.connectX32(host: found[0].ip) }
                else if found.isEmpty { self.x32Status = .failed("Nenhuma X32/M32 respondeu na rede. Informe o IP (na mesa: SETUP → network).") }
            }
        }
    }

    /// Canais da mesa ligados a uma dica ("voz" → Canal 1 'PASTOR', Canal 2 'BV 1').
    func mixerChannels(for channel: String) -> [X32Channel] {
        guard let x = x32State, x32Connected else { return [] }
        return x.channels(for: channel)
    }
}

extension X32Client.Status {
    var text: String {
        switch self {
        case .idle: return "Desconectado"
        case .connecting: return "Conectando…"
        case .connected: return "Conectado (somente leitura)"
        case .noResponse: return "Sem resposta da mesa — confira o IP e o cabo de rede"
        case .failed(let m): return m
        }
    }
    var color: Color {
        switch self {
        case .connected: return .green
        case .connecting: return .orange
        case .idle: return .secondary
        case .noResponse, .failed: return .red
        }
    }
}

// MARK: - Aba "Mesa"

struct MixerView: View {
    @EnvironmentObject var model: AppModel
    @State private var host = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            connectionBox
            if let x = model.x32State, x.parametersRead > 0 {
                let f = Diagnostics.mixerFindings(x, kind: model.settings.kind)
                if !f.isEmpty {
                    Text("O que a mesa mostra").font(.headline)
                    ForEach(f) { item in
                        VStack(alignment: .leading, spacing: 2) {
                            Label(item.operatorTitle ?? item.title, systemImage: item.severity >= .warning ? "exclamationmark.triangle.fill" : "info.circle")
                                .foregroundStyle(statusColor(item.severity)).font(.callout.weight(.semibold))
                            Text(item.operatorAction ?? item.suggestion).font(.caption).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    Divider()
                }
                Text("Canais").font(.headline)
                ScrollView {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(x.channels.filter { !$0.name.isEmpty || !$0.muted }) { c in ChannelRow(channel: c) }
                        ChannelRow(channel: x.main)
                    }
                }
            } else {
                Text("Conecte a X32/M32 para ver o nome, o nível, o EQ e o compressor de cada canal. O app só LÊ a mesa: nada é alterado.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .onAppear { host = model.settings.x32Host }
    }

    private var connectionBox: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                TextField("IP da X32 (ex.: 192.168.0.64)", text: $host)
                    .textFieldStyle(.roundedBorder).frame(maxWidth: 200)
                    .onSubmit { model.connectX32(host: host) }
                if model.x32Client == nil {
                    Button("Conectar") { model.connectX32(host: host) }.disabled(host.isEmpty)
                } else {
                    Button("Desconectar") { model.disconnectX32() }
                }
                Button {
                    model.discoverX32()
                } label: {
                    if model.x32Searching { ProgressView().controlSize(.small) } else { Text("Procurar") }
                }
                .disabled(model.x32Searching)
            }
            HStack(spacing: 6) {
                Circle().fill(model.x32Status.color).frame(width: 8, height: 8)
                Text(model.x32Status.text).font(.caption)
                if let x = model.x32State, !x.deviceName.isEmpty {
                    Text("· \(x.deviceName) \(x.model) fw \(x.firmware)").font(.caption).foregroundStyle(.secondary)
                }
            }
            if model.x32Found.count > 1 {
                HStack {
                    Text("Mesas encontradas:").font(.caption)
                    ForEach(model.x32Found, id: \.ip) { f in
                        Button("\(f.name) (\(f.ip))") { host = f.ip; model.connectX32(host: f.ip) }.font(.caption)
                    }
                }
            }
            Toggle("Conectar sozinho ao abrir o app", isOn: $model.settings.x32AutoConnect).font(.caption)
        }
    }
}

struct ChannelRow: View {
    let channel: X32Channel

    var body: some View {
        let c = channel
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Text(c.number == 0 ? "LR" : "\(c.number)").font(.caption.monospacedDigit().bold()).frame(width: 22, alignment: .trailing)
                Text(c.name.isEmpty ? (c.number == 0 ? "MAIN LR" : "—") : c.name).font(.caption.bold()).frame(width: 90, alignment: .leading).lineLimit(1)
                if c.muted { Text("MUTE").font(.caption2.bold()).foregroundStyle(.red) }
                meter(c)
                if c.compOn && c.compGRDB > 0.5 {
                    Text(String(format: "comp −%.0f", c.compGRDB)).font(.caption2.monospacedDigit())
                        .foregroundStyle(c.compGRDB > 12 ? .red : .orange)
                }
                if c.gateOn && c.gateGRDB > 3 {
                    Text(String(format: "gate −%.0f", c.gateGRDB)).font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                }
            }
            Text(c.summary).font(.caption2).foregroundStyle(.secondary).padding(.leading, 28).lineLimit(2)
        }
    }

    private func meter(_ c: X32Channel) -> some View {
        GeometryReader { g in
            let x = { (db: Double) in CGFloat(max(0, min(1, (db + 60) / 60))) * g.size.width }
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 2).fill(Color.secondary.opacity(0.15))
                RoundedRectangle(cornerRadius: 2)
                    .fill(c.meterDB > -3 ? Color.red : c.meterDB > -12 ? Color.orange : Color.green)
                    .frame(width: x(c.meterDB))
                Rectangle().fill(c.peakHoldDB > -1 ? Color.red : Color.primary.opacity(0.6))
                    .frame(width: 2).offset(x: max(0, x(c.peakHoldDB) - 1))
            }
        }
        .frame(height: 6)
    }
}
#endif
