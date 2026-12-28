import XCTest
@testable import MacDoctorCore
@testable import MacDoctorActions

/// M4: `macdoctor trash-copy`, sempre com pasta pessoal e Lixeira simuladas. A Lixeira de
/// verdade nunca é usada aqui.
final class TrashCopyTests: XCTestCase {
    private let fm = FileManager.default
    private var root: URL!
    private var home: URL { root.appendingPathComponent("home") }
    private var fakeTrash: URL { root.appendingPathComponent("lixeira") }
    private var log: URL { root.appendingPathComponent("registro/actions.jsonl") }

    override func setUpWithError() throws {
        root = fm.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent("macdoctor-copy-\(UUID().uuidString)")
        try fm.createDirectory(at: home, withIntermediateDirectories: true)
        try fm.createDirectory(at: fakeTrash, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? fm.removeItem(at: root)
    }

    @discardableResult
    private func write(_ path: String, _ byte: UInt8 = 7, bytes: Int = 40_000) throws -> String {
        let url = home.appendingPathComponent(path)
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: byte, count: bytes).write(to: url)
        return url.path
    }

    private func path(_ relative: String) -> String { home.appendingPathComponent(relative).path }

    private func plan(_ paths: [String], keep: String, excluding: Exclusions = .none) throws -> CopyPlan {
        try TrashCopy.plan(paths: paths.map(path), keep: path(keep), home: home, excluding: excluding, isInICloud: { _ in false })
    }

    private func apply(_ plan: CopyPlan, excluding: Exclusions = .none, progress: ScanProgress? = nil,
                       beforeMove: @escaping (URL) throws -> Void = { _ in }) throws -> TrashOutcome {
        try TrashCopy.apply(plan, home: home, excluding: excluding, log: log, progress: progress) { url in
            try beforeMove(url)
            let target = self.fakeTrash.appendingPathComponent(UUID().uuidString)
            try self.fm.moveItem(at: url, to: target)
            return target
        }
    }

    private func trashCount() throws -> Int { try fm.contentsOfDirectory(atPath: fakeTrash.path).count }

    /// O plano recusa `item` por um motivo que contém `reason`, e não sobra nada para mover.
    private func assertRefused(_ item: String, keep: String = "fica.pdf", _ reason: String, excluding: Exclusions = .none,
                               file: StaticString = #filePath, line: UInt = #line) throws {
        let p = try plan([item], keep: keep, excluding: excluding)
        XCTAssertEqual(p.items, [], file: file, line: line)
        XCTAssertEqual(p.refused.count, 1, file: file, line: line)
        XCTAssertTrue(p.refused.first?.reason.contains(reason) == true, "\(p.refused)", file: file, line: line)
    }

    private func assertCannotKeep(_ keep: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertThrowsError(try plan(["sai.pdf"], keep: keep), file: file, line: line) {
            guard case TrashCopyError.cannotKeep = $0 else { return XCTFail("\($0)", file: file, line: line) }
        }
    }

    // MARK: Caminho normal

    func testPlanChangesNothingAndApplyMovesOnlyTheChosenCopies() throws {
        try write("Documents/artigo.pdf")
        try write("Downloads/artigo.pdf")
        try write("outra/artigo.pdf")
        try write("nao-escolhida/artigo.pdf")
        let p = try plan(["Downloads/artigo.pdf", "outra/artigo.pdf"], keep: "Documents/artigo.pdf")
        XCTAssertEqual(p.items.map(\.path), [path("Downloads/artigo.pdf"), path("outra/artigo.pdf")])
        XCTAssertEqual(p.refused, [])
        XCTAssertEqual(p.bytes, p.items.reduce(0) { $0 + $1.bytes })
        XCTAssertGreaterThan(p.bytes, 0)
        XCTAssertTrue(fm.fileExists(atPath: path("Downloads/artigo.pdf")))
        XCTAssertFalse(fm.fileExists(atPath: log.path))

        let outcome = try apply(p)
        XCTAssertEqual(outcome.failures, [])
        XCTAssertEqual(outcome.moved.map(\.originalPath), p.items.map(\.path))
        XCTAssertFalse(fm.fileExists(atPath: path("Downloads/artigo.pdf")))
        XCTAssertTrue(fm.fileExists(atPath: path("Documents/artigo.pdf")))
        XCTAssertTrue(fm.fileExists(atPath: path("nao-escolhida/artigo.pdf")))
        let lines = try String(contentsOf: log, encoding: .utf8).split(separator: "\n")
        XCTAssertEqual(lines.count, 2)
        XCTAssertTrue(lines.allSatisfy { $0.contains("trash-copy") && $0.contains("keptPath") })
    }

    func testSelectingKeepsOnlyTheMarkedCopies() throws {
        for name in ["fica.pdf", "a.pdf", "b.pdf"] { try write(name) }
        let p = try plan(["a.pdf", "b.pdf"], keep: "fica.pdf").selecting([path("b.pdf")])
        XCTAssertEqual(p.bytes, p.items[0].bytes)
        XCTAssertEqual(try apply(p).moved.map(\.originalPath), [path("b.pdf")])
        XCTAssertTrue(fm.fileExists(atPath: path("a.pdf")))
    }

    /// Linhas gravadas antes de existir `keptPath` continuam legíveis.
    func testOldLogRecordStillDecodes() throws {
        let old = #"{"date":0,"ruleID":"x","originalPath":"/a","trashedPath":"/b","bytes":1}"#
        XCTAssertNil(try JSONDecoder().decode(TrashRecord.self, from: Data(old.utf8)).keptPath)
    }

    func testICloudCopyIsMarked() throws {
        try write("fica.pdf")
        let out = try write("sai.pdf")
        let p = try TrashCopy.plan(paths: [out], keep: path("fica.pdf"), home: home, isInICloud: { $0.path == out })
        XCTAssertEqual(p.items.map(\.inICloud), [true])
    }

    // MARK: Travas do plano

    func testDifferentContentIsRefused() throws {
        try write("fica.pdf")
        try write("mesmo-tamanho.pdf", 8)
        try write("menor.pdf", bytes: 39_999)
        try assertRefused("mesmo-tamanho.pdf", "conteúdo é diferente")
        try assertRefused("menor.pdf", "conteúdo é diferente")
    }

    func testKeptCopyCannotAlsoGo() throws {
        try write("fica.pdf")
        try fm.createSymbolicLink(atPath: path("atalho"), withDestinationPath: home.path)
        try assertRefused("fica.pdf", "própria cópia")
        try assertRefused("atalho/fica.pdf", "própria cópia")
        if fm.fileExists(atPath: path("FICA.pdf")) { try assertRefused("FICA.pdf", "própria cópia") }
    }

    func testRepeatedPathCountsOnce() throws {
        try write("fica.pdf")
        try write("sai.pdf")
        let p = try plan(["sai.pdf", "sai.pdf"], keep: "fica.pdf")
        XCTAssertEqual(p.items.count, 1)
        XCTAssertEqual(p.refused.map(\.reason), ["repetido na lista"])
    }

    func testHardlinksAndClonesOfTheKeptCopyAreRefused() throws {
        let kept = try write("fica.pdf")
        let a = try write("a.pdf")
        try fm.linkItem(atPath: a, toPath: path("b.pdf"))
        try assertRefused("a.pdf", "hardlinks")
        try XCTSkipUnless(clonefile(kept, path("clone.pdf"), 0) == 0, "volume sem clones")
        try assertRefused("clone.pdf", "clone")
    }

    /// Dois clones entre si, diferentes da que fica: os dois saem, e o espaço conta uma vez.
    func testClonesOfEachOtherCountTheirSpaceOnce() throws {
        try write("fica.pdf")
        let a = try write("a.pdf")
        try XCTSkipUnless(clonefile(a, path("b.pdf"), 0) == 0, "volume sem clones")
        let p = try plan(["a.pdf", "b.pdf"], keep: "fica.pdf")
        XCTAssertEqual(p.items.count, 2)
        XCTAssertEqual(p.items[1].bytes, 0)
        XCTAssertEqual(p.bytes, p.items[0].bytes)
    }

    func testProtectedHiddenAndOutsidePathsAreRefused() throws {
        try write("fica.pdf")
        for item in ["Documents/a.pdf", "Desktop/a.pdf", "Pictures/a.pdf", "Library/Caches/a.pdf", ".config/a.pdf"] {
            try write(item)
            try assertRefused(item, "pasta protegida")
        }
        try write("projeto/.cache/a.pdf")
        try assertRefused("projeto/.cache/a.pdf", "oculta")
        try write("../fora.pdf")
        try assertRefused("../fora.pdf", "fora da pasta pessoal")
    }

    func testSymlinksFoldersAndEmptyFilesAreRefused() throws {
        try write("fica.pdf")
        try write("pasta/x.pdf")
        try write("vazio.pdf", bytes: 0)
        try fm.createSymbolicLink(atPath: path("link.pdf"), withDestinationPath: path("pasta/x.pdf"))
        try fm.createSymbolicLink(atPath: path("docs"), withDestinationPath: path("Documents"))
        try write("Documents/y.pdf")
        try assertRefused("link.pdf", "atalho")
        try assertRefused("docs/y.pdf", "pasta protegida")
        try assertRefused("pasta", "não é um arquivo")
        try assertRefused("vazio.pdf", "vazio")
        try assertRefused("inexistente.pdf", "não existe")
    }

    func testExclusionsAreRespected() throws {
        try write("fica.pdf")
        try write("dados/a.pdf")
        try assertRefused("dados/a.pdf", "exclusões", excluding: Exclusions.parse("~/dados", home: home))
    }

    /// Fazem parte de algo que quebraria ou mudaria sem elas; mas podem ser a cópia que fica.
    func testLibrariesRepositoriesAndPackagesOnlyKeep() throws {
        try write("fica.pdf")
        try write("solto.pdf")
        try write("Refs.Data/PDF/1/a.pdf")
        try write("Zotero/storage/ABCD/a.pdf")
        try write("Zotero/zotero.sqlite")
        try write("projeto/dados/a.pdf")
        try fm.createDirectory(atPath: path("projeto/.git"), withIntermediateDirectories: true)
        try write("worktree/a.pdf")
        try write("worktree/.git")
        try write("Exemplo.app/Contents/a.pdf")
        for (item, reason) in [("Refs.Data/PDF/1/a.pdf", "EndNote"), ("Zotero/storage/ABCD/a.pdf", "Zotero"),
                               ("projeto/dados/a.pdf", "git"), ("worktree/a.pdf", "git"), ("Exemplo.app/Contents/a.pdf", "pacote")] {
            try assertRefused(item, reason)
            XCTAssertEqual(try plan(["solto.pdf"], keep: item).items.count, 1, item)
        }
    }

    func testKeptCopyMustBeSafeToRelyOn() throws {
        try write("sai.pdf")
        for item in ["Library/Caches/a.pdf", ".Trash/a.pdf", "projeto/.cache/a.pdf", "../fora.pdf"] {
            try write(item)
            assertCannotKeep(item)
        }
        try fm.createSymbolicLink(atPath: path("link.pdf"), withDestinationPath: path("sai.pdf"))
        assertCannotKeep("link.pdf")
        assertCannotKeep("inexistente.pdf")
    }

    // MARK: Mudanças entre a simulação e a ação

    func testCopyChangedAfterPlanningStays() throws {
        try write("fica.pdf")
        try write("a.pdf")
        try write("b.pdf")
        let p = try plan(["a.pdf", "b.pdf"], keep: "fica.pdf")
        try write("a.pdf", 8)
        let outcome = try apply(p)
        XCTAssertEqual(outcome.failures.map(\.path), [path("a.pdf")])
        XCTAssertEqual(outcome.moved.map(\.originalPath), [path("b.pdf")])
        XCTAssertTrue(fm.fileExists(atPath: path("a.pdf")))
    }

    func testNothingMovesIfTheKeptCopyChangedOrVanished() throws {
        try write("fica.pdf")
        try write("a.pdf")
        let p = try plan(["a.pdf"], keep: "fica.pdf")
        try write("fica.pdf", 8)
        XCTAssertThrowsError(try apply(p)) { XCTAssertEqual($0 as? TrashCopyError, .keepChanged) }
        try fm.removeItem(atPath: path("fica.pdf"))
        XCTAssertThrowsError(try apply(p)) { XCTAssertEqual($0 as? TrashCopyError, .keepChanged) }
        XCTAssertTrue(fm.fileExists(atPath: path("a.pdf")))
        XCTAssertEqual(try trashCount(), 0)
    }

    /// A cópia que sai virou a única: o caminho da que fica passou a apontar para o mesmo arquivo.
    func testNothingMovesIfTheKeptCopyBecameALinkToTheOther() throws {
        try write("fica.pdf")
        try write("a.pdf")
        let p = try plan(["a.pdf"], keep: "fica.pdf")
        try fm.removeItem(atPath: path("fica.pdf"))
        try fm.linkItem(atPath: path("a.pdf"), toPath: path("fica.pdf"))
        let outcome = try apply(p)
        XCTAssertEqual(outcome.moved, [])
        XCTAssertEqual(try trashCount(), 0)
    }

    func testStopsIfTheKeptCopyVanishesHalfway() throws {
        try write("fica.pdf")
        try write("a.pdf")
        try write("b.pdf")
        let p = try plan(["a.pdf", "b.pdf"], keep: "fica.pdf")
        let outcome = try apply(p) { _ in try? self.fm.removeItem(atPath: self.path("fica.pdf")) }
        XCTAssertEqual(outcome.moved.map(\.originalPath), [path("a.pdf")])
        XCTAssertEqual(outcome.failures, [SkippedItem(path: path("b.pdf"), reason: "a cópia que ficaria mudou ou sumiu")])
        XCTAssertTrue(fm.fileExists(atPath: path("b.pdf")))
    }

    func testExclusionAddedAfterPlanningIsRespected() throws {
        try write("fica.pdf")
        try write("dados/a.pdf")
        let p = try plan(["dados/a.pdf"], keep: "fica.pdf")
        XCTAssertEqual(try apply(p, excluding: Exclusions.parse("~/dados", home: home)).moved, [])
        XCTAssertTrue(fm.fileExists(atPath: path("dados/a.pdf")))
    }

    func testNothingMovesWithoutLogOrWhenCancelled() throws {
        try write("fica.pdf")
        try write("a.pdf")
        let p = try plan(["a.pdf"], keep: "fica.pdf")
        let cancelled = ScanProgress()
        cancelled.cancel()
        XCTAssertEqual(try apply(p, progress: cancelled).failures.map(\.reason), ["interrompido"])
        try fm.removeItem(at: log.deletingLastPathComponent())
        try Data().write(to: log.deletingLastPathComponent())  // um arquivo no lugar da pasta do registro
        XCTAssertThrowsError(try apply(p))
        XCTAssertTrue(fm.fileExists(atPath: path("a.pdf")))
        XCTAssertEqual(try trashCount(), 0)
    }
}
