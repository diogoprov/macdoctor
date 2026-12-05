import XCTest
@testable import MacDoctorCore

final class SafetyTests: XCTestCase {
    private var home: URL!

    override func setUpWithError() throws {
        home = FileManager.default.temporaryDirectory
            .appendingPathComponent("macdoctor-home-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: home)
    }

    func testAllowsCachesInsideHome() throws {
        XCTAssertNoThrow(try Safety.validate(path: "~/Library/Caches", home: home))
    }

    func testRejectsPathsOutsideHome() {
        XCTAssertThrowsError(try Safety.validate(path: "/etc", home: home)) {
            XCTAssertEqual($0 as? Safety.Violation, .outsideHome)
        }
    }

    func testRejectsHomeItself() {
        XCTAssertThrowsError(try Safety.validate(path: "~", home: home)) {
            XCTAssertEqual($0 as? Safety.Violation, .outsideHome)
        }
    }

    func testRejectsProtectedFolders() {
        for sub in ["~/Documents", "~/Documents/tese", "~/Desktop", "~/Library/Keychains"] {
            XCTAssertThrowsError(try Safety.validate(path: sub, home: home), sub) {
                XCTAssertEqual($0 as? Safety.Violation, .protectedPath)
            }
        }
    }

    func testRejectsSymlinkIntoProtectedFolder() throws {
        let docs = home.appendingPathComponent("Documents")
        try FileManager.default.createDirectory(at: docs, withIntermediateDirectories: true)
        let link = home.appendingPathComponent("innocent")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: docs)
        XCTAssertThrowsError(try Safety.validate(path: "~/innocent", home: home)) {
            XCTAssertEqual($0 as? Safety.Violation, .protectedPath)
        }
    }
}

final class ScannerTests: XCTestCase {
    func testCountsAllocatedBytesAndSkipsSymlinks() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("macdoctor-scan-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let file = dir.appendingPathComponent("a.bin")
        try Data(repeating: 1, count: 10_000).write(to: file)
        try FileManager.default.createSymbolicLink(
            at: dir.appendingPathComponent("link"), withDestinationURL: file)

        let result = Scanner.size(of: dir)
        XCTAssertEqual(result.fileCount, 1)
        XCTAssertGreaterThanOrEqual(result.bytes, 10_000)
        XCTAssertEqual(result.unreadable, 0)
    }
}

final class RuleSetTests: XCTestCase {
    func testBundledRulesLoadAndAreValid() throws {
        let set = try RuleSet.bundled()
        XCTAssertFalse(set.rules.isEmpty)
        XCTAssertEqual(Set(set.rules.map(\.id)).count, set.rules.count)
    }

    func testRejectsRuleThatTargetsProtectedFolder() throws {
        let json = #"[{"id":"x","title":"x","path":"~/Documents","risk":"review","action":"trash","note":null}]"#
        let file = FileManager.default.temporaryDirectory
            .appendingPathComponent("rules-\(UUID().uuidString).json")
        try json.write(to: file, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: file) }

        XCTAssertThrowsError(try RuleSet.load(from: file)) {
            XCTAssertEqual($0 as? RuleError, .unsafePath(id: "x", reason: .protectedPath))
        }
    }
}
