# Segurança

- O AudioQC mede o áudio **no próprio computador**; o áudio não é enviado para a internet.
- A chave da API do Claude fica no **Keychain** do macOS e só é enviada para `api.anthropic.com`.
- A leitura da X32 é **somente leitura** e o painel do celular aceita só leitura (GET) e exige o código de acesso do QR code; ambos ficam na rede local.

## Como relatar uma vulnerabilidade

Use **Security → Report a vulnerability** neste repositório (relato privado) ou abra uma issue **sem** detalhes que permitam explorar o problema, pedindo contato. Não publique chaves, senhas ou dados pessoais em issues.
