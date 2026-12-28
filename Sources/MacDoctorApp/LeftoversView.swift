import MacDoctorCore
import SwiftUI

@MainActor
final class LeftoversModel: ObservableObject {
    @Published private(set) var state: Loadable<LeftoverReport> = .loading
    private var hasMeasured = false
    private var isMeasuring = false

    func refreshIfNeeded() async {
        if !hasMeasured { await refresh() }
    }

    func refresh() async {
        guard !isMeasuring else { return }
        isMeasuring = true
        hasMeasured = true
        defer { isMeasuring = false }
        state = .loading
        state = await measure { try Leftovers.run(excluding: .load()) }
    }
}

struct LeftoversView: View {
    @ObservedObject var model: LeftoversModel
    @State private var showsSmall = false
    @State private var showsDoubtful = false

    var body: some View {
        Group {
            switch model.state {
            case .loading:
                VStack(spacing: 12) { ProgressView(); Text("Comparando com os apps instalados…").foregroundStyle(.secondary) }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .failed(let message):
                Status(.unknown, "Não foi possível procurar: \(message)").padding()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .loaded(let report):
                list(report)
            }
        }
        .navigationTitle("Sobras de apps")
        .toolbar {
            Button { Task { await model.refresh() } } label: { Label("Procurar de novo", systemImage: "arrow.clockwise") }
                .disabled(model.state.isLoading)
                .help("Procurar de novo")
        }
        .task { await model.refreshIfNeeded() }
    }

    private func list(_ report: LeftoverReport) -> some View {
        let small = report.leftovers.filter(\.isSmall)
        let unknown = report.leftovers.filter(\.sizeUnknown)
        let main = report.leftovers.filter { !$0.isSmall && !$0.sizeUnknown }
        return List {
            Section {
                VStack(alignment: .leading, spacing: 4) {
                    Text("\(fileSize(report.leftovers.reduce(0) { $0 + $1.bytes })) em \(folders(report.leftovers.count)) sem app correspondente").font(.title2.bold()).accessibilityAddTraits(.isHeader)
                    Text("É só um indício, da comparação com \(report.appCount) apps instalados. Uma pasta pode ter dados seus, ser do macOS, "
                        + "de uma ferramenta de linha de comando ou de um app instalado em outro lugar. Confira cada uma; nada é apagado aqui.")
                        .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                .padding(.vertical, 4)
                if !unknown.isEmpty || main.contains(where: { $0.unreadable > 0 }) {
                    FullDiskAccessNotice(text: "Algumas pastas não puderam ser lidas por inteiro")
                }
                ForEach(report.unreadableAppFolders, id: \.self) {
                    Status(.attention, "\($0) não pôde ser lida; apps dentro dela podem aparecer como removidos")
                }
            }
            Section {
                ForEach(main + unknown, id: \.path) { LeftoverRow(leftover: $0) }
            }
            if !small.isEmpty {
                DisclosureGroup("Menos de 1 MB cada: \(folders(small.count)), \(fileSize(small.reduce(0) { $0 + $1.bytes }))", isExpanded: $showsSmall) {
                    ForEach(small, id: \.path) { LeftoverRow(leftover: $0) }
                }
            }
            if !report.doubtful.isEmpty {
                DisclosureGroup("Em dúvida: \(folders(report.doubtful.count)) com nome parecido com o de um app ou comando instalado", isExpanded: $showsDoubtful) {
                    ForEach(report.doubtful, id: \.self) { Text($0).textSelection(.enabled) }
                }
            }
        }
    }

    private func folders(_ count: Int) -> String { count == 1 ? "1 pasta" : "\(count) pastas" }
}

private struct LeftoverRow: View {
    let leftover: Leftover

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            // Zero sem acesso não é "vazia": o tamanho é desconhecido.
            Text(leftover.sizeUnknown ? "sem acesso" : fileSize(leftover.bytes))
                .font(.headline).monospacedDigit().frame(width: 90, alignment: .trailing)
            VStack(alignment: .leading, spacing: 3) {
                Text(leftover.name).font(.headline).textSelection(.enabled)
                if leftover.documentCount > 0 {
                    Caution(leftover.documentCount == 1 ? "Tem 1 documento (PDF, Office…) que pode ser seu."
                        : "Tem \(leftover.documentCount.formatted()) documentos (PDF, Office…) que podem ser seus.")
                }
                if leftover.unreadable > 0, !leftover.sizeUnknown {
                    Caution("Lida só em parte: o tamanho real pode ser maior.")
                }
            }
            .accessibilityElement(children: .combine)
            Spacer()
            Button("Mostrar no Finder") { showInFinder(leftover.path) }
                .accessibilityLabel("Mostrar \(leftover.name) no Finder")
        }
        .padding(.vertical, 4)
    }
}
