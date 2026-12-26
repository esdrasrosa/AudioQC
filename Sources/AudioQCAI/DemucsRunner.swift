import Foundation
import AudioQCCore

/// Separa voz/bateria/baixo/outros com o Demucs (Meta, MIT), rodando localmente via Python.
/// Instalação: scripts/install-demucs.sh (cria ~/.audioqc/venv).
public struct DemucsRunner: Sendable {
    public struct Failure: LocalizedError { public let errorDescription: String? }

    public var pythonPath: String
    public var model: String
    /// "cpu" ou "mps" (Apple Silicon). Em Mac Intel use cpu.
    public var device: String

    public init(pythonPath: String? = nil, model: String = "htdemucs", device: String? = nil) {
        self.pythonPath = pythonPath ?? DemucsRunner.defaultPython
        self.model = model
        #if arch(arm64)
        self.device = device ?? "mps"
        #else
        self.device = device ?? "cpu"
        #endif
    }

    public static var defaultPython: String {
        #if os(Windows)
        return NSHomeDirectory() + "\\.audioqc\\venv\\Scripts\\python.exe"
        #else
        return NSHomeDirectory() + "/.audioqc/venv/bin/python"
        #endif
    }

    public var isInstalled: Bool {
        #if os(Windows)
        return FileManager.default.fileExists(atPath: pythonPath)
        #else
        return FileManager.default.isExecutableFile(atPath: pythonPath)
        #endif
    }

    #if os(Windows)
    public static let installHint = """
    O Demucs não está instalado. Na pasta do AudioQC, clique com o botão direito em
    instalar-demucs.ps1 → "Executar com o PowerShell" (uma vez; precisa do Python 3.10+ do python.org).
    """
    #else
    public static let installHint = """
    O Demucs não está instalado. No Terminal, dentro da pasta do AudioQC, rode uma vez:
      ./scripts/install-demucs.sh
    (baixa ~1 GB: Python, PyTorch e o modelo de separação; leva alguns minutos)
    """
    #endif

    /// Separa `wav` e devolve os quatro instrumentos lidos da pasta de saída.
    public func separate(wav: URL, workDir: URL) throws -> (stems: [StemKind: (left: [Float], right: [Float]?)], sampleRate: Double) {
        guard isInstalled else { throw Failure(errorDescription: DemucsRunner.installHint) }
        let out = workDir.appendingPathComponent("stems")
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let p = Process()
        p.executableURL = URL(fileURLWithPath: pythonPath)
        p.arguments = ["-m", "demucs.separate", "-n", model, "--float32", "-d", device,
                       "-o", out.path, wav.path]
        var env = ProcessInfo.processInfo.environment
        env["PYTORCH_ENABLE_MPS_FALLBACK"] = "1"
        #if !os(Windows)
        env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"
        #endif
        p.environment = env
        let errFile = workDir.appendingPathComponent("demucs.log")
        _ = FileManager.default.createFile(atPath: errFile.path, contents: nil)
        let h = try FileHandle(forWritingTo: errFile)
        p.standardError = h
        p.standardOutput = h
        try p.run()
        p.waitUntilExit()
        try? h.close()
        let base = wav.deletingPathExtension().lastPathComponent
        let dir = out.appendingPathComponent(model).appendingPathComponent(base)
        guard p.terminationStatus == 0 else {
            let log = (try? String(contentsOf: errFile, encoding: .utf8)) ?? ""
            let tail = log.split(separator: "\n").suffix(4).joined(separator: "\n")
            throw Failure(errorDescription: "O Demucs falhou:\n\(tail)")
        }
        return try DemucsRunner.loadStems(dir: dir)
    }

    /// Lê vocals/drums/bass/other.wav de uma pasta (saída do Demucs ou stems próprios).
    public static func loadStems(dir: URL) throws -> (stems: [StemKind: (left: [Float], right: [Float]?)], sampleRate: Double) {
        var stems: [StemKind: (left: [Float], right: [Float]?)] = [:]
        var rate = 0.0
        for k in StemKind.allCases {
            let url = dir.appendingPathComponent(k.rawValue + ".wav")
            guard FileManager.default.fileExists(atPath: url.path) else { continue }
            let a = try WAV.read(url: url)
            if rate == 0 { rate = a.sampleRate }
            guard a.sampleRate == rate else { throw Failure(errorDescription: "Stems com taxas de amostragem diferentes.") }
            stems[k] = (a.channels[0], a.channels.count > 1 ? a.channels[1] : nil)
        }
        guard !stems.isEmpty else {
            throw Failure(errorDescription: "Nenhum stem (vocals/drums/bass/other.wav) em \(dir.path).")
        }
        return (stems, rate)
    }

    /// Fluxo completo: grava o trecho, separa, mede e apaga os temporários.
    public func analyze(left: [Float], right: [Float]?, sampleRate: Double) throws -> StemReport {
        let work = FileManager.default.temporaryDirectory.appendingPathComponent("audioqc-stems-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: work) }
        let wav = work.appendingPathComponent("trecho.wav")
        try WAV.writeFloat32(url: wav, sampleRate: sampleRate, channels: right.map { [left, $0] } ?? [left])
        let (stems, rate) = try separate(wav: wav, workDir: work)
        return StemAnalyzer.analyze(stems: stems, sampleRate: rate, model: model)
    }
}
