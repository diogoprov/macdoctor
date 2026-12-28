# Changelog estrutural

## 2026-12-05 10:11 America/Campo_Grande — git init e comando tree
- Repositório git iniciado (`main`, commit de base `ae213dc` com o esqueleto como estava). Trabalho do M1 no branch `m1-tree`.
- Novo `Sources/MacDoctorCore/Tree.swift` (`Tree.build`, `TreeNode`) e comando `macdoctor tree` em `Sources/macdoctor/main.swift`.
- Testes `TreeTests` em `Tests/MacDoctorCoreTests/MacDoctorCoreTests.swift`.
- Criada a pasta `logs/` com este arquivo e `DECISIONS.md`.

## 2026-12-05 10:52 America/Campo_Grande — LICENSE
- Adicionado `LICENSE` (Apache-2.0) na raiz; README, CLAUDE.md e ROADMAP atualizados.

## 2026-12-05 11:14 America/Campo_Grande — CI e SOURCES
- Adicionado `.github/workflows/ci.yml`.
- `docs/SOURCES.md` preenchido, com legenda de status (verificada/parcial/pendente).

## 2026-12-23 14:48 America/Campo_Grande — detector de sobras
- Novo `Sources/MacDoctorCore/Leftovers.swift` e comando `macdoctor leftovers` em `Sources/macdoctor/main.swift`; testes `LeftoverTests`; terceira tabela em `docs/SOURCES.md`.

## 2026-12-27 13:42 America/Campo_Grande — módulo de ações
- Novo módulo `Sources/MacDoctorActions/` (`Trash.swift`) e testes em `Tests/MacDoctorActionsTests/`; comando `macdoctor trash` em `Sources/macdoctor/main.swift`.

## 2026-12-27 14:23 America/Campo_Grande — arquivar e restaurar
- Novos `Sources/MacDoctorActions/Archive.swift` e `JSONLines.swift` (registro compartilhado com `Trash.swift`); testes em `Tests/MacDoctorActionsTests/ArchiveTests.swift`; comandos `archive` e `restore`.

## 2026-12-27 15:19 America/Campo_Grande — duplicados
- Novos `Sources/MacDoctorCore/Duplicates.swift` e `FileHash.swift` (o SHA-256 saiu de `Archive.swift` para ser usado pelos dois); comando `dupes`; testes em `Tests/MacDoctorCoreTests/DuplicatesTests.swift`.

## 2026-12-27 15:53 America/Campo_Grande — itens que iniciam sozinhos
- Novo `Sources/MacDoctorCore/Startup.swift`; comando `startup`; testes em `Tests/MacDoctorCoreTests/StartupTests.swift`.

## 2026-12-27 21:37 America/Campo_Grande — memória e swap
- Novo `Sources/MacDoctorCore/Memory.swift`; comando `memory`; testes em `Tests/MacDoctorCoreTests/MemoryTests.swift`.

## 2026-12-27 22:12 America/Campo_Grande — saúde dos discos
- Novo `Sources/MacDoctorCore/Disks.swift`; comando `disks`; testes em `Tests/MacDoctorCoreTests/DisksTests.swift`.

## 2026-12-27 22:31 America/Campo_Grande — saúde da bateria
- Novo `Sources/MacDoctorCore/Battery.swift`; comando `battery`; testes em `Tests/MacDoctorCoreTests/BatteryTests.swift`.

## 2026-12-27 22:58 America/Campo_Grande — uso do processador
- Novo `Sources/MacDoctorCore/CPU.swift`; comando `cpu`; testes em `Tests/MacDoctorCoreTests/CPUTests.swift`.

## 2026-12-28 08:39 America/Campo_Grande — app (M6)
- Novo alvo `MacDoctorApp` em `Sources/MacDoctorApp/`; novo `scripts/build-app.sh`; `dist/` no `.gitignore`.

## 2026-12-28 09:07 America/Campo_Grande — relatório único
- Novo `Sources/MacDoctorCore/Report.swift`; comando `report`; testes em `Tests/MacDoctorCoreTests/ReportTests.swift`.

## 2026-12-28 09:28 America/Campo_Grande — ícone do app
- Novo `Resources/AppIcon.icon`; `scripts/build-app.sh` compila e inclui o ícone.

## 2026-12-28 10:16 America/Campo_Grande — mapa do disco no app
- Novos `Sources/MacDoctorApp/MapView.swift` e `Treemap.swift`; novo alvo de testes `MacDoctorAppTests`.

## 2026-12-28 10:38 America/Campo_Grande — arquivos frios no app
- Novo `Sources/MacDoctorApp/ColdView.swift`; `ColdReport.narrowed` no motor.

## 2026-12-28 10:58 America/Campo_Grande — sobras de apps no app
- Novo `Sources/MacDoctorApp/LeftoversView.swift`; `Leftover.isSmall` no motor.

## 2026-12-28 13:01 America/Campo_Grande — duplicados no app
- Novo `Sources/MacDoctorApp/DuplicatesView.swift`; `DuplicateReport.narrowed` no motor.

## 2026-12-28 13:21 America/Campo_Grande — boas-vindas e acessibilidade no app
- Novo `Sources/MacDoctorApp/Welcome.swift` (boas-vindas, `Caution`, `announce`).

## 2026-12-28 13:30 America/Campo_Grande — duplicados pela Lixeira
- Novos `Sources/MacDoctorActions/TrashCopy.swift` e `Tests/MacDoctorActionsTests/TrashCopyTests.swift`; comando `trash-copy`. `TrashRecord` ganhou `keptPath` (opcional); `Duplicates.cloneID` virou público.

## 2026-12-28 14:00 America/Campo_Grande — app: revisar duplicados
- Novo `Sources/MacDoctorApp/CopyReviewView.swift`. `CopyPlan.selecting` e `DuplicateReport.removing` no motor e nas ações.

## 2026-12-28 14:42 America/Campo_Grande — documentos para a comunidade
- Novos `CONTRIBUTING.md`, `SECURITY.md`, `PRIVACY.md`, `.github/ISSUE_TEMPLATE/` e `.github/pull_request_template.md`.
