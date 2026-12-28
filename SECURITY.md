# Segurança

## Como relatar uma falha

**Não abra uma issue pública.** Na página do repositório no GitHub, use a aba **Security** e o botão **Report a vulnerability**. O relato fica visível só para quem mantém o projeto.

Conte o que aconteceu, o comando ou a tela, a versão do macOS e, se der, como repetir. Troque nomes de arquivos e caminhos pessoais por exemplos.

O projeto é mantido por uma pessoa, no tempo livre: não há prazo garantido de resposta.

## O que conta como falha

- Apagar, mover ou sobrescrever algo que o usuário não escolheu.
- Agir sem `--apply` ou sem confirmação.
- Passar pelas pastas protegidas ou pela lista de exclusões (por atalho, por caminho montado ou por outro meio).
- Mandar o original para a Lixeira sem que a cópia arquivada confira.
- Caminhos ou nomes de arquivos no `macdoctor report`.
- Qualquer envio de dados pela rede.

Uma pasta que poderia ser classificada melhor, ou uma medição errada, é uma issue comum.

## Versões

Ainda não há versões publicadas. As correções entram na `main`.

## Como o projeto se protege

- O motor só lê; as ações ficam num módulo separado.
- O que sai do lugar vai para a Lixeira, nunca é apagado de forma permanente. A exceção é a cópia temporária que o próprio `archive` ou `restore` criou e não terminou.
- Cada ação simula primeiro, pede confirmação e confere de novo logo antes de mover.
- Sem `sudo`, sem helper privilegiado e sem dependências externas.
