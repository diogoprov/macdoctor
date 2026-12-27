import XCTest
@testable import MacDoctorCore
@testable import MacDoctorActions

/// M3: `macdoctor trash`, sempre com pasta pessoal e Lixeira simuladas. A Lixeira de verdade
/// nunca é usada aqui.
final class TrashTests: XCTestCase {
    private let fm = FileManager.default
    private var root: URL!
    private var home: URL { root.appendingPathComponent("home") }
    private var fakeTrash: URL { root.appendingPathComponent("lixeira") }
    private var log: URL { root.appendingPathComponent("registro/actions.jsonl") }

    override func setUpWithError() throws {
        root = fm.temporaryDirectory.appendingPathComponent("macdoctor-trash-\(UUID().uuidString)")
        try fm.createDirectory(at: home, withIntermediateDirectories: true)
        try fm.createDirectory(at: fakeTrash, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? fm.removeItem(at: root)
    }

    private func write(_ path: String, bytes: Int = 5_000) throws {
        let url = home.appendingPathComponent(path)
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 7, count: bytes).write(to: url)
    }

    private func rule(_ id: String, _ path: String, _ action: SuggestedAction = .trash) -> Rule {
        Rule(id: id, title: id, path: path, risk: .regenerable, action: action, note: nil)
    }

    private func plan(
        _ id: String, _ rules: [Rule], excluding: Exclusions = .none
    ) throws -> TrashPlan {
        try Trash.plan(ruleID: id, rules: RuleSet(version: 1, rules: rules), home: home, excluding: excluding)
    }

    private func moveToFakeTrash(_ url: URL) throws -> URL {
        let target = fakeTrash.appendingPathComponent(url.lastPathComponent)
        try fm.moveItem(at: url, to: target)
        return target
    }

    /// Todos os caminhos sob a pasta pessoal, para comparar antes e depois.
    private func snapshot() -> [String] {
        (fm.enumerator(atPath: home.path)?.allObjects as? [String] ?? []).sorted()
    }

    private func names(_ plan: TrashPlan) -> [String] {
        plan.items.map { ($0.path as NSString).lastPathComponent }.sorted()
    }

    func testPlanListsContentsAndChangesNothing() throws {
        try write("Library/Caches/A/x.bin", bytes: 100_000)
        try write("Library/Caches/solto.db")
        try write("Library/Outro/y.bin")
        let before = snapshot()
        let p = try plan("caches", [rule("caches", "~/Library/Caches")])
        XCTAssertEqual(names(p), ["A", "solto.db"])
        XCTAssertEqual(p.items.first?.path.hasSuffix("/A"), true, "do maior para o menor")
        XCTAssertEqual(p.bytes, Scanner.size(of: home.appendingPathComponent("Library/Caches")).bytes)
        XCTAssertEqual(snapshot(), before)
    }

    func testApplyMovesOnlyTheTargetAndLogsEachItem() throws {
        try write("Library/Caches/A/x.bin")
        try write("Library/Caches/B/y.bin")
        try write("Library/Outro/z.bin")
        try write("Documents/tese.docx")
        let p = try plan("caches", [rule("caches", "~/Library/Caches")])
        let outcome = try Trash.apply(p, home: home, log: log, moveToTrash: moveToFakeTrash)

        XCTAssertEqual(outcome.failures, [])
        XCTAssertEqual(outcome.moved.count, 2)
        XCTAssertEqual(snapshot(), ["Documents", "Documents/tese.docx", "Library", "Library/Caches",
                                    "Library/Outro", "Library/Outro/z.bin"], "a pasta da regra fica, vazia")
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: fakeTrash.path).sorted(), ["A", "B"])

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let lines = try String(contentsOf: log, encoding: .utf8).split(separator: "\n")
        let records = try lines.map { try decoder.decode(TrashRecord.self, from: Data($0.utf8)) }
        XCTAssertEqual(records.map(\.originalPath), outcome.moved.map(\.originalPath))
        XCTAssertTrue(records.allSatisfy { $0.ruleID == "caches" && $0.bytes > 0 })
        XCTAssertTrue(records.allSatisfy { fm.fileExists(atPath: $0.trashedPath) })
    }

    func testLogIsAppended() throws {
        for name in ["A", "B"] {
            try write("Library/Caches/\(name)/x.bin")
            let p = try plan("caches", [rule("caches", "~/Library/Caches")])
            _ = try Trash.apply(p, home: home, log: log, moveToTrash: moveToFakeTrash)
        }
        XCTAssertEqual(try String(contentsOf: log, encoding: .utf8).split(separator: "\n").count, 2)
    }

    func testNothingMovesIfTheLogCannotBeWritten() throws {
        try write("Library/Caches/A/x.bin")
        try Data().write(to: root.appendingPathComponent("registro"))   // arquivo no lugar da pasta
        let p = try plan("caches", [rule("caches", "~/Library/Caches")])
        let before = snapshot()
        XCTAssertThrowsError(try Trash.apply(p, home: home, log: log, moveToTrash: moveToFakeTrash))
        XCTAssertEqual(snapshot(), before)
    }

    func testOneFailureDoesNotStopTheOthers() throws {
        try write("Library/Caches/A/x.bin")
        try write("Library/Caches/B/x.bin")
        let p = try plan("caches", [rule("caches", "~/Library/Caches")])
        let outcome = try Trash.apply(p, home: home, log: log) { url in
            if url.lastPathComponent == "A" { throw CocoaError(.fileWriteNoPermission) }
            return try self.moveToFakeTrash(url)
        }
        XCTAssertEqual(outcome.moved.count, 1)
        XCTAssertEqual(outcome.failures.map { ($0.path as NSString).lastPathComponent }, ["A"])
        XCTAssertEqual(try String(contentsOf: log, encoding: .utf8).split(separator: "\n").count, 1)
    }

    func testOnlyRulesWithTrashActionAreAccepted() throws {
        try write("cache/x.bin")
        for action in [SuggestedAction.inspect, .archive] {
            let r = rule("r", "~/cache", action)
            XCTAssertThrowsError(try plan("r", [r])) { XCTAssertEqual($0 as? TrashError, .notTrashable(r)) }
        }
        XCTAssertThrowsError(try plan("nada", [])) { XCTAssertEqual($0 as? TrashError, .unknownRule("nada")) }
        XCTAssertThrowsError(try plan("r", [rule("r", "~/ausente")])) {
            XCTAssertEqual($0 as? TrashError, .missingFolder)
        }
    }

    /// `RuleSet(version:rules:)` não valida: simula um arquivo externo que escapou da validação.
    func testUnsafePathsAreRefused() throws {
        try write("Documents/tese.docx")
        for (path, reason) in [("~/Documents", Safety.Violation.protectedPath),
                               ("~/documents", .protectedPath),
                               ("~/Library/../Documents", .protectedPath),
                               ("~", .outsideHome), ("/etc", .outsideHome)] {
            XCTAssertThrowsError(try plan("r", [rule("r", path)]), path) {
                XCTAssertEqual($0 as? TrashError, .unsafePath(reason), path)
            }
        }
    }

    func testProtectedFoldersInsideTheTargetAreSkipped() throws {
        try write("Library/Keychains/login.db")
        try write("Library/Mail/m.db")
        try write("Library/Lixo/x.bin")
        let p = try plan("lib", [rule("lib", "~/Library")])
        XCTAssertEqual(names(p), ["Lixo"])
        XCTAssertEqual(p.skipped.count, 2)
    }

    func testSubfolderWithItsOwnNonTrashRuleIsSkipped() throws {
        try write("Caches/pip/x.bin")
        try write("Caches/brew/x.bin")
        try write("Caches/fundo/uv/x.bin")
        try write("Caches/A/x.bin")
        let p = try plan("caches", [
            rule("caches", "~/Caches"), rule("pip", "~/Caches/pip", .inspect),
            rule("uv", "~/Caches/fundo/uv", .inspect), rule("brew", "~/Caches/brew", .trash),
        ])
        XCTAssertEqual(names(p), ["A", "brew"])
        XCTAssertEqual(p.skipped.map { ($0.path as NSString).lastPathComponent }.sorted(), ["fundo", "pip"])
    }

    /// Com as regras do pacote: as bibliotecas dos projetos em R são links para o cache do renv.
    func testBundledUserCachesLeavesRenvAndPipAlone() throws {
        try write("Library/Caches/org.R-project.R/R/renv/cache/x.bin")
        try write("Library/Caches/pip/x.bin")
        try write("Library/Caches/A/x.bin")
        let p = try Trash.plan(ruleID: "user-caches", rules: try RuleSet.bundled(home: home), home: home)
        XCTAssertEqual(names(p), ["A"])
        XCTAssertEqual(p.skipped.count, 2)
    }

    /// Um arquivo externo não pode trocar a orientação das regras do pacote.
    func testExternalRuleCannotTrashWhatBundledRulesForbid() throws {
        try write(".cache/uv/archive/x.bin")
        for path in ["~/.cache/uv", "~/.cache/uv/archive"] {
            XCTAssertThrowsError(try plan("r", [rule("r", path)]), path) {
                XCTAssertEqual($0 as? TrashError, .guardedByRule("uv-cache"), path)
            }
        }
        let p = try plan("r", [rule("r", "~/.cache")])
        XCTAssertEqual(p.items, [], "a pasta de cima também não leva o uv junto")
    }

    func testExclusionsAreRespected() throws {
        try write("Caches/A/dados/x.bin")
        try write("Caches/B/x.bin")
        try write("Caches/C/x.bin")
        let some = Exclusions.parse("~/Caches/A/dados\n~/Caches/B", home: home)
        XCTAssertEqual(names(try plan("c", [rule("c", "~/Caches")], excluding: some)), ["C"])
        let all = Exclusions.parse("~/Caches", home: home)
        XCTAssertThrowsError(try plan("c", [rule("c", "~/Caches")], excluding: all)) {
            XCTAssertEqual($0 as? TrashError, .excluded)
        }
    }

    func testSymlinksAndUnreadableItemsAreSkipped() throws {
        try write("Documents/tese.docx")
        try write("Caches/A/x.bin")
        try write("Caches/trancada/x.bin")
        try fm.createSymbolicLink(at: home.appendingPathComponent("Caches/atalho"),
                                  withDestinationURL: home.appendingPathComponent("Documents"))
        let locked = home.appendingPathComponent("Caches/trancada").path
        try fm.setAttributes([.posixPermissions: 0], ofItemAtPath: locked)
        defer { try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked) }
        let p = try plan("c", [rule("c", "~/Caches")])
        XCTAssertEqual(names(p), ["A"])
        XCTAssertEqual(p.skipped.count, 2)
    }

    /// Entre a simulação e a confirmação, o item vira um atalho para uma pasta protegida.
    func testItemReplacedBySymlinkAfterPlanningIsNotMoved() throws {
        try write("Documents/tese.docx")
        try write("Caches/A/x.bin")
        let p = try plan("c", [rule("c", "~/Caches")])
        let item = home.appendingPathComponent("Caches/A")
        try fm.removeItem(at: item)
        try fm.createSymbolicLink(at: item, withDestinationURL: home.appendingPathComponent("Documents"))
        let outcome = try Trash.apply(p, home: home, log: log, moveToTrash: moveToFakeTrash)
        XCTAssertEqual(outcome.moved, [])
        XCTAssertEqual(outcome.failures.count, 1)
        XCTAssertTrue(fm.fileExists(atPath: home.appendingPathComponent("Documents/tese.docx").path))
    }
}
