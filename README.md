# AudioQC

**O técnico de som que fica de olho na live por você.** O AudioQC mede o áudio da transmissão em tempo real no Mac e diz, em português simples, o que mexer na mesa: *"Som BAIXO, suba o master 3 dB"*, *"Canal 4 'BAIXO' estourando no ganho"*, *"Voz embolada: Low Mid −3 dB em 280 Hz"*.

Feito para **lives de igrejas e eventos**, onde quem cuida da transmissão nem sempre é técnico de som.

[![CI](https://github.com/esdrasrosa/AudioQC/actions/workflows/ci.yml/badge.svg)](https://github.com/esdrasrosa/AudioQC/actions/workflows/ci.yml)
![macOS 14.2+](https://img.shields.io/badge/macOS-14.2%2B-blue)
![Intel e Apple Silicon](https://img.shields.io/badge/Intel%20%2B%20Apple%20Silicon-universal-blue)
![Status: beta](https://img.shields.io/badge/status-beta%20em%20valida%C3%A7%C3%A3o-orange)
[![Licença: Apache-2.0](https://img.shields.io/badge/licen%C3%A7a-Apache--2.0-green)](LICENSE)

<img src="docs/img/painel-celular.png" alt="Painel do AudioQC no celular: semáforo, volume e o que fazer" width="300" align="right">

### O que ele faz

- 🟢🟡🔴 **Semáforo para o operador**, com até 4 passos "faça agora" e como saber que deu certo.
- 📏 **Medição profissional**: LUFS (EBU R128 / BS.1770), True Peak, LRA, ruído, fase, RTA, zumbido e corte de codec.
- 🎛 **Fala a língua da sua mesa**: X32/M32, Ui24R ou analógica, com valores de partida para EQ, compressor, limitador e gate.
- 📡 **Lê a X32 pela rede (só leitura)**: nome e nível de cada canal, EQ e compressor; resumo e dicas por canal; segue o SEL da mesa.
- 🔀 **DE/PARA instrumento ↔ canal**: as dicas citam o canal certo ("abaixe o fader do Canal 4 'BAIXO'").
- 🎸 **Por instrumento (IA, no próprio Mac)**: separa voz, bateria, baixo, guitarra e piano e diz quem está alto demais.
- ⭐ **Referência**: compara com um culto em que o som estava bom (ou com um arquivo ou link do YouTube).
- 📱 **Painel no celular** pelo navegador, para a equipe toda, sem instalar nada.
- 🤖 **Opinião do Claude** com um clique (com chave de API ou copiando e colando no claude.ai).

O áudio é medido no próprio computador e **não vai para a internet**.

<br clear="right">

**Como funciona, aba por aba:** [docs/COMO-FUNCIONA.md](docs/COMO-FUNCIONA.md) (o mesmo texto do botão **?** dentro do app).

## Baixar e instalar

**Windows (beta):** baixe **`AudioQC-…-Windows.zip`** na [última versão](https://github.com/esdrasrosa/AudioQC/releases/latest), extraia numa pasta e abra **AudioQC.exe**. A interface completa abre no navegador (com a aba ⚙ Controles), e o celular acessa pelo QR code. Mede o **som do computador** (o que vai para a live) ou a entrada da placa/mesa. Detalhes no `LEIA-ME.txt` do zip.

**Mac:**

**[⬇ Baixar a última versão](https://github.com/esdrasrosa/AudioQC/releases/latest)**: arquivo `AudioQC-…-macOS.zip`, macOS 14.2+, Intel ou Apple Silicon. Abra o zip, arraste para **Aplicativos** e, na primeira vez, libere em **Ajustes do Sistema → Privacidade e Segurança → Abrir Mesmo Assim**.

- Passo a passo e problemas comuns: **[docs/INSTALAR.md](docs/INSTALAR.md)**
- Ajude a validar (roteiro de testes de 5 minutos): **[docs/VALIDACAO.md](docs/VALIDACAO.md)**
- Relatos: no app, **⋯ → Relatar validação / Relatar problema** copia as informações e abre o formulário em [Issues](https://github.com/esdrasrosa/AudioQC/issues).

Para compilar a partir do código, veja [Compilar e rodar](#compilar-e-rodar).

### Publicar uma versão (mantenedor)

```bash
git tag v0.2.0 && git push origin v0.2.0
```

O GitHub Actions compila o app universal num Mac da nuvem, roda os testes e cria a página em Releases com o zip. A cada envio para `main`, o workflow **CI** compila e testa (aba *Actions*).

```
┌─────────────── Captura (sem driver virtual) ───────────────┐
│ Core Audio Taps (macOS 14.2+)       AVAudioEngine           │
│  • sistema inteiro                   • placa/interface      │
│  • app específico (Chrome, Safari…)  • par de canais 1-2…   │
└──────────────┬──────────────────────────────┬───────────────┘
               ▼  PCM float, thread de áudio  ▼
┌──────────── AudioQCCore (Swift puro, testado) ─────────────┐
│ LoudnessMeter   BS.1770-4: M 400 ms, S 3 s, I (gates), LRA  │
│ TruePeakMeter   4× oversampling polifásico → dBTP           │
│ LevelAnalyzer   ruído (P5), SNR, crest, DC, clipping,       │
│                 correlação, balanço L/R, largura, soma mono │
│ SpectrumAnalyzer FFT 8192 → RTA 1/3 oit (L/R/Mid), LTAS,    │
│                 espectro das pausas, inclinação, zumbido    │
│                 50/60 Hz, ressonâncias, corte de codec      │
│ AudioAnalyzer   histórico 60 s, buffer de 30 s, gatilhos    │
│ Diagnostics     regras → achados + sugestões concretas      │
└──────────────┬──────────────────────────────────────────────┘
               ▼ sob demanda / gatilho
┌──────────── AudioQCAI ──────────────────────────────────────┐
│ AnalysisReport  JSON compacto (métricas, bandas, 30 s, …)   │
│ ClaudeClient    Messages API (HTTP) ou `claude -p` (CLI)    │
└─────────────────────────────────────────────────────────────┘
```

## Para quem opera a live (modo Operador)

A aba **Operador** (padrão) troca números por instruções:

- **Semáforo** 🟢🟡🔴 (também na barra de menus) e uma frase: *"Ajuste recomendado: o som da live está BAIXO"*.
- **Até 4 passos "faça agora"**, cada um com *onde mexer* (mesa, OBS, canal), *o quê*, *quanto* e *como saber que deu certo*. "Por quê?" mostra o detalhe técnico.
- **"Não mexa"**: o que já está bom.
- O volume é julgado pelos **últimos 30 s** (o que importa numa live), não pela média da sessão inteira.

### Live de referência ("é assim que deve soar")

A referência pode vir de três lugares (menu **Referência**):

- **Salvar som atual como referência**: um trecho de pelo menos 30 s em que a live está soando bem.
- **Carregar arquivo de áudio…**: wav, aiff, mp3, m4a/aac, caf ou flac (gravação de uma live boa, música de referência). O app analisa até 20 minutos.
- **Carregar de um link (YouTube)…**: baixa só o áudio com o `yt-dlp` (instale uma vez com `brew install yt-dlp`). Sem o yt-dlp, toque o vídeo no Chrome, escolha o Chrome como fonte e use *Salvar som atual*.

Ao carregar um arquivo ou link, o app faz uma **leitura** da referência (volume, variação, pico e problemas técnicos que ela tenha, para você não copiar defeito). Na janela grande, a aba **Referência** mostra barras *agora × referência* por região com o que fazer em cada uma. A partir daí o app compara o equilíbrio da live com ele, em relação à faixa da voz, e diz por região e instrumento provável:

> *Graves (baixo e bumbo): 6 dB acima da live de referência → abaixe um pouco o fader do baixo (ou do bumbo) — 2 a 3 dB…*

Isso é o mais perto de "o baixo está alto" que dá para chegar sem separar instrumentos: a atribuição é por faixa de frequência (graves = baixo/bumbo, 2–4 kHz = clareza da voz/guitarra, 6 kHz+ = pratos e "S"). Para confirmar, ouça o canal sozinho (SOLO/PFL).

### Minha mesa: X32, Ui24R ou analógica

Em **Preferências → Geral → Minha mesa**, escolha a mesa. As dicas passam a dizer **em qual botão ou tela** mexer, com valores de partida:

> 🎛 **X32:** Low Mid (2): Freq ~280 Hz, Gain −3 dB, Q ~1.4 (canal: violão). *Onde:* SEL no canal → aba eq.
> 🎚 **Ui24R:** Compressor (voz): razão 3:1, limiar −18 dB, ataque 10 ms, release 100 ms, ganho +3 dB. *Onde:* EDIT → aba COMP.
> 🎛 **Analógica:** gire o MID para a esquerda uns 3 dB (não há controle exato em 280 Hz; o MID é o mais próximo).

O RTA mostra as zonas das bandas da mesa ao fundo e marca com ▲▼ onde subir ou cortar. Os perfis da X32 e da Ui24R foram montados a partir das telas reais e estão **em validação**: se algum nome não bater, use *⋯ → Relatar problema*. Na CLI: `--mesa x32|ui24r|analogica3`.

### Painel no celular (navegador)

Clique no botão **📱 Celular** da janela grande (ou **⋯ → Painel no celular**), ligue o painel e aponte a câmera do celular para o **QR code**. Qualquer celular (iPhone ou Android), tablet ou PC com Windows **na mesma rede** abre o painel no navegador, sem instalar nada:

- semáforo 🟢🟡🔴 com a frase do Operador e o volume agora × alvo;
- os passos "faça agora", com o ajuste na mesa e o estado atual dos canais citados;
- os canais da X32 (se conectada), com medidor e redução do compressor.
- no computador (tela larga), as abas **RTA** (com as setas ▲▼ e as bandas da mesa), **Técnico** (todas as medições e achados), **Referência** e **Instrumentos**: a mesma interface serve para Mac, Windows, celular e tablet;
- aba **Problemas**: só os canais com anomalia, em letra grande, com "há quanto tempo" (pisca quando aparece um problema grave novo). Ideal para um celular ao lado do baterista ou de quem coordena a música, que avisa o time pelo talkback.

O painel é **só leitura** (aceita apenas GET; POST e afins recebem 405) e exige o **código de acesso** que vai no QR: quem só está no Wi-Fi da igreja não vê nada sem ele. *Gerar novo código* invalida os links antigos. O AudioQC precisa estar aberto no computador. Se o macOS perguntar se o AudioQC pode aceitar conexões de entrada, clique em **Permitir**.

Para ver como fica sem a mesa nem o app: `swift run -c release audioqc painel arquivo.wav --x32-sim`.

### Ler a X32/M32 pela rede (somente leitura)

Com o Mac na mesma rede da mesa (cabo na porta **ETHERNET** da X32, ou pelo mesmo roteador do X32-Mix/X32-Edit), abra a janela grande → aba **Mesa** → **Procurar** (ou digite o IP: na mesa, *SETUP → network*). O app passa a mostrar, para cada canal:

- **nome** da fita (e reconhece *PASTOR*, *BV 1*, *VIOLÃO*, *BAIXO*, *KICK*, *PC/PLAYBACK*… como voz, violão, baixo, bateria, playback);
- os **Aux In 1–8** (A1…A8), por onde costuma entrar o **playback/mídia do computador pela USB**, com nível, TRIM e EQ;
- **nível de entrada** com pico, **redução do compressor e do gate**;
- **Lo Cut, bandas de EQ alteradas, compressor** e o estado do **MAIN LR**.

**Resumo por canal:** clique num canal (ou aperte **SEL** na própria X32, com *Seguir o SEL da mesa* ligado) para ver tudo o que está ativo nele (entrada, fader, Lo Cut, as 4 bandas de EQ, compressor e gate) e **dicas para aquele instrumento**, que levam em conta o que já está ligado. Cada canal ganha um ícone (🎤 🎸 🥁 🎹 🪕 💻) pelo nome. No painel do celular, o canal com SEL aparece no topo e tocar em qualquer canal abre o mesmo resumo.

**DE/PARA instrumento ↔ canal:** o app liga sozinho cada instrumento aos canais pelo nome (PASTOR → voz, BAIXO → baixo…). Para corrigir, use o botão **DE/PARA** na aba Mesa (digite os números dos canais de cada instrumento) ou escolha **"Este canal é…"** no resumo do canal. Funciona até sem a mesa conectada: basta digitar os números. A partir daí as dicas citam o canal certo, por exemplo *"Baixo 6 dB acima da referência → abaixe o fader do Canal 4 'BAIXO' (fader hoje −3.0 dB) cerca de 6 dB"*. Na CLI: `--canais "voz=1,2 baixo=4 guitarra=7"`.

Com isso as dicas citam o canal exato ("*Na mesa agora — Canal 1 'PASTOR': Lo Cut desligado*") e aparecem achados que só a mesa conta: canal **saturando no ganho**, voz **sem Lo Cut**, **compressão exagerada**, gate cortando a voz, master **sem limitador**. Tudo vai junto no texto do Claude.

O app **só lê**: o cliente recusa por construção qualquer mensagem que altere a mesa (testado contra uma X32 simulada que registra tentativas de escrita). Protocolo: OSC em UDP 10023, o mesmo do X32-Edit e do Companion.

Pelo terminal (útil para validar sem o app):

```bash
swift run -c release audioqc x32 procurar
```

### Instrumentos: voz, bateria, baixo e outros (Demucs)

A aba **Instrumentos** separa os últimos 30 s da live em **voz, bateria, baixo e outros** com o [Demucs](https://github.com/facebookresearch/demucs) (separação por IA, roda no próprio Mac, sem internet) e mede cada um sozinho. O app diz então, por exemplo:

> *Baixo está 6 dB mais alto do que na referência → abaixe o fader do baixo cerca de 6 dB.*
> *A voz está enterrada (os instrumentos cobrem a voz) → suba o fader da voz uns 4 dB.*

**Guitarra e piano:** ligue *Separar também guitarra e piano* (modelo `htdemucs_6s` do Demucs, um pouco mais lento) para medir guitarra/violão e piano/teclado separados de "Outros". Na CLI: `--guitarra`.

Não é em tempo real: cada análise leva de 30 s a 1 min num Mac Intel (menos no Apple Silicon). Os achados entram no resumo do Operador por 10 minutos e vão junto no texto do Claude.

Com o som bom, clique em **"guardar estes níveis na referência"**: a partir daí cada instrumento é comparado com aquele momento (◆ nas barras). Sem referência, o app usa faixas típicas de mix ao vivo (heurística).

Instalação (uma vez, ~1 GB em `~/.audioqc/venv`):

```bash
./scripts/install-demucs.sh
```

No Mac Intel o script usa Demucs 4.0.1 com PyTorch 2.2.2 (últimas versões com suporte a Intel) e precisa de Python 3.9–3.12; no Apple Silicon, o Demucs atual com Python 3.10+. Para desinstalar, apague `~/.audioqc`.

### Claude sem chave de API

Na aba **Claude**, **Copiar para o Claude** copia as instruções e as medições; clique em **Abrir claude.ai**, cole (⌘V) e envie. Em *Preferências → Geral*, escolha a linguagem (operador ou técnico) e descreva o **setup** (mesa, canais, instrumentos): o Claude usa isso para dizer *"baixe o canal 4 (baixo)"*.

## O que é medido

| Área | Métricas |
|---|---|
| Loudness | Momentary, Short-term, Integrated (gate −70 / −10 LU), LRA (EBU 3342), máx. M/S, comparação com alvo (YouTube −14, Spotify, Apple −16, Podcast, Live, EBU R128 −23, ATSC −24) |
| Picos | True Peak por canal (dBTP), sample peak, inter-sample peaks, eventos de clipping |
| Dinâmica | PLR, PSR, crest factor, LRA |
| Ruído | Piso de ruído (P5 do RMS de 50 ms), faixa sinal/ruído, espectro das pausas (chiado vs. ronco), zumbido 50/60 Hz + harmônicos, DC offset |
| Estéreo / LR | Correlação (instantânea e média, % negativa), balanço L/R, Side/Mid, perda na soma mono, diferença L−R por banda |
| Espectro | RTA 1/3 oitava L/R/Mid instantâneo + LTAS, balanço tonal (7 regiões), inclinação dB/oit, ressonâncias, banda efetiva/corte abrupto de codec |

Gatilhos automáticos (configuráveis): mudo > 3 s, True Peak > −1 dBTP, Short-term < −24 LUFS sustentado, correlação < 0, clipping. Eles disparam a análise do Claude (com intervalo mínimo, padrão 120 s).

**Sobre "mandar áudio para o Claude":** a API de Mensagens não aceita áudio. O app envia uma impressão digital rica (métricas + 31 bandas L/R/Mid/ruído + 30 s de histórico + alertas + achados locais). O recorte de 30 s fica num buffer na RAM e pode ser salvo como WAV (menu ⋯ → *Salvar últimos 30 s*) para você ouvir/abrir num editor.

## Validação

Com só o Command Line Tools (sem Xcode), rode o autoteste embutido no CLI:

```bash
swift run -c release audioqc selftest
```

Com o Xcode completo instalado, `swift test` roda a suíte XCTest equivalente (16 testes). As verificações incluem:
- coeficientes K-weighting a 48 kHz idênticos à BS.1770-4;
- EBU Tech 3341 (seno 1 kHz −23 dBFS → −23.0 LUFS; −33; gating);
- EBU Tech 3342 (alternância −20/−30 → LRA 10 LU);
- true peak inter-sample (seno fs/4 a 45°: sample −3 dB, TP ≈ 0 dBTP);
- correlação/fase invertida, balanço, silêncio, clipping, piso de ruído, zumbido, corte de banda, WAV.

Num sinal sintético com voz + ruído −55 dBFS + zumbido 60 Hz + corte em 11 kHz + R 2.5 dB mais baixo, o CLI detectou todos os defeitos; em ruído rosa limpo, nenhum falso alarme de zumbido/corte.

## Compilar e rodar

Requisitos: macOS 14.2+ (Core Audio Taps), Command Line Tools ou Xcode com Swift 5.9+ (funciona em Mac Intel e Apple Silicon). `swift test` precisa do Xcode completo, porque o XCTest não vem no Command Line Tools.

```bash
swift run -c release audioqc selftest
```

```bash
./scripts/build-app.sh
```

```bash
open build/AudioQC.app
```

Na primeira captura o macOS pede **Gravação de áudio do sistema** (Ajustes → Privacidade e Segurança → *Gravação de Tela e Áudio do Sistema*); para placas, pede **Microfone**. Se negado, o tap entrega silêncio — reative lá e reinicie a captura.

Para abrir no Xcode: `open Package.swift` (esquema `AudioQCApp`). Rodar direto pelo Xcode/`swift run` funciona para a UI, mas a permissão de áudio do sistema precisa do `.app` com `Info.plist` — use o script.

### Claude

- **API**: Preferências → IA → cole a chave (fica no Keychain) ou exporte `ANTHROPIC_API_KEY`. Modelo padrão `claude-opus-5-5`, esforço `medium` (ajustável). As chamadas usam `fallbacks: "default"` (reencaminha para outro modelo se um classificador recusar).
- **CLI local**: Preferências → IA → *CLI local* usa `claude -p` (sua sessão do Claude Code, sem chave).

## Testar a teoria com áudio do YouTube (CLI, qualquer SO)

O mesmo motor roda offline sobre WAV:

```bash
yt-dlp -x --audio-format wav -o 'yt.%(ext)s' 'https://www.youtube.com/watch?v=...'
```

```bash
swift run -c release audioqc yt.wav --target youtube --kind music
```

Opções: `--kind music|speech|mixed`, `--target youtube|spotify|apple|podcast|live|ebu|atsc`, `--operador` (resumo em linguagem simples), `--salvar-ref ref.json` / `--ref ref.json` (live de referência), `--stems` (separa e mede instrumentos com o Demucs; `--stems-seconds 60`) ou `--stems-dir pasta` (stems já separados), `--setup "voz, violão, baixo…"`, `--json` (relatório), `--prompt` (texto pronto para colar no claude.ai), `--ai` (chama a API; requer `ANTHROPIC_API_KEY`).

Exemplo — salvar uma live boa e comparar a de hoje:

```bash
swift run -c release audioqc live_boa.wav --kind music --salvar-ref ref.json
```

```bash
swift run -c release audioqc live_hoje.wav --kind music --ref ref.json --operador
```

Dica: o YouTube já entrega áudio normalizado/encodado (Opus ~128–160 kbps, corte ~16–20 kHz). Para avaliar *a sua transmissão*, compare o WAV do que sai da sua placa/OBS com o que volta do YouTube — diferenças em Integrated, True Peak (o encode costuma subir picos), banda efetiva e LRA mostram o que a plataforma fez.

## Estrutura

```
Sources/AudioQCCore/      DSP e regras (Swift puro, macOS + Linux)
Sources/AudioQCAI/        Relatório + cliente Claude (API/CLI)
Sources/audioqc/          CLI de análise de arquivos
Sources/AudioQCApp/       App SwiftUI (MenuBarExtra + janela + Preferências)
  Capture/ProcessTapCapture.swift   Core Audio Taps (sistema / por app)
  Capture/InputDeviceCapture.swift  placa via AVAudioEngine
Resources/                Info.plist, entitlements
scripts/build-app.sh      monta e assina build/AudioQC.app
```

## Limitações conhecidas

- O app macOS foi escrito mas **não compilado/executado em um Mac** neste ambiente (só o núcleo, a camada de IA e o CLI foram compilados e testados, no Linux). Espere pequenos ajustes de API na primeira build no Xcode.
- Captura por app usa `CATapDescription(stereoMixdownOfProcesses:)`; captura do sistema usa tap ligado ao dispositivo de saída sem mixdown (abordagem do LUFSBar, que reporta energia correta). Se o nível por app divergir do sistema, use *Calibração de entrada* nas Preferências.
- Entrada mono é medida como 1 canal (BS.1770); marque *Forçar mono* para somar L+R de fontes estéreo.
- True Peak usa sinc janelado (Hann) de 12 taps/fase, não o filtro exato do Anexo 2 da BS.1770; o teste em fs/4 passa com tolerância de 0.6 dB. Para certificação, compare com um medidor de referência.
- Zumbido/ressonâncias são heurísticas (indicativas). O zumbido só é procurado nas pausas (nota grave sustentada de baixo também parece zumbido na média), então em música contínua sem pausas ele não é reportado.
- "Qual instrumento" é inferido pela faixa de frequência, não medido. Medir o volume de cada instrumento exige separação de fontes (ex.: Demucs) — próximo passo possível.

## Referências

- [tokyomeltdown/LUFSBar](https://github.com/tokyomeltdown/LUFSBar) (MIT) — padrão de tap ligado ao dispositivo + agregado privado.
- Apple — *Capturing system audio with Core Audio taps*.
- ITU-R BS.1770-4, EBU R128, EBU Tech 3341/3342; libebur128 (fórmulas do K-weighting para qualquer taxa).
- Os demais repositórios citados no pedido (`prism`, `hear-yourself`, `KMeter-macOS`, `claude-code-meter`, `claude-meter`) não foram consultados nem usados neste código.

## Licença

AudioQC é software livre sob a [Licença Apache 2.0](LICENSE): pode usar, modificar e distribuir, inclusive comercialmente, mantendo o aviso de copyright e o arquivo [NOTICE](NOTICE). Behringer, X32, Midas, Soundcraft e Ui24R são marcas de seus donos; o projeto não é afiliado a eles.

