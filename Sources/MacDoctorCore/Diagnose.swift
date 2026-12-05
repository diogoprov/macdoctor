import Foundation

/// Resultado de uma regra aplicada ao disco.
public struct Finding: Codable, Sendable {
    public let rule: Rule
    public let resolvedPath: String
    public let bytes: Int64
    public let fileCount: Int
    public let unreadable: Int
}

public enum Diagnose {
    /// Aplica as regras e devolve os achados, do maior para o menor.
    /// Regras cujo caminho não existe ou é inválido são omitidas.
    public static func run(
        rules: RuleSet,
        home: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> [Finding] {
        rules.rules.compactMap { rule -> Finding? in
            guard let url = try? Safety.validate(path: rule.path, home: home),
                  FileManager.default.fileExists(atPath: url.path)
            else { return nil }
            let scan = Scanner.size(of: url)
            return Finding(
                rule: rule,
                resolvedPath: url.path,
                bytes: scan.bytes,
                fileCount: scan.fileCount,
                unreadable: scan.unreadable
            )
        }
        .sorted { $0.bytes > $1.bytes }
    }
}
