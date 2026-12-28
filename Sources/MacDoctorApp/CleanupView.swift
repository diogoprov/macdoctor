import AppKit
import MacDoctorActions
import MacDoctorCore
import SwiftUI

@MainActor
final class CleanupModel: ObservableObject {
    struct Result: Sendable {
        let findings: [Finding]
        let exclusions: Exclusions
    }

    @Published var state: Loadable<Result> = .loading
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
        state = await measure {
            let exclusions = try Exclusions.load()
            return Result(findings: Diagnose.run(rules: try .bundled(), excluding: exclusions), exclusions: exclusions)
        }
    }
}

struct CleanupView: View {
    @ObservedObject var model: CleanupModel
    @State private var reviewing: Rule?

    var body: some View {
        Group {
            switch model.state {
            case .loading:
                VStack(spacing: 12) { ProgressView(); Text("Medindo as pastas…").foregroundStyle(.secondary) }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .failed(let message):
                Status(.unknown, "Não foi possível medir: \(message)").padding()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .loaded(let result):
                list(result)
            }
        }
        .navigationTitle("Limpeza")
        .toolbar {
            Button { Task { await model.refresh() } } label: { Label("Medir de novo", systemImage: "arrow.clockwise") }
                .disabled(model.state.isLoading)
                .help("Medir de novo")
        }
        .task { await model.refreshIfNeeded() }
        .sheet(item: $reviewing) { rule in
            TrashReviewView(rule: rule) { Task { await model.refresh() } }
        }
    }

    private func list(_ result: CleanupModel.Result) -> some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 4) {
                    Text("\(fileSize(Diagnose.total(result.findings))) nas pastas analisadas").font(.title2.bold())
                    Text("É o tamanho das pastas, não o quanto dá para liberar. Nada sai do lugar sem você revisar e confirmar.")
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 4)
                if result.findings.contains(where: { $0.unreadable > 0 }) {
                    FullDiskAccessNotice(text: "Algumas pastas não puderam ser lidas por inteiro")
                }
                if !result.exclusions.problems.isEmpty {
                    Status(.attention, "\(result.exclusions.problems.count) linhas da lista de exclusões foram ignoradas por erro")
                }
            }
            Section {
                ForEach(result.findings, id: \.rule.id) { finding in
                    FindingRow(finding: finding) { reviewing = finding.rule }
                }
            }
        }
    }
}

struct FullDiskAccessNotice: View {
    let text: String

    var body: some View {
        HStack {
            Status(.attention, text)
            Spacer()
            Button("Dar Acesso Total ao Disco…") {
                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!)
            }
        }
    }
}

private struct FindingRow: View {
    let finding: Finding
    let review: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Text(fileSize(finding.bytes)).font(.headline).monospacedDigit().frame(width: 90, alignment: .trailing)
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text(finding.rule.title).font(.headline)
                    RiskBadge(rule: finding.rule)
                }
                if let note = finding.rule.note {
                    Text(note).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Text((finding.resolvedPath as NSString).abbreviatingWithTildeInPath)
                    .font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                if finding.insideRuleID != nil {
                    Text("Fica dentro de outra pasta da lista; não entra duas vezes no total.").font(.caption).foregroundStyle(.secondary)
                }
                if finding.unreadable > 0 {
                    Text("Lida só em parte: o tamanho real pode ser maior.").font(.caption).foregroundStyle(.orange)
                }
            }
            Spacer()
            VStack(alignment: .trailing) {
                if finding.rule.action == .trash {
                    Button("Revisar…", action: review).accessibilityLabel("Revisar \(finding.rule.title)")
                }
                Button("Mostrar no Finder") {
                    showInFinder(finding.resolvedPath)
                }
                .accessibilityLabel("Mostrar \(finding.rule.title) no Finder")
            }
        }
        .padding(.vertical, 6)
    }
}

private struct RiskBadge: View {
    let rule: Rule

    var body: some View {
        let (text, color): (String, Color) = switch (rule.risk, rule.action) {
        case (.regenerable, .trash): ("É recriado sozinho", .green)
        // Recriável, mas não apagando a pasta (ex.: uv): a nota diz o comando certo.
        case (.regenerable, _): ("Só pelo comando indicado", .blue)
        case (.review, _): ("Decida você", .orange)
        }
        Text(text)
            .font(.caption)
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(color.opacity(0.18), in: Capsule())
    }
}

/// Mostra o que iria para a Lixeira e só move depois da confirmação. As travas são as do
/// `MacDoctorActions`, as mesmas do comando `trash`.
private struct TrashReviewView: View {
    enum Step {
        case planning
        case ready(TrashPlan)
        case moving
        case done(TrashOutcome)
        case failed(String)
    }

    let rule: Rule
    let onChange: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var step = Step.planning
    @State private var isConfirming = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(rule.title).font(.title2.bold())
            switch step {
            case .planning: progress("Listando os itens…")
            case .moving: progress("Mandando para a Lixeira…")
            case .ready(let plan): review(plan)
            case .done(let outcome): summary(outcome)
            case .failed(let message): Status(.bad, message); Spacer()
            }
            HStack {
                Spacer()
                if case .ready(let plan) = step, !plan.items.isEmpty {
                    Button("Cancelar", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                    Button("Mandar para a Lixeira…") { isConfirming = true }
                } else {
                    Button("Fechar") { dismiss() }.keyboardShortcut(.cancelAction).disabled(isMoving)
                }
            }
        }
        .padding(20)
        .frame(width: 580, height: 480)
        .interactiveDismissDisabled(isMoving)
        .task { await makePlan() }
        .alert("Mandar para a Lixeira?", isPresented: $isConfirming, presenting: readyPlan) { plan in
            Button("Mandar para a Lixeira", role: .destructive) { Task { await apply(plan) } }
            Button("Cancelar", role: .cancel) {}
        } message: { plan in
            Text("\(itemCount(plan.items.count)), \(fileSize(plan.bytes)). Feche antes os apps que usam esta pasta. "
                + (plan.rule.risk == .review ? "Estes arquivos podem não ser recriados pelo sistema." : "O sistema recria estes arquivos quando precisar."))
        }
    }

    private var isMoving: Bool {
        if case .moving = step { return true }
        return false
    }

    private var readyPlan: TrashPlan? {
        if case .ready(let plan) = step { return plan }
        return nil
    }

    private func itemCount(_ count: Int) -> String { count == 1 ? "1 item" : "\(count) itens" }

    private func progress(_ text: String) -> some View {
        VStack(spacing: 12) { ProgressView(); Text(text).foregroundStyle(.secondary) }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder private func review(_ plan: TrashPlan) -> some View {
        if let note = rule.note { Text(note).foregroundStyle(.secondary) }
        Text(plan.items.isEmpty ? "Nada para mandar para a Lixeira." : "\(itemCount(plan.items.count)), \(fileSize(plan.bytes))").font(.headline)
        List {
            ForEach(plan.items, id: \.path) { item in
                HStack {
                    Text((item.path as NSString).lastPathComponent).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Text(fileSize(item.bytes)).monospacedDigit().foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
            }
            if !plan.skipped.isEmpty {
                Section("Ficam onde estão") {
                    ForEach(plan.skipped, id: \.path) { SkippedRow(item: $0) }
                }
            }
        }
    }

    @ViewBuilder private func summary(_ outcome: TrashOutcome) -> some View {
        Status(outcome.failures.isEmpty ? .ok : .attention,
               "\(itemCount(outcome.moved.count)) na Lixeira, \(fileSize(outcome.moved.reduce(0) { $0 + $1.bytes }))")
        Text("O espaço só é liberado quando você esvaziar a Lixeira. Até lá, dá para trazer tudo de volta pelo Finder.")
        if !outcome.failures.isEmpty {
            Text("Não foram movidos:").font(.headline)
            List(outcome.failures, id: \.path) { SkippedRow(item: $0) }
        }
        Spacer()
    }

    private func makePlan() async {
        let id = rule.id
        let result = await measure {
            Swift.Result { try Trash.plan(ruleID: id, rules: .bundled(), excluding: .load()) }
        }
        switch result {
        case .loaded(.success(let plan)): step = .ready(plan)
        case .loaded(.failure(let error)): step = .failed((error as? TrashError)?.message ?? error.localizedDescription)
        case .failed(let message): step = .failed(message)
        case .loading: break
        }
    }

    private func apply(_ plan: TrashPlan) async {
        step = .moving
        // A lista de exclusões é relida: pode ter mudado desde a revisão.
        switch await measure({ try Trash.apply(plan, excluding: .load(), log: Trash.defaultLog()) }) {
        case .loaded(let outcome): step = .done(outcome)
        case .failed(let message): step = .failed("Interrompido: \(message). Parte dos itens pode já estar na Lixeira.")
        case .loading: break
        }
        onChange()
    }
}

private struct SkippedRow: View {
    let item: SkippedItem

    var body: some View {
        VStack(alignment: .leading) {
            Text((item.path as NSString).lastPathComponent).lineLimit(1).truncationMode(.middle)
            Text(item.reason).font(.caption).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }
}
