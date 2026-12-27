import Foundation

public struct ScanResult: Codable, Sendable, Equatable {
    /// Espaço realmente alocado em disco (não o tamanho lógico).
    public var bytes: Int64 = 0
    public var fileCount: Int = 0
    /// Itens que não puderam ser lidos (normalmente falta de Full Disk Access).
    public var unreadable: Int = 0
    /// Pastas puladas por estarem na lista de exclusões (o conteúdo delas não foi medido).
    public var excluded: Int = 0
}

/// Acompanha uma varredura em andamento: quanto já foi contado e se foi cancelada.
/// Pode ser lido e cancelado de outra thread enquanto a varredura roda.
/// Uma varredura cancelada devolve o que contou até ali (resultado parcial).
public final class ScanProgress: @unchecked Sendable {
    private let lock = NSLock()
    private var _bytes: Int64 = 0
    private var _fileCount = 0
    private var _cancelled = false
    /// Chamado depois de cada pasta contada (só nos testes, para cancelar num ponto conhecido).
    var onDirectory: (() -> Void)?

    public init() {}

    public var bytes: Int64 { lock.withLock { _bytes } }
    public var fileCount: Int { lock.withLock { _fileCount } }
    public var isCancelled: Bool { lock.withLock { _cancelled } }

    public func cancel() { lock.withLock { _cancelled = true } }

    /// Para trabalhos que não são varreduras (ex.: copiar e conferir arquivos).
    public func add(bytes: Int64, files: Int = 0) {
        lock.withLock {
            _bytes += bytes
            _fileCount += files
        }
    }

    func add(_ result: ScanResult) {
        lock.withLock {
            _bytes += result.bytes
            _fileCount += result.fileCount
        }
        onDirectory?()
    }
}

/// Identificadores dos arquivos com hardlinks já contados numa varredura, compartilhado
/// entre as threads e entre as pastas de uma mesma árvore.
final class LinkSet: @unchecked Sendable {
    private let lock = NSLock()
    private var ids = Set<AnyHashable>()

    var count: Int { lock.withLock { ids.count } }

    /// `true` se este arquivo ainda não foi contado nesta varredura. Hardlinks do mesmo arquivo
    /// têm o mesmo identificador. Sem identificador (alguns volumes de rede), conta sempre.
    /// Arquivo com um link só não pode reaparecer, então não é guardado: o conjunto fica com
    /// os poucos arquivos que têm hardlinks, e a memória não cresce com a varredura.
    func isFirstSighting(_ values: URLResourceValues) -> Bool {
        if let links = values.linkCount, links < 2 { return true }
        guard let id = values.fileResourceIdentifier as? NSObject else { return true }
        return lock.withLock { ids.insert(AnyHashable(id)).inserted }
    }
}

public enum Scanner {
    /// Trabalhadores por padrão: um por núcleo. Ler metadados do SSD rende mais com várias
    /// leituras em paralelo (medição em `logs/DECISIONS.md`).
    public static let defaultWorkers = ProcessInfo.processInfo.activeProcessorCount

    /// Soma o espaço alocado de todos os arquivos regulares sob `url`.
    /// Somente leitura. Symlinks são ignorados (não são seguidos nem contados).
    /// Um arquivo com vários hardlinks conta uma vez só, como no `du`.
    /// Não entra em outro volume montado dentro de `url` (como `du -x`); para medir esse
    /// volume, passe o ponto de montagem dele.
    /// Pastas em `excluding` são puladas (exceto a própria `url`, se estiver na lista).
    /// `workers: 1` é a varredura sequencial; o total é o mesmo com qualquer número.
    ///
    /// Limitação conhecida: clones APFS (`cp -c`) são arquivos distintos e contam inteiros,
    /// também como no `du`, embora compartilhem blocos no disco.
    public static func size(of url: URL, workers: Int = defaultWorkers,
                            progress: ScanProgress? = nil,
                            excluding: Exclusions = .none) -> ScanResult {
        size(of: url, seen: LinkSet(), workers: workers, progress: progress, excluding: excluding)
    }

    /// Chaves lidas de cada arquivo; `Tree` usa as mesmas.
    static let fileKeys: [URLResourceKey] = [.totalFileAllocatedSizeKey, .isRegularFileKey,
                                             .isDirectoryKey, .isSymbolicLinkKey,
                                             .fileResourceIdentifierKey, .linkCountKey,
                                             .volumeIdentifierKey]

    /// Identificador do volume de `url`, para comparar com o das subpastas.
    static func volumeID(of url: URL) -> NSObject? {
        (try? url.resourceValues(forKeys: [.volumeIdentifierKey]))?.volumeIdentifier as? NSObject
    }

    /// `true` se a pasta está noutro volume (um ponto de montagem). Sem identificador de um
    /// dos lados, não dá para saber, e a pasta é medida.
    static func isOtherVolume(_ values: URLResourceValues, root: NSObject?) -> Bool {
        guard let root, let id = values.volumeIdentifier as? NSObject else { return false }
        return !id.isEqual(root)
    }

    /// Como `size(of:)`, mas compartilhando `seen` com o resto da varredura, para que um
    /// hardlink em outra pasta da mesma árvore não seja contado de novo.
    ///
    /// Cada trabalhador pega uma pasta da pilha, soma os arquivos dela e empilha as subpastas.
    /// A pilha (e não uma divisão fixa por subpasta) mantém todos ocupados mesmo quando uma
    /// subpasta é muito maior que as outras.
    static func size(of url: URL, seen: LinkSet, workers: Int = defaultWorkers,
                     progress: ScanProgress? = nil, excluding: Exclusions = .none) -> ScanResult {
        let queue = DirectoryQueue(root: url, progress: progress)
        let volume = volumeID(of: url)
        var total = ScanResult()
        let totalLock = NSLock()
        DispatchQueue.concurrentPerform(iterations: max(1, workers)) { _ in
            var mine = ScanResult()
            while let dir = queue.next() {
                // Sem o pool por pasta, os objetos temporários do Foundation só seriam liberados
                // no fim da varredura (a memória passava de 500 MB em ~/Library).
                let (counted, subdirs) = autoreleasepool {
                    countDirectory(dir, volume: volume, seen: seen, excluding: excluding)
                }
                mine.bytes += counted.bytes
                mine.fileCount += counted.fileCount
                mine.unreadable += counted.unreadable
                mine.excluded += counted.excluded
                queue.finish(adding: subdirs)
                progress?.add(counted)
            }
            totalLock.withLock {
                total.bytes += mine.bytes
                total.fileCount += mine.fileCount
                total.unreadable += mine.unreadable
                total.excluded += mine.excluded
            }
        }
        return total
    }

    /// Soma os arquivos diretamente em `dir` e devolve as subpastas a visitar.
    /// Uma pasta que não abre conta como um item ilegível.
    private static func countDirectory(_ dir: URL, volume: NSObject?, seen: LinkSet,
                                       excluding: Exclusions) -> (ScanResult, [URL]) {
        var result = ScanResult()
        guard let entries = try? FileManager.default.contentsOfDirectory(
            at: dir, includingPropertiesForKeys: fileKeys, options: [])
        else {
            result.unreadable = 1
            return (result, [])
        }
        var subdirs: [URL] = []
        for entry in entries {
            guard let values = try? entry.resourceValues(forKeys: Set(fileKeys)) else {
                result.unreadable += 1
                continue
            }
            if values.isSymbolicLink == true { continue }
            if values.isDirectory == true {
                if excluding.contains(entry.path) {
                    result.excluded += 1
                } else if !isOtherVolume(values, root: volume) {
                    subdirs.append(entry)
                }
            } else if values.isRegularFile == true, seen.isFirstSighting(values) {
                result.bytes += Int64(values.totalFileAllocatedSize ?? 0)
                result.fileCount += 1
            }
        }
        return (result, subdirs)
    }
}

/// Pilha de pastas a visitar, compartilhada pelos trabalhadores. A varredura acaba quando a
/// pilha está vazia e nenhum trabalhador está numa pasta (que ainda poderia empilhar outras).
private final class DirectoryQueue: @unchecked Sendable {
    private let condition = NSCondition()
    private var pending: [URL]
    private var busy = 0
    private let progress: ScanProgress?

    init(root: URL, progress: ScanProgress?) {
        pending = [root]
        self.progress = progress
    }

    /// Próxima pasta, ou `nil` quando a varredura acabou ou foi cancelada.
    func next() -> URL? {
        condition.lock()
        defer { condition.unlock() }
        while true {
            if progress?.isCancelled == true { pending.removeAll() }
            if let dir = pending.popLast() {
                busy += 1
                return dir
            }
            if busy == 0 {
                condition.broadcast()  // acorda quem espera, para também sair
                return nil
            }
            condition.wait()
        }
    }

    func finish(adding subdirs: [URL]) {
        condition.lock()
        pending.append(contentsOf: subdirs)
        busy -= 1
        condition.broadcast()
        condition.unlock()
    }
}
