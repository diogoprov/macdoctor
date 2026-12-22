import Foundation

/// Resultado de uma regra aplicada ao disco.
public struct Finding: Codable, Sendable {
    public let rule: Rule
    public let resolvedPath: String
    public let bytes: Int64
    public let fileCount: Int
    public let unreadable: Int
    /// Regra cujo caminho contém este (o achado mais próximo), ex.: o cache do Homebrew dentro
    /// de `~/Library/Caches`. Esses bytes já estão no achado de fora; `Diagnose.total` não os
    /// soma de novo.
    public var insideRuleID: String?
}

public enum Diagnose {
    /// Aplica as regras e devolve os achados, do maior para o menor.
    /// Regras cujo caminho não existe ou é inválido são omitidas, assim como as que apontam
    /// para uma pasta excluída ou para dentro de uma.
    public static func run(
        rules: RuleSet,
        home: URL = FileManager.default.homeDirectoryForCurrentUser,
        excluding: Exclusions = .none
    ) -> [Finding] {
        let findings = rules.rules.compactMap { rule -> Finding? in
            guard let url = try? Safety.validate(path: rule.path, home: home),
                  FileManager.default.fileExists(atPath: url.path),
                  !excluding.covers(url.path)
            else { return nil }
            let scan = Scanner.size(of: url, excluding: excluding)
            return Finding(
                rule: rule,
                resolvedPath: url.path,
                bytes: scan.bytes,
                fileCount: scan.fileCount,
                unreadable: scan.unreadable
            )
        }
        .sorted { $0.bytes > $1.bytes }
        return markNested(findings)
    }

    /// Soma dos achados sem contar duas vezes os que estão dentro de outro achado.
    public static func total(_ findings: [Finding]) -> Int64 {
        findings.filter { $0.insideRuleID == nil }.reduce(0) { $0 + $1.bytes }
    }

    /// Para cada achado, a regra do achado mais próximo que o contém.
    static func markNested(_ findings: [Finding]) -> [Finding] {
        findings.map { finding in
            var marked = finding
            marked.insideRuleID = findings
                .filter { finding.resolvedPath.hasPrefix($0.resolvedPath + "/") }
                .max { $0.resolvedPath.count < $1.resolvedPath.count }?
                .rule.id
            return marked
        }
    }
}
