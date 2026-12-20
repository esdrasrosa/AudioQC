import Foundation

/// FFT radix-2 real em Swift puro (portável, sem Accelerate).
/// Para 8192 pontos a ~20 Hz de atualização o custo é desprezível.
public final class FFT {
    public let size: Int
    private let log2n: Int
    private var cosTable: [Double]
    private var sinTable: [Double]
    private var bitrev: [Int]
    private var re: [Double]
    private var im: [Double]

    public init(size: Int) {
        precondition(size > 1 && size & (size - 1) == 0, "tamanho deve ser potência de 2")
        self.size = size
        log2n = Int(log2(Double(size)))
        cosTable = (0..<size / 2).map { cos(-2 * Double.pi * Double($0) / Double(size)) }
        sinTable = (0..<size / 2).map { sin(-2 * Double.pi * Double($0) / Double(size)) }
        bitrev = (0..<size).map { i in
            var r = 0, x = i
            for _ in 0..<Int(log2(Double(size))) { r = (r << 1) | (x & 1); x >>= 1 }
            return r
        }
        re = Array(repeating: 0, count: size)
        im = Array(repeating: 0, count: size)
    }

    /// Calcula |X[k]|² para k = 0...size/2 a partir de `input` (já janelado).
    public func powerSpectrum(_ input: [Double]) -> [Double] {
        precondition(input.count == size)
        for i in 0..<size { re[bitrev[i]] = input[i]; im[bitrev[i]] = 0 }
        var len = 2
        while len <= size {
            let half = len / 2
            let step = size / len
            var start = 0
            while start < size {
                var t = 0
                for j in 0..<half {
                    let wr = cosTable[t], wi = sinTable[t]
                    let a = start + j, b = a + half
                    let xr = re[b] * wr - im[b] * wi
                    let xi = re[b] * wi + im[b] * wr
                    re[b] = re[a] - xr; im[b] = im[a] - xi
                    re[a] += xr; im[a] += xi
                    t += step
                }
                start += len
            }
            len <<= 1
        }
        var out = [Double](repeating: 0, count: size / 2 + 1)
        for k in 0...size / 2 { out[k] = re[k] * re[k] + im[k] * im[k] }
        return out
    }
}
