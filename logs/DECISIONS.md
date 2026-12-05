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
