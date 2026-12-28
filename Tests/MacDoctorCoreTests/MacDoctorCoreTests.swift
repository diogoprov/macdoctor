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
        for sub in ["~/Documents", "~/documents", "~/DOCUMENTS/tese", "~/Documents/tese", "~/Desktop", "~/Library/Keychains"] {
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
        let json = #"{"version":1,"rules":[{"id":"x","title":"x","path":"~/Documents","risk":"review","action":"trash","note":null}]}"#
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

final class SystemTests: XCTestCase {
    /// Recorte real de `diskutil apfs list -plist` (2026-12-20), com dois containers.
    let apfsList = """
    <?xml version="1.0" encoding="UTF-8"?>
    <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
    <plist version="1.0"><dict><key>Containers</key><array>
      <dict><key>ContainerReference</key><string>disk1</string>
        <key>CapacityCeiling</key><integer>5368664064</integer>
        <key>CapacityFree</key><integer>3972026368</integer>
        <key>Volumes</key><array>
          <dict><key>Name</key><string>Recovery</string><key>Roles</key><array><string>Recovery</string></array>
            <key>CapacityInUse</key><integer>1375182848</integer></dict>
        </array></dict>
      <dict><key>ContainerReference</key><string>disk3</string>
        <key>CapacityCeiling</key><integer>994610155520</integer>
        <key>CapacityFree</key><integer>157022253056</integer>
        <key>Volumes</key><array>
          <dict><key>Name</key><string>Macintosh HD</string><key>Roles</key><array><string>System</string></array>
            <key>CapacityInUse</key><integer>13760905216</integer></dict>
          <dict><key>Name</key><string>Data</string><key>Roles</key><array><string>Data</string></array>
            <key>CapacityInUse</key><integer>808153989120</integer></dict>
          <dict><key>Name</key><string>VM</string><key>Roles</key><array><string>VM</string></array>
            <key>CapacityInUse</key><integer>3221291008</integer></dict>
        </array></dict>
    </array></dict></plist>
    """

    func testParsesTheRequestedAPFSContainer() throws {
        let container = try XCTUnwrap(SystemDiagnosis.parseAPFSContainer(Data(apfsList.utf8), reference: "disk3"))
        XCTAssertEqual(container.capacityBytes, 994_610_155_520)
        XCTAssertEqual(container.freeBytes, 157_022_253_056)
        XCTAssertEqual(container.volumes.map(\.name), ["Macintosh HD", "Data", "VM"])
        XCTAssertEqual(container.volumes.first { $0.roles == ["Data"] }?.bytesInUse, 808_153_989_120)
        XCTAssertNil(SystemDiagnosis.parseAPFSContainer(Data(apfsList.utf8), reference: "disk9"))
    }

    /// Roadmap 4b: áreas de sistema são só diagnóstico. Nenhuma passa pela validação de
    /// regras/ações, então nenhuma pode virar `Rule` nem ação de limpeza.
    func testEveryAreaIsRejectedBySafetyValidate() {
        let home = FileManager.default.homeDirectoryForCurrentUser
        XCTAssertFalse(SystemDiagnosis.areas.isEmpty)
        for area in SystemDiagnosis.areas {
            XCTAssertThrowsError(try Safety.validate(path: area.path, home: home), area.id)
        }
        XCTAssertThrowsError(try Safety.validate(path: "/Library", home: home))
    }

    /// `SystemArea` não tem risco nem ação: não há como transformá-la em regra de limpeza.
    func testSystemAreaHasNoRiskOrAction() {
        let area = SystemDiagnosis.areas[0]
        let labels = Mirror(reflecting: area).children.compactMap(\.label)
        XCTAssertFalse(labels.contains("risk"))
        XCTAssertFalse(labels.contains("action"))
    }

    func testAreasHaveUniqueIDsAndSources() {
        let ids = SystemDiagnosis.areas.map(\.id)
        XCTAssertEqual(Set(ids).count, ids.count)
        XCTAssertTrue(SystemDiagnosis.areas.allSatisfy { !$0.source.isEmpty })
    }
}

extension ScannerTests {
    /// Arquivo com um link só não precisa entrar no conjunto de hardlinks (economia de memória),
    /// e o hardlink continua contando uma vez.
    func testSingleLinkFilesAreNotTracked() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("macdoctor-linkcount-\(UUID().uuidString)")
        let fm = FileManager.default
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }
        try Data(repeating: 1, count: 10_000).write(to: dir.appendingPathComponent("solo.bin"))
        try Data(repeating: 1, count: 10_000).write(to: dir.appendingPathComponent("par.bin"))
        try fm.linkItem(at: dir.appendingPathComponent("par.bin"), to: dir.appendingPathComponent("par-link.bin"))

        let seen = LinkSet()
        let result = Scanner.size(of: dir, seen: seen)
        XCTAssertEqual(result.fileCount, 2)
        XCTAssertEqual(seen.count, 1, "só o arquivo com hardlink é guardado")
    }
}

extension SystemTests {
    /// Critério do 4b: volumes + "fora dos volumes" fecham com o uso do container.
    func testContainerUsageCloses() throws {
        let c = try XCTUnwrap(SystemDiagnosis.parseAPFSContainer(Data(apfsList.utf8), reference: "disk3"))
        XCTAssertEqual(c.volumes.reduce(0) { $0 + $1.bytesInUse } + c.outsideVolumesBytes,
                       c.capacityBytes - c.freeBytes)
    }
}

/// M1: varredura concorrente, com progresso e cancelamento.
final class ConcurrentScanTests: XCTestCase {
    private var dir: URL!

    // 30 pastas em três níveis, cada uma com arquivos de tamanhos diferentes, uma pasta
    // vazia, um symlink e um hardlink entre pastas distantes (o caso em que dois
    // trabalhadores podem ver o mesmo arquivo ao mesmo tempo).
    override func setUpWithError() throws {
        let fm = FileManager.default
        dir = fm.temporaryDirectory.appendingPathComponent("macdoctor-conc-\(UUID().uuidString)")
        for a in 0..<3 {
            for b in 0..<10 {
                let sub = dir.appendingPathComponent("a\(a)/b\(b)")
                try fm.createDirectory(at: sub, withIntermediateDirectories: true)
                for f in 0..<5 {
                    try Data(repeating: 1, count: 1_000 * (a + 1) * (b + 1) + f)
                        .write(to: sub.appendingPathComponent("f\(f).bin"))
                }
            }
        }
        try fm.createDirectory(at: dir.appendingPathComponent("vazia"), withIntermediateDirectories: true)
        try fm.createSymbolicLink(at: dir.appendingPathComponent("link"),
                                  withDestinationURL: dir.appendingPathComponent("a0"))
        try fm.linkItem(at: dir.appendingPathComponent("a0/b0/f0.bin"),
                        to: dir.appendingPathComponent("a2/b9/hardlink.bin"))
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: dir)
    }

    /// Critério do roadmap: a versão concorrente dá o mesmo total que a sequencial.
    func testConcurrentMatchesSequential() {
        let sequential = Scanner.size(of: dir, workers: 1)
        XCTAssertEqual(sequential.fileCount, 150, "hardlink conta uma vez, symlink não conta")
        for _ in 0..<5 {
            XCTAssertEqual(Scanner.size(of: dir, workers: 8), sequential)
        }
    }

    func testConcurrentTreeMatchesSequentialTree() {
        for depth in 0...3 {
            let sequential = Tree.build(at: dir, depth: depth, workers: 1)
            let concurrent = Tree.build(at: dir, depth: depth, workers: 8)
            XCTAssertEqual(concurrent.bytes, sequential.bytes, "depth \(depth)")
            XCTAssertEqual(concurrent.fileCount, sequential.fileCount, "depth \(depth)")
            XCTAssertEqual(concurrent.bytes, Scanner.size(of: dir, workers: 1).bytes, "depth \(depth)")
        }
    }

    func testProgressMatchesResult() {
        let progress = ScanProgress()
        let result = Scanner.size(of: dir, workers: 8, progress: progress)
        XCTAssertEqual(progress.bytes, result.bytes)
        XCTAssertEqual(progress.fileCount, result.fileCount)
        XCTAssertFalse(progress.isCancelled)
    }

    /// Cancelada antes de começar, a varredura para sem ler nada.
    func testCancelledScanStops() {
        let progress = ScanProgress()
        progress.cancel()
        let result = Scanner.size(of: dir, workers: 8, progress: progress)
        XCTAssertEqual(result.fileCount, 0)
        XCTAssertEqual(result.bytes, 0)
    }

    /// Cancelada no meio, devolve um resultado parcial (menor que o total), sem travar.
    func testCancelMidwayReturnsPartialResult() {
        let full = Scanner.size(of: dir, workers: 1)
        let progress = ScanProgress()
        progress.onDirectory = { [weak progress] in
            if (progress?.fileCount ?? 0) >= 10 { progress?.cancel() }
        }
        let partial = Scanner.size(of: dir, workers: 1, progress: progress)
        XCTAssertGreaterThanOrEqual(partial.fileCount, 10)
        XCTAssertLessThan(partial.fileCount, full.fileCount)
    }
}

/// M1: discos externos e de rede.
final class VolumeTests: XCTestCase {
    private var dir: URL!
    private var image: URL!
    private var mountPoint: URL!

    private func hdiutil(_ args: [String]) throws -> Int32 {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
        p.arguments = args
        try p.run()
        p.waitUntilExit()
        return p.terminationStatus
    }

    // dir/
    //   outer.bin   20_000 bytes
    //   mnt/        outro volume (imagem de disco montada), com inner.bin de 300_000 bytes
    override func setUpWithError() throws {
        let fm = FileManager.default
        dir = fm.temporaryDirectory.appendingPathComponent("macdoctor-vol-\(UUID().uuidString)")
        mountPoint = dir.appendingPathComponent("mnt")
        try fm.createDirectory(at: mountPoint, withIntermediateDirectories: true)
        try Data(repeating: 1, count: 20_000).write(to: dir.appendingPathComponent("outer.bin"))
        image = fm.temporaryDirectory.appendingPathComponent("macdoctor-vol-\(UUID().uuidString).dmg")
        guard try hdiutil(["create", "-quiet", "-size", "5m", "-fs", "HFS+", "-volname", "mdtest", image.path]) == 0,
              try hdiutil(["attach", "-quiet", "-nobrowse", "-mountpoint", mountPoint.path, image.path]) == 0
        else { throw XCTSkip("hdiutil não conseguiu montar a imagem de teste") }
        try Data(repeating: 1, count: 300_000).write(to: mountPoint.appendingPathComponent("inner.bin"))
    }

    override func tearDownWithError() throws {
        _ = try? hdiutil(["detach", "-quiet", "-force", mountPoint.path])
        try? FileManager.default.removeItem(at: dir)
        try? FileManager.default.removeItem(at: image)
    }

    /// Critério do roadmap: não entra em outro volume montado dentro da pasta (como `du -skx`).
    func testScanDoesNotCrossIntoAnotherVolume() {
        let outer = Scanner.size(of: dir)
        XCTAssertEqual(outer.fileCount, 1)
        XCTAssertLessThan(outer.bytes, 300_000)
        XCTAssertEqual(Scanner.size(of: dir, workers: 1), outer)
        // Medido diretamente, o volume montado é contado normalmente.
        let inner = Scanner.size(of: mountPoint)
        XCTAssertEqual(inner.fileCount, 1)
        XCTAssertGreaterThanOrEqual(inner.bytes, 300_000)
    }

    func testTreeDoesNotCrossIntoAnotherVolume() {
        for depth in 0...2 {
            let root = Tree.build(at: dir, depth: depth)
            XCTAssertEqual(root.fileCount, 1, "depth \(depth)")
            XCTAssertFalse(root.children.contains { $0.name == "mnt" }, "depth \(depth)")
        }
    }

    func testVolumeInfoOfMountedImage() throws {
        let info = try XCTUnwrap(Volumes.info(for: mountPoint))
        XCTAssertEqual(info.name, "mdtest")
        // realpath: /var é link para /private/var, e o volume aparece pelo caminho real.
        let real = try XCTUnwrap(realpath(mountPoint.path, nil))
        defer { free(real) }
        XCTAssertEqual(info.path, String(cString: real))
        XCTAssertGreaterThan(info.totalBytes, 0)
        XCTAssertEqual(info.usedBytes, info.totalBytes - info.availableBytes)
        // A pasta em volta da imagem está noutro volume.
        XCTAssertNotEqual(Volumes.info(for: dir)?.path, info.path)
    }
}

final class VolumeListTests: XCTestCase {
    func testListIncludesStartupVolume() throws {
        let root = try XCTUnwrap(Volumes.list().first { $0.path == "/" })
        XCTAssertEqual(root.kind, .internal)
        XCTAssertGreaterThan(root.totalBytes, 0)
        XCTAssertLessThanOrEqual(root.availableBytes, root.totalBytes)
    }

    func testKindClassification() {
        XCTAssertEqual(Volumes.kind(isLocal: false, isInternal: nil), .network)
        XCTAssertEqual(Volumes.kind(isLocal: false, isInternal: true), .network)
        XCTAssertEqual(Volumes.kind(isLocal: true, isInternal: true), .internal)
        XCTAssertEqual(Volumes.kind(isLocal: true, isInternal: false), .external)
        XCTAssertEqual(Volumes.kind(isLocal: true, isInternal: nil), .external)
    }
}

/// M1: lista de exclusões do usuário.
final class ExclusionTests: XCTestCase {
    private var dir: URL!

    // dir/
    //   keep/k.bin          10_000
    //   skip/s.bin         200_000
    //   skip/deep/d.bin     50_000
    //   a/skip2/x.bin       70_000   (exclusão mais funda)
    //   a/y.bin              5_000
    override func setUpWithError() throws {
        let fm = FileManager.default
        // realpath: os caminhos da lista são comparados já resolvidos (/var → /private/var).
        let tmp = fm.temporaryDirectory.appendingPathComponent("macdoctor-excl-\(UUID().uuidString)")
        try fm.createDirectory(at: tmp, withIntermediateDirectories: true)
        let real = try XCTUnwrap(realpath(tmp.path, nil))
        dir = URL(fileURLWithPath: String(cString: real))
        free(real)
        for sub in ["keep", "skip/deep", "a/skip2"] {
            try fm.createDirectory(at: dir.appendingPathComponent(sub), withIntermediateDirectories: true)
        }
        try Data(repeating: 1, count: 10_000).write(to: dir.appendingPathComponent("keep/k.bin"))
        try Data(repeating: 1, count: 200_000).write(to: dir.appendingPathComponent("skip/s.bin"))
        try Data(repeating: 1, count: 50_000).write(to: dir.appendingPathComponent("skip/deep/d.bin"))
        try Data(repeating: 1, count: 70_000).write(to: dir.appendingPathComponent("a/skip2/x.bin"))
        try Data(repeating: 1, count: 5_000).write(to: dir.appendingPathComponent("a/y.bin"))
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: dir)
    }

    private var excluded: Exclusions {
        Exclusions(paths: [dir.appendingPathComponent("skip").path, dir.appendingPathComponent("a/skip2").path])
    }

    func testParsesCommentsTildeAndBadLines() throws {
        let home = dir!
        let text = """
        # pastas que o macdoctor não mede

        ~/keep
          \(dir.path)/skip/   
        relativo/caminho
        \(dir.path)/nao-existe
        """
        let ex = Exclusions.parse(text, home: home)
        XCTAssertEqual(ex.paths, [dir.appendingPathComponent("keep").path, dir.appendingPathComponent("skip").path])
        XCTAssertEqual(ex.problems.count, 2, "linha relativa e caminho inexistente são relatados")
        XCTAssertTrue(ex.problems.contains { $0.line == 5 })
        XCTAssertTrue(ex.problems.contains { $0.line == 6 })
    }

    func testMissingFileMeansNoExclusions() throws {
        let ex = try Exclusions.load(from: dir.appendingPathComponent("nao-existe.txt"))
        XCTAssertTrue(ex.paths.isEmpty)
        XCTAssertTrue(ex.problems.isEmpty)
    }

    func testScanSkipsExcludedFolders() {
        let all = Scanner.size(of: dir)
        XCTAssertEqual(all.fileCount, 5)
        XCTAssertEqual(all.excluded, 0)
        for workers in [1, 8] {
            let r = Scanner.size(of: dir, workers: workers, excluding: excluded)
            XCTAssertEqual(r.fileCount, 2, "keep/k.bin e a/y.bin")
            XCTAssertEqual(r.excluded, 2)
        }
    }

    /// A raiz escrita com symlink (/var em vez de /private/var) não pode escapar da lista.
    func testRootSpelledThroughSymlinkStillExcludes() throws {
        let spelled = URL(fileURLWithPath: dir.path.replacingOccurrences(of: "/private/var/", with: "/var/"))
        try XCTSkipIf(spelled.path == dir.path, "pasta temporária fora de /private/var")
        XCTAssertEqual(Scanner.size(of: spelled, excluding: excluded).fileCount, 2)
        XCTAssertEqual(Tree.build(at: spelled, depth: 1, excluding: excluded).fileCount, 2)
    }

    /// Pedir explicitamente uma pasta excluída mede a pasta.
    func testExcludedRootIsStillMeasured() {
        let r = Scanner.size(of: dir.appendingPathComponent("skip"), excluding: excluded)
        XCTAssertEqual(r.fileCount, 2)
        XCTAssertEqual(r.excluded, 0)
    }

    func testTreeSkipsExcludedFoldersAndKeepsSums() {
        for depth in 0...3 {
            let root = Tree.build(at: dir, depth: depth, excluding: excluded)
            XCTAssertEqual(root.fileCount, 2, "depth \(depth)")
            XCTAssertEqual(root.excluded, 2, "depth \(depth)")
            XCTAssertFalse(root.children.contains { $0.name == "skip" }, "depth \(depth)")
            if !root.children.isEmpty {
                XCTAssertEqual(root.children.reduce(0) { $0 + $1.bytes }, root.bytes)
            }
        }
    }

    func testDiagnoseSkipsRulesInsideExcludedFolders() throws {
        let home = dir!
        func rule(_ id: String, _ path: String) -> Rule {
            Rule(id: id, title: id, path: path, risk: .review, action: .inspect, note: nil)
        }
        let rules = RuleSet(version: 1, rules: [rule("keep", "~/keep"), rule("skip", "~/skip"), rule("deep", "~/skip/deep")])
        let findings = Diagnose.run(rules: rules, home: home, excluding: Exclusions(paths: [dir.appendingPathComponent("skip").path]))
        XCTAssertEqual(findings.map(\.rule.id), ["keep"])
    }
}

/// M2: esquema versionado, validação completa e rastreio das fontes.
final class RuleValidationTests: XCTestCase {
    private func problems(_ json: String) -> [RuleError] {
        RuleSet.validate(Data(json.utf8), home: FileManager.default.homeDirectoryForCurrentUser)
    }

    private let ok = #"{"id":"a","title":"A","path":"~/Library/Caches","risk":"regenerable","action":"trash","note":null}"#

    func testBundledRulesDeclareSupportedVersion() throws {
        XCTAssertEqual(try RuleSet.bundled().version, RuleSet.supportedVersion)
    }

    func testValidFileHasNoProblems() {
        XCTAssertEqual(problems(#"{"version":1,"rules":["# + ok + #"]}"#), [])
    }

    func testRejectsNewerVersion() {
        XCTAssertEqual(problems(#"{"version":2,"rules":[]}"#), [.unsupportedVersion(2)])
    }

    func testRejectsOldBareArrayAndBadJSON() {
        XCTAssertEqual(problems("[" + ok + "]").count, 1)
        guard case .invalidFormat = problems("[" + ok + "]").first else { return XCTFail("formato antigo") }
        guard case .invalidFormat = problems(#"{"version":1,"rules":[{"id":"a"}]}"#).first else { return XCTFail("campo faltando") }
        guard case .invalidFormat = problems(#"{"version":1,"rules":[{"id":"a","title":"A","path":"~/x","risk":"perigoso","action":"trash","note":null}]}"#).first
        else { return XCTFail("risco desconhecido") }
    }

    /// `rules validate` precisa listar todos os problemas, não só o primeiro.
    func testReportsEveryProblem() {
        let json = #"{"version":1,"rules":["# + ok + "," + ok + #","# +
            #"{"id":"docs","title":"D","path":"~/Documents","risk":"review","action":"trash","note":null},"# +
            #"{"id":"etc","title":"E","path":"/etc","risk":"review","action":"inspect","note":null},"# +
            #"{"id":" ","title":"","path":"~/Library/Logs","risk":"review","action":"inspect","note":null}]}"#
        XCTAssertEqual(problems(json), [
            .duplicateID("a"),
            .unsafePath(id: "docs", reason: .protectedPath),
            .unsafePath(id: "etc", reason: .outsideHome),
            .emptyField(id: " ", field: "id"),
            .emptyField(id: " ", field: "title"),
        ])
    }

    func testLoadThrowsFirstProblem() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("rules-\(UUID().uuidString).json")
        try #"{"version":3,"rules":[]}"#.write(to: file, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: file) }
        XCTAssertThrowsError(try RuleSet.load(from: file)) {
            XCTAssertEqual($0 as? RuleError, .unsupportedVersion(3))
        }
    }
}

/// Regra clean-room (CLAUDE.md): toda regra e toda área de sistema têm uma linha em
/// `docs/SOURCES.md` dizendo como foi verificada, e não sobram linhas de itens removidos.
final class SourcesTests: XCTestCase {
    /// Primeira coluna de cada linha das tabelas de `docs/SOURCES.md`, por tabela, na ordem.
    private func tableIDs() throws -> [[String]] {
        let file = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("docs/SOURCES.md")
        var tables: [[String]] = []
        var current: [String]? = nil
        for line in try String(contentsOf: file, encoding: .utf8).components(separatedBy: .newlines) {
            guard line.hasPrefix("|") else {
                if let c = current { tables.append(c); current = nil }
                continue
            }
            let first = line.split(separator: "|", omittingEmptySubsequences: false)[1]
                .trimmingCharacters(in: .whitespaces)
            if first == "id" { current = []; continue }      // cabeçalho
            if first.hasPrefix("---") { continue }            // separador
            current?.append(first)
        }
        if let c = current { tables.append(c) }
        return tables
    }

    func testEveryRuleHasASourceRowAndNoStaleRows() throws {
        let tables = try tableIDs()
        let rules = Set(try RuleSet.bundled().rules.map(\.id))
        let rows = Set(try XCTUnwrap(tables.first))
        XCTAssertEqual(rules.subtracting(rows), [], "regras sem linha na tabela de docs/SOURCES.md")
        XCTAssertEqual(rows.subtracting(rules), [], "linhas de docs/SOURCES.md sem regra em rules.json")
    }

    func testEverySystemAreaHasASourceRow() throws {
        let tables = try tableIDs()
        XCTAssertGreaterThanOrEqual(tables.count, 2)
        let rows = Set(tables[1])
        for area in SystemDiagnosis.areas {
            XCTAssertTrue(rows.contains(area.id), "área \(area.id) sem linha em docs/SOURCES.md")
        }
    }

    func testEveryIgnoredLeftoverFolderHasASourceRow() throws {
        let tables = try tableIDs()
        XCTAssertGreaterThanOrEqual(tables.count, 3)
        XCTAssertEqual(Set(tables[2]), Leftovers.ignoredNames.union([Leftovers.applePrefix + "*"]))
    }
}

/// M2: regras aninhadas (ex.: cache do Homebrew dentro de ~/Library/Caches) não contam duas vezes.
final class NestedFindingTests: XCTestCase {
    func testNestedFindingIsMarkedAndLeftOutOfTotal() throws {
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory.appendingPathComponent("macdoctor-nest-\(UUID().uuidString)")
        try fm.createDirectory(at: tmp.appendingPathComponent("Caches/Tool/deep"), withIntermediateDirectories: true)
        try fm.createDirectory(at: tmp.appendingPathComponent("Other"), withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tmp) }
        try Data(repeating: 1, count: 100_000).write(to: tmp.appendingPathComponent("Caches/Tool/deep/a.bin"))
        try Data(repeating: 1, count: 10_000).write(to: tmp.appendingPathComponent("Caches/b.bin"))
        try Data(repeating: 1, count: 5_000).write(to: tmp.appendingPathComponent("Other/c.bin"))

        func rule(_ id: String, _ path: String) -> Rule {
            Rule(id: id, title: id, path: path, risk: .review, action: .inspect, note: nil)
        }
        let rules = RuleSet(version: 1, rules: [
            rule("caches", "~/Caches"), rule("tool", "~/Caches/Tool"),
            rule("deep", "~/Caches/Tool/deep"), rule("other", "~/Other"),
        ])
        let findings = Diagnose.run(rules: rules, home: tmp)
        let byID = Dictionary(uniqueKeysWithValues: findings.map { ($0.rule.id, $0) })
        XCTAssertNil(byID["caches"]?.insideRuleID)
        XCTAssertEqual(byID["tool"]?.insideRuleID, "caches")
        XCTAssertEqual(byID["deep"]?.insideRuleID, "tool", "o achado mais próximo que contém")
        XCTAssertNil(byID["other"]?.insideRuleID)
        let caches = try XCTUnwrap(byID["caches"]), other = try XCTUnwrap(byID["other"])
        XCTAssertEqual(Diagnose.total(findings), caches.bytes + other.bytes)
    }
}

/// M2: detector de sobras de apps removidos, com apps e pastas simulados.
final class LeftoverTests: XCTestCase {
    private var home: URL!
    private var support: URL { home.appendingPathComponent("Library/Application Support") }
    private var appFolder: URL { home.appendingPathComponent("Applications") }

    override func setUpWithError() throws {
        home = FileManager.default.temporaryDirectory
            .appendingPathComponent("macdoctor-left-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: appFolder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: home)
    }

    private func makeApp(_ path: String, id: String, name: String) throws {
        let contents = appFolder.appendingPathComponent(path).appendingPathComponent("Contents")
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        let plist = ["CFBundleIdentifier": id, "CFBundleName": name]
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            .write(to: contents.appendingPathComponent("Info.plist"))
    }

    private func makeSupport(_ name: String, bytes: Int = 1_000) throws {
        let dir = support.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data(repeating: 1, count: bytes).write(to: dir.appendingPathComponent("dados.bin"))
    }

    private var commandFolder: URL { home.appendingPathComponent("bin") }
    private var serviceFolder: URL { home.appendingPathComponent("LaunchAgents") }

    private func detect(excluding: Exclusions = .none) throws -> LeftoverReport {
        try Leftovers.run(
            home: home, appFolders: [appFolder], commandFolders: [commandFolder],
            serviceFolders: [serviceFolder], excluding: excluding)
    }

    /// Pasta com documentos ou sem acesso nunca some no resumo das pequenas.
    func testSmallLeavesOutDocumentsAndUnknownSizes() {
        let url = URL(fileURLWithPath: "/x")
        func leftover(_ bytes: Int64, files: Int = 1, unreadable: Int = 0, documents: Int = 0) -> Leftover {
            Leftover(url: url, scan: ScanResult(bytes: bytes, fileCount: files, unreadable: unreadable), documentCount: documents)
        }
        XCTAssertTrue(leftover(999_999).isSmall)
        XCTAssertFalse(leftover(1_000_000).isSmall)
        XCTAssertFalse(leftover(10, documents: 1).isSmall)
        XCTAssertFalse(leftover(0, files: 0, unreadable: 1).isSmall)
    }

    func testFolderNamedAfterSystemServiceIsIgnored() throws {
        try makeApp("Editor.app", id: "com.acme.editor", name: "Editor")
        try FileManager.default.createDirectory(at: serviceFolder, withIntermediateDirectories: true)
        let jobs: [[String: Any]] = [
            ["Label": "com.apple.um", "Program": "/usr/libexec/servicoumd"],
            ["Label": "com.apple.dois", "ProgramArguments": ["/usr/libexec/ServicoDois", "-x"]],
        ]
        for (i, job) in jobs.enumerated() {
            try PropertyListSerialization.data(fromPropertyList: job, format: .binary, options: 0)
                .write(to: serviceFolder.appendingPathComponent("\(i).plist"))
        }
        for name in ["servicoumd", "servicodois", "servicoumdx"] { try makeSupport(name) }
        let report = try detect()
        XCTAssertEqual(report.leftovers.map(\.name), ["servicoumdx"], "só o nome exato do programa conta")
        XCTAssertEqual(report.doubtful, [])
    }

    func testFolderNamedAfterInstalledCommandIsDoubtful() throws {
        try makeApp("Editor.app", id: "com.acme.editor", name: "Editor")
        try FileManager.default.createDirectory(at: commandFolder, withIntermediateDirectories: true)
        try Data().write(to: commandFolder.appendingPathComponent("gerador"))
        try makeSupport("Gerador")
        try makeSupport("Zebra")
        let report = try detect()
        XCTAssertEqual(report.leftovers.map(\.name), ["Zebra"])
        XCTAssertEqual(report.doubtful, ["Gerador"])
    }

    func testUnreadableFolderHasUnknownSize() throws {
        try makeApp("Editor.app", id: "com.acme.editor", name: "Editor")
        try makeSupport("Trancada")
        try FileManager.default.createDirectory(
            at: support.appendingPathComponent("Vazia"), withIntermediateDirectories: true)
        let locked = support.appendingPathComponent("Trancada")
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: locked.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked.path) }
        let byName = Dictionary(uniqueKeysWithValues: try detect().leftovers.map { ($0.name, $0) })
        XCTAssertEqual(byName["Trancada"]?.sizeUnknown, true)
        XCTAssertEqual(byName["Vazia"]?.sizeUnknown, false, "vazia é zero de verdade")
    }

    func testDocumentsAreCounted() throws {
        try makeApp("Editor.app", id: "com.acme.editor", name: "Editor")
        try makeSupport("Zebra")
        let deep = support.appendingPathComponent("Zebra/a/b")
        try FileManager.default.createDirectory(at: deep, withIntermediateDirectories: true)
        for name in ["artigo.PDF", "tese.docx", "cache.db"] {
            try Data([1]).write(to: deep.appendingPathComponent(name))
        }
        XCTAssertEqual(try detect().leftovers.map(\.documentCount), [2])

        let exclusions = Exclusions.parse("~/Library/Application Support/Zebra/a", home: home)
        XCTAssertEqual(try detect(excluding: exclusions).leftovers.map(\.documentCount), [0])
    }

    func testOnlyFoldersWithoutAppAreLeftovers() throws {
        try makeApp("Editor Bom.app", id: "com.acme.editor", name: "Editor")
        try makeApp("Sub/Planilha.app", id: "org.exemplo.planilha", name: "Planilha")
        for name in ["com.acme.editor", "com.acme.editor.helper", "Editor Bom", "editor",
                     "org.exemplo.planilha",                       // app numa subpasta
                     "com.apple.alguma", "MobileSync",             // ignoradas
                     "com.acme.antigo", "Acme"] {                  // mesma empresa: dúvida
            try makeSupport(name)
        }
        try makeSupport("com.sumiu.app", bytes: 10_000)
        try makeSupport("Zebra", bytes: 200_000)
        try Data([1]).write(to: support.appendingPathComponent("solto.txt"))
        try FileManager.default.createSymbolicLink(
            at: support.appendingPathComponent("Atalho"), withDestinationURL: home)

        let report = try detect()
        XCTAssertEqual(report.appCount, 2)
        XCTAssertEqual(report.leftovers.map(\.name), ["Zebra", "com.sumiu.app"], "da maior para a menor")
        XCTAssertTrue(report.leftovers.allSatisfy { $0.risk == .review })
        XCTAssertEqual(report.doubtful, ["Acme", "com.acme.antigo"])
        XCTAssertEqual(report.unreadableAppFolders, [])
        let zebra = try XCTUnwrap(report.leftovers.first)
        XCTAssertEqual(zebra.bytes, Scanner.size(of: support.appendingPathComponent("Zebra")).bytes)
        XCTAssertEqual(zebra.fileCount, 1)
    }

    func testExcludedFolderIsNotReported() throws {
        try makeApp("Editor.app", id: "com.acme.editor", name: "Editor")
        try makeSupport("Zebra")
        let exclusions = Exclusions.parse("~/Library/Application Support/Zebra", home: home)
        XCTAssertEqual(exclusions.paths.count, 1)
        XCTAssertEqual(try detect(excluding: exclusions).leftovers, [])
    }

    func testWithoutAppsNothingIsCalledLeftover() throws {
        try makeSupport("Zebra")
        XCTAssertThrowsError(try detect()) {
            XCTAssertEqual($0 as? Leftovers.LeftoverError, .noAppsFound)
        }
    }

    func testUnreadableAppFolderIsReported() throws {
        try makeApp("Editor.app", id: "com.acme.editor", name: "Editor")
        let locked = appFolder.appendingPathComponent("Trancada")
        try FileManager.default.createDirectory(at: locked, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: locked.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked.path) }
        XCTAssertEqual(try detect().unreadableAppFolders.count, 1)
    }

    func testAppWithoutInfoPlistStillCountsByFileName() throws {
        try FileManager.default.createDirectory(
            at: appFolder.appendingPathComponent("Zebra.app"), withIntermediateDirectories: true)
        try makeSupport("Zebra")
        XCTAssertEqual(try detect().leftovers, [])
    }

    func testMatchLevels() {
        let apps = [
            InstalledApp(bundleID: "com.acme.Editor", names: ["Café Editor"]),
            InstalledApp(bundleID: "net.zip.zip", names: ["Zip"]),
        ]
        XCTAssertEqual(Leftovers.match("COM.ACME.EDITOR", apps: apps), .installed)
        XCTAssertEqual(Leftovers.match("cafe-editor", apps: apps), .installed)
        XCTAssertEqual(Leftovers.match("com.acme.editorial", apps: apps), .doubtful, "não é o mesmo ID")
        XCTAssertEqual(Leftovers.match("AcmeSoftware", apps: apps), .doubtful)
        XCTAssertEqual(Leftovers.match("Café Editor Dados", apps: apps), .doubtful)
        XCTAssertEqual(Leftovers.match("org.outro.zip", apps: apps), .doubtful, "mesmo nome, outro ID")
        XCTAssertEqual(Leftovers.match("Zipline", apps: apps), .none, "nome curto não vale como semelhança")
        XCTAssertEqual(Leftovers.match("com.outra.coisa", apps: apps), .none)
    }
}

/// M4: arquivos grandes e sem uso, com datas conhecidas.
final class ColdTests: XCTestCase {
    private let fm = FileManager.default
    private var dir: URL!
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private var lastUsed: [String: Date] = [:]

    override func setUpWithError() throws {
        dir = fm.temporaryDirectory.appendingPathComponent("macdoctor-cold-\(UUID().uuidString)")
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        lastUsed = [:]
    }

    override func tearDownWithError() throws {
        try? fm.removeItem(at: dir)
    }

    private func daysAgo(_ days: Double) -> Date { now.addingTimeInterval(-days * 86_400) }

    private func write(_ path: String, bytes: Int = 200_000, modified days: Double, used: Double? = nil) throws {
        let url = dir.appendingPathComponent(path)
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 3, count: bytes).write(to: url)
        try fm.setAttributes([.modificationDate: daysAgo(days)], ofItemAtPath: url.path)
        lastUsed[url.lastPathComponent] = used.map(daysAgo)
    }

    private func find(excluding: Exclusions = .none, progress: ScanProgress? = nil) -> ColdReport {
        Cold.find(in: dir, days: 180, minBytes: 100_000, now: now, excluding: excluding, progress: progress) {
            self.lastUsed[$0.lastPathComponent]
        }
    }

    private func names(_ report: ColdReport) -> [String] {
        report.files.map { ($0.path as NSString).lastPathComponent }
    }

    func testUsesTheMostRecentOfLastUseAndModification() throws {
        try write("sem-spotlight-velho", bytes: 400_000, modified: 200)
        try write("sem-spotlight-novo", modified: 10)
        try write("usado-ha-pouco", modified: 900, used: 5)
        try write("usado-ha-muito", bytes: 300_000, modified: 900, used: 300)
        try write("alterado-depois-do-uso", modified: 5, used: 900)
        try write("pequeno", bytes: 1_000, modified: 900)
        let report = find()
        XCTAssertEqual(names(report), ["sem-spotlight-velho", "usado-ha-muito"], "do maior para o menor")
        XCTAssertEqual(report.files.map(\.dateSource), [.modified, .lastUsed])
        XCTAssertEqual(report.files.map(\.lastActivity), [daysAgo(200), daysAgo(300)])
        XCTAssertEqual(report.bytes, report.files.reduce(0) { $0 + $1.bytes })
    }

    func testExactlyAtTheLimitIsCold() throws {
        try write("no-limite", modified: 180)
        try write("quase", modified: 179.9)
        XCTAssertEqual(names(find()), ["no-limite"])
    }

    /// O app mede uma vez com limites baixos e filtra; tem de dar o mesmo que medir com os limites altos.
    func testNarrowedEqualsFindingAgain() throws {
        try write("no-limite", bytes: 500_000, modified: 180)
        try write("quase", bytes: 500_000, modified: 179.9)
        try write("usado", bytes: 500_000, modified: 900, used: 100)
        try write("pequeno", bytes: 50_000, modified: 900)
        try write("velho", bytes: 300_000, modified: 900, used: 300)
        let wide = Cold.find(in: dir, days: 30, minBytes: 1_000, now: now) { self.lastUsed[$0.lastPathComponent] }
        XCTAssertEqual(wide.files.count, 5)
        XCTAssertEqual(wide.narrowed(days: 180, minBytes: 100_000, now: now), find())
    }

    /// Mover um arquivo de dentro de um pacote (ex.: biblioteca do Fotos) estragaria o pacote.
    func testPackageIsOneItem() throws {
        try write("Velho.app/Contents/a.bin", bytes: 300_000, modified: 400)
        try write("Velho.app/Contents/b.bin", bytes: 300_000, modified: 300)
        try write("Ativo.app/Contents/a.bin", bytes: 300_000, modified: 400)
        try write("Ativo.app/Contents/b.txt", bytes: 10, modified: 1)
        for app in ["Velho.app", "Ativo.app"] {
            for sub in ["Contents", ""] {
                try fm.setAttributes([.modificationDate: daysAgo(500)],
                                     ofItemAtPath: dir.appendingPathComponent(app).appendingPathComponent(sub).path)
            }
        }
        let report = find()
        XCTAssertEqual(names(report), ["Velho.app"])
        let item = try XCTUnwrap(report.files.first)
        XCTAssertTrue(item.isPackage)
        XCTAssertEqual(item.lastActivity, daysAgo(300), "vale o conteúdo mais recente")
        XCTAssertEqual(item.bytes, Scanner.size(of: dir.appendingPathComponent("Velho.app")).bytes)
    }

    func testSkipsHiddenSymlinksExcludedAndRepeatedHardlinks() throws {
        try write("visivel", modified: 400)
        try write(".oculta/a", modified: 400)
        try write("fora/b", modified: 400)
        try fm.createSymbolicLink(at: dir.appendingPathComponent("atalho"),
                                  withDestinationURL: dir.appendingPathComponent("visivel"))
        try fm.linkItem(at: dir.appendingPathComponent("visivel"), to: dir.appendingPathComponent("visivel-2"))
        let report = find(excluding: Exclusions.parse("\(dir.path)/fora", home: dir))
        XCTAssertEqual(report.files.count, 1)
        XCTAssertEqual(report.excluded, 1)
    }

    func testUnreadableFolderIsCounted() throws {
        try write("trancada/a", modified: 400)
        let locked = dir.appendingPathComponent("trancada").path
        try fm.setAttributes([.posixPermissions: 0], ofItemAtPath: locked)
        defer { try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked) }
        XCTAssertEqual(find().unreadable, 1)
    }

    func testCancelledSearchStops() throws {
        try write("a", modified: 400)
        let progress = ScanProgress()
        progress.cancel()
        XCTAssertEqual(find(progress: progress).files, [])
    }

    func testParseSize() {
        XCTAssertEqual(Cold.parseSize("500MB"), 500_000_000)
        XCTAssertEqual(Cold.parseSize("1.5 gb"), 1_500_000_000)
        XCTAssertEqual(Cold.parseSize("1,5GB"), 1_500_000_000)
        XCTAssertEqual(Cold.parseSize("20KB"), 20_000)
        XCTAssertEqual(Cold.parseSize("123"), 123)
        for bad in ["", "MB", "-5MB", "10XB", "nan", "infGB", "99999999999999GB"] {
            XCTAssertNil(Cold.parseSize(bad), bad)
        }
    }
}
