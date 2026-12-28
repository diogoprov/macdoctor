import XCTest
@testable import MacDoctorCore

final class ReportTests: XCTestCase {
    /// Tudo o que identifica o usuário, um arquivo, um app ou um disco leva esta marca.
    private let secret = "SEGREDO"

    private func report(pressure: MemoryPressure? = .normal, disk: DiskHealth.Condition = .ok,
                        battery: BatteryHealth.Condition = .ok) -> SummaryReport {
        let path = "/Users/\(secret)/x"
        func finding(_ id: String, _ bytes: Int64, inside: String? = nil, unreadable: Int = 0) -> Finding {
            Finding(rule: Rule(id: id, title: "Título \(id)", path: path, risk: .regenerable, action: .trash, note: nil),
                    resolvedPath: path, bytes: bytes, fileCount: 1, unreadable: unreadable, insideRuleID: inside)
        }
        func item(automatic: Bool, missing: String? = nil, signature: StartupItem.Signature?) -> StartupItem {
            StartupItem(label: secret, kind: .userAgent, plist: path, target: path, startsAutomatically: automatic,
                        running: true, missing: missing, signature: signature, developer: secret)
        }
        func leftover(_ bytes: Int64, unknown: Bool) -> Leftover {
            Leftover(url: URL(fileURLWithPath: path + secret),
                     scan: ScanResult(bytes: bytes, fileCount: unknown ? 0 : 1, unreadable: unknown ? 1 : 0), documentCount: 0)
        }
        return SummaryReport(
            date: Date(timeIntervalSince1970: 0), macOSVersion: "27.0.0",
            cpu: CPUReport(cores: 8, seconds: 3, busyPercent: 12,
                           programs: [CPUProgram(name: secret, processes: 1, percentOfOneCore: 90)]),
            memory: MemoryReport(physical: 100, pressure: pressure,
                                 usage: MemoryUsage(apps: 10, wired: 20, compressed: 5, cached: 50),
                                 swap: SwapUsage(total: 9, used: 3),
                                 programs: [MemoryProgram(name: secret, processes: 1, bytes: 1)], unmeasuredProcesses: 0),
            disks: DisksReport(disks: [DiskHealth(
                device: secret, model: secret, sizeBytes: 1, isInternal: true, isSolidState: true, condition: disk,
                smartStatus: secret, percentageUsed: 2, availableSparePercent: 100, spareThresholdPercent: 10,
                mediaErrors: 0, bytesWritten: 1, bytesRead: 1, powerOnHours: 1, temperatureCelsius: 30)], unreadable: [secret]),
            battery: BatteryReport(battery: BatteryHealth(
                condition: battery, reportedHealth: secret, maximumCapacityPercent: 90, cycleCount: 7,
                chargePercent: 50, isCharging: false)),
            space: SpaceReport(volumePath: path, volumeName: secret, totalBytes: 100, availableBytes: 40,
                               availableForImportantUsageBytes: 60, purgeableBytes: 20, localSnapshots: [secret], snapshotsError: nil),
            findings: [finding("a", 50, unreadable: 1), finding("b", 20, inside: "a")],
            leftovers: LeftoverReport(appCount: 1, unreadableAppFolders: [path],
                                      leftovers: [leftover(30, unknown: false), leftover(0, unknown: true)], doubtful: [secret]),
            startup: StartupReport(items: [item(automatic: true, signature: .developer),
                                           item(automatic: true, missing: path, signature: nil),
                                           item(automatic: false, signature: .unsigned)],
                                   unreadable: [path], inactive: [path]))
    }

    func testSummaryHasNoPathsOrNames() throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .withoutEscapingSlashes
        let json = String(decoding: try encoder.encode(report()), as: UTF8.self)
        XCTAssertFalse(json.contains(secret), json)
        XCTAssertFalse(json.contains("/"), json)
    }

    func testCounts() {
        let r = report()
        XCTAssertEqual(r.cleanup?.totalBytes, 50, "o item aninhado não entra duas vezes")
        XCTAssertEqual(r.cleanup?.items.map(\.isPartial), [true, false])
        XCTAssertEqual(r.leftovers, .init(folders: 2, bytes: 30, sizeUnknown: 1))
        XCTAssertEqual(r.startup, .init(items: 3, startAutomatically: 1, missing: 1, unrecognizedSignature: 1, unreadable: 1))
        XCTAssertEqual(r.memory?.usedBytes, 35)
        XCTAssertEqual(r.space?.localSnapshots, 1)
        XCTAssertEqual(r.unavailable, [])
    }

    func testAttention() {
        XCTAssertEqual(report().attention, [])
        XCTAssertEqual(report(pressure: nil, disk: .unknown, battery: .unknown).attention, [], "não saber não é problema")
        XCTAssertEqual(report(pressure: .warning, disk: .attention, battery: .worn).attention, [.memory, .disks, .battery])
        XCTAssertEqual(report(pressure: .critical, disk: .failing, battery: .service).attention, [.memory, .disks, .battery])
    }

    func testUnmeasuredSectionsAreListed() {
        let r = SummaryReport(date: Date(), macOSVersion: "27.0.0", cpu: nil, memory: nil, disks: nil,
                              battery: BatteryReport(battery: nil), space: nil, findings: nil, leftovers: nil, startup: nil)
        XCTAssertEqual(r.unavailable, [.cpu, .memory, .disks, .space, .cleanup, .leftovers, .startup])
        XCTAssertEqual(r.battery?.isPresent, false, "Mac sem bateria não é falha")
        XCTAssertNil(r.cleanup)
    }
}
