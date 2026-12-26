#if os(macOS)
import Foundation
import SwiftUI
import AppKit
import AudioQCCore
import AudioQCAI

extension AppModel {
    var demucs: DemucsRunner { DemucsRunner(model: settings.demucsSixStems ? "htdemucs_6s" : "htdemucs") }

    /// Separa os últimos 30 s em voz/bateria/baixo/outros (Demucs) e mede cada um.
    func analyzeInstruments(seconds: Double = 30) {
        guard !stemBusy else { return }
        let runner = demucs
        guard runner.isInstalled else { stemStatus = DemucsRunner.installHint; return }
        guard let grabbed = engine.withAnalyzer({ a in (a.recentAudio(seconds: seconds), a.sampleRate, a.channelCount) }) else {
            stemStatus = "Inicie a captura e deixe tocar uns 30 s de música."
            return
        }
        let (audio, rate, chs) = grabbed
        guard Double(audio.left.count) >= rate * 10 else {
            stemStatus = "Pouco áudio ainda: deixe tocar pelo menos 10 s (ideal 30 s)."
            return
        }
        stemBusy = true
        let started = Date()
        stemStatus = String(format: "Separando %.0f s de áudio em voz, bateria, baixo e outros… (no Mac Intel leva ~1 min)",
                            Double(audio.left.count) / rate)
        Task.detached(priority: .userInitiated) {
            let result = Result { try runner.analyze(left: audio.left, right: chs == 2 ? audio.right : nil, sampleRate: rate) }
            await MainActor.run {
                self.stemBusy = false
                switch result {
                case .success(let r):
                    self.stemReport = r
                    self.stemStatus = String(format: "Instrumentos medidos às %@ (levou %.0f s).",
                                             r.createdAt.formatted(date: .omitted, time: .shortened),
                                             Date().timeIntervalSince(started))
                case .failure(let e):
                    self.stemStatus = e.localizedDescription
                }
            }
        }
    }

    /// Abre o Terminal rodando o instalador do Demucs que vai dentro do app.
    func installDemucs() {
        guard let script = Bundle.main.url(forResource: "install-demucs", withExtension: "sh") else {
            stemStatus = DemucsRunner.installHint
            return
        }
        let dir = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".audioqc")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let cmd = dir.appendingPathComponent("instalar-demucs.command")
        let text = """
        #!/bin/bash
        clear
        echo "Instalando o Demucs para o AudioQC (≈1 GB, alguns minutos)…"
        echo
        bash '\(script.path.replacingOccurrences(of: "'", with: "'\\''"))'
        echo
        read -p "Terminou. Volte ao AudioQC e clique em 'Analisar instrumentos'. (Enter fecha esta janela) "
        """
        do {
            try text.write(to: cmd, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: cmd.path)
            NSWorkspace.shared.open(cmd)
            stemStatus = "O instalador abriu no Terminal. Quando ele disser '✅ Demucs pronto', volte aqui."
        } catch {
            stemStatus = "Não consegui abrir o instalador: \(error.localizedDescription)"
        }
    }

    /// Guarda os níveis por instrumento na referência (cria uma com o som atual se não houver).
    func saveStemsToReference() -> String {
        guard let st = stemReport else { return "Rode 'Analisar instrumentos' primeiro." }
        var ref = reference
        if ref == nil, let m = meter, let s = spectrum, s.ltasSeconds >= 20 {
            ref = MixReference(name: "Live boa \(Date().formatted(date: .abbreviated, time: .shortened))",
                               kind: settings.kind, meter: m, spectrum: s)
        }
        guard var r = ref else { return "Deixe tocar pelo menos 30 s antes de salvar a referência." }
        r.stemsRelativeLU = st.relativeLevels
        do {
            try r.save(to: Self.referenceURL)
            reference = r
            return "Níveis de voz, bateria, baixo e outros salvos na referência '\(r.name)'."
        } catch {
            return "Erro ao salvar: \(error.localizedDescription)"
        }
    }
}

/// Barras por instrumento + botão de análise.
struct InstrumentsView: View {
    @EnvironmentObject var model: AppModel
    @State private var message: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !model.demucs.isInstalled {
                Text("Para separar os instrumentos, o AudioQC usa o Demucs, que precisa ser instalado uma vez (≈1 GB, alguns minutos, precisa de internet só nessa hora).")
                    .font(.caption).fixedSize(horizontal: false, vertical: true)
                Button { model.installDemucs() } label: { Label("Instalar Demucs (abre o Terminal)", systemImage: "arrow.down.circle") }
            }
            Toggle("Separar também guitarra e piano (mais lento)", isOn: $model.settings.demucsSixStems)
                .font(.caption)
            DisclosureGroup("DE/PARA: em que canal está cada instrumento") { ChannelMapView() }
                .font(.caption)
            HStack {
                Button {
                    model.analyzeInstruments()
                } label: {
                    Label("Analisar instrumentos (últimos 30 s)", systemImage: "waveform.badge.magnifyingglass")
                }
                .disabled(model.stemBusy || !model.isRunning || !model.demucs.isInstalled)
                if model.stemBusy { ProgressView().controlSize(.small) }
                Spacer()
            }
            if let st = model.stemStatus {
                Text(st).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
            if let r = model.stemReport {
                let ref = model.reference?.stemLevels
                ForEach(r.stems.filter { $0.loudnessLUFS.isFinite || $0.kind != .guitar && $0.kind != .piano }) { s in
                    bar(s, ref: ref?[s.kind.rawValue])
                    if let l = model.channelLinker,
                       let d = l.describe(l.channelNumbers(for: s.kind.roles(separatedGuitarPiano: r.stem(.guitar) != nil))) {
                        Text("→ " + d).font(.caption2).foregroundStyle(.secondary).padding(.leading, 4)
                    }
                }
                if let vta = r.vocalToAccompanimentLU {
                    Text(String(format: "Voz em relação à banda: %+.1f dB %@", vta,
                                vta < -3 ? "(voz enterrada)" : vta > 4 ? "(voz bem na frente)" : "(equilibrado)"))
                        .font(.caption)
                }
                Text("Barra = quanto o instrumento sozinho soa perto da mix inteira. ◆ = nível na referência. A separação não é perfeita: diferenças de até 2 dB são iguais.")
                    .font(.caption2).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Button("Este som está bom: guardar estes níveis na referência") { message = model.saveStemsToReference() }
                    .font(.caption)
            } else if !model.stemBusy {
                Text("Separa a música em voz, bateria, baixo e outros com o Demucs (no seu Mac, sem internet) e diz qual está alto ou baixo demais.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .alert(message ?? "", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("OK") { message = nil }
        }
    }

    private func bar(_ s: StemMetrics, ref: Double?) -> some View {
        // escala: −24 LU (quase nada) … 0 LU (tão alto quanto a mix)
        func x(_ v: Double, _ w: CGFloat) -> CGFloat { w * CGFloat(max(0, min(1, (v + 24) / 24))) }
        let v = s.relativeToMixLU
        let d = ref.map { v - $0 }
        let color: Color = d.map { abs($0) < 2.5 ? .green : abs($0) < 4 ? .orange : .red } ?? .accentColor
        return VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(s.kind.shortLabel).font(.caption.bold())
                if s.activity < 0.2 { Text("(quase não toca)").font(.caption2).foregroundStyle(.secondary) }
                Spacer()
                Text(v.isFinite ? String(format: "%.1f dB", v) : "—").font(.caption.monospacedDigit())
                if let d { Text(String(format: "(%+.0f vs ref.)", d)).font(.caption2.monospacedDigit()).foregroundStyle(color) }
            }
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 3).fill(Color.secondary.opacity(0.15))
                    RoundedRectangle(cornerRadius: 3).fill(color).frame(width: v.isFinite ? max(2, x(v, g.size.width)) : 0)
                    if let ref {
                        Image(systemName: "diamond.fill").font(.system(size: 8))
                            .offset(x: x(ref, g.size.width) - 4)
                    }
                }
            }
            .frame(height: 8)
        }
    }
}
#endif
