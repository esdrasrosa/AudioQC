import Foundation
import AudioQCCore
import AudioQCEngine

/// audioqc motor <arquivo.wav> [mais.wav…] [--dados pasta] [--x32-sim]
/// Liga o motor completo (o mesmo do Windows) tocando arquivos como se fossem a live.
func runMotorCommand(_ args: [String]) -> Int32 {
    setvbuf(stdout, nil, _IOLBF, 0)
    func opt(_ n: String) -> String? { args.firstIndex(of: n).flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil } }
    let files = args.dropFirst().filter { $0.lowercased().hasSuffix(".wav") }.map { URL(fileURLWithPath: $0) }
    guard !files.isEmpty else { print("uso: audioqc motor <arquivo.wav> [--dados pasta] [--x32-sim]"); return 2 }
    let dir = opt("--dados").map { URL(fileURLWithPath: $0) } ?? LiveEngine.defaultDataDir
    var sim: X32Simulator?
    if args.contains("--x32-sim") {
        let s = X32Simulator(port: X32.port)
        if s.start() { sim = s; print("X32 simulada na porta \(X32.port) (conecte em 127.0.0.1).") }
    }
    let engine = LiveEngine(dataDir: dir, provider: FileInputProvider(files: files))
    if let err = engine.boot() { print(err); return 1 }
    print("AudioQC (motor) no ar: \(engine.localURL)")
    for u in engine.server.urls() { print("  celular: \(u)") }
    _ = sim
    while true { Thread.sleep(forTimeInterval: 60) }
}
