# Mudanças

## v1.0.2 — Windows (beta) e interface completa no navegador

- **AudioQC para Windows (beta)**: `AudioQC-…-Windows.zip` com AudioQC.exe; mede o **som do computador** (o que vai para a live) ou a entrada da placa/mesa; a interface abre no navegador.
- **Interface completa no navegador** (Windows, Mac, celular e tablet): Resumo com gráfico de volume, Problemas, Canais, **RTA** (setas ▲▼ e bandas da mesa), **Técnico**, **Referência** e **Instrumentos**.
- **Aba ⚙ Controles** (só no próprio computador): iniciar/parar, fonte, alvo, mesa X32, DE/PARA, referência, instrumentos, setup e Copiar para o Claude; **QR code** para o celular.
- Instalador do Demucs para Windows (`instalar-demucs.ps1`).

## v1.0.1 — versão para os técnicos testarem

- **Aux In da X32**: lê os 8 Aux In (ex.: playback/mídia do computador pela USB) com nome, nível, TRIM, EQ e fader; avisa quando o playback chega alto ou baixo e diz para ajustar o volume do computador ou o TRIM; entra no DE/PARA (playback), no resumo por canal e no painel do celular (A1…A8).
- **Painel no celular**: aba **Problemas** com os canais da mesa em anomalia, em letra grande, "há quanto tempo" e aviso (pisca/vibra) quando aparece um problema grave; o QR pode abrir direto nela.
- **Resumo por canal** da X32 (tudo o que está ativo + dicas por instrumento), seguindo o **SEL** da mesa.
- **DE/PARA** instrumento ↔ canal e **guitarra/piano** separados no Demucs (6 partes).
- **Ajuda "Como funciona"** dentro do app; botões **📱 Celular**, **Tela cheia** e **Abrir na janela grande**.
- Correções: botão **Fechar** não respondia na janelinha; abas **Instrumentos** e **Técnico** vazias na janelinha; janela grande centralizada com espaço em branco; alerta **L/R** falso com estéreo de música; relatório do Claude sem "ressonâncias" em música e sem falso "corte de codec".

## v1.0 — primeira versão de teste (beta)

- Medição em tempo real: LUFS M/S/I e LRA (BS.1770-4 / EBU R128), True Peak 4×, ruído, clipping, fase/correlação, balanço L/R, RTA 1/3 de oitava, zumbido 50/60 Hz, corte de codec.
- Captura do sistema, de um app (Core Audio Taps) ou da placa de áudio, sem driver virtual.
- Modo Operador: semáforo, passos "faça agora" em linguagem simples, "Por quê?".
- Referência: som atual, arquivo de áudio ou link do YouTube; comparação por região.
- Minha mesa: perfis X32/M32, Ui24R/Ui16/Ui12 e analógica; EQ e dinâmica (limitador, compressor, gate, de-esser) com valores de partida; alertas ▲▼ no RTA.
- X32 pela rede (só leitura): canais, EQ, compressor, gate, medidores e GR; resumo e dicas por canal; segue o SEL da mesa.
- DE/PARA instrumento ↔ canal (automático pelo nome, corrigível).
- Instrumentos com Demucs (4 ou 6 partes, incluindo guitarra e piano), no próprio Mac.
- Painel no celular pelo navegador (rede local, só leitura, com código de acesso).
- Claude: análise por API ou "Copiar para o Claude"; CLI `audioqc` para arquivos.
- Ajuda "Como funciona" dentro do app.
