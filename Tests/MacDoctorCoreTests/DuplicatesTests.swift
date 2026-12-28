import XCTest
@testable import MacDoctorCore

final class DuplicatesTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent("macdoctor-dupes-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: root)
    }

    /// `size` bytes, todos iguais menos o último.
    @discardableResult
    private func write(_ path: String, last: UInt8 = 0, size: Int = 40_000) throws -> URL {
        let url = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        var data = Data(repeating: 7, count: size)
        if size > 0 { data[size - 1] = last }
        try data.write(to: url)
        return url
    }

    private func find(minBytes: Int64 = 1, excluding: Exclusions = .none,
                      progress: ScanProgress? = nil) -> DuplicateReport {
        Duplicates.find(in: root, minBytes: minBytes, excluding: excluding, progress: progress)
    }

    private func names(_ report: DuplicateReport) -> [[String]] {
        report.groups.map { $0.copies.map { $0.path.components(separatedBy: root.lastPathComponent + "/")[1] } }
    }

    func testGroupsOnlyRealCopies() throws {
        try write("a.pdf", last: 1)
        try write("sub/b.pdf", last: 1)
        try write("outro.pdf", last: 2)  // mesmo tamanho, conteúdo diferente
        try write("menor.pdf", last: 1, size: 39_999)
        let report = find()
        XCTAssertEqual(names(report), [["a.pdf", "sub/b.pdf"]])
        XCTAssertEqual(report.groups[0].size, 40_000)
        XCTAssertEqual(report.reclaimableBytes, report.groups[0].copies[0].allocated)
        XCTAssertGreaterThan(report.reclaimableBytes, 0)
    }

    func testHardlinksAreNotDuplicates() throws {
        let a = try write("a")
        try FileManager.default.linkItem(at: a, to: root.appendingPathComponent("b"))
        XCTAssertEqual(find().groups, [])
    }

    /// Apagar um nome de um arquivo com hardlinks não libera nada; apagar a cópia solta, sim.
    func testCopyOfHardlinkedFileReclaimsOnlyTheLooseCopy() throws {
        let a = try write("a")
        try FileManager.default.linkItem(at: a, to: root.appendingPathComponent("b"))
        try write("c")
        let group = try XCTUnwrap(find().groups.first)
        XCTAssertEqual(group.copies.count, 2)
        XCTAssertEqual(group.copies.map(\.hardlinks).sorted(), [1, 2])
        XCTAssertEqual(group.reclaimableBytes, group.copies.first { $0.hardlinks == 1 }?.allocated)
    }

    func testClonesShareSpace() throws {
        let a = try write("a")
        try XCTSkipUnless(clonefile(a.path, root.appendingPathComponent("clone").path, 0) == 0,
                          "volume sem clones")
        let onlyClones = try XCTUnwrap(find().groups.first)
        XCTAssertEqual(onlyClones.copies.map(\.sharesSpace), [true, true])
        XCTAssertEqual(onlyClones.reclaimableBytes, 0)

        try write("copia")
        let mixed = try XCTUnwrap(find().groups.first)
        XCTAssertEqual(mixed.copies.map(\.sharesSpace), [true, true, false])
        XCTAssertEqual(mixed.reclaimableBytes, mixed.copies[2].allocated)
    }

    func testMinimumSizeAndEmptyFiles() throws {
        try write("vazio1", size: 0)
        try write("vazio2", size: 0)
        try write("a")
        try write("b")
        XCTAssertEqual(find(minBytes: 0).groups.count, 1)
        XCTAssertEqual(find(minBytes: 40_000).groups.count, 1)
        XCTAssertEqual(find(minBytes: 40_001).groups.count, 0)
    }

    func testSkipsHiddenSymlinksPackagesAndExclusions() throws {
        let a = try write("a")
        try write(".oculto/b")
        try write("Fotos.app/Contents/c")
        try write("fora/d")
        try FileManager.default.createSymbolicLink(
            at: root.appendingPathComponent("link"), withDestinationURL: a)
        let excluded = Exclusions.parse(root.appendingPathComponent("fora").path, home: root)
        let report = find(excluding: excluded)
        XCTAssertEqual(report.groups, [])
        XCTAssertEqual(report.excluded, 1)
        XCTAssertEqual(report.packages.map { ($0 as NSString).lastPathComponent }, ["Fotos.app"])
    }

    func testUnreadableFileIsReportedNotGrouped() throws {
        try write("a")
        let b = try write("b")
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: b.path)
        let report = find()
        XCTAssertEqual(report.groups, [])
        XCTAssertEqual(report.unreadable, 1)
    }

    func testBiggestReclaimableFirst() throws {
        for name in ["p1", "p2"] { try write(name) }
        for name in ["g1", "g2"] { try write(name, size: 400_000) }
        XCTAssertEqual(names(find()), [["g1", "g2"], ["p1", "p2"]])
    }

    func testNarrowedEqualsFindingAgain() throws {
        for name in ["p1", "p2"] { try write(name) }
        for name in ["g1", "g2", "g3"] { try write(name, size: 400_000) }
        for limit: Int64 in [1, 40_000, 40_001, 400_000, 400_001] {
            XCTAssertEqual(find().narrowed(minBytes: limit), find(minBytes: limit))
        }
    }

    func testRemovingEqualsFindingAgain() throws {
        for name in ["p1", "p2"] { try write(name) }
        let g1 = try write("g1", size: 400_000)
        try write("g2", size: 400_000)
        XCTAssertEqual(clonefile(g1.path, root.appendingPathComponent("g3").path, 0), 0)
        for gone in [["g2"], ["g1"], ["g3", "p1"]] {
            let before = find()
            let paths = before.groups.flatMap { $0.copies.map(\.path) }.filter { gone.contains(($0 as NSString).lastPathComponent) }
            XCTAssertEqual(paths.count, gone.count)
            let hidden = root.appendingPathComponent(".fora")
            try FileManager.default.createDirectory(at: hidden, withIntermediateDirectories: true)
            for p in paths { try FileManager.default.moveItem(atPath: p, toPath: hidden.path + "/" + (p as NSString).lastPathComponent) }
            XCTAssertEqual(before.removing(Set(paths)), find(), "\(gone)")
            for p in paths { try FileManager.default.moveItem(atPath: hidden.path + "/" + (p as NSString).lastPathComponent, toPath: p) }
        }
    }

    func testCancelledSearchReportsNothingUnconfirmed() throws {
        try write("a")
        try write("b")
        let progress = ScanProgress()
        progress.cancel()
        XCTAssertEqual(find(progress: progress).groups, [])
    }

    func testHashMatchesKnownValue() throws {
        let url = root.appendingPathComponent("abc")
        try Data("abc".utf8).write(to: url)
        XCTAssertEqual(try FileHash.sha256(url.path),
                       "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    }
}
