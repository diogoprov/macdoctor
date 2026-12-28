import SwiftUI

@main
struct MacDoctorApp: App {
    @AppStorage("hasSeenWelcome") private var hasSeenWelcome = false

    var body: some Scene {
        WindowGroup {
            ContentView()
                .sheet(isPresented: Binding(get: { !hasSeenWelcome }, set: { hasSeenWelcome = !$0 })) { WelcomeView() }
        }
        .defaultSize(width: 920, height: 640)
        .commands {
            CommandGroup(replacing: .help) {
                Button("Boas-vindas e Acesso Total ao Disco") { hasSeenWelcome = false }
            }
        }
    }
}

struct ContentView: View {
    enum Section: Hashable { case overview, map, cold, duplicates, leftovers, cleanup }

    @State private var section: Section? = .overview
    @StateObject private var overview = OverviewModel()
    @StateObject private var map = MapModel()
    @StateObject private var cold = ColdModel()
    @StateObject private var duplicates = DuplicatesModel()
    @StateObject private var leftovers = LeftoversModel()
    @StateObject private var cleanup = CleanupModel()

    var body: some View {
        NavigationSplitView {
            List(selection: $section) {
                Label("Painel", systemImage: "gauge.with.dots.needle.33percent").tag(Section.overview)
                Label("Mapa do disco", systemImage: "square.grid.2x2").tag(Section.map)
                Label("Arquivos frios", systemImage: "snowflake").tag(Section.cold)
                Label("Duplicados", systemImage: "doc.on.doc").tag(Section.duplicates)
                Label("Sobras de apps", systemImage: "puzzlepiece.extension").tag(Section.leftovers)
                Label("Limpeza", systemImage: "trash").tag(Section.cleanup)
            }
            .navigationSplitViewColumnWidth(min: 160, ideal: 180)
        } detail: {
            Group {
                switch section {
                case .map: MapView(model: map)
                case .cold: ColdView(model: cold)
                case .duplicates: DuplicatesView(model: duplicates)
                case .leftovers: LeftoversView(model: leftovers)
                case .cleanup: CleanupView(model: cleanup)
                default: OverviewView(model: overview)
                }
            }
            // Textos que não encolhem pedem uma altura mínima enorme quando medidos na largura
            // mínima; sem isto, a janela inteira é empurrada para fora da tela.
            .frame(minHeight: 0, maxHeight: .infinity)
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
