import Foundation
#if os(Windows)
import WinSDK
#elseif canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// Opções de socket com o mesmo nome nos três sistemas.
public enum NetSocketOption {
    public static var reuseAddress: Int32 { Int32(SO_REUSEADDR) }
}

/// Socket IPv4 mínimo, igual em macOS, Linux e Windows (Winsock).
/// Usado pela leitura da X32 (UDP), pelo painel web (TCP) e pelos testes.
public final class NetSocket: @unchecked Sendable {
    #if os(Windows)
    public typealias Handle = SOCKET
    static let invalid: Handle = SOCKET.max
    #else
    public typealias Handle = Int32
    static let invalid: Handle = -1
    #endif

    public private(set) var handle: Handle
    private let lock = NSLock()

    public var isOpen: Bool { lock.lock(); defer { lock.unlock() }; return handle != NetSocket.invalid }

    private init(_ h: Handle) { handle = h }
    deinit { close() }

    // MARK: criação

    static let startup: Void = {
        #if os(Windows)
        var data = WSADATA()
        _ = WSAStartup(WORD(0x0202), &data)
        #endif
    }()

    private static func make(stream: Bool) -> NetSocket? {
        _ = startup
        #if os(Windows)
        let h = WinSDK.socket(AF_INET, stream ? SOCK_STREAM : SOCK_DGRAM, 0)
        #elseif canImport(Glibc)
        let h = Glibc.socket(AF_INET, Int32(stream ? SOCK_STREAM.rawValue : SOCK_DGRAM.rawValue), 0)
        #else
        let h = Darwin.socket(AF_INET, stream ? SOCK_STREAM : SOCK_DGRAM, 0)
        #endif
        guard h != invalid else { return nil }
        let s = NetSocket(h)
        #if canImport(Darwin) && !os(Windows)
        s.setOption(SO_NOSIGPIPE, 1)
        #endif
        return s
    }

    public static func udp() -> NetSocket? { make(stream: false) }
    public static func tcp() -> NetSocket? { make(stream: true) }

    /// TCP escutando em todas as interfaces.
    public static func listen(port: UInt16, backlog: Int32 = 16) -> NetSocket? {
        guard let s = tcp() else { return nil }
        s.setOption(SO_REUSEADDR, 1)
        guard s.bind(port: port) else { s.close(); return nil }
        #if os(Windows)
        let ok = WinSDK.listen(s.handle, backlog) == 0
        #elseif canImport(Glibc)
        let ok = Glibc.listen(s.handle, backlog) == 0
        #else
        let ok = Darwin.listen(s.handle, backlog) == 0
        #endif
        guard ok else { s.close(); return nil }
        return s
    }

    // MARK: endereços (montados à mão: igual nos três sistemas)

    public struct Address: Sendable, Equatable {
        public var ip: (UInt8, UInt8, UInt8, UInt8)
        public var port: UInt16
        public var text: String { "\(ip.0).\(ip.1).\(ip.2).\(ip.3)" }
        public static func == (a: Address, b: Address) -> Bool { a.text == b.text && a.port == b.port }

        public init?(_ host: String, port: UInt16) {
            let p = host.split(separator: ".").compactMap { UInt8($0) }
            guard p.count == 4, host.split(separator: ".").count == 4 else { return nil }
            ip = (p[0], p[1], p[2], p[3]); self.port = port
        }
        init(ip: (UInt8, UInt8, UInt8, UInt8), port: UInt16) { self.ip = ip; self.port = port }

        func sockaddr() -> sockaddr_in {
            var a = sockaddr_in()
            #if os(Windows)
            a.sin_family = ADDRESS_FAMILY(AF_INET)
            #else
            a.sin_family = sa_family_t(AF_INET)
            #endif
            a.sin_port = port.bigEndian
            withUnsafeMutableBytes(of: &a.sin_addr) { b in b[0] = ip.0; b[1] = ip.1; b[2] = ip.2; b[3] = ip.3 }
            return a
        }

        static func from(_ a: sockaddr_in) -> Address {
            var addr = a.sin_addr
            let ip = withUnsafeBytes(of: &addr) { b in (b[0], b[1], b[2], b[3]) }
            return Address(ip: ip, port: UInt16(bigEndian: a.sin_port))
        }
    }

    // MARK: opções

    @discardableResult
    public func setOption(_ name: Int32, _ value: Int32) -> Bool {
        var v = value
        #if os(Windows)
        return withUnsafePointer(to: &v) { p in
            p.withMemoryRebound(to: CChar.self, capacity: 4) {
                WinSDK.setsockopt(handle, SOL_SOCKET, name, $0, Int32(MemoryLayout<Int32>.size)) == 0
            }
        }
        #else
        return setsockopt(handle, SOL_SOCKET, name, &v, socklen_t(MemoryLayout<Int32>.size)) == 0
        #endif
    }

    /// Tempo máximo de espera em recv (ms).
    public func setReceiveTimeout(ms: Int) {
        #if os(Windows)
        var t = DWORD(ms)
        _ = withUnsafePointer(to: &t) { p in
            p.withMemoryRebound(to: CChar.self, capacity: 4) {
                WinSDK.setsockopt(handle, SOL_SOCKET, SO_RCVTIMEO, $0, Int32(MemoryLayout<DWORD>.size))
            }
        }
        #else
        var tv = timeval()
        tv.tv_sec = .init(ms / 1000)
        tv.tv_usec = .init((ms % 1000) * 1000)
        setsockopt(handle, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        #endif
    }

    public func enableBroadcast() { setOption(SO_BROADCAST, 1) }

    @discardableResult
    public func bind(port: UInt16) -> Bool {
        var a = sockaddr_in()
        #if os(Windows)
        a.sin_family = ADDRESS_FAMILY(AF_INET)
        #else
        a.sin_family = sa_family_t(AF_INET)
        #endif
        a.sin_port = port.bigEndian            // sin_addr zerado = todas as interfaces
        return withUnsafePointer(to: &a) { p in
            p.withMemoryRebound(to: sockaddr.self, capacity: 1) { sp in
                #if os(Windows)
                WinSDK.bind(handle, sp, Int32(MemoryLayout<sockaddr_in>.size)) == 0
                #elseif canImport(Glibc)
                Glibc.bind(handle, sp, socklen_t(MemoryLayout<sockaddr_in>.size)) == 0
                #else
                Darwin.bind(handle, sp, socklen_t(MemoryLayout<sockaddr_in>.size)) == 0
                #endif
            }
        }
    }

    // MARK: UDP

    @discardableResult
    public func send(_ data: Data, to addr: Address) -> Bool {
        var a = addr.sockaddr()
        let n: Int = data.withUnsafeBytes { buf in
            withUnsafePointer(to: &a) { p in
                p.withMemoryRebound(to: sockaddr.self, capacity: 1) { sp in
                    #if os(Windows)
                    Int(WinSDK.sendto(handle, buf.baseAddress?.assumingMemoryBound(to: CChar.self), Int32(buf.count), 0,
                                      sp, Int32(MemoryLayout<sockaddr_in>.size)))
                    #elseif canImport(Glibc)
                    Glibc.sendto(handle, buf.baseAddress, buf.count, 0, sp, socklen_t(MemoryLayout<sockaddr_in>.size))
                    #else
                    Darwin.sendto(handle, buf.baseAddress, buf.count, 0, sp, socklen_t(MemoryLayout<sockaddr_in>.size))
                    #endif
                }
            }
        }
        return n == data.count
    }

    /// Recebe um pacote (nil se o tempo de espera acabou ou o socket fechou).
    public func receiveFrom(max: Int = 65_536) -> (Data, Address)? {
        var buf = [UInt8](repeating: 0, count: max)
        var a = sockaddr_in()
        #if os(Windows)
        var len = Int32(MemoryLayout<sockaddr_in>.size)
        #else
        var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        #endif
        let n: Int = buf.withUnsafeMutableBytes { b in
            withUnsafeMutablePointer(to: &a) { p in
                p.withMemoryRebound(to: sockaddr.self, capacity: 1) { sp in
                    #if os(Windows)
                    Int(WinSDK.recvfrom(handle, b.baseAddress?.assumingMemoryBound(to: CChar.self), Int32(b.count), 0, sp, &len))
                    #elseif canImport(Glibc)
                    Glibc.recvfrom(handle, b.baseAddress, b.count, 0, sp, &len)
                    #else
                    Darwin.recvfrom(handle, b.baseAddress, b.count, 0, sp, &len)
                    #endif
                }
            }
        }
        guard n > 0 else { return nil }
        return (Data(buf[0..<n]), Address.from(a))
    }

    // MARK: TCP

    public func accept() -> (NetSocket, Address)? {
        var a = sockaddr_in()
        #if os(Windows)
        var len = Int32(MemoryLayout<sockaddr_in>.size)
        #else
        var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        #endif
        let h: Handle = withUnsafeMutablePointer(to: &a) { p in
            p.withMemoryRebound(to: sockaddr.self, capacity: 1) { sp in
                #if os(Windows)
                WinSDK.accept(handle, sp, &len)
                #elseif canImport(Glibc)
                Glibc.accept(handle, sp, &len)
                #else
                Darwin.accept(handle, sp, &len)
                #endif
            }
        }
        guard h != NetSocket.invalid else { return nil }
        let s = NetSocket(h)
        #if canImport(Darwin) && !os(Windows)
        s.setOption(SO_NOSIGPIPE, 1)
        #endif
        return (s, Address.from(a))
    }

    public func connect(to addr: Address) -> Bool {
        var a = addr.sockaddr()
        return withUnsafePointer(to: &a) { p in
            p.withMemoryRebound(to: sockaddr.self, capacity: 1) { sp in
                #if os(Windows)
                WinSDK.connect(handle, sp, Int32(MemoryLayout<sockaddr_in>.size)) == 0
                #elseif canImport(Glibc)
                Glibc.connect(handle, sp, socklen_t(MemoryLayout<sockaddr_in>.size)) == 0
                #else
                Darwin.connect(handle, sp, socklen_t(MemoryLayout<sockaddr_in>.size)) == 0
                #endif
            }
        }
    }

    /// Recebe até `max` bytes (0 ou menos = fim/erro/tempo esgotado).
    public func receive(max: Int = 4096) -> Data? {
        var buf = [UInt8](repeating: 0, count: max)
        let n: Int = buf.withUnsafeMutableBytes { b in
            #if os(Windows)
            Int(WinSDK.recv(handle, b.baseAddress?.assumingMemoryBound(to: CChar.self), Int32(b.count), 0))
            #elseif canImport(Glibc)
            Glibc.recv(handle, b.baseAddress, b.count, 0)
            #else
            Darwin.recv(handle, b.baseAddress, b.count, 0)
            #endif
        }
        guard n > 0 else { return nil }
        return Data(buf[0..<n])
    }

    /// Envia tudo (em TCP o sistema pode aceitar só parte de cada vez).
    @discardableResult
    public func sendAll(_ data: Data) -> Bool {
        var sent = 0
        return data.withUnsafeBytes { buf -> Bool in
            while sent < buf.count {
                let p = buf.baseAddress! + sent
                #if os(Windows)
                let n = Int(WinSDK.send(handle, p.assumingMemoryBound(to: CChar.self), Int32(buf.count - sent), 0))
                #elseif canImport(Glibc)
                let n = Glibc.send(handle, p, buf.count - sent, Int32(MSG_NOSIGNAL))
                #else
                let n = Darwin.send(handle, p, buf.count - sent, 0)
                #endif
                if n <= 0 { return false }
                sent += n
            }
            return true
        }
    }

    /// Endereço local deste socket (depois de connect/bind).
    public func localAddress() -> Address? {
        var a = sockaddr_in()
        #if os(Windows)
        var len = Int32(MemoryLayout<sockaddr_in>.size)
        #else
        var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        #endif
        let ok: Bool = withUnsafeMutablePointer(to: &a) { p in
            p.withMemoryRebound(to: sockaddr.self, capacity: 1) { sp in
                #if os(Windows)
                WinSDK.getsockname(handle, sp, &len) == 0
                #elseif canImport(Glibc)
                Glibc.getsockname(handle, sp, &len) == 0
                #else
                Darwin.getsockname(handle, sp, &len) == 0
                #endif
            }
        }
        return ok ? Address.from(a) : nil
    }

    public func close() {
        lock.lock()
        let h = handle
        handle = NetSocket.invalid
        lock.unlock()
        guard h != NetSocket.invalid else { return }
        #if os(Windows)
        _ = WinSDK.shutdown(h, Int32(SD_BOTH))
        _ = WinSDK.closesocket(h)
        #elseif canImport(Glibc)
        _ = Glibc.shutdown(h, Int32(SHUT_RDWR))
        _ = Glibc.close(h)
        #else
        _ = Darwin.shutdown(h, SHUT_RDWR)
        _ = Darwin.close(h)
        #endif
    }
}

/// Faz o texto impresso aparecer na hora (inclusive quando a saída vai para um arquivo).
/// No Windows não é preciso (e o `stdout` do C não chega ao Swift).
public func enableLineBufferedOutput() {
    #if !os(Windows)
    setvbuf(stdout, nil, _IOLBF, 0)
    #endif
}
