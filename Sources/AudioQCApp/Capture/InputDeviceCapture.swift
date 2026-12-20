#if os(macOS)
import Foundation
import AVFoundation
import CoreAudio
import AudioToolbox
import AudioQCCore

/// Captura de uma placa de áudio / interface (entrada física) via AVAudioEngine.
/// Permite escolher o par de canais (1-2, 3-4, ...) de interfaces multicanal.
final class InputDeviceCapture {
    private let engine: CaptureEngine
    private var avEngine: AVAudioEngine?

    init(engine: CaptureEngine) { self.engine = engine }

    deinit { stop() }

    /// `firstChannel` é 0-based. `stereo` = usar firstChannel e firstChannel+1.
    func start(device: AudioDeviceID, firstChannel: Int, stereo: Bool, thresholds: AlertThresholds) throws -> (Double, Int) {
        stop()
        let av = AVAudioEngine()
        let input = av.inputNode
        guard let au = input.audioUnit else { throw CAError.message("Nó de entrada sem AudioUnit") }
        var dev = device
        try check(AudioUnitSetProperty(au, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0,
                                       &dev, UInt32(MemoryLayout<AudioDeviceID>.size)),
                  "Não foi possível selecionar o dispositivo de entrada")
        let fmt = input.outputFormat(forBus: 0)
        let chs = Int(fmt.channelCount)
        guard chs > 0, fmt.sampleRate > 0 else { throw CAError.message("Dispositivo sem canais de entrada ativos") }
        let first = min(firstChannel, chs - 1)
        let useStereo = stereo && first + 1 < chs
        engine.configure(sampleRate: fmt.sampleRate, channels: useStereo ? 2 : 1, thresholds: thresholds)

        let eng = engine
        input.installTap(onBus: 0, bufferSize: 1024, format: fmt) { buffer, _ in
            guard let data = buffer.floatChannelData else { return }
            let n = Int(buffer.frameLength)
            let stride = buffer.stride
            eng.feed(left: data[first], leftStride: stride,
                     right: useStereo ? data[first + 1] : nil, rightStride: stride, frames: n)
        }
        av.prepare()
        try av.start()
        avEngine = av
        return (fmt.sampleRate, useStereo ? 2 : 1)
    }

    func stop() {
        guard let av = avEngine else { return }
        av.inputNode.removeTap(onBus: 0)
        av.stop()
        avEngine = nil
    }
}
#endif
