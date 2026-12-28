import CoreServices
import Foundation

/// Arquivo (ou pacote, como uma biblioteca do Fotos) grande e sem uso recente.
public struct ColdFile: Codable, Sendable, Equatable {
    public enum DateSource: String, Codable, Sendable {
        /// Última abertura registrada pelo Spotlight.
        case lastUsed
        /// Última modificação. Indício mais fraco: não diz se o arquivo foi só lido depois.
        case modified
    }

    public let path: String
    public let bytes: Int64
    public let lastActivity: Date
    public let dateSource: DateSource
    /// Pasta que o Finder mostra como um arquivo só; precisa ser movida inteira.
    public let isPackage: Bool
}

public struct ColdReport: Codable, Sendable, Equatable {
    /// Do maior para o menor.
    public let files: [ColdFile]
    public let bytes: Int64
    public let unreadable: Int
    public let excluded: Int

    /// O mesmo que medir de novo com limites mais altos, sem reler o disco. `now` é o da medição.
    public func narrowed(days: Int, minBytes: Int64, now: Date) -> ColdReport {
        let cutoff = Cold.cutoff(days: days, now: now)
        let kept = files.filter { $0.bytes >= minBytes && $0.lastActivity <= cutoff }
        return ColdReport(files: kept, bytes: kept.reduce(0) { $0 + $1.bytes }, unreadable: unreadable, excluded: excluded)
    }
}

/// Arquivos grandes e frios, candidatos a ir para o NAS (M4). Somente leitura.
public enum Cold {
    /// Procura em `root` itens com `minBytes` ou mais em disco e sem atividade há `days` dias.
    ///
    /// Atividade é a data mais recente entre o último uso (Spotlight) e a modificação. O Spotlight
    /// só registra aberturas feitas pelo usuário (ex.: no Finder): leituras por scripts, como um
    /// `readRDS` no R, não aparecem em nenhuma das duas. O atime não é confiável no APFS.
    ///
    /// Pula itens ocultos (inclui `~/Library`, oculta por padrão, e `.git`), symlinks, pastas
    /// excluídas e outros volumes. Hardlinks do mesmo arquivo aparecem uma vez só.
    public static func find(
        in root: URL, days: Int, minBytes: Int64, now: Date = Date(),
        excluding: Exclusions = .none, progress: ScanProgress? = nil,
        lastUsed: (URL) -> Date? = spotlightLastUsed
    ) -> ColdReport {
        let keys = Set(Scanner.fileKeys + [.isPackageKey, .contentModificationDateKey])
        let cutoff = cutoff(days: days, now: now)
        let volume = Scanner.volumeID(of: root)
        let seen = LinkSet()
        var files: [ColdFile] = []
        var unreadable = 0
        var excluded = 0

        func consider(_ url: URL, bytes: Int64, modified: Date, isPackage: Bool) {
            guard bytes >= minBytes, modified <= cutoff else { return }
            let used = lastUsed(url)
            let last = max(used ?? modified, modified)
            guard last <= cutoff else { return }
            files.append(ColdFile(
                path: url.path, bytes: bytes, lastActivity: last,
                dateSource: used == last ? .lastUsed : .modified, isPackage: isPackage))
        }

        var pending = [root]
        while let folder = pending.popLast(), progress?.isCancelled != true {
            guard let entries = try? FileManager.default.contentsOfDirectory(
                at: folder, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles])
            else {
                unreadable += 1
                continue
            }
            var visited = ScanResult()
            for entry in entries {
                guard let values = try? entry.resourceValues(forKeys: keys) else {
                    unreadable += 1
                    continue
                }
                if values.isSymbolicLink == true { continue }
                if values.isDirectory == true {
                    if excluding.covers(entry.path) {
                        excluded += 1
                    } else if Scanner.isOtherVolume(values, root: volume) {
                        continue
                    } else if values.isPackage == true {
                        let scan = Scanner.size(of: entry, progress: progress, excluding: excluding)
                        unreadable += scan.unreadable
                        excluded += scan.excluded
                        // Só vale a pena olhar as datas de dentro se o pacote é grande o bastante.
                        if scan.bytes >= minBytes, scan.unreadable == 0, scan.excluded == 0,
                           let modified = newestModification(in: entry) {
                            consider(entry, bytes: scan.bytes, modified: modified, isPackage: true)
                        }
                    } else {
                        pending.append(entry)
                    }
                } else if values.isRegularFile == true, seen.isFirstSighting(values) {
                    let bytes = Int64(values.totalFileAllocatedSize ?? 0)
                    visited.bytes += bytes
                    visited.fileCount += 1
                    if let modified = values.contentModificationDate {
                        consider(entry, bytes: bytes, modified: modified, isPackage: false)
                    }
                }
            }
            progress?.add(visited)
        }
        files.sort { ($1.bytes, $0.path) < ($0.bytes, $1.path) }
        return ColdReport(
            files: files, bytes: files.reduce(0) { $0 + $1.bytes },
            unreadable: unreadable, excluded: excluded)
    }

    static func cutoff(days: Int, now: Date) -> Date {
        now.addingTimeInterval(-Double(days) * 86_400)
    }

    /// `kMDItemLastUsedDate`, ou `nil` se o Spotlight não tem registro de abertura.
    public static func spotlightLastUsed(_ url: URL) -> Date? {
        MDItemCreateWithURL(nil, url as CFURL)
            .flatMap { MDItemCopyAttribute($0, kMDItemLastUsedDate) } as? Date
    }

    /// "500MB", "1.5GB" ou só bytes. Unidades decimais, como no Finder.
    public static func parseSize(_ text: String) -> Int64? {
        let upper = text.uppercased().replacingOccurrences(of: ",", with: ".")
        let units: [(String, Double)] = [("KB", 1e3), ("MB", 1e6), ("GB", 1e9), ("TB", 1e12)]
        let unit = units.first { upper.hasSuffix($0.0) }
        let number = upper.dropLast(unit?.0.count ?? 0).trimmingCharacters(in: .whitespaces)
        guard let value = Double(number), value.isFinite, value >= 0 else { return nil }
        let bytes = value * (unit?.1 ?? 1)
        return bytes < 1e18 ? Int64(bytes) : nil
    }

    /// Data do arquivo mais recente do pacote; `nil` se não há arquivo nenhum.
    private static func newestModification(in package: URL) -> Date? {
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .contentModificationDateKey]
        guard let files = FileManager.default.enumerator(
            at: package, includingPropertiesForKeys: Array(keys)) else { return nil }
        var newest: Date?
        for case let file as URL in files {
            guard let values = try? file.resourceValues(forKeys: keys), values.isRegularFile == true,
                  let date = values.contentModificationDate else { continue }
            newest = max(newest ?? date, date)
        }
        return newest
    }
}
