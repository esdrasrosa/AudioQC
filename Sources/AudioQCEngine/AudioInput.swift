import Foundation
import AudioQCCore

/// Uma fonte de áudio (som do sistema, placa, arquivo…). Entrega blocos L/R em float.
public protocol AudioInput: AnyObject {
    var name: String { get }
    var sampleRate: Double { get }
    var channelCount: Int { get }
    /// Começa a entregar áudio. O callback roda na thread de áudio: deve ser rápido.
    func start(_ onAudio: @escaping (UnsafeBufferPointer<Float>, UnsafeBufferPointer<Float>?) -> Void) throws
    func stop()
}

/// Item da lista de fontes que aparece na interface.
public struct InputDescriptor: Codable, Sendable, Hashable {
    public var id: String
    public var name: String
    /// "sistema" (o que sai nas caixas/fones: a live), "entrada" (placa/mesa/microfone) ou "arquivo".
    public var kind: String
    public var isDefault: Bool
    public init(id: String, name: String, kind: String, isDefault: Bool = false) {
        self.id = id; self.name = name; self.kind = kind; self.isDefault = isDefault
    }
}

/// Lista e abre as fontes de áudio deste sistema.
public protocol AudioInputProvider: AnyObject {
    func list() -> [InputDescriptor]
    func open(id: String?) throws -> AudioInput
}

public struct AudioInputError: LocalizedError {
    public let message: String
    public init(_ m: String) { message = m }
    public var errorDescription: String? { message }
}

/// Toca um arquivo WAV em tempo real, em loop (demonstração e testes do motor).
public final class WAVFileInput: AudioInput, @unchecked Sendable {
    public let name: String
    public let sampleRate: Double
    public let channelCount: Int
    private let left: [Float], right: [Float]?
    private var running = false
    private let lock = NSLock()

    public init(url: URL) throws {
        let a = try WAV.read(url: url)
        name = "Arquivo: \(url.lastPathComponent)"
        sampleRate = a.sampleRate
        channelCount = min(2, a.channels.count)
        left = a.channels[0]
        right = a.channels.count > 1 ? a.channels[1] : nil
    }

    public func start(_ onAudio: @escaping (UnsafeBufferPointer<Float>, UnsafeBufferPointer<Float>?) -> Void) throws {
        lock.lock(); running = true; lock.unlock()
        let block = Int(sampleRate / 50)       // 20 ms
        let l = left, r = right
        Thread { [weak self] in
            var pos = 0
            var next = Date()
            while self?.isRunning == true {
                let end = min(l.count, pos + block)
                l[pos..<end].withUnsafeBufferPointer { lp in
                    if let r { r[pos..<end].withUnsafeBufferPointer { rp in onAudio(lp, rp) } } else { onAudio(lp, nil) }
                }
                pos = end >= l.count ? 0 : end
                next = next.addingTimeInterval(Double(block) / (self?.sampleRate ?? 48_000))
                let wait = next.timeIntervalSinceNow
                if wait > 0 { Thread.sleep(forTimeInterval: wait) }
            }
        }.start()
    }

    var isRunning: Bool { lock.lock(); defer { lock.unlock() }; return running }
    public func stop() { lock.lock(); running = false; lock.unlock() }
}

/// Provedor só com arquivos (Linux e testes).
public final class FileInputProvider: AudioInputProvider {
    public var files: [URL]
    public init(files: [URL]) { self.files = files }
    public func list() -> [InputDescriptor] {
        files.enumerated().map { InputDescriptor(id: "arquivo:\($0.offset)", name: $0.element.lastPathComponent, kind: "arquivo", isDefault: $0.offset == 0) }
    }
    public func open(id: String?) throws -> AudioInput {
        let idx = id.flatMap { Int($0.replacingOccurrences(of: "arquivo:", with: "")) } ?? 0
        guard files.indices.contains(idx) else { throw AudioInputError("Nenhum arquivo de áudio para tocar.") }
        return try WAVFileInput(url: files[idx])
    }
}
