import Foundation

public enum Severity: String, Codable, Sendable, Comparable {
    case ok, info, warning, critical
    private var rank: Int { [.ok: 0, .info: 1, .warning: 2, .critical: 3][self]! }
    public static func < (a: Severity, b: Severity) -> Bool { a.rank < b.rank }
}

/// Um achado do diagnóstico local (regras determinísticas, sem IA), em duas
/// linguagens: técnica (engenheiro de áudio) e de operador (quem cuida da live).
public struct Finding: Codable, Sendable, Identifiable {
    public var id: String { category + title }
    public var severity: Severity
    public var category: String
    // técnico
    public var title: String
    public var detail: String
    public var suggestion: String
    // operador
    /// O problema em palavras simples ("O som da live está baixo").
    public var operatorTitle: String?
    /// O que fazer, onde e quanto ("Suba o MASTER da mesa 3 dB").
    public var operatorAction: String?
    /// Como saber que resolveu ("O número grande fica verde").
    public var operatorCheck: String?
    /// Ajuste de EQ sugerido (para traduzir para os botões da mesa e marcar no RTA).
    public var eq: EQHint? = nil
    /// Ajuste de dinâmica sugerido (compressor, limitador, gate, de-esser).
    public var dyn: DynHint? = nil

    public init(severity: Severity, category: String, title: String, detail: String, suggestion: String,
                operatorTitle: String? = nil, operatorAction: String? = nil, operatorCheck: String? = nil,
                eq: EQHint? = nil, dyn: DynHint? = nil) {
        self.severity = severity; self.category = category; self.title = title; self.detail = detail
        self.suggestion = suggestion; self.operatorTitle = operatorTitle; self.operatorAction = operatorAction
        self.operatorCheck = operatorCheck; self.eq = eq; self.dyn = dyn
    }
}

/// Resumo para quem opera a live: um semáforo, uma frase e poucos passos.
public struct OperatorSummary: Codable, Sendable {
    public struct Step: Codable, Sendable, Identifiable {
        public var id: String { text }
        public var severity: Severity
        public var problem: String
        public var text: String
        public var check: String?
        public var why: String
        public var eq: EQHint? = nil
        public var dyn: DynHint? = nil
    }
    public var status: Severity
    public var headline: String
    public var steps: [Step]
    /// Coisas que estão bem — para não mexer.
    public var fine: [String]
}

/// Motor de regras: transforma métricas em achados e sugestões de melhoria.
/// Serve de primeira linha (instantânea e gratuita) e de contexto para o Claude.
public enum Diagnostics {
    struct Op { var title: String; var action: String; var check: String? = nil; var eq: EQHint? = nil; var dyn: DynHint? = nil }

    /// - Parameters:
    ///   - live: true = acompanhando uma transmissão (decide pelo loudness dos últimos 30 s);
    ///     false = análise de arquivo (usa o Integrated do arquivo inteiro).
    ///   - reference: "impressão digital" de uma mix que soou bem, para comparar o equilíbrio.
    public static func evaluate(meter m: MeterSnapshot,
                                spectrum s: SpectrumSnapshot?,
                                target: LoudnessTarget,
                                kind: ContentKind,
                                live: Bool = true,
                                reference: MixReference? = nil) -> [Finding] {
        var f: [Finding] = []
        func add(_ sev: Severity, _ cat: String, _ title: String, _ detail: String, _ sug: String, _ op: Op? = nil) {
            f.append(Finding(severity: sev, category: cat, title: title, detail: detail, suggestion: sug,
                             operatorTitle: op?.title, operatorAction: op?.action, operatorCheck: op?.check, eq: op?.eq, dyn: op?.dyn))
        }
        let measured = m.elapsedSeconds
        let master = "o volume geral (fader MASTER/saída da mesa, ou o volume do áudio no OBS)"

        // ---------- Agora: silêncio e estouro ----------
        if live && m.silenceSeconds >= 3 {
            add(.critical, "Agora", String(format: "Sem áudio há %.0f s", m.silenceSeconds),
                "Momentary abaixo do limiar de silêncio.",
                "Verifique roteamento, mute e cabos.",
                Op(title: "A live está SEM SOM",
                   action: "Confira nesta ordem: 1) o áudio não está mudo no OBS (ícone de alto-falante); 2) o fader MASTER da mesa está levantado; 3) o cabo da mesa para o computador está encaixado; 4) a fonte de áudio certa está selecionada no OBS.",
                   check: "As barras deste app voltam a se mexer."))
        }
        if live && m.truePeakRecentDBTP > max(target.truePeakMaxDBTP, -0.5) && !m.isSilent {
            add(.critical, "Agora", String(format: "Picos em %.1f dBTP nos últimos 3 s", m.truePeakRecentDBTP),
                "Picos acima do teto — distorção no encoder/plataforma.",
                "Reduza o ganho de saída ou use limiter true-peak.",
                Op(title: "O som está estourando (distorcendo)",
                   action: "Baixe \(master) uns 2–3 dB. Se a mesa tiver limitador no master, ligue-o.",
                   check: "O 'True Peak' deixa de ficar vermelho.",
                   dyn: DynHint(.limiter, channel: "master", threshold: nil, ratio: 100, attack: 1, release: 60, ceiling: target.truePeakMaxDBTP, gr: 1...3, note: "Baixe o limiar até o GR acender só nos picos mais fortes")))
        }

        // ---------- Loudness ----------
        let useRecent = live && m.recentLoudnessLUFS != nil && measured >= 15
        let level = useRecent ? m.recentLoudnessLUFS! : m.integratedLUFS
        let levelName = useRecent ? "Loudness dos últimos 30 s" : "Integrado"
        if level.isFinite && measured >= 10 && !(live && m.silenceSeconds >= 3) {
            let delta = level - target.integratedLUFS
            if abs(delta) <= target.toleranceLU {
                add(.ok, "Loudness", "\(levelName) dentro do alvo",
                    String(format: "%.1f LUFS (alvo %.0f ±%.1f)", level, target.integratedLUFS, target.toleranceLU),
                    "Nada a fazer.",
                    Op(title: "Volume da live certo", action: ""))
            } else if delta < 0 {
                let headroomAfterGain = m.maxTruePeakDBTP - delta
                let needsLimiter = headroomAfterGain > target.truePeakMaxDBTP
                let gain = -delta
                let step = gain > 4 ? String(format: "Suba %@ aos poucos (2–3 dB por vez) até ~%.0f dB no total.", master, gain)
                                    : String(format: "Suba %@ cerca de %.0f dB.", master, max(1, gain.rounded()))
                add(gain > (live ? 2 : 4) ? .warning : .info, "Loudness",
                    String(format: "%.1f LU abaixo do alvo", gain),
                    String(format: "%@ %.1f LUFS vs alvo %.0f. Plataformas que só abaixam (YouTube, Spotify) vão tocar este áudio mais baixo que os vizinhos.", levelName, level, target.integratedLUFS),
                    needsLimiter
                    ? String(format: "Suba %.1f dB de ganho, mas o pico iria a %.1f dBTP: use um limiter true-peak com teto %.1f dBTP (ou compressão leve antes).", gain, headroomAfterGain, target.truePeakMaxDBTP)
                    : String(format: "Suba %.1f dB de ganho na saída (há headroom: pico ficaria em %.1f dBTP).", gain, headroomAfterGain),
                    Op(title: "O som da live está BAIXO",
                       action: step + (needsLimiter ? " Se começar a estourar (True Peak vermelho), ligue um limitador no master e pare de subir." : ""),
                       check: "O número 'S' fica perto de \(Int(target.integratedLUFS)) e a barra fica verde.",
                       dyn: needsLimiter ? DynHint(.limiter, channel: "master", threshold: nil, ratio: 100, attack: 1, release: 60, ceiling: target.truePeakMaxDBTP, gr: 1...3, note: "Baixe o limiar até o GR acender só nos picos mais fortes") : nil))
            } else {
                add(delta > (live ? 2 : 3) ? .warning : .info, "Loudness",
                    String(format: "%.1f LU acima do alvo", delta),
                    String(format: "%@ %.1f LUFS. A plataforma vai reduzir ~%.1f dB; o excesso de limitação vira só perda de dinâmica.", levelName, level, delta),
                    String(format: "Reduza %.1f dB no limiter/master.", delta),
                    Op(title: "O som da live está ALTO demais",
                       action: String(format: "Baixe %@ cerca de %.0f dB.", master, max(1, delta.rounded())),
                       check: "O número 'S' fica perto de \(Int(target.integratedLUFS))."))
            }
        } else if measured < 10 {
            add(.info, "Loudness", "Medição curta", String(format: "%.0f s medidos.", measured),
                "Meça ao menos 30–60 s representativos para o Integrated e o LRA estabilizarem.",
                Op(title: "Ainda medindo…", action: "Deixe tocar uns 30 segundos antes de mexer em algo."))
        }

        // ---------- True Peak (sessão) ----------
        let tp = m.maxTruePeakDBTP
        if tp > 0 {
            add(.critical, "Picos", String(format: "True Peak %.2f dBTP (acima de 0)", tp),
                "Haverá clipping na conversão D/A e após o encode com perdas (AAC/Opus), que costuma aumentar os picos em 0.5–1.5 dB.",
                String(format: "Limiter true-peak (oversampling ≥4×) com teto %.1f dBTP no fim da cadeia.", target.truePeakMaxDBTP),
                Op(title: "Houve estouros (distorção) durante a live",
                   action: "Ligue o limitador no master da mesa (ou o filtro 'Limitador' no áudio do OBS, teto −1 dB). Se não tiver, baixe o master 2 dB.",
                   check: "O 'True Peak máx' para de subir (zere a medição para conferir).",
                   dyn: DynHint(.limiter, channel: "master", threshold: nil, ratio: 100, attack: 1, release: 60, ceiling: target.truePeakMaxDBTP, gr: 1...3, note: "Baixe o limiar até o GR acender só nos picos mais fortes")))
        } else if tp > target.truePeakMaxDBTP {
            add(.warning, "Picos", String(format: "True Peak %.2f dBTP acima de %.1f", tp, target.truePeakMaxDBTP),
                "Pouca margem para o encoder da plataforma.",
                String(format: "Ajuste o teto do limiter para %.1f dBTP (modo true-peak/ISP).", target.truePeakMaxDBTP),
                Op(title: "Picos encostando no limite",
                   action: "Coloque um limitador no master com teto em −1 dB (no OBS: filtro 'Limitador' no áudio, limite −1 dB).",
                   check: "O 'True Peak máx' fica abaixo de −1.",
                   dyn: DynHint(.limiter, channel: "master", threshold: nil, ratio: 100, attack: 1, release: 60, ceiling: target.truePeakMaxDBTP, gr: 1...3, note: "Baixe o limiar até o GR acender só nos picos mais fortes")))
        }
        if let sp = m.samplePeakDBFS.max(), tp - sp > 0.5 {
            add(.info, "Picos", String(format: "Inter-sample peaks: +%.2f dB acima do sample peak", tp - sp),
                "O pico verdadeiro está acima do pico por amostra — típico de limiters sem oversampling ou clipping digital.",
                "Ative o modo True Peak/ISP do limiter ou use oversampling.")
        }
        if m.clipEvents > 0 {
            add(.critical, "Picos", "\(m.clipEvents) evento(s) de clipping",
                "\(m.clippedSamples) amostras em full scale consecutivas — distorção audível.",
                "Reduza o ganho antes do ponto de clipping (pré-amp/placa, plugin, OBS).",
                Op(title: "Algo está saturando (som rachado)",
                   action: "Procure luz vermelha (PEAK/CLIP) na mesa ou na placa de som e baixe o GANHO (botão de cima, 'GAIN/TRIM') daquele canal até a luz não acender mais.",
                   check: "O contador 'Clipping' para de aumentar."))
        }

        // ---------- Dinâmica ----------
        if m.integratedLUFS.isFinite && measured >= 10 {
            let plr = m.plrDB
            switch kind {
            case .music:
                if plr < 7 {
                    add(.warning, "Dinâmica", String(format: "PLR %.1f dB — muito esmagado", plr),
                        "Pouca diferença entre pico e loudness: limitação/compressão excessiva, fadiga auditiva.",
                        "Alivie o limiter (−2 a −4 dB de redução de ganho) ou use clipper suave + limiter.",
                        Op(title: "Som 'esmagado' (alto o tempo todo, sem respiro)",
                           action: "Diminua a compressão/limitador do master (menos redução) ou baixe o master 2 dB.",
                           check: "O 'PLR' sobe para 8 ou mais.",
                           dyn: DynHint(.limiter, channel: "master", ratio: 100, attack: 1, release: 100, ceiling: target.truePeakMaxDBTP, gr: 0...2)))
                } else if plr > 18 {
                    add(.info, "Dinâmica", String(format: "PLR %.1f dB — muito dinâmico para streaming", plr),
                        "Transientes muito acima do corpo do som; em ambiente ruidoso/celular o conteúdo some.",
                        "Compressão de barramento leve (2:1, 1–3 dB GR) e limiter para domar picos isolados.")
                }
            case .speech, .mixed:
                if m.loudnessRangeLU > (target.maxLRA ?? 12) {
                    add(.warning, "Dinâmica", String(format: "LRA %.1f LU — variação de volume alta para voz", m.loudnessRangeLU),
                        "Ouvinte precisará mexer no volume (trechos baixos somem, altos assustam).",
                        "Compressor na voz (3:1–4:1, ataque 5–10 ms, release 50–100 ms) + leveler/AGC lento; alvo LRA 4–8 LU para fala.",
                        Op(title: "Volume sobe e desce demais",
                           action: "Ligue o compressor no canal da voz (na mesa ou filtro 'Compressor' no OBS: razão 3:1, limiar ~−18 dB). Peça a quem fala para manter a mesma distância do microfone (um palmo).",
                           check: "O 'LRA' fica abaixo de 10.",
                           dyn: DynHint(.compressor, channel: "voz", threshold: -18, ratio: 3, attack: 10, release: 100, makeup: 3, gr: 3...6,
                                        note: "Ajuste o limiar até o medidor de redução (GR) marcar 3–6 dB quando a pessoa fala normal")))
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
                    "Gate/expansor (threshold ~6 dB acima do piso), redução de ruído e, na fonte: ganho de pré correto, microfone mais perto, cabos balanceados.",
                    Op(title: "Muito ruído de fundo nas pausas",
                       action: "Feche microfones que não estão em uso (mute). No OBS, adicione o filtro 'Supressão de ruído' na voz. Aproxime o microfone de quem fala e diminua o ganho.",
                       check: "O 'Piso de ruído' cai para −55 ou menos.",
                       dyn: DynHint(.gate, channel: "microfones de voz", attack: 1, release: 200,
                                    note: "Limiar: comece bem baixo (−60 dB) e suba devagar até o ruído sumir nas pausas, parando antes de cortar o começo das palavras; se 'picotar', use EXP/Depth de 10–15 dB em vez de fechar tudo")))
            } else if nf > -60 && kind != .music {
                add(.info, "Ruído", String(format: "Piso de ruído %.0f dBFS", nf),
                    "Aceitável, mas perceptível em fones nas pausas.", "Expansor leve nas pausas melhora a percepção de qualidade.",
                    Op(title: "Um pouco de ruído de fundo", action: "Deixe mutados os microfones que não estão sendo usados."))
            }
            if let snr = m.signalToNoiseDB, snr < 25, kind != .music {
                add(.warning, "Ruído", String(format: "Faixa sinal/ruído só %.0f dB", snr),
                    "Diferença pequena entre trechos com voz e pausas.",
                    "Melhore a captação (proximidade, sala) antes de comprimir — compressão sobe o ruído junto.",
                    Op(title: "Voz quase do mesmo volume que o ruído",
                       action: "Aproxime o microfone da boca (um palmo) e baixe o ganho do canal; isso melhora mais que qualquer filtro."))
            }
        }
        if let dc = m.dcOffset.map(abs).max(), dc > 0.005 {
            add(.warning, "Ruído", String(format: "DC offset %.2f%%", dc * 100),
                "Componente contínua no sinal reduz headroom e gera clicks em cortes.",
                "Filtro passa-altas em 20–30 Hz ou 'Remove DC'. Verifique a placa/pré.")
        }

        // ---------- Estéreo / fase ----------
        if m.channelCount == 2 && measured >= 3 {
            if m.averageCorrelation < 0 || m.negativeCorrelationRatio > 0.2 {
                add(.critical, "Estéreo", String(format: "Problema de fase (correlação média %.2f, %.0f%% do tempo negativa)", m.averageCorrelation, m.negativeCorrelationRatio * 100),
                    "Em mono (celular, caixa Bluetooth) partes do áudio cancelam.",
                    "Verifique polaridade invertida de um canal/microfone, atraso entre microfones ou alargador estéreo exagerado.",
                    Op(title: "Lado esquerdo e direito estão se anulando",
                       action: "Quem ouve no celular vai perder parte do som. Verifique se algum canal tem o botão de fase (Ø / 'phase') apertado e desligue; confira se não há o mesmo sinal entrando duas vezes (cabo duplicado).",
                       check: "O medidor de correlação fica do lado verde (direita)."))
            } else if m.monoCompatibilityDB < -4.5 {
                add(.warning, "Estéreo", String(format: "Perda de %.1f dB ao somar para mono", -m.monoCompatibilityDB),
                    "Imagem muito larga/descorrelacionada.", "Reduza o alargamento estéreo ou mantenha graves e voz no centro.",
                    Op(title: "Som muito 'aberto' — some no celular",
                       action: "Deixe voz, baixo e bumbo no centro (PAN no meio). Abra para os lados só teclado/violão/guitarra."))
            }
            if m.averageSideToMidDB < -40 {
                add(.info, "Estéreo", "Sinal praticamente mono (L = R)",
                    "Nenhuma informação estéreo.",
                    kind == .speech ? "Normal para voz." : "Se era para ser estéreo, confira roteamento da placa/OBS.")
            }
            if abs(m.averageBalanceDB) >= 60 {
                add(.critical, "Estéreo", "Um canal está mudo",
                    "Só um lado tem sinal.",
                    "Entrada mono roteada só para L (ou R). No OBS: Propriedades avançadas de áudio → 'Mono'.",
                    Op(title: "O som só sai de um lado",
                       action: "No OBS: Mixer de áudio → ⚙ → Propriedades avançadas de áudio → marque 'Mono' na fonte do microfone/mesa. Ou, na mesa, coloque o PAN da saída no centro.",
                       check: "O 'Balanço L/R' fica perto de 0."))
            } else if abs(m.averageBalanceDB) > 1.5 {
                let side = m.averageBalanceDB > 0 ? "esquerdo" : "direito"
                add(abs(m.averageBalanceDB) > 3 ? .warning : .info, "Estéreo",
                    String(format: "Canal %@ %.1f dB mais alto", side, abs(m.averageBalanceDB)),
                    "Imagem deslocada.", "Ajuste pan/ganho dos canais na placa ou mixer.",
                    Op(title: "Som puxando para o lado \(side)",
                       action: "Confira o PAN dos canais principais (voz no centro) e o balanço do master na mesa.",
                       check: "O 'Balanço L/R' fica entre −1 e +1."))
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
                    "Shelf de agudos −1.5 a −3 dB acima de ~6 kHz ou corte largo em 2.5–4 kHz.",
                    Op(title: "Som agudo/ardido demais",
                       action: "Baixe um pouco o agudo (HI) do master ou dos canais mais estridentes (geralmente pratos, guitarra ou voz).",
                       check: "Fica mais confortável de ouvir no fone.",
                       eq: EQHint(.highShelf, 6000, gain: -2, channel: "master, ou o canal mais estridente")))
            } else if tilt < tiltLo {
                add(.warning, "Tonalidade", String(format: "Espectro escuro/abafado (inclinação %.1f dB/oit)", tilt),
                    "Pouca energia em agudos — falta clareza/inteligibilidade.",
                    "Shelf de agudos +2 dB a partir de 8–10 kHz e/ou realce de presença (+2 dB em 3–5 kHz, Q 1).",
                    Op(title: "Som abafado (sem clareza)",
                       action: "Suba um pouco o agudo (HI) da voz e/ou do master. Confira se o microfone não está coberto ou virado para o lado.",
                       check: "As palavras ficam mais fáceis de entender.",
                       eq: EQHint(.peak, 4000, gain: 2, q: 1, channel: "voz")))
            }
            if let sub = reg["Sub-grave"], let low = reg["Grave"] {
                if kind == .speech && sub > -20 {
                    add(.warning, "Tonalidade", String(format: "Excesso de sub-grave para voz (%.0f dB do total)", sub),
                        "Ronco, vibração de mesa/pedestal, plosivas ou ar-condicionado.",
                        "Passa-altas (HPF) em 80–100 Hz, 12–18 dB/oit, e pop filter.",
                        Op(title: "Ronco/batidas graves na voz",
                           action: "Ligue o filtro de graves (botão 'LOW CUT'/'HPF' ou '80 Hz') no canal da voz. Evite encostar no pedestal.",
                           check: "Somem os 'tuns' quando alguém fala 'P' ou bate na mesa.",
                           eq: EQHint(.highPass, 90, channel: "voz")))
                }
                if low > -3 && kind != .music {
                    add(.warning, "Tonalidade", String(format: "Graves dominantes (%.0f dB do total em 60–250 Hz)", low),
                        "Efeito proximidade ou sala — voz embolada.",
                        "Corte de 2–4 dB em 120–250 Hz (Q ~1) e HPF em 80 Hz.",
                        Op(title: "Voz embolada (grave demais)",
                           action: "Ligue o filtro de graves (LOW CUT) na voz e baixe um pouco o grave (LOW) do canal. Se tiver baixo/bumbo tocando, baixe-os 2 dB.",
                           check: "A voz fica mais clara e menos 'embolada'.",
                           eq: EQHint(.peak, 180, gain: -3, q: 1, channel: "voz")))
                }
            }
            let bandDB = Dictionary(uniqueKeysWithValues: zip(thirdOctaveCenters, s.ltasMid).map { ($0, $1) })
            if let b250 = bandDB[250], let b315 = bandDB[315], let b125 = bandDB[125], let b1k = bandDB[1000] {
                let mud = (b250 + b315) / 2 - (b125 + b1k) / 2
                if mud > 4 {
                    add(.info, "Tonalidade", String(format: "Acúmulo em 250–315 Hz (+%.1f dB vs vizinhos)", mud),
                        "Região de 'caixa/embolado'.", "EQ: −2 a −3 dB em ~280 Hz, Q 1.4.",
                        Op(title: "Som 'de caixa de papelão'",
                           action: "No EQ do violão/teclado (ou da voz), corte um pouco o médio-grave (~300 Hz).",
                           eq: EQHint(.peak, 280, gain: -3, q: 1.4, channel: "violão/teclado, ou voz")))
                }
            }
            if kind != .music, let b6k = bandDB[6300], let b8k = bandDB[8000], let b2k = bandDB[2000], let b3k = bandDB[3150] {
                let sib = max(b6k, b8k) - (b2k + b3k) / 2
                if sib > 3 {
                    add(.warning, "Tonalidade", String(format: "Sibilância provável (6–8 kHz +%.1f dB vs 2–3 kHz)", sib),
                        "'S' e 'X' estridentes.", "De-esser em 5–8 kHz (redução 3–6 dB nos picos).",
                        Op(title: "Os 'S' da voz estão chiando",
                           action: "Baixe um pouco o agudo (HI) da voz, ou peça para falar um pouco de lado para o microfone.",
                           eq: EQHint(.peak, 6500, gain: -3, q: 2, channel: "voz"),
                           dyn: DynHint(.deEsser, channel: "voz")))
                }
            }
            if let nb = s.noiseBands, s.noiseSeconds >= 3, kind != .music {
                let idx = { (hz: Double) in thirdOctaveCenters.firstIndex(of: hz)! }
                let lowN = (nb[idx(63)] + nb[idx(80)] + nb[idx(100)]) / 3
                let highN = (nb[idx(5000)] + nb[idx(6300)] + nb[idx(8000)]) / 3
                if highN - lowN > 6 && highN > -90 {
                    add(.info, "Ruído", "Ruído de fundo tipo chiado (agudos)",
                        String(format: "Nas pausas, 5–8 kHz está %.0f dB acima de 63–100 Hz.", highN - lowN),
                        "Típico de pré-amplificador com ganho alto ou cabo/interface ruidosos.",
                        Op(title: "Chiado ('sssh') nas pausas",
                           action: "Diminua o GANHO (GAIN) do microfone e aproxime-o da boca; feche canais sem uso."))
                } else if lowN - highN > 20 && lowN > -85 {
                    add(.info, "Ruído", "Ruído de fundo grave (ronco)",
                        String(format: "Nas pausas, 63–100 Hz está %.0f dB acima de 5–8 kHz.", lowN - highN),
                        "Ar-condicionado, tráfego, vibração ou zumbido: HPF em 80–100 Hz.",
                        Op(title: "Ronco grave nas pausas",
                           action: "Ligue o LOW CUT nos microfones de voz; afaste microfones do ar-condicionado/caixas de som.",
                           eq: EQHint(.highPass, 90, channel: "dos microfones de voz")))
                }
            }
            if let hum = s.hum {
                add(.warning, "Ruído", String(format: "Zumbido de rede %.0f Hz (+%.0f dB, %d harmônico(s))", hum.fundamentalHz, hum.prominenceDB, hum.harmonicsFound),
                    "Loop de terra, cabo desbalanceado ou fonte ruim.",
                    String(format: "Cabos balanceados, ground lift/DI, mesma tomada para PC e placa. No software: notch em %.0f Hz e harmônicos.", hum.fundamentalHz),
                    Op(title: "Zumbido ('hummm') de cabo/energia",
                       action: "Ligue o computador e a mesa na MESMA régua/tomada. Troque o cabo da mesa para o PC (de preferência balanceado/P10 estéreo). Se for um instrumento, use direct box com o botão 'ground lift'.",
                       check: "O aviso de zumbido some depois de alguns segundos de pausa."))
            }
            for r in s.resonances.prefix(3) where r.prominenceDB > 12 && kind != .music {
                add(.info, "Tonalidade", String(format: "Ressonância em %.0f Hz (+%.0f dB)", r.frequencyHz, r.prominenceDB),
                    "Pico estreito persistente (sala, microfone ou feedback).",
                    String(format: "Corte estreito −3 a −6 dB em %.0f Hz (Q 4–8).", r.frequencyHz),
                    Op(title: String(format: "Uma nota/frequência 'zunindo' (~%.0f Hz)", r.frequencyHz),
                       action: "Pode ser começo de microfonia: abaixe um pouco o retorno/caixa perto do microfone ou afaste o microfone da caixa."))
            }
            if s.bandwidthIsBrickwall && s.effectiveBandwidthHz < 15_500 && s.sampleRate >= 44_100 {
                add(s.effectiveBandwidthHz < 11_000 ? .warning : .info, "Transmissão",
                    String(format: "Corte abrupto em ~%.1f kHz", s.effectiveBandwidthHz / 1000),
                    "Degrau no espectro — assinatura de codec com perdas em bitrate baixo, Bluetooth, reamostragem ou microfone USB limitado.",
                    "Suba o bitrate de áudio (OBS: 160–320 kbps AAC), 48 kHz em toda a cadeia, evite Bluetooth.",
                    Op(title: "Qualidade de áudio da transmissão limitada",
                       action: "No OBS: Configurações → Saída → Áudio → Bitrate 160 (ou mais). Não use fone/microfone Bluetooth na cadeia.",
                       check: "O aviso de 'corte' some."))
            }
            if m.channelCount == 2 {
                let diffs = zip(thirdOctaveCenters, s.lrDifferenceByBand).filter { $0.0 >= 100 && $0.0 <= 10000 }
                if let worst = diffs.max(by: { abs($0.1) < abs($1.1) }), abs(worst.1) > 4, abs(worst.1) < 60 {
                    add(.info, "Estéreo", String(format: "L/R diferem %.1f dB em %.0f Hz", worst.1, worst.0),
                        "Desequilíbrio tonal entre canais.", "Compare as curvas L e R no RTA; iguale EQ/ganho dos canais.")
                }
            }

            // ---------- Comparação com a referência ----------
            if let reference, s.ltasSeconds >= 15 {
                for d in reference.compare(s) where abs(d.deltaDB) >= 3 {
                    guard let r = FrequencyRegion.all.first(where: { $0.name == d.region }) else { continue }
                    let more = d.deltaDB > 0
                    add(abs(d.deltaDB) >= 5 ? .warning : .info, "Referência",
                        String(format: "%@ %+.1f dB vs. referência '%@'", r.name, d.deltaDB, reference.name),
                        String(format: "Região %.0f–%.0f Hz: %@.", r.lowHz, r.highHz, r.instruments),
                        more ? r.fixTooMuch : r.fixTooLittle,
                        Op(title: String(format: "%@: %.0f dB %@ da live de referência",
                                         r.label, abs(d.deltaDB), more ? "acima" : "abaixo"),
                           action: (more ? r.fixTooMuch : r.fixTooLittle).capitalizedFirst + ".",
                           check: "Some o sintoma (\(more ? r.tooMuch : r.tooLittle)) e a diferença cai para menos de 3 dB em ~30 s.",
                           eq: Diagnostics.regionHint(r, deltaDB: d.deltaDB)))
                }
            }
        }

        if f.allSatisfy({ $0.severity <= .info }) && measured >= 30 {
            add(.ok, "Geral", "Sem problemas graves detectados", "Métricas dentro de faixas razoáveis.",
                "Use 'Analisar agora' para uma opinião detalhada do Claude.",
                Op(title: "Som da live OK", action: ""))
        }
        return f.sorted { $0.severity > $1.severity }
    }

    /// Resume os achados para quem opera a live: semáforo + até 4 passos.
    public static func operatorSummary(_ findings: [Finding], maxSteps: Int = 4) -> OperatorSummary {
        let actionable = findings.filter { ($0.operatorAction ?? "").isEmpty == false && $0.severity >= .info }
        let worst = actionable.map(\.severity).max() ?? .ok
        let steps = actionable
            .filter { worst == .info || $0.severity >= .warning }
            .prefix(maxSteps)
            .map { OperatorSummary.Step(severity: $0.severity, problem: $0.operatorTitle ?? $0.title,
                                        text: $0.operatorAction!, check: $0.operatorCheck, why: $0.detail, eq: $0.eq, dyn: $0.dyn) }
        let fine = findings.filter { $0.severity == .ok }.compactMap(\.operatorTitle)
        let headline: String
        switch worst {
        case .critical: headline = steps.first.map { "Agir agora: \($0.problem)" } ?? "Agir agora"
        case .warning: headline = steps.first.map { "Ajuste recomendado: \($0.problem)" } ?? "Ajuste recomendado"
        case .info: headline = "Som bom — pequenos ajustes opcionais"
        case .ok: headline = findings.isEmpty ? "Aguardando som…" : "Som da live OK — não precisa mexer"
        }
        return OperatorSummary(status: worst, headline: headline, steps: Array(steps), fine: fine)
    }
}

extension Diagnostics {
    /// Ajuste de EQ para corrigir uma região que está a mais/a menos.
    static func regionHint(_ r: FrequencyRegion, deltaDB: Double) -> EQHint {
        let g = -max(-6, min(6, (deltaDB * 0.7).rounded()))   // corrige ~70% da diferença, no máx. 6 dB
        let center = sqrt(r.lowHz * min(r.highHz, 16_000))
        let channel: String
        switch r.name {
        case "Sub-grave", "Grave": channel = "baixo/bumbo, ou master"
        case "Médio-grave": channel = "violão/teclado, ou voz"
        case "Médio", "Médio-agudo", "Presença": channel = "voz, ou o instrumento mais forte nessa faixa"
        default: channel = "master, ou pratos/overhead"
        }
        switch r.name {
        case "Sub-grave": return EQHint(.lowShelf, 60, gain: g, channel: channel)
        case "Brilho": return EQHint(.highShelf, 7000, gain: g, channel: channel)
        default: return EQHint(.peak, center, gain: g, q: 1, channel: channel)
        }
    }
}

extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}
