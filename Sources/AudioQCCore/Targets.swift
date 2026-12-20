import Foundation

/// Alvo de entrega (normalização de plataforma ou norma de broadcast).
public struct LoudnessTarget: Codable, Hashable, Sendable, Identifiable {
    public var id: String { name }
    public var name: String
    public var integratedLUFS: Double
    public var toleranceLU: Double
    public var truePeakMaxDBTP: Double
    /// LRA máximo recomendado (nil = sem recomendação).
    public var maxLRA: Double?

    public init(name: String, integratedLUFS: Double, toleranceLU: Double, truePeakMaxDBTP: Double, maxLRA: Double? = nil) {
        self.name = name
        self.integratedLUFS = integratedLUFS
        self.toleranceLU = toleranceLU
        self.truePeakMaxDBTP = truePeakMaxDBTP
        self.maxLRA = maxLRA
    }

    public static let youtube = LoudnessTarget(name: "YouTube (−14 LUFS)", integratedLUFS: -14, toleranceLU: 1, truePeakMaxDBTP: -1)
    public static let spotify = LoudnessTarget(name: "Spotify (−14 LUFS)", integratedLUFS: -14, toleranceLU: 1, truePeakMaxDBTP: -1)
    public static let appleMusic = LoudnessTarget(name: "Apple Music (−16 LUFS)", integratedLUFS: -16, toleranceLU: 1, truePeakMaxDBTP: -1)
    public static let podcast = LoudnessTarget(name: "Podcast (−16 LUFS)", integratedLUFS: -16, toleranceLU: 1, truePeakMaxDBTP: -1, maxLRA: 10)
    public static let ebuR128 = LoudnessTarget(name: "EBU R128 broadcast (−23 LUFS)", integratedLUFS: -23, toleranceLU: 0.5, truePeakMaxDBTP: -1, maxLRA: 20)
    public static let atscA85 = LoudnessTarget(name: "ATSC A/85 / TV Brasil (−24 LKFS)", integratedLUFS: -24, toleranceLU: 2, truePeakMaxDBTP: -2)
    public static let livestream = LoudnessTarget(name: "Live streaming (−16 a −14 LUFS)", integratedLUFS: -15, toleranceLU: 1.5, truePeakMaxDBTP: -1, maxLRA: 12)

    public static let all: [LoudnessTarget] = [.youtube, .spotify, .appleMusic, .podcast, .livestream, .ebuR128, .atscA85]
}

/// Tipo de conteúdo — muda as referências do diagnóstico.
public enum ContentKind: String, Codable, CaseIterable, Sendable, Identifiable {
    case music = "Música"
    case speech = "Voz / Podcast / Live"
    case mixed = "Misto"
    public var id: String { rawValue }
}
