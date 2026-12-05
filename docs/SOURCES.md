# Como cada regra foi verificada (clean-room)

Preencha uma linha por regra de `rules.json`. Fontes aceitas: documentação oficial da Apple, medição própria (`du`, `fs_usage`, `tmutil`, `xcrun simctl`), documentação oficial da ferramenta (Docker, Xcode). Não use código ou listas de apps comerciais. Não registre URL que você não abriu.

**Status:**
- `verificada`: o caminho foi conferido e a afirmação da regra (risco, ação, nota) tem fonte.
- `parcial`: o caminho foi conferido, mas parte da afirmação ainda não tem fonte oficial (detalhe na linha).
- `pendente`: nem o caminho nem a afirmação foram conferidos.

Verificações de 2026-12-05, em macOS 27.2 (Apple Silicon), Xcode 27.2, Docker 29.8.1. "Medição própria" = `du -sk` no Mac do autor; os tamanhos não são registrados aqui porque variam.

| id | Como foi verificada | Status |
|---|---|---|
| user-caches | Apple, *File System Programming Guide*, "macOS Library Directory Details" (Tabela A-1): Caches guarda dados que podem ser regenerados, e apps não devem depender de que os arquivos existam. <https://developer.apple.com/library/archive/documentation/FileManagement/Conceptual/FileSystemProgrammingGuide/MacOSXDirectories/MacOSXDirectories.html>. Mesmo guia, "File System Basics": apps recriam e gerenciam os próprios caches. <https://developer.apple.com/library/archive/documentation/FileManagement/Conceptual/FileSystemProgrammingGuide/FileSystemOverview/FileSystemOverview.html>. Caminho existe; medição própria com `du`. | verificada |
| user-logs | Apple, mesma Tabela A-1: Logs contém logs do console e de serviços do sistema, visíveis no app Console. A página **não** diz que apagar é seguro nem que os logs são recriados; o risco `regenerable` e a ação `trash` ainda não têm fonte. Caminho existe; medição própria com `du`. | parcial |
| xcode-derived-data | `man xcodebuild` (Xcode 27.2), opção `-derivedDataPath`: confirma que a pasta guarda os "derived data" de builds e que o local pode ser trocado. Caminho existe; medição própria com `du`. A afirmação de que o Xcode recompila tudo se a pasta for apagada não tem fonte oficial lida (as páginas de ajuda do Xcode não puderam ser lidas sem JavaScript). | parcial |
| xcode-ios-device-support | Caminho ausente no Mac do autor; nenhuma página oficial da Apple encontrada. | pendente |
| coresimulator-devices | `xcrun simctl help delete` (Xcode 27.2): `delete unavailable` apaga os simuladores que o SDK atual não suporta, o que sustenta a nota da regra. Caminho existe; medição própria com `du`. Regra é `review`/`inspect`: não sugere apagar a pasta. | verificada |
| ios-backups | Apple Support, "Locate and manage backups of your iPhone, iPad, and iPod touch": o caminho no Mac é `~/Library/Application Support/MobileSync/Backup/`, e um backup apagado não pode ser recuperado. <https://support.apple.com/en-us/108809>. Sustenta `review`/`archive`. Sem Acesso Total ao Disco, o `du` recebe "Operation not permitted" (observação própria). | verificada |
| downloads | Observação própria: pasta padrão do usuário, existe; medição com `du`. A regra não afirma nada recriável (`review`/`archive`, decisão do usuário), então não precisa de outra fonte. | verificada |
| trash | Observação própria: `~/.Trash` existe e é protegida (`ls` recebe "Operation not permitted" sem Acesso Total ao Disco). A página "Empty the Trash on Mac" do Manual de Uso do Mac (<https://support.apple.com/guide/mac-help/empty-the-trash-on-mac-mchlp2339/mac>) redirecionou para a página inicial do manual; o conteúdo não foi lido. Falta fonte oficial de que `~/.Trash` é a Lixeira do usuário. | parcial |
| docker-desktop-data | Docker Docs, "How to back up and restore your Docker Desktop data": o disco da VM fica em `~/Library/Containers/com.docker.docker/Data/vms/0/data/Docker.raw` (local alterável nos ajustes). <https://docs.docker.com/desktop/settings-and-maintenance/backup-and-restore/>. "docker system df" mostra uso e espaço recuperável: <https://docs.docker.com/reference/cli/docker/system/df/>. "Prune unused Docker objects": `docker system prune` não remove volumes por padrão. <https://docs.docker.com/engine/manage-resources/pruning/>. Sustenta `review`/`inspect` e a nota. Caminho existe; medição própria com `du`. | verificada |
