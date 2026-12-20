#if os(macOS)
import Foundation
import AppKit
import AudioQCCore

enum AppInfo {
    static let repoURL = "https://github.com/esdrasrosa/AudioQC"
    static var version: String {
        let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "dev"
        let b = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "0"
        return "\(v) (\(b))"
    }
    static var chip: String {
        var v: Int32 = 0
        var size = MemoryLayout<Int32>.size
        let arm = sysctlbyname("hw.optional.arm64", &v, &size, nil, 0) == 0 && v == 1
        return arm ? "Apple Silicon" : "Intel"
    }
    static var macOS: String {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        return "\(v.majorVersion).\(v.minorVersion).\(v.patchVersion)"
    }
}

extension AppModel {
    /// Texto para colar num relato de validação/problema no GitHub (sem dados pessoais).
    func supportReport() -> String {
        func f(_ x: Double?) -> String { x.map { $0.isFinite ? String(format: "%.1f", $0) : "−∞" } ?? "—" }
        var lines = [
            "AudioQC \(AppInfo.version) · macOS \(AppInfo.macOS) · \(AppInfo.chip)",
            "Fonte: \(sourceLabel) · capturando: \(isRunning ? "sim" : "não") · \(statusText)",
            "Alvo: \(target.name) · tipo: \(settings.kind.rawValue) · Demucs instalado: \(demucs.isInstalled ? "sim" : "não")",
        ]
        if let m = meter {
            lines.append("Medido \(f(m.elapsedSeconds)) s: Integrated \(f(m.integratedLUFS)) LUFS · Short-term \(f(m.shortTermLUFS)) · " +
                         "True Peak \(f(m.maxTruePeakDBTP)) dBTP · LRA \(f(m.loudnessRangeLU)) LU · " +
                         "Correlação \(String(format: "%.2f", m.averageCorrelation)) · Ruído \(f(m.noiseFloorDBFS)) dBFS")
        }
        if let s = spectrum {
            lines.append("Banda efetiva \(f(s.effectiveBandwidthHz / 1000)) kHz · LTAS \(Int(s.ltasSeconds)) s" +
                         (s.hum.map { " · zumbido \(Int($0.fundamentalHz)) Hz" } ?? ""))
        }
        if let st = stemReport {
            lines.append("Instrumentos: " + st.stems.map { "\($0.kind.shortLabel) \(f($0.relativeToMixLU))" }.joined(separator: " · "))
        }
        if !findings.isEmpty {
            lines.append("Achados: " + findings.prefix(6).map { $0.title }.joined(separator: " | "))
        }
        return lines.joined(separator: "\n")
    }

    /// Copia as informações e abre o formulário de relato no GitHub.
    func reportOnGitHub(template: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(supportReport(), forType: .string)
        lastCopied = Date()
        if let url = URL(string: "\(AppInfo.repoURL)/issues/new?template=\(template)") {
            NSWorkspace.shared.open(url)
        }
    }
}
#endif
