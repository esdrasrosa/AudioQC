import Foundation

public enum WAVError: Error, CustomStringConvertible {
    case notRIFF, noFormat, noData, unsupported(String)
    public var description: String {
        switch self {
        case .notRIFF: return "arquivo não é RIFF/WAVE"
        case .noFormat: return "chunk fmt ausente"
        case .noData: return "chunk data ausente"
        case .unsupported(let s): return "formato não suportado: \(s)"
        }
    }
}

public struct WAVAudio {
    public var sampleRate: Double
    public var channels: [[Float]]
}

public enum WAV {
    /// Lê PCM 16/24/32 bits e float 32/64 (inclui WAVE_FORMAT_EXTENSIBLE).
    public static func read(url: URL) throws -> WAVAudio {
        let d = try Data(contentsOf: url)
        return try d.withUnsafeBytes { (raw: UnsafeRawBufferPointer) -> WAVAudio in
            func u32(_ o: Int) -> UInt32 { raw.loadUnaligned(fromByteOffset: o, as: UInt32.self).littleEndian }
            func u16(_ o: Int) -> UInt16 { raw.loadUnaligned(fromByteOffset: o, as: UInt16.self).littleEndian }
            guard raw.count >= 12, u32(0) == 0x4646_4952, u32(8) == 0x4556_4157 else { throw WAVError.notRIFF }
            var off = 12
            var fmt: (tag: UInt16, ch: Int, rate: Double, bits: Int)?
            var dataRange: Range<Int>?
            while off + 8 <= raw.count {
                let id = u32(off), size = Int(u32(off + 4))
                let body = off + 8
                if id == 0x2074_6D66 { // "fmt "
                    var tag = u16(body)
                    if tag == 0xFFFE && size >= 40 { tag = u16(body + 24) }
                    fmt = (tag, Int(u16(body + 2)), Double(u32(body + 4)), Int(u16(body + 14)))
                } else if id == 0x6174_6164 { // "data"
                    dataRange = body..<min(raw.count, body + size)
                }
                off = body + size + (size & 1)
            }
            guard let fmt else { throw WAVError.noFormat }
            guard let dataRange else { throw WAVError.noData }
            let bps = fmt.bits / 8
            let frames = dataRange.count / (bps * fmt.ch)
            var chans = Array(repeating: [Float](repeating: 0, count: frames), count: fmt.ch)
            for i in 0..<frames {
                for c in 0..<fmt.ch {
                    let o = dataRange.lowerBound + (i * fmt.ch + c) * bps
                    let v: Float
                    switch (fmt.tag, fmt.bits) {
                    case (1, 16): v = Float(Int16(bitPattern: u16(o))) / 32768
                    case (1, 24):
                        let b0 = Int32(raw[o]), b1 = Int32(raw[o + 1]), b2 = Int32(Int8(bitPattern: raw[o + 2]))
                        v = Float((b2 << 16) | (b1 << 8) | b0) / 8_388_608
                    case (1, 32): v = Float(Int32(bitPattern: u32(o))) / 2_147_483_648
                    case (3, 32): v = Float(bitPattern: u32(o))
                    case (3, 64): v = Float(Double(bitPattern: raw.loadUnaligned(fromByteOffset: o, as: UInt64.self).littleEndian))
                    default: throw WAVError.unsupported("tag \(fmt.tag), \(fmt.bits) bits")
                    }
                    chans[c][i] = v
                }
            }
            return WAVAudio(sampleRate: fmt.rate, channels: chans)
        }
    }

    /// Escreve WAV float 32 bits (preserva amostras acima de 0 dBFS).
    public static func writeFloat32(url: URL, sampleRate: Double, channels: [[Float]]) throws {
        let ch = channels.count
        let frames = channels.first?.count ?? 0
        var d = Data()
        func put32(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        func put16(_ v: UInt16) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        let dataSize = UInt32(frames * ch * 4)
        d.append(contentsOf: Array("RIFF".utf8)); put32(4 + 26 + 12 + 8 + dataSize)
        d.append(contentsOf: Array("WAVE".utf8))
        d.append(contentsOf: Array("fmt ".utf8)); put32(18)
        put16(3); put16(UInt16(ch)); put32(UInt32(sampleRate)); put32(UInt32(sampleRate) * UInt32(ch * 4))
        put16(UInt16(ch * 4)); put16(32); put16(0)
        d.append(contentsOf: Array("fact".utf8)); put32(4); put32(UInt32(frames))
        d.append(contentsOf: Array("data".utf8)); put32(dataSize)
        d.reserveCapacity(d.count + Int(dataSize))
        for i in 0..<frames { for c in 0..<ch { put32(channels[c][i].bitPattern) } }
        try d.write(to: url)
    }
}
