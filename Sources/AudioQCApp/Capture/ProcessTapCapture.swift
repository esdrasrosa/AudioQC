#if os(macOS)
import Foundation
import CoreAudio
import AudioToolbox
import AudioQCCore

/// Captura do áudio do sistema ou de apps específicos via Core Audio Taps
/// (macOS 14.2+), sem driver virtual (BlackHole/Loopback).
///
/// Fluxo: CATapDescription → AudioHardwareCreateProcessTap → dispositivo
/// agregado privado contendo só o tap → IOProc lê os buffers PCM float.
/// Baseado no LUFSBar (MIT) e no exemplo "Capturing system audio with Core Audio taps" da Apple.
final class ProcessTapCapture {
    enum Target: Equatable {
        case systemWide
        case processes([AudioObjectID])
    }

    private let engine: CaptureEngine
    private var tapID = AudioObjectID(kAudioObjectUnknown)
    private var aggregateID = AudioObjectID(kAudioObjectUnknown)
    private var ioProcID: AudioDeviceIOProcID?
    private let queue = DispatchQueue(label: "AudioQC.tap", qos: .userInteractive)

    init(engine: CaptureEngine) { self.engine = engine }

    deinit { stop() }

    /// Inicia a captura. Retorna (taxa de amostragem, canais).
    func start(_ target: Target, thresholds: AlertThresholds) throws -> (Double, Int) {
        stop()
        guard let outDev = AudioDevices.defaultOutputDevice(),
              let outUID = AudioDevices.deviceUID(outDev) else {
            throw CAError.message("Sem dispositivo de saída padrão")
        }

        let desc: CATapDescription
        switch target {
        case .systemWide:
            // Tap ligado ao dispositivo de saída, sem mixdown (energia correta p/ LUFS).
            desc = CATapDescription()
            desc.isMixdown = false
            desc.isMono = false
            desc.deviceUID = outUID
            desc.stream = 0          // obrigatório; sem isso o tap nunca entrega callbacks
            desc.isExclusive = true  // "todos os processos exceto a lista (vazia)"
            desc.processes = []
        case .processes(let ids):
            guard !ids.isEmpty else { throw CAError.message("Nenhum processo selecionado") }
            desc = CATapDescription(stereoMixdownOfProcesses: ids)
        }
        desc.name = "AudioQC Tap"
        desc.muteBehavior = .unmuted
        desc.isPrivate = true

        var newTap = AudioObjectID(kAudioObjectUnknown)
        try check(AudioHardwareCreateProcessTap(desc, &newTap), "Falha ao criar o tap de áudio (permissão de 'Gravação de áudio do sistema'?)")
        tapID = newTap

        guard let format = AudioDevices.get(tapID, kAudioTapPropertyFormat, AudioStreamBasicDescription()),
              format.mChannelsPerFrame > 0 else {
            stop(); throw CAError.message("Não foi possível ler o formato do tap")
        }
        guard format.mFormatID == kAudioFormatLinearPCM,
              format.mFormatFlags & kAudioFormatFlagIsFloat != 0,
              format.mBitsPerChannel == 32 else {
            stop(); throw CAError.message("Formato do tap não é Float32 (\(format.mBitsPerChannel) bits)")
        }
        let nonInterleaved = format.mFormatFlags & kAudioFormatFlagIsNonInterleaved != 0
        let channels = Int(format.mChannelsPerFrame)

        let aggDesc: [String: Any] = [
            kAudioAggregateDeviceNameKey: "AudioQC-Tap",
            kAudioAggregateDeviceUIDKey: UUID().uuidString,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceTapListKey: [
                [kAudioSubTapUIDKey: desc.uuid.uuidString, kAudioSubTapDriftCompensationKey: true]
            ],
        ]
        var newAgg = AudioObjectID(kAudioObjectUnknown)
        do {
            try check(AudioHardwareCreateAggregateDevice(aggDesc as CFDictionary, &newAgg), "Falha ao criar o dispositivo agregado")
        } catch { stop(); throw error }
        aggregateID = newAgg

        engine.configure(sampleRate: format.mSampleRate, channels: channels, thresholds: thresholds)

        let eng = engine
        var procID: AudioDeviceIOProcID?
        let st = AudioDeviceCreateIOProcIDWithBlock(&procID, aggregateID, queue) { _, inInputData, _, _, _ in
            let abl = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: inInputData))
            guard abl.count > 0 else { return }
            if nonInterleaved || abl.count >= 2 {
                guard let l = abl[0].mData?.assumingMemoryBound(to: Float.self) else { return }
                let frames = Int(abl[0].mDataByteSize) / 4 / max(1, Int(abl[0].mNumberChannels))
                let lStride = max(1, Int(abl[0].mNumberChannels))
                if abl.count >= 2, let r = abl[1].mData?.assumingMemoryBound(to: Float.self) {
                    eng.feed(left: l, leftStride: lStride, right: r, rightStride: max(1, Int(abl[1].mNumberChannels)), frames: frames)
                } else {
                    eng.feed(left: l, leftStride: lStride, right: lStride >= 2 ? l + 1 : nil, rightStride: lStride, frames: frames)
                }
            } else {
                let buf = abl[0]
                guard let base = buf.mData?.assumingMemoryBound(to: Float.self) else { return }
                let ch = max(1, Int(buf.mNumberChannels))
                let frames = Int(buf.mDataByteSize) / 4 / ch
                eng.feed(left: base, leftStride: ch, right: ch >= 2 ? base + 1 : nil, rightStride: ch, frames: frames)
            }
        }
        do {
            try check(st, "Falha ao criar IOProc")
            ioProcID = procID
            try check(AudioDeviceStart(aggregateID, procID), "Falha ao iniciar o dispositivo agregado")
        } catch { stop(); throw error }
        return (format.mSampleRate, min(2, channels))
    }

    func stop() {
        if aggregateID != kAudioObjectUnknown {
            if let ioProcID {
                AudioDeviceStop(aggregateID, ioProcID)
                AudioDeviceDestroyIOProcID(aggregateID, ioProcID)
            }
            AudioHardwareDestroyAggregateDevice(aggregateID)
        }
        if tapID != kAudioObjectUnknown { AudioHardwareDestroyProcessTap(tapID) }
        ioProcID = nil
        aggregateID = AudioObjectID(kAudioObjectUnknown)
        tapID = AudioObjectID(kAudioObjectUnknown)
    }
}
#endif
