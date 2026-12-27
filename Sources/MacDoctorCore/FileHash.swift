import CryptoKit
import Foundation

public enum FileHash {
    /// SHA-256 do conteúdo, lido do disco em pedaços e sem ocupar o cache do sistema.
    /// Lança `CancellationError` se `progress` for cancelado no meio.
    public static func sha256(_ path: String, progress: ScanProgress? = nil) throws -> String {
        let handle = try FileHandle(forReadingFrom: URL(fileURLWithPath: path))
        defer { try? handle.close() }
        _ = fcntl(handle.fileDescriptor, F_NOCACHE, 1)
        var hash = SHA256()
        while true {
            if progress?.isCancelled == true { throw CancellationError() }
            let count = try autoreleasepool { () -> Int in
                let chunk = try handle.read(upToCount: 4 << 20) ?? Data()
                hash.update(data: chunk)
                return chunk.count
            }
            if count == 0 { break }
            progress?.add(bytes: Int64(count))
        }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
