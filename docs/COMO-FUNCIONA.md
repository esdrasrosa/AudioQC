# Como funciona o AudioQC

O AudioQC escuta o que está indo para a transmissão, mede a qualidade do áudio no próprio computador e diz, em linguagem simples, o que mexer na mesa. Nada de áudio vai para a internet.

- [▶️ Primeiros passos](#primeiros-passos)
- [🟢 Aba Operador: o semáforo](#aba-operador-o-semáforo)
- [📊 Aba RTA e Técnico](#aba-rta-e-técnico)
- [⭐ Referência: "é assim que deve soar"](#referência-é-assim-que-deve-soar)
- [🎸 Aba Instrumentos (Demucs)](#aba-instrumentos-demucs)
- [🎛 Minha mesa (X32, Ui24R, analógica)](#minha-mesa-x32-ui24r-analógica)
- [📡 Aba Mesa: ler a X32 pela rede](#aba-mesa-ler-a-x32-pela-rede)
- [🔀 DE/PARA: instrumento ↔ canal](#depara-instrumento--canal)
- [📱 Painel no celular](#painel-no-celular)
- [🤖 Claude (IA)](#claude-ia)
- [🔒 Privacidade e segurança](#privacidade-e-segurança)

## Primeiros passos

1. Clique no ícone do AudioQC na barra de menus (perto do relógio).

2. Escolha a fonte: o app que toca a live (ex.: OBS ou o navegador), o som do sistema inteiro ou a placa de áudio/mesa.

3. Clique em ⏺ para começar. Na primeira vez o macOS pede permissão de gravação de áudio: clique em Permitir.

4. Deixe tocar uns 30 segundos antes de mexer em algo: os números precisam desse tempo para estabilizar.

Para a tela grande: ⋯ → Abrir janela grande.

## Aba Operador: o semáforo

🟢 Som bom: não precisa mexer.  🟡 Ajuste recomendado.  🔴 Agir agora (sem som, estourando, distorcendo).

Abaixo do semáforo vêm até 4 passos 'faça agora', na ordem do mais importante. Cada passo diz o que fazer, onde e quanto, e como saber que deu certo (✓).

'Por quê?' mostra o detalhe técnico. 'Onde fica isso na X32?' mostra o caminho na sua mesa.

O volume é comparado com o alvo escolhido (padrão: live, −16 a −14 LUFS). O número 'S' é o volume dos últimos 3 segundos; o 'Integrado' é a média desde que você começou.

## Aba RTA e Técnico

O RTA mostra as frequências: graves à esquerda, agudos à direita. As linhas azul e vermelha são os canais L e R ao longo do tempo.

Com a sua mesa escolhida, o fundo mostra as faixas das bandas de EQ dela, e setas ▲▼ marcam onde a dica pede para subir ou cortar.

A aba Técnico lista todos os achados com os números (LUFS, True Peak, LRA, ruído, fase, corte de banda, zumbido).

## Referência: "é assim que deve soar"

Num momento em que o som está bom, use Referência → Salvar som atual. Também dá para carregar um arquivo de áudio ou um link do YouTube.

A partir daí o app compara o equilíbrio (graves, voz, agudos) com a referência e avisa o que mudou, por exemplo: 'Graves 6 dB acima da referência'.

O volume continua seguindo o alvo da live; a referência serve para o equilíbrio.

## Aba Instrumentos (Demucs)

Separa os últimos 30 segundos em voz, bateria, baixo e outros (ou também guitarra e piano) e mede cada um sozinho.

Leva de 30 segundos a 1 minuto. Precisa instalar o Demucs uma vez (botão Instalar Demucs, ≈1 GB).

Com o som bom, 'guardar estes níveis na referência' faz o app avisar depois qual instrumento subiu ou desceu.

A separação não é perfeita: diferenças de até 2 dB são iguais.

## Minha mesa (X32, Ui24R, analógica)

Em Preferências → Geral → Minha mesa, escolha a sua. As dicas passam a dizer qual botão girar, com valores de partida: 'X32: Low Mid (2): Freq ~280 Hz, Gain −3 dB'.

Compressor, limitador, gate e de-esser vêm com valores iniciais e como chegar no ajuste final ('suba o thr até reduzir 3–6 dB').

Os perfis da X32 e da Ui24R estão em validação: se um nome não bater, avise em ⋯ → Relatar problema.

## Aba Mesa: ler a X32 pela rede

Com o Mac na mesma rede da X32, clique em Procurar (ou digite o IP: na mesa, SETUP → network).

O app mostra cada canal com nome, nível, redução do compressor e do gate, Lo Cut e EQ. Clique num canal (ou aperte SEL na mesa) para ver tudo o que está ativo nele e dicas para aquele instrumento.

Os Aux In (A1…A8) também aparecem: é por eles que costuma entrar o playback/mídia do computador pela USB. O app avisa se o playback chega alto ou baixo e diz para ajustar o volume do computador ou o TRIM do Aux In.

Avisa o que só a mesa conta: canal saturando no ganho, voz sem Lo Cut, compressão pesada, master sem limitador.

O AudioQC só LÊ a mesa: ele não muda nada nela.

## DE/PARA: instrumento ↔ canal

O app liga cada instrumento aos canais pelo nome (PASTOR → voz, BAIXO → baixo).

Para corrigir: botão DE/PARA na aba Mesa (digite os números dos canais) ou 'Este canal é…' no resumo do canal. Funciona até sem a mesa conectada.

Com isso as dicas citam o canal certo: 'abaixe o fader do Canal 4 BAIXO cerca de 6 dB'.

## Painel no celular

Clique no botão 📱 Celular da janela grande (ou ⋯ → Painel no celular), ligue o painel e aponte a câmera do celular para o QR code. A mesma tela fica em Preferências → Celular.

Qualquer celular, tablet ou PC na mesma rede vê o semáforo, o volume, o que fazer e os canais da mesa, sem instalar nada.

No computador (ou tablet), as abas RTA, Técnico, Referência e Instrumentos mostram as mesmas telas do app: o RTA com as setas ▲▼ e as bandas da mesa, todas as medições e achados, a comparação com a referência e os instrumentos.

Aba Problemas: só os canais da mesa com anomalia, em letra grande, com há quanto tempo está acontecendo. Um problema grave novo pisca (e vibra no Android). Bom para deixar um celular ao lado de quem toca e avisar o time pelo talkback. Em 'O QR abre em', escolha Problemas para o celular já abrir nela.

Para o celular não apagar a tela, ajuste o bloqueio automático para 'Nunca' enquanto monitora (e deixe carregando).

O painel é só leitura e precisa do código que vai no QR. O AudioQC tem que estar aberto no computador.

## Claude (IA)

Sem chave: aba Claude → Copiar para o Claude → Abrir claude.ai → cole (⌘V).

Com chave de API: Preferências → IA (a chave fica no Keychain). O app manda as MEDIÇÕES, nunca o áudio.

Em Preferências → Geral, descreva o setup (mesa, canais, instrumentos) para o Claude citar canais concretos.

## Privacidade e segurança

Todo o áudio é medido no próprio computador e não é gravado nem enviado (exceto 'Salvar últimos 30 s', que grava no seu Mac).

A leitura da X32 e o painel do celular ficam na rede local. O app nunca altera a mesa.

---

Este guia é o mesmo texto da ajuda dentro do app (botão **?**). Gerado por `swift run audioqc ajuda`.
