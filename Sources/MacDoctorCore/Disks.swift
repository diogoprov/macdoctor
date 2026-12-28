import Foundation

/// Saúde de um disco físico, como o próprio disco a informa (SMART).
public struct DiskHealth: Codable, Sendable, Equatable {
    public enum Condition: String, Codable, Sendable {
        case ok
        /// O disco ainda passa no teste, mas tem erros, pouca reserva ou chegou ao fim da vida prevista.
        case attention
        case failing
        /// O disco não informa (comum em discos USB).
        case unknown
    }

    /// Identificador no macOS (ex.: `disk0`).
    public let device: String
    public let model: String?
    public let sizeBytes: Int64?
    public let isInternal: Bool?
    public let isSolidState: Bool?
    public let condition: Condition
    /// Como o `diskutil` informa (ex.: "Verified").
    public let smartStatus: String?

    // Detalhes que o disco pode não informar; `nil` nesse caso.

    /// Quanto da vida prevista pelo fabricante já foi usado; pode passar de 100.
    public let percentageUsed: Int?
    public let availableSparePercent: Int?
    /// Abaixo deste valor a reserva é considerada baixa.
    public let spareThresholdPercent: Int?
    public let mediaErrors: Int64?
    public let bytesWritten: Int64?
    public let bytesRead: Int64?
    public let powerOnHours: Int64?
    public let temperatureCelsius: Int?
}

public struct DisksReport: Codable, Sendable, Equatable {
    public let disks: [DiskHealth]
    /// Discos que o `diskutil` listou, mas não descreveu.
    public let unreadable: [String]
}

/// Saúde dos discos físicos (M5). Somente leitura.
public enum Disks {
    struct UnexpectedOutput: Error, CustomStringConvertible {
        let description = "a saída de `diskutil list` não pôde ser lida"
    }

    public static func run() throws -> DisksReport {
        try run { try Space.run("/usr/sbin/diskutil", $0) }
    }

    static func run(diskutil: ([String]) throws -> String) throws -> DisksReport {
        guard let names = parseList(try diskutil(["list", "-plist", "physical"])) else { throw UnexpectedOutput() }
        var disks: [DiskHealth] = []
        var unreadable: [String] = []
        for name in names {
            if let output = try? diskutil(["info", "-plist", name]), let disk = parse(output) {
                disks.append(disk)
            } else {
                unreadable.append(name)
            }
        }
        return DisksReport(disks: disks, unreadable: unreadable)
    }

    static func parseList(_ output: String) -> [String]? {
        dictionary(output)?["WholeDisks"] as? [String]
    }

    static func parse(_ output: String) -> DiskHealth? {
        guard let info = dictionary(output), let device = info["DeviceIdentifier"] as? String else { return nil }
        // O nome da chave é da Apple: os detalhes mudam de disco para disco.
        let smart = info["SMARTDeviceSpecificKeysMayVaryNotGuaranteed"] as? [String: Any] ?? [:]

        /// Contadores de 128 bits vêm em duas metades; `nil` se faltar ou não couber em 64 bits.
        func counter(_ key: String) -> Int64? {
            if let high = (smart[key + "_1"] as? NSNumber)?.int64Value, high != 0 { return nil }
            return (smart[key + "_0"] as? NSNumber)?.int64Value
        }
        /// A unidade são mil blocos de 512 bytes; zero quer dizer "não informado".
        func bytes(_ key: String) -> Int64? {
            guard let units = counter(key), units > 0 else { return nil }
            let (result, overflow) = units.multipliedReportingOverflow(by: 512_000)
            return overflow ? nil : result
        }
        let status = info["SMARTStatus"] as? String
        let used = smart["PERCENTAGE_USED"] as? Int
        let spare = smart["AVAILABLE_SPARE"] as? Int
        let threshold = smart["AVAILABLE_SPARE_THRESHOLD"] as? Int
        let errors = counter("MEDIA_ERRORS")
        let kelvin = smart["TEMPERATURE"] as? Int ?? 0

        let condition: DiskHealth.Condition
        switch status {
        case "Failing": condition = .failing
        case "Verified":
            let lowSpare = spare.flatMap { s in threshold.map { s < $0 } } ?? false
            condition = lowSpare || (used ?? 0) >= 100 || (errors ?? 0) > 0 ? .attention : .ok
        default: condition = .unknown
        }
        return DiskHealth(
            device: device, model: info["MediaName"] as? String,
            sizeBytes: (info["Size"] as? NSNumber)?.int64Value,
            isInternal: info["Internal"] as? Bool, isSolidState: info["SolidState"] as? Bool,
            condition: condition, smartStatus: status,
            percentageUsed: used, availableSparePercent: spare, spareThresholdPercent: threshold,
            mediaErrors: errors, bytesWritten: bytes("DATA_UNITS_WRITTEN"), bytesRead: bytes("DATA_UNITS_READ"),
            powerOnHours: counter("POWER_ON_HOURS"),
            temperatureCelsius: kelvin > 0 ? kelvin - 273 : nil)
    }

    private static func dictionary(_ output: String) -> [String: Any]? {
        try? PropertyListSerialization.propertyList(from: Data(output.utf8), format: nil) as? [String: Any]
    }
}
