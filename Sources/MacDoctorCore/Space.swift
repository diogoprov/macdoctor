import Foundation

/// Espaço de um volume, separando o livre de fato (o que `df` mostra) do livre que o Finder
/// mostra, que inclui o espaço "purgeable": dados que o macOS pode apagar sozinho quando
/// precisa de espaço, como os snapshots locais do Time Machine (`diskutil apfs listSnapshots`
/// os marca como "Purgeable: Yes").
public struct SpaceReport: Codable, Sendable, Equatable {
    /// Ponto de montagem do volume (por exemplo, "/").
    public let volumePath: String
    public let volumeName: String?
    public let totalBytes: Int64
    /// Livre de fato (`volumeAvailableCapacityKey`), igual ao `df`.
    public let availableBytes: Int64
    /// Livre para uso importante (`volumeAvailableCapacityForImportantUsageKey`), que inclui
    /// o que o sistema pode liberar. Confere com o espaço livre que o Finder informa.
    public let availableForImportantUsageBytes: Int64
    /// Diferença entre os dois acima, nunca negativa.
    public let purgeableBytes: Int64
    /// Nomes dos snapshots locais (`tmutil listlocalsnapshots`). O tamanho de cada um não é
    /// lido: não há forma documentada de medir sem privilégio de administrador.
    public let localSnapshots: [String]
    /// Preenchido quando a lista de snapshots não pôde ser lida; aí `localSnapshots` vem vazia
    /// e não significa "nenhum snapshot".
    public let snapshotsError: String?
}

public enum Space {
    public enum SpaceError: Error, Equatable {
        case unreadableVolume(String)
    }

    /// Relatório do volume que contém `url`. Somente leitura: só consulta o sistema de arquivos
    /// e roda `tmutil listlocalsnapshots`, que apenas lista.
    public static func report(for url: URL) throws -> SpaceReport {
        let keys: Set<URLResourceKey> = [.volumeURLKey, .volumeNameKey, .volumeTotalCapacityKey,
                                         .volumeAvailableCapacityKey,
                                         .volumeAvailableCapacityForImportantUsageKey]
        guard let values = try? url.resourceValues(forKeys: keys),
              let volume = values.volume,
              let total = values.volumeTotalCapacity,
              let available = values.volumeAvailableCapacity,
              let important = values.volumeAvailableCapacityForImportantUsage
        else {
            throw SpaceError.unreadableVolume(url.path)
        }

        var snapshots: [String] = []
        var snapshotsError: String?
        do {
            snapshots = parseLocalSnapshots(try run("/usr/bin/tmutil", ["listlocalsnapshots", volume.path]))
        } catch {
            snapshotsError = "\(error)"
        }

        return SpaceReport(
            volumePath: volume.path,
            volumeName: values.volumeName,
            totalBytes: Int64(total),
            availableBytes: Int64(available),
            availableForImportantUsageBytes: important,
            purgeableBytes: max(0, important - Int64(available)),
            localSnapshots: snapshots,
            snapshotsError: snapshotsError
        )
    }

    /// Lê a saída de `tmutil listlocalsnapshots`: um cabeçalho "Snapshots for disk ...:" e
    /// um nome de snapshot por linha.
    static func parseLocalSnapshots(_ output: String) -> [String] {
        output.split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix("Snapshots for disk") }
    }

    private struct CommandFailed: Error, CustomStringConvertible {
        let description: String
    }

    /// Roda um comando de leitura (sem shell) e devolve a saída; erro se o código de saída não for 0.
    static func run(_ path: String, _ arguments: [String]) throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        let out = Pipe()
        let err = Pipe()
        process.standardOutput = out
        process.standardError = err
        try process.run()
        let data = out.fileHandleForReading.readDataToEndOfFile()
        let errData = err.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            let message = String(decoding: errData, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            throw CommandFailed(description: "\(path) saiu com código \(process.terminationStatus): \(message)")
        }
        return String(decoding: data, as: UTF8.self)
    }
}
