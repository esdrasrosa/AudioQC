# Instalar o AudioQC (do zero)

Precisa de: **um Mac com macOS 14.2 (Sonoma) ou mais novo**, Intel ou Apple Silicon. Não precisa de Xcode, Homebrew nem de saber programar.

## 1. Baixar

1. Abra a página **[Releases](https://github.com/esdrasrosa/AudioQC/releases/latest)**.
2. Em *Assets*, clique em **`AudioQC-x.y.z-macOS.zip`**.
3. Abra o zip (duplo clique na pasta Downloads) e arraste o **AudioQC** para a pasta **Aplicativos**.

## 2. Abrir pela primeira vez

O AudioQC ainda não tem assinatura paga da Apple, então o macOS bloqueia na primeira vez ("não foi possível verificar o desenvolvedor"). Isso é esperado. Para liberar:

1. Dê duplo clique no AudioQC em Aplicativos. Aparece o aviso: clique em **OK** (ou *Concluído*).
2. Abra **Ajustes do Sistema → Privacidade e Segurança**, role até o fim e clique em **Abrir Mesmo Assim** ao lado de "AudioQC foi bloqueado".
3. Confirme com sua senha e em **Abrir**.

Só precisa fazer isso uma vez por versão. Quem preferir o Terminal faz o mesmo com:

```bash
xattr -dr com.apple.quarantine /Applications/AudioQC.app && open /Applications/AudioQC.app
```

O AudioQC não aparece no Dock: ele fica como um ícone na **barra de menus** (no alto da tela, perto do relógio).

## 3. Permissões de áudio

- **Áudio do sistema ou de um app (YouTube, OBS…)**: na primeira captura o macOS pergunta se o AudioQC pode gravar o áudio do sistema. Clique em **Permitir**. Se negou sem querer: *Ajustes do Sistema → Privacidade e Segurança → Gravação de Tela e Áudio do Sistema* (no macOS 14: *Gravação de áudio do sistema*) e ligue o AudioQC.
- **Placa de áudio / mesa**: o macOS pede o **Microfone**. Mesmo caminho, item *Microfone*.

O áudio é medido na hora e não é gravado nem enviado para lugar nenhum. Só vai algo para a internet se você usar o Claude (e aí vão as **medições**, não o áudio).

## 4. Primeiro uso

1. Clique no ícone do AudioQC na barra de menus.
2. Escolha a fonte (o app que toca a live, o sistema todo ou a placa de áudio) e clique em ⏺.
3. A aba **Operador** mostra o semáforo 🟢🟡🔴 e o que fazer. Para a tela grande: **⋯ → Abrir janela grande**.

## 5. Opcional: instrumentos (Demucs)

Para saber se voz, bateria ou baixo estão altos ou baixos demais, abra a aba **Instrumentos** e clique em **Instalar Demucs**. O Terminal abre e instala sozinho (≈1 GB, alguns minutos, precisa de internet só nessa hora). Pode aparecer um pedido para instalar as "ferramentas de linha de comando" da Apple: aceite e rode de novo.

Para desinstalar tudo: apague o app de Aplicativos e a pasta `~/.audioqc`.

## 6. Opcional: Claude

- **Sem conta paga de API**: aba **Claude → Copiar para o Claude**, depois **Abrir claude.ai** e cole (⌘V).
- **Com chave de API**: *⋯ → Preferências → IA*. A chave fica guardada no Keychain do Mac.

## Atualizar

Baixe o zip novo em Releases, feche o AudioQC (**⋯ → Sair**) e substitua o app em Aplicativos. Como a assinatura muda a cada versão, o macOS pode pedir a permissão de áudio de novo.

## Problemas comuns

| O que acontece | O que fazer |
|---|---|
| "AudioQC está danificado e não pode ser aberto" | Use o comando `xattr` do passo 2. |
| Medidores parados em −∞ | Confira se a fonte certa está escolhida e se há som tocando; veja a permissão do passo 3. |
| O ícone não aparece na barra de menus | A barra pode estar cheia (comum em notebooks): feche outros ícones ou use um app como Ice/Bartender. |
| Nada disso resolveu | **⋯ → Relatar problema**: copia as informações do seu Mac e abre o formulário. |

## Windows (beta)

1. Baixe **`AudioQC-…-Windows.zip`** em [Releases](https://github.com/esdrasrosa/AudioQC/releases/latest) e **extraia** numa pasta fixa (ex.: Documentos\AudioQC). Não rode de dentro do zip.
2. Dê dois cliques em **AudioQC.exe**.
   - "O Windows protegeu o computador" → **Mais informações** → **Executar assim mesmo** (ainda não há assinatura paga).
   - Se o Firewall perguntar, marque **Redes privadas** → **Permitir acesso** (é o que deixa o celular abrir o painel).
3. Abre uma janela preta (pode minimizar; fechar ela encerra o AudioQC) e o navegador com o AudioQC.
4. Aba **⚙ Controles** → **Fonte de áudio**: **Som do computador** (mede o que toca no PC: OBS, YouTube…) ou a entrada da placa/mesa.
5. Celular no mesmo Wi-Fi: aponte a câmera para o QR code da aba Controles.
6. Instrumentos (opcional): botão direito em **instalar-demucs.ps1** → **Executar com o PowerShell** (precisa do Python 3.10+ do python.org).

As preferências ficam em `%APPDATA%\AudioQC`.

