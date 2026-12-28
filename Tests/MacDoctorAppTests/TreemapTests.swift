import XCTest
@testable import MacDoctorApp
@testable import MacDoctorCore

final class TreemapTests: XCTestCase {
    private let rect = CGRect(x: 0, y: 0, width: 600, height: 400)

    func testAreasAreProportionalAndDoNotOverlap() {
        let values: [Double] = [600, 600, 400, 300, 200, 200, 100, 1]
        let frames = Treemap.layout(values, in: rect)
        let scale = rect.width * rect.height / values.reduce(0, +)
        XCTAssertEqual(frames.count, values.count)
        for (value, frame) in zip(values, frames) {
            XCTAssertEqual(frame.width * frame.height, value * scale, accuracy: 0.01)
            XCTAssertTrue(rect.insetBy(dx: -0.01, dy: -0.01).contains(frame), "\(frame)")
        }
        for i in frames.indices {
            for j in frames.indices where j > i {
                let common = frames[i].intersection(frames[j])
                XCTAssertTrue(common.isNull || common.width * common.height < 0.01, "\(i) e \(j)")
            }
        }
    }

    func testEqualValuesInASquareBecomeSquares() {
        let frames = Treemap.layout([1, 1, 1, 1], in: CGRect(x: 0, y: 0, width: 100, height: 100))
        for frame in frames { XCTAssertEqual(frame.width, frame.height, accuracy: 0.01) }
    }

    func testDegenerateInputs() {
        XCTAssertEqual(Treemap.layout([], in: rect), [])
        XCTAssertEqual(Treemap.layout([1], in: rect), [rect])
        XCTAssertEqual(Treemap.layout([1, 1], in: .zero), [.zero, .zero])
    }

    func testTilesAddUpToTheFolder() {
        func node(_ name: String, _ bytes: Int64, path: String?, _ children: [TreeNode] = []) -> TreeNode {
            TreeNode(name: name, path: path, bytes: bytes, fileCount: 1, unreadable: 0, excluded: 0, children: children)
        }
        let children = [node("grande", 9_000, path: "/a"), node(Tree.looseFilesName, 980, path: nil)]
            + (0..<20).map { node("p\($0)", 1, path: "/p\($0)") } + [node("vazia", 0, path: "/v")]
        let tiles = MapTile.tiles(for: node("raiz", 10_000, path: "/", children))
        XCTAssertEqual(tiles.map(\.id), ["/a", "soltos", "outros"])
        XCTAssertEqual(tiles.reduce(0) { $0 + $1.bytes }, 10_000)
        guard case .others(let count) = tiles[2].kind else { return XCTFail("esperava os itens pequenos") }
        XCTAssertEqual(count, 20)
    }
}
