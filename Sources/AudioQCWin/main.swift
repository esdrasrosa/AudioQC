import Foundation
import AudioQCCore
import AudioQCEngine

// AudioQC para Windows (e Linux): mede o som que vai para a live e abre a interface no navegador.

enableLineBufferedOutput()

func openBrowser(_ url: String) {
    let p = Process()
    #if os(Windows)
    p.executableURL = URL(fileURLWithPath: ProcessInfo.processInfo.environment["ComSpec"] ?? "C:\\Windows\\System32\\cmd.exe")
    p.arguments = ["/c", "start", "", url]
    #elseif os(macOS)
    p.executableURL = URL(fileURLWithPath: "/usr/bin/open")
    p.arguments = [url]
    #else
    p.executableURL = URL(fileURLWithPath: "/usr/bin/xdg-open")
    p.arguments = [url]
    #endif
    try? p.run()
}

let args = CommandLine.arguments
let noBrowser = args.contains("--sem-navegador")
let engine = LiveEngine(dataDir: LiveEngine.defaultDataDir, provider: MiniaudioProvider())

if let err = engine.boot() {
    // a porta já está em uso: quase sempre é outro AudioQC aberto. Abre a página dele e sai.
    print(err)
    if !noBrowser { openBrowser(engine.localURL + "#controles") }
    exit(0)
}

print("""
    ===============================================
     AudioQC está rodando.
     Interface: \(engine.localURL)
    """)
for u in engine.server.urls() { print(" Celular (mesma rede): \(u)") }
print("""
     Para sair, feche esta janela.
    ===============================================
    """)
if !noBrowser { openBrowser(engine.localURL + "#resumo") }
while true { Thread.sleep(forTimeInterval: 3600) }
