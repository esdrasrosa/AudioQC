#if os(macOS)
import SwiftUI
import AudioQCCore

func statusColor(_ s: Severity) -> Color {
    switch s {
    case .ok, .info: return .green
    case .warning: return .orange
    case .critical: return .red
    }
}

func statusDot(_ s: Severity) -> String {
    switch s {
    case .ok, .info: return "🟢"
    case .warning: return "🟡"
    case .critical: return "🔴"
    }
}

/// Tela para quem opera a live: semáforo, uma frase e os passos "faça agora".
struct OperatorView: View {
    @EnvironmentObject var model: AppModel
    var maxStepsHeight: CGFloat = 260

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            statusCard
            if let sum = model.operatorSummary, !sum.steps.isEmpty {
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(Array(sum.steps.enumerated()), id: \.offset) { n, step in
                            StepRow(number: n + 1, step: step)
                        }
                    }
                }
                .frame(maxHeight: maxStepsHeight)
            }
            if let fine = model.operatorSummary?.fine, !fine.isEmpty {
                Label("Não mexa: " + fine.joined(separator: " · "), systemImage: "hand.raised")
                    .font(.caption).foregroundStyle(.secondary)
            }
            referenceBar
        }
    }

    private var statusCard: some View {
        let sum = model.operatorSummary
        let status = sum?.status ?? .ok
        let m = model.meter
        return HStack(alignment: .center, spacing: 12) {
            Circle().fill(model.isRunning ? statusColor(status) : .gray)
                .frame(width: 22, height: 22)
                .shadow(color: statusColor(status).opacity(0.6), radius: model.isRunning ? 6 : 0)
            VStack(alignment: .leading, spacing: 2) {
                Text(model.isRunning ? (sum?.headline ?? "Medindo…") : "Parado — clique em ⏺ para começar")
                    .font(.headline).fixedSize(horizontal: false, vertical: true)
                if let m, model.isRunning {
                    Text(volumeSentence(m)).font(.subheadline).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10).fill(statusColor(status).opacity(model.isRunning ? 0.12 : 0.04)))
    }

    /// "Volume: bom (−14,2) · alvo −15" em palavras.
    private func volumeSentence(_ m: MeterSnapshot) -> String {
        let t = model.target
        let v = m.shortTermLUFS
        guard v.isFinite, v > -60 else { return "Sem som chegando" }
        let d = v - t.integratedLUFS
        let word = abs(d) <= t.toleranceLU + 1 ? "bom" : d < 0 ? "baixo" : "alto"
        return String(format: "Volume agora: %@ (%.0f, o ideal é perto de %.0f)", word, v, t.integratedLUFS)
    }

    private var referenceBar: some View {
        HStack(spacing: 6) {
            Image(systemName: "bookmark")
            if let r = model.reference {
                Text("Comparando com: \(r.name)").lineLimit(1)
            } else {
                Text("Sem live de referência").foregroundStyle(.secondary)
            }
            Spacer()
            SaveReferenceButton()
        }
        .font(.caption)
    }
}

struct StepRow: View {
    let number: Int
    let step: OperatorSummary.Step
    @State private var showWhy = false

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Text("\(number)")
                .font(.system(size: 15, weight: .bold, design: .rounded))
                .frame(width: 26, height: 26)
                .background(Circle().fill(statusColor(step.severity).opacity(0.2)))
            VStack(alignment: .leading, spacing: 4) {
                Text(step.problem).font(.callout.weight(.semibold))
                Text(step.text).font(.callout).fixedSize(horizontal: false, vertical: true)
                if let c = step.check {
                    Label(c, systemImage: "checkmark.circle").font(.caption).foregroundStyle(.green)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Button(showWhy ? "Ocultar detalhe técnico" : "Por quê?") { showWhy.toggle() }
                    .buttonStyle(.link).font(.caption2)
                if showWhy {
                    Text(step.why).font(.caption2).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

/// Salva o som atual como referência ("é assim que deve soar").
struct SaveReferenceButton: View {
    @EnvironmentObject var model: AppModel
    @State private var asking = false
    @State private var name = ""
    @State private var message: String?

    var body: some View {
        Menu("Referência") {
            Button("Salvar som atual como referência…") {
                name = "Live boa \(Date().formatted(date: .abbreviated, time: .omitted))"
                asking = true
            }
            .disabled(model.spectrum == nil)
            if model.reference != nil {
                Button("Remover referência") { model.clearReference() }
            }
        }
        .menuStyle(.borderlessButton).fixedSize()
        .alert("Salvar referência", isPresented: $asking) {
            TextField("Nome", text: $name)
            Button("Salvar") { message = model.saveReference(name: name) }
            Button("Cancelar", role: .cancel) {}
        } message: {
            Text("Use num trecho em que o som está BOM (pelo menos 30 s tocando). Depois o app compara a live com ele e diz o que está a mais ou a menos (graves, voz, agudos).")
        }
        .alert(message ?? "", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("OK") { message = nil }
        }
    }
}
#endif
