#if os(macOS)
import SwiftUI
import AudioQCCore

/// RTA de 1/3 de oitava: barras = instantâneo (Mid), linhas = LTAS de L (azul) e R (vermelho).
struct RTAView: View {
    let spectrum: SpectrumSnapshot?
    var showLR = true
    var range: ClosedRange<Double> = -90...0
    /// Ajustes sugeridos (desenhados como faixas com seta ▲▼).
    var hints: [EQHint] = []
    /// Mesa: mostra as zonas das bandas e o nome da banda em cada alerta.
    var mixer: MixerProfile? = nil

    var body: some View {
        Canvas { ctx, size in
            guard let s = spectrum else { return }
            let n = thirdOctaveCenters.count
            let bw = size.width / CGFloat(n)
            func y(_ v: Double) -> CGFloat {
                CGFloat(1 - (min(max(v, range.lowerBound), range.upperBound) - range.lowerBound) / (range.upperBound - range.lowerBound)) * size.height
            }
            for db in stride(from: range.lowerBound + 10, to: range.upperBound, by: 10) {
                var p = Path(); p.move(to: .init(x: 0, y: y(db))); p.addLine(to: .init(x: size.width, y: y(db)))
                ctx.stroke(p, with: .color(.secondary.opacity(0.12)), lineWidth: 0.5)
            }
            for i in 0..<n where thirdOctaveCenters[i] < s.sampleRate / 2 {
                let v = s.rtaMid[i]
                let rect = CGRect(x: CGFloat(i) * bw + 1, y: y(v), width: bw - 2, height: size.height - y(v))
                ctx.fill(Path(roundedRect: rect, cornerRadius: 1.5), with: .color(.accentColor.opacity(0.55)))
            }
            func line(_ vals: [Double], _ color: Color) {
                var p = Path()
                for i in 0..<n where thirdOctaveCenters[i] < s.sampleRate / 2 {
                    let pt = CGPoint(x: (CGFloat(i) + 0.5) * bw, y: y(vals[i]))
                    if i == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
                }
                ctx.stroke(p, with: .color(color), lineWidth: 1.4)
            }
            if showLR {
                line(s.ltasLeft, .blue)
                line(s.ltasRight, .red)
            } else {
                line(s.ltasMid, .orange)
            }
            // posição horizontal de uma frequência (mesma escala das barras de 1/3 oit)
            func xf(_ hz: Double) -> CGFloat {
                let idx = 3 * log2(max(10, hz) / thirdOctaveCenters[0])
                return min(size.width, max(0, (CGFloat(idx) + 0.5) * bw))
            }
            if let mixer {
                for (k, b) in mixer.bands.enumerated() {
                    let x0 = xf(b.typicalLowHz), x1 = xf(b.typicalHighHz)
                    if k % 2 == 0 {
                        ctx.fill(Path(CGRect(x: x0, y: 0, width: x1 - x0, height: size.height)), with: .color(.secondary.opacity(0.06)))
                    }
                    let label = b.sweepable ? b.name : "\(b.name) (\(Int(b.minHz)) Hz)"
                    ctx.draw(Text(label).font(.system(size: 8)).foregroundColor(.secondary),
                             at: CGPoint(x: (x0 + x1) / 2, y: 7))
                }
            }
            for h in hints {
                let r = h.affectedRange
                let x0 = xf(r.lowerBound), x1 = xf(r.upperBound)
                let cut = h.filter == .highPass || h.gainDB < 0
                let color: Color = cut ? .red : .green
                ctx.fill(Path(roundedRect: CGRect(x: x0, y: 14, width: max(6, x1 - x0), height: size.height - 28), cornerRadius: 4),
                         with: .color(color.opacity(0.13)))
                let cx = h.filter == .highPass ? xf(h.frequencyHz) : (x0 + x1) / 2
                let txt = h.filter == .highPass ? "◀ HPF \(Int(h.frequencyHz)) Hz"
                    : String(format: "%@ %@%.0f dB", cut ? "▼" : "▲", cut ? "−" : "+", abs(h.gainDB))
                var line = Path(); line.move(to: .init(x: cx, y: 14)); line.addLine(to: .init(x: cx, y: size.height - 14))
                ctx.stroke(line, with: .color(color.opacity(0.7)), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                ctx.draw(Text(txt).font(.system(size: 10, weight: .bold)).foregroundColor(color),
                         at: CGPoint(x: min(max(cx, 34), size.width - 34), y: 24))
                if let mixer, h.filter != .highPass {
                    ctx.draw(Text(mixer.band(for: h.frequencyHz).name).font(.system(size: 8)).foregroundColor(color),
                             at: CGPoint(x: min(max(cx, 34), size.width - 34), y: 36))
                }
            }
            for (i, label) in [(1, "25"), (7, "100"), (17, "1k"), (27, "10k")] where i < n {
                ctx.draw(Text(label).font(.system(size: 8)).foregroundColor(.secondary),
                         at: CGPoint(x: (CGFloat(i) + 0.5) * bw, y: size.height - 5))
            }
        }
        .background(RoundedRectangle(cornerRadius: 6).fill(.quaternary.opacity(0.35)))
    }
}

/// Balanço tonal por região (relativo à energia total).
struct TonalBalanceView: View {
    let balance: TonalBalance
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            ForEach(balance.regions, id: \.name) { r in
                HStack(spacing: 6) {
                    Text(r.name).font(.caption2).frame(width: 78, alignment: .leading)
                    GeometryReader { g in
                        let frac = CGFloat(max(0, min(1, (r.relativeDB + 40) / 40)))
                        Capsule().fill(.teal.gradient).frame(width: max(2, frac * g.size.width))
                    }.frame(height: 6)
                    Text(fmt(r.relativeDB)).font(.caption2.monospacedDigit()).frame(width: 36, alignment: .trailing)
                }
            }
            Text("Inclinação \(fmt(balance.tiltDBPerOctave)) dB/oit (rosa = 0; música típica −3 a −4.5)")
                .font(.caption2).foregroundStyle(.secondary)
        }
    }
}
#endif
