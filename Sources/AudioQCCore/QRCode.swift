import Foundation

/// Gerador de QR Code (ISO/IEC 18004): modo byte, correção de erro nível M, versões 1–10.
/// Suficiente para o link do painel (até ~200 caracteres). Sem dependências: roda em todo sistema.
public enum QRCode {
    /// Matriz de módulos (true = preto), sem a borda branca. nil se o texto for grande demais.
    public static func encode(_ text: String) -> [[Bool]]? {
        let data = [UInt8](text.utf8)
        // capacidade (palavras de dados) e blocos para o nível M, versões 1…10
        let ecPerBlock = [10, 16, 26, 18, 24, 16, 18, 22, 22, 26]
        let blocks = [1, 1, 1, 2, 2, 4, 4, 4, 5, 5]
        var version = 0
        for v in 1...10 {
            let capBits = (dataCodewords(v, ecPerBlock[v - 1], blocks[v - 1])) * 8
            let need = 4 + (v < 10 ? 8 : 16) + data.count * 8
            if need <= capBits { version = v; break }
        }
        guard version > 0 else { return nil }
        let ecLen = ecPerBlock[version - 1], nBlocks = blocks[version - 1]
        let totalData = dataCodewords(version, ecLen, nBlocks)

        // bits: modo byte (0100) + contagem + dados + terminador + preenchimento
        var bits: [Bool] = []
        func put(_ v: Int, _ n: Int) { for i in stride(from: n - 1, through: 0, by: -1) { bits.append((v >> i) & 1 == 1) } }
        put(0b0100, 4)
        put(data.count, version < 10 ? 8 : 16)
        for b in data { put(Int(b), 8) }
        put(0, min(4, totalData * 8 - bits.count))
        while bits.count % 8 != 0 { bits.append(false) }
        var codewords: [UInt8] = stride(from: 0, to: bits.count, by: 8).map { i in
            (0..<8).reduce(UInt8(0)) { $0 << 1 | (bits[i + $1] ? 1 : 0) }
        }
        var pad: UInt8 = 0xEC
        while codewords.count < totalData { codewords.append(pad); pad = pad == 0xEC ? 0x11 : 0xEC }

        // blocos + Reed-Solomon, intercalados
        let rawTotal = rawModules(version) / 8
        let shortLen = rawTotal / nBlocks - ecLen         // dados num bloco curto
        let numShort = nBlocks - rawTotal % nBlocks
        var dataBlocks: [[UInt8]] = [], ecBlocks: [[UInt8]] = []
        var k = 0
        let gen = rsGenerator(ecLen)
        for b in 0..<nBlocks {
            let len = shortLen + (b < numShort ? 0 : 1)
            let d = Array(codewords[k..<k + len]); k += len
            dataBlocks.append(d)
            ecBlocks.append(rsRemainder(d, gen))
        }
        var final: [UInt8] = []
        for i in 0...shortLen { for b in 0..<nBlocks where i < dataBlocks[b].count { final.append(dataBlocks[b][i]) } }
        for i in 0..<ecLen { for b in 0..<nBlocks { final.append(ecBlocks[b][i]) } }

        // matriz
        let size = version * 4 + 17
        var m = [[Bool]](repeating: [Bool](repeating: false, count: size), count: size)
        var fn = m          // módulos de função (não recebem dados nem máscara)
        func set(_ x: Int, _ y: Int, _ v: Bool) { m[y][x] = v; fn[y][x] = true }
        // padrões de timing
        for i in 0..<size { set(6, i, i % 2 == 0); set(i, 6, i % 2 == 0) }
        // localizadores
        for (cx, cy) in [(3, 3), (size - 4, 3), (3, size - 4)] {
            for dy in -4...4 { for dx in -4...4 {
                let x = cx + dx, y = cy + dy
                guard x >= 0, x < size, y >= 0, y < size else { continue }
                let d = max(abs(dx), abs(dy))
                set(x, y, d != 2 && d != 4)
            } }
        }
        // alinhamento
        let align = alignmentPositions(version)
        for ay in align { for ax in align {
            if (ax == 6 && ay == 6) || (ax == 6 && ay == size - 7) || (ax == size - 7 && ay == 6) { continue }
            for dy in -2...2 { for dx in -2...2 { set(ax + dx, ay + dy, max(abs(dx), abs(dy)) != 1) } }
        } }
        // reserva formato (preenche depois) + módulo escuro
        for i in 0...8 { fn[8][i] = true; fn[i][8] = true }
        for i in 0..<8 { fn[8][size - 1 - i] = true; fn[size - 1 - i][8] = true }
        set(8, size - 8, true)
        // versão (≥7)
        if version >= 7 {
            var r = version
            for _ in 0..<12 { r = (r << 1) ^ ((r >> 11) * 0x1F25) }
            let vbits = version << 12 | r
            for i in 0..<18 {
                let bit = (vbits >> i) & 1 == 1
                let a = size - 11 + i % 3, b = i / 3
                set(a, b, bit); set(b, a, bit)
            }
        }
        // dados em zigue-zague
        var bitIndex = 0
        var allBits: [Bool] = []
        for b in final { for i in 0..<8 { allBits.append((b >> (7 - i)) & 1 == 1) } }
        var right = size - 1
        while right >= 1 {
            if right == 6 { right = 5 }
            for vert in 0..<size {
                for j in 0..<2 {
                    let x = right - j
                    let upward = ((right + 1) & 2) == 0
                    let y = upward ? size - 1 - vert : vert
                    if !fn[y][x] && bitIndex < allBits.count { m[y][x] = allBits[bitIndex]; bitIndex += 1 }
                }
            }
            right -= 2
        }
        // máscara de menor penalidade
        var best: [[Bool]] = m, bestScore = Int.max
        for mask in 0..<8 {
            var t = m
            for y in 0..<size { for x in 0..<size where !fn[y][x] && maskBit(mask, x, y) { t[y][x].toggle() } }
            drawFormat(&t, mask: mask, size: size)
            let sc = penalty(t)
            if sc < bestScore { bestScore = sc; best = t }
        }
        return best
    }

    /// Linhas de "0"/"1" (para mandar à página em JSON).
    public static func rows(_ text: String) -> [String] {
        (encode(text) ?? []).map { $0.map { $0 ? "1" : "0" }.joined() }
    }

    // MARK: detalhes

    static func rawModules(_ v: Int) -> Int {
        var r = (16 * v + 128) * v + 64
        if v >= 2 { let n = v / 7 + 2; r -= (25 * n - 10) * n - 55; if v >= 7 { r -= 36 } }
        return r
    }
    static func dataCodewords(_ v: Int, _ ec: Int, _ blocks: Int) -> Int { rawModules(v) / 8 - ec * blocks }

    static func alignmentPositions(_ v: Int) -> [Int] {
        if v == 1 { return [] }
        let n = v / 7 + 2, size = v * 4 + 17
        let step = v == 32 ? 26 : (v * 4 + n * 2 + 1) / (n * 2 - 2) * 2
        var r = [6]
        var pos = size - 7
        var tail: [Int] = []
        for _ in 0..<(n - 1) { tail.insert(pos, at: 0); pos -= step }
        r += tail
        return r
    }

    static func maskBit(_ m: Int, _ x: Int, _ y: Int) -> Bool {
        switch m {
        case 0: return (x + y) % 2 == 0
        case 1: return y % 2 == 0
        case 2: return x % 3 == 0
        case 3: return (x + y) % 3 == 0
        case 4: return (x / 3 + y / 2) % 2 == 0
        case 5: return x * y % 2 + x * y % 3 == 0
        case 6: return (x * y % 2 + x * y % 3) % 2 == 0
        default: return ((x + y) % 2 + x * y % 3) % 2 == 0
        }
    }

    static func drawFormat(_ m: inout [[Bool]], mask: Int, size: Int) {
        let data = (0b00 << 3) | mask          // nível M = 00
        var r = data
        for _ in 0..<10 { r = (r << 1) ^ ((r >> 9) * 0x537) }
        let bits = (data << 10 | r) ^ 0x5412
        func b(_ i: Int) -> Bool { (bits >> i) & 1 == 1 }
        for i in 0...5 { m[i][8] = b(i) }
        m[7][8] = b(6); m[8][8] = b(7); m[8][7] = b(8)
        for i in 9..<15 { m[8][14 - i] = b(i) }
        for i in 0..<8 { m[8][size - 1 - i] = b(i) }
        for i in 8..<15 { m[size - 15 + i][8] = b(i) }
        m[size - 8][8] = true
    }

    static func penalty(_ m: [[Bool]]) -> Int {
        let n = m.count
        var score = 0
        func runs(_ line: [Bool]) -> Int {
            var s = 0, run = 1
            for i in 1..<line.count {
                if line[i] == line[i - 1] { run += 1 } else { if run >= 5 { s += run - 2 }; run = 1 }
            }
            if run >= 5 { s += run - 2 }
            // padrão parecido com localizador
            let pat1: [Bool] = [true, false, true, true, true, false, true, false, false, false, false]
            let pat2: [Bool] = Array(pat1.reversed())
            if line.count >= 11 { for i in 0...(line.count - 11) {
                let w = Array(line[i..<i + 11]); if w == pat1 || w == pat2 { s += 40 }
            } }
            return s
        }
        for y in 0..<n { score += runs(m[y]) }
        for x in 0..<n { score += runs((0..<n).map { m[$0][x] }) }
        for y in 0..<(n - 1) { for x in 0..<(n - 1) {
            let c = m[y][x]
            if m[y][x + 1] == c && m[y + 1][x] == c && m[y + 1][x + 1] == c { score += 3 }
        } }
        let dark = m.reduce(0) { $0 + $1.filter { $0 }.count }
        let k = abs(dark * 20 - n * n * 10) / (n * n)
        score += k * 10
        return score
    }

    // Reed-Solomon em GF(256), polinômio 0x11D
    static func gfMul(_ a: UInt8, _ b: UInt8) -> UInt8 {
        var x = Int(a), y = Int(b), r = 0
        while y > 0 { if y & 1 == 1 { r ^= x }; x <<= 1; if x & 0x100 != 0 { x ^= 0x11D }; y >>= 1 }
        return UInt8(r)
    }
    static func rsGenerator(_ degree: Int) -> [UInt8] {
        var r = [UInt8](repeating: 0, count: degree - 1) + [1]
        var root: UInt8 = 1
        for _ in 0..<degree {
            for j in 0..<degree {
                r[j] = gfMul(r[j], root)
                if j + 1 < degree { r[j] ^= r[j + 1] }
            }
            root = gfMul(root, 2)
        }
        return r
    }
    static func rsRemainder(_ data: [UInt8], _ gen: [UInt8]) -> [UInt8] {
        var r = [UInt8](repeating: 0, count: gen.count)
        for b in data {
            let factor = b ^ r.removeFirst()
            r.append(0)
            for i in 0..<gen.count { r[i] ^= gfMul(gen[i], factor) }
        }
        return r
    }
}
