import XCTest
@testable import MacDoctorCore

final class BatteryTests: XCTestCase {
    private func output(health: String? = "Good", capacity: String? = "100%", cycles: Int? = 39) throws -> String {
        var details: [String: Any] = [:]
        details["sppower_battery_health"] = health
        details["sppower_battery_health_maximum_capacity"] = capacity
        details["sppower_battery_cycle_count"] = cycles
        let battery: [String: Any] = [
            "_name": "spbattery_information",
            "sppower_battery_charge_info": ["sppower_battery_state_of_charge": 50, "sppower_battery_is_charging": "FALSE"],
            "sppower_battery_health_info": details,
        ]
        let data = try JSONSerialization.data(withJSONObject: ["SPPowerDataType": [["_name": "sppower_information"], battery]])
        return String(decoding: data, as: UTF8.self)
    }

    private func battery(health: String? = "Good", capacity: String? = "100%", cycles: Int? = 39) throws -> BatteryHealth {
        try XCTUnwrap(Battery.parse(try output(health: health, capacity: capacity, cycles: cycles)).battery)
    }

    func testHealthyBattery() throws {
        let b = try battery()
        XCTAssertEqual(b.condition, .ok)
        XCTAssertEqual(b.maximumCapacityPercent, 100)
        XCTAssertEqual(b.cycleCount, 39)
        XCTAssertEqual(b.chargePercent, 50)
        XCTAssertEqual(b.isCharging, false)
    }

    func testCondition() throws {
        XCTAssertEqual(try battery(capacity: "80%").condition, .ok)
        XCTAssertEqual(try battery(capacity: "79%").condition, .worn)
        for value in ["Fair", "Poor", "Check Battery", "Permanent Battery Failure"] {
            XCTAssertEqual(try battery(health: value).condition, .service, value)
        }
    }

    func testMissingDataIsNotOK() throws {
        let b = try battery(health: nil, capacity: nil, cycles: nil)
        XCTAssertEqual(b.condition, .unknown)
        XCTAssertNil(b.maximumCapacityPercent)
        XCTAssertNil(b.cycleCount)
        XCTAssertEqual(try battery(health: "Outra coisa").condition, .unknown)
        XCTAssertEqual(try battery(capacity: nil).condition, .ok, "Macs antigos não informam a capacidade")
        XCTAssertNil(try battery(capacity: "n/d").maximumCapacityPercent)
    }

    func testMacWithoutBattery() throws {
        XCTAssertNil(try Battery.parse(#"{"SPPowerDataType": [{"_name": "sppower_information"}]}"#).battery)
    }

    func testUnexpectedOutputAndCommandFailure() {
        XCTAssertThrowsError(try Battery.parse("lixo"))
        XCTAssertThrowsError(try Battery.parse("{}"), "sem os dados não dá para dizer que não há bateria")
    }
}
