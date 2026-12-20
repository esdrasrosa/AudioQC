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
            if model.referenceBusy {
                ProgressView().controlSize(.small)
                Text(model.referenceStatus ?? "Analisando referência…").lineLimit(1)
            } else if let r = model.reference {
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
    @EnvironmentObject var model: AppModel
    let number: Int
    let step: OperatorSummary.Step
    @State private var showWhy = false
    @State private var showWhere = false

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Text("\(number)")
                .font(.system(size: 15, weight: .bold, design: .rounded))
                .frame(width: 26, height: 26)
                .background(Circle().fill(statusColor(step.severity).opacity(0.2)))
            VStack(alignment: .leading, spacing: 4) {
                Text(step.problem).font(.callout.weight(.semibold))
                Text(step.text).font(.callout).fixedSize(horizontal: false, vertical: true)
                ForEach(mixerLines, id: \.what) { line in
                    VStack(alignment: .leading, spacing: 2) {
                        Label {
                            Text(model.mixer.shortName + ": ").bold() + Text(line.what)
                        } icon: { Image(systemName: line.icon) }
                        .font(.callout)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(6)
                        .background(RoundedRectangle(cornerRadius: 6).fill(Color.accentColor.opacity(0.08)))
                        if showWhere {
                            Text("Onde: " + line.howTo).font(.caption).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                ForEach(liveChannels, id: \.number) { c in
                    Label {
                        Text("Na mesa agora — \(c.label): ").bold() + Text(c.summary)
                    } icon: { Image(systemName: "dot.radiowaves.left.and.right") }
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                }
                if !mixerLines.isEmpty {
                    Button(showWhere ? "Ocultar caminho na mesa" : "Onde fica isso na \(model.mixer.shortName)?") { showWhere.toggle() }
                        .buttonStyle(.link).font(.caption2)
                }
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

extension StepRow {
    struct MixerLine { let icon: String; let what: String; let howTo: String }
    /// Canais da X32 conectada que essa dica cita (até 3).
    var liveChannels: [X32Channel] {
        let ch = step.eq?.channel ?? step.dyn?.channel
        guard let ch, !ch.hasPrefix("Canal"), !ch.hasPrefix("MAIN") else { return [] }
        return Array(model.mixerChannels(for: ch).prefix(3))
    }

    var mixerLines: [MixerLine] {
        var out: [MixerLine] = []
        if let eq = step.eq {
            let s = model.mixer.setting(eq)
            out.append(MixerLine(icon: "slider.vertical.3", what: s.what, howTo: s.howTo))
        }
        if let d = step.dyn {
            let s = model.mixer.setting(d)
            out.append(MixerLine(icon: "waveform.path.ecg", what: s.what, howTo: s.howTo))
        }
        return out
    }
}

/// Referência: som atual, arquivo de áudio ou link ("é assim que deve soar").
struct SaveReferenceButton: View {
    @EnvironmentObject var model: AppModel
    @State private var asking = false
    @State private var askingLink = false
    @State private var name = ""
    @State private var link = ""
    @State private var message: String?

    var body: some View {
        Menu("Referência") {
            Button("Salvar som atual como referência…") {
                name = "Live boa \(Date().formatted(date: .abbreviated, time: .omitted))"
                asking = true
            }
            .disabled(model.spectrum == nil)
            Button("Carregar arquivo de áudio…") { model.chooseReferenceFile() }
            Button("Carregar de um link (YouTube)…") { link = ""; askingLink = true }
            if model.reference != nil {
                Divider()
                Button("Remover referência") { model.clearReference() }
            }
        }
        .menuStyle(.borderlessButton).fixedSize()
        .disabled(model.referenceBusy)
        .alert("Salvar referência", isPresented: $asking) {
            TextField("Nome", text: $name)
            Button("Salvar") { message = model.saveReference(name: name) }
            Button("Cancelar", role: .cancel) {}
        } message: {
            Text("Use num trecho em que o som está BOM (pelo menos 30 s tocando). Depois o app compara a live com ele e diz o que está a mais ou a menos (graves, voz, agudos).")
        }
        .alert("Referência por link", isPresented: $askingLink) {
            TextField("https://www.youtube.com/watch?v=…", text: $link)
            Button("Carregar") { model.importReference(link: link) }
            Button("Cancelar", role: .cancel) {}
        } message: {
            Text("Cole o link de uma live ou música que soa como você quer. O app baixa só o áudio (precisa do yt-dlp: brew install yt-dlp) e analisa até 20 minutos.")
        }
        .alert(message ?? "", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("OK") { message = nil }
        }
    }
}

/// Barras "agora × referência" por região, com o que fazer.
struct ReferenceCompareView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if model.referenceBusy {
                HStack { ProgressView().controlSize(.small); Text(model.referenceStatus ?? "Analisando…").font(.caption) }
            } else if let st = model.referenceStatus {
                Text(st).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            ForEach(model.referenceReading, id: \.self) { line in
                Text("• " + line).font(.caption).fixedSize(horizontal: false, vertical: true)
            }
            if let ref = model.reference, let s = model.spectrum {
                if s.ltasSeconds < 15 {
                    Text("Deixe a live tocar uns 15 s para comparar com '\(ref.name)'.").font(.caption).foregroundStyle(.secondary)
                } else {
                    Text("Agora × referência").font(.subheadline.bold()).padding(.top, 4)
                    ForEach(ref.compare(s), id: \.region) { d in row(d) }
                    Text("Barra para a direita = mais forte que na referência. Até ±3 dB é normal.")
                        .font(.caption2).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func row(_ d: RegionDelta) -> some View {
        let region = FrequencyRegion.all.first { $0.name == d.region }
        let v = max(-12, min(12, d.deltaDB))
        let color: Color = abs(d.deltaDB) < 3 ? .green : abs(d.deltaDB) < 5 ? .orange : .red
        return VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(region?.label ?? d.region).font(.caption).lineLimit(1)
                Spacer()
                Text(String(format: "%+.0f dB", d.deltaDB)).font(.caption.monospacedDigit()).foregroundStyle(color)
            }
            GeometryReader { g in
                let mid = g.size.width / 2
                let w = mid * CGFloat(abs(v) / 12)
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 2).fill(Color.secondary.opacity(0.15))
                    Rectangle().fill(Color.secondary.opacity(0.5)).frame(width: 1).offset(x: mid)
                    RoundedRectangle(cornerRadius: 2).fill(color)
                        .frame(width: max(2, w)).offset(x: v >= 0 ? mid : mid - w)
                }
            }
            .frame(height: 6)
            if abs(d.deltaDB) >= 3, let region {
                Text("→ " + (d.deltaDB > 0 ? region.fixTooMuch : region.fixTooLittle).capitalizedFirstLetter)
                    .font(.caption2).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

extension String {
    var capitalizedFirstLetter: String { prefix(1).uppercased() + dropFirst() }
}
#endif
