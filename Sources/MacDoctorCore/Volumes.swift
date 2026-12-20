import Foundation

/// Um volume montado, como o Finder o mostra.
public struct VolumeInfo: Codable, Sendable, Equatable {
    public enum Kind: String, Codable, Sendable {
        case `internal`, external, network
    }

    /// Ponto de montagem (ex.: `/`, `/Volumes/NAS`).
    public let path: String
    public let name: String?
    public let kind: Kind
    /// Formato, como o Finder descreve (ex.: "APFS", "SMB (OS X)").
    public let format: String?
    public let totalBytes: Int64
    /// Livre de fato, como no `df`.
    public let availableBytes: Int64
    /// `totalBytes − availableBytes`. No APFS os volumes de um container dividem o espaço,
    /// então isto é o ocupado no container inteiro, não só neste volume.
    public let usedBytes: Int64
}

public enum Volumes {
    static let keys: [URLResourceKey] = [.volumeURLKey, .volumeNameKey, .volumeIsLocalKey,
                                         .volumeIsInternalKey, .volumeLocalizedFormatDescriptionKey,
                                         .volumeTotalCapacityKey, .volumeAvailableCapacityKey]

    /// Volumes montados visíveis no Finder (internos, externos e de rede). Os volumes ocultos
    /// do sistema (VM, Preboot etc.) ficam de fora; o uso deles aparece em `macdoctor system`.
    public static func list() -> [VolumeInfo] {
        let urls = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: keys,
                                                         options: [.skipHiddenVolumes]) ?? []
        return urls.compactMap { info(for: $0) }
    }

    /// O volume em que `url` está. `nil` se não der para ler.
    public static func info(for url: URL) -> VolumeInfo? {
        guard let values = try? url.resourceValues(forKeys: Set(keys)),
              let volume = values.volume,
              let total = values.volumeTotalCapacity,
              let available = values.volumeAvailableCapacity
        else { return nil }
        return VolumeInfo(
            path: volume.path,
            name: values.volumeName,
            kind: kind(isLocal: values.volumeIsLocal, isInternal: values.volumeIsInternal),
            format: values.volumeLocalizedFormatDescription,
            totalBytes: Int64(total),
            availableBytes: Int64(available),
            usedBytes: Int64(total) - Int64(available))
    }

    /// Volume não local é de rede; local é interno só quando o sistema diz que é.
    static func kind(isLocal: Bool?, isInternal: Bool?) -> VolumeInfo.Kind {
        if isLocal == false { return .network }
        return isInternal == true ? .internal : .external
    }
}
