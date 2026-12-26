import Foundation
import AudioQCCore

/// audioqc x32 <ip|procurar> [--segundos N] [--porta N]  — lê a mesa (só leitura) e mostra canais e dicas.
/// audioqc x32-sim [--porta N]                           — liga uma X32 simulada para testes.
func runX32Command(_ args: [String]) -> Int32 {
    func opt(_ name: String) -> String? {
        guard let i = args.firstIndex(of: name), i + 1 < args.count else { return nil }
        return args[i + 1]
    }
    let port = opt("--porta").flatMap(UInt16.init) ?? X32.port

    if args.first == "x32-sim" {
        let sim = X32Simulator(port: port)
        guard sim.start() else { print("Não consegui abrir a porta UDP \(port)."); return 1 }
        print("X32 simulada ouvindo na porta UDP \(port). Ctrl+C para sair.")
        while true { Thread.sleep(forTimeInterval: 60) }
    }

    guard args.count >= 2 else {
        print("uso: audioqc x32 <ip-da-mesa | procurar> [--segundos 6] [--porta 10023]")
        return 2
    }
    var host = args[1]
    if host == "procurar" || host == "auto" {
        print("Procurando X32/M32 na rede…")
        let found = X32Client.discover(port: port)
        guard let first = found.first else {
            print("Nenhuma mesa respondeu. Confira se o Mac está na mesma rede da X32 (cabo na porta ETHERNET/REMOTE da mesa) e informe o IP: audioqc x32 192.168.0.64")
            return 1
        }
        for f in found { print("  • \(f.name) (\(f.model), firmware \(f.firmware)) em \(f.ip)") }
        host = first.ip
    }
    let seconds = opt("--segundos").flatMap(Double.init) ?? 6
    let map = opt("--canais").map(ChannelMap.parse) ?? ChannelMap()
    let client = X32Client(host: host, port: port)
    client.start()
    print("Lendo a mesa em \(host) por \(Int(seconds)) s (somente leitura)…")
    Thread.sleep(forTimeInterval: seconds)
    var st = client.state
    st.channelMap = map
    let status = client.status
    client.stop()
    guard st.parametersRead > 0 else {
        print("A mesa não respondeu (\(status)). Confira o IP e se o Mac está na mesma rede.")
        return 1
    }
    print("\n\(st.deviceName.isEmpty ? "X32" : st.deviceName) \(st.model) · firmware \(st.firmware) · \(st.parametersRead) parâmetros lidos\n")
    for c in st.allChannels where !c.name.isEmpty || !c.muted {
        let role = st.role(of: c).map { " [\($0.label)]" } ?? ""
        let meter = c.peakHoldDB > -100 ? String(format: "%6.1f dBFS", c.peakHoldDB) : "    —     "
        let gr = c.compOn ? String(format: " GR comp %.0f dB", c.compGRDB) : ""
        let name = c.name.padding(toLength: 12, withPad: " ", startingAt: 0)
        print(c.shortNumber.padding(toLength: 4, withPad: " ", startingAt: 0) + name + (c.muted ? "(mudo) " : "") + meter + "  " + c.summary + gr + role)
    }
    print("MAIN LR: \(st.main.summary)")
    let findings = Diagnostics.mixerFindings(st, kind: .mixed)
    print(findings.isEmpty ? "\nNada a corrigir na mesa." : "\nO QUE A MESA MOSTRA:")
    for f in findings {
        print("• \(f.operatorTitle ?? f.title)\n  → \(f.operatorAction ?? f.suggestion)")
        if let eq = f.eq { print("  🎛  \(MixerProfile.x32.instruction(eq))") }
        if let d = f.dyn { print("  🎚  \(MixerProfile.x32.instruction(d))") }
    }
    return 0
}
