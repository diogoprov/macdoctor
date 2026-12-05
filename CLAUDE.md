# MacDoctor — instruções para o Claude Code

App open source (Swift) para diagnosticar o Mac, apontar pastas para apagar e sugerir arquivos para mover ao NAS.
Alvo: macOS 13+ (desenvolvido em macOS Tahoe, Apple Silicon). Licença: a definir (MIT ou Apache-2.0).

## Estado atual

O esqueleto foi escrito **sem compilar** (autor sem toolchain Swift). **Primeira tarefa:**

1. `swift build` → corrigir erros de compilação.
2. `swift test` → todos os testes verdes.
3. `swift run macdoctor diagnose` → conferir os tamanhos com `du -sk` (tolerância: mesma ordem de grandeza; `du` e o espaço alocado do APFS divergem um pouco).

Não adicione funcionalidades antes disso.

## Regras inegociáveis

**Clean-room.** Este projeto não pode derivar de nenhum app comercial de limpeza.
- Não decompile, não leia código nem copie listas de caminhos de apps comerciais (CleanMyMac etc.).
- Cada regra em `Sources/MacDoctorCore/Resources/rules.json` precisa de uma linha em `docs/SOURCES.md` dizendo **como foi verificada** (documentação da Apple, `du`, `fs_usage`, `tmutil`, observação própria). Não invente fontes nem URLs; se não foi verificada, marque como pendente.

**Segurança.**
- O motor é somente leitura. Nenhuma função do `MacDoctorCore` apaga, move ou escreve em pastas do usuário.
- Todo caminho passa por `Safety.validate` (dentro de `$HOME`, fora das pastas protegidas, symlinks resolvidos).
- Quando houver ações: padrão é `--dry-run`; apagar = `FileManager.trashItem` (Lixeira), nunca `removeItem`; mover ao NAS = copiar → conferir SHA-256 → só então mandar o original à Lixeira.
- Sem helper privilegiado nem `sudo` no MVP.

**Simplicidade.** Sem dependências externas, sem abstrações para uso único, Swift 5 language mode. Cada mudança deve ser rastreável a um item do roadmap.

## Roadmap (cada item tem um critério de verificação)

Versão completa, com marcos M0–M8, critérios e riscos: `docs/ROADMAP.md`. Resumo:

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
swift run macdoctor diagnose [--json] [--rules arquivo.json]
swift run macdoctor scan <caminho> [--json]
```
