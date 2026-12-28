# Privacidade

O MacDoctor funciona inteiro no seu Mac. Não tem conta, telemetria, anúncios nem relatório automático de erros, e nada é enviado a quem mantém o projeto.

## O que ele lê

- Tamanhos, datas e nomes de arquivos e pastas, para medir.
- O conteúdo dos arquivos, só em `dupes`, `trash-copy`, `archive` e `restore` (e na tela Duplicados), para comparar cópias. O conteúdo não é guardado.
- Dados do sistema: memória, processador, discos, bateria e programas que iniciam sozinhos.

O Acesso Total ao Disco é opcional. Sem ele, algumas pastas ficam de fora da medição.

## O que ele grava

Tudo fica na sua pasta pessoal, em `~/.config/macdoctor/`, em texto que você pode ler e apagar:

| Arquivo | Conteúdo |
|---|---|
| `actions.jsonl` | O que foi para a Lixeira: data, caminho original, caminho na Lixeira e tamanho |
| `archive.jsonl` | O que foi arquivado: caminhos, tamanhos e SHA-256 de cada arquivo |
| `exclusions.txt` | A sua lista de pastas a pular. Só você a escreve |

O `archive` grava também um manifesto na pasta de destino, `macdoctor-manifesto.jsonl`, com os caminhos originais. Quem tem acesso a essa pasta pode lê-lo.

O app guarda nas preferências do macOS que você já viu as boas-vindas; o próprio macOS pode guardar ali o tamanho da janela.

Sem `archive.jsonl` nem o manifesto do destino, o `restore` não sabe devolver os arquivos ao lugar.

## Rede

O MacDoctor não abre conexões. Os dados só passam pela rede quando você aponta para um lugar que está nela, como uma pasta do NAS em `scan` ou em `archive`. Se um item sincroniza com o iCloud, mandá-lo para a Lixeira o tira também dos outros aparelhos; `archive` e `trash-copy` avisam antes.

## O que você compartilha

`macdoctor report` resume os diagnósticos sem caminhos nem nomes de arquivos, programas ou discos. É o indicado para pedir ajuda. As saídas dos outros comandos mostram caminhos e nomes: revise antes de publicar.
