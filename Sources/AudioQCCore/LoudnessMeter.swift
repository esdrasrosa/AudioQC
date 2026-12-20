import Foundation

/// Medidor de loudness ITU-R BS.1770-4 / EBU R128 / EBU Tech 3342.
///
/// - Momentary: janela de 400 ms
/// - Short-term: janela de 3 s
/// - Integrated: blocos de 400 ms com 75% de sobreposição, gate absoluto -70 LUFS
///   e gate relativo -10 LU
/// - LRA: short-term amostrado a cada 100 ms, gates -70 LUFS / -20 LU,
///   percentis 10–95
///
/// Não é thread-safe: alimente sempre da mesma thread (ou proteja com lock).
public final class LoudnessMeter {
    public let sampleRate: Double
    public let channelCount: Int

    private var pre: [Biquad]
    private var rlb: [Biquad]

    /// Amostras por sub-bloco de 100 ms.
    private let subBlockSize: Int
    private var subBlockPos = 0
    private var subBlockAcc: [Double]

    /// Energia (soma dos canais) dos últimos 30 sub-blocos de 100 ms.
    private var ring = [Double](repeating: 0, count: 30)
    private var ringPos = 0
    private var ringFilled = 0

    /// Energias dos blocos de gating de 400 ms (para Integrated).
    private(set) var gatingBlocks: [Double] = []
    /// Energias short-term amostradas a cada 100 ms (para LRA).
    private(set) var shortTermBlocks: [Double] = []

    private var cachedIntegrated: Double = -.infinity
    private var integratedDirty = false
    private var cachedLRA: Double = 0
    private var lraDirty = false

    /// Chamado a cada 100 ms com (momentary, short-term) — útil para histórico.
    public var onSubBlock: ((_ momentary: Double, _ shortTerm: Double) -> Void)?

    public init(sampleRate: Double, channelCount: Int) {
        precondition(channelCount == 1 || channelCount == 2, "1 ou 2 canais")
        self.sampleRate = sampleRate
        self.channelCount = channelCount
        pre = Array(repeating: KWeighting.preFilter(sampleRate: sampleRate), count: channelCount)
        rlb = Array(repeating: KWeighting.rlbFilter(sampleRate: sampleRate), count: channelCount)
        subBlockSize = max(1, Int((sampleRate * 0.1).rounded()))
        subBlockAcc = Array(repeating: 0, count: channelCount)
    }

    public func reset() {
        for i in 0..<channelCount { pre[i].reset(); rlb[i].reset(); subBlockAcc[i] = 0 }
        subBlockPos = 0
        ring = Array(repeating: 0, count: 30)
        ringPos = 0; ringFilled = 0
        gatingBlocks.removeAll(keepingCapacity: true)
        shortTermBlocks.removeAll(keepingCapacity: true)
        cachedIntegrated = -.infinity; cachedLRA = 0
        integratedDirty = false; lraDirty = false
    }

    /// Processa um bloco. `right` nil = mono.
    public func process(left: UnsafeBufferPointer<Float>, right: UnsafeBufferPointer<Float>?) {
        let n = left.count
        let stereo = channelCount == 2 && right != nil
        var i = 0
        while i < n {
            let l = rlb[0].process(pre[0].process(Double(left[i])))
            subBlockAcc[0] += l * l
            if stereo, let right {
                let r = rlb[1].process(pre[1].process(Double(right[i])))
                subBlockAcc[1] += r * r
            }
            subBlockPos += 1
            if subBlockPos == subBlockSize { finishSubBlock() }
            i += 1
        }
    }

    private func finishSubBlock() {
        var power = 0.0
        for c in 0..<channelCount {
            power += subBlockAcc[c] / Double(subBlockSize) // G = 1.0 para L/R
            subBlockAcc[c] = 0
        }
        subBlockPos = 0
        ring[ringPos] = power
        ringPos = (ringPos + 1) % ring.count
        ringFilled = min(ringFilled + 1, ring.count)

        if ringFilled >= 4 {
            gatingBlocks.append(meanOfLast(4))
            integratedDirty = true
        }
        if ringFilled >= 30 {
            shortTermBlocks.append(meanOfLast(30))
            lraDirty = true
        }
        onSubBlock?(momentary, shortTerm)
    }

    private func meanOfLast(_ k: Int) -> Double {
        var s = 0.0
        for j in 1...k { s += ring[(ringPos - j + ring.count) % ring.count] }
        return s / Double(k)
    }

    /// LUFS da janela de 400 ms.
    public var momentary: Double {
        ringFilled >= 4 ? powerToLUFS(meanOfLast(4)) : -.infinity
    }

    /// LUFS da janela de 3 s (parcial enquanto não há 3 s acumulados).
    public var shortTerm: Double {
        ringFilled > 0 ? powerToLUFS(meanOfLast(min(30, ringFilled))) : -.infinity
    }

    /// LUFS integrado com gating duplo.
    public var integrated: Double {
        if integratedDirty {
            cachedIntegrated = Self.gatedLoudness(gatingBlocks, relativeGateLU: -10)
            integratedDirty = false
        }
        return cachedIntegrated
    }

    /// Loudness Range (LU) — EBU Tech 3342.
    public var loudnessRange: Double {
        if lraDirty {
            cachedLRA = Self.lra(shortTermBlocks)
            lraDirty = false
        }
        return cachedLRA
    }

    /// Duração medida (s).
    public var measuredSeconds: Double { Double(gatingBlocks.count + 3) * 0.1 }

    static func gatedLoudness(_ blocks: [Double], relativeGateLU: Double) -> Double {
        let absGate = lufsToPower(-70)
        var sum = 0.0, n = 0
        for b in blocks where b > absGate { sum += b; n += 1 }
        guard n > 0 else { return -.infinity }
        let relGate = lufsToPower(powerToLUFS(sum / Double(n)) + relativeGateLU)
        var sum2 = 0.0, n2 = 0
        for b in blocks where b > absGate && b > relGate { sum2 += b; n2 += 1 }
        guard n2 > 0 else { return -.infinity }
        return powerToLUFS(sum2 / Double(n2))
    }

    static func lra(_ blocks: [Double]) -> Double {
        let absGate = lufsToPower(-70)
        let above = blocks.filter { $0 > absGate }
        guard above.count >= 2 else { return 0 }
        let mean = above.reduce(0, +) / Double(above.count)
        let relGate = lufsToPower(powerToLUFS(mean) - 20)
        let gated = above.filter { $0 > relGate }.map(powerToLUFS).sorted()
        guard gated.count >= 2 else { return 0 }
        func pct(_ p: Double) -> Double {
            let idx = Int((p * Double(gated.count - 1)).rounded())
            return gated[min(max(idx, 0), gated.count - 1)]
        }
        return pct(0.95) - pct(0.10)
    }
}
