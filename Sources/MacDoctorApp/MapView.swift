import AppKit
import MacDoctorCore
import SwiftUI

@MainActor
final class MapModel: ObservableObject {
    /// Níveis medidos de uma vez. Ao passar do último, a pasta aberta é medida de novo.
    private nonisolated static let depth = 3

    /// Da pasta medida até a que está na tela.
    @Published private(set) var trail: [TreeNode] = []
    @Published private(set) var measuring: (path: String, progress: ScanProgress)?
    @Published private(set) var error: String?

    var current: TreeNode? { trail.last }

    func measureHome() {
        show(FileManager.default.homeDirectoryForCurrentUser.path, keeping: [])
    }

    func chooseFolder() {
        if let path = askForFolder() { show(path, keeping: []) }
    }

    func remeasure() {
        guard let path = current?.path else { return }
        show(path, keeping: Array(trail.dropLast()))
    }

    func open(_ node: TreeNode) {
        guard measuring == nil, let path = node.path else { return }
        if node.children.isEmpty {
            show(path, keeping: trail)
        } else {
            trail.append(node)
        }
    }

    func goBack(to index: Int) {
        guard measuring == nil, trail.indices.contains(index) else { return }
        trail.removeSubrange((index + 1)...)
    }

    private func show(_ path: String, keeping kept: [TreeNode]) {
        guard measuring == nil else { return }
        let progress = ScanProgress()
        measuring = (path, progress)
        error = nil
        Task {
            let result = await measure { () -> TreeNode in
                try Tree.build(at: realFolder(path), depth: Self.depth, progress: progress, excluding: .load())
            }
            measuring = nil
            // Interrompida, a medição seria parcial: a tela fica como estava.
            if progress.isCancelled { return }
            switch result {
            case .loaded(let node):
                trail = kept + [node]
                announce("Medição concluída")
            case .failed(let message): error = message
            case .loading: break
            }
        }
    }
}

struct MapView: View {
    @ObservedObject var model: MapModel

    var body: some View {
        Group {
            if let measuring = model.measuring {
                MeasuringView(path: measuring.path, progress: measuring.progress)
            } else if let node = model.current {
                VStack(alignment: .leading, spacing: 10) {
                    trail
                    header(node)
                    if node.children.isEmpty {
                        Text(node.unreadable > 0 ? "Sem permissão para ler esta pasta." : "Esta pasta está vazia.")
                            .foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        HStack(spacing: 12) {
                            TreemapView(node: node, open: model.open)
                                .accessibilityElement(children: .contain)
                                .accessibilityLabel("Mapa. A lista ao lado tem os mesmos itens.")
                            ChildrenList(node: node, open: model.open).frame(width: 270)
                        }
                    }
                }
                .padding(16)
            } else {
                start
            }
        }
        .navigationTitle("Mapa do disco")
        .toolbar {
            Button(action: model.chooseFolder) { Label("Escolher pasta…", systemImage: "folder") }
                .help("Escolher outra pasta para medir").disabled(model.measuring != nil)
            Button(action: model.remeasure) { Label("Medir de novo", systemImage: "arrow.clockwise") }
                .help("Medir esta pasta de novo").disabled(model.measuring != nil || model.current == nil)
        }
    }

    private var start: some View {
        VStack(spacing: 14) {
            Image(systemName: "square.grid.2x2").font(.system(size: 40)).foregroundStyle(.secondary).accessibilityHidden(true)
            Text("Veja o que ocupa espaço").font(.title2.bold())
            Text("Cada retângulo é uma pasta, com área proporcional ao tamanho. O mapa só mede; nada é alterado.")
                .foregroundStyle(.secondary).multilineTextAlignment(.center)
            if let error = model.error { Status(.unknown, "Não foi possível medir: \(error)") }
            HStack {
                Button("Medir minha pasta pessoal", action: model.measureHome).keyboardShortcut(.defaultAction)
                Button("Escolher outra pasta…", action: model.chooseFolder)
            }
        }
        .padding(30)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var trail: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                ForEach(Array(model.trail.enumerated()), id: \.offset) { index, node in
                    if index > 0 { Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary).accessibilityHidden(true) }
                    let name = index == 0 ? folderName(node.path ?? node.name) : node.name
                    if index == model.trail.count - 1 {
                        Text(name).bold()
                    } else {
                        Button(name) { model.goBack(to: index) }.buttonStyle(.link)
                    }
                }
            }
        }
    }

    @ViewBuilder private func header(_ node: TreeNode) -> some View {
        HStack {
            Text("\(fileSize(node.bytes)) em \(node.fileCount.formatted()) arquivos").font(.title2.bold()).accessibilityAddTraits(.isHeader)
            Spacer()
            if let path = node.path { Button("Mostrar no Finder") { showInFinder(path) } }
        }
        if let error = model.error { Status(.unknown, "Não foi possível medir: \(error)") }
        if node.unreadable > 0 { FullDiskAccessNotice(text: "\(node.unreadable.formatted()) itens não puderam ser lidos; o total real é maior") }
        if node.excluded > 0 {
            Text("\(node.excluded) pastas da lista de exclusões não foram medidas.").font(.caption).foregroundStyle(.secondary)
        }
    }
}

func showInFinder(_ path: String) {
    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
}

@MainActor
func askForFolder() -> String? {
    let panel = NSOpenPanel()
    panel.canChooseDirectories = true
    panel.canChooseFiles = false
    panel.prompt = "Medir"
    return panel.runModal() == .OK ? panel.url?.path : nil
}

func folderName(_ path: String) -> String {
    let short = (path as NSString).abbreviatingWithTildeInPath
    return short == "~" ? "Pasta pessoal" : short
}

/// Resolve atalhos: o motor não os segue, e a pasta seria medida como vazia.
func realFolder(_ path: String) throws -> URL {
    guard let real = realpath(path, nil) else { throw CocoaError(.fileNoSuchFile) }
    defer { free(real) }
    return URL(fileURLWithPath: String(cString: real))
}

struct MeasuringView: View {
    let path: String
    let progress: ScanProgress
    var detail: (ScanProgress) -> String = { "\(fileSize($0.bytes)) em \($0.fileCount.formatted()) arquivos" }
    @State private var isCancelling = false

    var body: some View {
        VStack(spacing: 12) {
            ProgressView()
            Text("Medindo: \(folderName(path))").lineLimit(1).truncationMode(.middle)
            TimelineView(.periodic(from: .now, by: 0.5)) { _ in
                Text(detail(progress)).monospacedDigit().foregroundStyle(.secondary)
            }
            Button(isCancelling ? "Cancelando…" : "Cancelar") {
                isCancelling = true
                progress.cancel()
            }
            .keyboardShortcut(.cancelAction).disabled(isCancelling)
        }
        .padding(30)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct TreemapView: View {
    let node: TreeNode
    let open: (TreeNode) -> Void

    var body: some View {
        let tiles = MapTile.tiles(for: node)
        GeometryReader { geometry in
            let frames = Treemap.layout(tiles.map { Double($0.bytes) }, in: CGRect(origin: .zero, size: geometry.size))
            ZStack(alignment: .topLeading) {
                ForEach(Array(zip(tiles, frames)), id: \.0.id) { tile, frame in
                    tileView(tile, size: frame.size, largest: tiles[0].bytes)
                        .frame(width: max(0, frame.width - 2), height: max(0, frame.height - 2))
                        .offset(x: frame.minX, y: frame.minY)
                }
            }
        }
    }

    @ViewBuilder private func tileView(_ tile: MapTile, size: CGSize, largest: Int64) -> some View {
        switch tile.kind {
        case .folder(let folder):
            Button { open(folder) } label: {
                label(folder.name, tile, size, color: .teal.opacity(0.2 + 0.25 * Double(tile.bytes) / Double(largest)))
            }
            .buttonStyle(.plain)
            .contextMenu { if let path = folder.path { Button("Mostrar no Finder") { showInFinder(path) } } }
        case .looseFiles: label("Arquivos soltos", tile, size, color: .gray.opacity(0.3))
        case .others(let count): label("Outros (\(count))", tile, size, color: .gray.opacity(0.18))
        }
    }

    private func label(_ name: String, _ tile: MapTile, _ size: CGSize, color: Color) -> some View {
        RoundedRectangle(cornerRadius: 4).fill(color)
            .overlay(alignment: .topLeading) {
                if size.width > 58, size.height > 38 {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(name).font(.callout.weight(.medium)).lineLimit(size.height > 70 ? 2 : 1).truncationMode(.middle)
                        Text(fileSize(tile.bytes)).font(.caption).lineLimit(1)
                    }
                    .padding(6)
                }
            }
            .contentShape(Rectangle())
            .help("\(name): \(fileSize(tile.bytes))")
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(name), \(fileSize(tile.bytes))")
    }
}

/// Todos os itens da pasta, inclusive os que não cabem no mapa.
private struct ChildrenList: View {
    let node: TreeNode
    let open: (TreeNode) -> Void

    var body: some View {
        List(Array(node.children.enumerated()), id: \.offset) { _, child in
            if let path = child.path {
                Button { open(child) } label: { row(child, name: child.name, icon: "folder") }
                    .buttonStyle(.plain)
                    .contextMenu { Button("Mostrar no Finder") { showInFinder(path) } }
            } else {
                row(child, name: "Arquivos soltos", icon: "doc.on.doc")
            }
        }
    }

    private func row(_ child: TreeNode, name: String, icon: String) -> some View {
        HStack {
            Image(systemName: icon).foregroundStyle(.secondary).accessibilityHidden(true)
            Text(name).lineLimit(1).truncationMode(.middle)
            Spacer()
            // Zero sem acesso não é "vazia": o tamanho é desconhecido.
            Text(child.bytes == 0 && child.unreadable > 0 ? "sem acesso" : fileSize(child.bytes))
                .monospacedDigit().foregroundStyle(.secondary)
        }
        .contentShape(Rectangle())
        .help(name)
        .accessibilityElement(children: .combine)
    }
}
