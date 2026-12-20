import Foundation

/// Área fora de `$HOME` medida só para explicar "Dados do Sistema". É um tipo separado de
/// `Rule`, sem risco nem ação: nada aqui vira sugestão de limpeza, e `Safety.validate`
/// rejeita todos estes caminhos (testado).
public struct SystemArea: Codable, Sendable, Equatable {
    public let id: String
    public let path: String
    public let title: String
    /// O que é, segundo a fonte.
    public let what: String
    /// Como liberar espaço pelo método oficial, em texto. `nil` quando não há orientação
    /// verificada; o MacDoctor nunca executa nada disso.
    public let howToFree: String?
    /// De onde vêm `what` e `howToFree` (detalhe em `docs/SOURCES.md`).
    public let source: String
}

public struct AreaMeasurement: Codable, Sendable, Equatable {
    public let area: SystemArea
    public let bytes: Int64
    public let fileCount: Int
    /// Itens sem permissão de leitura; os bytes deles ficam em "não atribuído".
    public let unreadable: Int
}

public struct APFSVolume: Codable, Sendable, Equatable {
    public let name: String
    public let roles: [String]
    public let bytesInUse: Int64
}

public struct APFSContainer: Codable, Sendable, Equatable {
    public let reference: String
    public let capacityBytes: Int64
    public let freeBytes: Int64
    public let volumes: [APFSVolume]

    /// Espaço usado no container que não aparece em nenhum volume (uso − soma dos volumes),
    /// para que a soma feche com o uso do container.
    public var outsideVolumesBytes: Int64 {
        capacityBytes - freeBytes - volumes.reduce(0) { $0 + $1.bytesInUse }
    }
}

public struct SystemReport: Codable, Sendable, Equatable {
    public let container: APFSContainer
    /// Uso do volume de dados (papel "Data"), onde ficam as áreas medidas e o `$HOME`.
    public let dataVolumeBytes: Int64
    public let areas: [AreaMeasurement]
    /// Uso do volume de dados menos a soma das áreas: snapshots locais, itens ilegíveis e
    /// pastas que não estão na lista. Pode ser negativo se o disco mudou durante a medição.
    public let unattributedBytes: Int64
    public let space: SpaceReport
}

public enum SystemDiagnosis {
    public enum SystemError: Error, Equatable {
        case containerNotFound
        case dataVolumeNotFound
    }

    private static let fsGuide = "Apple, File System Programming Guide, \"File System Basics\", Tabela 1-2"

    /// Áreas medidas, todas no volume de dados e sem sobreposição. Cada uma tem fonte em
    /// `docs/SOURCES.md` (seção "Áreas de sistema").
    public static let areas: [SystemArea] = [
        SystemArea(
            id: "users", path: "/Users", title: "Pastas dos usuários",
            what: "Pastas pessoais de cada usuário do Mac (inclui a sua).",
            howToFree: "Use `macdoctor tree ~` e `macdoctor diagnose` para ver o que ocupa a sua pasta.",
            source: fsGuide),
        SystemArea(
            id: "applications", path: "/Applications", title: "Apps",
            what: "Apps instalados para todos os usuários; a App Store instala aqui.",
            howToFree: "Apague apps que não usa: use o desinstalador do app, se houver; senão, arraste o app para a Lixeira e esvazie a Lixeira. Apps exigidos pelo macOS não podem ser apagados.",
            source: fsGuide + "; Apple Support 102610, \"Delete or uninstall apps on Mac\""),
        SystemArea(
            id: "library", path: "/Library", title: "Biblioteca do Mac",
            what: "Recursos de apps e do sistema compartilhados por todos os usuários.",
            howToFree: nil,
            source: fsGuide),
        SystemArea(
            id: "system-data", path: "/System/Volumes/Data/System", title: "Parte de /System no volume de dados",
            what: "Recursos fornecidos pela Apple de que o macOS precisa (por exemplo, /System/Library/AssetsV2). Não devem ser modificados.",
            howToFree: "Não modifique: é gerenciado pelo macOS.",
            source: fsGuide + "; /usr/share/firmlinks"),
        SystemArea(
            id: "usr-local", path: "/usr/local", title: "/usr/local",
            what: "Programas e bibliotecas que não fazem parte do sistema básico.",
            howToFree: nil,
            source: "man hier"),
        SystemArea(
            id: "opt", path: "/opt", title: "/opt",
            what: "Software instalado por terceiros fora do macOS (no Apple Silicon, o Homebrew fica em /opt/homebrew).",
            howToFree: "Se usa Homebrew: `brew cleanup` remove downloads antigos e versões antigas de fórmulas.",
            source: "observação própria (`brew --prefix`); `brew help cleanup`"),
        SystemArea(
            id: "private-var", path: "/private/var", title: "/private/var",
            what: "Logs, arquivos temporários e transitórios do sistema, e temporários e caches por usuário (var/folders).",
            howToFree: nil,
            source: "man hier"),
    ]

    /// Orientação oficial sobre snapshots locais (Apple Support 102154).
    public static let snapshotGuidance = """
    O macOS conta o espaço dos snapshots locais como disponível e os apaga sozinho com o tempo \
    ou quando precisa de espaço. Para apagar à mão: Ajustes do Sistema → Geral → Time Machine → \
    Opções, mude a frequência para Manual, espere alguns minutos e volte para a frequência anterior.
    """

    /// Diagnóstico do volume de inicialização. Somente leitura: mede pastas e roda `diskutil`
    /// e `tmutil` só para listar. Pode levar minutos (mede `/Users` inteira).
    /// `onArea` recebe o caminho de cada área antes de medi-la; `progress` acompanha a medição
    /// (cancelar devolve áreas com totais parciais).
    public static func run(onArea: (String) -> Void = { _ in },
                           progress: ScanProgress? = nil) throws -> SystemReport {
        let root = URL(fileURLWithPath: "/")
        let info = try Space.run("/usr/sbin/diskutil", ["info", "-plist", "/"])
        guard let plist = try? PropertyListSerialization.propertyList(from: Data(info.utf8), format: nil) as? [String: Any],
              let reference = plist["APFSContainerReference"] as? String
        else { throw SystemError.containerNotFound }
        let list = try Space.run("/usr/sbin/diskutil", ["apfs", "list", "-plist"])
        guard let container = parseAPFSContainer(Data(list.utf8), reference: reference) else {
            throw SystemError.containerNotFound
        }
        guard let data = container.volumes.first(where: { $0.roles.contains("Data") }) else {
            throw SystemError.dataVolumeNotFound
        }

        let space = try Space.report(for: root)
        var measured: [AreaMeasurement] = []
        // Um conjunto de hardlinks para todas as áreas: um arquivo com links em duas
        // áreas conta uma vez, como no `du` do volume inteiro.
        let seen = LinkSet()
        for area in areas where FileManager.default.fileExists(atPath: area.path) {
            onArea(area.path)
            let scan = Scanner.size(of: URL(fileURLWithPath: area.path), seen: seen, progress: progress)
            measured.append(AreaMeasurement(area: area, bytes: scan.bytes,
                                            fileCount: scan.fileCount, unreadable: scan.unreadable))
        }
        measured.sort { $0.bytes > $1.bytes }

        return SystemReport(
            container: container,
            dataVolumeBytes: data.bytesInUse,
            areas: measured,
            unattributedBytes: data.bytesInUse - measured.reduce(0) { $0 + $1.bytes },
            space: space
        )
    }

    /// Lê o container `reference` da saída de `diskutil apfs list -plist`.
    static func parseAPFSContainer(_ data: Data, reference: String) -> APFSContainer? {
        guard let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let containers = plist["Containers"] as? [[String: Any]],
              let c = containers.first(where: { $0["ContainerReference"] as? String == reference }),
              let capacity = (c["CapacityCeiling"] as? NSNumber)?.int64Value,
              let free = (c["CapacityFree"] as? NSNumber)?.int64Value
        else { return nil }
        let volumes = (c["Volumes"] as? [[String: Any]] ?? []).compactMap { v -> APFSVolume? in
            guard let name = v["Name"] as? String,
                  let used = (v["CapacityInUse"] as? NSNumber)?.int64Value else { return nil }
            return APFSVolume(name: name, roles: v["Roles"] as? [String] ?? [], bytesInUse: used)
        }
        return APFSContainer(reference: reference, capacityBytes: capacity, freeBytes: free, volumes: volumes)
    }
}
