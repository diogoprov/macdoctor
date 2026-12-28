import SwiftUI

@main
struct MacDoctorApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
        }
        .defaultSize(width: 920, height: 640)
    }
}

struct ContentView: View {
    enum Section: Hashable { case overview, map, cleanup }

    @State private var section: Section? = .overview
    @StateObject private var overview = OverviewModel()
    @StateObject private var map = MapModel()
    @StateObject private var cleanup = CleanupModel()

    var body: some View {
        NavigationSplitView {
            List(selection: $section) {
                Label("Painel", systemImage: "gauge.with.dots.needle.33percent").tag(Section.overview)
                Label("Mapa do disco", systemImage: "square.grid.2x2").tag(Section.map)
                Label("Limpeza", systemImage: "trash").tag(Section.cleanup)
            }
            .navigationSplitViewColumnWidth(min: 160, ideal: 180)
        } detail: {
            switch section {
            case .map: MapView(model: map)
            case .cleanup: CleanupView(model: cleanup)
            default: OverviewView(model: overview)
            }
        }
        .frame(minWidth: 720, minHeight: 460)
    }
}

/// Resultado de uma medição feita em segundo plano.
enum Loadable<Value> {
    case loading
    case loaded(Value)
    case failed(String)

    var isLoading: Bool {
        if case .loading = self { return true }
        return false
    }
}

/// Roda uma medição do motor (que bloqueia) fora da interface.
func measure<Value: Sendable>(_ work: @escaping @Sendable () throws -> Value) async -> Loadable<Value> {
    await Task.detached(priority: .userInitiated) {
        do {
            return .loaded(try work())
        } catch {
            return .failed("\(error)")
        }
    }.value
}

func fileSize(_ bytes: Int64) -> String {
    ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
}

func memorySize(_ bytes: Int64) -> String {
    ByteCountFormatter.string(fromByteCount: bytes, countStyle: .memory)
}
