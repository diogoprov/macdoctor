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
