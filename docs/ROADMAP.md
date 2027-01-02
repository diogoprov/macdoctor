# Roadmap do MacDoctor

Cada marco só termina quando o critério **Pronto quando** passa. Marque `[x]` ao concluir. Ordem recomendada: de cima para baixo.

## M0 — Fundação

- [x] `swift build` e `swift test` verdes no macOS
- [x] Conferir `macdoctor diagnose` contra `du -sk` nas pastas das regras
- [x] Preencher `docs/SOURCES.md` para as regras (como cada uma foi verificada); todas verificadas em 2026-12-20 (xcode-ios-device-support removida)
- [x] Escolher a licença (MIT ou Apache-2.0) e adicionar `LICENSE`
- [x] Integração contínua: workflow de GitHub Actions em runner macOS rodando build e testes
- [x] Confirmar que o nome "MacDoctor" não colide com projeto existente (ou renomear): mantido por decisão do autor; ver `logs/DECISIONS.md`

**Pronto quando:** CI verde num repositório novo e nenhuma regra com status "pendente".

## M1 — Motor de análise

- [x] `macdoctor tree <caminho> --depth N` (texto e `--json`), estilo Space Lens
- [x] Hardlinks e clones APFS sem contagem dupla (hardlinks contam uma vez; clones contam inteiros, como no `du`; ver `logs/DECISIONS.md`)
- [x] Espaço "purgeable" e snapshots locais do Time Machine no relatório (`macdoctor space`)
- [x] Varredura concorrente, com progresso e cancelamento
- [x] Lista de exclusões do usuário (arquivo de configuração em `~/.config/macdoctor/`)
- [x] Discos externos e de rede: `macdoctor volumes` lista os volumes montados (interno, externo, rede) com capacidade e uso; `tree` e `scan` em `/Volumes/...` não atravessam para outro volume e informam quando o volume é de rede (lento; identificador de arquivo pode faltar)

**Pronto quando:** soma dos filhos == total do pai; totais batem com `du -sk` (tolerância documentada); a versão concorrente dá o mesmo total que a sequencial e é mais rápida em `~/Library`; `tree` num volume externo bate com `du -skx` e não entra em outro volume montado dentro dele.

## M1b — Diagnóstico de "Dados do Sistema" (somente leitura)

Explica para onde foi o espaço que o scanner de `$HOME` não vê. Nunca gera ação de limpeza.

- [x] Tipo separado `SystemArea` (somente leitura), sem conversão para `Rule` e sem passar por nenhuma função de ação
- [x] Medir áreas de sistema legíveis sem privilégio (ex.: `/Library`, `/Applications`, `/opt/homebrew`; cada caminho verificado antes de entrar e registrado em `docs/SOURCES.md`)
- [x] Snapshots locais do Time Machine (`tmutil listlocalsnapshots /`) e espaço "purgeable": reaproveitar `Space.report` do M1, sem duplicar a medição
- [x] Uso do volume (ex.: `diskutil info /`) comparado com a soma do que o motor enxerga, mostrando a parte **não atribuída**
- [x] Para cada área: o que é, quem gerencia, e como liberar pelo método oficial (ajuste do macOS ou comando documentado), **em texto, sem executar** ("quem gerencia" entra no texto "o que é" quando a fonte diz; sem fonte, "sem orientação verificada")
- [x] Relatar com honestidade o que não pôde ser lido por falta de permissão
- [x] Comando `macdoctor system [--json]`

**Pronto quando:** o relatório mostra categorias + "não atribuído" e a soma fecha com o uso do volume; um teste garante que `SystemArea` não vira ação e que `Safety.validate` continua rejeitando `/Library` e qualquer caminho fora de `$HOME`.

## M2 — Regras

- [x] Esquema de regras com campo `version` e comando `macdoctor rules validate`
- [x] Regras de ferramentas de desenvolvedor (Homebrew, npm, pip e uv), cada uma verificada antes de entrar; regras aninhadas não contam duas vezes no total
- [x] Detector de sobras de apps removidos em `Application Support` (comparando com os apps instalados), sempre com risco `review` (`macdoctor leftovers`)
- [x] Conferir `macdoctor leftovers` num Mac real e completar, com fonte, a lista de pastas do macOS ignoradas
- [x] Teste automático: todo `id` de `rules.json` aparece em `docs/SOURCES.md` (e toda linha da tabela tem regra; áreas do `system` também)

**Pronto quando:** regras inválidas ou fora de `$HOME` são rejeitadas por teste; nenhuma regra nova sem fonte registrada.

## M3 — Ações seguras (Lixeira)

- [x] `macdoctor trash <id-da-regra>`: `--dry-run` por padrão, `--apply` explícito, usando `FileManager.trashItem`
- [x] Registro das ações em JSON (o que foi para a Lixeira, quando, tamanho)
- [x] Confirmação interativa e resumo antes de aplicar
- [x] Recusar qualquer item que a validação de segurança rejeite, mesmo se vier de um arquivo de regras externo

**Pronto quando:** testes com diretório simulando `$HOME` mostram que nada fora do alvo é tocado, e que sem `--apply` nenhum arquivo muda.

## M4 — Arquivar no NAS

- [x] `macdoctor cold <caminho> --days N --min-size X`: arquivos grandes e frios (a data mais recente entre o último uso do Spotlight e o mtime)
- [x] Ao mover, avisar sobre arquivos que só funcionam juntos (shapefile, biblioteca do EndNote) e mover pacotes inteiros
- [x] Verificar que o share SMB está montado e que há espaço livre no destino
- [x] Mover = copiar → conferir SHA-256 → só então mandar o original para a Lixeira
- [x] Manifesto JSON de tudo que foi movido e comando `restore`
- [x] Teste com diretório local simulando o NAS (incluindo falha no meio da cópia)
- [ ] Testar `archive` e `restore` no NAS real, por SMB: atributos do Mac, nomes com acento, conexão que cai no meio da cópia e aviso de volume de rede
- [x] NAS que também roda serviços: o NAS de uso previsto tem o OpenClaw (assistente de IA) instalado. Gravar só numa pasta de arquivo escolhida pelo usuário, nunca nas pastas do serviço; documentar que um serviço com acesso a essa pasta pode ler, alterar ou apagar os arquivos, e recomendar que ele fique sem acesso a ela
- [x] `macdoctor dupes <caminho> --min-size X`: arquivos duplicados, agrupados por tamanho e só então confirmados por SHA-256; somente leitura. Hardlinks do mesmo arquivo não contam como duplicados (apagar um não libera espaço); clones APFS também não, e são identificados por `ATTR_CMNEXT_CLONEID`
- [x] `archive`: avisar quando o item está numa pasta sincronizada com o iCloud (Documents e Desktop podem estar): mandar o original para a Lixeira o tira do iCloud e dos outros aparelhos
- [x] Duplicados só viram ação pelo fluxo do M3 (Lixeira, `--dry-run`), mantendo sempre uma cópia e passando por `Safety.validate`: `macdoctor trash-copy <cópia>... --keep <cópia que fica>`. Recusa cópias em bibliotecas do EndNote e do Zotero, repositórios git e pacotes

**Pronto quando:** uma cópia interrompida nunca apaga o original, e `restore` devolve os arquivos com hash idêntico; num teste com cópias, hardlinks e arquivos de mesmo tamanho e conteúdo diferente, `dupes` agrupa só as cópias reais.

## M5 — Diagnóstico do sistema

- [x] LaunchAgents e LaunchDaemons: `macdoctor startup` (os itens que os apps registram direto no macOS, por `SMAppService`, ficam de fora: não há forma documentada de listá-los)
- [x] Pressão de memória e swap: `macdoctor memory`
- [x] Status do SSD (`diskutil info`): `macdoctor disks`
- [x] Saúde da bateria: `macdoctor battery` (pelo `system_profiler`; ver `logs/DECISIONS.md`)
- [x] Processos que mais consomem CPU: `macdoctor cpu` (os que mais usam memória estão em `macdoctor memory`)
- [x] Saída `--json` para cada diagnóstico e relatório único `macdoctor report` (resumo sem caminhos nem nomes de arquivos; `system` fica de fora por ser demorado)

**Pronto quando:** cada diagnóstico tem teste com saída simulada (parsing) e tem comportamento definido quando o comando ou a permissão não está disponível.

## M5b — Integração com o OpenClaw (opcional)

O OpenClaw roda no NAS e recebe os diagnósticos do Mac. Ele lê e resume; nunca executa ações do MacDoctor. Depende do `macdoctor report` (M5).

- [ ] Etapa 1, o Mac envia: exemplo de script, fora do motor, que manda o resumo do `macdoctor report --json` ao webhook do OpenClaw (`POST /hooks/agent`, com token). O `macdoctor` em si continua sem acesso à rede
- [ ] Resumo sem nomes de arquivos nem caminhos pessoais por padrão (só categorias, tamanhos e contagens); mostrar o conteúdo antes do primeiro envio
- [ ] Token fora do repositório e do script; tráfego só por Tailscale ou túnel SSH
- [ ] Etapa 2, o OpenClaw consulta (só se a etapa 1 não bastar): Mac como "node" e uma skill que chama apenas comandos de leitura do `macdoctor`, com lista de comandos permitidos definida antes de conectar
- [ ] Documentar os riscos e como desligar a integração

**Pronto quando:** o resumo chega ao OpenClaw num teste real; sem configuração, nada é enviado; um teste mostra que o resumo não contém caminhos; na etapa 2, um comando fora da lista (inclusive `trash` e mover ao NAS) é recusado.

## M6 — App SwiftUI

- [x] Novo target (`MacDoctorApp`) usando o mesmo `MacDoctorCore`, sem duplicar lógica; `scripts/build-app.sh` monta o `.app` para uso local
- [x] Painel com disco, memória, processador, saúde dos discos e bateria
- [x] Lista de achados com nível de risco
- [x] Tela de mapa de disco (retângulos com área proporcional ao tamanho)
- [x] Tela de arquivos frios
- [x] Tela de sobras de apps (só lista; nada é apagado)
- [x] Tela de duplicados (só leitura; nada é apagado)
- [x] Mandar duplicados para a Lixeira pela tela, um grupo por vez, com o mesmo `TrashCopy`
- [ ] Tela de envio ao NAS
- [x] Fluxo de revisão antes de qualquer ação (lista, tamanho, caminho, botão "Mostrar no Finder")
- [x] Orientação de Acesso Total ao Disco no primeiro uso (depois, pelo menu Ajuda), além do aviso com botão quando uma pasta não pôde ser lida
- [x] Modos claro e escuro conferidos em todas as telas
- [x] Acessibilidade: estrutura para o VoiceOver (títulos, linhas agrupadas, botões com nome, avisos falados), ouvida pelo autor no Painel, Duplicados, Revisar e Mapa do disco
- [x] Design do ícone do app (perereca com estetoscópio, em `Resources/AppIcon.icon`): desenho original, sem semelhança com o de apps comerciais de limpeza; legível de 16 a 1024 px, nos modos claro e escuro; incluído no `.app` pelo `scripts/build-app.sh`

**Pronto quando:** tudo que o app faz é possível pela CLI e o app não contém regra de negócio própria.

## M7 — Distribuição

- [ ] Assinatura e notarização (conta Apple Developer)
- [ ] DMG ou instalador, com versão semântica e changelog
- [ ] Mecanismo de atualização (avaliar Sparkle)
- [ ] Avaliar Homebrew cask
- [x] Política de privacidade: tudo local, sem telemetria (`PRIVACY.md`)

**Pronto quando:** instalação limpa em outro Mac abre sem aviso do Gatekeeper.

## M8 — Comunidade

- [x] `CONTRIBUTING.md` (regra nova exige fonte; sem código nem listas de apps comerciais)
- [x] Modelos de issue e de pull request
- [x] Documento de segurança (`SECURITY.md`); as decisões ficam em `logs/DECISIONS.md`
- [x] Badges no README e cobertura dos testes no Codecov, enviada pelo CI

## Comparativo com apps similares

Levantamento de 2026-12-05, feito **só a partir das páginas oficiais** de cada produto (site, README do GitHub). Nenhum código foi lido e nenhuma lista de caminhos foi copiada (regra clean-room). "—" = a página oficial não informa; não é o mesmo que "não tem". Os pagos escolhidos são os dois mais conhecidos: CleanMyMac e DaisyDisk. Para o MacDoctor, a tabela indica o marco do roadmap em que cada função entra.

| | MacDoctor | OnyX | Pearcleaner | AppCleaner | CleanMyMac | DaisyDisk |
|---|---|---|---|---|---|---|
| Preço | grátis | grátis (doação) | grátis | grátis (doação) | pago, "a partir de US$ 3,33/mês" | US$ 9,99, pagamento único |
| Código aberto | sim, Apache-2.0 | — | código disponível, Apache-2.0 + Commons Clause (proíbe uso comercial) | — | — | — |
| Mapa de uso do disco | texto/JSON (M1, pronto); discos externos e de rede (M1); gráfico (M6) | — | — | — | — | sim (anéis), inclusive discos externos, de rede e nuvem |
| Explica "Dados do Sistema" e snapshots | M1b (só diagnóstico) | — | — | — | — | sim, mostra "System Data" e gerencia snapshots |
| Limpeza de caches/logs | sugere (regras); Lixeira no M3 | sim | — | — | sim | — |
| Desinstalar apps com sobras | só detecta sobras, com `review` (M2) | sim | sim (função principal) | sim (função principal) | sim | — |
| Manutenção do sistema (scripts, índices) | fora de escopo | sim (função principal) | — | — | sim ("Smart Care") | — |
| Malware | fora de escopo | — | — | — | sim | — |
| Arquivos grandes/antigos | M4 (`cold`, com data de último uso do Spotlight); duplicados (M4, `dupes`) | — | — | — | sim, também duplicados | — |
| **Mover arquivos frios para o NAS** com conferência de hash | **M4** | — | — | — | — | — |
| Como apaga | nunca sozinho; Lixeira com `--dry-run` por padrão (M3) | — | — | lista para revisar e depois apaga | — | revisão manual; apaga **permanentemente** |
| Linha de comando | sim (é a base) | — | sim | — | — | — |
| Helper privilegiado / `sudo` | não (fora de escopo) | — | sim, para pastas do sistema | — | — | pode escanear como administrador |
| Distribuição | código-fonte; app notarizado no M7 | DMG direto | GitHub e Homebrew | ZIP direto | DMG direto, notarizado | Mac App Store e download direto |
| macOS mínimo | 13 | uma versão para cada macOS (5.1.3 para macOS 27, só Apple Silicon) | 13 | 10.10 ou mais novo, conforme a versão | 11 | 10.13 |
| Observação | — | — | README diz que o desenvolvimento está pausado desde o fim de 2025 | — | página de compra não pôde ser lida; modelo de cobrança não confirmado | — |

**Onde o MacDoctor se diferencia:** código aberto com licença permissiva (Pearcleaner proíbe uso comercial); motor somente leitura e auditável, com regras declarativas e fonte registrada por regra (`docs/SOURCES.md`); nada é apagado de forma permanente, só via Lixeira; sem helper privilegiado; CLI com saída JSON; e o fluxo de arquivar no NAS com hash conferido, que nenhum dos cinco anuncia.

**O que os outros fazem e o MacDoctor não planeja:** manutenção do sistema (OnyX), malware e otimização de memória (CleanMyMac; ver "Fora de escopo"), desinstalador completo (AppCleaner, Pearcleaner). O MacDoctor só detecta sobras de apps, sempre com risco `review`.

**Ideias vindas do comparativo** (só da descrição pública, não da implementação), incluídas no roadmap em 2026-12-06 (ver `logs/DECISIONS.md`): mapa de disco com discos externos e de rede, inspirado no DaisyDisk (M1); detecção de arquivos duplicados, inspirada no CleanMyMac (M4).

**Fontes abertas:** <https://www.titanium-software.fr/en/onyx.html> · <https://github.com/alienator88/Pearcleaner> (só o README) · <https://freemacsoft.net/appcleaner/> · <https://macpaw.com/cleanmymac> (a página de compra, <https://macpaw.com/store/cleanmymac>, retornou HTTP 403) · <https://daisydiskapp.com/>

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
| Arquivo alterado ou apagado no NAS depois da cópia, por outro serviço (ex.: OpenClaw) | Pasta de arquivo sem acesso para o serviço; `restore` confere o SHA-256 do manifesto e avisa se não bater |
| Assistente de IA com acesso ao Mac (M5b) | Etapa 1 só envia, sem dar acesso ao Mac; na etapa 2, lista de comandos só de leitura, porque o padrão do OpenClaw para nodes é executar sem perguntar |
| Contaminação do clean-room | Proibido olhar código ou listas de apps comerciais; `SOURCES.md` obrigatório |
