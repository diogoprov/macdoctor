import Foundation

/// Um app instalado, com o que dá para comparar com nomes de pastas.
struct InstalledApp: Equatable {
    /// `CFBundleIdentifier`; `nil` se o `Info.plist` não pôde ser lido.
    let bundleID: String?
    /// Nome do arquivo `.app` e nomes declarados no `Info.plist`.
    let names: [String]
}

/// Pasta de `Application Support` sem app instalado correspondente. É só um indício: a pasta
/// pode ter dados do usuário ou ser de uma ferramenta sem `.app`, por isso o risco é sempre `review`.
public struct Leftover: Codable, Sendable, Equatable {
    public let name: String
    public let path: String
    public let risk: Risk
    public let bytes: Int64
    public let fileCount: Int
    public let unreadable: Int

    init(url: URL, scan: ScanResult) {
        name = url.lastPathComponent
        path = url.path
        risk = .review
        bytes = scan.bytes
        fileCount = scan.fileCount
        unreadable = scan.unreadable
    }
}

public struct LeftoverReport: Codable, Sendable, Equatable {
    /// Quantos apps instalados foram encontrados para comparar.
    public let appCount: Int
    /// Pastas de apps que não abriram: um app dentro delas pode aparecer como removido.
    public let unreadableAppFolders: [String]
    /// Possíveis sobras, da maior para a menor.
    public let leftovers: [Leftover]
    /// Pastas que só lembram um app instalado. Na dúvida, não são chamadas de sobra.
    public let doubtful: [String]
}

/// Detector de sobras de apps removidos (M2). Somente leitura.
public enum Leftovers {
    public enum LeftoverError: Error, Equatable {
        /// Sem nenhum app para comparar, toda pasta pareceria sobra.
        case noAppsFound
    }

    /// Prefixo de bundle ID da Apple; pastas com ele não são avaliadas.
    static let applePrefix = "com.apple."
    /// Pastas do macOS que não têm nome de bundle ID. Cada uma precisa de uma linha em
    /// `docs/SOURCES.md` (seção "Pastas ignoradas pelo detector de sobras").
    static let ignoredNames: Set<String> = ["MobileSync"]

    public static func defaultAppFolders(
        home: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> [URL] {
        [URL(fileURLWithPath: "/Applications"),
         URL(fileURLWithPath: "/System/Applications"),
         home.appendingPathComponent("Applications")]
    }

    /// Compara as pastas de primeiro nível de `~/Library/Application Support` com os apps
    /// instalados. Pastas ocultas, symlinks, arquivos soltos e pastas excluídas são pulados.
    public static func run(
        home: URL = FileManager.default.homeDirectoryForCurrentUser,
        appFolders: [URL]? = nil,
        excluding: Exclusions = .none,
        progress: ScanProgress? = nil
    ) throws -> LeftoverReport {
        let (apps, unreadable) = installedApps(in: appFolders ?? defaultAppFolders(home: home))
        guard !apps.isEmpty else { throw LeftoverError.noAppsFound }

        let support = try Safety.validate(path: "~/Library/Application Support", home: home)
        var leftovers: [Leftover] = []
        var doubtful: [String] = []
        for folder in try subfolders(of: support) {
            let name = folder.lastPathComponent
            if isIgnored(name) || excluding.covers(folder.path) { continue }
            switch match(name, apps: apps) {
            case .installed: continue
            case .doubtful: doubtful.append(name)
            case .none:
                guard let url = try? Safety.validate(path: folder.path, home: home) else { continue }
                leftovers.append(Leftover(
                    url: url, scan: Scanner.size(of: url, progress: progress, excluding: excluding)))
            }
        }
        return LeftoverReport(
            appCount: apps.count,
            unreadableAppFolders: unreadable,
            leftovers: leftovers.sorted { ($1.bytes, $0.name) < ($0.bytes, $1.name) },
            doubtful: doubtful.sorted())
    }

    static func isIgnored(_ name: String) -> Bool {
        name.lowercased().hasPrefix(applePrefix) || ignoredNames.contains(name)
    }

    // MARK: Comparação

    enum Match { case installed, doubtful, none }

    /// - `installed`: a pasta tem o bundle ID do app (ou começa com ele, como
    ///   `com.empresa.app.helper`) ou o nome exato do app.
    /// - `doubtful`: é da mesma empresa de um app instalado, ou um nome contém o outro.
    /// - `none`: nenhum app parece ser o dono.
    static func match(_ folder: String, apps: [InstalledApp]) -> Match {
        let lower = folder.lowercased()
        let key = normalize(folder)
        guard !key.isEmpty else { return .doubtful }

        for app in apps {
            if let id = app.bundleID?.lowercased(), lower == id || lower.hasPrefix(id + ".") {
                return .installed
            }
            if app.names.contains(where: { normalize($0) == key }) { return .installed }
        }

        let folderParts = reverseDNSParts(folder)
        for app in apps {
            let names = app.names.map(normalize)
            let idParts = app.bundleID.flatMap(reverseDNSParts)
            if let folderParts {
                // com.empresa.outroapp: a empresa ainda tem app instalado, ou o app mudou de ID.
                if let idParts, idParts[1] == folderParts[1] { return .doubtful }
                if names.contains(folderParts[folderParts.count - 1]) { return .doubtful }
            } else {
                if names.contains(where: { overlaps($0, key) }) { return .doubtful }
                if let idParts, idParts.contains(key) || overlaps(idParts[1], key) { return .doubtful }
            }
        }
        return .none
    }

    /// Minúsculas, sem acentos, espaços nem pontuação: "Visual Studio Code" → "visualstudiocode".
    static func normalize(_ text: String) -> String {
        let folded = text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        return String(folded.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.map(Character.init))
    }

    /// Partes normalizadas de um nome no formato `com.empresa.app`; `nil` se não tiver esse formato.
    private static func reverseDNSParts(_ text: String) -> [String]? {
        guard !text.contains(" ") else { return nil }
        let parts = text.split(separator: ".", omittingEmptySubsequences: false).map { normalize(String($0)) }
        return parts.count >= 3 && !parts.contains("") ? parts : nil
    }

    /// Um texto contém o outro. Menos de 4 letras coincidem por acaso com facilidade.
    private static func overlaps(_ a: String, _ b: String) -> Bool {
        min(a.count, b.count) >= 4 && (a.contains(b) || b.contains(a))
    }

    // MARK: Leitura do disco

    /// Apps em `folders` e nas subpastas (ex.: `/Applications/Utilities`), sem entrar nos `.app`.
    /// Pasta que não existe é ignorada; pasta que não abre é devolvida em `unreadable`.
    static func installedApps(in folders: [URL]) -> (apps: [InstalledApp], unreadable: [String]) {
        var apps: [InstalledApp] = []
        var unreadable: [String] = []
        var pending = folders.filter { FileManager.default.fileExists(atPath: $0.path) }
        while let folder = pending.popLast() {
            guard let entries = try? FileManager.default.contentsOfDirectory(
                at: folder, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            else {
                unreadable.append(folder.path)
                continue
            }
            for entry in entries {
                if entry.pathExtension.lowercased() == "app" {
                    apps.append(app(at: entry))
                } else if isPlainFolder(entry) {
                    pending.append(entry)
                }
            }
        }
        return (apps, unreadable)
    }

    private static func app(at url: URL) -> InstalledApp {
        let plist = (try? Data(contentsOf: url.appendingPathComponent("Contents/Info.plist")))
            .flatMap { try? PropertyListSerialization.propertyList(from: $0, format: nil) } as? [String: Any]
        let declared = ["CFBundleName", "CFBundleDisplayName", "CFBundleExecutable"]
            .compactMap { plist?[$0] as? String }
        return InstalledApp(
            bundleID: (plist?["CFBundleIdentifier"] as? String).flatMap { $0.isEmpty ? nil : $0 },
            names: [url.deletingPathExtension().lastPathComponent] + declared)
    }

    private static func subfolders(of url: URL) throws -> [URL] {
        try FileManager.default.contentsOfDirectory(
            at: url, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            .filter(isPlainFolder)
    }

    /// Pasta de verdade: nem symlink, nem oculta.
    private static func isPlainFolder(_ url: URL) -> Bool {
        guard !url.lastPathComponent.hasPrefix("."),
              let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        else { return false }
        return values.isDirectory == true && values.isSymbolicLink != true
    }
}
