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

    /// Item 3 do roadmap: como o `du`, cada arquivo com hardlinks conta uma vez só.
    func testHardlinkCountedOnce() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("macdoctor-hardlink-\(UUID().uuidString)")
        let fm = FileManager.default
        try fm.createDirectory(at: dir.appendingPathComponent("sub"), withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }

        let file = dir.appendingPathComponent("a.bin")
        try Data(repeating: 1, count: 50_000).write(to: file)
        let single = Scanner.size(of: dir)
        try fm.linkItem(at: file, to: dir.appendingPathComponent("sub/a-link.bin"))

        let result = Scanner.size(of: dir)
        XCTAssertEqual(result.bytes, single.bytes)
        XCTAssertEqual(result.fileCount, 1)
    }
}

final class TreeTests: XCTestCase {
    private var dir: URL!

    // dir/
    //   top.bin            1_000 bytes
    //   link -> top.bin    (ignorado)
    //   a/
    //     a.bin           20_000
    //     b/
    //       b.bin         300_000
    //       c/c.bin       4_000
    //   empty/
    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("macdoctor-tree-\(UUID().uuidString)")
        let fm = FileManager.default
        try fm.createDirectory(at: dir.appendingPathComponent("a/b/c"), withIntermediateDirectories: true)
        try fm.createDirectory(at: dir.appendingPathComponent("empty"), withIntermediateDirectories: true)
        try Data(repeating: 1, count: 1_000).write(to: dir.appendingPathComponent("top.bin"))
        try Data(repeating: 1, count: 20_000).write(to: dir.appendingPathComponent("a/a.bin"))
        try Data(repeating: 1, count: 300_000).write(to: dir.appendingPathComponent("a/b/b.bin"))
        try Data(repeating: 1, count: 4_000).write(to: dir.appendingPathComponent("a/b/c/c.bin"))
        try fm.createSymbolicLink(
            at: dir.appendingPathComponent("link"),
            withDestinationURL: dir.appendingPathComponent("top.bin"))
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: dir)
    }

    /// Critério do roadmap: em todo nó, soma dos filhos == total do pai.
    private func assertChildrenSumToParent(_ node: TreeNode, file: StaticString = #filePath, line: UInt = #line) {
        guard !node.children.isEmpty else { return }
        XCTAssertEqual(node.children.reduce(0) { $0 + $1.bytes }, node.bytes, node.name, file: file, line: line)
        XCTAssertEqual(node.children.reduce(0) { $0 + $1.fileCount }, node.fileCount, node.name, file: file, line: line)
        node.children.forEach { assertChildrenSumToParent($0, file: file, line: line) }
    }

    private func maxDepth(_ node: TreeNode) -> Int {
        node.children.map { 1 + maxDepth($0) }.max() ?? 0
    }

    func testChildrenSumToParentAtEveryDepth() {
        for depth in 0...4 {
            let root = Tree.build(at: dir, depth: depth)
            assertChildrenSumToParent(root)
            XCTAssertLessThanOrEqual(maxDepth(root), depth, "depth \(depth)")
        }
    }

    func testRootTotalMatchesScanner() {
        let flat = Scanner.size(of: dir)
        for depth in 0...3 {
            let root = Tree.build(at: dir, depth: depth)
            XCTAssertEqual(root.bytes, flat.bytes, "depth \(depth)")
            XCTAssertEqual(root.fileCount, flat.fileCount, "depth \(depth)")
            XCTAssertEqual(root.fileCount, 4, "symlink não conta")
        }
    }

    func testDepthOneListsFoldersAndLooseFiles() {
        let root = Tree.build(at: dir, depth: 1)
        // Ordenado do maior para o menor; pasta vazia aparece com 0.
        XCTAssertEqual(root.children.map(\.name), ["a", Tree.looseFilesName, "empty"])
        XCTAssertEqual(root.children.first?.fileCount, 3)
        XCTAssertTrue(root.children.allSatisfy { $0.children.isEmpty })
        // O nó de arquivos soltos não tem caminho próprio (não é uma pasta real).
        XCTAssertNil(root.children.first { $0.name == Tree.looseFilesName }?.path)
        // Compara caminhos resolvidos: o sistema devolve /private/var/... para /var/...
        let aPath = try? XCTUnwrap(root.children.first { $0.name == "a" }?.path)
        XCTAssertEqual(aPath.map { URL(fileURLWithPath: $0).resolvingSymlinksInPath() },
                       dir.appendingPathComponent("a").resolvingSymlinksInPath())
    }

    /// Hardlink entre pastas irmãs: conta uma vez na árvore inteira, então a soma dos filhos
    /// continua fechando com o pai e o total continua igual ao do `Scanner`.
    func testHardlinkAcrossFoldersCountedOnceInWholeTree() throws {
        let fm = FileManager.default
        try fm.createDirectory(at: dir.appendingPathComponent("x"), withIntermediateDirectories: true)
        try fm.createDirectory(at: dir.appendingPathComponent("y"), withIntermediateDirectories: true)
        let big = dir.appendingPathComponent("x/big.bin")
        try Data(repeating: 1, count: 50_000).write(to: big)
        try fm.linkItem(at: big, to: dir.appendingPathComponent("y/big-link.bin"))
        try fm.linkItem(at: big, to: dir.appendingPathComponent("a/b/big-link2.bin"))

        let flat = Scanner.size(of: dir)
        XCTAssertEqual(flat.fileCount, 5, "4 da fixture + big.bin uma vez")
        for depth in 0...4 {
            let root = Tree.build(at: dir, depth: depth)
            assertChildrenSumToParent(root)
            XCTAssertEqual(root.bytes, flat.bytes, "depth \(depth)")
            XCTAssertEqual(root.fileCount, flat.fileCount, "depth \(depth)")
        }
    }

    func testUnreadableFolderIsCountedNotSilentlyEmpty() throws {
        let locked = dir.appendingPathComponent("locked")
        try FileManager.default.createDirectory(at: locked, withIntermediateDirectories: true)
        try Data(repeating: 1, count: 5_000).write(to: locked.appendingPathComponent("x.bin"))
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: locked.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked.path) }

        for depth in 1...2 {
            let root = Tree.build(at: dir, depth: depth)
            let node = try XCTUnwrap(root.children.first { $0.name == "locked" })
            XCTAssertEqual(node.bytes, 0)
            XCTAssertEqual(node.unreadable, 1, "depth \(depth)")
            XCTAssertGreaterThanOrEqual(root.unreadable, 1)
            assertChildrenSumToParent(root)
        }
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

final class SpaceTests: XCTestCase {
    /// Saída real de `tmutil listlocalsnapshots /` (2026-12-20), encurtada.
    func testParsesLocalSnapshotList() {
        let output = """
        Snapshots for disk /:
        com.apple.TimeMachine.2026-12-19-110251.local
        com.apple.TimeMachine.2026-12-20-102703.local

        """
        XCTAssertEqual(Space.parseLocalSnapshots(output),
                       ["com.apple.TimeMachine.2026-12-19-110251.local",
                        "com.apple.TimeMachine.2026-12-20-102703.local"])
    }

    func testParsesEmptySnapshotList() {
        XCTAssertEqual(Space.parseLocalSnapshots("Snapshots for disk /:\n"), [])
    }

    /// Invariantes no volume de inicialização: purgeable é a diferença entre o livre que o
    /// Finder mostra e o livre de fato, nunca negativa.
    func testReportForStartupVolumeIsConsistent() throws {
        let report = try Space.report(for: URL(fileURLWithPath: "/"))
        XCTAssertGreaterThan(report.totalBytes, 0)
        XCTAssertLessThanOrEqual(report.availableBytes, report.totalBytes)
        XCTAssertEqual(report.purgeableBytes,
                       max(0, report.availableForImportantUsageBytes - report.availableBytes))
    }

    func testReportForMissingPathThrows() {
        XCTAssertThrowsError(try Space.report(for: URL(fileURLWithPath: "/nao/existe-\(UUID().uuidString)")))
    }
}
