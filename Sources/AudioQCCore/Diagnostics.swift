import Foundation

public enum Severity: String, Codable, Sendable, Comparable {
    case ok, info, warning, critical
    private var rank: Int { [.ok: 0, .info: 1, .warning: 2, .critical: 3][self]! }
    public static func < (a: Severity, b: Severity) -> Bool { a.rank < b.rank }
}

/// Um achado do diagnóstico local (regras determinísticas, sem IA).
public struct Finding: Codable, Sendable, Identifiable {
    public var id: String { category + title }
    public var severity: Severity
    public var category: String
    public var title: String
    public var detail: String
    public var suggestion: String
}

/// Motor de regras: transforma métricas em achados e sugestões de melhoria.
/// Serve de primeira linha (instantânea e gratuita) e de contexto para o Claude.
public enum Diagnostics {
    public static func evaluate(meter m: MeterSnapshot,
                                spectrum s: SpectrumSnapshot?,
                                target: LoudnessTarget,
                                kind: ContentKind) -> [Finding] {
        var f: [Finding] = []
        func add(_ sev: Severity, _ cat: String, _ title: String, _ detail: String, _ sug: String) {
            f.append(Finding(severity: sev, category: cat, title: title, detail: detail, suggestion: sug))
        }
        let measured = m.elapsedSeconds

        // ---------- Loudness ----------
        if m.integratedLUFS.isFinite && measured >= 10 {
            let delta = m.integratedLUFS - target.integratedLUFS
            if abs(delta) <= target.toleranceLU {
                add(.ok, "Loudness", "Integrado dentro do alvo",
                    String(format: "%.1f LUFS (alvo %.0f ±%.1f)", m.integratedLUFS, target.integratedLUFS, target.toleranceLU),
                    "Nada a fazer.")
            } else if delta < 0 {
                let headroomAfterGain = m.maxTruePeakDBTP - delta
                let needsLimiter = headroomAfterGain > target.truePeakMaxDBTP
                add(abs(delta) > 4 ? .warning : .info, "Loudness",
                    String(format: "%.1f LU abaixo do alvo", -delta),
                    String(format: "Integrado %.1f LUFS vs alvo %.0f. Plataformas que só abaixam (Spotify sem 'normalização alta', YouTube) vão tocar este áudio mais baixo que os vizinhos.", m.integratedLUFS, target.integratedLUFS),
                    needsLimiter
                    ? String(format: "Suba %.1f dB de ganho, mas o pico iria a %.1f dBTP: use um limiter true-peak com teto %.1f dBTP (ou compressão leve antes) para ganhar o loudness sem clipar.", -delta, headroomAfterGain, target.truePeakMaxDBTP)
                    : String(format: "Suba %.1f dB de ganho na saída (há headroom: pico ficaria em %.1f dBTP).", -delta, headroomAfterGain))
            } else {
                add(delta > 3 ? .warning : .info, "Loudness",
                    String(format: "%.1f LU acima do alvo", delta),
                    String(format: "Integrado %.1f LUFS. A plataforma vai reduzir ~%.1f dB; o excesso de limitação vira só perda de dinâmica.", m.integratedLUFS, delta),
                    String(format: "Reduza %.1f dB no limiter/master. Você recupera transientes sem perder volume percebido após a normalização.", delta))
            }
        } else if measured < 10 {
            add(.info, "Loudness", "Medição curta", String(format: "%.0f s medidos.", measured),
                "Meça ao menos 30–60 s representativos para o Integrated e o LRA estabilizarem.")
        }

        // ---------- True Peak ----------
        let tp = m.maxTruePeakDBTP
        if tp > 0 {
            add(.critical, "Picos", String(format: "True Peak %.2f dBTP (acima de 0)", tp),
                "Haverá clipping na conversão D/A e principalmente após o encode com perdas (AAC/Opus), que costuma aumentar os picos em 0.5–1.5 dB.",
                String(format: "Limiter true-peak (oversampling ≥4×) com teto %.1f dBTP no fim da cadeia.", target.truePeakMaxDBTP))
        } else if tp > target.truePeakMaxDBTP {
            add(.warning, "Picos", String(format: "True Peak %.2f dBTP acima de %.1f", tp, target.truePeakMaxDBTP),
                "Pouca margem para o encoder da plataforma.",
                String(format: "Ajuste o teto do limiter para %.1f dBTP (modo true-peak/ISP).", target.truePeakMaxDBTP))
        }
        if let sp = m.samplePeakDBFS.max(), tp - sp > 0.5 {
            add(.info, "Picos", String(format: "Inter-sample peaks: +%.2f dB acima do sample peak", tp - sp),
                "O pico verdadeiro está acima do pico por amostra — típico de limiters sem oversampling ou clipping digital.",
                "Ative o modo True Peak/ISP do limiter ou use oversampling.")
        }
        if m.clipEvents > 0 {
            add(.critical, "Picos", "\(m.clipEvents) evento(s) de clipping",
                "\(m.clippedSamples) amostras em full scale consecutivas — distorção audível.",
                "Reduza o ganho antes do ponto de clipping (pré-amp/placa, plugin, OBS). Na placa, o LED de clip deve nunca acender.")
        }

        // ---------- Dinâmica ----------
        if m.integratedLUFS.isFinite && measured >= 10 {
            let plr = m.plrDB
            switch kind {
            case .music:
                if plr < 7 {
                    add(.warning, "Dinâmica", String(format: "PLR %.1f dB — muito esmagado", plr),
                        "Pouca diferença entre pico e loudness: limitação/compressão excessiva, fadiga auditiva.",
                        "Alivie o limiter (−2 a −4 dB de redução de ganho) ou use clipper suave + limiter. Após a normalização −14 LUFS isso soa mais aberto, não mais baixo.")
                } else if plr > 18 {
                    add(.info, "Dinâmica", String(format: "PLR %.1f dB — muito dinâmico para streaming", plr),
                        "Transientes muito acima do corpo do som; em ambiente ruidoso/celular o conteúdo some.",
                        "Compressão de barramento leve (2:1, 1–3 dB GR) e limiter para domar picos isolados.")
                }
            case .speech, .mixed:
                if m.loudnessRangeLU > (target.maxLRA ?? 12) {
                    add(.warning, "Dinâmica", String(format: "LRA %.1f LU — variação de volume alta para voz", m.loudnessRangeLU),
                        "Ouvinte precisará mexer no volume (trechos baixos somem, altos assustam).",
                        "Compressor na voz (3:1–4:1, ataque 5–10 ms, release 50–100 ms) + leveler/AGC lento; alvo LRA 4–8 LU para fala.")
                }
                if plr < 6 {
                    add(.info, "Dinâmica", String(format: "PLR %.1f dB", plr),
                        "Voz bastante limitada; pode soar 'bombeando'.", "Reduza a redução de ganho do limiter.")
                }
            }
            if kind == .music, let maxLRA = target.maxLRA, m.loudnessRangeLU > maxLRA {
                add(.info, "Dinâmica", String(format: "LRA %.1f LU acima de %.0f", m.loudnessRangeLU, maxLRA),
                    "Faixa de loudness maior que a recomendada para o alvo.", "Automação de volume ou compressão lenta.")
            }
        }

        // ---------- Ruído ----------
        if let nf = m.noiseFloorDBFS {
            if nf > -45 && kind != .music {
                add(.warning, "Ruído", String(format: "Piso de ruído alto: %.0f dBFS", nf),
                    "Nas pausas o ruído de fundo fica audível (chiado, ventilador, rede elétrica, sala).",
                    "Gate/expansor (threshold ~6 dB acima do piso), redução de ruído (RX Voice De-noise, NVIDIA Broadcast, filtro de ruído do OBS) e, na fonte: ganho de pré correto, microfone mais perto, cabos balanceados.")
            } else if nf > -60 && kind != .music {
                add(.info, "Ruído", String(format: "Piso de ruído %.0f dBFS", nf),
                    "Aceitável, mas perceptível em fones nas pausas.", "Expansor leve nas pausas melhora a percepção de qualidade.")
            }
            if let snr = m.signalToNoiseDB, snr < 25, kind != .music {
                add(.warning, "Ruído", String(format: "Faixa sinal/ruído só %.0f dB", snr),
                    "Diferença pequena entre trechos com voz e pausas.", "Melhore a captação (proximidade, sala) antes de comprimir — compressão sobe o ruído junto.")
            }
        }
        if let dc = m.dcOffset.map(abs).max(), dc > 0.005 {
            add(.warning, "Ruído", String(format: "DC offset %.2f%%", dc * 100),
                "Componente contínua no sinal reduz headroom e gera clicks em cortes.", "Filtro passa-altas em 20–30 Hz ou 'Remove DC'. Verifique a placa/pré.")
        }

        // ---------- Estéreo / fase ----------
        if m.channelCount == 2 && measured >= 3 {
            if m.averageCorrelation < 0 || m.negativeCorrelationRatio > 0.2 {
                add(.critical, "Estéreo", String(format: "Problema de fase (correlação média %.2f, %.0f%% do tempo negativa)", m.averageCorrelation, m.negativeCorrelationRatio * 100),
                    "Em mono (celular, caixa Bluetooth, Alexa) partes do áudio cancelam.",
                    "Verifique polaridade invertida de um canal/microfone (cabo XLR com pinos trocados, plugin 'invert'), atraso entre microfones, ou alargador estéreo exagerado. Teste somando para mono.")
            } else if m.monoCompatibilityDB < -4.5 {
                add(.warning, "Estéreo", String(format: "Perda de %.1f dB ao somar para mono", -m.monoCompatibilityDB),
                    "Imagem muito larga/descorrelacionada.", "Reduza o alargamento estéreo ou mantenha graves e voz no centro (mid).")
            }
            if m.averageSideToMidDB < -40 {
                add(.info, "Estéreo", "Sinal praticamente mono (L = R)",
                    "Nenhuma informação estéreo.", kind == .speech ? "Normal para voz. Garanta que não é um canal só duplicado com atraso." : "Se era para ser estéreo, confira roteamento da placa/OBS (canal 1 em L e R).")
            }
            if abs(m.averageBalanceDB) > 1.5 && abs(m.averageBalanceDB) < 60 {
                let side = m.averageBalanceDB > 0 ? "esquerdo" : "direito"
                add(abs(m.averageBalanceDB) > 3 ? .warning : .info, "Estéreo",
                    String(format: "Canal %@ %.1f dB mais alto", side, abs(m.averageBalanceDB)),
                    "Imagem deslocada.", "Ajuste pan/ganho dos canais na placa ou mixer; em entrada mono-estéreo, verifique se um lado tem pad/ganho diferente.")
            } else if abs(m.averageBalanceDB) >= 60 {
                add(.critical, "Estéreo", "Um canal está mudo",
                    "Só um lado tem sinal.", "Entrada mono roteada só para L (ou R). No OBS: Propriedades avançadas → 'Mono'; na placa: monitor/loopback em estéreo.")
            }
        }

        // ---------- Espectro ----------
        if let s, s.ltasSeconds >= 5 {
            let reg = Dictionary(uniqueKeysWithValues: s.tonalBalance.regions.map { ($0.name, $0.relativeDB) })
            let tilt = s.tonalBalance.tiltDBPerOctave
            let tiltLo: Double = kind == .speech ? -7 : -6
            let tiltHi: Double = kind == .speech ? -1 : -1.5
            if tilt > tiltHi {
                add(.warning, "Tonalidade", String(format: "Espectro brilhante/agressivo (inclinação %.1f dB/oit)", tilt),
                    "Agudos fortes em relação aos graves — pode soar estridente/cansativo.",
                    "Shelf de agudos −1.5 a −3 dB acima de ~6 kHz ou corte largo em 2.5–4 kHz.")
            } else if tilt < tiltLo {
                add(.warning, "Tonalidade", String(format: "Espectro escuro/abafado (inclinação %.1f dB/oit)", tilt),
                    "Pouca energia em agudos — falta clareza/inteligibilidade.",
                    "Shelf de agudos +2 dB a partir de 8–10 kHz e/ou realce de presença (+2 dB em 3–5 kHz, Q 1).")
            }
            if let sub = reg["Sub-grave"], let low = reg["Grave"] {
                if kind == .speech && sub > -20 {
                    add(.warning, "Tonalidade", String(format: "Excesso de sub-grave para voz (%.0f dB do total)", sub),
                        "Ronco, vibração de mesa/pedestal, plosivas ou ruído de ar-condicionado.",
                        "Passa-altas (HPF) em 80–100 Hz, 12–18 dB/oit, e pop filter.")
                }
                if low > -3 && kind != .music {
                    add(.warning, "Tonalidade", String(format: "Graves dominantes (%.0f dB do total em 60–250 Hz)", low),
                        "Efeito proximidade ou sala — voz embolada.",
                        "Corte de 2–4 dB em 120–250 Hz (Q ~1) e HPF em 80 Hz.")
                }
            }
            // embolamento 200–400 Hz vs vizinhos
            let bandDB = Dictionary(uniqueKeysWithValues: zip(thirdOctaveCenters, s.ltasMid).map { ($0, $1) })
            if let b250 = bandDB[250], let b315 = bandDB[315], let b125 = bandDB[125], let b1k = bandDB[1000] {
                let mud = (b250 + b315) / 2 - (b125 + b1k) / 2
                if mud > 4 {
                    add(.info, "Tonalidade", String(format: "Acúmulo em 250–315 Hz (+%.1f dB vs vizinhos)", mud),
                        "Região de 'caixa/embolado'.", "EQ: −2 a −3 dB em ~280 Hz, Q 1.4.")
                }
            }
            // sibilância
            if kind != .music, let b6k = bandDB[6300], let b8k = bandDB[8000], let b2k = bandDB[2000], let b3k = bandDB[3150] {
                let sib = max(b6k, b8k) - (b2k + b3k) / 2
                if sib > 3 {
                    add(.warning, "Tonalidade", String(format: "Sibilância provável (6–8 kHz +%.1f dB vs 2–3 kHz)", sib),
                        "'S' e 'X' estridentes.", "De-esser em 5–8 kHz (redução 3–6 dB nos picos).")
                }
            }
            if let nb = s.noiseBands, s.noiseSeconds >= 3, kind != .music {
                // caracteriza o ruído das pausas: chiado (agudo) vs ronco (grave)
                let idx = { (hz: Double) in thirdOctaveCenters.firstIndex(of: hz)! }
                let lowN = (nb[idx(63)] + nb[idx(80)] + nb[idx(100)]) / 3
                let highN = (nb[idx(5000)] + nb[idx(6300)] + nb[idx(8000)]) / 3
                if highN - lowN > 6 && highN > -90 {
                    add(.info, "Ruído", "Ruído de fundo tipo chiado (agudos)",
                        String(format: "Nas pausas, 5–8 kHz está %.0f dB acima de 63–100 Hz.", highN - lowN),
                        "Típico de pré-amplificador com ganho alto ou cabo/interface ruidosos: ganho de pré menor com fonte mais perto, ou de-noise espectral.")
                } else if lowN - highN > 20 && lowN > -85 {
                    add(.info, "Ruído", "Ruído de fundo grave (ronco)",
                        String(format: "Nas pausas, 63–100 Hz está %.0f dB acima de 5–8 kHz.", lowN - highN),
                        "Ar-condicionado, tráfego, vibração ou zumbido: HPF em 80–100 Hz e isolamento do pedestal.")
                }
            }
            if let hum = s.hum {
                add(.warning, "Ruído", String(format: "Zumbido de rede %.0f Hz (+%.0f dB, %d harmônico(s))", hum.fundamentalHz, hum.prominenceDB, hum.harmonicsFound),
                    "Loop de terra, cabo desbalanceado ou fonte ruim.",
                    String(format: "Na origem: cabos balanceados, ground lift/DI, mesma tomada para PC e placa. No software: notch em %.0f Hz e harmônicos (%.0f, %.0f Hz) ou 'De-hum'.", hum.fundamentalHz, hum.fundamentalHz * 2, hum.fundamentalHz * 3))
            }
            for r in s.resonances.prefix(3) where r.prominenceDB > 12 && kind != .music {
                add(.info, "Tonalidade", String(format: "Ressonância em %.0f Hz (+%.0f dB)", r.frequencyHz, r.prominenceDB),
                    "Pico estreito persistente (sala, microfone ou feedback).",
                    String(format: "Corte estreito −3 a −6 dB em %.0f Hz (Q 4–8). Confirme fazendo sweep.", r.frequencyHz))
            }
            if s.bandwidthIsBrickwall && s.effectiveBandwidthHz < 15_500 && s.sampleRate >= 44_100 {
                add(s.effectiveBandwidthHz < 11_000 ? .warning : .info, "Transmissão",
                    String(format: "Corte abrupto em ~%.1f kHz", s.effectiveBandwidthHz / 1000),
                    "Degrau no espectro acima dessa frequência — assinatura de codec com perdas em bitrate baixo (AAC/Opus < 128 kbps), Bluetooth HFP, taxa de 22/32 kHz em algum ponto da cadeia ou microfone USB limitado.",
                    "Suba o bitrate de áudio da transmissão (OBS: 160–320 kbps AAC), confirme taxa 48 kHz em toda a cadeia e evite microfones Bluetooth.")
            }
            // diferenças L/R dependentes de frequência
            if m.channelCount == 2 {
                let diffs = zip(thirdOctaveCenters, s.lrDifferenceByBand).filter { $0.0 >= 100 && $0.0 <= 10000 }
                if let worst = diffs.max(by: { abs($0.1) < abs($1.1) }), abs(worst.1) > 4, abs(worst.1) < 60 {
                    add(.info, "Estéreo", String(format: "L/R diferem %.1f dB em %.0f Hz", worst.1, worst.0),
                        "Desequilíbrio tonal entre canais (EQ diferente, microfones diferentes ou cancelamento parcial).",
                        "Compare as curvas L e R no RTA; iguale EQ/ganho dos canais.")
                }
            }
        }

        if f.allSatisfy({ $0.severity <= .info }) && measured >= 30 {
            add(.ok, "Geral", "Sem problemas graves detectados", "Métricas dentro de faixas razoáveis.", "Use 'Analisar agora' para uma opinião detalhada do Claude.")
        }
        return f.sorted { $0.severity > $1.severity }
    }
}
