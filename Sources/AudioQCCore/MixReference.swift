import Foundation

/// Região de frequência com o nome técnico e o que ela costuma ser numa live
/// (linguagem de quem opera a mesa).
public struct FrequencyRegion: Sendable {
    public let name: String
    /// Rótulo curto para o operador ("Graves (baixo e bumbo)").
    public let label: String
    public let lowHz: Double
    public let highHz: Double
    /// Instrumentos/partes que normalmente moram aqui.
    public let instruments: String
    /// Como soa quando está demais / de menos.
    public let tooMuch: String
    public let tooLittle: String
    /// Onde mexer, em linguagem simples.
    public let fixTooMuch: String
    public let fixTooLittle: String

    public static let all: [FrequencyRegion] = [
        .init(name: "Sub-grave", label: "Sub-grave (bumbo/baixo bem grave)", lowHz: 20, highHz: 60,
              instruments: "bumbo e notas mais graves do baixo/teclado (o 'tum' que treme o chão)",
              tooMuch: "som pesado, 'tremendo', caixinhas e celulares distorcem",
              tooLittle: "som sem peso",
              fixTooMuch: "ligue o filtro de graves (HPF/'low cut') em 80–100 Hz nos canais de voz, violão e teclado; no bumbo e no baixo, baixe um pouco o grave do EQ",
              fixTooLittle: "normal em live de fala; em música, suba um pouco o grave do bumbo/baixo"),
        .init(name: "Grave", label: "Graves (baixo e bumbo)", lowHz: 60, highHz: 250,
              instruments: "baixo e bumbo (e o 'peito' da voz masculina)",
              tooMuch: "baixo/bumbo dominando, som 'embolado' e cansativo",
              tooLittle: "som magro, sem pegada",
              fixTooMuch: "abaixe um pouco o fader do baixo (ou do bumbo) — 2 a 3 dB — e confira se o filtro de graves está ligado nas vozes",
              fixTooLittle: "suba um pouco o fader do baixo/bumbo (2 dB por vez)"),
        .init(name: "Médio-grave", label: "Médio-grave (som embolado)", lowHz: 250, highHz: 500,
              instruments: "corpo do violão, teclado e da voz",
              tooMuch: "som 'abafado', 'de caixa de papelão', embolado",
              tooLittle: "som oco, sem corpo",
              fixTooMuch: "no EQ do violão/teclado, corte um pouco em ~300 Hz; se só a voz soa abafada, corte ~300 Hz no canal da voz",
              fixTooLittle: "raro — normalmente vem de cortes de EQ exagerados; volte o EQ ao meio"),
        .init(name: "Médio", label: "Médios (voz)", lowHz: 500, highHz: 2000,
              instruments: "a voz e o 'miolo' de quase todos os instrumentos",
              tooMuch: "som 'anasalado' ou de 'telefone'",
              tooLittle: "voz distante, 'escavada'",
              fixTooMuch: "abaixe um pouco o médio (MID) do canal que soa anasalado",
              fixTooLittle: "suba a voz 2 dB ou tire cortes de médio do EQ"),
        .init(name: "Médio-agudo", label: "Médio-agudo (clareza/ardido)", lowHz: 2000, highHz: 4000,
              instruments: "clareza da voz, guitarra e caixa",
              tooMuch: "som 'ardido', agressivo, cansa o ouvido",
              tooLittle: "voz sem clareza, difícil de entender as palavras",
              fixTooMuch: "baixe um pouco a guitarra ou o agudo/médio-agudo dela; se é a voz que arde, baixe o médio-agudo do canal da voz",
              fixTooLittle: "suba um pouco o médio-agudo (HI-MID) da voz, ~3 kHz"),
        .init(name: "Presença", label: "Presença (consoantes da voz)", lowHz: 4000, highHz: 6000,
              instruments: "articulação da voz (consoantes) e ataque da bateria",
              tooMuch: "voz 'cortante', chiada",
              tooLittle: "palavras pouco definidas",
              fixTooMuch: "baixe um pouco o agudo da voz",
              fixTooLittle: "suba um pouco o agudo (HI) da voz"),
        .init(name: "Brilho", label: "Agudos (pratos, chimbal, 'S')", lowHz: 6000, highHz: 20000,
              instruments: "pratos, chimbal, 'S' da voz e o 'ar' do som",
              tooMuch: "pratos/chimbal estridentes e 'S' chiando",
              tooLittle: "som abafado, 'debaixo do cobertor'",
              fixTooMuch: "afaste os microfones dos pratos ou baixe o agudo do overhead; para 'S' chiando, baixe o agudo da voz",
              fixTooLittle: "suba um pouco o agudo (HI) do master ou da voz; confira se o áudio da live não está em bitrate baixo"),
    ]
}

/// "Impressão digital" de uma mix que soou bem: equilíbrio por região e por banda,
/// independente do volume. Comparar a live atual com ela diz o que mudou.
public struct MixReference: Codable, Sendable {
    public var name: String
    public var createdAt: Date
    public var kind: ContentKind
    public var loudnessLUFS: Double
    public var lraLU: Double
    /// Energia de cada região relativa à faixa da voz (dB), na ordem de `FrequencyRegion.all`.
    public var regionDB: [Double]
    /// LTAS 1/3 oitava relativo ao total (dB).
    public var bandsDB: [Double]
    public var seconds: Double
    /// Loudness de cada instrumento relativo à mix (LU), se a referência passou pelo Demucs.
    public var stemsRelativeLU: [String: Double]?

    public init(name: String, kind: ContentKind, meter: MeterSnapshot, spectrum: SpectrumSnapshot) {
        self.name = name
        createdAt = Date()
        self.kind = kind
        loudnessLUFS = meter.integratedLUFS
        lraLU = meter.loudnessRangeLU
        regionDB = MixReference.regionEnergies(spectrum.ltasMid, sampleRate: spectrum.sampleRate)
        bandsDB = MixReference.relativeBands(spectrum.ltasMid, sampleRate: spectrum.sampleRate)
        seconds = spectrum.ltasSeconds
    }

    static func usableBands(_ sr: Double) -> [Int] {
        thirdOctaveCenters.indices.filter { thirdOctaveCenters[$0] >= 25 && thirdOctaveCenters[$0] <= min(16_000, sr / 2) }
    }

    static func relativeBands(_ bands: [Double], sampleRate: Double) -> [Double] {
        let idx = usableBands(sampleRate)
        let total = idx.reduce(0.0) { $0 + pow(10, bands[$1] / 10) }
        return bands.map { total > 0 ? $0 - 10 * log10(total) : -200 }
    }

    /// Energia por região (soma das bandas de 1/3 oit cujo centro cai na região), relativa à
    /// faixa da voz (250 Hz–5 kHz). Ancorar na voz faz "baixo +6 dB" aparecer como
    /// Grave +6 dB, e não como "todo o resto −4 dB" (o que acontece ao normalizar pelo total).
    public static func regionEnergies(_ bands: [Double], sampleRate: Double) -> [Double] {
        let idx = usableBands(sampleRate)
        let total = idx.filter { thirdOctaveCenters[$0] >= 250 && thirdOctaveCenters[$0] <= 5000 }
            .reduce(0.0) { $0 + pow(10, bands[$1] / 10) }
        return FrequencyRegion.all.map { r in
            let e = idx.filter { thirdOctaveCenters[$0] >= r.lowHz && thirdOctaveCenters[$0] < r.highHz }
                .reduce(0.0) { $0 + pow(10, bands[$1] / 10) }
            return total > 0 && e > 0 ? 10 * log10(e / total) : -120
        }
    }

    public func save(to url: URL) throws {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        enc.dateEncodingStrategy = .iso8601
        try enc.encode(self).write(to: url)
    }

    public static func load(from url: URL) throws -> MixReference {
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        return try dec.decode(MixReference.self, from: Data(contentsOf: url))
    }
}

/// Diferença de uma região entre a mix atual e a referência.
public struct RegionDelta: Codable, Sendable {
    public var region: String
    public var deltaDB: Double   // positivo = mais forte agora do que na referência
    public init(region: String, deltaDB: Double) { self.region = region; self.deltaDB = deltaDB }
}

public extension MixReference {
    func compare(_ spectrum: SpectrumSnapshot) -> [RegionDelta] {
        // recalcula os dois lados a partir das bandas (independe da versão que salvou o arquivo)
        let now = MixReference.regionEnergies(spectrum.ltasMid, sampleRate: spectrum.sampleRate)
        let ref = MixReference.regionEnergies(bandsDB, sampleRate: spectrum.sampleRate)
        return FrequencyRegion.all.indices.compactMap { i in
            guard FrequencyRegion.all[i].lowHz < spectrum.sampleRate / 2,
                  now[i] > -100, ref[i] > -100 else { return nil }
            return RegionDelta(region: FrequencyRegion.all[i].name, deltaDB: now[i] - ref[i])
        }
    }
}
