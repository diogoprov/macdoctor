import Foundation

public struct DuplicateCopy: Codable, Sendable, Equatable {
    public let path: String
    /// Espaço em disco. Em clones, o mesmo espaço aparece em cada um.
    public let allocated: Int64
    /// Clone do APFS de outra cópia do grupo: apagar só um deles não libera espaço.
    public let sharesSpace: Bool
    /// Nomes que apontam para este mesmo arquivo; com mais de um, apagar este não libera espaço.
    public let hardlinks: Int
}

/// Arquivos com conteúdo idêntico (mesmo tamanho e mesmo SHA-256).
public struct DuplicateGroup: Codable, Sendable, Equatable {
    public let sha256: String
    public let size: Int64
    public let copies: [DuplicateCopy]
    /// O máximo que se liberaria ficando com uma cópia só.
    public let reclaimableBytes: Int64
}

public struct DuplicateReport: Codable, Sendable, Equatable {
    /// Do que mais libera espaço para o que menos libera.
    public let groups: [DuplicateGroup]
    public let reclaimableBytes: Int64
    public let unreadable: Int
    public let excluded: Int
    /// Pacotes (biblioteca do Fotos, apps…) pulados: tirar um arquivo de dentro os quebraria.
    public let packages: [String]
    /// Arquivos que estão só na nuvem: lê-los forçaria o download.
    public let onlyInCloud: Int

    /// Os mesmos grupos de uma busca com limite mais alto, sem reler o disco. As contagens do que
    /// foi pulado continuam as da busca original.
    public func narrowed(minBytes: Int64) -> DuplicateReport {
        replacing(groups.filter { $0.size >= minBytes })
    }

    /// O resultado depois que `paths` saíram do lugar, sem reler o conteúdo dos outros arquivos.
    public func removing(_ paths: Set<String>) -> DuplicateReport {
        replacing(Duplicates.sorted(groups.compactMap { group in
            group.copies.contains { paths.contains($0.path) } ? Duplicates.regroup(group, without: paths) : group
        }))
    }

    private func replacing(_ kept: [DuplicateGroup]) -> DuplicateReport {
        DuplicateReport(
            groups: kept, reclaimableBytes: kept.reduce(0) { $0 + $1.reclaimableBytes },
            unreadable: unreadable, excluded: excluded, packages: packages, onlyInCloud: onlyInCloud)
    }
}

/// Arquivos duplicados (M4). Somente leitura.
public enum Duplicates {
    private struct Candidate {
        let path: String
        let allocated: Int64
        let hardlinks: Int
    }

    /// Procura em `root` arquivos de `minBytes` ou mais com conteúdo idêntico. Compara os tamanhos
    /// e só lê o conteúdo de quem tem o mesmo tamanho que outro.
    ///
    /// Pula itens ocultos (inclui `~/Library`), symlinks, pacotes, pastas excluídas, outros
    /// volumes e arquivos vazios. Hardlinks do mesmo arquivo aparecem uma vez só.
    /// Cancelada, devolve só os grupos já confirmados.
    public static func find(
        in root: URL, minBytes: Int64, excluding: Exclusions = .none, progress: ScanProgress? = nil
    ) -> DuplicateReport {
        let keys = Set(Scanner.fileKeys + [.isPackageKey])
        let volume = Scanner.volumeID(of: root)
        let seen = LinkSet()
        var bySize: [Int64: [Candidate]] = [:]
        var unreadable = 0
        var excluded = 0
        var packages: [String] = []
        var onlyInCloud = 0

        var pending = [root]
        while let folder = pending.popLast(), progress?.isCancelled != true {
            autoreleasepool {
                guard let entries = try? FileManager.default.contentsOfDirectory(
                    at: folder, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles])
                else {
                    unreadable += 1
                    return
                }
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
                            packages.append(entry.path)
                        } else {
                            pending.append(entry)
                        }
                    } else if values.isRegularFile == true, seen.isFirstSighting(values) {
                        var info = stat()
                        guard lstat(entry.path, &info) == 0 else {
                            unreadable += 1
                            continue
                        }
                        progress?.add(bytes: 0, files: 1)
                        guard info.st_size >= max(1, minBytes) else { continue }
                        if info.st_flags & 0x4000_0000 != 0 {  // SF_DATALESS
                            onlyInCloud += 1
                            continue
                        }
                        bySize[Int64(info.st_size), default: []].append(Candidate(
                            path: entry.path, allocated: Int64(info.st_blocks) * 512,
                            hardlinks: Int(info.st_nlink)))
                    }
                }
            }
        }

        let candidates = bySize.values.filter { $0.count > 1 }.flatMap { $0 }
        let lock = NSLock()
        var byHash: [String: [Candidate]] = [:]
        DispatchQueue.concurrentPerform(iterations: candidates.count) { i in
            do {
                let hash = try FileHash.sha256(candidates[i].path, progress: progress)
                lock.withLock { byHash[hash, default: []].append(candidates[i]) }
            } catch is CancellationError {
            } catch {
                lock.withLock { unreadable += 1 }
            }
        }

        // O SHA-256 já implica o mesmo tamanho, salvo se um arquivo mudou durante a busca.
        let sizes = Dictionary(
            bySize.flatMap { size, files in files.map { ($0.path, size) } }, uniquingKeysWith: { a, _ in a })
        let groups = sorted(byHash
            .filter { _, files in files.count > 1 && Set(files.map { sizes[$0.path] }).count == 1 }
            .map { hash, files in group(hash, size: sizes[files[0].path] ?? 0, files) })
        return DuplicateReport(
            groups: groups, reclaimableBytes: groups.reduce(0) { $0 + $1.reclaimableBytes },
            unreadable: unreadable, excluded: excluded, packages: packages.sorted(), onlyInCloud: onlyInCloud)
    }

    /// Do que mais libera espaço para o que menos libera.
    fileprivate static func sorted(_ groups: [DuplicateGroup]) -> [DuplicateGroup] {
        groups.sorted { ($1.reclaimableBytes, $1.size, $0.sha256) < ($0.reclaimableBytes, $0.size, $1.sha256) }
    }

    /// O grupo sem `paths`, ou `nil` se sobrar menos de duas cópias. O espaço a liberar muda.
    fileprivate static func regroup(_ old: DuplicateGroup, without paths: Set<String>) -> DuplicateGroup? {
        let files = old.copies.filter { !paths.contains($0.path) }.map {
            Candidate(path: $0.path, allocated: $0.allocated, hardlinks: $0.hardlinks)
        }
        return files.count > 1 ? group(old.sha256, size: old.size, files) : nil
    }

    private static func group(_ hash: String, size: Int64, _ files: [Candidate]) -> DuplicateGroup {
        let files = files.sorted { $0.path < $1.path }
        // Clones entram uma vez só: juntos ocupam o espaço de um.
        let clones = files.map { cloneID($0.path) }
        var counted = Set<UInt64>()
        var separate: [Candidate] = []
        for (file, id) in zip(files, clones) {
            if let id, !counted.insert(id).inserted { continue }
            separate.append(file)
        }
        // Fica uma cópia. Se há uma com hardlinks, é ela: apagá-la não liberaria nada.
        let loose = separate.filter { $0.hardlinks == 1 }.map(\.allocated)
        let kept = loose.count == separate.count ? loose.min() ?? 0 : 0
        return DuplicateGroup(
            sha256: hash, size: size,
            copies: zip(files, clones).map { file, id in
                DuplicateCopy(path: file.path, allocated: file.allocated,
                              sharesSpace: id != nil && clones.filter { $0 == id }.count > 1,
                              hardlinks: file.hardlinks)
            },
            reclaimableBytes: loose.reduce(0, +) - kept)
    }

    /// Identificador do conteúdo no APFS: igual entre clones puros (`cp -c`, ou duplicar no
    /// Finder). `nil` se o volume não informa. Ver `ATTR_CMNEXT_CLONEID` em `man getattrlist`.
    public static func cloneID(_ path: String) -> UInt64? {
        var request = attrlist()
        request.bitmapcount = UInt16(ATTR_BIT_MAP_COUNT)
        request.commonattr = attrgroup_t(ATTR_CMN_RETURNED_ATTRS)
        request.forkattr = attrgroup_t(ATTR_CMNEXT_CLONEID)
        // Resposta: tamanho (4 bytes), atributos devolvidos (5 × 4 bytes) e o identificador.
        var buffer = [UInt8](repeating: 0, count: 64)
        let options = UInt32(FSOPT_ATTR_CMN_EXTENDED) | UInt32(FSOPT_NOFOLLOW)
        guard getattrlist(path, &request, &buffer, buffer.count, options) == 0 else { return nil }
        return buffer.withUnsafeBytes { raw in
            let returned = raw.loadUnaligned(fromByteOffset: 4, as: attribute_set_t.self)
            guard returned.forkattr & attrgroup_t(ATTR_CMNEXT_CLONEID) != 0 else { return nil }
            let id = raw.loadUnaligned(fromByteOffset: 24, as: UInt64.self)
            return id == 0 ? nil : id
        }
    }
}
