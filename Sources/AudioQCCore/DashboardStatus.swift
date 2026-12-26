import Foundation

/// O que o painel no celular mostra (JSON servido em /api/status). Só leitura.
public struct DashboardStatus: Codable, Sendable {
    public struct Step: Codable, Sendable {
        public var severity: String
        public var problem: String
        public var action: String
        public var check: String?
        /// Ajustes na mesa ("X32: Low Mid (2): Freq ~280 Hz…") e estado atual dos canais citados.
        public var mixer: [String]
    }
    /// Canal da mesa com problema (aba "Problemas" do celular: para ler de longe e agir/avisar pelo talkback).
    public struct Issue: Codable, Sendable {
        public var id: String
        public var severity: String        // "warning" | "critical"
        public var channel: String         // "Canal 4 'BAIXO'"
        public var emoji: String
        public var title: String
        public var action: String
        public var mixer: String?          // ajuste no vocabulário da mesa
        /// Há quanto tempo o problema aparece (preenchido pelo app).
        public var sinceSeconds: Double?
    }

    public struct Channel: Codable, Sendable {
        public var number: Int
        /// "7", "A7" (Aux In 7) ou "LR".
        public var short: String
        public var name: String
        public var muted: Bool
        public var meterDB: Double
        public var peakDB: Double
        public var compGRDB: Double?
        public var summary: String
        public var role: String?
        public var selected: Bool
        /// Tudo o que está ativo no canal e dicas para ele (já no vocabulário da mesa).
        public var details: [String]
        public var tips: [String]
    }

    public var app = "AudioQC"
    public var updatedAt: Date
    public var running: Bool
    public var source: String
    /// "ok" | "info" | "warning" | "critical"
    public var status: String
    public var headline: String
    public var volumeText: String?
    public var targetLUFS: Double
    public var momentaryLUFS: Double?
    public var shortTermLUFS: Double?
    public var integratedLUFS: Double?
    public var truePeakDBTP: Double?
    public var lraLU: Double?
    public var steps: [Step]
    public var fine: [String]
    public var mixerName: String?
    public var mixerConnected: Bool
    public var channels: [Channel]
    public var mainSummary: String?
    public var selectedChannel: Int?
    public var issues: [Issue] = []
    /// Telas completas da interface web (RTA, Técnico, Referência, Instrumentos). Opcional.
    public var detail: DashboardDetail? = nil

    static func finite(_ v: Double?) -> Double? {
        guard let v, v.isFinite, v > -200 else { return nil }
        return (v * 10).rounded() / 10
    }

    /// Monta o painel a partir do que o app já calcula.
    public static func make(running: Bool, source: String, meter: MeterSnapshot?, summary: OperatorSummary?,
                            target: LoudnessTarget, mixer: MixerProfile, x32: X32State?, now: Date = Date()) -> DashboardStatus {
        let x = (x32?.isConnectedRecently ?? false) ? x32 : nil
        var volumeText: String?
        if let m = meter, running {
            let v = m.shortTermLUFS
            if v.isFinite && v > -60 {
                let d = v - target.integratedLUFS
                let word = abs(d) <= target.toleranceLU + 1 ? "bom" : d < 0 ? "baixo" : "alto"
                volumeText = String(format: "Volume agora: %@ (%.0f; o ideal é perto de %.0f)", word, v, target.integratedLUFS)
            } else {
                volumeText = "Sem som chegando"
            }
        }
        let steps: [Step] = (summary?.steps ?? []).map { s in
            var lines: [String] = []
            if let eq = s.eq { lines.append("\(mixer.shortName): \(mixer.setting(eq).what)") }
            if let d = s.dyn { lines.append("\(mixer.shortName): \(mixer.setting(d).what)") }
            if let x, let ch = s.eq?.channel ?? s.dyn?.channel, !ch.hasPrefix("Canal"), !ch.hasPrefix("MAIN") {
                for c in x.channels(for: ch).prefix(3) { lines.append("Na mesa agora — \(c.label): \(c.summary)") }
            }
            return Step(severity: s.severity.rawValue, problem: s.problem, action: s.text, check: s.check, mixer: lines)
        }
        let channels: [Channel] = (x?.allChannels ?? []).filter { !$0.name.isEmpty || !$0.muted }.map { c in
            Channel(number: c.number, short: c.shortNumber, name: c.name.isEmpty ? c.label : c.name, muted: c.muted,
                    meterDB: (max(-90, c.meterDB) * 10).rounded() / 10, peakDB: (max(-90, c.peakHoldDB) * 10).rounded() / 10,
                    compGRDB: c.compOn ? (c.compGRDB * 10).rounded() / 10 : nil, summary: c.summary,
                    role: x?.role(of: c)?.label, selected: x?.selectedChannel == c.number,
                    details: ChannelAdvisor.details(c),
                    tips: ChannelAdvisor.tips(c, in: x).map { tip in
                        var s = tip.title + " — " + tip.detail
                        if let eq = tip.eq { s += " [\(mixer.shortName): \(mixer.setting(eq).what)]" }
                        if let d = tip.dyn { s += " [\(mixer.shortName): \(mixer.setting(d).what)]" }
                        return s
                    })
        }
        return DashboardStatus(
            updatedAt: now, running: running, source: source,
            status: running ? (summary?.status ?? .ok).rawValue : "ok",
            headline: running ? (summary?.headline ?? "Medindo…") : "Medição parada no computador",
            volumeText: volumeText, targetLUFS: target.integratedLUFS,
            momentaryLUFS: finite(meter?.momentaryLUFS), shortTermLUFS: finite(meter?.shortTermLUFS),
            integratedLUFS: finite(meter?.integratedLUFS), truePeakDBTP: finite(meter?.maxTruePeakDBTP),
            lraLU: finite(meter?.loudnessRangeLU),
            steps: running ? steps : [], fine: running ? (summary?.fine ?? []) : [],
            mixerName: mixer.id == MixerProfile.generic.id ? nil : mixer.name,
            mixerConnected: x != nil, channels: channels, mainSummary: x?.main.summary, selectedChannel: x?.selectedChannel,
            issues: x.map { issues($0, mixer: mixer) } ?? [])
    }

    /// Problemas por canal (só os importantes: aviso e crítico), do mais grave para o menos.
    public static func issues(_ x: X32State, mixer: MixerProfile) -> [Issue] {
        var out: [Issue] = []
        for c in x.allChannels + [x.main] where c.number == 0 || !c.name.isEmpty || !c.muted {
            if c.number > 0 && c.muted { continue }
            for t in ChannelAdvisor.tips(c, in: x) where t.severity >= .warning {
                var m: String?
                if let eq = t.eq { m = "\(mixer.shortName): \(mixer.setting(eq).what)" }
                if let d = t.dyn { m = "\(mixer.shortName): \(mixer.setting(d).what)" }
                out.append(Issue(id: "\(c.number)|\(t.title)", severity: t.severity.rawValue, channel: c.label,
                                 emoji: c.number == 0 ? "🔊" : x.role(of: c)?.emoji ?? "🎚",
                                 title: t.title, action: t.detail, mixer: m, sinceSeconds: nil))
            }
        }
        // críticos primeiro; depois por número (canais 1–32, Aux In, master por último)
        func num(_ i: Issue) -> Int { let n = Int(i.id.split(separator: "|").first ?? "") ?? 0; return n == 0 ? 999 : n }
        return out.sorted { ($0.severity == "critical" ? 0 : 1, num($0), $0.title) < ($1.severity == "critical" ? 0 : 1, num($1), $1.title) }
    }

    public func json() -> Data {
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        enc.outputFormatting = [.sortedKeys]
        return (try? enc.encode(self)) ?? Data("{}".utf8)
    }
}
