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
    ///
    /// Limitações conhecidas (ver roadmap): hardlinks e clones APFS ainda podem ser contados mais de uma vez.
    public static func size(of url: URL) -> ScanResult {
        var result = ScanResult()
        let keys: [URLResourceKey] = [.totalFileAllocatedSizeKey, .isRegularFileKey, .isSymbolicLinkKey]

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
            guard values.isRegularFile == true else { continue }
            result.bytes += Int64(values.totalFileAllocatedSize ?? 0)
            result.fileCount += 1
        }
        return result
    }
}
