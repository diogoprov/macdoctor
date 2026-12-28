import XCTest
@testable import MacDoctorCore

final class CPUTests: XCTestCase {
    func testParsesProcessTimes() {
        let times = CPU.parse("""
          746 104:40.24 /System/Library/a b/corespotlightd
            1   0:01,50 /sbin/launchd
           12 1:02:03.00 /bin/x
        lixo
           13 abc /bin/y
        """)
        XCTAssertEqual(times, [
            .init(pid: 746, path: "/System/Library/a b/corespotlightd"): 104 * 60 + 40.24,
            .init(pid: 1, path: "/sbin/launchd"): 1.5,
            .init(pid: 12, path: "/bin/x"): 3723,
        ])
    }

    func testUsageBetweenTwoReadings() {
        let app = "/Applications/A.app/Contents/MacOS/A"
        let helper = "/Applications/A.app/Contents/Frameworks/H.app/Contents/MacOS/H"
        let before: [CPU.ProcessID: Double] = [
            .init(pid: 1, path: app): 100, .init(pid: 2, path: helper): 5,
            .init(pid: 3, path: "/bin/parado"): 9, .init(pid: 4, path: "/bin/terminou"): 9,
            .init(pid: 5, path: "/bin/antigo"): 50,
        ]
        let after: [CPU.ProcessID: Double] = [
            .init(pid: 1, path: app): 103, .init(pid: 2, path: helper): 6,
            .init(pid: 3, path: "/bin/parado"): 9,
            .init(pid: 5, path: "/bin/novo"): 1,  // o número do processo foi reaproveitado
        ]
        XCTAssertEqual(CPU.programs(before: before, after: after, seconds: 2), [
            CPUProgram(name: "A", processes: 2, percentOfOneCore: 200),
            CPUProgram(name: "novo", processes: 1, percentOfOneCore: 50),
        ])
    }

    func testBusyPercent() {
        XCTAssertEqual(CPU.busyPercent(before: [10, 10, 100, 0], after: [30, 20, 170, 0]), 30)
        XCTAssertNil(CPU.busyPercent(before: [1, 1, 1, 1], after: [1, 1, 1, 1]), "sem tempo decorrido")
        XCTAssertNil(CPU.busyPercent(before: nil, after: [1, 1, 1, 1]))
        // Os contadores do macOS têm 32 bits e recomeçam do zero.
        XCTAssertEqual(CPU.busyPercent(before: [.max, 0, 0, 0], after: [0, 0, 1, 0]), 50)
    }

    func testRunOnThisMac() throws {
        // Intervalo padrão, o mesmo que o programa usa: com 0,3 s, os contadores do macOS
        // às vezes não mudavam entre as duas leituras no CI.
        let report = try CPU.run()
        XCTAssertGreaterThan(report.cores, 0)
        XCTAssertGreaterThanOrEqual(report.seconds, 3)
        let busy = try XCTUnwrap(report.busyPercent)
        XCTAssertTrue((0...100).contains(busy))
    }

    func testCommandFailure() {
        struct Failure: Error {}
        XCTAssertThrowsError(try CPU.run(seconds: 0) { throw Failure() })
        XCTAssertThrowsError(try CPU.run(seconds: 0) { "lixo" })
    }
}
