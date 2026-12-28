import MacDoctorCore
import SwiftUI

@MainActor
final class OverviewModel: ObservableObject {
    @Published var space: Loadable<SpaceReport> = .loading
    @Published var memory: Loadable<MemoryReport> = .loading
    @Published var disks: Loadable<DisksReport> = .loading
    @Published var battery: Loadable<BatteryReport> = .loading
    @Published var cpu: Loadable<CPUReport> = .loading
    @Published private(set) var isMeasuring = false
    private var hasMeasured = false

    func refreshIfNeeded() async {
        if !hasMeasured { await refresh() }
    }

    func refresh() async {
        guard !isMeasuring else { return }
        isMeasuring = true
        hasMeasured = true
        defer { isMeasuring = false }
        async let space = measure { try Space.report(for: URL(fileURLWithPath: "/")) }
        async let memory = measure { Memory.run() }
        async let disks = measure { try Disks.run() }
        async let battery = measure { try Battery.run() }
        async let cpu = measure { try CPU.run() }
        self.space = await space
        self.memory = await memory
        self.disks = await disks
        self.battery = await battery
        self.cpu = await cpu
    }
}

struct OverviewView: View {
    @ObservedObject var model: OverviewModel

    var body: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 300), spacing: 16, alignment: .top)], spacing: 16) {
                Card("Disco", systemImage: "internaldrive", state: model.space) { SpaceCard(report: $0) }
                Card("Memória", systemImage: "memorychip", state: model.memory) { MemoryCard(report: $0) }
                Card("Processador", systemImage: "cpu", state: model.cpu) { CPUCard(report: $0) }
                Card("Saúde dos discos", systemImage: "stethoscope", state: model.disks) { DisksCard(report: $0) }
                Card("Bateria", systemImage: "battery.100", state: model.battery) { BatteryCard(report: $0) }
            }
            .padding(20)
        }
        .navigationTitle("Painel")
        .toolbar {
            Button { Task { await model.refresh() } } label: { Label("Medir de novo", systemImage: "arrow.clockwise") }
                .disabled(model.isMeasuring)
                .help("Medir de novo")
        }
        .task { await model.refreshIfNeeded() }
    }
}

/// Situação em uma frase. O ícone e o texto dizem o mesmo que a cor.
struct Status: View {
    enum Level { case ok, attention, bad, unknown }

    let level: Level
    let text: String

    init(_ level: Level, _ text: String) {
        self.level = level
        self.text = text
    }

    var body: some View {
        Label {
            Text(text).fixedSize(horizontal: false, vertical: true)
        } icon: {
            // O texto já diz tudo; sem isto, o VoiceOver leria também o nome do símbolo.
            Group {
                switch level {
                case .ok: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                case .attention: Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                case .bad: Image(systemName: "xmark.octagon.fill").foregroundStyle(.red)
                case .unknown: Image(systemName: "questionmark.circle").foregroundStyle(.secondary)
                }
            }
            .accessibilityHidden(true)
        }
        .font(.headline)
    }
}

private struct Card<Value, Content: View>: View {
    let title: String
    let systemImage: String
    let state: Loadable<Value>
    let content: (Value) -> Content

    init(_ title: String, systemImage: String, state: Loadable<Value>, @ViewBuilder content: @escaping (Value) -> Content) {
        self.title = title
        self.systemImage = systemImage
        self.state = state
        self.content = content
    }

    var body: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 8) {
                switch state {
                case .loading:
                    HStack { ProgressView().controlSize(.small); Text("Medindo…").foregroundStyle(.secondary) }
                case .loaded(let value): content(value)
                case .failed(let message): Status(.unknown, "Não foi possível medir: \(message)")
                }
            }
            .frame(maxWidth: .infinity, minHeight: 110, alignment: .topLeading)
            .padding(8)
        } label: {
            Label(title, systemImage: systemImage).accessibilityAddTraits(.isHeader)
        }
    }
}

private struct Row: View {
    let name: String
    let value: String

    init(_ name: String, _ value: String) {
        self.name = name
        self.value = value
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(name).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            Spacer()
            Text(value).monospacedDigit()
        }
        .accessibilityElement(children: .combine)
    }
}

private struct SpaceCard: View {
    let report: SpaceReport

    var body: some View {
        let used = report.totalBytes - report.availableBytes
        Text("\(fileSize(report.availableBytes)) livres").font(.headline)
        ProgressView(value: Double(used), total: Double(max(report.totalBytes, 1)))
            .accessibilityLabel("Espaço ocupado")
        Row("Ocupado", "\(fileSize(used)) de \(fileSize(report.totalBytes))")
        Row("O macOS pode liberar sozinho", fileSize(report.purgeableBytes))
    }
}

private struct MemoryCard: View {
    let report: MemoryReport

    var body: some View {
        switch report.pressure {
        case .normal: Status(.ok, "Não está faltando memória")
        case .warning: Status(.attention, "A memória está apertada")
        case .critical: Status(.bad, "Falta memória")
        case nil: Status(.unknown, "O macOS não informou a pressão de memória")
        }
        Row("Em uso", report.usage.map { "\(memorySize($0.used)) de \(memorySize(report.physical))" } ?? "não informado")
        Row("Swap", report.swap.map { memorySize($0.used) } ?? "não informado")
        Divider()
        ForEach(report.programs.prefix(3), id: \.name) { Row($0.name, memorySize($0.bytes)) }
    }
}

private struct CPUCard: View {
    let report: CPUReport

    var body: some View {
        Text(report.busyPercent.map { "\(percent($0)) em uso" } ?? "Uso total não informado").font(.headline)
        Text("\(report.cores) núcleos; 100% nos programas = um núcleo").font(.caption).foregroundStyle(.secondary)
        Divider()
        ForEach(report.programs.prefix(4), id: \.name) { Row($0.name, percent($0.percentOfOneCore)) }
    }

    private func percent(_ value: Double) -> String { String(format: "%.0f%%", value) }
}

private struct DisksCard: View {
    let report: DisksReport

    var body: some View {
        if report.disks.isEmpty { Status(.unknown, "Nenhum disco pôde ser lido") }
        ForEach(report.disks, id: \.device) { disk in
            switch disk.condition {
            case .ok: Status(.ok, "Sem sinal de problema")
            case .attention: Status(.attention, "Sinal de desgaste ou erro: confira o backup")
            case .failing: Status(.bad, "Falhando: faça backup agora")
            case .unknown: Status(.unknown, "O disco não informa a própria saúde")
            }
            Row("Modelo", disk.model ?? disk.device)
            if let used = disk.percentageUsed { Row("Vida prevista já usada", "\(used)%") }
            if let errors = disk.mediaErrors { Row("Erros", "\(errors)") }
            if let written = disk.bytesWritten { Row("Total gravado", fileSize(written)) }
        }
        ForEach(report.unreadable, id: \.self) { Status(.unknown, "Não foi possível ler \($0)") }
    }
}

private struct BatteryCard: View {
    let report: BatteryReport

    var body: some View {
        if let battery = report.battery {
            switch battery.condition {
            case .ok: Status(.ok, "Boa, segundo o macOS")
            case .worn: Status(.attention, "Gasta: menos de 80% da carga original")
            case .service: Status(.bad, "O macOS recomenda verificar a bateria")
            case .unknown: Status(.unknown, "O macOS não informou a saúde")
            }
            Row("Capacidade máxima", battery.maximumCapacityPercent.map { "\($0)%" } ?? "não informada")
            Row("Ciclos de carga", battery.cycleCount.map(String.init) ?? "não informados")
            if let charge = battery.chargePercent { Row("Carga agora", "\(charge)%") }
        } else {
            Text("Este Mac não tem bateria.")
        }
    }
}
