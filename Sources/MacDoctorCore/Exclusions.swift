import Foundation

/// Pastas que o usuário pediu para não medir. Cada pasta da lista é pulada inteira (com tudo
/// abaixo dela) por `Scanner`, `Tree` e `Diagnose`. Pedir explicitamente a própria pasta
/// excluída mede a pasta: a lista vale para o que está dentro do caminho pedido.
/// `SystemDiagnosis` não usa a lista, para que a soma continue fechando com o volume.
public struct Exclusions: Sendable, Equatable {
    /// Uma linha do arquivo que não virou exclusão.
    public struct Problem: Sendable, Equatable {
        public let line: Int
        public let text: String
        public let reason: String
    }

    /// Caminhos reais (symlinks resolvidos com `realpath`), na ordem do arquivo.
    public let paths: [String]
    public let problems: [Problem]
    private let set: Set<String>

    public init(paths: [String], problems: [Problem] = []) {
        self.paths = paths
        self.problems = problems
        set = Set(paths)
    }

    public static let none = Exclusions(paths: [])

    /// Arquivo padrão: `~/.config/macdoctor/exclusions.txt`.
    public static func defaultFile(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL {
        home.appendingPathComponent(".config/macdoctor/exclusions.txt")
    }

    /// Lê a lista. Arquivo ausente = nenhuma exclusão. Só leitura.
    public static func load(from file: URL = defaultFile(),
                            home: URL = FileManager.default.homeDirectoryForCurrentUser) throws -> Exclusions {
        guard FileManager.default.fileExists(atPath: file.path) else { return .none }
        return parse(try String(contentsOf: file, encoding: .utf8), home: home)
    }

    /// Um caminho por linha; linhas vazias e começadas por `#` são ignoradas; `~/` vale a pasta
    /// pessoal. Caminho relativo ou inexistente vira `Problem`, para o usuário corrigir.
    static func parse(_ text: String, home: URL) -> Exclusions {
        var paths: [String] = []
        var problems: [Problem] = []
        for (index, raw) in text.components(separatedBy: .newlines).enumerated() {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") { continue }
            let expanded = Safety.expand(line, home: home)
            guard expanded.hasPrefix("/") else {
                problems.append(Problem(line: index + 1, text: line, reason: "caminho relativo; use / ou ~/"))
                continue
            }
            guard let real = realpath(expanded, nil) else {
                problems.append(Problem(line: index + 1, text: line, reason: "pasta não existe"))
                continue
            }
            let path = String(cString: real)
            free(real)
            if !paths.contains(path) { paths.append(path) }
        }
        return Exclusions(paths: paths, problems: problems)
    }

    /// `true` se `path` é uma pasta da lista.
    func contains(_ path: String) -> Bool { set.contains(path) }

    /// `true` se `path` é uma pasta da lista ou está dentro de uma. Resolve `path` com
    /// `realpath` antes, porque a lista guarda caminhos reais (ex.: /var → /private/var).
    public func covers(_ path: String) -> Bool {
        guard !paths.isEmpty else { return false }
        var real = path
        if let r = realpath(path, nil) {
            real = String(cString: r)
            free(r)
        }
        return paths.contains { real == $0 || real.hasPrefix($0 + "/") }
    }
}
