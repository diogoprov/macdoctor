import XCTest
@testable import MacDoctorCore

final class DisksTests: XCTestCase {
    private func disk(_ changes: [String: Any] = [:], smart: [String: Any]? = [:]) throws -> DiskHealth {
        var info: [String: Any] = [
            "DeviceIdentifier": "disk0", "MediaName": "SSD X", "Size": 1_000_000_000_000,
            "Internal": true, "SolidState": true, "SMARTStatus": "Verified",
        ]
        info.merge(changes) { $1 }
        if let smart {
            let base: [String: Any] = [
                "PERCENTAGE_USED": 2, "AVAILABLE_SPARE": 100, "AVAILABLE_SPARE_THRESHOLD": 99,
                "DATA_UNITS_WRITTEN_0": 1000, "DATA_UNITS_WRITTEN_1": 0, "DATA_UNITS_READ_0": 0,
                "MEDIA_ERRORS_0": 0, "MEDIA_ERRORS_1": 0, "POWER_ON_HOURS_0": 948, "TEMPERATURE": 319,
            ]
            info["SMARTDeviceSpecificKeysMayVaryNotGuaranteed"] = base.merging(smart) { $1 }
        }
        let data = try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
        return try XCTUnwrap(Disks.parse(String(decoding: data, as: UTF8.self)))
    }

    func testReadsHealthyDisk() throws {
        let d = try disk()
        XCTAssertEqual(d.device, "disk0")
        XCTAssertEqual(d.model, "SSD X")
        XCTAssertEqual(d.isInternal, true)
        XCTAssertEqual(d.isSolidState, true)
        XCTAssertEqual(d.condition, .ok)
        XCTAssertEqual(d.percentageUsed, 2)
        XCTAssertEqual(d.bytesWritten, 512_000_000, "a unidade são mil blocos de 512 bytes")
        XCTAssertNil(d.bytesRead, "zero quer dizer que o disco não informa")
        XCTAssertEqual(d.mediaErrors, 0)
        XCTAssertEqual(d.powerOnHours, 948)
        XCTAssertEqual(d.temperatureCelsius, 46)
    }

    func testCondition() throws {
        XCTAssertEqual(try disk(["SMARTStatus": "Failing"]).condition, .failing)
        XCTAssertEqual(try disk(smart: ["PERCENTAGE_USED": 100]).condition, .attention)
        XCTAssertEqual(try disk(smart: ["PERCENTAGE_USED": 99]).condition, .ok)
        XCTAssertEqual(try disk(smart: ["AVAILABLE_SPARE": 98]).condition, .attention)
        XCTAssertEqual(try disk(smart: ["MEDIA_ERRORS_0": 1]).condition, .attention)
    }

    /// Discos USB em geral não informam o SMART: isso não é "tudo bem".
    func testUnknownIsNotOK() throws {
        let d = try disk(["SMARTStatus": "Not Supported"], smart: nil)
        XCTAssertEqual(d.condition, .unknown)
        XCTAssertNil(d.percentageUsed)
        XCTAssertNil(d.mediaErrors)
        XCTAssertNil(d.temperatureCelsius)
        XCTAssertEqual(try disk(["SMARTStatus": "Outra coisa"]).condition, .unknown)
    }

    /// O nome da chave avisa que os detalhes podem variar ou faltar.
    func testMissingOrHugeDetails() throws {
        let missing = try disk(smart: nil)
        XCTAssertEqual(missing.condition, .ok)
        XCTAssertNil(missing.percentageUsed)
        XCTAssertNil(try disk(smart: ["DATA_UNITS_WRITTEN_1": 1]).bytesWritten, "não cabe em 64 bits")
        XCTAssertNil(try disk(smart: ["DATA_UNITS_WRITTEN_0": Int64.max]).bytesWritten)
    }

    func testListAndGarbage() {
        XCTAssertNil(Disks.parse("isto não é um plist"))
        XCTAssertNil(Disks.parseList("isto não é um plist"))
        XCTAssertEqual(Disks.parseList("""
        <plist version="1.0"><dict><key>WholeDisks</key><array><string>disk0</string>\
        <string>disk4</string></array></dict></plist>
        """), ["disk0", "disk4"])
    }

    func testCommandFailure() {
        struct Failure: Error {}
        XCTAssertThrowsError(try Disks.run { _ in throw Failure() })
        XCTAssertThrowsError(try Disks.run { _ in "lixo" })
        let list = "<plist version=\"1.0\"><dict><key>WholeDisks</key><array><string>disk9</string></array></dict></plist>"
        let report = try? Disks.run { if $0.first == "list" { return list } else { throw Failure() } }
        XCTAssertEqual(report?.disks, [])
        XCTAssertEqual(report?.unreadable, ["disk9"])
    }
}
