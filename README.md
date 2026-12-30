# MacDoctor

[![Estado do projeto: em desenvolvimento, ainda sem versão pública](https://www.repostatus.org/badges/latest/wip.svg)](https://www.repostatus.org/#wip)
[![CI](https://github.com/diogoprov/macdoctor/actions/workflows/ci.yml/badge.svg?branch=main)](https://github.com/diogoprov/macdoctor/actions/workflows/ci.yml)
[![CodeQL](https://github.com/diogoprov/macdoctor/actions/workflows/github-code-scanning/codeql/badge.svg?branch=main)](https://github.com/diogoprov/macdoctor/actions/workflows/github-code-scanning/codeql)
[![Cobertura dos testes](https://codecov.io/gh/diogoprov/macdoctor/graph/badge.svg?branch=main)](https://app.codecov.io/gh/diogoprov/macdoctor)
[![macOS 13 ou mais recente](https://img.shields.io/badge/macOS-13%2B-blue?logo=apple)](Package.swift)
[![Swift 5.9 ou mais recente](https://img.shields.io/badge/Swift-5.9%2B-F05138?logo=swift&logoColor=white)](Package.swift)
[![Licença: Apache-2.0](https://img.shields.io/github/license/diogoprov/macdoctor?label=licen%C3%A7a)](LICENSE)

Diagnóstico de disco para macOS, open source: mostra o que ocupa espaço, aponta pastas regeneráveis (caches, logs, builds) e sugere o que mover para um NAS. Tudo é **somente leitura**, menos quatro comandos, que só agem com `--apply` e depois de confirmação: `trash` manda para a Lixeira o conteúdo da pasta de uma regra; `trash-copy` manda para a Lixeira cópias idênticas a outra que fica; `archive` copia itens para outro volume, confere o SHA-256 e só então manda os originais para a Lixeira; `restore` traz de volta o que foi arquivado.

> Status: linha de comando e app em uso pelo autor; ainda sem versão publicada. Veja `docs/ROADMAP.md` para o roadmap.

## Uso

```
swift run macdoctor diagnose
swift run macdoctor diagnose --json
swift run macdoctor trash user-caches  # simula mandar para a Lixeira; --apply executa, com confirmação
swift run macdoctor cold ~/Documents --days 365 --min-size 1GB   # arquivos grandes sem uso
swift run macdoctor dupes ~/Documents --min-size 10MB   # arquivos com conteúdo idêntico
swift run macdoctor trash-copy ~/Downloads/a.pdf --keep ~/Documents/a.pdf   # simula; --apply manda a cópia para a Lixeira
swift run macdoctor archive ~/Movies/aula.mov --to /Volumes/NAS/arquivo   # simula; --apply arquiva
swift run macdoctor restore        # lista o que foi arquivado; com um item e --apply, traz de volta
swift run macdoctor startup        # o que apps instalaram para rodar sozinho, e quem assinou
swift run macdoctor memory         # se está faltando memória, swap e quem mais usa
swift run macdoctor disks          # saúde do SSD e de outros discos (SMART)
swift run macdoctor battery        # saúde da bateria, capacidade máxima e ciclos
swift run macdoctor cpu            # quem está usando o processador (mede por 3 segundos)
swift run macdoctor report         # resumo de tudo, sem caminhos nem nomes de arquivos
swift run macdoctor leftovers      # pastas de Application Support sem app instalado (só indício)
swift run macdoctor rules validate   # confere rules.json (ou um arquivo seu)
swift run macdoctor scan ~/Library/Caches
swift run macdoctor tree ~/Library --depth 2
swift run macdoctor tree ~/Library --depth 2 --json
swift run macdoctor space          # por que o Finder e o df mostram espaço livre diferente
swift run macdoctor space --json
swift run macdoctor system         # para onde vai "Dados do Sistema" (leva cerca de 15 a 30 segundos)
swift run macdoctor system --json
swift run macdoctor volumes        # discos internos, externos e de rede
```

**Pastas no iCloud:** Documentos e Mesa podem sincronizar com o iCloud. Arquivar algo delas tira o original também do iCloud e dos outros aparelhos; o `archive` avisa antes de pedir a confirmação.

**Antes de arquivar num NAS:** use uma pasta só para isso. Um serviço do NAS com acesso a ela (um assistente de IA, por exemplo) pode ler, alterar ou apagar os arquivos; deixe-o sem acesso. O `restore` percebe alterações pelo SHA-256, mas não as desfaz. Arquivar não é backup: depois de esvaziar a Lixeira, a cópia no NAS é a única. O `archive` ainda não foi testado num NAS real por SMB. Se o processo for encerrado à força, pode sobrar no destino um arquivo `.macdoctor-parcial-…`, que pode ser apagado.

Para não medir certas pastas (por exemplo, dados de pesquisa), liste-as em `~/.config/macdoctor/exclusions.txt`, uma por linha (`#` comenta, `~/` vale a pasta pessoal). `scan`, `tree`, `cold`, `dupes`, `trash`, `trash-copy`, `archive`, `diagnose` e `leftovers` pulam essas pastas e avisam quantas pularam; pedir a própria pasta excluída a mede normalmente. `system` não usa a lista.

```
# ~/.config/macdoctor/exclusions.txt
~/pesquisa/dados-brutos
/Volumes/Backup
```

Para ler pastas protegidas (Lixeira, Containers), conceda **Acesso Total ao Disco** ao Terminal em Ajustes do Sistema → Privacidade e Segurança.

## App (protótipo)

```
./scripts/build-app.sh
open dist/MacDoctor.app
```

Mostra o estado do Mac e um mapa do que ocupa espaço no disco, lista arquivos grandes e sem uso, arquivos duplicados e possíveis sobras de apps removidos, e manda caches, logs e cópias repetidas para a Lixeira, sempre com revisão e confirmação. Ainda não é notarizado: serve para uso no Mac em que foi montado. Para medir todas as pastas, dê Acesso Total ao Disco ao MacDoctor em Ajustes do Sistema > Privacidade e Segurança.

## Estrutura

- `Sources/MacDoctorCore`: motor (regras, validação de segurança, scanner).
- `Sources/MacDoctorCore/Resources/rules.json`: regras declarativas.
- `Sources/macdoctor`: CLI.
- `Sources/MacDoctorApp`: app com janelas (protótipo).
- `Resources/AppIcon.icon`: ícone do app (abre no Icon Composer, do Xcode).
- `docs/SOURCES.md`: como cada regra foi verificada (projeto clean-room).

## Contribuir, segurança e privacidade

- [CONTRIBUTING.md](CONTRIBUTING.md): como montar, testar e propor mudanças. Cada regra nova em `rules.json` precisa de uma entrada em `docs/SOURCES.md` explicando como foi verificada. Não use código nem listas de caminhos de apps comerciais.
- [SECURITY.md](SECURITY.md): como relatar uma falha em particular.
- [PRIVACY.md](PRIVACY.md): o que o MacDoctor lê e grava. Tudo fica no seu Mac, sem telemetria.

## Licença

[Apache License 2.0](LICENSE). Contribuições enviadas ao projeto entram sob a mesma licença (seção 5).
