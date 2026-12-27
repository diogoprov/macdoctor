import CryptoKit
import Foundation
import MacDoctorCore

/// Um arquivo, link ou pasta dentro do item arquivado, com o que é preciso para conferir a cópia.
public struct ArchivedFile: Codable, Sendable, Equatable {
    public enum Kind: String, Codable, Sendable { case file, link, folder }

    /// Relativo ao item; vazio quando o item é o próprio arquivo.
    public let path: String
    public let kind: Kind
    public let size: Int64
    public let sha256: String?
    /// Resource fork (arquivos antigos do Mac), que não faz parte do conteúdo principal.
    public let resourceForkSHA256: String?
    public let linkTarget: String?
}

public struct ArchiveItem: Codable, Sendable, Equatable {
    public let path: String
    public let destination: String
    /// Tamanho lógico, que é o que a cópia ocupa no destino.
    public let bytes: Int64
    public let fileCount: Int
    /// Arquivos que só funcionam junto com este e não estão na seleção.
    public var companions: [String]
}

/// O que `archive` faria. Montar o plano não muda nada no disco.
public struct ArchivePlan: Codable, Sendable, Equatable {
    public let destination: String
    public let items: [ArchiveItem]
    public let refused: [SkippedItem]
    public let bytes: Int64
}

/// Uma linha do manifesto.
public struct ArchiveRecord: Codable, Sendable, Equatable {
    public let id: String
    public let date: Date
    public var originalPath: String
    public let archivedPath: String
    public let bytes: Int64
    public let files: [ArchivedFile]
}

public struct ArchiveOutcome: Sendable, Equatable {
    public let archived: [ArchiveRecord]
    public let failures: [SkippedItem]
}

public enum ArchiveError: Error, Equatable, Sendable {
    case destinationMissing
    case sameVolume
    case notEnoughSpace(needed: Int64, available: Int64)
    case unsupportedItem(String)
    case onlyInCloud(String)
    case copyMismatch([String])
    case sourceChanged
    case cancelled
    case archiveMissing
    case archiveChanged([String])
    case originalPathTaken
    case unsafeOriginalPath

    /// Mensagem para o usuário.
    public var message: String {
        func list(_ paths: [String]) -> String {
            paths.prefix(5).map { $0.isEmpty ? "o próprio arquivo" : $0 }.joined(separator: ", ")
                + (paths.count > 5 ? " e mais \(paths.count - 5)" : "")
        }
        func size(_ n: Int64) -> String { ByteCountFormatter.string(fromByteCount: n, countStyle: .file) }
        switch self {
        case .destinationMissing: return "O destino não existe ou não é uma pasta. O NAS está montado?"
        case .sameVolume: return "O destino está no mesmo volume dos originais: não liberaria espaço (ou o NAS não está montado)."
        case .notEnoughSpace(let needed, let available):
            return "Espaço insuficiente no destino: precisa de \(size(needed)), há \(size(available))."
        case .unsupportedItem(let path): return "tipo de arquivo não suportado: \(path)"
        case .onlyInCloud(let path): return "está só na nuvem, não neste Mac: \(path)"
        case .copyMismatch(let paths): return "a cópia não confere com o original (\(list(paths))); original mantido"
        case .sourceChanged: return "o original mudou durante a cópia; original mantido"
        case .cancelled: return "interrompido; original mantido"
        case .archiveMissing: return "A cópia arquivada não foi encontrada. O NAS está montado?"
        case .archiveChanged(let paths):
            return "A cópia arquivada não confere com o manifesto: foi alterada depois de arquivada (\(list(paths))). Nada foi restaurado."
        case .originalPathTaken: return "Já existe algo no caminho original; nada foi sobrescrito."
        case .unsafeOriginalPath: return "Recusado: o caminho original do manifesto não é permitido."
        }
    }
}

/// Arquiva itens escolhidos pelo usuário em outro volume (M4): copiar → conferir o SHA-256 da
/// cópia → registrar no manifesto → só então mandar o original para a Lixeira.
///
/// O único `removeItem` daqui é para a cópia temporária que esta execução criou.
public enum Archive {
    /// Cópia do manifesto que acompanha os arquivos no destino.
    public static let remoteManifestName = "macdoctor-manifesto.jsonl"

    public static func defaultManifest(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL {
        home.appendingPathComponent(".config/macdoctor/archive.jsonl")
    }

    // MARK: Plano

    public static func plan(
        paths: [String],
        destination: URL,
        home: URL = FileManager.default.homeDirectoryForCurrentUser,
        excluding: Exclusions = .none,
        requireOtherVolume: Bool = true
    ) throws -> ArchivePlan {
        let target = destination.standardizedFileURL.resolvingSymlinksInPath()
        guard isFolder(target), let volume = Volumes.info(for: target) else { throw ArchiveError.destinationMissing }
        if requireOtherVolume, volume.path == Volumes.info(for: home)?.path { throw ArchiveError.sameVolume }

        var refused: [SkippedItem] = []
        var candidates: [URL] = []
        for path in paths {
            if let reason = refusal(path, home: home, excluding: excluding) {
                refused.append(SkippedItem(path: path, reason: reason))
            } else if let url = try? Safety.validateChosen(path: path, home: home) {
                candidates.append(url)
            }
        }

        var items: [ArchiveItem] = []
        let homePath = home.standardizedFileURL.resolvingSymlinksInPath().path
        for (i, url) in candidates.enumerated() {
            let repeated = candidates[..<i].contains { $0.path.lowercased() == url.path.lowercased() }
            let inside = candidates.contains { url.path.lowercased().hasPrefix($0.path.lowercased() + "/") }
            if repeated || inside {
                refused.append(SkippedItem(path: url.path, reason: "já incluído em outro item da lista"))
                continue
            }
            let final = target.appendingPathComponent(String(url.path.dropFirst(homePath.count + 1)))
            if exists(final) {
                refused.append(SkippedItem(path: url.path, reason: "já existe no destino: \(final.path)"))
                continue
            }
            do {
                let entries = try list(url)
                items.append(ArchiveItem(
                    path: url.path, destination: final.path, bytes: entries.reduce(0) { $0 + $1.size },
                    fileCount: entries.filter { $0.kind == .file }.count, companions: []))
            } catch {
                refused.append(SkippedItem(path: url.path, reason: describe(error)))
            }
        }
        let selected = items.map { $0.path.lowercased() }
        for i in items.indices {
            items[i].companions = companions(of: URL(fileURLWithPath: items[i].path))
                .filter { c in !selected.contains { c.path.lowercased() == $0 || c.path.lowercased().hasPrefix($0 + "/") } }
                .map(\.lastPathComponent)
        }
        let bytes = items.reduce(0) { $0 + $1.bytes }
        try checkSpace(needed: bytes, available: volume.availableBytes)
        return ArchivePlan(destination: target.path, items: items, refused: refused, bytes: bytes)
    }

    static func checkSpace(needed: Int64, available: Int64) throws {
        guard needed <= available else { throw ArchiveError.notEnoughSpace(needed: needed, available: available) }
    }

    // MARK: Mover

    /// Executa o plano, um item por vez. Falha num item mantém o original e segue para o
    /// próximo; falha no manifesto interrompe tudo.
    public static func apply(
        _ plan: ArchivePlan,
        home: URL = FileManager.default.homeDirectoryForCurrentUser,
        excluding: Exclusions = .none,
        manifest: URL,
        progress: ScanProgress? = nil,
        copy: (URL, URL, ScanProgress?) throws -> Void = systemCopy,
        moveToTrash: (URL) throws -> URL = Trash.systemTrash
    ) throws -> ArchiveOutcome {
        let local = try JSONLines(manifest)
        guard isFolder(URL(fileURLWithPath: plan.destination)) else { throw ArchiveError.destinationMissing }
        let remote = try JSONLines(URL(fileURLWithPath: plan.destination).appendingPathComponent(remoteManifestName))

        var archived: [ArchiveRecord] = []
        var failures: [SkippedItem] = []
        for item in plan.items {
            let source = URL(fileURLWithPath: item.path)
            if let reason = refusal(item.path, home: home, excluding: excluding) {
                failures.append(SkippedItem(path: item.path, reason: reason))
                continue
            }
            let record: ArchiveRecord
            do {
                let before = try list(source)
                let files = try transfer(
                    from: source, to: URL(fileURLWithPath: item.destination), expected: nil,
                    progress: progress, copy: copy, sourceIsUnchanged: { try list(source) == before })
                record = ArchiveRecord(
                    id: String(UUID().uuidString.prefix(8)).lowercased(),
                    date: Date(timeIntervalSince1970: Date().timeIntervalSince1970.rounded(.down)),
                    originalPath: item.path, archivedPath: item.destination,
                    bytes: files.reduce(0) { $0 + $1.size }, files: files)
            } catch {
                failures.append(SkippedItem(path: item.path, reason: describe(error)))
                if progress?.isCancelled == true { break }
                continue
            }
            // Registrado antes da Lixeira: se o registro falhar, o original ainda está no lugar.
            try local.append(record)
            try remote.append(record)
            do {
                _ = try moveToTrash(source)
                archived.append(record)
            } catch {
                failures.append(SkippedItem(
                    path: item.path,
                    reason: "copiado e conferido, mas o original não foi para a Lixeira: \(error.localizedDescription)"))
            }
            if progress?.isCancelled == true { break }
        }
        return ArchiveOutcome(archived: archived, failures: failures)
    }

    // MARK: Restaurar

    /// Registros do manifesto, do mais antigo para o mais novo. Arquivo ausente = nenhum.
    /// Linha ilegível (ex.: gravação interrompida) é pulada, para não impedir as outras.
    public static func records(_ manifest: URL) throws -> [ArchiveRecord] {
        guard FileManager.default.fileExists(atPath: manifest.path) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try Data(contentsOf: manifest).split(separator: UInt8(ascii: "\n"))
            .compactMap { try? decoder.decode(ArchiveRecord.self, from: Data($0)) }
    }

    /// Por id, ou pelo caminho original (o registro mais recente).
    public static func lookup(_ key: String, in records: [ArchiveRecord]) -> ArchiveRecord? {
        records.last { $0.id == key || $0.originalPath == key }
    }

    /// Copia o item de volta para o caminho original, conferindo com o manifesto antes e depois.
    /// A cópia arquivada continua no destino.
    public static func restore(
        _ record: ArchiveRecord,
        home: URL = FileManager.default.homeDirectoryForCurrentUser,
        progress: ScanProgress? = nil,
        copy: (URL, URL, ScanProgress?) throws -> Void = systemCopy
    ) throws {
        // O manifesto é um arquivo comum: um caminho adulterado não pode levar a gravar em qualquer lugar.
        guard let original = try? Safety.validateChosen(path: record.originalPath, home: home),
              original.path == record.originalPath else { throw ArchiveError.unsafeOriginalPath }
        guard !exists(original) else { throw ArchiveError.originalPathTaken }
        let source = URL(fileURLWithPath: record.archivedPath)
        guard exists(source) else { throw ArchiveError.archiveMissing }
        if let volume = Volumes.info(for: home) {
            try checkSpace(needed: record.bytes, available: volume.availableBytes)
        }
        _ = try transfer(from: source, to: original, expected: record.files,
                         progress: progress, copy: copy, sourceIsUnchanged: { true })
    }

    // MARK: Cópia conferida

    /// Copia para um nome temporário ao lado de `final`, confere e só então dá o nome definitivo.
    /// Em qualquer falha, a cópia temporária é removida e `final` não aparece.
    private static func transfer(
        from source: URL, to final: URL, expected: [ArchivedFile]?, progress: ScanProgress?,
        copy: (URL, URL, ScanProgress?) throws -> Void, sourceIsUnchanged: () throws -> Bool
    ) throws -> [ArchivedFile] {
        guard !exists(final) else { throw CocoaError(.fileWriteFileExists) }
        let original = try fingerprint(source, progress: progress)
        if let expected {
            let changed = differences(expected, original)
            guard changed.isEmpty else { throw ArchiveError.archiveChanged(changed) }
        }
        let folder = final.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let partial = folder.appendingPathComponent(".macdoctor-parcial-\(UUID().uuidString)")
        var finished = false
        defer { if !finished { try? FileManager.default.removeItem(at: partial) } }

        try copy(source, partial, progress)
        try checkCancelled(progress)
        guard exists(partial) else { throw ArchiveError.copyMismatch([""]) }
        // Grava no disco de destino antes de conferir. Nem todo volume de rede tem essa operação.
        let sync = sync_volume_np(partial.path, SYNC_VOLUME_FULLSYNC | SYNC_VOLUME_WAIT)
        guard sync == 0 || sync == ENOTSUP || sync == EINVAL else {
            throw POSIXError(POSIXErrorCode(rawValue: sync) ?? .EIO)
        }
        let reference = expected ?? original
        let wrong = differences(reference, try fingerprint(partial, progress: progress, flush: true))
        guard wrong.isEmpty else { throw ArchiveError.copyMismatch(wrong) }
        guard try sourceIsUnchanged() else { throw ArchiveError.sourceChanged }
        try checkCancelled(progress)
        guard !exists(final) else { throw CocoaError(.fileWriteFileExists) }
        try FileManager.default.moveItem(at: partial, to: final)
        finished = true
        return reference
    }

    /// Cópia do sistema (`copyfile`), com datas, permissões e atributos, sem seguir links e com
    /// cancelamento no meio de um arquivo grande.
    public static func systemCopy(_ source: URL, _ target: URL, _ progress: ScanProgress?) throws {
        final class Context {
            let progress: ScanProgress?
            var last: Int64 = 0
            init(_ progress: ScanProgress?) { self.progress = progress }
        }
        let context = Context(progress)
        let state = copyfile_state_alloc()
        defer { copyfile_state_free(state) }
        let callback: copyfile_callback_t = { what, stage, state, _, _, raw in
            guard let raw else { return COPYFILE_CONTINUE }
            let context = Unmanaged<Context>.fromOpaque(raw).takeUnretainedValue()
            if context.progress?.isCancelled == true || stage == COPYFILE_ERR { return COPYFILE_QUIT }
            if what == COPYFILE_COPY_DATA, stage == COPYFILE_PROGRESS {
                var copied: off_t = 0
                copyfile_state_get(state, UInt32(COPYFILE_STATE_COPIED), &copied)
                // O contador recomeça a cada arquivo.
                context.progress?.add(bytes: copied >= context.last ? copied - context.last : copied)
                context.last = copied
            }
            return COPYFILE_CONTINUE
        }
        copyfile_state_set(state, UInt32(COPYFILE_STATE_STATUS_CB), unsafeBitCast(callback, to: UnsafeRawPointer.self))
        copyfile_state_set(state, UInt32(COPYFILE_STATE_STATUS_CTX), Unmanaged.passUnretained(context).toOpaque())
        let flags = COPYFILE_ACL | COPYFILE_STAT | COPYFILE_XATTR | COPYFILE_DATA
            | COPYFILE_RECURSIVE | COPYFILE_EXCL | COPYFILE_NOFOLLOW_SRC | COPYFILE_NOFOLLOW_DST
        errno = 0
        let status = withExtendedLifetime(context) {
            copyfile(source.path, target.path, state, copyfile_flags_t(flags))
        }
        guard status == 0 else {
            let code = errno
            try checkCancelled(progress)
            throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
        }
    }

    /// SHA-256 de tudo o que há no item, em ordem de caminho.
    static func fingerprint(_ url: URL, progress: ScanProgress? = nil, flush: Bool = false) throws -> [ArchivedFile] {
        try list(url).map { entry in
            let file = entry.path.isEmpty ? url : url.appendingPathComponent(entry.path)
            var content: String?
            var fork: String?
            if entry.kind == .file {
                content = try sha256(file.path, progress: progress, flush: flush)
                progress?.add(bytes: 0, files: 1)
                if getxattr(file.path, "com.apple.ResourceFork", nil, 0, 0, XATTR_NOFOLLOW) > 0 {
                    fork = try sha256(file.path + "/..namedfork/rsrc", progress: progress, flush: false)
                }
            }
            return ArchivedFile(
                path: entry.path.precomposedStringWithCanonicalMapping, kind: entry.kind, size: entry.size,
                sha256: content, resourceForkSHA256: fork, linkTarget: entry.linkTarget)
        }
        .sorted { $0.path < $1.path }
    }

    private static func sha256(_ path: String, progress: ScanProgress?, flush: Bool) throws -> String {
        let handle = try FileHandle(forReadingFrom: URL(fileURLWithPath: path))
        defer { try? handle.close() }
        // Reler do disco, e não do que acabou de ser gravado na memória.
        if flush { fsync(handle.fileDescriptor) }
        _ = fcntl(handle.fileDescriptor, F_NOCACHE, 1)
        var hash = SHA256()
        while true {
            try checkCancelled(progress)
            let count = try autoreleasepool { () -> Int in
                let chunk = try handle.read(upToCount: 4 << 20) ?? Data()
                hash.update(data: chunk)
                return chunk.count
            }
            if count == 0 { break }
            progress?.add(bytes: Int64(count))
        }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// Caminhos que faltam, sobram ou diferem. Ignora na cópia os arquivos auxiliares que o macOS
    /// cria em volumes que não são do Mac (`._nome`, `.DS_Store`).
    static func differences(_ expected: [ArchivedFile], _ actual: [ArchivedFile]) -> [String] {
        let reference = Dictionary(expected.map { ($0.path, $0) }, uniquingKeysWith: { a, _ in a })
        let found = Dictionary(actual.map { ($0.path, $0) }, uniquingKeysWith: { a, _ in a })
        let missingOrDifferent = reference.filter { found[$0.key] != $0.value }.keys
        let extra = found.keys.filter { path in
            let name = (path as NSString).lastPathComponent
            return reference[path] == nil && !name.hasPrefix("._") && name != ".DS_Store"
        }
        return (missingOrDifferent + extra).sorted()
    }

    // MARK: Leitura do disco

    /// Metadados de uma entrada; dois `list` iguais = nada mudou no item.
    private struct Entry: Equatable {
        let path: String
        let kind: ArchivedFile.Kind
        let size: Int64
        let linkTarget: String?
        let inode: UInt64
        let seconds: Int
        let nanoseconds: Int
    }

    /// Tudo o que há em `url`, inclusive ela (caminho vazio). Lança se algo não puder ser lido:
    /// não dá para arquivar o que não se consegue conferir.
    private static func list(_ url: URL) throws -> [Entry] {
        var entries: [Entry] = []
        var pending = [""]
        while let path = pending.popLast() {
            let full = path.isEmpty ? url.path : url.path + "/" + path
            var info = stat()
            guard lstat(full, &info) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
            let kind: ArchivedFile.Kind
            var target: String?
            switch info.st_mode & S_IFMT {
            case S_IFREG:
                guard info.st_flags & 0x4000_0000 == 0 else { throw ArchiveError.onlyInCloud(full) }  // SF_DATALESS
                kind = .file
            case S_IFLNK:
                kind = .link
                target = try FileManager.default.destinationOfSymbolicLink(atPath: full)
            case S_IFDIR:
                kind = .folder
                for name in try FileManager.default.contentsOfDirectory(atPath: full) {
                    pending.append(path.isEmpty ? name : path + "/" + name)
                }
            default: throw ArchiveError.unsupportedItem(full)
            }
            entries.append(Entry(
                path: path, kind: kind, size: kind == .file ? Int64(info.st_size) : 0, linkTarget: target,
                inode: info.st_ino, seconds: info.st_mtimespec.tv_sec, nanoseconds: info.st_mtimespec.tv_nsec))
        }
        return entries.sorted { $0.path < $1.path }
    }

    private static func exists(_ url: URL) -> Bool {
        var info = stat()
        return lstat(url.path, &info) == 0
    }

    private static func isFolder(_ url: URL) -> Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) && isDirectory.boolValue
    }

    /// Motivo para não arquivar o item, ou `nil`.
    private static func refusal(_ path: String, home: URL, excluding: Exclusions) -> String? {
        guard !path.isEmpty else { return "caminho vazio" }
        let given = URL(fileURLWithPath: Safety.expand(path, home: home)).standardizedFileURL
        var info = stat()
        guard lstat(given.path, &info) == 0 else { return "não existe ou não pode ser lido" }
        if info.st_mode & S_IFMT == S_IFLNK { return "atalho (link simbólico)" }
        guard let url = try? Safety.validateChosen(path: path, home: home)
        else { return "pasta padrão, protegida ou fora da pasta pessoal" }
        var parent = url.deletingLastPathComponent()
        while (try? Safety.validateChosen(path: parent.path, home: home)) != nil {
            if (try? parent.resourceValues(forKeys: [.isPackageKey]))?.isPackage == true {
                return "fica dentro do pacote \(parent.path); arquive o pacote inteiro"
            }
            parent = parent.deletingLastPathComponent()
        }
        return Trash.exclusionReason(url, excluding: excluding)
    }

    /// Arquivos vizinhos sem os quais este não abre: partes de um shapefile e biblioteca do EndNote.
    private static func companions(of url: URL) -> [URL] {
        let shapefile: Set<String> = ["shp", "shx", "dbf", "prj", "cpg", "sbn", "sbx", "qix"]
        func neighbors(_ url: URL) -> [URL] {
            let folder = url.deletingLastPathComponent()
            return ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted()
                .map { folder.appendingPathComponent($0) }
                .filter { $0.lastPathComponent != url.lastPathComponent
                    && stem($0) == stem(url) }
        }
        func stem(_ url: URL) -> String { url.deletingPathExtension().lastPathComponent.lowercased() }
        func ext(_ url: URL) -> String { url.pathExtension.lowercased() }

        if shapefile.contains(ext(url)) {
            let parts = neighbors(url).filter { shapefile.contains(ext($0)) }
            return ext(url) == "shp" || parts.contains { ext($0) == "shp" } ? parts : []
        }
        if ext(url) == "enl" { return neighbors(url).filter { ext($0) == "data" } }
        var folder = url
        while folder.path != "/" {
            if ext(folder) == "data" { return neighbors(folder).filter { ext($0) == "enl" } }
            folder = folder.deletingLastPathComponent()
        }
        return []
    }

    private static func checkCancelled(_ progress: ScanProgress?) throws {
        if progress?.isCancelled == true { throw ArchiveError.cancelled }
    }

    private static func describe(_ error: Error) -> String {
        (error as? ArchiveError)?.message ?? error.localizedDescription
    }
}
