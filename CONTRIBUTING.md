# Como contribuir

Obrigado pelo interesse. O MacDoctor mexe com arquivos dos outros, então as regras abaixo pesam mais do que a quantidade de funções.

## Antes de começar

- **Erro ou ideia:** abra uma issue. Para mudanças grandes, espere uma resposta antes de escrever código.
- **Falha de segurança** (algo que apague, mova ou exponha o que não devia): não abra issue pública; siga o [SECURITY.md](SECURITY.md).
- O que já está planejado, e o que está fora de escopo, fica em [docs/ROADMAP.md](docs/ROADMAP.md). O porquê de cada escolha fica em [logs/DECISIONS.md](logs/DECISIONS.md).

## Montar e testar

Precisa de macOS 13 ou mais novo e do Swift 5.9 ou mais novo (Xcode ou Command Line Tools).

```
swift build
swift test
./scripts/build-app.sh   # monta dist/MacDoctor.app
```

O ícone do app só é compilado com o Xcode completo.

## Regras que não mudam

**Clean-room.** O projeto não pode derivar de apps comerciais de limpeza. Não envie código, listas de caminhos nem textos desses apps, e não os decompile para contribuir aqui.

**Segurança.**
- O `MacDoctorCore` só lê. O que muda arquivos fica no `MacDoctorActions`.
- Todo caminho passa por `Safety`. As pastas protegidas não ganham exceção.
- Nada é apagado de forma permanente: o destino é sempre a Lixeira.
- Toda ação simula por padrão, só age com `--apply` e pede confirmação.
- Sem `sudo` nem helper privilegiado.
- Sem acesso à rede e sem telemetria.

**Simplicidade.** Sem dependências externas. O app não tem regra de negócio própria: tudo o que ele faz existe na linha de comando.

## Regra nova em `rules.json`

1. Acrescente a regra em `Sources/MacDoctorCore/Resources/rules.json`, com `id`, `title`, `path`, `risk`, `action` e `note`.
2. Acrescente uma linha em [docs/SOURCES.md](docs/SOURCES.md) dizendo **como você verificou**: documentação oficial da Apple ou da ferramenta, com o link e a data, ou medição própria, com o comando usado. Um teste falha se a linha faltar.
3. Se não conseguiu verificar algo, escreva `parcial` ou `pendente`. Não invente fonte.
4. Na dúvida sobre o risco, use `review`.
5. Confira com `swift run macdoctor rules validate`.

## Testes

- Mudança de comportamento vem com teste. Trava de segurança vem com um teste que falha sem ela.
- Os testes usam pastas temporárias e uma Lixeira simulada. Nunca a Lixeira nem os arquivos de quem roda.
- Não coloque caminhos, nomes de arquivos ou saídas do seu Mac em issues, testes ou documentos sem revisar. Para descrever o estado do Mac, use `macdoctor report`, que não mostra caminhos nem nomes.

## Pull requests

- Um assunto por PR, a partir da `main`.
- Diga o que mudou, como você testou e **o que não testou**.
- Escolhas que mudam o rumo do projeto ganham uma entrada no fim de `logs/DECISIONS.md`.
- Issues e PRs podem ser em português ou inglês.

As contribuições entram sob a [Apache License 2.0](LICENSE) (seção 5).
