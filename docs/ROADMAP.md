# Roadmap do MacDoctor

Cada marco só termina quando o critério **Pronto quando** passa. Marque `[x]` ao concluir. Ordem recomendada: de cima para baixo.

## M0 — Fundação

- [x] `swift build` e `swift test` verdes no macOS
- [x] Conferir `macdoctor diagnose` contra `du -sk` nas pastas das regras
- [ ] Preencher `docs/SOURCES.md` para as 9 regras (como cada uma foi verificada)
- [x] Escolher a licença (MIT ou Apache-2.0) e adicionar `LICENSE`
- [ ] Integração contínua: workflow de GitHub Actions em runner macOS rodando build e testes
- [ ] Confirmar que o nome "MacDoctor" não colide com projeto existente (ou renomear)

**Pronto quando:** CI verde num repositório novo e nenhuma regra com status "pendente".

## M1 — Motor de análise

- [x] `macdoctor tree <caminho> --depth N` (texto e `--json`), estilo Space Lens
- [ ] Hardlinks e clones APFS sem contagem dupla
- [ ] Espaço "purgeable" e snapshots locais do Time Machine no relatório
- [ ] Varredura concorrente, com progresso e cancelamento
- [ ] Lista de exclusões do usuário (arquivo de configuração em `~/.config/macdoctor/`)

**Pronto quando:** soma dos filhos == total do pai; totais batem com `du -sk` (tolerância documentada); a versão concorrente dá o mesmo total que a sequencial e é mais rápida em `~/Library`.

## M1b — Diagnóstico de "Dados do Sistema" (somente leitura)

Explica para onde foi o espaço que o scanner de `$HOME` não vê. Nunca gera ação de limpeza.

- [ ] Tipo separado `SystemArea` (somente leitura), sem conversão para `Rule` e sem passar por nenhuma função de ação
- [ ] Medir áreas de sistema legíveis sem privilégio (ex.: `/Library`, `/Applications`, `/opt/homebrew`; cada caminho verificado antes de entrar e registrado em `docs/SOURCES.md`)
- [ ] Snapshots locais do Time Machine (`tmutil listlocalsnapshots /`) e espaço "purgeable"
- [ ] Uso do volume (ex.: `diskutil info /`) comparado com a soma do que o motor enxerga, mostrando a parte **não atribuída**
- [ ] Para cada área: o que é, quem gerencia, e como liberar pelo método oficial (ajuste do macOS ou comando documentado), **em texto, sem executar**
- [ ] Relatar com honestidade o que não pôde ser lido por falta de permissão
- [ ] Comando `macdoctor system [--json]`

**Pronto quando:** o relatório mostra categorias + "não atribuído" e a soma fecha com o uso do volume; um teste garante que `SystemArea` não vira ação e que `Safety.validate` continua rejeitando `/Library` e qualquer caminho fora de `$HOME`.

## M2 — Regras

- [ ] Esquema de regras com campo `version` e comando `macdoctor rules validate`
- [ ] Regras de ferramentas de desenvolvedor (ex.: Homebrew, npm, pip), cada uma verificada antes de entrar
- [ ] Detector de sobras de apps removidos em `Application Support` (comparando com os apps instalados), sempre com risco `review`
- [ ] Teste automático: todo `id` de `rules.json` aparece em `docs/SOURCES.md`

**Pronto quando:** regras inválidas ou fora de `$HOME` são rejeitadas por teste; nenhuma regra nova sem fonte registrada.

## M3 — Ações seguras (Lixeira)

- [ ] `macdoctor trash <id-da-regra>`: `--dry-run` por padrão, `--apply` explícito, usando `FileManager.trashItem`
- [ ] Registro das ações em JSON (o que foi para a Lixeira, quando, tamanho)
- [ ] Confirmação interativa e resumo antes de aplicar
- [ ] Recusar qualquer item que a validação de segurança rejeite, mesmo se vier de um arquivo de regras externo

**Pronto quando:** testes com diretório simulando `$HOME` mostram que nada fora do alvo é tocado, e que sem `--apply` nenhum arquivo muda.

## M4 — Arquivar no NAS

- [ ] `macdoctor cold <caminho> --days N --min-size X`: arquivos grandes e frios (último uso do Spotlight, com mtime como alternativa)
- [ ] Verificar que o share SMB está montado e que há espaço livre no destino
- [ ] Mover = copiar → conferir SHA-256 → só então mandar o original para a Lixeira
- [ ] Manifesto JSON de tudo que foi movido e comando `restore`
- [ ] Teste com diretório local simulando o NAS (incluindo falha no meio da cópia)

**Pronto quando:** uma cópia interrompida nunca apaga o original, e `restore` devolve os arquivos com hash idêntico.

## M5 — Diagnóstico do sistema

- [ ] Itens de login e LaunchAgents/Daemons
- [ ] Pressão de memória e swap
- [ ] Status do SSD (`diskutil info`)
- [ ] Saúde da bateria (IOKit)
- [ ] Processos que mais consomem CPU e memória
- [ ] Saída `--json` para cada diagnóstico e relatório único `macdoctor report`

**Pronto quando:** cada diagnóstico tem teste com saída simulada (parsing) e tem comportamento definido quando o comando ou a permissão não está disponível.

## M6 — App SwiftUI

- [ ] Novo target usando o mesmo `MacDoctorCore`, sem duplicar lógica
- [ ] Tela de mapa de disco (tipo Space Lens) e lista de achados com nível de risco
- [ ] Fluxo de revisão antes de qualquer ação (lista, tamanho, caminho, botão "Mostrar no Finder")
- [ ] Orientação de Acesso Total ao Disco no primeiro uso
- [ ] Acessibilidade (VoiceOver) e modo escuro

**Pronto quando:** tudo que o app faz é possível pela CLI e o app não contém regra de negócio própria.

## M7 — Distribuição

- [ ] Assinatura e notarização (conta Apple Developer)
- [ ] DMG ou instalador, com versão semântica e changelog
- [ ] Mecanismo de atualização (avaliar Sparkle)
- [ ] Avaliar Homebrew cask
- [ ] Política de privacidade: tudo local, sem telemetria

**Pronto quando:** instalação limpa em outro Mac abre sem aviso do Gatekeeper.

## M8 — Comunidade

- [ ] `CONTRIBUTING.md` (regra nova exige fonte; sem código nem listas de apps comerciais)
- [ ] Modelos de issue e de pull request
- [ ] Documento de segurança (como reportar falhas) e de decisões (`docs/DECISIONS.md`)

## Fora de escopo (por ora)

- Antimalware
- Limpeza de arquivos de sistema (fora de `$HOME`): só diagnóstico, no M1b
- Helper privilegiado ou `sudo` (reavaliar só depois do M6, com revisão de segurança)
- "Liberar RAM" e outros otimizadores sem benefício comprovado
- Limpeza de contas de nuvem
- Qualquer apagamento sem passar pela Lixeira

## Riscos principais

| Risco | Mitigação |
|---|---|
| Apagar algo importante | Motor somente leitura até o M3; Lixeira em vez de `removeItem`; pastas protegidas; `--dry-run` por padrão |
| Regra errada em versão futura do macOS | Fonte registrada por regra; teste de validação; nível `review` quando houver dúvida |
| Cópia ao NAS corrompida | Hash conferido antes de tocar no original; manifesto e `restore` |
| Contaminação do clean-room | Proibido olhar código ou listas de apps comerciais; `SOURCES.md` obrigatório |
