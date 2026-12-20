#if os(macOS)
import SwiftUI
import AudioQCCore

func fmt(_ x: Double?, _ digits: Int = 1, unit: String = "") -> String {
    guard let x, x.isFinite, x > -150 else { return "—" }
    return String(format: "%.\(digits)f", x) + (unit.isEmpty ? "" : " \(unit)")
}

/// Cor relativa ao alvo: verde dentro da tolerância, amarelo perto, vermelho longe.
func targetColor(_ v: Double, target: Double, tol: Double) -> Color {
    guard v.isFinite else { return .secondary }
    let d = abs(v - target)
    return d <= tol ? .green : d <= tol + 3 ? .yellow : .orange
}

struct Tile: View {
    let title: String
    let value: String
    var unit: String = ""
    var color: Color = .primary
    var help: String = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption2).foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(value).font(.system(size: 18, weight: .semibold, design: .rounded)).monospacedDigit().foregroundStyle(color)
                Text(unit).font(.caption2).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(6)
        .background(RoundedRectangle(cornerRadius: 6).fill(.quaternary.opacity(0.5)))
        .help(help)
    }
}

/// Barra horizontal de loudness (−40…0 LUFS) com marcador do alvo.
struct LoudnessBar: View {
    let label: String
    let value: Double
    let target: Double
    let tolerance: Double
    var range: ClosedRange<Double> = -40...0
    var body: some View {
        HStack(spacing: 6) {
            Text(label).font(.caption.monospaced()).frame(width: 16, alignment: .leading)
            GeometryReader { g in
                let w = g.size.width
                let x = { (v: Double) in CGFloat((min(max(v, range.lowerBound), range.upperBound) - range.lowerBound) / (range.upperBound - range.lowerBound)) * w }
                ZStack(alignment: .leading) {
                    Capsule().fill(.quaternary)
                    if value.isFinite {
                        Capsule().fill(targetColor(value, target: target, tol: tolerance).gradient)
                            .frame(width: max(2, x(value)))
                    }
                    Rectangle().fill(.primary).frame(width: 2).offset(x: x(target) - 1)
                }
            }
            .frame(height: 10)
            Text(fmt(value)).font(.caption.monospacedDigit()).frame(width: 44, alignment: .trailing)
        }
    }
}

/// Medidor de correlação −1…+1.
struct CorrelationMeter: View {
    let value: Double
    var body: some View {
        VStack(spacing: 2) {
            GeometryReader { g in
                let w = g.size.width
                ZStack(alignment: .leading) {
                    LinearGradient(colors: [.red, .yellow, .green], startPoint: .leading, endPoint: .trailing)
                        .opacity(0.25).clipShape(Capsule())
                    Rectangle().fill(.secondary).frame(width: 1).offset(x: w / 2)
                    Circle().fill(value < 0 ? Color.red : value < 0.3 ? .yellow : .green)
                        .frame(width: 10, height: 10)
                        .offset(x: CGFloat((value + 1) / 2) * (w - 10))
                }
            }
            .frame(height: 10)
            HStack {
                Text("−1").font(.system(size: 8))
                Spacer()
                Text("Correlação \(fmt(value, 2))").font(.caption2.monospacedDigit())
                Spacer()
                Text("+1").font(.system(size: 8))
            }.foregroundStyle(.secondary)
        }
    }
}

/// Gráfico dos últimos 30 s: Short-term (linha cheia), Momentary (fina) e alvo.
struct HistoryGraph: View {
    let history: [MetricSample]
    let target: Double
    var seconds: Double = 30
    var body: some View {
        Canvas { ctx, size in
            let lo = -45.0, hi = 0.0
            func y(_ v: Double) -> CGFloat { CGFloat(1 - (min(max(v, lo), hi) - lo) / (hi - lo)) * size.height }
            for db in stride(from: -40.0, through: -10, by: 10) {
                var p = Path(); p.move(to: .init(x: 0, y: y(db))); p.addLine(to: .init(x: size.width, y: y(db)))
                ctx.stroke(p, with: .color(.secondary.opacity(0.15)), lineWidth: 0.5)
            }
            var t = Path(); t.move(to: .init(x: 0, y: y(target))); t.addLine(to: .init(x: size.width, y: y(target)))
            ctx.stroke(t, with: .color(.green.opacity(0.7)), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
            guard let last = history.last?.t else { return }
            let start = last - seconds
            func x(_ tt: Double) -> CGFloat { CGFloat((tt - start) / seconds) * size.width }
            for (key, width, color) in [(\MetricSample.momentary, 0.8, Color.blue.opacity(0.5)), (\MetricSample.shortTerm, 1.8, Color.accentColor)] {
                var p = Path(); var started = false
                for h in history where h.t >= start {
                    let v = h[keyPath: key]
                    guard v.isFinite else { started = false; continue }
                    let pt = CGPoint(x: x(h.t), y: y(v))
                    if started { p.addLine(to: pt) } else { p.move(to: pt); started = true }
                }
                ctx.stroke(p, with: .color(color), lineWidth: width)
            }
            // marca picos acima de −1 dBTP
            for h in history where h.t >= start && h.truePeak > -1 {
                ctx.fill(Path(ellipseIn: CGRect(x: x(h.t) - 2, y: 1, width: 4, height: 4)), with: .color(.red))
            }
        }
        .background(RoundedRectangle(cornerRadius: 6).fill(.quaternary.opacity(0.35)))
    }
}
#endif
