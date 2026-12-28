import MacDoctorCore
import SwiftUI

@MainActor
final class DuplicatesModel: ObservableObject {
    struct Measurement: Sendable {
        let path: String
        var report: DuplicateReport
    }

    static let sizes: [(Int64, String)] = [(1_000_000, "1 MB"), (10_000_000, "10 MB"), (100_000_000, "100 MB"), (1_000_000_000, "1 GB")]

    // O mesmo padrão do comando `dupes`.
    @Published var minBytes: Int64 = 1_000_000
    /// Medido com o menor limite da tela, para que trocá-lo não exija ler os arquivos de novo.
    @Published private(set) var measurement: Measurement?
    @Published private(set) var measuring: (path: String, progress: ScanProgress)?
    @Published private(set) var error: String?

    var report: DuplicateReport? { measurement?.report.narrowed(minBytes: minBytes) }

    func measureHome() {
        find(in: FileManager.default.homeDirectoryForCurrentUser.path)
    }

    func chooseFolder() {
        if let path = askForFolder() { find(in: path) }
    }

    func remeasure() {
        if let path = measurement?.path { find(in: path) }
    }

    /// Tira da lista as cópias que foram para a Lixeira, sem buscar de novo.
    func remove(_ paths: Set<String>) {
        guard let report = measurement?.report else { return }
        measurement?.report = report.removing(paths)
    }

    private func find(in path: String) {
        guard measuring == nil else { return }
        let progress = ScanProgress()
        let minBytes = Self.sizes[0].0
        measuring = (path, progress)
        error = nil
        Task {
            let result = await measure {
                let folder = try realFolder(path)
                return Measurement(path: folder.path, report: Duplicates.find(
                    in: folder, minBytes: minBytes, excluding: try .load(), progress: progress))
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

struct DuplicatesView: View {
    @ObservedObject var model: DuplicatesModel
    @State private var reviewing: DuplicateGroup?

    var body: some View {
        Group {
            if let measuring = model.measuring {
                MeasuringView(path: measuring.path, progress: measuring.progress) {
                    "\($0.fileCount.formatted()) arquivos encontrados, \(fileSize($0.bytes)) comparados"
                }
            } else if let measurement = model.measurement, let report = model.report {
                list(report, in: measurement)
            } else {
                start
            }
        }
        .navigationTitle("Duplicados")
        .sheet(item: $reviewing) { group in
            CopyReviewView(group: group, onMove: model.remove)
        }
        .toolbar {
            Button(action: model.chooseFolder) { Label("Escolher pasta…", systemImage: "folder") }
                .help("Procurar em outra pasta").disabled(model.measuring != nil)
            Button(action: model.remeasure) { Label("Procurar de novo", systemImage: "arrow.clockwise") }
                .help("Procurar de novo").disabled(model.measuring != nil || model.measurement == nil)
        }
    }

    private var start: some View {
        VStack(spacing: 14) {
            Image(systemName: "doc.on.doc").font(.system(size: 40)).foregroundStyle(.secondary).accessibilityHidden(true)
            Text("Encontre arquivos repetidos").font(.title2.bold())
            Text("Compara o conteúdo dos arquivos com 1 MB ou mais, não só o nome. A busca só lê; você decide depois o que fazer com cada grupo.")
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

    private func list(_ report: DuplicateReport, in measurement: DuplicatesModel.Measurement) -> some View {
        let useful = report.groups.filter { $0.reclaimableBytes > 0 }
        let shared = report.groups.count - useful.count
        return VStack(alignment: .leading, spacing: 10) {
            Text(useful.isEmpty ? "Nada a liberar"
                : "Até \(fileSize(report.reclaimableBytes)) a liberar em \(useful.count == 1 ? "1 grupo" : "\(useful.count.formatted()) grupos")")
                .font(.title2.bold()).accessibilityAddTraits(.isHeader)
            Text(folderName(measurement.path))
                .foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            Picker("Arquivos com pelo menos", selection: $model.minBytes) {
                ForEach(DuplicatesModel.sizes, id: \.0) { Text($0.1).tag($0.0) }
            }
            .fixedSize()
            if let error = model.error { Status(.unknown, "Não foi possível procurar: \(error)") }
            if report.unreadable > 0 {
                FullDiskAccessNotice(text: report.unreadable == 1 ? "1 item não pôde ser lido" : "\(report.unreadable.formatted()) itens não puderam ser lidos")
            }
            if useful.isEmpty {
                Text("Nenhum duplicado que libere espaço com esse limite.").foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(useful, id: \.sha256) { group in
                    Section("\(fileSize(group.reclaimableBytes)) a liberar: \(group.copies.count) cópias de \(fileSize(group.size))") {
                        ForEach(group.copies, id: \.path) { CopyRow(copy: $0) }
                        HStack {
                            Spacer()
                            Button("Revisar as \(group.copies.count) cópias…") { reviewing = group }
                                .accessibilityLabel("Revisar as \(group.copies.count) cópias de \((group.copies[0].path as NSString).lastPathComponent)")
                        }
                    }
                }
                Text("Confira antes de apagar: uma cópia pode ser necessária onde está (a biblioteca do EndNote, dados de um projeto, um backup). "
                    + "Numa pasta sincronizada com o iCloud, apagar aqui apaga em todos os aparelhos.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            let notes = notes(report, shared: shared)
            if !notes.isEmpty {
                Text(notes.joined(separator: " ")).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(16)
    }

    /// O que ficou de fora da lista e por quê.
    private func notes(_ report: DuplicateReport, shared: Int) -> [String] {
        var notes: [String] = []
        if shared > 0 { notes.append("Grupos que já dividem o mesmo espaço no disco, sem nada a liberar: \(shared.formatted()).") }
        if !report.packages.isEmpty { notes.append("Pacotes não examinados por dentro (apps, bibliotecas do Fotos…): \(report.packages.count.formatted()).") }
        if report.onlyInCloud > 0 { notes.append("Arquivos só na nuvem, não comparados: \(report.onlyInCloud.formatted()).") }
        if report.excluded > 0 { notes.append("Pastas da lista de exclusões puladas: \(report.excluded.formatted()).") }
        return notes
    }
}

extension DuplicateGroup: Identifiable {
    public var id: String { sha256 }
}

private struct CopyRow: View {
    let copy: DuplicateCopy

    var body: some View {
        let url = URL(fileURLWithPath: copy.path)
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(url.lastPathComponent).lineLimit(1).truncationMode(.middle)
                Text((url.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath)
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle).help(copy.path)
                if copy.hardlinks > 1 {
                    Caution("Tem \(copy.hardlinks) nomes no disco (hardlinks): apagar só este não libera espaço")
                } else if copy.sharesSpace {
                    Caution("Divide o espaço com outra cópia (clone): apagar só esta não libera espaço")
                }
            }
            .accessibilityElement(children: .combine)
            Spacer()
            // As cópias costumam ter o mesmo nome: o caminho é o que as distingue.
            Button("Mostrar no Finder") { showInFinder(copy.path) }
                .accessibilityLabel("Mostrar \(copy.path) no Finder")
        }
        .padding(.vertical, 2)
    }
}
