import Foundation

/// Quão seguro é apagar o conteúdo de uma regra.
public enum Risk: String, Codable, Sendable, CaseIterable {
    /// O sistema ou o app recria sozinho (caches, logs).
    case regenerable
    /// Arquivos do usuário ou difíceis de recriar: só o usuário decide.
    case review
}

/// O que o app *sugere* fazer. Nada é executado pelo motor; `MacDoctorActions` só age em `trash`.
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

public enum RuleError: Error, Equatable, Sendable {
    case missingResource
    /// O arquivo não é um objeto `{"version": ..., "rules": [...]}` válido (detalhe no texto).
    case invalidFormat(String)
    case unsupportedVersion(Int)
    case duplicateID(String)
    case unsafePath(id: String, reason: Safety.Violation)
    case emptyField(id: String, field: String)

    /// Mensagem para o usuário.
    public var message: String {
        switch self {
        case .missingResource: return "rules.json não foi encontrado no pacote"
        case .invalidFormat(let detail): return "formato inválido: \(detail)"
        case .unsupportedVersion(let v):
            return "versão \(v) não suportada (esta versão do macdoctor lê a versão \(RuleSet.supportedVersion))"
        case .duplicateID(let id): return "id repetido: \"\(id)\""
        case .unsafePath(let id, .outsideHome): return "regra \"\(id)\": caminho fora da pasta pessoal (ou é a própria pasta pessoal)"
        case .unsafePath(let id, .protectedPath): return "regra \"\(id)\": caminho numa pasta protegida"
        case .emptyField(let id, let field): return "regra \"\(id)\": campo \(field) vazio"
        }
    }
}

public struct RuleSet: Sendable {
    /// Versão do esquema que este código lê. Mudança incompatível no formato = versão nova.
    public static let supportedVersion = 1

    public let version: Int
    public let rules: [Rule]

    /// Formato do arquivo: `{"version": 1, "rules": [...]}`.
    private struct File: Decodable {
        let version: Int
        let rules: [Rule]
    }

    /// Carrega e valida regras de um arquivo JSON; lança o primeiro problema encontrado.
    public static func load(
        from url: URL,
        home: URL = FileManager.default.homeDirectoryForCurrentUser
    ) throws -> RuleSet {
        let (set, problems) = check(try Data(contentsOf: url), home: home)
        if let first = problems.first { throw first }
        return set!
    }

    /// Todos os problemas do arquivo (vazio = válido). Usado por `macdoctor rules validate`.
    public static func validate(
        _ data: Data,
        home: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> [RuleError] {
        check(data, home: home).problems
    }

    private static func check(_ data: Data, home: URL) -> (set: RuleSet?, problems: [RuleError]) {
        // A versão é lida antes do resto: um arquivo de versão futura pode ter campos que
        // este código não conhece, e o erro útil é "versão não suportada".
        struct Header: Decodable { let version: Int }
        guard let header = try? JSONDecoder().decode(Header.self, from: data) else {
            return (nil, [.invalidFormat("esperado um objeto JSON com \"version\" e \"rules\"")])
        }
        guard header.version == supportedVersion else { return (nil, [.unsupportedVersion(header.version)]) }
        let file: File
        do {
            file = try JSONDecoder().decode(File.self, from: data)
        } catch {
            return (nil, [.invalidFormat(describe(error))])
        }

        var problems: [RuleError] = []
        var seen = Set<String>()
        for rule in file.rules {
            guard seen.insert(rule.id).inserted else {
                problems.append(.duplicateID(rule.id))
                continue
            }
            if rule.id.trimmingCharacters(in: .whitespaces).isEmpty {
                problems.append(.emptyField(id: rule.id, field: "id"))
            }
            if rule.title.trimmingCharacters(in: .whitespaces).isEmpty {
                problems.append(.emptyField(id: rule.id, field: "title"))
            }
            do {
                _ = try Safety.validate(path: rule.path, home: home)
            } catch let violation as Safety.Violation {
                problems.append(.unsafePath(id: rule.id, reason: violation))
            } catch {}
        }
        return (RuleSet(version: file.version, rules: file.rules), problems)
    }

    /// Onde e por que a decodificação falhou, em texto curto (ex.: "rules[2].risk: valor inválido").
    private static func describe(_ error: Error) -> String {
        func where_(_ path: [CodingKey]) -> String {
            path.map { $0.intValue.map { "[\($0)]" } ?? ".\($0.stringValue)" }
                .joined().trimmingCharacters(in: CharacterSet(charactersIn: "."))
        }
        switch error as? DecodingError {
        case .keyNotFound(let key, let ctx)?:
            let at = where_(ctx.codingPath)
            return "campo \"\(key.stringValue)\" faltando" + (at.isEmpty ? "" : " em \(at)")
        case .dataCorrupted(let ctx)?:
            return "\(where_(ctx.codingPath)): valor inválido"
        case .typeMismatch(_, let ctx)?, .valueNotFound(_, let ctx)?:
            return "\(where_(ctx.codingPath)): tipo inválido"
        default:
            return "JSON ilegível"
        }
    }

    /// Regras que acompanham o pacote (`Resources/rules.json`).
    public static func bundled(
        home: URL = FileManager.default.homeDirectoryForCurrentUser
    ) throws -> RuleSet {
        guard let url = bundledURL else { throw RuleError.missingResource }
        return try load(from: url, home: home)
    }

    /// Caminho do `rules.json` do pacote.
    public static var bundledURL: URL? {
        Bundle.module.url(forResource: "rules", withExtension: "json")
            ?? Bundle.module.url(forResource: "rules", withExtension: "json", subdirectory: "Resources")
    }
}
