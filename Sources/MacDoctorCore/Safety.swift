import Foundation

/// Invariantes de segurança. Qualquer caminho usado pelo motor passa por aqui.
///
/// Regras:
/// - Só caminhos dentro de `$HOME` (e nunca o próprio `$HOME`).
/// - Nunca pastas de conteúdo pessoal ou de credenciais (lista abaixo).
/// - Symlinks são resolvidos antes da checagem, para que um link não leve a uma pasta protegida.
public enum Safety {
    public enum Violation: Error, Equatable, Sendable {
        case outsideHome
        case protectedPath
    }

    /// Subcaminhos de `$HOME` que nenhuma regra de limpeza pode apontar.
    /// (Itens que o usuário escolhe um a um para arquivar usam `validateChosen`.)
    public static let protectedHomeSubpaths: [String] = [
        "Documents",
        "Desktop",
        "Pictures",
        "Movies",
        "Music",
        "Library/Keychains",
        "Library/Mobile Documents",
        "Library/Messages",
        "Library/Mail",
    ]

    /// Expande `~` em relação ao `home` informado (determinístico e testável).
    public static func expand(_ path: String, home: URL) -> String {
        if path == "~" { return home.path }
        if path.hasPrefix("~/") { return home.path + "/" + path.dropFirst(2) }
        return path
    }

    /// Valida e devolve a URL padronizada, ou lança `Violation`.
    public static func validate(path: String, home: URL) throws -> URL {
        let url = URL(fileURLWithPath: expand(path, home: home))
            .standardizedFileURL
            .resolvingSymlinksInPath()
        let homePath = home.standardizedFileURL.resolvingSymlinksInPath().path
        let p = url.path

        guard p.hasPrefix(homePath + "/") else { throw Violation.outsideHome }
        // Sem diferenciar maiúsculas: no APFS padrão, `~/documents` e `~/Documents` são a mesma pasta.
        let relative = p.dropFirst(homePath.count + 1).lowercased()
        for sub in protectedHomeSubpaths.map({ $0.lowercased() }) {
            if relative == sub || relative.hasPrefix(sub + "/") { throw Violation.protectedPath }
        }
        return url
    }

    /// Pastas padrão que não podem ser movidas inteiras (o conteúdo delas pode).
    static let standardFolders: Set<String> = [
        "applications", "desktop", "documents", "downloads", "movies", "music", "pictures", "public",
    ]

    /// Validação para um item que o usuário escolheu explicitamente (`macdoctor archive`).
    /// Ao contrário de `validate`, aceita o que está dentro de Documents, Movies etc.
    /// Recusa a pasta pessoal, as pastas padrão inteiras, `~/Library` e as pastas ocultas de
    /// `$HOME` (configurações e credenciais, como `~/.ssh`). Regras nunca passam por aqui.
    public static func validateChosen(path: String, home: URL) throws -> URL {
        let url = URL(fileURLWithPath: expand(path, home: home))
            .standardizedFileURL
            .resolvingSymlinksInPath()
        let homePath = home.standardizedFileURL.resolvingSymlinksInPath().path
        guard url.path.hasPrefix(homePath + "/") else { throw Violation.outsideHome }
        let parts = url.path.dropFirst(homePath.count + 1).lowercased().split(separator: "/")
        guard let first = parts.first else { throw Violation.outsideHome }
        if first == "library" || first.hasPrefix(".") { throw Violation.protectedPath }
        if parts.count == 1, standardFolders.contains(String(first)) { throw Violation.protectedPath }
        return url
    }
}
