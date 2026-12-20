import Foundation

/// Mensagem OSC 1.0 (o protocolo de rede das mesas Behringer X32/M32).
public struct OSCMessage: Equatable, Sendable {
    public enum Arg: Equatable, Sendable {
        case int(Int32)
        case float(Float)
        case string(String)
        case blob(Data)
    }
    public var address: String
    public var args: [Arg]

    public init(_ address: String, _ args: [Arg] = []) {
        self.address = address
        self.args = args
    }

    public var float: Float? { if case .float(let v)? = args.first { return v }; if case .int(let i)? = args.first { return Float(i) }; return nil }
    public var int: Int? { if case .int(let i)? = args.first { return Int(i) }; if case .float(let v)? = args.first { return Int(v) }; return nil }
    public var string: String? { if case .string(let s)? = args.first { return s }; return nil }
    public var blob: Data? { if case .blob(let b)? = args.first { return b }; return nil }

    // MARK: codificação

    private static func padded(_ d: Data) -> Data {
        var d = d
        d.append(0)                                 // termina a string
        while d.count % 4 != 0 { d.append(0) }
        return d
    }

    public func encoded() -> Data {
        var out = OSCMessage.padded(Data(address.utf8))
        var tags = ","
        var payload = Data()
        for a in args {
            switch a {
            case .int(let i):
                tags += "i"
                withUnsafeBytes(of: i.bigEndian) { payload.append(contentsOf: $0) }
            case .float(let f):
                tags += "f"
                withUnsafeBytes(of: f.bitPattern.bigEndian) { payload.append(contentsOf: $0) }
            case .string(let s):
                tags += "s"
                payload.append(OSCMessage.padded(Data(s.utf8)))
            case .blob(let b):
                tags += "b"
                withUnsafeBytes(of: Int32(b.count).bigEndian) { payload.append(contentsOf: $0) }
                payload.append(b)
                while payload.count % 4 != 0 { payload.append(0) }
            }
        }
        out.append(OSCMessage.padded(Data(tags.utf8)))
        out.append(payload)
        return out
    }

    // MARK: decodificação

    public static func decode(_ data: Data) -> OSCMessage? {
        let bytes = [UInt8](data)
        var pos = 0
        func readString() -> String? {
            guard pos < bytes.count, let end = bytes[pos...].firstIndex(of: 0) else { return nil }
            let s = String(decoding: bytes[pos..<end], as: UTF8.self)
            pos = (end + 4) & ~3
            return s
        }
        func readU32() -> UInt32? {
            guard pos + 4 <= bytes.count else { return nil }
            let v = bytes[pos..<pos + 4].reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
            pos += 4
            return v
        }
        guard let address = readString(), address.hasPrefix("/") else { return nil }
        guard pos < bytes.count else { return OSCMessage(address) }
        guard let tags = readString(), tags.hasPrefix(",") else { return OSCMessage(address) }
        var args: [Arg] = []
        for t in tags.dropFirst() {
            switch t {
            case "i": guard let v = readU32() else { return nil }; args.append(.int(Int32(bitPattern: v)))
            case "f": guard let v = readU32() else { return nil }; args.append(.float(Float(bitPattern: v)))
            case "s": guard let s = readString() else { return nil }; args.append(.string(s))
            case "b":
                guard let n = readU32(), pos + Int(n) <= bytes.count else { return nil }
                args.append(.blob(Data(bytes[pos..<pos + Int(n)])))
                pos = (pos + Int(n) + 3) & ~3
            default: return nil
            }
        }
        return OSCMessage(address, args)
    }
}
