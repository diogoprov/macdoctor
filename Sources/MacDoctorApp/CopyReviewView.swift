import MacDoctorActions
import MacDoctorCore
import SwiftUI

/// Escolhe qual cópia de um grupo fica e quais vão para a Lixeira. Nada vem marcado. As travas
/// são as do `TrashCopy`, as mesmas do comando `trash-copy`.
struct CopyReviewView: View {
    enum Step {
        case choosingKeep
        case comparing
        case ready(CopyPlan)
        case cannotKeep(String)
        case moving
        case done(TrashOutcome)
        case failed(String)
    }

    let group: DuplicateGroup
    /// Recebe os caminhos que saíram do lugar.
    let onMove: (Set<String>) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var step = Step.choosingKeep
    @State private var keep: String?
    @State private var leaving: Set<String> = []
    @State private var progress = ScanProgress()
    @State private var isConfirming = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("\(group.copies.count) cópias de \(fileSize(group.size))").font(.title2.bold()).accessibilityAddTraits(.isHeader)
            switch step {
            case .moving: waiting("Conferindo e mandando para a Lixeira…")
            case .done(let outcome): summary(outcome)
            case .failed(let message): Status(.bad, message); Spacer()
            default: choices
            }
            buttons
        }
        .padding(20)
        .frame(width: 620, height: 520)
        .interactiveDismissDisabled(isMoving)
        .onDisappear { if !isMoving { progress.cancel() } }
        .alert("Mandar para a Lixeira?", isPresented: $isConfirming, presenting: chosenPlan) { plan in
            Button("Mandar para a Lixeira", role: .destructive) { Task { await apply(plan) } }
            Button("Cancelar", role: .cancel) {}
        } message: { plan in
            Text("\(copies(plan.items.count)), até \(fileSize(plan.bytes)). Fica a que está em \(short(plan.keep)). "
                + (plan.items.contains(where: \.inICloud) ? "O que sincroniza com o iCloud sai também dos seus outros aparelhos." : ""))
        }
    }

    private var choices: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                Text("Qual fica?").font(.headline).accessibilityAddTraits(.isHeader)
                Picker("Qual fica?", selection: Binding(get: { keep }, set: { choose($0) })) {
                    ForEach(group.copies, id: \.path) { Text(short($0.path)).tag(Optional($0.path)) }
                }
                .pickerStyle(.radioGroup).labelsHidden()
                Divider()
                Text("Quais vão para a Lixeira?").font(.headline).accessibilityAddTraits(.isHeader)
                switch step {
                case .comparing: HStack { ProgressView().controlSize(.small); Text("Comparando o conteúdo…").foregroundStyle(.secondary) }
                case .cannotKeep(let message): Status(.attention, message)
                case .ready(let plan): candidates(plan)
                default: Text("Escolha primeiro a cópia que fica.").foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder private func candidates(_ plan: CopyPlan) -> some View {
        if plan.items.isEmpty { Text("Nenhuma das outras cópias pode ir para a Lixeira por aqui.").foregroundStyle(.secondary) }
        ForEach(plan.items, id: \.path) { item in
            Toggle(isOn: Binding(
                get: { leaving.contains(item.path) },
                set: { if $0 { leaving.insert(item.path) } else { leaving.remove(item.path) } }
            )) {
                Text(short(item.path)).fixedSize(horizontal: false, vertical: true)
            }
            if item.inICloud { Caution("Sincroniza com o iCloud: sai também dos seus outros aparelhos") }
        }
        if !plan.refused.isEmpty {
            Text("Não saem do lugar").font(.headline).padding(.top, 6).accessibilityAddTraits(.isHeader)
            ForEach(plan.refused, id: \.path) { item in
                VStack(alignment: .leading, spacing: 1) {
                    Text(short(item.path)).fixedSize(horizontal: false, vertical: true)
                    Text(item.reason).font(.caption).foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    @ViewBuilder private var buttons: some View {
        HStack {
            Spacer()
            switch step {
            case .moving, .done, .failed:
                Button("Fechar") { dismiss() }.keyboardShortcut(.cancelAction).disabled(isMoving)
            default:
                Button("Cancelar", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Mandar para a Lixeira…") { isConfirming = true }.disabled(chosenPlan == nil)
            }
        }
    }

    @ViewBuilder private func summary(_ outcome: TrashOutcome) -> some View {
        Status(outcome.failures.isEmpty ? .ok : .attention,
               "\(copies(outcome.moved.count)) na Lixeira, \(fileSize(outcome.moved.reduce(0) { $0 + $1.bytes }))")
        if let kept = outcome.moved.first?.keptPath { Text("Ficou: \(short(kept))") }
        Text("O espaço só é liberado quando você esvaziar a Lixeira. Até lá, dá para trazer tudo de volta pelo Finder.")
        if !outcome.failures.isEmpty {
            Text("Não foram movidas:").font(.headline)
            List(outcome.failures, id: \.path) { item in
                VStack(alignment: .leading) {
                    Text(short(item.path))
                    Text(item.reason).font(.caption).foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
            }
        }
        Spacer()
    }

    private func waiting(_ text: String) -> some View {
        VStack(spacing: 12) { ProgressView(); Text(text).foregroundStyle(.secondary) }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var isMoving: Bool {
        if case .moving = step { return true }
        return false
    }

    /// O plano só com as cópias marcadas; `nil` se não há nenhuma.
    private var chosenPlan: CopyPlan? {
        guard case .ready(let plan) = step, !leaving.isEmpty else { return nil }
        return plan.selecting(leaving)
    }

    private func copies(_ count: Int) -> String { count == 1 ? "1 cópia" : "\(count) cópias" }

    private func short(_ path: String) -> String { (path as NSString).abbreviatingWithTildeInPath }

    /// Trocar a que fica desmarca tudo e compara de novo.
    private func choose(_ path: String?) {
        guard let path, path != keep else { return }
        progress.cancel()
        let current = ScanProgress()
        progress = current
        keep = path
        leaving = []
        step = .comparing
        let others = group.copies.map(\.path).filter { $0 != path }
        Task {
            let result = await measure {
                Swift.Result { try TrashCopy.plan(paths: others, keep: path, excluding: .load(), progress: current) }
            }
            if current.isCancelled { return }
            switch result {
            case .loaded(.success(let plan)): step = .ready(plan)
            case .loaded(.failure(let error)): step = .cannotKeep((error as? TrashCopyError)?.message ?? error.localizedDescription)
            case .failed(let message): step = .cannotKeep(message)
            case .loading: break
            }
        }
    }

    private func apply(_ plan: CopyPlan) async {
        step = .moving
        // A lista de exclusões é relida: pode ter mudado desde a escolha.
        let result = await measure {
            Swift.Result { try TrashCopy.apply(plan, excluding: .load(), log: Trash.defaultLog()) }
        }
        switch result {
        case .loaded(.success(let outcome)):
            step = .done(outcome)
            announce("\(copies(outcome.moved.count)) na Lixeira")
        case .loaded(.failure(let error)):
            step = .failed((error as? TrashCopyError)?.message
                ?? "Interrompido: \(error.localizedDescription). Parte das cópias pode já estar na Lixeira.")
        case .failed(let message): step = .failed(message)
        case .loading: break
        }
        // Confere no disco, e não no resultado: num erro, parte pode ter saído. Usa os caminhos do
        // grupo, porque o plano pode escrever o mesmo caminho de outra forma (/tmp e /private/tmp).
        onMove(Set(group.copies.map(\.path).filter { !FileManager.default.fileExists(atPath: $0) }))
    }
}
