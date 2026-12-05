import Foundation

/// Quão seguro é apagar o conteúdo de uma regra.
public enum Risk: String, Codable, Sendable, CaseIterable {
    /// O sistema ou o app recria sozinho (caches, logs).
    case regenerable
    /// Arquivos do usuário ou difíceis de recriar: só o usuário decide.
    case review
}

/// O que o app *sugere* fazer. Nada é executado pelo motor.
public enum SuggestedAction: String, Codable, Sendable {
    /// Mandar para a Lixeira.
    case trash
    /// Candidato a mover para o NAS.
    case archive
    /// Apenas informar o tamanho.
    case inspect
}

/// Uma regra declarativa de diagnóstico, carregada de JSON.
public struct Rule: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public let title: String
    /// Caminho absoluto ou começando com `~/`. Precisa estar dentro de `$HOME`.
    public let path: String
    public let risk: Risk
    public let action: SuggestedAction
    public let note: String?
}

public enum RuleError: Error, Equatable {
    case missingResource
    case duplicateID(String)
    case unsafePath(id: String, reason: Safety.Violation)
}

public struct RuleSet: Sendable {
    public let rules: [Rule]

    /// Carrega e valida regras de um arquivo JSON.
    public static func load(
        from url: URL,
        home: URL = FileManager.default.homeDirectoryForCurrentUser
    ) throws -> RuleSet {
        let data = try Data(contentsOf: url)
        let rules = try JSONDecoder().decode([Rule].self, from: data)
        var seen = Set<String>()
        for rule in rules {
            guard seen.insert(rule.id).inserted else { throw RuleError.duplicateID(rule.id) }
            do {
                _ = try Safety.validate(path: rule.path, home: home)
            } catch let violation as Safety.Violation {
                throw RuleError.unsafePath(id: rule.id, reason: violation)
            }
        }
        return RuleSet(rules: rules)
    }

    /// Regras que acompanham o pacote (`Resources/rules.json`).
    public static func bundled(
        home: URL = FileManager.default.homeDirectoryForCurrentUser
    ) throws -> RuleSet {
        let url = Bundle.module.url(forResource: "rules", withExtension: "json")
            ?? Bundle.module.url(forResource: "rules", withExtension: "json", subdirectory: "Resources")
        guard let url else { throw RuleError.missingResource }
        return try load(from: url, home: home)
    }
}
