# Validar o AudioQC

O objetivo é saber se (1) os **números** batem com medidores conhecidos e (2) as **dicas** ajudam quem opera a live. Cada teste leva poucos minutos. Ao terminar, use **⋯ → Relatar validação** no app: ele copia as medições e abre o formulário no GitHub.

## 1. Números (comparar com um medidor conhecido)

Use um medidor de referência gratuito, por exemplo o **Youlean Loudness Meter** (plugin/app), ou o medidor do OBS/da mesa.

| Teste | Como | Esperado |
|---|---|---|
| Loudness de um vídeo | Toque o mesmo trecho de 1–2 min no YouTube com o AudioQC e o medidor de referência ouvindo a mesma fonte. Zere os dois antes. | *Integrated* com diferença ≤ 0,5 LU |
| Comparar com o YouTube | Clique com o botão direito no vídeo → *Estatísticas para nerds* → *Volume / Normalized* ("content loudness"). | Vídeos com "content loudness" positivo devem medir acima de −14 LUFS |
| Pico | Toque algo bem alto/comprimido. | *True Peak* parecido com o do medidor (±0,5 dB) |
| Silêncio | Pause a live por 5 s. | Alerta de silêncio após ~3 s |
| Fase | Se tiver como inverter a polaridade de um canal (mesa/OBS), inverta. | Correlação cai para negativo e aparece o alerta |

O próprio motor também se testa sozinho com os sinais da EBU (quem compilou do código): `swift run -c release audioqc selftest`.

## 2. Dicas do modo Operador

Numa live ou ensaio, peça para alguém **não técnico** usar só a aba **Operador** e anote:

- O semáforo e a frase fazem sentido com o que se ouve?
- A pessoa entendeu **onde** mexer (qual fader/botão) e **quanto**?
- Depois de seguir a dica, o "Deu certo quando…" aconteceu?

## 3. Referência

1. Num momento em que o som está bom, **Referência → Salvar som atual**.
2. Suba de propósito o baixo (ou o bumbo) uns 6 dB.
3. Esperado: em até ~30 s aparece "Graves (baixo e bumbo): ~6 dB acima da referência".
4. Repita com um arquivo (**Carregar arquivo de áudio…**) ou link do YouTube.

## 4. Instrumentos (Demucs)

1. Com música tocando há 30 s, **Instrumentos → Analisar instrumentos**. Anote quanto tempo levou e o chip do Mac.
2. Com o som bom, **guardar estes níveis na referência**.
3. Suba a voz (ou o baixo) uns 4–6 dB e analise de novo.
4. Esperado: só o instrumento alterado aparece como "mais alto do que na referência".

## 5. Leitura da X32 (rede)

1. Ligue o Mac na mesma rede da X32 e, na janela grande, aba **Mesa → Procurar** (ou o IP).
2. Confira se **os nomes dos canais** batem com a fita da mesa e se os **medidores** se mexem junto com os da X32.
3. Mude na mesa o **Lo Cut** de um canal de voz e um **ganho de EQ**: em até 1 s o app mostra o novo valor.
4. Ligue o compressor de um canal com Thr bem baixo: o app deve mostrar a redução (GR) e o aviso de compressão pesada.
5. Confira que **nada mudou na mesa** só por conectar o app.

Anote o modelo e o firmware (aparecem ao lado de "Conectado").

## O que relatar

Versão do app, macOS, chip (o app copia isso sozinho), o que foi testado, os números dos dois medidores e o que você ouviu. Relatos de "funcionou" ajudam tanto quanto os de problema.
