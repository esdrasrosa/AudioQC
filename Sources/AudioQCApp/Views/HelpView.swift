#if os(macOS)
import SwiftUI
import AudioQCCore

/// Botão "?" que abre o "Como funciona".
struct HelpButton: View {
    @Environment(\.openWindow) private var openWindow
    var compact: Bool

    var body: some View {
        Button {
            openWindow(id: "ajuda")
            NSApp.activate(ignoringOtherApps: true)
        } label: {
            if compact { Image(systemName: "questionmark.circle") } else { Label("Como funciona", systemImage: "questionmark.circle") }
        }
        .help("Como funciona o AudioQC")
    }
}

/// Ajuda: o mesmo texto do docs/COMO-FUNCIONA.md.
struct HelpView: View {
    @State private var selection: String? = HelpContent.sections.first?.id

    var body: some View {
        NavigationSplitView {
            List(HelpContent.sections, selection: $selection) { s in
                Label(s.title, systemImage: s.icon).tag(s.id)
            }
            .navigationSplitViewColumnWidth(min: 200, ideal: 230)
        } detail: {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if let s = HelpContent.sections.first(where: { $0.id == selection }) {
                        Label(s.title, systemImage: s.icon).font(.title2.bold())
                        ForEach(s.paragraphs, id: \.self) { p in
                            Text(p).font(.body).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                        }
                    }
                    Divider().padding(.vertical, 6)
                    Text(HelpContent.intro).font(.callout).foregroundStyle(.secondary)
                    HStack {
                        Link("Guia de instalação", destination: URL(string: AppInfo.repoURL + "/blob/main/docs/INSTALAR.md")!)
                        Link("Como ajudar a validar", destination: URL(string: AppInfo.repoURL + "/blob/main/docs/VALIDACAO.md")!)
                    }
                    .font(.caption)
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}
#endif
