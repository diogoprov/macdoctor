import CoreGraphics
import MacDoctorCore

/// Um retângulo do mapa: uma pasta, os arquivos soltos ou a soma dos itens pequenos demais.
struct MapTile: Identifiable {
    enum Kind { case folder(TreeNode), looseFiles, others(count: Int) }

    let id: String
    let kind: Kind
    let bytes: Int64

    /// Do maior para o menor. Item que ocuparia menos de 0,4% da área, ou além do 40º, não daria
    /// para ler nem clicar: vai para "outros", e a soma continua igual ao total da pasta.
    static func tiles(for node: TreeNode) -> [MapTile] {
        let children = node.children.filter { $0.bytes > 0 }
        let shown = children.prefix(40).prefix { Double($0.bytes) >= 0.004 * Double(node.bytes) }
        var tiles = shown.map { child in
            child.path.map { MapTile(id: $0, kind: .folder(child), bytes: child.bytes) }
                ?? MapTile(id: "soltos", kind: .looseFiles, bytes: child.bytes)
        }
        let rest = children.dropFirst(shown.count)
        if !rest.isEmpty {
            tiles.append(MapTile(id: "outros", kind: .others(count: rest.count), bytes: rest.reduce(0) { $0 + $1.bytes }))
        }
        return tiles.sorted { $0.bytes > $1.bytes }
    }
}

enum Treemap {
    /// Divide `rect` em áreas proporcionais a `values` (positivos, do maior para o menor).
    /// Preenche uma faixa por vez no lado mais curto; um item entra na faixa enquanto isso
    /// deixar os retângulos dela mais próximos de quadrados.
    static func layout(_ values: [Double], in rect: CGRect) -> [CGRect] {
        let total = values.reduce(0, +)
        guard total > 0, rect.width > 0, rect.height > 0 else { return values.map { _ in .zero } }
        let scale = rect.width * rect.height / total
        let areas = values.map { $0 * scale }
        var result: [CGRect] = []
        var free = rect
        var start = 0
        while start < areas.count {
            let side = min(free.width, free.height)
            var end = start + 1
            var sum = areas[start]
            var worst = worstRatio(largest: areas[start], smallest: areas[start], sum: sum, side: side)
            while end < areas.count {
                let next = worstRatio(largest: areas[start], smallest: areas[end], sum: sum + areas[end], side: side)
                if next > worst { break }
                worst = next
                sum += areas[end]
                end += 1
            }
            let thickness = side > 0 ? sum / side : 0
            let isColumn = free.width >= free.height
            var offset = isColumn ? free.minY : free.minX
            for area in areas[start..<end] {
                let length = thickness > 0 ? area / thickness : 0
                result.append(isColumn
                    ? CGRect(x: free.minX, y: offset, width: thickness, height: length)
                    : CGRect(x: offset, y: free.minY, width: length, height: thickness))
                offset += length
            }
            free = isColumn
                ? CGRect(x: free.minX + thickness, y: free.minY, width: max(0, free.width - thickness), height: free.height)
                : CGRect(x: free.minX, y: free.minY + thickness, width: free.width, height: max(0, free.height - thickness))
            start = end
        }
        return result
    }

    /// Pior proporção (lado maior / lado menor) de uma faixa com essa soma de áreas.
    private static func worstRatio(largest: Double, smallest: Double, sum: Double, side: Double) -> Double {
        guard side > 0, smallest > 0 else { return .infinity }
        return max(side * side * largest / (sum * sum), sum * sum / (side * side * smallest))
    }
}
