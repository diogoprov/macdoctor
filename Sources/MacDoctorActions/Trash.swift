import Foundation
import MacDoctorCore

/// Um item da pasta da regra que iria para a Lixeira.
public struct TrashItem: Codable, Sendable, Equatable {
    public let path: String
    public let bytes: Int64
    public let fileCount: Int
}

/// Um item que fica onde está, e por quê.
public struct SkippedItem: Codable, Sendable, Equatable {
    public let path: String
    public let reason: String
}

/// O que `trash` faria. Montar o plano não muda nada no disco.
public struct TrashPlan: Codable, Sendable, Equatable {
    public let rule: Rule
    public let path: String
    /// Do maior para o menor.
    public let items: [TrashItem]
    public let skipped: [SkippedItem]
    public let bytes: Int64
}

/// Uma linha do registro de ações.
public struct TrashRecord: Codable, Sendable, Equatable {
    public let date: Date
    public let ruleID: String
    public let originalPath: String
    public let trashedPath: String
    public let bytes: Int64
}

public struct TrashOutcome: Sendable, Equatable {
    public let moved: [TrashRecord]
    public let failures: [SkippedItem]
}

public enum TrashError: Error, Equatable, Sendable {
    case unknownRule(String)
    case notTrashable(Rule)
    case unsafePath(Safety.Violation)
    /// A pasta é, ou fica dentro de, uma pasta que uma regra do pacote manda tratar de outro jeito.
    case guardedByRule(String)
    case excluded
    case missingFolder

    /// Mensagem para o usuário.
    public var message: String {
        switch self {
        case .unknownRule(let id): return "Regra desconhecida: \"\(id)\". Veja os ids com `macdoctor diagnose --json`."
        case .notTrashable(let rule):
            return "A regra \"\(rule.id)\" não sugere a Lixeira (ação: \(rule.action.rawValue)); nada foi feito."
                + (rule.note.map { "\n\($0)" } ?? "")
        case .unsafePath(.outsideHome): return "Recusado: caminho fora da pasta pessoal."
        case .unsafePath(.protectedPath): return "Recusado: caminho numa pasta protegida."
        case .guardedByRule(let id): return "Recusado: a regra \"\(id)\" do pacote não permite mandar esta pasta para a Lixeira."
        case .excluded: return "A pasta está na lista de exclusões; nada foi feito."
        case .missingFolder: return "A pasta da regra não existe ou não pode ser lida."
        }
    }
}

/// Manda o conteúdo da pasta de uma regra para a Lixeira (M3). A pasta em si fica, vazia.
/// Nunca apaga: a única escrita fora do registro é `FileManager.trashItem`.
public enum Trash {
    /// Registro das ações, uma linha JSON por item. Fora de `~/Library/Logs`, que é alvo de regra.
    public static func defaultLog(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL {
        home.appendingPathComponent(".config/macdoctor/actions.jsonl")
    }

    public static func plan(
        ruleID: String,
        rules: RuleSet,
        home: URL = FileManager.default.homeDirectoryForCurrentUser,
        excluding: Exclusions = .none,
        progress: ScanProgress? = nil
    ) throws -> TrashPlan {
        guard let rule = rules.rules.first(where: { $0.id == ruleID }) else { throw TrashError.unknownRule(ruleID) }
        guard rule.action == .trash else { throw TrashError.notTrashable(rule) }
        let folder: URL
        do {
            folder = try Safety.validate(path: rule.path, home: home)
        } catch let violation as Safety.Violation {
            throw TrashError.unsafePath(violation)
        }

        // As regras do pacote valem sempre, mesmo com um arquivo de regras externo.
        let bundled = guarded(try RuleSet.bundled(home: home), home: home)
        if let owner = bundled.first(where: { isSameOrInside(folder.path, $0.path) }) {
            throw TrashError.guardedByRule(owner.id)
        }
        guard !excluding.covers(folder.path) else { throw TrashError.excluded }
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path) else {
            throw TrashError.missingFolder
        }

        let owners = bundled + guarded(rules, home: home)
        var items: [TrashItem] = []
        var skipped: [SkippedItem] = []
        for name in names.sorted() {
            if progress?.isCancelled == true { break }
            let url = folder.appendingPathComponent(name)
            if let reason = refusal(url, home: home, excluding: excluding) {
                skipped.append(SkippedItem(path: url.path, reason: reason))
            } else if let owner = owners.first(where: { isSameOrInside($0.path, url.path) }) {
                skipped.append(SkippedItem(path: url.path, reason: "contém a pasta da regra \(owner.id), que não vai para a Lixeira"))
            } else if let bytes = fileSize(url) {
                items.append(TrashItem(path: url.path, bytes: bytes, fileCount: 1))
            } else {
                let scan = Scanner.size(of: url, progress: progress, excluding: excluding)
                if scan.unreadable > 0 {
                    skipped.append(SkippedItem(path: url.path, reason: "tem partes que não puderam ser lidas"))
                } else {
                    items.append(TrashItem(path: url.path, bytes: scan.bytes, fileCount: scan.fileCount))
                }
            }
        }
        items.sort { ($1.bytes, $0.path) < ($0.bytes, $1.path) }
        return TrashPlan(
            rule: rule, path: folder.path, items: items, skipped: skipped,
            bytes: items.reduce(0) { $0 + $1.bytes })
    }

    /// Executa o plano. Cada item é validado de novo, porque o disco pode ter mudado desde a
    /// simulação. Falha num item não impede os outros; falha no registro interrompe tudo.
    public static func apply(
        _ plan: TrashPlan,
        home: URL = FileManager.default.homeDirectoryForCurrentUser,
        excluding: Exclusions = .none,
        log: URL,
        moveToTrash: (URL) throws -> URL = systemTrash
    ) throws -> TrashOutcome {
        // O registro é aberto antes de mover: sem ele, nada acontece.
        try FileManager.default.createDirectory(
            at: log.deletingLastPathComponent(), withIntermediateDirectories: true)
        if !FileManager.default.fileExists(atPath: log.path) { try Data().write(to: log) }
        let handle = try FileHandle(forWritingTo: log)
        defer { try? handle.close() }
        try handle.seekToEnd()
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]

        var moved: [TrashRecord] = []
        var failures: [SkippedItem] = []
        for item in plan.items {
            let url = URL(fileURLWithPath: item.path)
            if let reason = refusal(url, home: home, excluding: excluding) {
                failures.append(SkippedItem(path: item.path, reason: reason))
                continue
            }
            let destination: URL
            do {
                destination = try moveToTrash(url)
            } catch {
                failures.append(SkippedItem(path: item.path, reason: error.localizedDescription))
                continue
            }
            let record = TrashRecord(
                date: Date(), ruleID: plan.rule.id, originalPath: item.path,
                trashedPath: destination.path, bytes: item.bytes)
            moved.append(record)
            try handle.write(contentsOf: try encoder.encode(record) + Data("\n".utf8))
        }
        return TrashOutcome(moved: moved, failures: failures)
    }

    /// A Lixeira do macOS. Devolve onde o item foi parar.
    public static func systemTrash(_ url: URL) throws -> URL {
        var result: NSURL?
        try FileManager.default.trashItem(at: url, resultingItemURL: &result)
        return (result as URL?) ?? url
    }

    /// Tamanho em disco de um arquivo solto; `nil` se for uma pasta (o `Scanner` só mede pastas).
    private static func fileSize(_ url: URL) -> Int64? {
        guard let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .totalFileAllocatedSizeKey]),
              values.isDirectory == false
        else { return nil }
        return Int64(values.totalFileAllocatedSize ?? 0)
    }

    /// Motivo para não mexer no item, ou `nil`.
    private static func refusal(_ url: URL, home: URL, excluding: Exclusions) -> String? {
        guard let type = try? FileManager.default.attributesOfItem(atPath: url.path)[.type] as? FileAttributeType
        else { return "não existe mais ou não pode ser lido" }
        if type == .typeSymbolicLink { return "atalho (link simbólico)" }
        // Se resolver os links muda o caminho, alguma pasta acima do item foi trocada por um atalho.
        guard let safe = try? Safety.validate(path: url.path, home: home), safe.path == url.path
        else { return "pasta protegida ou fora da pasta pessoal" }
        if excluding.covers(url.path) { return "na lista de exclusões" }
        let real = url.resolvingSymlinksInPath().path
        if excluding.paths.contains(where: { isSameOrInside(URL(fileURLWithPath: $0).resolvingSymlinksInPath().path, real) }) {
            return "contém uma pasta da lista de exclusões"
        }
        return nil
    }

    /// Pastas das regras que não sugerem a Lixeira.
    private static func guarded(_ rules: RuleSet, home: URL) -> [(id: String, path: String)] {
        rules.rules.filter { $0.action != .trash }.compactMap { rule in
            (try? Safety.validate(path: rule.path, home: home)).map { (rule.id, $0.path) }
        }
    }

    /// Sem diferenciar maiúsculas, como o APFS padrão.
    private static func isSameOrInside(_ path: String, _ folder: String) -> Bool {
        let p = path.lowercased(), f = folder.lowercased()
        return p == f || p.hasPrefix(f + "/")
    }
}
