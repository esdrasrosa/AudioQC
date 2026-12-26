import Foundation

/// Dados das telas completas da interface web (RTA, Técnico, Referência, Instrumentos, histórico).
/// Fica num bloco à parte do status básico, que continua igual para o painel do celular.
public struct DashboardDetail: Codable, Sendable {
    public struct Hint: Codable, Sendable {
        public var lowHz: Double, highHz: Double, centerHz: Double
        public var gainDB: Double
        public var kind: String          // "cut" | "boost" | "hpf"
        public var band: String?         // banda da mesa ("Low Mid (2)")
    }
    public struct Zone: Codable, Sendable { public var name: String; public var lowHz: Double; public var highHz: Double }
    public struct FindingRow: Codable, Sendable {
        public var severity: String, category: String, title: String, detail: String, suggestion: String
    }
    public struct RefDelta: Codable, Sendable { public var label: String; public var deltaDB: Double; public var fix: String? }
    public struct Reference: Codable, Sendable { public var name: String; public var deltas: [RefDelta] }
    public struct StemItem: Codable, Sendable {
        public var label: String, relativeLU: Double?, activity: Double, refLU: Double?, channel: String?
    }
    public struct Stems: Codable, Sendable {
        public var model: String, seconds: Double, ageSeconds: Double, vocalToAccompanimentLU: Double?
        public var items: [StemItem]
    }

    // medidor
    public var plrDB: Double?
    public var correlation: Double?
    public var balanceDB: Double?
    public var noiseFloorDBFS: Double?
    public var clipEvents: Int
    public var elapsedSeconds: Double
    // espectro
    public var bandsHz: [Double]
    public var rta: [Double]
    public var ltasLeft: [Double]
    public var ltasRight: [Double]
    public var tiltDBPerOctave: Double?
    public var bandwidthKHz: Double?
    public var humHz: Double?
    public var hints: [Hint]
    public var zones: [Zone]
    // listas
    public var findings: [FindingRow]
    public var reference: Reference?
    public var stems: Stems?
    /// [t, M, S] dos últimos 60 s (2 pontos por segundo).
    public var history: [[Double]]
    public var alerts: [String]

    static func r1(_ v: Double) -> Double { v.isFinite ? (v * 10).rounded() / 10 : -120 }
    static func opt(_ v: Double?) -> Double? { guard let v, v.isFinite, v > -200 else { return nil }; return r1(v) }

    public static func make(meter: MeterSnapshot?, spectrum: SpectrumSnapshot?, findings: [Finding],
                            reference: MixReference?, stems: StemReport?, history: [MetricSample],
                            alerts: [AlertEvent], mixer: MixerProfile, linker: ChannelLinker?,
                            now: Date = Date()) -> DashboardDetail {
        var bandsHz: [Double] = [], rta: [Double] = [], l: [Double] = [], r: [Double] = []
        if let s = spectrum {
            for i in thirdOctaveCenters.indices where thirdOctaveCenters[i] < s.sampleRate / 2 {
                bandsHz.append(thirdOctaveCenters[i])
                rta.append(r1(max(-100, s.rtaMid[i])))
                l.append(r1(max(-100, s.ltasLeft[i])))
                r.append(r1(max(-100, s.ltasRight[i])))
            }
        }
        // setas de EQ (sem repetir o mesmo ajuste)
        var seen = Set<String>()
        let hints: [Hint] = findings.compactMap(\.eq).compactMap { h in
            let key = "\(h.filter.rawValue)|\(Int(h.frequencyHz))|\(Int(h.gainDB))"
            guard seen.insert(key).inserted else { return nil }
            let rng = h.affectedRange
            let kind = h.filter == .highPass ? "hpf" : h.gainDB < 0 ? "cut" : "boost"
            return Hint(lowHz: rng.lowerBound, highHz: rng.upperBound, centerHz: h.frequencyHz, gainDB: h.gainDB,
                        kind: kind, band: h.filter == .highPass ? nil : mixer.band(for: h.frequencyHz).name)
        }
        let zones = mixer.id == MixerProfile.generic.id ? [] :
            mixer.bands.map { Zone(name: $0.sweepable ? $0.name : "\($0.name) (\(Int($0.minHz)) Hz)", lowHz: $0.typicalLowHz, highHz: $0.typicalHighHz) }

        var ref: Reference?
        if let reference, let s = spectrum, s.ltasSeconds >= 15 {
            let deltas = reference.compare(s).map { d -> RefDelta in
                let region = FrequencyRegion.all.first { $0.name == d.region }
                let fix = abs(d.deltaDB) >= 3 ? (d.deltaDB > 0 ? region?.fixTooMuch : region?.fixTooLittle) : nil
                return RefDelta(label: region?.label ?? d.region, deltaDB: r1(d.deltaDB), fix: fix)
            }
            ref = Reference(name: reference.name, deltas: deltas)
        }

        var stemsOut: Stems?
        if let st = stems {
            let six = st.stem(.guitar) != nil
            let refLevels = reference?.stemLevels
            let items = st.stems.filter { $0.loudnessLUFS.isFinite || ($0.kind != .guitar && $0.kind != .piano) }.map { m -> StemItem in
                let ch = linker.flatMap { lk in lk.describe(lk.channelNumbers(for: m.kind.roles(separatedGuitarPiano: six))) }
                return StemItem(label: m.kind.shortLabel, relativeLU: opt(m.relativeToMixLU), activity: (m.activity * 100).rounded() / 100,
                                refLU: refLevels?[m.kind.rawValue].map(r1), channel: ch)
            }
            stemsOut = Stems(model: st.model, seconds: st.seconds, ageSeconds: max(0, now.timeIntervalSince(st.createdAt)).rounded(),
                             vocalToAccompanimentLU: opt(st.vocalToAccompanimentLU), items: items)
        }

        // histórico: 2 pontos por segundo, últimos 60 s
        var hist: [[Double]] = []
        if let last = history.last?.t {
            var next = last - 60
            for h in history where h.t >= next {
                hist.append([r1(h.t - last), r1(h.momentary), r1(h.shortTerm)])
                next = h.t + 0.5
            }
        }
        return DashboardDetail(
            plrDB: opt(meter?.plrDB), correlation: meter.map { ($0.averageCorrelation * 100).rounded() / 100 },
            balanceDB: opt(meter?.averageBalanceDB), noiseFloorDBFS: opt(meter?.noiseFloorDBFS),
            clipEvents: meter?.clipEvents ?? 0, elapsedSeconds: (meter?.elapsedSeconds ?? 0).rounded(),
            bandsHz: bandsHz, rta: rta, ltasLeft: l, ltasRight: r,
            tiltDBPerOctave: opt(spectrum?.tonalBalance.tiltDBPerOctave),
            bandwidthKHz: spectrum.map { r1($0.effectiveBandwidthHz / 1000) }, humHz: spectrum?.hum?.fundamentalHz,
            hints: hints, zones: zones,
            findings: findings.map { FindingRow(severity: $0.severity.rawValue, category: $0.category, title: $0.title,
                                                detail: $0.detail, suggestion: $0.suggestion) },
            reference: ref, stems: stemsOut, history: hist,
            alerts: alerts.suffix(12).reversed().map { String(format: "%.0f s · ", $0.time) + "\($0.kind.rawValue): \($0.message)" })
    }
}

public extension DashboardStatus {
    /// Acrescenta as telas completas (RTA, Técnico, Referência, Instrumentos) ao status.
    func with(detail: DashboardDetail) -> DashboardStatus {
        var s = self
        s.detail = detail
        return s
    }
}
