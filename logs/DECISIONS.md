# Decisões

## 2026-12-05 10:11 America/Campo_Grande — M0: build e diagnose verificados sem mudança de código
- `swift build` e `swift test` (8 testes) passaram de primeira com Swift 6.4.2 (modo Swift 5), sem warnings.
- `diagnose` vs `du -sk`: razão 1,000–1,001 em todas as pastas legíveis. A diferença de ~0,1% em `~/Library/Caches` vem de hardlinks (o `du` conta cada inode uma vez; o scanner ainda não) e de cache mudando entre as medições.
- `~/.Trash` e `~/Library/Application Support/MobileSync/Backup` aparecem como "Zero KB" sem Acesso Total ao Disco (o `du` também recebe "Operation not permitted"). Mostrar como ilegível fica para depois; não foi corrigido.

## 2026-12-05 10:11 America/Campo_Grande — tree: sem Safety.validate e com nó "(arquivos)"
- **Caminho:** `tree` aceita qualquer caminho, como o `scan`, porque só mede (somente leitura) e um mapa de disco precisa ver `~/Documents`, `~/Pictures` etc. `Safety.validate` continua obrigatório para regras e para qualquer ação futura (M3/M4). Rejeitado: validação completa (o mapa ficaria cego às pastas grandes do usuário) e uma checagem nova "só dentro de `$HOME`" (abstração extra sem ganho de segurança para leitura). Decisão do autor.
- **Arquivos:** cada pasta lista as subpastas mais um nó `(arquivos)` com a soma dos arquivos soltos, para que a soma dos filhos feche exatamente com o pai sem listar milhares de arquivos. Rejeitado: listar cada arquivo.
- **Profundidade:** abaixo de `--depth`, cada pasta é somada inteira com `Scanner.size`, então o total da raiz é igual ao de `scan` (testado). Padrão `--depth 1`.
- **Verificação (2026-12-05):** soma dos filhos == pai em todos os nós de `~/Library/Logs`, `~/Downloads` e `~/Library/Caches` (depth 2). Totais vs `du -sk`: 1,0000; 1,0000; 1,0010. As únicas subpastas com diferença >1% (`Caches/GeoServices`, `Caches/com.teamviewer.TeamViewer`) têm hardlinks (42 e 30 arquivos), que ficam para o item 3 do roadmap. Tolerância: igualdade exata sem hardlinks; com hardlinks, o tree superestima até o item 3.

## 2026-12-05 10:34 America/Campo_Grande — tree: correções do code-review
- `TreeNode.path` passou a ser opcional: `nil` no nó `(arquivos)`, que não é pasta real. Antes ele repetia o caminho do pai no JSON e podia ser confundido com uma pasta chamada "(arquivos)".
- Entradas cujos metadados falham contam como ilegíveis da própria pasta, não do nó `(arquivos)`. A invariante "soma dos filhos == pai" vale para `bytes` e `fileCount`; `unreadable` do pai pode ser maior que a soma dos filhos.
- Texto marca `[N ilegíveis]` em cada nó, para que uma pasta bloqueada não pareça vazia ("Zero KB"). Teste novo com pasta `chmod 000`.
- A raiz do `tree` é resolvida com `realpath`: um symlink para pasta era medido como vazio. Não se usa `URL.resolvingSymlinksInPath()` porque ele remove o `/private` de `/private/tmp`, e o caminho da raiz ficaria diferente do caminho dos filhos. O `scan` continua sem essa correção (fora do item 2).
- Esclarecimento: o `scan` já aceitava qualquer caminho antes desta mudança; a ressalva no CLAUDE.md registra uma prática existente e a estende ao `tree`.
- Unidades: o texto usa `ByteCountFormatter` (KB decimal, 1000 bytes); `du -sk` usa KiB (1024 bytes). Para comparar, use `--json` (bytes) dividido por 1024.
- Adiado para o item 3: unificar o laço do `Tree` com o do `Scanner.size`. Quando houver deduplicação de hardlinks, ela precisa ser feita uma vez para a árvore inteira, ou a soma dos filhos deixará de fechar com o pai.

## 2026-12-05 10:52 America/Campo_Grande — Licença Apache-2.0 e repositório público
- Escolhida a Apache-2.0 em vez da MIT, por decisão do autor: concessão explícita de patentes pelos contribuidores, termos de contribuição definidos (seção 5, útil para a regra clean-room), cláusula que não concede uso do nome/marca, e é a licença do Swift. Custo aceito: texto mais longo, arquivo `NOTICE` e marcação de arquivos modificados para quem redistribui; incompatível com GPLv2 (irrelevante para o projeto).
- Texto obtido da API de licenças do GitHub (`gh api licenses/apache-2.0`), sem alteração. Não foi criado arquivo `NOTICE`.
- Repositório `diogoprov/macdoctor` tornado público após a licença.

## 2026-12-05 11:14 America/Campo_Grande — M0: SOURCES.md, CI e checagem do nome
- **SOURCES.md:** só entrou o que foi conferido de fato (páginas abertas, `man`/`help` das ferramentas, `du`). Resultado: 6 verificadas, 3 parciais (user-logs, xcode-derived-data, trash), 1 pendente (xcode-ios-device-support: pasta ausente neste Mac e sem doc oficial). Criado o status `parcial` para não promover a "verificada" uma regra cujo risco não tem fonte. Páginas de ajuda do Xcode e do Manual de Uso do Mac não puderam ser lidas (exigem JavaScript ou redirecionam); não foram citadas como lidas. Fontes de terceiros (blogs, apps de limpeza) foram excluídas de propósito.
- O critério do M0 ("nenhuma regra pendente") ainda não fecha: falta decidir se user-logs, xcode-derived-data e trash mudam de risco ou ganham fonte, e se xcode-ios-device-support sai das regras.
- **CI:** `.github/workflows/ci.yml`, runner `macos-15`, `swift build` + `swift test` em push no main e em pull requests; permissão só de leitura. Ainda não rodou no GitHub (precisa de push).
- **Nome:** busca em 2026-12-05. GitHub (`gh search repos macdoctor`): pelo menos 8 repositórios chamados MacDoctor, vários com o mesmo propósito (limpeza/diagnóstico de disco no macOS, criados em 2026), por exemplo alanqoudif/macdoctor, androidshashi/macdoctor, cpea2506/MacDoctor, magido87/Macdoctor (com tap Homebrew). Web: nenhum app "MacDoctor" atual na Mac App Store encontrado; registros de marca "MAC DOCTOR"/"MACDOCTOR" nos EUA aparecem como cancelado (2007) e abandonado (1994) segundo trademarks.justia.com (não conferido direto no USPTO). Não verificado: diretrizes da Apple sobre uso de "Mac" em nome de produto. Conclusão: não há impedimento legal encontrado, mas há colisão prática de nome. Renomear é decisão do autor; item do M0 continua aberto.

## 2026-12-05 18:40 America/Campo_Grande — Item 3: hardlinks contam uma vez; clones APFS contam inteiros
- **Hardlinks:** `Scanner` e `Tree` guardam o `fileResourceIdentifierKey` de cada arquivo regular num único conjunto por varredura e ignoram o arquivo se o identificador já apareceu (bytes e contagem de arquivos). Conferido antes: hardlinks devolvem o mesmo identificador (NSData de 16 bytes); arquivo sem identificador conta sempre.
- **Uma vez para a árvore inteira:** o `Tree` passa o mesmo conjunto para todas as pastas e para o `Scanner` abaixo da profundidade pedida. Assim, um arquivo com links em duas pastas conta só na primeira visitada (ordem de `contentsOfDirectory`) e a soma dos filhos continua igual ao pai. Rejeitado: deduplicar por pasta (quebraria a invariante e o total da raiz).
- **Clones APFS:** um clone (`cp -c`) tem identificador próprio e conta inteiro, como no `du`, embora compartilhe blocos. Não há chave pública simples para blocos compartilhados; medir isso fica fora do item 3. Consequência: o total pode passar do espaço realmente ocupado quando há clones.
- **Verificação (2026-12-05):** `scan` e `tree --depth 2` vs `du -sk`: razão 1,0000 em `~/Library/Caches` (antes 1,0010), `Caches/GeoServices` (antes >1%), `~/Library/Logs` e `~/Downloads`. `Caches/com.teamviewer.TeamViewer` estava vazia nesta data. A tolerância vira igualdade exata (fora clones e pastas que mudam durante a medição).
- **Custo:** o conjunto guarda um identificador por arquivo. `tree ~/Library --depth 1` (671 416 arquivos): 20 s e 162 MB de memória máxima. Alternativa adiada: guardar só arquivos com mais de um link (exige `lstat` por arquivo); reavaliar na varredura concorrente do M1.

## 2026-12-06 14:19 America/Campo_Grande — Roadmap: discos externos/de rede (M1) e duplicados (M4)
- Por decisão do autor, as duas ideias do comparativo entram no roadmap. A origem é só a descrição pública do DaisyDisk e do CleanMyMac; nada de implementação foi consultado (clean-room).
- **Discos externos e de rede → M1** (motor de análise). O `tree` já aceita qualquer caminho; falta listar volumes (`macdoctor volumes`), não atravessar para outro volume montado (critério: bater com `du -skx`) e avisar quando o volume é de rede. Liga-se ao M4: ajuda a ver o que já está no NAS antes de mover.
- **Duplicados → M4**, junto do `cold`, porque é outra forma de achar espaço em arquivos do usuário. Detecção somente leitura (tamanho, depois SHA-256). Hardlinks não contam como duplicados (o item 3 já identifica hardlinks). Clones APFS liberam pouco espaço ao ser apagados; como detectá-los ainda precisa ser verificado antes da implementação. Remoção só pelo fluxo do M3, mantendo uma cópia.
- **Em aberto:** muitos duplicados devem estar em pastas protegidas (`~/Documents`, `~/Desktop`), que `Safety.validate` rejeita. Para essas, o `dupes` só pode sugerir; decidir na implementação se isso basta. A regra de segurança não muda por causa deste item.

## 2026-12-20 09:39 America/Campo_Grande — Item 4: `macdoctor space` (purgeable e snapshots locais)
- **Comando próprio** (`macdoctor space [caminho] [--json]`, volume de inicialização por padrão), por decisão do autor, em vez de um bloco no `diagnose`: o assunto é o volume, não as regras.
- **Purgeable** = `volumeAvailableCapacityForImportantUsageKey` − `volumeAvailableCapacityKey`, nunca negativo. Verificado em 2026-12-20 no volume de inicialização: o primeiro bate com o espaço livre que o Finder informa (`osascript ... free space of startup disk`; diferença de 135 KB entre leituras) e o segundo bate em bytes com o `df -k /`. Diferença observada: 46,5 GB.
- **Snapshots locais:** lista de `tmutil listlocalsnapshots <volume>` (só lista). O tamanho de cada snapshot não é informado: `tmutil` e `diskutil apfs listSnapshots` não mostram tamanho sem privilégio, e não há `sudo` no MVP. Se o `tmutil` falhar, o relatório diz que não conseguiu listar (`snapshotsError`), em vez de mostrar "nenhum".
- **Texto ao usuário:** cita só o que foi observado (os snapshots do Time Machine aparecem como "Purgeable: Yes" no `diskutil apfs listSnapshots /System/Volumes/Data`). Não afirma que caches do sistema entram no purgeable: não verificado.
- **M1b:** o item de snapshots/purgeable do `macdoctor system` deve reaproveitar `Space.report`, sem duplicar a medição (anotado no ROADMAP).
- Rodar `tmutil` a partir do `MacDoctorCore` mantém o motor somente leitura: `listlocalsnapshots` só lista.

## 2026-12-20 10:09 America/Campo_Grande — M0 fechado: nome mantido e regras parciais resolvidas
- **Nome:** "MacDoctor" fica, por decisão do autor, apesar dos outros repositórios com o mesmo nome no GitHub (busca de 2026-12-05). Não foi achada marca registrada ativa.
- **user-logs:** risco `regenerable` → `review` (ação `trash` mantida). A Apple só documenta o que a pasta guarda; nada diz que apagar é seguro. Rejeitado: procurar fonte para manter `regenerable`.
- **xcode-derived-data:** continua `regenerable`/`trash`. A ajuda do Xcode, lida no navegador (exige JavaScript), diz que a pasta "can be re-created at any time from your source files". Nota da regra ajustada ao que a página diz.
- **trash:** verificada por observação própria com `FileManager.trashItem`, que devolveu um caminho em `~/.Trash/`. Só um arquivo de teste foi criado e removido.
- **xcode-ios-device-support:** removida do `rules.json`, por decisão do autor: a pasta não existe neste Mac e nenhuma fonte oficial foi achada. Pode voltar com fonte.
- Com isso o critério do M0 ("CI verde e nenhuma regra pendente") passa.

## 2026-12-20 10:47 America/Campo_Grande — Item 4b: `macdoctor system` (M1b)
- **Dois níveis.** (1) Container APFS do `/`: uso de cada volume (`diskutil info -plist /` para achar o container; `diskutil apfs list -plist` para os volumes), mais "fora dos volumes" (uso do container − soma dos volumes, ~0,2 GB), para que a soma feche. (2) Volume de dados (papel "Data"): áreas medidas + "não atribuído" (uso do volume − soma das áreas), que por construção fecha com o uso do volume.
- **Áreas:** `/Users`, `/Applications`, `/Library`, `/System/Volumes/Data/System`, `/usr/local`, `/opt`, `/private/var`. Todas ficam no volume de dados e não se sobrepõem. Escolhidas porque têm fonte para o texto "o que é" (guia de sistema de arquivos da Apple, `man hier`, `/usr/share/firmlinks`, `brew`). `/private/tmp`, `/private/etc`, `.Spotlight-V100`, `.DocumentRevisions-V100` e outras ficam em "não atribuído".
- **Orientação "como liberar"** só onde há fonte lida: apps (Apple Support 102610), snapshots (Apple Support 102154), Homebrew (`brew help cleanup`), `/System` ("não modificar", guia da Apple). Nas demais, o comando diz "sem orientação verificada". Fóruns e blogs não foram usados.
- **"Quem gerencia"** não virou campo separado: entra no texto "o que é" quando a fonte diz. Rejeitado: escrever "gerenciado pelo macOS" sem fonte.
- **Segurança:** `SystemArea` é um tipo separado de `Rule`, sem risco nem ação; teste garante que `Safety.validate` rejeita todas as áreas e `/Library`. O comando roda `diskutil` e `tmutil` só para listar.
- **Memória (adiado no item 3):** o conjunto de hardlinks passa a guardar só arquivos com `linkCountKey` > 1. `macdoctor system` mede `/Users` inteira (566 GB) em 77 s com 44 MB de memória máxima; antes, só `~/Library` usava 162 MB.
- **Verificação (2026-12-20):** cada área vs `du -sk`: razão 0,9999–1,0000. Container: volumes + fora dos volumes = uso do container (837,40 GB). Volume de dados: áreas + não atribuído = 807,96 GB. Não atribuído: 84,9 GB, dos quais até 47,1 GB são purgeable.

## 2026-12-20 13:51 America/Campo_Grande — M1: varredura concorrente, com progresso e cancelamento
- **Como:** uma pilha de pastas compartilhada; cada trabalhador pega uma pasta, soma os arquivos dela e empilha as subpastas. Rejeitado: dividir por subpasta de primeiro nível, porque em `~/Library` uma subpasta (`Application Support`) tem a maior parte dos arquivos e os outros trabalhadores ficariam parados. Um só caminho de código: `workers: 1` é a varredura sequencial; o `FileManager.enumerator` antigo saiu, para não manter duas implementações.
- **Hardlinks:** o conjunto passou a ser uma classe com trava (`LinkSet`), compartilhada entre trabalhadores e entre as pastas de uma árvore. Um arquivo com hardlinks em duas pastas continua contando uma vez; qual das pastas fica com ele pode variar entre execuções, mas a soma dos filhos continua igual ao total do pai.
- **Trabalhadores:** um por núcleo (`activeProcessorCount`, 18 neste Mac). Medido em `~/Library` (137 GB, 675 mil arquivos, cache aquecido): 1 → 10,3 s e 37 MB; 4 → 4,8 s; 8 → 4,5 s; 12 → 4,1 s; 18 → 3,8 s e 76 MB; 32 → igual a 18. A versão antiga (sequencial, enumerator) levava 9,1–9,8 s com 17 MB.
- **Memória:** sem `autoreleasepool` por pasta, a varredura concorrente chegou a 589 MB, porque as threads do GCD só esvaziam o pool no fim. Com o pool, 76–78 MB.
- **Cancelamento e progresso:** `ScanProgress` (seguro entre threads) acumula bytes e arquivos e pode ser cancelado; a varredura cancelada devolve o que contou até ali. No CLI, `scan`, `tree` e `system` mostram o progresso no stderr só num terminal; o primeiro Ctrl-C interrompe e imprime os totais marcados como parciais (código de saída 130), o segundo sai na hora. Erro encontrado: liberar um timer do `DispatchSource` nunca ativado encerra o processo (SIGTRAP), então o timer só é criado num terminal.
- **Verificação (2026-12-20):** testes novos comparam `workers: 1` e `workers: 8` (scan e tree em quatro profundidades, com hardlink e symlink), progresso igual ao resultado e cancelamento antes e no meio; 30 repetições e Thread Sanitizer sem alerta. Contra `du -sk`: `~/Library/Caches`, `~/Library/Logs`, `~/Downloads`, `/Applications` e `/opt` dão razão 1,0000. `~/Library` inteira dá 0,9971, igual à versão antiga (as duas diferem em 56 KB, arquivos mudando entre execuções); a diferença com o `du` já existia e não foi investigada aqui. `macdoctor system`: 77 s → 16 s (112 MB), e áreas + não atribuído continuam fechando com o volume de dados.

## 2026-12-20 14:04 America/Campo_Grande — M1: `macdoctor volumes` e fronteira de volume no `scan`/`tree`
- **Fronteira:** `scan` e `tree` não entram em outro volume montado dentro do caminho, como `du -x`. A subpasta é pulada quando o `volumeIdentifierKey` dela difere do da raiz (sem identificador de um dos lados, a pasta é medida). Para medir o volume de dentro, passa-se o ponto de montagem dele. Pasta pulada não é contada nem relatada, como no `du -x`.
- **Regressão achada e corrigida:** a varredura concorrente do PR #8 (lista com `contentsOfDirectory`) atravessava montagens; o `FileManager.enumerator` antigo não atravessava (verificado: numa pasta com imagem montada dentro, `du -sk` 320 KB, `du -skx` 20 KB, versão antiga 20 KB). O `tree` já atravessava antes, nas pastas que lista. Os testes novos falham com a checagem desligada.
- **`macdoctor volumes`:** volumes visíveis no Finder (`mountedVolumeURLs` com `skipHiddenVolumes`), com tipo (rede se não for local; interno só se o sistema disser que é interno; senão externo), formato, total e livre (iguais ao `df -k`, conferido byte a byte em `/`). "Ocupado" = total − livre, explicado na saída: no APFS os volumes de um container dividem o espaço. Rejeitado: `statfs` para o uso por volume, porque `f_blocks − f_bfree` dá o uso do container (810 GB em `/`), não o "Used" do `df` (13 GB).
- **Rede:** `scan` e `tree` avisam no stderr quando o volume não é local ("a medição passa pela rede e pode demorar"). Não afirmamos que falta identificador de arquivo em SMB: não verificado. **Pendente:** testar com o NAS montado (tipo "rede" e o aviso).
- **Verificação (2026-12-20):** imagem APFS montada em `/Volumes/MDExterno` (tipo "externo" no `volumes`) com pastas e um hardlink: `scan` e `tree --depth 3` = `du -skx` = 11.412 KB; soma dos filhos == pai em todos os nós. Montar uma imagem dentro de um volume externo montado pelo usuário dá "Permissão negada" sem privilégio, então a parte "não entra em outro volume" é testada com a imagem montada numa pasta do volume de dados (teste automático, pulado se o `hdiutil` falhar). `~/Library`: 3,8 s → 3,9–4,7 s com a chave a mais. `macdoctor system`: áreas iguais às de antes (diferenças de arquivos em uso) e a soma continua fechando.

## 2026-12-20 14:15 America/Campo_Grande — M1: lista de exclusões do usuário
- **Formato:** `~/.config/macdoctor/exclusions.txt`, texto com um caminho por linha; `#` comenta, `~/` vale a pasta pessoal. Rejeitado: JSON (mais difícil de editar à mão para uma lista simples) e padrões com curinga (sem pedido; pasta inteira basta). Arquivo ausente = nenhuma exclusão. Linha relativa ou pasta inexistente é avisada no stderr e ignorada, sem abortar.
- **Comparação por caminho real** (`realpath` na carga). `contentsOfDirectory` devolve caminhos já resolvidos mesmo com a raiz escrita como `/var/...` (teste registra isso); no `diagnose`, o caminho da regra passa por `realpath` antes de comparar, porque `Safety.validate` usa `resolvingSymlinksInPath`, que tira o `/private`.
- **Alcance:** `scan`, `tree` e `diagnose` pulam a pasta listada e tudo abaixo dela; `diagnose` omite regras que apontam para dentro de uma pasta excluída. Pedir explicitamente a própria pasta excluída a mede (mesma regra dos volumes). `system` **não** usa a lista: ele contabiliza o volume, e pular pastas inflaria o "não atribuído".
- **Transparência:** `ScanResult` e `TreeNode` ganharam `excluded` (pastas puladas); o texto avisa quantas foram puladas e que o total não as inclui, e o `tree` marca os nós. O conteúdo excluído não é medido (medir anularia o propósito, p. ex. uma pasta lenta).
- **Verificação (2026-12-20):** 7 testes novos (formato, scan com 1 e 8 trabalhadores, raiz excluída medida, raiz via symlink, tree em quatro profundidades com soma dos filhos == pai, diagnose). CLI de ponta a ponta com pasta pessoal falsa (`CFFIXED_USER_HOME`, para não criar arquivo na pasta pessoal real): avisos das linhas ruins, `tree` marcado, regra de caches omitida no `diagnose`, pasta restante == `du -sk`. Tempo em `~/Library` sem lista igual ao do `main` (comparação lado a lado: 4,4–5,2 s vs 4,8–5,2 s).

## 2026-12-20 14:27 America/Campo_Grande — M2: esquema versionado, `rules validate` e teste de fontes
- **Formato:** `rules.json` passa a ser `{"version": 1, "rules": [...]}`. A versão é lida antes do resto, para que um arquivo de versão futura dê "versão não suportada" e não um erro de campo desconhecido. Rejeitado: aceitar também a lista solta antiga, porque o único arquivo existente é o do pacote (convertido neste commit, mesmo conteúdo).
- **Validação:** `RuleSet.validate` lista todos os problemas (formato, versão, id repetido, id ou título vazio, caminho fora da pasta pessoal ou protegido); `RuleSet.load` lança o primeiro. `macdoctor rules validate [arquivo]` usa a lista completa e sai com código 1 se houver problema; sem argumento, confere as regras do pacote.
- **Teste de fontes (`SourcesTests`):** lê `docs/SOURCES.md` e exige uma linha por regra e nenhuma linha de regra que não exista mais; exige também uma linha por área de `SystemDiagnosis.areas`. Não exige status `verificada`: o CLAUDE.md permite regra `pendente`, desde que marcada. Conferido que o teste falha ao tirar a linha de `trash` e ao acrescentar uma linha sem regra.
- **Verificação (2026-12-20):** 49 testes (8 novos). `rules validate` testado com o arquivo do pacote (OK, 8 regras), com quatro problemas no mesmo arquivo (os quatro listados), versão 2, lista solta e risco desconhecido (`rules[0].risk: valor inválido`). As 8 regras convertidas são idênticas às do `main` (comparação do JSON); `diagnose` roda com elas.

## 2026-12-20 15:11 America/Campo_Grande — M2: regras de Homebrew, npm, pip e uv
- **Quais:** as ferramentas com cache neste Mac (`command -v`): Homebrew 7.0.21, npm 11.20.0, pip 26.2.1 e uv 0.13.6. O uv não estava no exemplo do roadmap, mas é o gerenciador de Python do autor e o maior cache (17 GB). Caminho de cada uma pelo próprio comando (`brew --cache`, `npm config get cache`, `pip3 cache dir`, `uv cache dir`).
- **Risco e ação, pela fonte de cada uma:** Homebrew `regenerable`/`trash` (a ajuda do `brew cleanup` indica apagar o cache inteiro); npm, pip e uv `regenerable`/`inspect`, com o comando oficial na nota, porque a documentação manda limpar pelo próprio programa (npm: acessar o cache pelo npm; pip: estrutura interna; uv: "it's never safe to modify the cache directly"). Rejeitado: `trash` para o uv.
- **npm:** a regra aponta para `~/.npm/_cacache` (onde a ajuda diz que ficam os dados do cache), não para `~/.npm`, que também tem `_logs` e `_npx`.
- **pip:** o site da documentação mostrou uma verificação anti-bot, que não foi contornada; o mesmo texto foi lido no repositório oficial `pypa/pip` (`docs/html/topics/caching.md`).
- **Aninhamento:** os caches do Homebrew e do pip ficam dentro de `~/Library/Caches` (regra user-caches), e o "Total analisado" os somava duas vezes. `Finding.insideRuleID` aponta o achado mais próximo que contém o outro, e `Diagnose.total` soma só os de fora; o texto marca os de dentro. Rejeitado: tirar os bytes de dentro do achado de fora (o número de cada regra deixaria de bater com o `du` da pasta).
- **uv e espaço liberado:** a documentação do uv diz que arquivos do cache podem ser compartilhados por hardlinks e clones com os ambientes; como o MacDoctor conta clones inteiros (como o `du`), o espaço liberado pode ser menor que o medido. Isso está na nota da regra.
- **Verificação (2026-12-20):** `rules validate` OK com 12 regras; as quatro regras novas e user-caches dão razão 1,0000 contra `du -sk`; `uv cache size` informa 15,8 GiB (16,96 GB), igual aos 16,98 GB medidos; total do `diagnose` 43,90 GB contra 44,21 GB da soma ingênua (diferença = Homebrew + pip). 50 testes.

## 2026-12-23 14:48 America/Campo_Grande — M2: detector de sobras (`macdoctor leftovers`)
- **Comparação em três níveis.** Instalado: a pasta tem o bundle ID do app (ou começa com ele) ou o nome exato. Em dúvida: mesma empresa no bundle ID, ou um nome contém o outro (mínimo de 4 letras). Sobra: nenhum dos dois. As pastas em dúvida não são listadas como sobra, mas os nomes aparecem na saída. Consequência aceita: a sobra de um app removido fica "em dúvida" se outro app da mesma empresa continua instalado.
- **Onde procura apps:** `/Applications`, `/System/Applications` e `~/Applications`, com subpastas, sem entrar nos `.app`. App instalado em outro lugar aparece como removido; a saída avisa. Sem nenhum app encontrado, o comando falha em vez de chamar tudo de sobra.
- **Comando separado do `diagnose`:** as sobras não vêm de `rules.json` e são só indício; somá-las ao "Total analisado" misturaria palpite com regra verificada. Só o primeiro nível de `Application Support` é avaliado.
- **Pastas do macOS:** ignoradas só `com.apple.*` e `MobileSync`, as que têm base em `docs/SOURCES.md`. Outras pastas do sistema sem nome de bundle ID vão aparecer como sobra até serem conferidas num Mac e incluídas; um teste exige a linha na tabela.
- **Verificação:** escrito num ambiente Linux sem Swift; build e testes (apps e pastas simulados) só no CI em macOS. **Pendente:** rodar no Mac do autor e conferir os tamanhos com `du -sk`.

## 2026-12-26 17:37 America/Campo_Grande — Roadmap: OpenClaw no NAS (M4)
- **Informação do autor:** o NAS de uso previsto tem o OpenClaw instalado. Entrou no M4 como requisito (pasta de arquivo separada) e na tabela de riscos.
- **Por que importa:** segundo o README do projeto (lido em 2026-12-26, <https://github.com/openclaw/openclaw>), as ferramentas dele rodam no próprio host na sessão principal, a menos que o sandbox seja configurado. Conferir o hash na cópia não protege de mudanças feitas depois.
- **Não verificado:** como o OpenClaw está instalado neste NAS (contêiner ou não) e quais pastas ele alcança. Conferir antes de implementar o M4. Nenhuma integração com o OpenClaw foi planejada.

## 2026-12-26 17:43 America/Campo_Grande — Roadmap: integração com o OpenClaw (M5b)
- **Pedido do autor:** avaliar a integração com o OpenClaw que roda no NAS. É viável segundo a documentação oficial (lida em 2026-12-26); nada foi testado. Substitui o "nenhuma integração planejada" da entrada anterior.
- **Etapa 1, envio pelo Mac:** o webhook aceita `POST /hooks/agent` com token e vem desligado por padrão (<https://docs.openclaw.ai/automation/cron-jobs/webhooks.md>). Escolhida primeiro porque o OpenClaw não ganha acesso ao Mac.
- **Etapa 2, consulta pelo OpenClaw:** um Mac pode ser "node" de um Gateway remoto (<https://docs.openclaw.ai/nodes/node-host.md>). Adiada: depois do pareamento aprovado, o padrão das aprovações de execução é `full`, sem perguntar (<https://docs.openclaw.ai/tools/exec-approvals.md>), e a lista de uma skill não limita o que o agente faz no shell (<https://docs.openclaw.ai/tools/skills.md>). Exige lista de comandos permitidos antes de conectar.
- **Motor sem rede:** o envio fica num script de exemplo, para manter o M7 ("tudo local, sem telemetria") e o motor somente leitura.
- **Privacidade:** o conteúdo enviado pode chegar ao provedor do modelo configurado no OpenClaw; por isso o resumo vai sem caminhos.
- **Não verificado:** versão, instalação e configuração do OpenClaw neste NAS; páginas de MCP e de payloads de tarefas agendadas não foram lidas.

## 2026-12-27 13:21 America/Campo_Grande — M2: detector de sobras conferido num Mac real
- **Primeira execução no Mac do autor:** 124 pastas, 25,21 GB. Havia pastas do macOS, ferramentas de linha de comando e pastas ilegíveis mostradas como "Zero KB".
- **Pastas do macOS:** ignorada a pasta com o nome exato de um programa do `launchd` em `/System/Library`, lido na hora, em vez de uma lista fixa de serviços que muda a cada versão. Mais 11 nomes entraram em `ignoredNames`, com fonte. As que só parecem ser do macOS ficaram de fora e estão citadas em `docs/SOURCES.md`.
- **Ferramentas de linha de comando:** pasta com o nome de um comando em `/opt/homebrew/bin`, `/usr/local/bin` ou `~/.local/bin` fica "em dúvida" (aqui, `Hugo` e `quarto`).
- **Tamanho desconhecido:** `sizeUnknown` separa a pasta que não pôde ser lida da pasta vazia.
- **Documentos:** `documentCount` conta PDF, Office e afins, e a saída avisa. Motivo: a pasta de um app removido pode guardar documentos do usuário (caso real: um gerenciador de referências com PDFs). É só um aviso; outras extensões podem ser dados do usuário também.
- **Pastas com menos de 1 MB** aparecem só pelo nome, numa linha, a não ser que tenham documentos; o JSON traz todas.
- **Verificação:** 94 pastas, 25,18 GB; as 91 legíveis dão o mesmo valor que `du -sk`; a contagem de documentos bate com `find`.

## 2026-12-27 13:42 America/Campo_Grande — M3: `macdoctor trash`
- **Módulo separado (`MacDoctorActions`):** mantém a regra de que o `MacDoctorCore` nunca move nem apaga.
- **Move o conteúdo, não a pasta da regra:** a pasta (ex.: `~/Library/Caches`) continua existindo, e a falha num item não impede os outros.
- **Só regras com ação `trash`.** Subpastas de regras com outra ação são puladas. As regras do pacote valem mesmo com `--rules`: um arquivo externo não libera o que elas mandam tratar de outro jeito.
- **Na dúvida, não move:** atalhos, pastas protegidas ou excluídas (ou que contêm uma excluída) e itens com partes ilegíveis ficam. Cada item é validado de novo na hora de mover.
- **Confirmação:** digitar `sim` num terminal. Sem terminal, `--apply` é recusado. Rejeitado: opção para pular a confirmação.
- **Registro:** `~/.config/macdoctor/actions.jsonl`, uma linha JSON por item. Rejeitado: `~/Library/Logs`, que é alvo da regra user-logs. Sem conseguir abrir o registro, nada é movido.
- **Falha de segurança corrigida em `Safety.validate`:** a comparação diferenciava maiúsculas, e o APFS padrão não; `~/documents` passava pela proteção de `~/Documents`. Sem efeito antes, porque nada era movido.
- **Regra nova `renv-cache` (`review`/`inspect`):** a simulação no Mac do autor mostrou o cache do renv entre os itens de user-caches. As bibliotecas dos projetos são links para ele; apagá-lo quebraria os projetos.
- **Limite conhecido:** outros programas podem guardar em `~/Library/Caches` algo de que dependem. Por isso a lista aparece antes, e o destino é a Lixeira.
- **Verificação:** testes com pasta pessoal e Lixeira simuladas; ponta a ponta com `trashItem` numa imagem de disco temporária (só o alvo foi movido; "não", Ctrl-C e falta de terminal não movem nada). No Mac do autor, só a simulação.

## 2026-12-27 13:49 America/Campo_Grande — M4: `macdoctor cold`
- **Data usada:** a mais recente entre `kMDItemLastUsedDate` (Spotlight) e o mtime, e a saída diz qual foi. O roadmap previa o mtime só na falta da outra, mas neste Mac há arquivos modificados depois do último uso registrado. Rejeitado: data de adição à pasta, que uma cópia em bloco renova em todos os arquivos.
- **Limite:** leituras por scripts não atualizam nenhuma das duas datas. A saída avisa.
- **Pacotes (`isPackageKey`) são um item só,** com a data do arquivo mais recente de dentro: tirar um arquivo de uma biblioteca do Fotos ou do iMovie a estragaria. Pacote com partes ilegíveis ou excluídas não é sugerido.
- **Itens ocultos são pulados,** o que inclui `~/Library` e `.git`.
- **Tamanho em disco, não o nominal:** arquivo só na nuvem ocupa pouco aqui e não aparece.
- **Verificação:** comparado com uma referência em Python (`stat` + `mdls`) em quatro pastas, com limite de 20 MB: mesmos arquivos e tamanhos, exceto os que estão dentro de pacotes. A pasta pessoal inteira leva cerca de 17 s.

## 2026-12-27 14:23 America/Campo_Grande — M4: `macdoctor archive` e `restore`
- **Validação própria para itens escolhidos (`Safety.validateChosen`):** `Safety.validate` recusa Documents, Movies e Pictures, onde está o que se quer arquivar. A nova validação aceita o conteúdo delas e recusa `~/Library`, pastas ocultas de `$HOME` e as pastas padrão inteiras. Regras continuam só com `validate`.
- **Ordem:** ler e calcular o SHA-256 do original → copiar para um nome temporário → gravar no disco (`sync_volume_np`) → reler e conferir a cópia → conferir que o original não mudou → dar o nome definitivo → registrar no manifesto → mandar o original para a Lixeira. Qualquer falha antes da Lixeira mantém o original.
- **Exceção ao "nunca `removeItem`":** a cópia temporária criada pela própria execução é removida quando algo falha. Nenhum arquivo do usuário é apagado.
- **Nunca sobrescreve,** nem no destino nem ao restaurar.
- **Manifesto em dois lugares:** neste Mac e no destino, para poder restaurar noutro Mac.
- **Restore** confere a cópia arquivada com o manifesto antes de copiar (percebe alterações de outros serviços do NAS), valida o caminho original e mantém a cópia arquivada.
- **Arquivos que só funcionam juntos** (shapefile, EndNote): aviso, não bloqueio. Item dentro de um pacote é recusado.
- **Verificação:** testes com pastas simuladas (cópia interrompida, truncada, corrompida, original alterado, cancelamento). Entre duas imagens de disco (APFS → ExFAT): hash idêntico na ida e na volta, atributo estendido preservado; Ctrl-C, `kill -9` e disco cheio no meio da cópia mantiveram o original.
- **Não verificado:** NAS real por SMB e conexão que cai no meio da cópia. A ejeção forçada do disco de teste não serviu, porque o macOS esperou a cópia terminar.

## 2026-12-27 15:19 America/Campo_Grande — M4: `macdoctor dupes`
- **Confirmação:** só arquivos do mesmo tamanho são lidos, e só o SHA-256 igual os agrupa. Nome e data não contam. Compara o conteúdo principal; etiquetas e resource forks podem diferir.
- **Clones APFS:** identificados por `ATTR_CMNEXT_CLONEID` (`man getattrlist`). Testado aqui: `cp -c` mantém o identificador; `cat` e um clone modificado têm outro. Clones do mesmo grupo contam o espaço uma vez só.
- **Hardlinks:** um nome só por arquivo; arquivo com mais de um hardlink não entra no espaço a liberar.
- **"Até X a liberar" é um teto:** clones fora da pasta examinada, blocos divididos só em parte e snapshots reduzem o ganho.
- **Arquivos só na nuvem são pulados** (`SF_DATALESS`), porque lê-los forçaria o download. São contados na saída.
- **Pacotes são pulados** e listados em `--json`: tirar um arquivo de dentro os quebraria. Uma pasta comum também pode estar marcada como pacote.
- **Padrão de 1 MB:** abaixo disso há muitos arquivos repetidos de propósito (fontes, ícones), com pouco ganho.
- **Só detecta.** A saída não sugere qual cópia apagar.
- **Verificação:** grupos idênticos aos de uma referência independente em Python em três pastas reais, com a mesma lista de pacotes numa delas.

## 2026-12-27 15:36 America/Campo_Grande — M4: aviso do iCloud no `archive`
- **Problema:** com Documents e Desktop no iCloud, mandar o original para a Lixeira o tira também do iCloud e dos outros aparelhos, e o `archive` não dizia isso.
- **Avisa, não bloqueia:** tirar do iCloud pode ser o objetivo. O aviso aparece por item e em resumo, na simulação e antes da confirmação; no JSON, `inICloud`.
- **Detecção:** `FileManager.isUbiquitousItem(at:)`. Conferido num Mac com Documents no iCloud: verdadeiro também em subpastas, falso fora delas.
- **Outros serviços** (Dropbox, OneDrive, Google Drive, Box) em `~/Library/CloudStorage` já são recusados, por ficarem em `~/Library`. Uma pasta sincronizada por outro meio fora dali não é detectada.
- **Serviços no NAS:** o cuidado de deixar o OpenClaw sem acesso à pasta de arquivo já está no README; item do roadmap concluído.

## 2026-12-27 15:53 America/Campo_Grande — M5: `macdoctor startup`
- **Fonte:** arquivos de `~/Library/LaunchAgents`, `/Library/LaunchAgents` e `/Library/LaunchDaemons`, com as chaves descritas em `man launchd.plist`.
- **`sfltool dumpbtm` rejeitado:** lista também os itens registrados por `SMAppService`, mas a opção não está em `man sfltool` e o formato pode mudar. Serviu só de referência. A saída diz que esses itens faltam e aponta para os Ajustes do Sistema.
- **`launchctl print` rejeitado:** o próprio manual diz que a saída não é uma interface estável. "Rodando agora" vem dos caminhos dos processos (`proc_pidpath`), então indica que o programa está em execução, não que foi o item que o abriu.
- **`open`, `zsh`, `java` etc.:** o que conta é o primeiro caminho que recebem; sem caminho, a assinatura não é mostrada, porque seria a do `open`.
- **Assinatura:** confere o certificado (Security framework), não cada arquivo do app. Item sem assinatura reconhecida é destacado, com o aviso de que isso não significa que seja malicioso. O comando não classifica nada como malware.
- **Só mostra:** não desativa nem remove.
- **Verificação:** num Mac com 58 itens, assinatura e existência iguais às do `codesign` e do disco em todos; nenhum arquivo existente listado pelo `sfltool` ficou de fora.

## 2026-12-27 21:37 America/Campo_Grande — M5: `macdoctor memory`
- **O diagnóstico vem só da pressão de memória**, não da memória livre nem do swap: o macOS usa a memória parada como cache, e swap em uso pode ser de um aperto que já passou.
- **Pressão:** `kern.memorystatus_vm_pressure_level`. O `man sysctl` não descreve essa chave; os valores 1, 2 e 4 são interpretados como os de `DISPATCH_MEMORYPRESSURE_*` (`dispatch/source.h`). Valor desconhecido aparece como "não informado".
- **Uso:** `host_statistics64`. Programas = páginas anônimas menos as descartáveis; cache = páginas de arquivos mais as descartáveis. Definições em `man vm_stat`; a combinação é nossa.
- **Programas:** `ri_phys_footprint` (`proc_pid_rusage`), que inclui memória comprimida e no swap. Processos dentro do mesmo `.app` são somados.
- **Limite:** sem root só dá para medir os processos do próprio usuário; os outros são contados e a saída avisa. As páginas do Safari são processos do WebKit fora do app, e não há forma documentada de saber de qual app são.
- **Verificação:** uso e swap iguais aos de `vm_stat` e `sysctl`; memória por programa igual à do `top`, salvo variação de poucos MB entre as leituras e a forma de nomear. Níveis de aperto só testados com valores simulados.

## 2026-12-27 22:12 America/Campo_Grande — M5: `macdoctor disks`
- **Fonte:** `diskutil list -plist physical` e `diskutil info -plist <disco>`, sem senha. Ler o SMART direto pelo IOKit (`NVMeSMARTLibExternal.h`) daria os mesmos campos com muito mais código.
- **Detalhes podem faltar:** a própria chave se chama `SMARTDeviceSpecificKeysMayVaryNotGuaranteed`. Cada campo ausente aparece como não informado, nunca como zero.
- **Significado dos campos:** o cabeçalho da Apple remete à especificação NVMe 1.0c, que não consegui baixar; usei a [descrição da mesma estrutura pela Microsoft](https://learn.microsoft.com/en-us/windows/win32/api/nvme/ns-nvme-nvme_health_info_log). Dados gravados: unidade de mil blocos de 512 bytes; vida usada pode passar de 100% sem que o disco tenha falhado.
- **Diagnóstico:** `Verified` = sem sinal de problema; `Failing` = falhando; qualquer outro valor = não dá para saber. "Atenção" se há erros de mídia, reserva abaixo do limite do próprio disco ou vida usada de 100% ou mais; esse critério é nosso.
- **Não verificado:** o texto `Failing` e discos externos reais; só testados com saída simulada.
- **Verificação:** neste Mac, o aumento do total gravado durante uma gravação de 2 GB (2,39 GB) bateu com o contador do IOKit (2,38 GB, `IOBlockStorageDriver`).

## 2026-12-27 22:31 America/Campo_Grande — M5: `macdoctor battery`
- **Fonte:** `system_profiler SPPowerDataType -json`, os mesmos dados do app Informações do Sistema.
- **IOKit rejeitado (o roadmap previa usá-lo):** no macOS 27.2.1, `IOPSCopyPowerSourcesInfo` não trouxe `BatteryHealth` nem `BatteryHealthCondition`, que `IOPSKeys.h` diz existirem.
- **Limite de ciclos não é mostrado como dado:** o IOKit deu dois valores contraditórios no mesmo Mac (`DesignCycleCount` 300 e `DesignCycleCount9C` 1000). A saída aponta para a [tabela da Apple](https://support.apple.com/102888).
- **Diagnóstico:** `Good` = boa; `Fair`, `Poor`, `Check Battery` e `Permanent Battery Failure` (valores de `IOPSKeys.h`) = verificar; outro valor = não dá para saber. "Gasta" abaixo de 80% da capacidade, com base no que a Apple diz que a bateria retém no limite de ciclos.
- **Mac sem bateria** é informado como tal; saída ilegível é erro, não "sem bateria".
- **Não verificado:** só `Good` foi visto num Mac real; os outros valores e o Mac sem bateria foram testados com saída simulada.

## 2026-12-27 22:58 America/Campo_Grande — M5: `macdoctor cpu`
- **Fonte:** diferença entre duas leituras do tempo de CPU acumulado (`ps -Axo time`), com 3 s de intervalo. Cobre todos os usuários sem senha, ao contrário do `proc_pid_rusage` usado em `memory`. O `%cpu` do `ps` foi rejeitado: é uma média de até um minuto (`man ps`).
- **Total do Mac:** contadores de `host_statistics` (`HOST_CPU_LOAD_INFO`).
- **Unidade:** 100% = um núcleo inteiro; processos do mesmo app são somados.
- **Limites:** o `ps` não lista o `kernel_task`, e quem termina durante a medição não aparece. A saída avisa que é um retrato de poucos segundos e não classifica nenhum programa como problema.
- **Verificação:** com uma carga que mediu o próprio uso (98,1% de um núcleo), quatro medições deram de 96,5% a 99,0%. A soma dos programas mais o `kernel_task` ficou de 1 a 2% abaixo do total do Mac. O total bate com o do `top`, mas o valor por processo do `top` ficou cerca de 17% abaixo da carga conhecida; por isso ele não serve de referência aqui.

## 2026-12-28 08:39 America/Campo_Grande — M6: primeiro protótipo do app
- **Escopo:** painel, lista de limpeza e envio à Lixeira. Mapa de disco, frios, duplicados e NAS ficam para depois. O app veio antes do `macdoctor report` (M5) por decisão do autor.
- **Sem regra própria:** o app chama `Diagnose.run`, `Trash.plan` e `Trash.apply`, com as mesmas travas, exclusões e registro da CLI. Só há botão de limpeza nas regras com ação `trash`.
- **Selo "Só pelo comando indicado":** para regras recriáveis sem ação `trash` (uv, npm, pip). O selo "É recriado sozinho" ao lado de "Nunca apague a pasta" induziria a erro.
- **O total não é "espaço a liberar":** soma Downloads, Docker e outras pastas que o app não limpa; a tela diz isso.
- **Montagem por script, sem projeto do Xcode:** `scripts/build-app.sh`, com assinatura avulsa e sem notarização (M7).
- **Verificação:** envio à Lixeira feito pela tela com pasta pessoal falsa num disco de teste: o cache foi para a Lixeira daquele disco, o do pip ficou no lugar e o registro foi gravado lá. Com a pasta real, só leitura: total igual ao do `diagnose`.
- **Não verificado:** macOS 13 a 26, modo claro, VoiceOver e uso com Acesso Total ao Disco concedido ao app.

## 2026-12-28 09:07 America/Campo_Grande — M5: `macdoctor report`
- **Resumo, não cópia das saídas:** só categorias, tamanhos e contagens. Sem caminhos nem nomes de arquivos, programas em execução, discos ou desenvolvedores, para poder ser compartilhado e servir ao M5b. Um teste marca todos esses campos e confere que nada vaza no JSON.
- **O que ainda revela:** os títulos das regras citam ferramentas (ex.: Docker, renv). A saída avisa.
- **"Precisa de atenção"** só para memória, discos e bateria, com os critérios que cada comando já tinha. Espaço livre, sobras e itens de início não têm critério verificado e aparecem só como números. "Não dá para saber" não conta como problema.
- **Falha de uma seção não impede as outras:** ela fica em `unavailable`, sem a mensagem de erro, que poderia conter caminhos.
- **`system` fica de fora:** levou 29 s neste Mac; o relatório inteiro levou 7 s.
- **CPU medida primeiro,** para a varredura do próprio MacDoctor não aparecer no uso.
- **Verificação:** totais iguais aos de `diagnose`, `leftovers`, `startup` e `battery` rodados em seguida.

## 2026-12-28 09:28 America/Campo_Grande — M6: ícone do app
- **Escolha do autor:** perereca com estetoscópio, entre três propostas originais. Rejeitadas: disco com estetoscópio (vira só um disco em 16 px) e notebook com batimento (genérico).
- **Formato `.icon`:** um desenho em SVG e o fundo descrito em `icon.json`; o `actool` gera as versões clara, escura e monocromática e um `.icns` para macOS antigos.
- **Sem o Xcode completo,** o app é montado com o ícone genérico e o script avisa. `swift build` e o CI não dependem do ícone.
- **Verificação:** ícone lido do app montado pelo macOS 27 em 256, 64, 32 e 16 px; versões clara e escura exportadas pelo Icon Composer.
- **Não verificado:** macOS 13 a 26 e a versão monocromática.

## 2026-12-28 10:16 America/Campo_Grande — M6: mapa do disco
- **Retângulos (treemap):** área proporcional ao tamanho, com a lista completa ao lado. Anéis e bolhas foram descartados para não imitar o DaisyDisk nem o Space Lens. O preenchimento em faixas foi escrito aqui, sem código de terceiros.
- **Só leitura:** o mapa usa `Tree.build`; não há botão de apagar.
- **Três níveis por medição:** numa pasta pessoal de 612 GB e 2 milhões de arquivos, 3 níveis levaram 17 s e 1 nível, 12 s. Ao passar do terceiro, só a pasta aberta é medida de novo.
- **Diferença possível:** numa pasta medida de novo, um arquivo com hardlinks em outra pasta conta inteiro, então o total pode passar um pouco do que aparecia no nível acima.
- **Itens pequenos:** menos de 0,4% da área, ou além do 40º, vão para "Outros"; a soma dos retângulos continua igual ao total.
- **Cancelar** descarta a medição parcial e mantém a tela anterior.
- **Verificação:** total igual ao de `macdoctor tree` numa pasta de 74 GB; entrada em quatro níveis, volta pela trilha e cancelamento testados na tela.
- **Não verificado:** a pasta pessoal inteira pelo app, disco externo e de rede, "Escolher pasta", modo claro e VoiceOver.

## 2026-12-28 10:38 America/Campo_Grande — M6: tela de arquivos frios
- **Uma medição, vários filtros:** a tela mede com os menores limites (90 dias, 100 MB) e os seletores filtram com `ColdReport.narrowed`, no motor. Um teste garante o mesmo resultado de medir de novo.
- **Só leitura:** só há "Mostrar no Finder". O envio ao NAS fica para depois do teste do `archive` por SMB.
- **"Último uso", não "aberto":** o macOS também preenche `kMDItemLastUsedDate` em arquivos que ninguém abriu (visto num arquivo criado por script, com data igual à de modificação).
- **Defeito corrigido, também no mapa (PR #27):** textos com `fixedSize` vertical pediam uma altura mínima maior que a da janela, e o conteúdo era empurrado para fora dela. No mapa, acontecia com o aviso de itens sem permissão. O conteúdo de todas as telas agora aceita a altura da janela.
- **Verificação:** totais iguais aos de `macdoctor cold` em três combinações de limites; as duas telas conferidas com uma pasta sem permissão.
- **Não verificado:** a pasta pessoal inteira pelo app, modo claro e VoiceOver.

## 2026-12-28 10:38 America/Campo_Grande — teste da CPU no CI
- `testRunOnThisMac` media por 0,3 s e falhou uma vez no CI: os contadores do macOS não mudaram entre as leituras. Passou a usar o intervalo padrão, 3 s. A causa na máquina do CI não foi determinada.

## 2026-12-28 10:58 America/Campo_Grande — M6: tela de sobras de apps
- **Só lista:** o detector dá um indício, com risco sempre `review`, e o comando `leftovers` também não apaga. A tela só tem "Mostrar no Finder".
- **Mesma ordem da CLI:** primeiro as pastas maiores, com aviso quando há documentos; depois as sem acesso; as de menos de 1 MB e as em dúvida ficam em grupos recolhidos.
- **Regra no motor:** "pasta pequena" saiu do comando e virou `Leftover.isSmall`, usada pelo app e pela CLI. Pasta com documentos ou sem acesso nunca é pequena (com teste).
- **Verificação:** saída do comando idêntica à anterior; tela conferida com uma pasta pessoal fictícia que cobre todos os casos.
- **Não verificado:** a tela com a pasta pessoal real, o clique que abre os grupos, modo claro e VoiceOver.

## 2026-12-28 13:01 America/Campo_Grande — M6: tela de duplicados
- **Só leitura:** só há "Mostrar no Finder". Mandar cópias à Lixeira continua um item separado do M4 (manter sempre uma cópia, `Safety.validate`).
- **Uma busca, vários filtros:** a tela busca a partir de 1 MB (padrão do comando `dupes`) e o seletor filtra com `DuplicateReport.narrowed`, no motor. Um teste garante o mesmo resultado de buscar de novo. Na pasta pessoal do autor, a busca levou 16 s pela CLI (1.378 grupos).
- **Limite conhecido:** as contagens do que foi pulado (pacotes, arquivos só na nuvem) são as da busca de 1 MB e não mudam com o seletor.
- **Mesmos critérios da CLI:** grupos que já dividem o espaço (clones, hardlinks) não são listados, só contados; cópias que não liberam espaço sozinhas têm aviso.
- **Verificação:** totais iguais aos de `macdoctor dupes` numa pasta fictícia com cópias, clones, hardlinks, pacote e pasta sem permissão, e numa pasta real (99 grupos e 1,37 GB; 26 grupos e 963,4 MB a partir de 10 MB).
- **Não verificado:** a pasta pessoal inteira pelo app, modo claro e VoiceOver.

## 2026-12-28 13:21 America/Campo_Grande — M6: primeiro uso e acessibilidade
- **Boas-vindas uma vez só:** explica o Acesso Total ao Disco como opcional e abre os Ajustes. O app não tenta descobrir se já tem o acesso: a alternativa seria testar a leitura de um arquivo protegido, e não verificamos se a Apple documenta outra forma. Reabre pelo menu Ajuda.
- **Cor só no ícone:** os avisos em texto laranja pequeno viraram texto normal com ícone laranja (`Caution`), por causa do contraste no modo claro.
- **Mapa:** cores mais claras e tamanho sem cinza. No maior retângulo, o contraste medido do texto é 4,7:1 no modo escuro e 11,4:1 no claro (o mínimo da WCAG para texto normal é 4,5:1).
- **VoiceOver:** títulos marcados como títulos; textos de cada linha lidos de uma vez; ícones de situação ocultos, porque o texto já diz o mesmo; fim de busca anunciado; o mapa diz que a lista ao lado tem os mesmos itens.
- **Verificação:** todas as telas desenhadas nos dois modos com uma pasta fictícia; na tela de duplicados e no painel, a estrutura de acessibilidade foi lida com o app aberto.
- **Não verificado:** ouvir o app com o VoiceOver ligado, o anúncio de fim de busca e a navegação só pelo teclado.

## 2026-12-28 13:30 America/Campo_Grande — M4: duplicados pela Lixeira (`trash-copy`)
- **O usuário escolhe tudo:** o comando recebe a cópia que fica e as que saem. Não há modo automático nem "limpar tudo".
- **A trava não mudou** (questão em aberto desde 2026-12-06): a cópia que sai passa por `Safety.validate`, então Documents, Mesa, Fotos etc. nunca são tocadas. Na pasta pessoal do autor, a estimativa é de 6,8 GB liberáveis assim, contra 7,0 GB se a trava fosse relaxada.
- **A cópia que fica** pode estar em Documents, numa biblioteca ou num repositório, mas não em `~/Library`, em pastas ocultas ou na Lixeira, de onde pode sumir.
- **Recusa o que quebraria algo:** pastas `.Data` (EndNote), a pasta com `zotero.sqlite` (Zotero), repositórios git e pacotes. No Mac do autor, cerca de 2,1 GB de duplicados têm todas as cópias em `.Data` ou git.
- **Recusa o que não libera espaço:** hardlinks e clones da cópia que fica.
- **Relê antes de mover:** SHA-256 da que fica e de cada uma que sai, e uma última checagem da que fica logo antes da Lixeira. Se ela mudou, tudo para.
- **Verificação:** 19 testes com Lixeira simulada. Cinco travas foram retiradas de propósito para ver se os testes acusavam; uma passou despercebida, por falha do teste, que foi corrigido.
- **Não verificado:** o `--apply` com a Lixeira de verdade.

## 2026-12-28 14:00 America/Campo_Grande — M6: duplicados pela Lixeira no app
- **Um grupo por vez, nada marcado:** o usuário escolhe a cópia que fica, vê quais podem sair e por que as outras não, marca e confirma. Trocar a que fica desmarca tudo. Não há "limpar tudo".
- **Mesmas travas do comando:** a tela só chama `TrashCopy`; não tem regra própria.
- **A lista se ajusta sem buscar de novo:** saem as cópias que não estão mais no disco. Um teste confere que o resultado é igual ao de uma busca nova.
- **Verificação:** fluxo completo num disco de teste, com Lixeira própria: escolher, marcar, cancelar, confirmar, fechar. O teste mostrou que a lista não se ajustava quando o plano escrevia o caminho de outra forma (`/tmp` e `/private/tmp`); corrigido.
- **`trash-copy --apply` com a Lixeira de verdade** (pendente na entrada anterior): testado pelo autor com um arquivo de teste; a cópia foi para a Lixeira, a outra ficou intacta e o registro foi gravado.
- **Não verificado:** o clique de mouse no botão do alerta de confirmação (o clique simulado não o acionou; o botão foi acionado por código) e o uso com o VoiceOver ligado.

## 2026-12-28 14:37 America/Campo_Grande — M6: clique da confirmação e VoiceOver conferidos
- **Clique de mouse no alerta de confirmação dos duplicados** (pendente na entrada anterior): testado pelo autor no app, com um arquivo de teste. A cópia foi para a Lixeira, a outra ficou e o registro foi gravado.
- **VoiceOver:** o autor seguiu um roteiro (Painel, Duplicados, Revisar e Mapa do disco) e relatou tudo certo.
- **Não verificado:** o aviso falado "1 cópia na Lixeira". Depois do teste, a cópia ainda estava na pasta e não havia ação nova no registro; portanto, o envio não foi concluído com o VoiceOver ligado.

## 2026-12-28 14:42 America/Campo_Grande — M8: contribuição, segurança e privacidade
- **Falhas de segurança em particular, pelo GitHub** (Security > Report a vulnerability), sem publicar e-mail. Depende de ligar "Private vulnerability reporting" no repositório.
- **Decisões continuam em `logs/DECISIONS.md`:** criar `docs/DECISIONS.md`, como previa o roadmap, duplicaria o registro.
- **`startup` sem rede:** a conferência de assinatura passou a usar `kSecCSNoNetworkAccess`, para que a promessa do `PRIVACY.md` não dependa do padrão do macOS.
- **Verificação:** o `PRIVACY.md` foi conferido no código (o que é lido, gravado e executado; nenhuma chamada de rede encontrada). O tráfego não foi medido.

## 2026-12-28 15:08 America/Campo_Grande — M6: acessibilidade concluída
- O autor concluiu a revisão de duplicados com o VoiceOver ligado e ouviu o aviso "1 cópia na Lixeira", o ponto que faltava. O registro de ações confirma o envio.
- **Fora do roteiro, e portanto não ouvidas:** as telas Arquivos frios, Sobras de apps, Limpeza e as boas-vindas.

## 2026-12-30 15:49 America/Campo_Grande — M8: cobertura no Codecov e badges
- **As telas SwiftUI entram na conta:** o total medido localmente foi 47% (motor e ações quase todos acima de 80%; telas em 0%, porque são conferidas à mão). Excluí-las daria um número maior, mas esconderia o que não tem teste.
- **Fora da conta:** o código da linha de comando (`Sources/macdoctor`), que nenhum alvo de teste carrega e por isso não aparece no relatório.
- **Só informativo:** o Codecov não reprova nem comenta pull requests, e uma falha dele não derruba o CI.
- **Estado "WIP", não "Active":** o repostatus reserva "Active" para projetos com versão estável, e ainda não há versão publicada. Pelo mesmo motivo não há badge de versão nem de DOI.

## 2026-12-30 15:52 America/Campo_Grande — M8: CodeQL ligado
- Análise de segurança do GitHub na configuração padrão, para Swift e para os workflows. Fica nas configurações do repositório, sem arquivo no projeto.
