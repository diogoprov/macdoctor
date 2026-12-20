import Foundation

/// Um nó do mapa de disco. Em todo nó com filhos, a soma dos filhos é igual ao total do nó
/// (em `bytes` e `fileCount`).
public struct TreeNode: Codable, Sendable, Equatable {
    /// Nome da pasta, ou `Tree.looseFilesName` para os arquivos soltos de uma pasta.
    public let name: String
    /// Caminho da pasta. `nil` no nó de arquivos soltos, que não é uma pasta real
    /// (isso também o distingue de uma pasta que se chame "(arquivos)").
    public let path: String?
    /// Espaço alocado em disco, como em `Scanner.size`.
    public let bytes: Int64
    public let fileCount: Int
    /// Itens que não puderam ser lidos neste nó e abaixo dele. Os bytes deles ficam fora do total.
    public let unreadable: Int
    /// Pastas da lista de exclusões puladas neste nó e abaixo dele (não medidas).
    public let excluded: Int
    /// Do maior para o menor. Vazio quando a profundidade pedida acabou.
    public let children: [TreeNode]
}

public enum Tree {
    /// Nome do nó que agrupa os arquivos diretamente dentro de uma pasta.
    public static let looseFilesName = "(arquivos)"

    /// Mapa de `url` até `depth` níveis de pastas. Somente leitura.
    /// Abaixo da profundidade pedida, cada pasta é somada inteira com `Scanner.size`,
    /// então o total da raiz é o mesmo de `Scanner.size(of: url)` (mesmas regras: symlinks ignorados,
    /// hardlinks contados uma vez). Um arquivo com hardlinks em duas pastas conta na primeira
    /// visitada, então a soma dos filhos continua igual ao total do pai.
    /// Como `Scanner.size`, não entra em outro volume montado dentro de `url` e pula as pastas
    /// de `excluding`.
    /// `workers` e `progress` valem para as pastas somadas inteiras, como em `Scanner.size`.
    public static func build(at url: URL, depth: Int, workers: Int = Scanner.defaultWorkers,
                             progress: ScanProgress? = nil, excluding: Exclusions = .none) -> TreeNode {
        build(at: url, depth: depth, volume: Scanner.volumeID(of: url), seen: LinkSet(),
              workers: workers, progress: progress, excluding: excluding)
    }

    private static func build(at url: URL, depth: Int, volume: NSObject?, seen: LinkSet,
                              workers: Int, progress: ScanProgress?, excluding: Exclusions) -> TreeNode {
        guard depth > 0 else {
            let scan = Scanner.size(of: url, seen: seen, workers: workers, progress: progress,
                                    excluding: excluding)
            return TreeNode(name: url.lastPathComponent, path: url.path, bytes: scan.bytes,
                            fileCount: scan.fileCount, unreadable: scan.unreadable,
                            excluded: scan.excluded, children: [])
        }

        let keys = Scanner.fileKeys
        guard let entries = try? FileManager.default.contentsOfDirectory(
            at: url, includingPropertiesForKeys: keys, options: [])
        else {
            return TreeNode(name: url.lastPathComponent, path: url.path, bytes: 0,
                            fileCount: 0, unreadable: 1, excluded: 0, children: [])
        }

        var children: [TreeNode] = []
        var looseBytes: Int64 = 0
        var looseCount = 0
        // Entradas cujos metadados falharam: não dá para saber se são pasta ou arquivo,
        // então contam como ilegíveis da própria pasta, não do nó de arquivos soltos.
        var unreadableEntries = 0
        var excludedEntries = 0
        for entry in entries {
            guard let values = try? entry.resourceValues(forKeys: Set(keys)) else {
                unreadableEntries += 1
                continue
            }
            if values.isSymbolicLink == true { continue }
            if values.isDirectory == true {
                if excluding.contains(entry.path) {
                    excludedEntries += 1
                    continue
                }
                if Scanner.isOtherVolume(values, root: volume) { continue }
                children.append(build(at: entry, depth: depth - 1, volume: volume, seen: seen,
                                      workers: workers, progress: progress, excluding: excluding))
            } else if values.isRegularFile == true, seen.isFirstSighting(values) {
                looseBytes += Int64(values.totalFileAllocatedSize ?? 0)
                looseCount += 1
            }
        }
        if looseCount > 0 {
            progress?.add(ScanResult(bytes: looseBytes, fileCount: looseCount))
            children.append(TreeNode(name: looseFilesName, path: nil, bytes: looseBytes,
                                     fileCount: looseCount, unreadable: 0, excluded: 0, children: []))
        }
        children.sort { $0.bytes > $1.bytes }

        return TreeNode(
            name: url.lastPathComponent,
            path: url.path,
            bytes: children.reduce(0) { $0 + $1.bytes },
            fileCount: children.reduce(0) { $0 + $1.fileCount },
            unreadable: unreadableEntries + children.reduce(0) { $0 + $1.unreadable },
            excluded: excludedEntries + children.reduce(0) { $0 + $1.excluded },
            children: children
        )
    }
}
