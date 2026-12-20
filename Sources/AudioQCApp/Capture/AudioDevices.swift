#if os(macOS)
import Foundation
import CoreAudio
import AppKit

/// Um app (ou família de processos, ex.: Chrome + helpers) que toca áudio.
struct AppAudioSource: Identifiable, Hashable {
    var id: String { groupKey }
    var groupKey: String          // bundle ID do app "pai"
    var name: String
    var processObjectIDs: [AudioObjectID]
    var isPlaying: Bool
}

struct InputDevice: Identifiable, Hashable {
    var id: AudioDeviceID
    var name: String
    var uid: String
    var inputChannels: Int
}

enum CAError: Error, CustomStringConvertible {
    case status(String, OSStatus)
    case message(String)
    var description: String {
        switch self {
        case .status(let what, let s): return "\(what) (OSStatus \(s))"
        case .message(let m): return m
        }
    }
}

@inline(__always)
func check(_ s: OSStatus, _ what: String) throws {
    if s != noErr { throw CAError.status(what, s) }
}

enum AudioDevices {
    static let system = AudioObjectID(kAudioObjectSystemObject)

    static func address(_ sel: AudioObjectPropertySelector,
                        _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: sel, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    static func objectList(_ obj: AudioObjectID, _ sel: AudioObjectPropertySelector) -> [AudioObjectID] {
        var addr = address(sel)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(obj, &addr, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(obj, &addr, 0, nil, &size, &ids) == noErr else { return [] }
        return ids
    }

    static func get<T>(_ obj: AudioObjectID, _ sel: AudioObjectPropertySelector, _ initial: T,
                       scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> T? {
        var addr = address(sel, scope)
        var value = initial
        var size = UInt32(MemoryLayout<T>.size)
        let st = withUnsafeMutablePointer(to: &value) { AudioObjectGetPropertyData(obj, &addr, 0, nil, &size, $0) }
        return st == noErr ? value : nil
    }

    static func string(_ obj: AudioObjectID, _ sel: AudioObjectPropertySelector) -> String? {
        var addr = address(sel)
        var cf: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        let st = withUnsafeMutablePointer(to: &cf) { AudioObjectGetPropertyData(obj, &addr, 0, nil, &size, $0) }
        guard st == noErr, let cf else { return nil }
        return cf.takeRetainedValue() as String
    }

    // MARK: Saída padrão

    static func defaultOutputDevice() -> AudioDeviceID? {
        get(system, kAudioHardwarePropertyDefaultOutputDevice, AudioDeviceID(0)).flatMap { $0 == 0 ? nil : $0 }
    }

    static func deviceUID(_ dev: AudioDeviceID) -> String? { string(dev, kAudioDevicePropertyDeviceUID) }

    // MARK: Processos que tocam áudio (macOS 14.2+)

    static func audioApps() -> [AppAudioSource] {
        let running = NSWorkspace.shared.runningApplications
        let ownPID = ProcessInfo.processInfo.processIdentifier
        var groups: [String: AppAudioSource] = [:]
        for obj in objectList(system, kAudioHardwarePropertyProcessObjectList) {
            guard let pid = get(obj, kAudioProcessPropertyPID, pid_t(0)), pid != ownPID else { continue }
            let bundle = string(obj, kAudioProcessPropertyBundleID) ?? ""
            let playing = (get(obj, kAudioProcessPropertyIsRunningOutput, UInt32(0)) ?? 0) != 0
            // Agrupa helpers no app pai: com.google.Chrome.helper → com.google.Chrome
            let parent = running
                .filter { app in
                    guard let b = app.bundleIdentifier, !b.isEmpty else { return false }
                    return bundle == b || bundle.hasPrefix(b + ".")
                }
                .max { ($0.bundleIdentifier?.count ?? 0) < ($1.bundleIdentifier?.count ?? 0) }
            var key = parent?.bundleIdentifier ?? (bundle.isEmpty ? "pid.\(pid)" : bundle)
            var name = parent?.localizedName
                ?? NSRunningApplication(processIdentifier: pid)?.localizedName
                ?? (bundle.isEmpty ? "PID \(pid)" : bundle)
            if bundle.hasPrefix("com.apple.WebKit") { key = "com.apple.WebKit"; name = "Safari / WebKit" }
            if var g = groups[key] {
                g.processObjectIDs.append(obj)
                g.isPlaying = g.isPlaying || playing
                groups[key] = g
            } else {
                groups[key] = AppAudioSource(groupKey: key, name: name, processObjectIDs: [obj], isPlaying: playing)
            }
        }
        return groups.values.sorted {
            $0.isPlaying != $1.isPlaying ? $0.isPlaying : $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }

    // MARK: Dispositivos de entrada (placas)

    static func inputDevices() -> [InputDevice] {
        objectList(system, kAudioHardwarePropertyDevices).compactMap { dev in
            let chs = inputChannelCount(dev)
            guard chs > 0, let name = string(dev, kAudioObjectPropertyName),
                  let uid = deviceUID(dev) else { return nil }
            // ignora dispositivos agregados privados criados por nós
            if name.hasPrefix("AudioQC-Tap") { return nil }
            return InputDevice(id: dev, name: name, uid: uid, inputChannels: chs)
        }
    }

    static func inputChannelCount(_ dev: AudioDeviceID) -> Int {
        var addr = address(kAudioDevicePropertyStreamConfiguration, kAudioDevicePropertyScopeInput)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(dev, &addr, 0, nil, &size) == noErr, size > 0 else { return 0 }
        let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { raw.deallocate() }
        guard AudioObjectGetPropertyData(dev, &addr, 0, nil, &size, raw) == noErr else { return 0 }
        let abl = UnsafeMutableAudioBufferListPointer(raw.assumingMemoryBound(to: AudioBufferList.self))
        return abl.reduce(0) { $0 + Int($1.mNumberChannels) }
    }
}
#endif
