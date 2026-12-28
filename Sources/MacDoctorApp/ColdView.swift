import MacDoctorCore
import SwiftUI

@MainActor
final class ColdModel: ObservableObject {
    struct Measurement: Sendable {
        let path: String
        let report: ColdReport
        let date: Date
    }

    static let ages = [(90, "3 meses"), (180, "6 meses"), (365, "1 ano"), (730, "2 anos")]
    static let sizes: [(Int64, String)] = [(100_000_000, "100 MB"), (500_000_000, "500 MB"), (1_000_000_000, "1 GB"), (5_000_000_000, "5 GB")]

    // Os mesmos padrões do comando `cold`.
    @Published var days = 180
    @Published var minBytes: Int64 = 500_000_000
    /// Medido com os menores limites da tela, para que trocá-los não exija medir de novo.
    @Published private(set) var measurement: Measurement?
    @Published private(set) var measuring: (path: String, progress: ScanProgress)?
    @Published private(set) var error: String?

    var report: ColdReport? {
        measurement.map { $0.report.narrowed(days: days, minBytes: minBytes, now: $0.date) }
    }

    func measureHome() {
        find(in: FileManager.default.homeDirectoryForCurrentUser.path)
    }

    func chooseFolder() {
        if let path = askForFolder() { find(in: path) }
    }

    func remeasure() {
        if let path = measurement?.path { find(in: path) }
    }

    private func find(in path: String) {
        guard measuring == nil else { return }
        let progress = ScanProgress()
        let (days, minBytes) = (Self.ages[0].0, Self.sizes[0].0)
        measuring = (path, progress)
        error = nil
        Task {
            let result = await measure {
                let folder = try realFolder(path)
                let now = Date()
                let report = try Cold.find(in: folder, days: days, minBytes: minBytes, now: now,
                                           excluding: .load(), progress: progress)
                return Measurement(path: folder.path, report: report, date: now)
            }
            measuring = nil
            // Interrompida, a busca seria parcial: a tela fica como estava.
            if progress.isCancelled { return }
            switch result {
            case .loaded(let found):
                measurement = found
                announce("Busca concluída")
            case .failed(let message): error = message
            case .loading: break
            }
        }
    }
}

struct ColdView: View {
    @ObservedObject var model: ColdModel

    var body: some View {
        Group {
            if let measuring = model.measuring {
                MeasuringView(path: measuring.path, progress: measuring.progress)
            } else if let measurement = model.measurement, let report = model.report {
                list(report, in: measurement)
            } else {
                start
            }
        }
        .navigationTitle("Arquivos frios")
        .toolbar {
            Button(action: model.chooseFolder) { Label("Escolher pasta…", systemImage: "folder") }
                .help("Procurar em outra pasta").disabled(model.measuring != nil)
            Button(action: model.remeasure) { Label("Procurar de novo", systemImage: "arrow.clockwise") }
                .help("Procurar de novo").disabled(model.measuring != nil || model.measurement == nil)
        }
    }

    private var start: some View {
        VStack(spacing: 14) {
            Image(systemName: "snowflake").font(.system(size: 40)).foregroundStyle(.secondary).accessibilityHidden(true)
            Text("Encontre arquivos grandes e sem uso").font(.title2.bold())
            Text("São candidatos a ir para o NAS ou para um disco externo. A busca só lê; nada é alterado.")
                .foregroundStyle(.secondary).multilineTextAlignment(.center)
            if let error = model.error { Status(.unknown, "Não foi possível procurar: \(error)") }
            HStack {
                Button("Procurar na minha pasta pessoal", action: model.measureHome).keyboardShortcut(.defaultAction)
                Button("Escolher outra pasta…", action: model.chooseFolder)
            }
        }
        .padding(30)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func list(_ report: ColdReport, in measurement: ColdModel.Measurement) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("\(fileSize(report.bytes)) em \(report.files.count == 1 ? "1 item" : "\(report.files.count.formatted()) itens")").font(.title2.bold()).accessibilityAddTraits(.isHeader)
            Text(folderName(measurement.path))
                .foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            HStack(spacing: 16) {
                Picker("Sem atividade há", selection: $model.days) {
                    ForEach(ColdModel.ages, id: \.0) { Text($0.1).tag($0.0) }
                }
                Picker("Com pelo menos", selection: $model.minBytes) {
                    ForEach(ColdModel.sizes, id: \.0) { Text($0.1).tag($0.0) }
                }
            }
            .fixedSize()
            if let error = model.error { Status(.unknown, "Não foi possível procurar: \(error)") }
            if report.unreadable > 0 {
                FullDiskAccessNotice(text: report.unreadable == 1 ? "1 item não pôde ser lido" : "\(report.unreadable.formatted()) itens não puderam ser lidos")
            }
            if report.excluded > 0 {
                Text("\(report.excluded) pastas da lista de exclusões foram puladas.").font(.caption).foregroundStyle(.secondary)
            }
            if report.files.isEmpty {
                Text("Nenhum arquivo com esses limites.").foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(report.files, id: \.path) { ColdRow(file: $0) }
                Text("Leituras por scripts (R, Python) não aparecem nas datas: confira antes de mover dados de análises. "
                    + "Mova juntos os arquivos que só funcionam juntos, como .shp/.dbf/.shx ou .enl/.Data.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(16)
    }
}

private struct ColdRow: View {
    let file: ColdFile

    var body: some View {
        let url = URL(fileURLWithPath: file.path)
        HStack(spacing: 12) {
            Text(fileSize(file.bytes)).font(.headline).monospacedDigit().frame(width: 90, alignment: .trailing)
            VStack(alignment: .leading, spacing: 2) {
                Text(url.lastPathComponent).lineLimit(1).truncationMode(.middle)
                Text((url.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath)
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle).help(file.path)
                let date = file.lastActivity.formatted(date: .abbreviated, time: .omitted)
                Text(file.dateSource == .lastUsed ? "Último uso em \(date)" : "Modificado em \(date); sem registro de uso depois disso")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
            Spacer()
            Button("Mostrar no Finder") { showInFinder(file.path) }
                .accessibilityLabel("Mostrar \(url.lastPathComponent) no Finder")
        }
        .padding(.vertical, 4)
    }
}
