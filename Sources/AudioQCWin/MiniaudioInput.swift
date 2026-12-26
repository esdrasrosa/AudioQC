import Foundation
import CMiniaudio
import AudioQCEngine

/// Fontes de áudio pelo miniaudio: no Windows, o som do sistema (loopback WASAPI) e as entradas.
final class MiniaudioProvider: AudioInputProvider {
    func list() -> [InputDescriptor] {
        var buf = [aqc_device_info](repeating: aqc_device_info(), count: 64)
        let n = Int(aqc_list_devices(&buf, Int32(buf.count)))
        var out: [InputDescriptor] = []
        if aqc_loopback_supported() == 1 {
            out.append(InputDescriptor(id: "loop:-1", name: "Som do computador (o que sai nas caixas/fones — a live)", kind: "sistema", isDefault: true))
        }
        for i in 0..<max(0, n) {
            let d = buf[i]
            let name = withUnsafeBytes(of: d.name) { raw in String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self) }
            if d.kind == 0 {
                out.append(InputDescriptor(id: "loop:\(d.index)", name: "Som que sai em: \(name)", kind: "sistema"))
            } else {
                out.append(InputDescriptor(id: "cap:\(d.index)", name: name + (d.isDefault == 1 ? " (entrada padrão)" : ""), kind: "entrada",
                                           isDefault: aqc_loopback_supported() == 0 && d.isDefault == 1))
            }
        }
        return out
    }

    func open(id: String?) throws -> AudioInput {
        let fallback = aqc_loopback_supported() == 1 ? "loop:-1" : "cap:-1"
        let s = id ?? fallback
        let parts = s.split(separator: ":")
        let kind: Int32 = parts.first == "cap" ? 1 : 0
        let index = parts.count > 1 ? Int32(parts[1]) ?? -1 : -1
        return MiniaudioInput(kind: kind, index: index, name: list().first { $0.id == s }?.name ?? "Áudio")
    }
}

/// Uma gravação aberta pelo miniaudio.
final class MiniaudioInput: AudioInput, @unchecked Sendable {
    let name: String
    private(set) var sampleRate: Double = 48_000
    let channelCount = 2
    private let kind: Int32, index: Int32
    private var handle: OpaquePointer?
    fileprivate var onAudio: ((UnsafeBufferPointer<Float>, UnsafeBufferPointer<Float>?) -> Void)?
    fileprivate var left = [Float](repeating: 0, count: 4096), right = [Float](repeating: 0, count: 4096)

    init(kind: Int32, index: Int32, name: String) {
        self.kind = kind; self.index = index; self.name = name
        // a taxa real só é conhecida ao abrir: abre e fecha uma vez para descobrir
        var sr: UInt32 = 0, ch: UInt32 = 0
        var err = [CChar](repeating: 0, count: 256)
        if let h = aqc_open(kind, index, nil, nil, &sr, &ch, &err, Int32(err.count)) {
            if sr > 0 { sampleRate = Double(sr) }
            aqc_close(h)
        }
    }

    func start(_ onAudio: @escaping (UnsafeBufferPointer<Float>, UnsafeBufferPointer<Float>?) -> Void) throws {
        stop()
        self.onAudio = onAudio
        var sr: UInt32 = 0, ch: UInt32 = 0
        var err = [CChar](repeating: 0, count: 256)
        let user = Unmanaged.passUnretained(self).toOpaque()
        guard let h = aqc_open(kind, index, miniaudioCallback, user, &sr, &ch, &err, Int32(err.count)) else {
            let msg = err.withUnsafeBufferPointer { String(cString: $0.baseAddress!) }
            throw AudioInputError(msg.isEmpty ? "Não consegui abrir o áudio." : msg)
        }
        if sr > 0 { sampleRate = Double(sr) }
        handle = h
    }

    func stop() {
        if let h = handle { aqc_close(h); handle = nil }
    }

    deinit { stop() }
}

/// Callback C do miniaudio: separa L/R e entrega ao motor (thread de áudio).
private let miniaudioCallback: aqc_audio_cb = { user, data, frames, channels in
    guard let user, let data else { return }
    let me = Unmanaged<MiniaudioInput>.fromOpaque(user).takeUnretainedValue()
    let n = Int(frames), ch = Int(max(1, channels))
    if me.left.count < n { me.left = [Float](repeating: 0, count: n); me.right = me.left }
    for i in 0..<n {
        me.left[i] = data[i * ch]
        me.right[i] = ch > 1 ? data[i * ch + 1] : data[i * ch]
    }
    me.left.withUnsafeBufferPointer { l in
        me.right.withUnsafeBufferPointer { r in
            me.onAudio?(UnsafeBufferPointer(rebasing: l[0..<n]), UnsafeBufferPointer(rebasing: r[0..<n]))
        }
    }
}
