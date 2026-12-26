import Foundation

/// Uma dica para um canal da mesa (ponto de partida, levando em conta o que já está ligado).
public struct ChannelTip: Codable, Sendable, Identifiable {
    public var id: String { title }
    public var severity: Severity
    public var title: String
    public var detail: String
    public var eq: EQHint?
    public var dyn: DynHint?
}

public extension ChannelRole {
    var emoji: String {
        switch self {
        case .voice: return "🎤"
        case .bass: return "🎸"
        case .drums: return "🥁"
        case .keys: return "🎹"
        case .acoustic: return "🪕"
        case .guitar: return "🎸"
        case .playback: return "💻"
        }
    }

    var label: String {
        switch self {
        case .voice: return "Voz"
        case .bass: return "Baixo"
        case .drums: return "Bateria"
        case .keys: return "Teclado"
        case .acoustic: return "Violão"
        case .guitar: return "Guitarra"
        case .playback: return "Playback/PC"
        }
    }
}

public enum ChannelAdvisor {
    static func hz(_ v: Double) -> String {
        v >= 1000 ? String(format: "%.1f kHz", v / 1000).replacingOccurrences(of: ".0 kHz", with: " kHz") : String(format: "%.0f Hz", v)
    }
    static func db(_ v: Double) -> String { String(format: "%@%.1f dB", v >= 0 ? "+" : "−", abs(v)) }

    /// Tudo o que está no canal, uma linha por bloco (entrada, fader, Lo Cut, EQ, compressor, gate).
    public static func details(_ c: X32Channel) -> [String] {
        var out: [String] = []
        if c.number > 0 {
            let peak = c.peakHoldDB > -100 ? String(format: "pico %.0f dBFS", c.peakHoldDB) : "sem sinal"
            let judge = c.peakHoldDB > -3 ? " (alto demais)" : c.peakHoldDB > -100 && c.peakHoldDB < -40 ? " (baixo)" : c.peakHoldDB > -100 ? " (bom)" : ""
            out.append("Entrada: \(peak)\(judge)")
        }
        let f = c.faderDB
        out.append((c.muted ? "MUTE · " : "") + "Fader: " + (f.isFinite ? db(f) : "−∞"))
        if c.isAuxIn {
            out.append("Trim: " + db(c.trimDB) + " (Aux In não tem Lo Cut, compressor nem gate na X32)")
        } else if c.number > 0 {
            out.append(c.hpOn ? "Lo Cut: ligado em \(hz(c.hpfHz)) (\(c.hpSlope) dB/oitava)" : "Lo Cut: desligado")
        }
        let names = c.bands.count == 6 ? ["Low", "Low 2", "Low Mid", "High Mid", "High 2", "High"] : ["Low", "Low Mid", "High Mid", "High"]
        if !c.eqOn {
            out.append("EQ: desligado")
        } else {
            for (i, b) in c.bands.enumerated() {
                let shape = b.type == 0 || b.type == 5 ? "" : " · \(db(b.gainDB))"
                let q = b.type == 2 || b.type == 3 ? String(format: " · Q %.1f", b.q) : ""
                out.append("EQ \(i + 1) \(names[i]): \(b.typeName) · \(hz(b.frequencyHz))\(shape)\(q)" + (b.isNeutral ? " (sem efeito)" : ""))
            }
        }
        if c.isAuxIn {
            // sem dinâmica no Aux In
        } else if c.compOn {
            out.append(String(format: "Compressor: ligado · thr %.0f dB · %@:1 · ataque %.0f ms · release %.0f ms · ganho +%.1f dB · reduzindo %.0f dB agora",
                              c.compThresholdDB, X32Channel.fmtRatio(c.compRatio), c.compAttackMs, c.compReleaseMs, c.compMakeupDB, c.compGRDB))
        } else {
            out.append("Compressor: desligado")
        }
        if c.number > 0 && !c.isAuxIn {
            out.append(c.gateOn ? String(format: "Gate: ligado · thr %.0f dB · range %.0f dB · reduzindo %.0f dB agora", c.gateThresholdDB, c.gateRangeDB, c.gateGRDB)
                                : "Gate: desligado")
        }
        return out
    }

    /// Dicas para o canal conforme o instrumento (pelo nome) e o que já está ligado.
    public static func tips(_ c: X32Channel, in x: X32State? = nil) -> [ChannelTip] {
        var t: [ChannelTip] = []
        func add(_ s: Severity, _ title: String, _ detail: String, eq: EQHint? = nil, dyn: DynHint? = nil) {
            t.append(ChannelTip(severity: s, title: title, detail: detail, eq: eq, dyn: dyn))
        }
        let label = c.label
        let lower = c.name.lowercased()

        if c.number == 0 {
            if !c.compOn {
                add(.warning, "Ligue um limitador no master", "Segura os estouros antes de chegar na live.",
                    dyn: DynHint(.limiter, channel: label, ratio: 100, attack: 1, release: 60, ceiling: -1, gr: 1...3))
            } else if c.compGRDB > 6 {
                add(.info, "O master está comprimindo muito", String(format: "Reduzindo %.0f dB: o som perde a dinâmica. Suba o thr ou baixe um pouco os canais.", c.compGRDB))
            }
            return t
        }

        // nível de entrada (vale para todo canal em uso)
        let gainKnob = c.isAuxIn ? "o volume no computador/player (ou o TRIM do Aux In)" : "o GAIN"
        if !c.muted && c.peakHoldDB > -3 {
            add(.critical, c.isAuxIn ? "Playback/computador alto demais" : "Ganho alto demais",
                "Os picos chegam perto de 0 dBFS: vai distorcer. Baixe \(gainKnob) até picos entre −18 e −6 e compense no fader.")
        } else if !c.muted && c.peakHoldDB > -100 && c.peakHoldDB < -40 {
            add(.info, c.isAuxIn ? "Playback/computador baixo" : "Ganho baixo",
                "Com o som tocando, os picos deveriam ficar entre −18 e −6. Suba \(gainKnob) e baixe o fader para compensar.")
        }
        // EQ exagerado
        for (i, b) in c.bands.enumerated() where c.eqOn && b.gainDB > 6 && b.type != 0 && b.type != 5 {
            add(.info, "EQ \(i + 1) muito puxado (\(db(b.gainDB)) em \(hz(b.frequencyHz)))",
                "Reforços grandes costumam embolar a mix ou dar microfonia. Prefira cortar o que sobra em outra faixa e deixar este em até +4 dB.")
        }
        if c.compOn && c.compGRDB > 12 {
            add(.warning, "Compressão pesada", String(format: "Reduzindo %.0f dB agora. Suba o thr até a redução ficar em 3–6 dB.", c.compGRDB),
                dyn: DynHint(.compressor, channel: label, ratio: c.compRatio, gr: 3...6))
        }

        let role = x?.role(of: c) ?? ChannelRole.detect(c.name)
        func needHPF(_ minHz: Double, _ hzTarget: Double, _ why: String) {
            if c.isAuxIn {
                // Aux In não tem Lo Cut: o mesmo efeito sai da banda 1 do EQ em LCut
                if !(c.eqOn && c.bands.first?.type == 0) {
                    add(.info, "Corte os graves pela banda 1 do EQ (~\(hz(hzTarget)))", why + " No Aux In não há Lo Cut: use a banda Low em modo LCut.",
                        eq: EQHint(.highPass, hzTarget, channel: label))
                }
                return
            }
            if !c.hpOn || c.hpfHz < minHz {
                add(.info, c.hpOn ? "Suba o Lo Cut para ~\(hz(hzTarget))" : "Ligue o Lo Cut em ~\(hz(hzTarget))", why,
                    eq: EQHint(.highPass, hzTarget, channel: label))
            }
        }
        let eqFlat = c.bands.allSatisfy { $0.isNeutral }
        switch role {
        case .voice?:
            needHPF(70, 100, "Tira ronco, batidas no pedestal e o grave que embola com o baixo.")
            if !c.compOn {
                add(.info, "Ligue o compressor (voz mais estável)", "Segura quem fala alto e ajuda quem fala baixo a aparecer.",
                    dyn: DynHint(.compressor, channel: label, threshold: -20, ratio: 3, attack: 10, release: 100, makeup: 3, gr: 3...6,
                                 note: "Ajuste o thr até reduzir 3–6 dB na fala normal"))
            }
            if eqFlat {
                add(.info, "Se a voz soar abafada", "Corte de 2–3 dB no médio-grave limpa a voz.",
                    eq: EQHint(.peak, 300, gain: -3, q: 1.5, channel: label))
                add(.info, "Se faltar clareza", "Um pouco de presença ajuda a entender as palavras.",
                    eq: EQHint(.peak, 3500, gain: 2, q: 1, channel: label))
            }
            if c.gateOn && c.gateRangeDB > 30 {
                add(.info, "Gate muito profundo para voz", String(format: "Range de %.0f dB pode cortar o começo das palavras. Use 10–15 dB.", c.gateRangeDB))
            }
        case .bass?:
            needHPF(25, 35, "Tira o 'sub' que só gasta energia e treme as caixas.")
            if !c.compOn {
                add(.info, "Compressor no baixo", "Deixa as notas do mesmo tamanho e o baixo firme na mix.",
                    dyn: DynHint(.compressor, channel: label, threshold: -20, ratio: 4, attack: 25, release: 150, makeup: 3, gr: 3...6))
            }
            if eqFlat {
                add(.info, "Se o baixo embolar com o bumbo", "Um corte suave no médio-grave abre espaço.",
                    eq: EQHint(.peak, 250, gain: -3, q: 1.2, channel: label))
            }
        case .drums?:
            let isOH = ["oh", "over", "hh", "hat", "chimbal", "prato"].contains { lower.contains($0) }
            let isKick = ["kick", "bumbo", "bd"].contains { lower.contains($0) }
            if isOH {
                needHPF(120, 200, "Nos overheads/chimbal o grave é só vazamento do bumbo e do palco.")
            } else if isKick {
                needHPF(20, 35, "Limpa o sub que não se ouve e só gasta potência.")
                if eqFlat {
                    add(.info, "Bumbo 'de papelão'?", "Corte no médio-grave deixa o bumbo mais limpo.",
                        eq: EQHint(.peak, 380, gain: -4, q: 1.5, channel: label))
                }
            } else {
                needHPF(50, 80, "Caixa e tons não precisam do sub-grave.")
            }
            if c.gateOn == false && !isOH && !isKick {
                add(.info, "Gate ajuda em tons", "Fecha o vazamento entre as batidas (range 10–20 dB).",
                    dyn: DynHint(.gate, channel: label, attack: 1, release: 150, note: "Thr logo abaixo da batida mais fraca"))
            }
        case .acoustic?:
            needHPF(70, 100, "Tira o 'boom' do corpo do violão e o ronco do palco.")
            if eqFlat {
                add(.info, "Violão embolado?", "Corte no médio-grave tira o som 'de caixa'.",
                    eq: EQHint(.peak, 250, gain: -3, q: 1.4, channel: label))
            }
            if !c.compOn {
                add(.info, "Compressão leve", "Iguala dedilhado e batida.",
                    dyn: DynHint(.compressor, channel: label, threshold: -18, ratio: 2.5, attack: 15, release: 120, makeup: 2, gr: 2...4))
            }
        case .keys?:
            needHPF(40, 80, "Se não for piano solo, o grave do teclado briga com o baixo.")
        case .guitar?:
            needHPF(60, 90, "A guitarra não precisa do grave abaixo de ~90 Hz.")
            if eqFlat {
                add(.info, "Guitarra ardida?", "Corte suave no médio-agudo tira o 'ardido'.",
                    eq: EQHint(.peak, 3000, gain: -2, q: 1.5, channel: label))
            }
        case .playback?:
            if c.compOn { add(.info, "Playback já vem mixado", "Normalmente não precisa de compressor: deixe desligado e ajuste só o fader.") }
            if c.isAuxIn && !c.muted && c.peakHoldDB > -100 {
                add(.info, "Volume do playback: um lugar só", "Deixe o volume do computador/player fixo (ex.: 80–100%) e ajuste pelo fader do \(c.label). Assim o nível não muda sem ninguém perceber.")
            }
        case nil:
            add(.info, c.isAuxIn ? "Diga ao app o que entra neste Aux In" : "Diga ao app que instrumento é este canal",
                "Escolha no DE/PARA (aba Mesa) ou dê um nome na X32 (PASTOR, BAIXO, VIOLÃO, KICK, PC/PLAYBACK…) para receber dicas específicas.")
        }
        if t.isEmpty { add(.ok, "Nada a mudar neste canal", "Os ajustes estão dentro do esperado para este tipo de canal.") }
        return t.sorted { $0.severity > $1.severity }
    }
}
