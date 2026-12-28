# MacDoctor — instruções para o Claude Code

App open source (Swift) para diagnosticar o Mac, apontar pastas para apagar e sugerir arquivos para mover ao NAS.
Alvo: macOS 13+ (desenvolvido em macOS Tahoe, Apple Silicon). Licença: Apache-2.0 (`LICENSE`).

## Estado atual

- M0: concluído (2026-12-20). Build, testes, licença Apache-2.0, CI verde, todas as regras verificadas em `docs/SOURCES.md`, nome "MacDoctor" mantido.
- M1: `macdoctor tree` (item 2), hardlinks sem contagem dupla (item 3) e `macdoctor space` (item 4: purgeable e snapshots locais) prontos; `scan` e `tree` batem exatamente com `du -sk`. Varredura concorrente pronta (um trabalhador por núcleo; progresso no stderr; Ctrl-C devolve totais parciais). `macdoctor volumes` pronto; `scan` e `tree` não atravessam para outro volume (como `du -x`); aviso de volume de rede ainda não testado num NAS montado. Lista de exclusões pronta (`~/.config/macdoctor/exclusions.txt`; vale para `scan`, `tree`, `cold`, `dupes`, `trash`, `trash-copy`, `archive`, `diagnose`, `leftovers` e `report`, não para `system`). M1 concluído (falta só o teste com o NAS).
- M1b: `macdoctor system` (item 4b) pronto; áreas de sistema com fonte em `docs/SOURCES.md`. Próximo: `macdoctor cold` (item 5) ou M2.
- M2: `rules.json` com `version` e `macdoctor rules validate` prontos; teste garante que toda regra e área tem linha em `docs/SOURCES.md`. Regras de Homebrew, npm, pip e uv prontas (uv só com `uv cache prune/clean`, nunca apagar a pasta); `diagnose` não soma duas vezes regras aninhadas. `macdoctor leftovers` (sobras de apps em `Application Support`, sempre `review`) pronto; conferido no Mac do autor (2026-12-27); ignora serviços do `launchd` do macOS e as pastas de `Leftovers.ignoredNames` (cada uma com fonte), e avisa quando a pasta tem documentos. M2 concluído.
- M3: `macdoctor trash <id>` pronto (módulo `MacDoctorActions`): simula por padrão; `--apply` pede confirmação num terminal, usa a Lixeira e registra em `~/.config/macdoctor/actions.jsonl`. Pula pastas protegidas, excluídas, ilegíveis, atalhos e as de regras sem ação `trash` (ex.: renv e pip dentro de `~/Library/Caches`). Testes nunca usam a Lixeira de verdade.
- M4: `macdoctor cold` pronto (só leitura; usa a data mais recente entre Spotlight e mtime; pacotes contam como um item; pula ocultos). `macdoctor archive` e `macdoctor restore` prontos e testados com imagens de disco; **falta testar no NAS real por SMB**. Manifesto em `~/.config/macdoctor/archive.jsonl` e no destino. `macdoctor dupes` pronto (só leitura; tamanho e depois SHA-256; não conta clones APFS nem hardlinks como espaço a liberar; pula pacotes, ocultos e arquivos só na nuvem). `archive` avisa quando o item sincroniza com o iCloud. `macdoctor trash-copy` pronto (`TrashCopy`): o usuário diz qual cópia fica e quais saem; relê as duas antes de mover; recusa EndNote, Zotero, git e pacotes; testes com Lixeira simulada. Próximo: teste no NAS.
- M5: `macdoctor startup` pronto (só leitura; LaunchAgents e LaunchDaemons, com programa ausente, assinatura e se está rodando). `macdoctor memory` pronto (só leitura; pressão, uso, swap e programas que mais usam, somados por app; processos de outros usuários não são medidos). `macdoctor disks` pronto (só leitura; SMART pelo `diskutil`; disco que não informa aparece como "não dá para saber"; **falta testar com um disco externo real**). `macdoctor battery` pronto (só leitura; `system_profiler`). `macdoctor cpu` pronto (só leitura; duas leituras do `ps` com 3 s de intervalo, todos os usuários). `macdoctor report` pronto (só leitura; resumo de todos os diagnósticos menos `system`, sem caminhos nem nomes de arquivos, programas ou discos; um teste garante isso). M5 concluído (falta só o teste com disco externo).
- M6: primeiro protótipo pronto (`Sources/MacDoctorApp`, SwiftUI): painel, lista de limpeza e envio à Lixeira com revisão e confirmação. Mapa do disco pronto (só leitura; usa `Tree.build` com 3 níveis e mede de novo ao passar do último). `scripts/build-app.sh` monta `dist/MacDoctor.app` (assinatura avulsa: o Acesso Total ao Disco pode precisar ser dado de novo a cada montagem). Para testar sem tocar nos arquivos do usuário: `open -n --env CFFIXED_USER_HOME=<pasta de teste num disco de teste> dist/MacDoctor.app`. Ícone em `Resources/AppIcon.icon` (formato do Icon Composer; o script o compila com o `actool`, do Xcode completo). Arquivos frios pronto (só leitura; mede uma vez com 90 dias e 100 MB, e os seletores filtram com `ColdReport.narrowed`). Sobras de apps pronto (só lista, com "Mostrar no Finder"). Duplicados pronto (busca uma vez a partir de 1 MB, e o seletor filtra com `DuplicateReport.narrowed`; "Revisar" abre `CopyReviewView`, um grupo por vez, com o mesmo `TrashCopy`; depois a lista é ajustada com `DuplicateReport.removing`). Boas-vindas com orientação de Acesso Total ao Disco no primeiro uso (`Welcome.swift`; reabre pelo menu Ajuda). Modos claro e escuro conferidos. Aviso em texto usa `Caution` (cor só no ícone). Ouvido com o VoiceOver pelo autor (2026-12-28), menos o aviso final do envio de duplicados à Lixeira. Falta a tela do NAS.
- M8: `CONTRIBUTING.md`, `SECURITY.md`, `PRIVACY.md` (M7) e modelos de issue e PR prontos. Mudança no que o programa lê, grava ou envia atualiza o `PRIVACY.md`.
- Decisões e verificações registradas em `logs/DECISIONS.md`; mudanças estruturais em `logs/CHANGELOG.md`.

## Regras inegociáveis

**Clean-room.** Este projeto não pode derivar de nenhum app comercial de limpeza.
- Não decompile, não leia código nem copie listas de caminhos de apps comerciais (CleanMyMac etc.).
- Cada regra em `Sources/MacDoctorCore/Resources/rules.json` precisa de uma linha em `docs/SOURCES.md` dizendo **como foi verificada** (documentação da Apple, `du`, `fs_usage`, `tmutil`, observação própria). Não invente fontes nem URLs; se não foi verificada, marque como pendente.

**Segurança.**
- O motor é somente leitura. Nenhuma função do `MacDoctorCore` apaga, move ou escreve em pastas do usuário. Ações ficam no módulo `MacDoctorActions`.
- Todo caminho de regra ou de ação passa por `Safety.validate` (dentro de `$HOME`, fora das pastas protegidas, symlinks resolvidos). Exceção: itens que o usuário escolhe um a um para `archive`/`restore` usam `Safety.validateChosen`, que aceita o conteúdo de Documents, Movies etc., mas recusa `~/Library`, pastas ocultas de `$HOME` e as pastas padrão inteiras. No `trash-copy`, a cópia que sai passa por `validate` (e por `validateChosen`); só a que fica pode estar em Documents etc. Regras nunca usam `validateChosen`. Comandos que só medem (`scan`, `tree`) aceitam qualquer caminho; ver `logs/DECISIONS.md`.
- Quando houver ações: padrão é `--dry-run`; apagar = `FileManager.trashItem` (Lixeira), nunca `removeItem`; mover ao NAS = copiar → conferir SHA-256 → só então mandar o original à Lixeira.
- Sem helper privilegiado nem `sudo` no MVP.

**Simplicidade.** Sem dependências externas, sem abstrações para uso único, Swift 5 language mode. Cada mudança deve ser rastreável a um item do roadmap.

## Roadmap (cada item tem um critério de verificação)

Versão completa, com marcos M0–M8 (e M5b, integração opcional com o OpenClaw), critérios e riscos: `docs/ROADMAP.md`. Resumo:

1. **Build verde** → `swift build && swift test`.
2. **`macdoctor tree <caminho> --depth N`** (estilo Space Lens, em texto/JSON) → soma dos filhos == total do pai; confere com `du -sk`.
3. **Hardlinks e clones APFS** sem contagem dupla (`fileResourceIdentifierKey`) → teste com hardlink criado no teste.
4. **Espaço "purgeable" e snapshots locais do Time Machine** (`volumeAvailableCapacityForImportantUsageKey`, `tmutil listlocalsnapshots /`) → mostra por que o Finder e o `du` divergem.
4b. **`macdoctor system`** (M1b): diagnóstico somente leitura de "Dados do Sistema" (áreas fora de `$HOME`, snapshots, espaço não atribuído) com orientação textual de como liberar; nunca executa limpeza → teste de que `SystemArea` não converte para `Rule` e de que `Safety.validate` segue rejeitando `/Library`.
5. **`macdoctor cold <caminho> --days 180 --min-size 500MB`**: arquivos grandes e frios para sugerir ao NAS. Usar a data de último uso do Spotlight (`kMDItemLastUsedDate`), com mtime como alternativa; atime não é confiável no APFS → teste com arquivos de datas conhecidas.
6. **Mover para o NAS** (share SMB montado em `/Volumes/...`): `--dry-run` por padrão, `--apply` explícito, hash conferido → teste com diretório local simulando o NAS.
7. **Diagnóstico do sistema**: itens de login e LaunchAgents, pressão de memória/swap, status do SSD (`diskutil info`), saúde da bateria (IOKit) → cada um com saída JSON.
8. **App SwiftUI** (novo target) usando o mesmo `MacDoctorCore`. Distribuição fora da App Store, notarizada; precisa de Acesso Total ao Disco.

## Comandos

```
swift build
swift test
./scripts/build-app.sh            # monta dist/MacDoctor.app
swift run macdoctor diagnose [--json] [--rules arquivo.json]
swift run macdoctor cold <caminho> [--days N] [--min-size X] [--json]
swift run macdoctor dupes <caminho> [--min-size X] [--json]
swift run macdoctor trash-copy <cópia>... --keep <cópia que fica> [--apply] [--json]
swift run macdoctor archive <item>... --to <pasta> [--apply] [--json]
swift run macdoctor restore [<caminho|id>] [--apply] [--manifest arquivo] [--json]
swift run macdoctor trash <id-da-regra> [--apply] [--rules arquivo.json] [--json]
swift run macdoctor report [--json]
swift run macdoctor startup [--json]
swift run macdoctor memory [--json]
swift run macdoctor disks [--json]
swift run macdoctor battery [--json]
swift run macdoctor cpu [--json]
swift run macdoctor leftovers [--json]
swift run macdoctor rules validate [arquivo.json]
swift run macdoctor scan <caminho> [--json]
swift run macdoctor tree <caminho> [--depth N] [--json]
swift run macdoctor space [caminho] [--json]
swift run macdoctor system [--json]
swift run macdoctor volumes [--json]
```
