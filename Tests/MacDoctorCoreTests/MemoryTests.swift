import XCTest
@testable import MacDoctorCore

final class MemoryTests: XCTestCase {
    func testPressureLevels() {
        XCTAssertEqual(Memory.pressure(level: 1), .normal)
        XCTAssertEqual(Memory.pressure(level: 2), .warning)
        XCTAssertEqual(Memory.pressure(level: 4), .critical)
        XCTAssertNil(Memory.pressure(level: 3), "valor desconhecido não vira diagnóstico")
        XCTAssertNil(Memory.pressure(level: nil))
    }

    func testUsageFromPageCounts() {
        var pages = vm_statistics64()
        pages.internal_page_count = 100
        pages.purgeable_count = 10
        pages.wire_count = 20
        pages.compressor_page_count = 5
        pages.external_page_count = 40
        let usage = Memory.usage(pages: pages, pageSize: 16384)
        XCTAssertEqual(usage.apps, 90 * 16384)
        XCTAssertEqual(usage.wired, 20 * 16384)
        XCTAssertEqual(usage.compressed, 5 * 16384)
        XCTAssertEqual(usage.cached, 50 * 16384)
        XCTAssertEqual(usage.used, 115 * 16384)
    }

    /// As contagens são lidas em momentos diferentes; não pode estourar nem ficar negativo.
    func testMorePurgeableThanInternal() {
        var pages = vm_statistics64()
        pages.internal_page_count = 1
        pages.purgeable_count = 2
        XCTAssertEqual(Memory.usage(pages: pages, pageSize: 4096).apps, 0)
    }

    func testProgramName() {
        XCTAssertEqual(Memory.programName("/Applications/A.app/Contents/Frameworks/A Helper.app/Contents/MacOS/A Helper"), "A")
        XCTAssertEqual(Memory.programName("/usr/local/bin/node"), "node")
        XCTAssertEqual(Memory.programName("/x/share/claude/versions/2.1.306"), "claude/versions/2.1.306")
        XCTAssertEqual(Memory.programName("/X/WebContent.xpc/Contents/MacOS/com.apple.WebKit.WebContent"),
                       "com.apple.WebKit.WebContent")
    }

    func testGroupsProcessesOfTheSameApp() {
        let programs = Memory.group([
            ("/Applications/A.app/Contents/MacOS/A", 10),
            ("/usr/bin/b", 25),
            ("/Applications/A.app/Contents/Frameworks/H.app/Contents/MacOS/H", 20),
            ("/usr/bin/c", 25),
        ])
        XCTAssertEqual(programs, [
            MemoryProgram(name: "A", processes: 2, bytes: 30),
            MemoryProgram(name: "b", processes: 1, bytes: 25),
            MemoryProgram(name: "c", processes: 1, bytes: 25),
        ])
    }

    func testRunOnThisMac() throws {
        let report = Memory.run()
        XCTAssertEqual(report.physical, Int64(ProcessInfo.processInfo.physicalMemory))
        let usage = try XCTUnwrap(report.usage)
        XCTAssertGreaterThan(usage.used, 0)
        XCTAssertLessThanOrEqual(usage.used, report.physical)
        let swap = try XCTUnwrap(report.swap)
        XCTAssertLessThanOrEqual(swap.used, swap.total)
        XCTAssertFalse(report.programs.isEmpty, "ao menos este processo é medido")
    }
}
