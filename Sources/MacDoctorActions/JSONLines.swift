import Foundation

/// Arquivo de registro com um objeto JSON por linha; só acrescenta no fim.
/// É aberto antes de qualquer ação: se não der para registrar, nada deve acontecer.
final class JSONLines {
    private let handle: FileHandle
    private let encoder = JSONEncoder()

    init(_ file: URL) throws {
        try FileManager.default.createDirectory(
            at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        if !FileManager.default.fileExists(atPath: file.path) { try Data().write(to: file) }
        handle = try FileHandle(forWritingTo: file)
        try handle.seekToEnd()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
    }

    deinit { try? handle.close() }

    func append<T: Encodable>(_ value: T) throws {
        try handle.write(contentsOf: try encoder.encode(value) + Data("\n".utf8))
    }
}
