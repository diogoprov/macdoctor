import Foundation
import MacDoctorCore

/// Uma cópia que iria para a Lixeira.
public struct CopyItem: Codable, Sendable, Equatable {
    public let path: String
    /// Espaço em disco. Zero se o espaço já foi contado em outro clone da lista.
    public let bytes: Int64
    /// Sincroniza com o iCloud: mandar para a Lixeira a tira também dos outros aparelhos.
    public let inICloud: Bool
}

/// O que `trash-copy` faria. Montar o plano não muda nada no disco.
public struct CopyPlan: Codable, Sendable, Equatable {
    /// A cópia que fica.
    public let keep: String
    public let sha256: String
    /// Na ordem em que foram pedidas.
    public let items: [CopyItem]
    public let refused: [SkippedItem]
    public let bytes: Int64

    /// O mesmo plano, só com parte das cópias.
    public func selecting(_ paths: Set<String>) -> CopyPlan {
        let chosen = items.filter { paths.contains($0.path) }
        return CopyPlan(keep: keep, sha256: sha256, items: chosen, refused: refused,
                        bytes: chosen.reduce(0) { $0 + $1.bytes })
    }
}

public enum TrashCopyError: Error, Equatable, Sendable {
    case cannotKeep(String)
    case keepChanged

    /// Mensagem para o usuário.
    public var message: String {
        switch self {
        case .cannotKeep(let reason): return "A cópia que ficaria não serve: \(reason). Nada foi feito."
        case .keepChanged: return "A cópia que ficaria mudou ou sumiu desde a simulação; nada mais foi movido."
        }
    }
}

/// Manda para a Lixeira cópias escolhidas uma a uma, desde que outra cópia idêntica, também
/// escolhida, fique onde está (M4). Nunca decide sozinho qual fica.
public enum TrashCopy {
    /// Valor de `ruleID` no registro de ações, que é o mesmo do `trash`.
    static let recordID = "trash-copy"

    /// Lança `CancellationError` se `progress` for cancelado.
    public static func plan(
        paths: [String],
        keep: String,
        home: URL = FileManager.default.homeDirectoryForCurrentUser,
        excluding: Exclusions = .none,
        progress: ScanProgress? = nil,
        isInICloud: (URL) -> Bool = { FileManager.default.isUbiquitousItem(at: $0) }
    ) throws -> CopyPlan {
        let kept = located(keep, home: home)
        if let reason = keepRefusal(kept, home: home) { throw TrashCopyError.cannotKeep(reason) }
        guard let keptFile = FileState(kept) else { throw TrashCopyError.cannotKeep("não existe ou não pode ser lida") }
        let hash: String
        do {
            hash = try FileHash.sha256(kept.path, progress: progress)
        } catch let error as CancellationError {
            throw error
        } catch {
            throw TrashCopyError.cannotKeep("não pode ser lida")
        }

        var items: [CopyItem] = []
        var refused: [SkippedItem] = []
        var seen: [FileState] = []
        var clones = Set<UInt64>()
        for path in paths {
            let url = located(path, home: home)
            func refuse(_ reason: String) { refused.append(SkippedItem(path: url.path, reason: reason)) }

            if let reason = refusal(url, home: home, excluding: excluding) { refuse(reason); continue }
            guard let file = FileState(url) else { refuse("não existe ou não pode ser lido"); continue }
            if file.isSameFile(as: keptFile) { refuse("é a própria cópia que fica"); continue }
            if seen.contains(where: { $0.isSameFile(as: file) }) { refuse("repetido na lista"); continue }
            seen.append(file)
            if file.links > 1 { refuse("tem \(file.links) nomes no disco (hardlinks): apagar um não libera espaço"); continue }
            let clone = Duplicates.cloneID(url.path)
            if let clone, clone == Duplicates.cloneID(kept.path) {
                refuse("divide o espaço com a cópia que fica (clone): apagar não libera espaço")
                continue
            }
            do {
                guard file.size == keptFile.size, try FileHash.sha256(url.path, progress: progress) == hash
                else { refuse("o conteúdo é diferente do da cópia que fica"); continue }
            } catch let error as CancellationError {
                throw error
            } catch {
                refuse("não pode ser lido")
                continue
            }
            let isCounted = clone.map { !clones.insert($0).inserted } ?? false
            items.append(CopyItem(path: url.path, bytes: isCounted ? 0 : file.allocated, inICloud: isInICloud(url)))
        }
        return CopyPlan(keep: kept.path, sha256: hash, items: items, refused: refused,
                        bytes: items.reduce(0) { $0 + $1.bytes })
    }

    /// Executa o plano. Relê a cópia que fica e cada cópia que sai logo antes de mover: o disco
    /// pode ter mudado desde a simulação. Falha num item não impede os outros; se a cópia que
    /// fica mudar, ou o registro falhar, tudo para.
    public static func apply(
        _ plan: CopyPlan,
        home: URL = FileManager.default.homeDirectoryForCurrentUser,
        excluding: Exclusions = .none,
        log: URL,
        progress: ScanProgress? = nil,
        moveToTrash: (URL) throws -> URL = Trash.systemTrash
    ) throws -> TrashOutcome {
        // O registro é aberto antes de mover: sem ele, nada acontece.
        let records = try JSONLines(log)
        let kept = URL(fileURLWithPath: plan.keep)
        guard keepRefusal(kept, home: home) == nil, let keptFile = FileState(kept) else { throw TrashCopyError.keepChanged }

        var moved: [TrashRecord] = []
        var failures: [SkippedItem] = []
        do {
            guard try FileHash.sha256(kept.path, progress: progress) == plan.sha256 else { throw TrashCopyError.keepChanged }
            for item in plan.items {
                let url = URL(fileURLWithPath: item.path)
                func skip(_ reason: String) { failures.append(SkippedItem(path: item.path, reason: reason)) }

                if let reason = refusal(url, home: home, excluding: excluding) { skip(reason); continue }
                guard let file = FileState(url), !file.isSameFile(as: keptFile) else { skip("mudou desde a simulação"); continue }
                let hash: String
                do {
                    hash = try FileHash.sha256(url.path, progress: progress)
                } catch let error as CancellationError {
                    throw error
                } catch {
                    skip("não pode ser lido")
                    continue
                }
                guard hash == plan.sha256, FileState(url) == file else { skip("mudou desde a simulação"); continue }
                // Por último, para que nada demorado separe esta checagem da Lixeira.
                guard FileState(kept) == keptFile else { throw TrashCopyError.keepChanged }
                let destination: URL
                do {
                    destination = try moveToTrash(url)
                } catch {
                    skip(error.localizedDescription)
                    continue
                }
                let record = TrashRecord(
                    date: Date(), ruleID: recordID, originalPath: item.path,
                    trashedPath: destination.path, bytes: item.bytes, keptPath: plan.keep)
                moved.append(record)
                try records.append(record)
            }
        } catch is CancellationError {
            // O que já foi movido está no registro; o resto fica onde está.
            for item in plan.items.dropFirst(moved.count + failures.count) {
                failures.append(SkippedItem(path: item.path, reason: "interrompido"))
            }
        } catch TrashCopyError.keepChanged where !moved.isEmpty {
            for item in plan.items.dropFirst(moved.count + failures.count) {
                failures.append(SkippedItem(path: item.path, reason: "a cópia que ficaria mudou ou sumiu"))
            }
        }
        return TrashOutcome(moved: moved, failures: failures)
    }

    // MARK: Travas

    /// Resolve atalhos nas pastas do caminho, mas não no próprio item: um atalho é recusado.
    private static func located(_ path: String, home: URL) -> URL {
        let url = URL(fileURLWithPath: Safety.expand(path, home: home)).standardizedFileURL
        var info = stat()
        if lstat(url.path, &info) == 0, info.st_mode & S_IFMT != S_IFLNK {
            return url.resolvingSymlinksInPath()  // também acerta maiúsculas e minúsculas
        }
        return url.deletingLastPathComponent().resolvingSymlinksInPath().appendingPathComponent(url.lastPathComponent)
    }

    /// A cópia que fica pode estar em Documents, numa biblioteca ou num repositório, mas não
    /// onde outro programa a apagaria (`~/Library`, a Lixeira e outras pastas ocultas).
    private static func keepRefusal(_ url: URL, home: URL) -> String? {
        if let reason = notAPlainFile(url) { return reason }
        guard let safe = try? Safety.validateChosen(path: url.path, home: home), safe.path == url.path, !isHidden(url, home: home)
        else { return "está em ~/Library, numa pasta oculta ou fora da pasta pessoal" }
        return nil
    }

    private static func refusal(_ url: URL, home: URL, excluding: Exclusions) -> String? {
        if let reason = notAPlainFile(url) { return reason }
        guard let safe = try? Safety.validate(path: url.path, home: home), safe.path == url.path,
              (try? Safety.validateChosen(path: url.path, home: home)) != nil
        else { return "pasta protegida ou fora da pasta pessoal" }
        if isHidden(url, home: home) { return "oculto ou dentro de uma pasta oculta" }
        return Trash.exclusionReason(url, excluding: excluding) ?? ownerReason(url, home: home)
    }

    private static func notAPlainFile(_ url: URL) -> String? {
        var info = stat()
        guard lstat(url.path, &info) == 0 else { return "não existe ou não pode ser lido" }
        if info.st_mode & S_IFMT == S_IFLNK { return "atalho (link simbólico)" }
        if info.st_mode & S_IFMT != S_IFREG { return "não é um arquivo" }
        if info.st_size == 0 { return "arquivo vazio" }
        if info.st_flags & 0x4000_0000 != 0 { return "está só na nuvem, não neste Mac" }  // SF_DATALESS
        return nil
    }

    private static func isHidden(_ url: URL, home: URL) -> Bool {
        let homePath = home.standardizedFileURL.resolvingSymlinksInPath().path
        return url.path.dropFirst(homePath.count).split(separator: "/").contains { $0.hasPrefix(".") }
    }

    /// O arquivo faz parte de algo que quebraria ou mudaria sem ele?
    private static func ownerReason(_ url: URL, home: URL) -> String? {
        let homePath = home.standardizedFileURL.resolvingSymlinksInPath().path
        var folder = url.deletingLastPathComponent()
        while folder.path.count > homePath.count {
            if (try? folder.resourceValues(forKeys: [.isPackageKey]))?.isPackage == true {
                return "fica dentro do pacote \(folder.lastPathComponent)"
            }
            if folder.pathExtension.lowercased() == "data" {
                return "faz parte de uma biblioteca do EndNote (\(folder.lastPathComponent))"
            }
            if FileManager.default.fileExists(atPath: folder.appendingPathComponent("zotero.sqlite").path) {
                return "faz parte da biblioteca do Zotero"
            }
            if FileManager.default.fileExists(atPath: folder.appendingPathComponent(".git").path) {
                return "fica dentro do repositório git \(folder.lastPathComponent)"
            }
            folder = folder.deletingLastPathComponent()
        }
        return nil
    }
}

/// O bastante para saber se um arquivo é o mesmo e se mudou.
private struct FileState: Equatable {
    let device: dev_t
    let inode: ino_t
    let size: Int64
    let allocated: Int64
    let links: Int
    let modified: Int
    let modifiedNanoseconds: Int

    init?(_ url: URL) {
        var info = stat()
        guard lstat(url.path, &info) == 0 else { return nil }
        device = info.st_dev
        inode = info.st_ino
        size = Int64(info.st_size)
        allocated = Int64(info.st_blocks) * 512
        links = Int(info.st_nlink)
        modified = info.st_mtimespec.tv_sec
        modifiedNanoseconds = info.st_mtimespec.tv_nsec
    }

    func isSameFile(as other: FileState) -> Bool { device == other.device && inode == other.inode }
}
