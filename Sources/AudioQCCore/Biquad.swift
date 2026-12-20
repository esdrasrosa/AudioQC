import Foundation

/// Filtro biquad (forma direta I transposta) em Double para estabilidade
/// em baixas frequências (o passa-altas RLB do K-weighting fica em ~38 Hz).
public struct Biquad {
    public var b0, b1, b2, a1, a2: Double
    private var z1 = 0.0
    private var z2 = 0.0

    public init(b0: Double, b1: Double, b2: Double, a1: Double, a2: Double) {
        self.b0 = b0; self.b1 = b1; self.b2 = b2; self.a1 = a1; self.a2 = a2
    }

    @inline(__always)
    public mutating func process(_ x: Double) -> Double {
        let y = b0 * x + z1
        z1 = b1 * x - a1 * y + z2
        z2 = b2 * x - a2 * y
        return y
    }

    public mutating func reset() { z1 = 0; z2 = 0 }
}

/// K-weighting da ITU-R BS.1770-4 calculado para qualquer taxa de amostragem
/// (mesmas fórmulas do libebur128; em 48 kHz reproduz os coeficientes da norma).
public enum KWeighting {
    /// Estágio 1: filtro de prateleira alta (~+4 dB acima de ~1.5 kHz), modela a cabeça.
    public static func preFilter(sampleRate fs: Double) -> Biquad {
        let f0 = 1681.974450955533
        let G = 3.999843853973347
        let Q = 0.7071752369554196
        let K = tan(Double.pi * f0 / fs)
        let Vh = pow(10.0, G / 20.0)
        let Vb = pow(Vh, 0.4996667741545416)
        let a0 = 1.0 + K / Q + K * K
        return Biquad(
            b0: (Vh + Vb * K / Q + K * K) / a0,
            b1: 2.0 * (K * K - Vh) / a0,
            b2: (Vh - Vb * K / Q + K * K) / a0,
            a1: 2.0 * (K * K - 1.0) / a0,
            a2: (1.0 - K / Q + K * K) / a0
        )
    }

    /// Estágio 2: passa-altas "RLB" (~38 Hz).
    public static func rlbFilter(sampleRate fs: Double) -> Biquad {
        let f0 = 38.13547087602444
        let Q = 0.5003270373238773
        let K = tan(Double.pi * f0 / fs)
        let a0 = 1.0 + K / Q + K * K
        return Biquad(
            b0: 1.0, b1: -2.0, b2: 1.0,
            a1: 2.0 * (K * K - 1.0) / a0,
            a2: (1.0 - K / Q + K * K) / a0
        )
    }
}

@inline(__always)
public func powerToDB(_ p: Double, floor: Double = -200) -> Double {
    p > 0 ? max(10 * log10(p), floor) : floor
}

@inline(__always)
public func ampToDB(_ a: Double, floor: Double = -200) -> Double {
    a > 0 ? max(20 * log10(a), floor) : floor
}

/// Converte energia média ponderada (soma dos canais) em LUFS (BS.1770).
@inline(__always)
public func powerToLUFS(_ p: Double) -> Double {
    p > 0 ? -0.691 + 10 * log10(p) : -.infinity
}

@inline(__always)
func lufsToPower(_ l: Double) -> Double { pow(10, (l + 0.691) / 10) }
