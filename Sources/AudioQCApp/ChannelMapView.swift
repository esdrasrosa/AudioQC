#if os(macOS)
import SwiftUI
import AudioQCCore

/// DE/PARA: em que canais da mesa está cada instrumento.
/// Automático pelo nome do canal; dá para digitar os números (funciona até sem a mesa conectada).
struct ChannelMapView: View {
    @EnvironmentObject var model: AppModel
    @State private var drafts: [ChannelRole: String] = [:]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("DE/PARA: instrumentos ↔ canais da mesa").font(.subheadline.bold())
            Text("O app sugere pelo nome do canal. Para corrigir, digite os números dos canais (ex.: 1, 2) e aperte Enter. Com isso as dicas dizem 'abaixe o fader do Canal 4' em vez de 'abaixe o baixo'.")
                .font(.caption2).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            ForEach(ChannelRole.allCases, id: \.self) { role in row(role) }
            if !model.settings.channelMap.isEmpty {
                Button("Voltar tudo ao automático") {
                    model.updateChannelMap { $0 = ChannelMap() }
                    drafts = [:]
                }
                .font(.caption)
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.secondary.opacity(0.08)))
    }

    private func current(_ role: ChannelRole) -> [Int] {
        model.settings.channelMap.channels(for: role, in: model.x32Connected ? model.x32State : nil)
    }

    private func row(_ role: ChannelRole) -> some View {
        let manual = model.settings.channelMap.manual[role.rawValue] != nil
        let nums = current(role)
        let names = model.channelLinker?.describe(nums)
        return HStack(spacing: 8) {
            Text(role.emoji).frame(width: 20)
            Text(role.label).font(.caption.bold()).frame(width: 82, alignment: .leading)
            TextField("canais", text: Binding(
                get: { drafts[role] ?? nums.map(String.init).joined(separator: ", ") },
                set: { drafts[role] = $0 }))
                .textFieldStyle(.roundedBorder).frame(width: 90).font(.caption.monospacedDigit())
                .onSubmit { commit(role) }
            VStack(alignment: .leading, spacing: 0) {
                Text(names ?? (manual ? "nenhum canal" : "nenhum canal com esse nome"))
                    .font(.caption2).lineLimit(1)
                Text(manual ? "escolhido à mão" : "automático pelo nome").font(.caption2)
                    .foregroundStyle(manual ? Color.accentColor : .secondary)
            }
            Spacer(minLength: 0)
            if manual {
                Button("Auto") {
                    model.updateChannelMap { $0.set(role, channels: nil) }
                    drafts[role] = nil
                }
                .font(.caption2).help("Volta a reconhecer pelo nome do canal")
            }
        }
    }

    private func commit(_ role: ChannelRole) {
        guard let text = drafts[role] else { return }
        let nums = text.split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }
        model.updateChannelMap { $0.set(role, channels: nums) }
        drafts[role] = nil
    }
}
#endif
