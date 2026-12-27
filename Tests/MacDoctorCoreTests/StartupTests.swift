import XCTest
@testable import MacDoctorCore

final class StartupTests: XCTestCase {
    private var root: URL!
    private var agents: URL { root.appendingPathComponent("agents") }

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent("macdoctor-startup-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: agents, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: root)
    }

    private func plist(_ name: String, _ content: [String: Any]) throws {
        try PropertyListSerialization.data(fromPropertyList: content, format: .xml, options: 0)
            .write(to: agents.appendingPathComponent(name + ".plist"))
    }

    private func report(running: Set<String> = []) -> StartupReport {
        Startup.run(folders: [(agents, .userAgent)], runningPrograms: running)
    }

    private func item(_ content: [String: Any], running: Set<String> = []) throws -> StartupItem {
        try plist("x", content)
        return try XCTUnwrap(report(running: running).items.first)
    }

    func testReadsProgramAndAppleSignature() throws {
        let i = try item(["Label": "a.b.c", "Program": "/bin/ls", "RunAtLoad": true], running: ["/bin/ls"])
        XCTAssertEqual(i.label, "a.b.c")
        XCTAssertEqual(i.kind, .userAgent)
        XCTAssertEqual(i.target, "/bin/ls")
        XCTAssertEqual(i.startsAutomatically, true)
        XCTAssertEqual(i.running, true)
        XCTAssertNil(i.missing)
        XCTAssertEqual(i.signature, .apple)
    }

    func testMissingProgram() throws {
        let i = try item(["Label": "x", "ProgramArguments": ["/nao/existe", "-d"]])
        XCTAssertEqual(i.missing, "/nao/existe")
        XCTAssertEqual(i.running, false)
        XCTAssertNil(i.signature)
        XCTAssertEqual(i.startsAutomatically, false)
    }

    /// `open`, `zsh`, `java`…: o que importa é o arquivo que eles recebem.
    func testLauncherUsesItsTarget() throws {
        let gone = try item(["Label": "x", "ProgramArguments": ["/usr/bin/open", "-n", "/nao/existe/A.app", "--args"]])
        XCTAssertEqual(gone.target, "/nao/existe/A.app")
        XCTAssertEqual(gone.missing, "/nao/existe/A.app")

        let script = root.appendingPathComponent("s.sh")
        try Data("#!/bin/zsh\n".utf8).write(to: script)
        let ok = try item(["Label": "x", "ProgramArguments": ["/bin/zsh", script.path]])
        XCTAssertEqual(ok.target, script.path)
        XCTAssertNil(ok.missing)
        XCTAssertNil(ok.signature, "script não tem assinatura de código")
        XCTAssertNil(ok.running, "não dá para saber pelo caminho do interpretador")
    }

    func testLauncherWithoutPathAndRelativeProgram() throws {
        let byID = try item(["Label": "x", "ProgramArguments": ["/usr/bin/open", "-b", "com.box.desktop"]])
        XCTAssertEqual(byID.target, "/usr/bin/open -b com.box.desktop")
        XCTAssertNil(byID.signature, "a assinatura do open não diz nada sobre o app")
        XCTAssertNil(byID.missing)
        XCTAssertNil(byID.running)
        let relative = try item(["Label": "x", "ProgramArguments": ["open", "/nao/existe.app"]])
        XCTAssertEqual(relative.missing, "/nao/existe.app")
    }

    func testUnsignedBinary() throws {
        // Cabeçalho Mach-O de 64 bits sem assinatura nenhuma.
        let binary = root.appendingPathComponent("bin")
        try Data([0xCF, 0xFA, 0xED, 0xFE] + [UInt8](repeating: 0, count: 200)).write(to: binary)
        XCTAssertEqual(try item(["Label": "x", "Program": binary.path]).signature, .unsigned)
    }

    func testIncompleteUnreadableAndBrokenFiles() throws {
        try plist("vazio", [:])
        try Data("isto não é um plist".utf8).write(to: agents.appendingPathComponent("ruim.plist"))
        try Data().write(to: agents.appendingPathComponent("leiame.txt"))
        try FileManager.default.createSymbolicLink(
            atPath: agents.appendingPathComponent("link.plist").path, withDestinationPath: "/nao/existe.plist")
        let report = self.report()
        XCTAssertEqual(report.items.map(\.missing), ["/nao/existe.plist"])
        XCTAssertEqual(report.unreadable.map { ($0 as NSString).lastPathComponent }, ["ruim.plist"])
        XCTAssertEqual(report.inactive.map { ($0 as NSString).lastPathComponent }, ["vazio.plist"])
    }

    func testMissingFolderIsNotAnError() {
        let report = Startup.run(folders: [(root.appendingPathComponent("nada"), .daemon)], runningPrograms: [])
        XCTAssertEqual(report.items, [])
        XCTAssertEqual(report.unreadable, [])
    }

    func testRunningProgramsIncludesThisProcess() {
        XCTAssertGreaterThan(Startup.currentPrograms().count, 1)
    }
}
