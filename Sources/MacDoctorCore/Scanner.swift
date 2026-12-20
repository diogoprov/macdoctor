import Foundation

public struct ScanResult: Codable, Sendable, Equatable {
    /// Espaço realmente alocado em disco (não o tamanho lógico).
    public var bytes: Int64 = 0
    public var fileCount: Int = 0
    /// Itens que não puderam ser lidos (normalmente falta de Full Disk Access).
    public var unreadable: Int = 0
}

public enum Scanner {
    /// Soma o espaço alocado de todos os arquivos regulares sob `url`.
    /// Somente leitura. Symlinks são ignorados (não são seguidos nem contados).
    /// Um arquivo com vários hardlinks conta uma vez só, como no `du`.
    ///
    /// Limitação conhecida: clones APFS (`cp -c`) são arquivos distintos e contam inteiros,
    /// também como no `du`, embora compartilhem blocos no disco.
    public static func size(of url: URL) -> ScanResult {
        var seen = Set<AnyHashable>()
        return size(of: url, seen: &seen)
    }

    /// Chaves lidas de cada arquivo; `Tree` usa as mesmas.
    static let fileKeys: [URLResourceKey] = [.totalFileAllocatedSizeKey, .isRegularFileKey,
                                             .isDirectoryKey, .isSymbolicLinkKey,
                                             .fileResourceIdentifierKey, .linkCountKey]

    /// `true` se este arquivo ainda não foi contado nesta varredura. Hardlinks do mesmo arquivo
    /// têm o mesmo identificador. Sem identificador (alguns volumes de rede), conta sempre.
    /// Arquivo com um link só não pode reaparecer, então não é guardado: o conjunto fica com
    /// os poucos arquivos que têm hardlinks, e a memória não cresce com a varredura.
    static func isFirstSighting(_ values: URLResourceValues, seen: inout Set<AnyHashable>) -> Bool {
        if let links = values.linkCount, links < 2 { return true }
        guard let id = values.fileResourceIdentifier as? NSObject else { return true }
        return seen.insert(AnyHashable(id)).inserted
    }

    /// Como `size(of:)`, mas compartilhando `seen` com o resto da varredura, para que um
    /// hardlink em outra pasta da mesma árvore não seja contado de novo.
    static func size(of url: URL, seen: inout Set<AnyHashable>) -> ScanResult {
        var result = ScanResult()
        let keys = fileKeys

        guard let enumerator = FileManager.default.enumerator(
            at: url,
            includingPropertiesForKeys: keys,
            options: [],
            errorHandler: { _, _ in
                result.unreadable += 1
                return true  // continua o restante da varredura
            }
        ) else {
            result.unreadable += 1
            return result
        }

        for case let fileURL as URL in enumerator {
            guard let values = try? fileURL.resourceValues(forKeys: Set(keys)) else {
                result.unreadable += 1
                continue
            }
            if values.isSymbolicLink == true { continue }
            guard values.isRegularFile == true, isFirstSighting(values, seen: &seen) else { continue }
            result.bytes += Int64(values.totalFileAllocatedSize ?? 0)
            result.fileCount += 1
        }
        return result
    }
}
