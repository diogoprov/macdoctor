import Foundation

public struct BatteryHealth: Codable, Sendable, Equatable {
    public enum Condition: String, Codable, Sendable {
        case ok
        /// O macOS não aponta defeito, mas a bateria guarda menos de 80% da carga original.
        case worn
        /// O macOS recomenda verificar ou trocar a bateria.
        case service
        case unknown
    }

    public let condition: Condition
    /// Como o macOS informa (ex.: "Good").
    public let reportedHealth: String?
    /// Carga máxima atual em relação à bateria nova; `nil` nos Macs que não informam.
    public let maximumCapacityPercent: Int?
    public let cycleCount: Int?
    public let chargePercent: Int?
    public let isCharging: Bool?
}

public struct BatteryReport: Codable, Sendable, Equatable {
    /// `nil` se o Mac não tem bateria.
    public let battery: BatteryHealth?
}

/// Saúde da bateria (M5), com os mesmos dados do app Informações do Sistema. Somente leitura.
public enum Battery {
    struct UnexpectedOutput: Error, CustomStringConvertible {
        let description = "a saída do `system_profiler` não pôde ser lida"
    }

    public static func run() throws -> BatteryReport {
        try parse(try Space.run("/usr/sbin/system_profiler", ["SPPowerDataType", "-json"]))
    }

    static func parse(_ output: String) throws -> BatteryReport {
        guard let content = try? JSONSerialization.jsonObject(with: Data(output.utf8)) as? [String: Any],
              let sections = content["SPPowerDataType"] as? [[String: Any]]
        else { throw UnexpectedOutput() }
        guard let section = sections.first(where: { $0["_name"] as? String == "spbattery_information" }) else {
            return BatteryReport(battery: nil)
        }
        let health = section["sppower_battery_health_info"] as? [String: Any] ?? [:]
        let charge = section["sppower_battery_charge_info"] as? [String: Any] ?? [:]

        let reported = health["sppower_battery_health"] as? String
        let capacity = (health["sppower_battery_health_maximum_capacity"] as? String)
            .flatMap { Int($0.replacingOccurrences(of: "%", with: "").trimmingCharacters(in: .whitespaces)) }
        let condition: BatteryHealth.Condition
        switch reported {
        case "Good": condition = (capacity ?? 100) < 80 ? .worn : .ok
        // Valores descritos em `IOKit/ps/IOPSKeys.h`.
        case "Fair", "Poor", "Check Battery", "Permanent Battery Failure": condition = .service
        default: condition = .unknown
        }
        return BatteryReport(battery: BatteryHealth(
            condition: condition, reportedHealth: reported, maximumCapacityPercent: capacity,
            cycleCount: health["sppower_battery_cycle_count"] as? Int,
            chargePercent: charge["sppower_battery_state_of_charge"] as? Int,
            isCharging: (charge["sppower_battery_is_charging"] as? String).map { $0 == "TRUE" }))
    }
}
