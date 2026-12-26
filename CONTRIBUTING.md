# Como contribuir

Obrigado pelo interesse! O AudioQC está em **beta**: o que mais ajuda agora é **testar em lives reais e contar como foi**.

## Testar e relatar
- Siga o roteiro de [docs/VALIDACAO.md](docs/VALIDACAO.md).
- No app, **⋯ → Relatar validação** ou **Relatar problema**: copia as informações do seu Mac e das medições e abre o formulário certo em [Issues](../../issues).
- Relatos de "funcionou" ajudam tanto quanto os de problema, principalmente com **X32/M32 e Ui24R** (nomes de botões e caminhos nas telas).

## Código
- Swift 5.9+, macOS 14.2+. O núcleo (`Sources/AudioQCCore`) é Swift puro e compila também no Linux.
- Antes de abrir um pull request: `swift run -c release audioqc selftest` (todas as verificações devem passar) e `./scripts/build-app.sh`.
- O CI compila o app universal e roda os testes a cada envio.
- Mantenha os textos para o operador em português simples: o que fazer, onde e quanto.
- A leitura da mesa é **somente leitura** por construção (`X32Client.isReadOnly`). Qualquer recurso que altere a mesa precisa de confirmação explícita do usuário e de "desfazer".
