import XCTest
@testable import MacDoctorCore
@testable import MacDoctorActions

/// M4: arquivar e restaurar, com pasta pessoal, NAS e Lixeira simulados por pastas locais.
final class ArchiveTests: XCTestCase {
    private let fm = FileManager.default
    private var root: URL!
    private var home: URL { root.appendingPathComponent("home") }
    private var nas: URL { root.appendingPathComponent("nas") }
    private var fakeTrash: URL { root.appendingPathComponent("lixeira") }
    private var manifest: URL { root.appendingPathComponent("registro/archive.jsonl") }

    override func setUpWithError() throws {
        root = fm.temporaryDirectory.appendingPathComponent("macdoctor-arch-\(UUID().uuidString)")
        for dir in [home, nas, fakeTrash] { try fm.createDirectory(at: dir, withIntermediateDirectories: true) }
    }

    override func tearDownWithError() throws {
        try? fm.removeItem(at: root)
    }

    @discardableResult
    private func write(_ path: String, _ text: String = "conteúdo") throws -> URL {
        let url = home.appendingPathComponent(path)
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
        return url
    }

    private func plan(_ paths: [String], excluding: Exclusions = .none) throws -> ArchivePlan {
        try Archive.plan(paths: paths.map { home.appendingPathComponent($0).path }, destination: nas,
                         home: home, excluding: excluding, requireOtherVolume: false)
    }

    private func moveToFakeTrash(_ url: URL) throws -> URL {
        let target = fakeTrash.appendingPathComponent(url.lastPathComponent)
        try fm.moveItem(at: url, to: target)
        return target
    }

    private func apply(
        _ p: ArchivePlan, progress: ScanProgress? = nil,
        copy: (URL, URL, ScanProgress?) throws -> Void = Archive.systemCopy
    ) throws -> ArchiveOutcome {
        try Archive.apply(p, home: home, manifest: manifest, progress: progress,
                          copy: copy, moveToTrash: moveToFakeTrash)
    }

    private func files(_ dir: URL) -> [String] {
        (fm.enumerator(atPath: dir.path)?.allObjects as? [String] ?? [])
            .filter { p in var d: ObjCBool = false
                return fm.fileExists(atPath: dir.appendingPathComponent(p).path, isDirectory: &d) && !d.boolValue }
            .sorted()
    }

    // MARK: Plano

    func testPlanChangesNothing() throws {
        try write("Movies/aula.mov")
        let p = try plan(["Movies/aula.mov"])
        XCTAssertEqual(p.items.map(\.bytes), [Int64("conteúdo".utf8.count)])
        XCTAssertEqual(p.items.first?.destination.hasSuffix("/nas/Movies/aula.mov"), true)
        XCTAssertEqual(files(nas), [])
        XCTAssertEqual(files(home), ["Movies/aula.mov"])
    }

    /// Mandar para a Lixeira algo que sincroniza com o iCloud o tira dos outros aparelhos.
    func testPlanMarksItemsInICloud() throws {
        try write("Documents/a")
        try write("Movies/b")
        let p = try Archive.plan(
            paths: ["Documents/a", "Movies/b"].map { home.appendingPathComponent($0).path },
            destination: nas, home: home, requireOtherVolume: false,
            isInICloud: { $0.path.contains("/Documents/") })
        XCTAssertEqual(p.items.map(\.inICloud), [true, false])
        XCTAssertEqual(try plan(["Movies/b"]).items.map(\.inICloud), [false])
    }

    func testRefusedSources() throws {
        for path in ["Library/Mail/m", ".ssh/id", "Documents/ok/a", "Documents/excl/b"] { try write(path) }
        try fm.createSymbolicLink(at: home.appendingPathComponent("Documents/atalho"),
                                  withDestinationURL: home.appendingPathComponent("Documents/ok/a"))
        let exclusions = Exclusions.parse("~/Documents/excl", home: home)
        let refused = ["Library/Mail/m", "library/Mail/m", ".ssh/id", "Documents", "documents", "",
                       "Documents/atalho", "Documents/excl/b", "Documents/nao-existe", "../nas"]
        for path in refused {
            let p = try plan([path], excluding: exclusions)
            XCTAssertEqual(p.items.count, 0, path)
            XCTAssertEqual(p.refused.count, 1, path)
        }
        XCTAssertEqual(try plan(["Documents/ok/a"], excluding: exclusions).items.count, 1)
    }

    func testItemInsideAnotherItemIsRefused() throws {
        try write("Documents/p/a")
        let p = try plan(["Documents/p/a", "Documents/p", "Documents/p"])
        XCTAssertEqual(p.items.map { ($0.path as NSString).lastPathComponent }, ["p"])
        XCTAssertEqual(p.refused.count, 2)
    }

    func testFileInsidePackageIsRefusedButPackageIsAccepted() throws {
        try write("Documents/Velho.app/Contents/a.bin")
        XCTAssertEqual(try plan(["Documents/Velho.app/Contents/a.bin"]).refused.count, 1)
        XCTAssertEqual(try plan(["Documents/Velho.app"]).items.count, 1)
    }

    func testUnreadablePartIsRefused() throws {
        try write("Documents/p/a")
        try write("Documents/p/trancada/b")
        let locked = home.appendingPathComponent("Documents/p/trancada").path
        try fm.setAttributes([.posixPermissions: 0], ofItemAtPath: locked)
        defer { try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked) }
        XCTAssertEqual(try plan(["Documents/p"]).refused.count, 1)
    }

    func testWarnsAboutFilesThatWorkTogether() throws {
        for name in ["mapa.shp", "mapa.dbf", "mapa.shx", "outro.dbf", "Refs.enl", "Refs.Data/sdb/x"] {
            try write("Documents/" + name)
        }
        XCTAssertEqual(try plan(["Documents/mapa.shp"]).items.first?.companions, ["mapa.dbf", "mapa.shx"])
        XCTAssertEqual(try plan(["Documents/Refs.enl"]).items.first?.companions, ["Refs.Data"])
        XCTAssertEqual(try plan(["Documents/Refs.Data/sdb/x"]).items.first?.companions, ["Refs.enl"])
        let all = try plan(["mapa.shp", "mapa.dbf", "mapa.shx", "Refs.enl", "Refs.Data"].map { "Documents/" + $0 })
        XCTAssertEqual(all.items.flatMap(\.companions), [], "sem aviso quando vão juntos")
    }

    func testDestinationProblems() throws {
        try write("Documents/a")
        let a = home.appendingPathComponent("Documents/a").path
        XCTAssertThrowsError(try Archive.plan(paths: [a], destination: root.appendingPathComponent("desmontado"), home: home)) {
            XCTAssertEqual($0 as? ArchiveError, .destinationMissing)
        }
        XCTAssertThrowsError(try Archive.plan(paths: [a], destination: nas, home: home)) {
            XCTAssertEqual($0 as? ArchiveError, .sameVolume)
        }
        XCTAssertThrowsError(try Archive.checkSpace(needed: 100, available: 99)) {
            XCTAssertEqual($0 as? ArchiveError, .notEnoughSpace(needed: 100, available: 99))
        }
        XCTAssertNoThrow(try Archive.checkSpace(needed: 100, available: 100))
    }

    // MARK: Mover

    func testArchiveCopiesVerifiesAndTrashesOriginal() throws {
        try write("Documents/proj/dados/ação.csv", "abc")
        try write("Documents/proj/vazio", "")
        try write("Documents/fica.txt")
        try fm.createDirectory(at: home.appendingPathComponent("Documents/proj/pasta-vazia"), withIntermediateDirectories: true)
        try fm.createSymbolicLink(atPath: home.appendingPathComponent("Documents/proj/link").path, withDestinationPath: "vazio")
        let outcome = try apply(try plan(["Documents/proj"]))
        XCTAssertEqual(outcome.failures, [])
        XCTAssertEqual(files(home), ["Documents/fica.txt"])
        XCTAssertEqual(files(nas).filter { !$0.hasSuffix(".jsonl") },
                       ["Documents/proj/dados/ação.csv", "Documents/proj/link", "Documents/proj/vazio"])
        XCTAssertTrue(fm.fileExists(atPath: fakeTrash.appendingPathComponent("proj").path))

        let record = try XCTUnwrap(try Archive.records(manifest).first)
        XCTAssertEqual(record.files.first { $0.path == "dados/ação.csv" }?.sha256,
                       "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad", "SHA-256 de \"abc\"")
        XCTAssertEqual(try Archive.records(nas.appendingPathComponent(Archive.remoteManifestName)), [record],
                       "o manifesto também fica no destino")
    }

    func testInterruptedOrCorruptedCopyKeepsTheOriginal() throws {
        try write("Documents/a", "original")
        struct Falha: Error {}
        let bad: [(String, (URL, URL, ScanProgress?) throws -> Void)] = [
            ("falha no meio", { _, to, _ in try Data("orig".utf8).write(to: to); throw Falha() }),
            ("cópia truncada", { _, to, _ in try Data("orig".utf8).write(to: to) }),
            ("cópia corrompida", { _, to, _ in try Data("0riginal".utf8).write(to: to) }),
            ("cópia que não copiou", { _, _, _ in }),
        ]
        for (name, copy) in bad {
            let outcome = try apply(try plan(["Documents/a"]), copy: copy)
            XCTAssertEqual(outcome.archived, [], name)
            XCTAssertEqual(outcome.failures.count, 1, name)
            XCTAssertEqual(try String(contentsOf: home.appendingPathComponent("Documents/a"), encoding: .utf8), "original", name)
            XCTAssertEqual(files(nas).filter { !$0.hasSuffix(".jsonl") }, [], "\(name): sobra no destino")
            XCTAssertEqual(try Archive.records(manifest), [], name)
        }
    }

    func testSourceChangedDuringCopyIsNotTrashed() throws {
        let source = try write("Documents/a", "antes")
        let outcome = try apply(try plan(["Documents/a"])) { from, to, progress in
            try Archive.systemCopy(from, to, progress)
            try Data("depois".utf8).write(to: source)
        }
        XCTAssertEqual(outcome.failures.count, 1)
        XCTAssertEqual(try String(contentsOf: source, encoding: .utf8), "depois")
        XCTAssertEqual(files(nas).filter { !$0.hasSuffix(".jsonl") }, [])
    }

    func testExistingDestinationIsNeverOverwritten() throws {
        try write("Documents/a", "novo")
        let p = try plan(["Documents/a"])
        let existing = nas.appendingPathComponent("Documents/a")
        try fm.createDirectory(at: existing.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("antigo".utf8).write(to: existing)
        XCTAssertEqual(try plan(["Documents/a"]).refused.count, 1)
        XCTAssertEqual(try apply(p).failures.count, 1, "apareceu depois da simulação")
        XCTAssertEqual(try String(contentsOf: existing, encoding: .utf8), "antigo")
        XCTAssertEqual(files(home), ["Documents/a"])
    }

    func testCancelKeepsOriginals() throws {
        try write("Documents/a")
        try write("Documents/b")
        let progress = ScanProgress()
        let outcome = try apply(try plan(["Documents/a", "Documents/b"]), progress: progress) { from, to, p in
            try Archive.systemCopy(from, to, p)
            progress.cancel()
        }
        XCTAssertEqual(outcome.archived, [])
        XCTAssertEqual(files(home), ["Documents/a", "Documents/b"])
        XCTAssertEqual(files(nas).filter { !$0.hasSuffix(".jsonl") }, [])
    }

    func testNothingHappensIfManifestCannotBeWritten() throws {
        try write("Documents/a")
        try Data().write(to: root.appendingPathComponent("registro"))
        XCTAssertThrowsError(try apply(try plan(["Documents/a"])))
        XCTAssertEqual(files(home), ["Documents/a"])
        XCTAssertEqual(files(nas), [])
    }

    // MARK: Restaurar

    private func archiveOne() throws -> ArchiveRecord {
        try write("Documents/p/a", "um")
        try write("Documents/p/sub/b", "dois")
        return try XCTUnwrap(try apply(try plan(["Documents/p"])).archived.first)
    }

    func testRestoreBringsBackIdenticalFilesAndKeepsTheArchive() throws {
        let record = try archiveOne()
        XCTAssertEqual(files(home), [])
        try Archive.restore(record, home: home)
        XCTAssertEqual(files(home), ["Documents/p/a", "Documents/p/sub/b"])
        XCTAssertEqual(try Archive.fingerprint(home.appendingPathComponent("Documents/p")), record.files)
        XCTAssertEqual(try Archive.fingerprint(nas.appendingPathComponent("Documents/p")), record.files)
    }

    func testRestoreRefusesAlteredArchive() throws {
        let record = try archiveOne()
        try Data("tres".utf8).write(to: nas.appendingPathComponent("Documents/p/sub/b"))
        XCTAssertThrowsError(try Archive.restore(record, home: home)) {
            XCTAssertEqual($0 as? ArchiveError, .archiveChanged(["sub/b"]))
        }
        XCTAssertEqual(files(home), [])
    }

    func testRestoreNeverOverwritesNorLeavesHome() throws {
        let record = try archiveOne()
        try write("Documents/p/novo")
        XCTAssertThrowsError(try Archive.restore(record, home: home)) {
            XCTAssertEqual($0 as? ArchiveError, .originalPathTaken)
        }
        XCTAssertEqual(files(home), ["Documents/p/novo"])
        for path in ["/tmp/x", home.path + "/Library/LaunchAgents/x", home.path + "/.ssh/authorized_keys"] {
            var forged = record
            forged.originalPath = path
            XCTAssertThrowsError(try Archive.restore(forged, home: home), path) {
                XCTAssertEqual($0 as? ArchiveError, .unsafeOriginalPath)
            }
        }
    }

    func testLookupUsesTheLatestRecord() throws {
        _ = try archiveOne()
        try fm.moveItem(at: nas.appendingPathComponent("Documents/p"), to: nas.appendingPathComponent("antigo"))
        try fm.removeItem(at: fakeTrash.appendingPathComponent("p"))
        let second = try archiveOne()
        let records = try Archive.records(manifest)
        XCTAssertEqual(records.count, 2)
        XCTAssertEqual(Archive.lookup(second.originalPath, in: records), second)
        XCTAssertEqual(Archive.lookup(records[0].id, in: records), records[0])
        XCTAssertNil(Archive.lookup("nada", in: records))
    }
}
