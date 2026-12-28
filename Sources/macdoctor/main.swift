import Foundation
import MacDoctorActions
import MacDoctorCore

let usage = """
macdoctor — diagnóstico de disco do Mac

USO:
  macdoctor report [--json]                        (resumo de tudo, sem caminhos nem nomes de arquivos)
  macdoctor diagnose [--rules arquivo.json] [--json]
  macdoctor leftovers [--json]                     (possíveis sobras de apps removidos)
  macdoctor trash <id-da-regra> [--apply] [--rules arquivo.json] [--json]
                                                   (simula; --apply manda para a Lixeira)
  macdoctor rules validate [arquivo.json]          (regras do pacote por padrão)
  macdoctor scan <caminho> [--json]
  macdoctor tree <caminho> [--depth N] [--json]   (N padrão: 1)
  macdoctor dupes <caminho> [--min-size X] [--json]
                                                   (arquivos com conteúdo idêntico; padrão 1MB)
  macdoctor trash-copy <cópia>... --keep <cópia que fica> [--apply] [--json]
                                                   (simula; --apply manda para a Lixeira as cópias
                                                    idênticas à que fica)
  macdoctor cold <caminho> [--days N] [--min-size X] [--json]
                                                   (arquivos grandes sem uso; padrão: 180 dias, 500MB)
  macdoctor archive <item>... --to <pasta> [--apply] [--json]
                                                   (simula; --apply copia, confere e manda
                                                    o original para a Lixeira)
  macdoctor restore [<caminho original ou id>] [--apply] [--manifest arquivo] [--json]
                                                   (sem item: lista o que foi arquivado)
  macdoctor startup [--json]                       (o que apps instalaram para rodar sozinho)
  macdoctor memory [--json]                        (falta de memória, swap e quem mais usa)
  macdoctor cpu [--json]                           (quem está usando o processador; mede por 3 s)
  macdoctor disks [--json]                         (saúde do SSD e de outros discos)
  macdoctor battery [--json]                       (saúde da bateria)
  macdoctor space [caminho] [--json]               (volume de inicialização por padrão)
  macdoctor system [--json]                        ("Dados do Sistema"; leva alguns segundos)
  macdoctor volumes [--json]                       (discos internos, externos e de rede)

scan e tree não entram em outro volume montado dentro do caminho (como du -x).
scan, tree, cold, dupes, trash, trash-copy, archive, diagnose, leftovers e report pulam as pastas listadas em ~/.config/macdoctor/exclusions.txt
(um caminho por linha; # comenta). system não usa a lista.

Ctrl-C interrompe a medição e mostra os totais parciais.
Só trash, trash-copy, archive e restore, com --apply, mudam arquivos, e sempre com confirmação. Sem --apply,
eles só mostram o que fariam. Nada é apagado: o que sai do lugar vai para a Lixeira.
"""

func bytesString(_ n: Int64) -> String {
    ByteCountFormatter.string(fromByteCount: n, countStyle: .file)
}

func printJSON<T: Encodable>(_ value: T) {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    encoder.dateEncodingStrategy = .iso8601
    if let data = try? encoder.encode(value), let text = String(data: data, encoding: .utf8) {
        print(text)
    }
}

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

let stderrIsTerminal = isatty(STDERR_FILENO) == 1

func writeErr(_ text: String) {
    FileHandle.standardError.write(Data(text.utf8))
}

/// Roda uma medição mostrando o progresso no stderr (só num terminal, para não sujar logs).
/// O primeiro Ctrl-C interrompe a medição, que termina com os totais parciais; o segundo sai na hora.
func measuring<T>(_ work: (ScanProgress) -> T) -> (result: T, interrupted: Bool) {
    let progress = ScanProgress()
    signal(SIGINT, SIG_IGN)
    let sigint = DispatchSource.makeSignalSource(signal: SIGINT, queue: .global())
    sigint.setEventHandler {
        if progress.isCancelled { exit(130) }
        progress.cancel()
    }
    sigint.resume()

    // Fila serial: a linha de progresso nunca é escrita depois de apagada no fim.
    let ui = DispatchQueue(label: "progresso")
    // Só cria o timer num terminal: o libdispatch encerra o processo se uma fonte criada e
    // nunca ativada for liberada.
    var timer: DispatchSourceTimer?
    if stderrIsTerminal {
        let t = DispatchSource.makeTimerSource(queue: ui)
        t.schedule(deadline: .now() + 0.5, repeating: 0.5)
        t.setEventHandler {
            writeErr("\r\u{1B}[K\(bytesString(progress.bytes)) em \(progress.fileCount) arquivos… (Ctrl-C interrompe)")
        }
        t.resume()
        timer = t
    }

    let result = work(progress)

    ui.sync {
        timer?.cancel()
        if stderrIsTerminal { writeErr("\r\u{1B}[K") }
    }
    sigint.cancel()
    signal(SIGINT, SIG_DFL)
    if progress.isCancelled {
        writeErr("Interrompido: os totais abaixo são parciais.\n")
    }
    return (result, progress.isCancelled)
}

/// Num volume de rede, avisa antes de medir (no stderr, para não misturar com o JSON).
func warnIfNetwork(_ url: URL) {
    guard let volume = Volumes.info(for: url), volume.kind == .network else { return }
    writeErr("Volume de rede (\(volume.name ?? volume.path)): a medição passa pela rede e pode demorar.\n")
}

/// Lista de exclusões do usuário. Linhas com problema são avisadas no stderr e ignoradas.
func loadExclusions() -> Exclusions {
    let file = Exclusions.defaultFile()
    let exclusions: Exclusions
    do {
        exclusions = try Exclusions.load(from: file)
    } catch {
        fail("Não foi possível ler \(file.path): \(error.localizedDescription)")
    }
    for p in exclusions.problems {
        writeErr("\(file.path), linha \(p.line): \(p.reason) (\(p.text)); linha ignorada.\n")
    }
    return exclusions
}

/// Lembra, no fim do texto, que parte da pasta não foi medida.
func excludedNote(_ count: Int) -> String? {
    guard count > 0 else { return nil }
    let what = count == 1 ? "1 pasta pulada" : "\(count) pastas puladas"
    return "\(what) pela lista de exclusões (\(Exclusions.defaultFile().path)); o total não as inclui."
}

/// Pede para digitar "sim" num terminal. Sem terminal, não há como confirmar, e o comando falha.
func confirm(_ question: String) -> Bool {
    guard isatty(STDIN_FILENO) == 1 else { fail("--apply precisa de confirmação num terminal; nada foi movido.") }
    print("\(question) Digite sim para confirmar: ", terminator: "")
    fflush(stdout)
    if readLine()?.trimmingCharacters(in: .whitespaces).lowercased() == "sim" { return true }
    print("Cancelado; nada foi movido.")
    return false
}

var args = Array(CommandLine.arguments.dropFirst())
let wantsJSON = args.contains("--json")
args.removeAll { $0 == "--json" }

/// Tira `nome valor` de `args` e devolve o valor.
func takeOption(_ name: String) -> String? {
    guard let i = args.firstIndex(of: name) else { return nil }
    guard args.indices.contains(i + 1) else { fail("\(name) exige um valor") }
    let value = args[i + 1]
    args.removeSubrange(i...(i + 1))
    return value
}

/// Regras do arquivo, ou as do pacote.
func loadRules(_ file: String?) -> RuleSet {
    do {
        return try file.map { try RuleSet.load(from: URL(fileURLWithPath: $0)) } ?? RuleSet.bundled()
    } catch {
        fail("Falha ao carregar regras: \((error as? RuleError)?.message ?? error.localizedDescription)")
    }
}

switch args.first {
case "diagnose":
    let ruleSet = loadRules(takeOption("--rules"))
    let exclusions = loadExclusions()
    let findings = Diagnose.run(rules: ruleSet, excluding: exclusions)
    if wantsJSON {
        printJSON(findings)
    } else {
        for f in findings {
            print("\(bytesString(f.bytes).padding(toLength: 10, withPad: " ", startingAt: 0)) [\(f.rule.risk.rawValue)] \(f.rule.title) → \(f.rule.action.rawValue)")
            print("           \(f.resolvedPath)")
            if let outer = f.insideRuleID {
                print("           (dentro de \(outer); não entra de novo no total)")
            }
        }
        let total = Diagnose.total(findings)
        print("\nTotal analisado: \(bytesString(total))")
        if !exclusions.paths.isEmpty {
            print("Lista de exclusões ativa: \(exclusions.paths.count) pastas (\(Exclusions.defaultFile().path)).")
        }
        if findings.contains(where: { $0.unreadable > 0 }) {
            print("Aviso: alguns itens não puderam ser lidos. Conceda Acesso Total ao Disco ao Terminal e rode de novo.")
        }
    }

case "trash":
    let ruleSet = loadRules(takeOption("--rules"))
    args.removeFirst()
    let apply = args.contains("--apply")
    guard !(apply && args.contains("--dry-run")) else { fail("Use --apply ou --dry-run, não os dois.") }
    args.removeAll { $0 == "--apply" || $0 == "--dry-run" }
    guard args.count == 1, let id = args.first, !id.hasPrefix("-") else { fail(usage) }
    guard !(apply && wantsJSON) else { fail("--json só vale na simulação; as ações ficam em \(Trash.defaultLog().path).") }

    let exclusions = loadExclusions()
    let (outcome, interrupted) = measuring { progress in
        Result { try Trash.plan(ruleID: id, rules: ruleSet, excluding: exclusions, progress: progress) }
    }
    if interrupted {
        writeErr("Interrompido; nada foi movido.\n")
        exit(130)
    }
    let plan: TrashPlan
    do {
        plan = try outcome.get()
    } catch {
        fail((error as? TrashError)?.message ?? error.localizedDescription)
    }
    if wantsJSON {
        printJSON(plan)
        break
    }

    print("\(plan.rule.title) [\(plan.rule.risk.rawValue)]\n\(plan.path)")
    plan.rule.note.map { print($0) }
    print("")
    let small = plan.items.filter { $0.bytes < 1_000_000 }
    for item in plan.items where item.bytes >= 1_000_000 {
        print("\(bytesString(item.bytes).padding(toLength: 10, withPad: " ", startingAt: 0)) \((item.path as NSString).lastPathComponent)")
    }
    if !small.isEmpty {
        print("\(bytesString(small.reduce(0) { $0 + $1.bytes }).padding(toLength: 10, withPad: " ", startingAt: 0)) em \(small.count) \(small.count == 1 ? "item" : "itens") com menos de 1 MB (nomes no --json)")
    }
    for reason in Set(plan.skipped.map(\.reason)).sorted() {
        let names = plan.skipped.filter { $0.reason == reason }.map { ($0.path as NSString).lastPathComponent }
        print("Pulados (\(reason)): \(names.joined(separator: ", "))")
    }
    print("\nTotal: \(plan.items.count) itens, \(bytesString(plan.bytes))")
    if plan.items.isEmpty { break }

    guard apply else {
        print("Simulação: nada foi movido. Para mandar estes itens à Lixeira, rode de novo com --apply.")
        break
    }
    if plan.rule.risk == .review {
        print("Atenção: estes arquivos podem não ser recriados pelo sistema. Revise a lista.")
    }
    print("Feche os apps que usam esta pasta antes de continuar.")
    guard confirm("Mandar para a Lixeira?") else { break }
    do {
        let log = Trash.defaultLog()
        let result = try Trash.apply(plan, excluding: exclusions, log: log)
        print("Na Lixeira: \(result.moved.count) itens, \(bytesString(result.moved.reduce(0) { $0 + $1.bytes })). O espaço só é liberado quando você esvaziar a Lixeira.")
        print("Registro: \(log.path)")
        for f in result.failures {
            writeErr("Não movido: \(f.path) (\(f.reason))\n")
        }
        if !result.failures.isEmpty { exit(1) }
    } catch {
        fail("Interrompido por erro no registro: \(error.localizedDescription)")
    }

case "trash-copy":
    args.removeFirst()
    let apply = args.contains("--apply")
    guard !(apply && args.contains("--dry-run")) else { fail("Use --apply ou --dry-run, não os dois.") }
    args.removeAll { $0 == "--apply" || $0 == "--dry-run" }
    guard let keep = takeOption("--keep"), !keep.isEmpty, !args.isEmpty, !args.contains(where: { $0.hasPrefix("-") })
    else { fail(usage) }
    guard !(apply && wantsJSON) else { fail("--json só vale na simulação; as ações ficam em \(Trash.defaultLog().path).") }

    let exclusions = loadExclusions()
    let (planned, planInterrupted) = measuring { progress in
        Result { try TrashCopy.plan(paths: args, keep: keep, excluding: exclusions, progress: progress) }
    }
    if planInterrupted {
        writeErr("Nada foi movido.\n")
        exit(130)
    }
    let plan: CopyPlan
    do {
        plan = try planned.get()
    } catch {
        fail((error as? TrashCopyError)?.message ?? error.localizedDescription)
    }
    if wantsJSON {
        printJSON(plan)
        break
    }
    print("Fica: \(plan.keep)")
    for item in plan.items {
        print("Sai:  \(item.path) (\(bytesString(item.bytes)))")
        if item.inICloud { print("      ATENÇÃO: sincroniza com o iCloud; sai também dos seus outros aparelhos") }
    }
    for r in plan.refused { print("Recusado: \(r.path) (\(r.reason))") }
    print("\nTotal: \(plan.items.count) \(plan.items.count == 1 ? "cópia" : "cópias"), até \(bytesString(plan.bytes))")
    if plan.items.isEmpty { exit(1) }
    guard apply else {
        print("Simulação: nada foi movido. Para mandar estas cópias à Lixeira, rode de novo com --apply.")
        break
    }
    print("O conteúdo é idêntico, mas um programa pode esperar o arquivo onde ele está. Confira os caminhos.")
    guard confirm("Mandar para a Lixeira?") else { break }
    let log = Trash.defaultLog()
    let (outcome, interrupted) = measuring { progress in
        Result { try TrashCopy.apply(plan, excluding: exclusions, log: log, progress: progress) }
    }
    do {
        let result = try outcome.get()
        print("Na Lixeira: \(result.moved.count) de \(plan.items.count), \(bytesString(result.moved.reduce(0) { $0 + $1.bytes })). O espaço só é liberado quando você esvaziar a Lixeira.")
        print("Registro: \(log.path)")
        for f in result.failures { writeErr("Não movido: \(f.path) (\(f.reason))\n") }
        if interrupted { exit(130) }
        if !result.failures.isEmpty { exit(1) }
    } catch {
        fail((error as? TrashCopyError)?.message ?? "Interrompido por erro no registro: \(error.localizedDescription)")
    }

case "archive":
    args.removeFirst()
    let apply = args.contains("--apply")
    guard !(apply && args.contains("--dry-run")) else { fail("Use --apply ou --dry-run, não os dois.") }
    args.removeAll { $0 == "--apply" || $0 == "--dry-run" }
    guard let to = takeOption("--to"), !to.isEmpty, !args.isEmpty, !args.contains(where: { $0.hasPrefix("-") })
    else { fail(usage) }
    guard !(apply && wantsJSON) else { fail("--json só vale na simulação; o que foi feito fica em \(Archive.defaultManifest().path).") }

    let exclusions = loadExclusions()
    let plan: ArchivePlan
    do {
        plan = try Archive.plan(paths: args, destination: URL(fileURLWithPath: to), excluding: exclusions)
    } catch {
        fail((error as? ArchiveError)?.message ?? error.localizedDescription)
    }
    if wantsJSON {
        printJSON(plan)
        break
    }
    for item in plan.items {
        print("\(bytesString(item.bytes).padding(toLength: 10, withPad: " ", startingAt: 0)) \(item.path)")
        print("           → \(item.destination)")
        if !item.companions.isEmpty {
            print("           ATENÇÃO: só funciona junto com \(item.companions.joined(separator: ", ")), que não está na lista")
        }
        if item.inICloud { print("           ATENÇÃO: sincroniza com o iCloud") }
    }
    for r in plan.refused { print("Recusado: \(r.path) (\(r.reason))") }
    print("\nTotal: \(plan.items.count) \(plan.items.count == 1 ? "item" : "itens"), \(bytesString(plan.bytes))")
    if plan.items.isEmpty { exit(1) }
    let synced = plan.items.filter(\.inICloud).count
    if synced > 0 {
        print("""
        ATENÇÃO: \(synced) \(synced == 1 ? "item sincroniza" : "itens sincronizam") com o iCloud. Quando o original vai para a Lixeira, sai
        também do iCloud e dos seus outros aparelhos. Depois de esvaziar a Lixeira, conte só com a cópia no destino.
        """)
    }
    guard apply else {
        print("Simulação: nada foi copiado nem movido. Para arquivar, rode de novo com --apply.")
        break
    }
    print("Cada item é copiado e conferido (SHA-256); só depois o original vai para a Lixeira.")
    print("Feche os apps que usam estes arquivos antes de continuar.")
    guard confirm("Arquivar?") else { break }
    print("O contador soma leitura, cópia e conferência: chega a cerca de 3 vezes o tamanho.")
    let manifest = Archive.defaultManifest()
    let (outcome, interrupted) = measuring { progress in
        Result { try Archive.apply(plan, excluding: exclusions, manifest: manifest, progress: progress) }
    }
    do {
        let result = try outcome.get()
        for r in result.archived { print("Arquivado [\(r.id)]: \(r.originalPath)") }
        for f in result.failures { writeErr("Não arquivado: \(f.path) (\(f.reason))\n") }
        print("\nArquivados: \(result.archived.count) de \(plan.items.count), \(bytesString(result.archived.reduce(0) { $0 + $1.bytes })). O espaço só é liberado quando você esvaziar a Lixeira.")
        print("Manifesto: \(manifest.path)")
        if interrupted { exit(130) }
        if result.archived.count < plan.items.count { exit(1) }
    } catch {
        fail("Interrompido: \((error as? ArchiveError)?.message ?? error.localizedDescription)")
    }

case "restore":
    args.removeFirst()
    let apply = args.contains("--apply")
    guard !(apply && args.contains("--dry-run")) else { fail("Use --apply ou --dry-run, não os dois.") }
    args.removeAll { $0 == "--apply" || $0 == "--dry-run" }
    let manifest = takeOption("--manifest").map { URL(fileURLWithPath: $0) } ?? Archive.defaultManifest()
    guard args.count <= 1, args.first?.hasPrefix("-") != true, !(apply && wantsJSON) else { fail(usage) }
    let records: [ArchiveRecord]
    do {
        records = try Archive.records(manifest)
    } catch {
        fail("Não foi possível ler \(manifest.path): \(error.localizedDescription)")
    }
    guard let key = args.first else {
        guard !apply else { fail("Diga qual item restaurar (caminho original ou id).") }
        if wantsJSON {
            printJSON(records)
        } else if records.isEmpty {
            print("Nada arquivado em \(manifest.path).")
        } else {
            for r in records { print("[\(r.id)] \(bytesString(r.bytes).padding(toLength: 10, withPad: " ", startingAt: 0)) \(r.originalPath)\n           → \(r.archivedPath)") }
        }
        break
    }
    guard let record = Archive.lookup(key, in: records)
        ?? Archive.lookup(URL(fileURLWithPath: key).standardizedFileURL.path, in: records)
    else { fail("Não há registro de \"\(key)\" em \(manifest.path).") }
    if wantsJSON {
        printJSON(record)
        break
    }
    print("\(bytesString(record.bytes)), \(record.archivedPath)\n→ \(record.originalPath)")
    guard apply else {
        print("Simulação: nada foi copiado. Para restaurar, rode de novo com --apply.")
        break
    }
    guard confirm("Restaurar?") else { break }
    let (outcome, interrupted) = measuring { progress in
        Result { try Archive.restore(record, progress: progress) }
    }
    do {
        try outcome.get()
        print("Restaurado e conferido: \(record.originalPath)\nA cópia arquivada continua em \(record.archivedPath).")
    } catch ArchiveError.cancelled {
        print("Interrompido; nada foi restaurado.")
    } catch {
        fail((error as? ArchiveError)?.message ?? error.localizedDescription)
    }
    if interrupted { exit(130) }

case "report":
    guard args.count == 1 else { fail(usage) }
    let report = Report.run(excluding: loadExclusions()) { section in
        if stderrIsTerminal { writeErr("\r\u{1B}[Kmedindo \(section.rawValue)…") }
    }
    if stderrIsTerminal { writeErr("\r\u{1B}[K") }
    if wantsJSON {
        printJSON(report)
        break
    }
    let memorySize = { (bytes: Int64) in ByteCountFormatter.string(fromByteCount: bytes, countStyle: .memory) }
    func line(_ section: SummaryReport.Section, _ title: String, _ text: String?) {
        let label = title.padding(toLength: 17, withPad: " ", startingAt: 0)
        print("\(report.attention.contains(section) ? "!" : " ") \(label) \(text ?? "não foi possível medir; veja `macdoctor \(section.rawValue)`")")
    }
    print("Resumo do Mac (macOS \(report.macOSVersion))")
    print(report.attention.isEmpty
        ? "Nenhum sinal de problema em memória, discos ou bateria, no que pôde ser medido.\n"
        : "PRECISA DE ATENÇÃO: veja as linhas com \"!\".\n")
    line(.space, "Disco", report.space.map {
        "\(bytesString($0.availableBytes)) livres de \(bytesString($0.totalBytes)); o macOS pode liberar mais \(bytesString($0.purgeableBytes))"
    })
    line(.memory, "Memória", report.memory.map { m in
        let pressure: String
        switch m.pressure {
        case .normal: pressure = "não está faltando"
        case .warning: pressure = "apertada"
        case .critical: pressure = "falta memória"
        case nil: pressure = "pressão não informada"
        }
        return "\(pressure); em uso \(m.usedBytes.map(memorySize) ?? "não informado") de \(memorySize(m.physicalBytes)); swap \(m.swapUsedBytes.map(memorySize) ?? "não informado")"
    })
    line(.cpu, "Processador", report.cpu.map {
        "\($0.busyPercent.map { String(format: "%.0f%% em uso", $0) } ?? "uso não informado") (\($0.cores) núcleos)"
    })
    line(.disks, "Saúde dos discos", report.disks.map { r in
        var parts = r.disks.map { d -> String in
            let state: String
            switch d.condition {
            case .ok: state = "sem sinal de problema"
            case .attention: state = "sinal de desgaste ou erro, confira o backup"
            case .failing: state = "FALHANDO, faça backup agora"
            case .unknown: state = "não informa a própria saúde"
            }
            return "\(d.isInternal.map { $0 ? "interno" : "externo" } ?? "disco"): \(state)"
        }
        if r.unreadable > 0 { parts.append("não lidos: \(r.unreadable)") }
        return parts.isEmpty ? "nenhum disco pôde ser lido" : parts.joined(separator: "; ")
    })
    line(.battery, "Bateria", report.battery.map { b in
        guard b.isPresent, let condition = b.condition else { return "este Mac não tem bateria" }
        let state: String
        switch condition {
        case .ok: state = "boa"
        case .worn: state = "gasta"
        case .service: state = "o macOS recomenda verificar"
        case .unknown: state = "saúde não informada"
        }
        return "\(state); capacidade \(b.maximumCapacityPercent.map { "\($0)%" } ?? "não informada"); ciclos: \(b.cycleCount.map(String.init) ?? "não informados")"
    })
    line(.startup, "Início automático", report.startup.map {
        "\($0.items) itens; iniciam sozinhos: \($0.startAutomatically); quebrados: \($0.missing); sem assinatura reconhecida: \($0.unrecognizedSignature)"
            + ($0.unreadable > 0 ? "; não lidos: \($0.unreadable)" : "")
    })
    line(.leftovers, "Sobras de apps", report.leftovers.map {
        "\($0.folders) possíveis sobras, \(bytesString($0.bytes))" + ($0.sizeUnknown > 0 ? "; sem permissão para medir: \($0.sizeUnknown)" : "")
    })
    line(.cleanup, "Pastas analisadas", report.cleanup.map { "\(bytesString($0.totalBytes)) (não é tudo que dá para liberar)" })
    for item in report.cleanup?.items ?? [] where item.insideRuleID == nil {
        // Zero sem acesso não é "vazia": o tamanho é desconhecido.
        let size = item.isPartial && item.bytes == 0 ? "?" : bytesString(item.bytes)
        let note = !item.isPartial ? "" : item.bytes == 0 ? " (sem permissão para medir)" : " (lida só em parte)"
        print("    \(size.padding(toLength: 10, withPad: " ", startingAt: 0)) \(item.title)\(note)")
    }
    if report.cleanup?.items.contains(where: \.isPartial) == true || (report.leftovers?.sizeUnknown ?? 0) > 0 {
        print("\nAviso: nem tudo pôde ser lido. Conceda Acesso Total ao Disco ao Terminal e rode de novo.")
    }
    print("""

    Este resumo não tem caminhos nem nomes de arquivos ou programas, só os títulos das regras (que
    citam ferramentas, como Docker). Detalhes: `macdoctor` seguido de space, memory, cpu, disks,
    battery, startup, leftovers ou diagnose. "Dados do Sistema" fica de
    fora por ser demorado: `macdoctor system`.
    """)

case "startup":
    guard args.count == 1 else { fail(usage) }
    let report = Startup.run()
    if wantsJSON {
        printJSON(report)
        break
    }
    let titles: [(StartupItem.Kind, String)] = [
        (.userAgent, "Só para o seu usuário (~/Library/LaunchAgents)"),
        (.sharedAgent, "Para todos os usuários (/Library/LaunchAgents)"),
        (.daemon, "Do sistema, em geral com acesso total (/Library/LaunchDaemons)"),
    ]
    for (kind, title) in titles {
        let items = report.items.filter { $0.kind == kind }
        guard !items.isEmpty else { continue }
        print("\(title)")
        for i in items {
            var notes: [String] = []
            if i.running == true { notes.append("rodando agora") }
            notes.append(i.startsAutomatically ? "inicia sozinho" : "em horários ou sob demanda")
            switch i.signature {
            case .apple: notes.append("Apple")
            case .developer: notes.append(i.developer ?? "desenvolvedor sem nome")
            case .unidentified: notes.append("ASSINATURA NÃO RECONHECIDA")
            case .unsigned: notes.append("SEM ASSINATURA")
            case nil: break
            }
            if i.missing != nil { notes = ["NÃO EXISTE MAIS"] }
            print("  \(i.label)  [\(notes.joined(separator: "; "))]\n      \(i.missing ?? i.target)")
        }
        print("")
    }
    let missing = report.items.filter { $0.missing != nil }.count
    let unknown = report.items.filter { $0.signature == .unsigned || $0.signature == .unidentified }.count
    print("Total: \(report.items.count) itens; \(missing) apontam para algo que não existe mais; \(unknown) sem assinatura reconhecida")
    if missing > 0 {
        print("Os que não existem mais costumam ser restos de apps removidos: não rodam, mas o arquivo ficou.")
    }
    if unknown > 0 {
        print("""
        Sem assinatura reconhecida não quer dizer malicioso (ferramentas livres e apps antigos são
        assim), mas confira os que você não reconhece, sobretudo os que iniciam sozinhos.
        """)
    }
    print("""
    Esta lista não inclui os itens que os apps registram direto no macOS. Para ver todos e desativar:
    Ajustes do Sistema > Geral > Itens de Início e Extensões.
    """)
    if !report.inactive.isEmpty { print("\(report.inactive.count) arquivos sem programa definido foram ignorados; --json lista quais.") }
    for path in report.unreadable { print("Aviso: não pôde ser lido: \(path)") }

case "memory":
    guard args.count == 1 else { fail(usage) }
    let report = Memory.run()
    if wantsJSON {
        printJSON(report)
        break
    }
    let size = { (bytes: Int64) in ByteCountFormatter.string(fromByteCount: bytes, countStyle: .memory) }
    switch report.pressure {
    case .normal: print("Não está faltando memória (pressão normal).")
    case .warning: print("A MEMÓRIA ESTÁ APERTADA. Fechar os programas que mais usam deve ajudar.")
    case .critical: print("FALTA MEMÓRIA. Salve o que está aberto e feche os programas que mais usam.")
    case nil: print("O macOS não informou a pressão de memória.")
    }
    print("\nMemória do Mac: \(size(report.physical))")
    if let u = report.usage {
        print("""
          Em uso: \(size(u.used)) (programas \(size(u.apps)); reservada \(size(u.wired)); comprimida \(size(u.compressed)))
          Arquivos em cache: \(size(u.cached)) (o macOS libera quando precisa)
        """)
    } else {
        print("  O macOS não informou o uso.")
    }
    if let swap = report.swap {
        print("Swap (memória guardada no disco): \(size(swap.used)) em uso")
        if swap.used > 0, report.pressure == .normal {
            print("  Pode ser de um aperto que já passou. Com a pressão normal, não é preciso fazer nada.")
        }
    } else {
        print("O macOS não informou o swap.")
    }
    print("\nQuem mais usa:")
    for p in report.programs.prefix(10) {
        print("  \(size(p.bytes))  \(p.name)" + (p.processes > 1 ? "  (\(p.processes) processos)" : ""))
    }
    print("""

    Os valores incluem memória comprimida e no swap. Páginas abertas no Safari aparecem como
    com.apple.WebKit.WebContent, junto com as de outros apps que mostram páginas.
    """)
    if report.unmeasuredProcesses > 0 {
        print("\(report.unmeasuredProcesses) processos do sistema ou de outros usuários não puderam ser medidos sem senha de administrador.")
    }

case "disks":
    guard args.count == 1 else { fail(usage) }
    let report: DisksReport
    do {
        report = try Disks.run()
    } catch {
        fail("Erro ao consultar os discos: \(error)")
    }
    if wantsJSON {
        printJSON(report)
        break
    }
    for d in report.disks {
        var kind = [d.isSolidState.map { $0 ? "SSD" : "disco" } ?? "disco"]
        if let isInternal = d.isInternal { kind.append(isInternal ? "interno" : "externo") }
        if let size = d.sizeBytes { kind.append(bytesString(size)) }
        print("\(d.model ?? d.device) (\(d.device)) — \(kind.joined(separator: ", "))")
        switch d.condition {
        case .ok: print("  Sem sinal de problema: o disco passa no próprio teste (SMART).")
        case .attention: print("  ATENÇÃO: o disco passa no próprio teste (SMART), mas há sinal de desgaste ou erro. Confira o backup.")
        case .failing: print("  FALHANDO: o disco informa que está com defeito. Faça backup agora e procure assistência.")
        case .unknown: print("  Não dá para saber: SMART \(d.smartStatus.map { "\"\($0)\"" } ?? "não informado") (comum em discos USB).")
        }
        if let used = d.percentageUsed { print("  Vida prevista pelo fabricante já usada: \(used)%") }
        if let errors = d.mediaErrors { print("  Erros de leitura ou gravação: \(errors)") }
        if let spare = d.availableSparePercent {
            print("  Reserva para blocos com defeito: \(spare)%" + (d.spareThresholdPercent.map { " (baixa se menor que \($0)%)" } ?? ""))
        }
        if let written = d.bytesWritten { print("  Total já gravado: \(bytesString(written))") }
        if let celsius = d.temperatureCelsius { print("  Temperatura: \(celsius) °C") }
    }
    if report.disks.isEmpty { print("Nenhum disco pôde ser lido.") }
    for name in report.unreadable { print("Aviso: não foi possível ler \(name)") }
    print("""

    Um disco pode falhar sem aviso: nenhum destes números substitui o backup.
    """)

case "battery":
    guard args.count == 1 else { fail(usage) }
    let report: BatteryReport
    do {
        report = try Battery.run()
    } catch {
        fail("Erro ao consultar a bateria: \(error)")
    }
    if wantsJSON {
        printJSON(report)
        break
    }
    guard let b = report.battery else {
        print("Este Mac não tem bateria.")
        break
    }
    switch b.condition {
    case .ok: print("A bateria está boa, segundo o macOS.")
    case .worn: print("A bateria funciona, mas está gasta: guarda menos de 80% da carga original.")
    case .service: print("O macOS RECOMENDA VERIFICAR A BATERIA (\"\(b.reportedHealth ?? "")\"). Procure assistência.")
    case .unknown: print("Não dá para saber: o macOS informou \(b.reportedHealth.map { "\"\($0)\"" } ?? "nada") sobre a saúde.")
    }
    print("  Capacidade máxima: \(b.maximumCapacityPercent.map { "\($0)% da original" } ?? "não informada")")
    print("  Ciclos de carga: \(b.cycleCount.map(String.init) ?? "não informados")")
    if let charge = b.chargePercent {
        print("  Carga agora: \(charge)%" + (b.isCharging.map { $0 ? " (carregando)" : " (sem carregar)" } ?? ""))
    }
    print("""

    O limite de ciclos depende do modelo (1000 nos MacBooks recentes); a tabela da Apple está em
    https://support.apple.com/102888
    """)

case "cpu":
    guard args.count == 1 else { fail(usage) }
    if stderrIsTerminal { writeErr("Medindo por 3 segundos…\n") }
    let report: CPUReport
    do {
        report = try CPU.run()
    } catch {
        fail("Erro ao medir o uso da CPU: \(error)")
    }
    if wantsJSON {
        printJSON(report)
        break
    }
    let percent = { (value: Double) in String(format: "%.0f%%", value) }
    print("Processador em uso: \(report.busyPercent.map(percent) ?? "não informado") (\(report.cores) núcleos)")
    let shown = report.programs.filter { $0.percentOfOneCore >= 1 }.prefix(10)
    print(shown.isEmpty ? "\nNenhum programa usou CPU de forma relevante." : "\nQuem mais usa (100% = um núcleo inteiro):")
    for p in shown {
        print("  \(percent(p.percentOfOneCore))  \(p.name)" + (p.processes > 1 ? "  (\(p.processes) processos)" : ""))
    }
    print("""

    É um retrato de poucos segundos. Uso alto só é problema se continuar sem você estar rodando
    nada pesado; meça de novo mais tarde antes de concluir.
    """)

case "leftovers":
    let exclusions = loadExclusions()
    let (outcome, interrupted) = measuring { progress in
        Result { try Leftovers.run(excluding: exclusions, progress: progress) }
    }
    let report: LeftoverReport
    do {
        report = try outcome.get()
    } catch let error as Leftovers.LeftoverError {
        fail("\(error)")
    } catch {
        fail("Não foi possível ler ~/Library/Application Support: \(error.localizedDescription)")
    }
    if wantsJSON {
        printJSON(report)
    } else {
        // Pastas pequenas só em nomes; sem acesso não é "pequena", o tamanho é desconhecido.
        let small = report.leftovers.filter(\.isSmall)
        let unknown = report.leftovers.filter(\.sizeUnknown)
        for l in report.leftovers where !small.contains(l) && !l.sizeUnknown {
            let mark = l.unreadable > 0 ? "  [\(l.unreadable) ilegíveis]" : ""
            print("\(bytesString(l.bytes).padding(toLength: 10, withPad: " ", startingAt: 0)) [\(l.risk.rawValue)] \(l.name)\(mark)")
            print("           \(l.path)")
            if l.documentCount > 0 {
                print("           ATENÇÃO: tem \(l.documentCount) documento\(l.documentCount == 1 ? "" : "s") (PDF, Office...); podem ser seus")
            }
        }
        if !small.isEmpty {
            print("\nMenos de 1 MB cada (\(small.count) pastas, \(bytesString(small.reduce(0) { $0 + $1.bytes }))): \(small.map(\.name).joined(separator: ", "))")
        }
        if !unknown.isEmpty {
            print("\nTamanho desconhecido, sem permissão de leitura: \(unknown.map(\.name).joined(separator: ", "))")
            print("Para medir, conceda Acesso Total ao Disco ao Terminal e rode de novo.")
        }
        let total = report.leftovers.reduce(0) { $0 + $1.bytes }
        print("\nPossíveis sobras: \(report.leftovers.count) pastas, \(bytesString(total)) (comparadas com \(report.appCount) apps instalados)")
        if !report.doubtful.isEmpty {
            print("Em dúvida, não listadas como sobra (lembram um app ou comando instalado): \(report.doubtful.joined(separator: ", "))")
        }
        for folder in report.unreadableAppFolders {
            print("Aviso: \(folder) não pôde ser lida; apps dentro dela podem aparecer como removidos.")
        }
        print("""

        É só um indício. Confira cada pasta antes de apagar: ela pode ter dados seus, ser do
        próprio macOS, de uma ferramenta de linha de comando ou de um app instalado fora de
        /Applications e ~/Applications. Para ignorar uma pasta, use a lista de exclusões.
        """)
    }
    if interrupted { exit(130) }

case "scan":
    guard args.count >= 2 else { fail(usage) }
    let url = URL(fileURLWithPath: args[1])
    guard FileManager.default.fileExists(atPath: url.path) else { fail("Caminho não existe: \(url.path)") }
    warnIfNetwork(url)
    let exclusions = loadExclusions()
    let (result, interrupted) = measuring { Scanner.size(of: url, progress: $0, excluding: exclusions) }
    if wantsJSON {
        printJSON(result)
    } else {
        print("\(bytesString(result.bytes)) em \(result.fileCount) arquivos (\(result.unreadable) ilegíveis)")
        excludedNote(result.excluded).map { print($0) }
    }
    if interrupted { exit(130) }

case "cold":
    guard let days = Int(takeOption("--days") ?? "180"), (0...36_500).contains(days) else {
        fail("--days exige um inteiro entre 0 e 36500")
    }
    guard let minBytes = Cold.parseSize(takeOption("--min-size") ?? "500MB") else {
        fail("--min-size exige um tamanho, como 500MB ou 1.5GB")
    }
    guard args.count == 2, !args[1].hasPrefix("-") else { fail(usage) }
    guard let real = realpath(args[1], nil) else { fail("Caminho não existe: \(args[1])") }
    let url = URL(fileURLWithPath: String(cString: real))
    free(real)
    guard (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true else {
        fail("Não é uma pasta: \(url.path)")
    }
    warnIfNetwork(url)
    let exclusions = loadExclusions()
    let (report, interrupted) = measuring {
        Cold.find(in: url, days: days, minBytes: minBytes, excluding: exclusions, progress: $0)
    }
    if wantsJSON {
        printJSON(report)
    } else {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyy-MM-dd"
        for f in report.files {
            let date = format.string(from: f.lastActivity)
            let source = f.dateSource == .lastUsed ? "último uso" : "modificado"
            print("\(bytesString(f.bytes).padding(toLength: 10, withPad: " ", startingAt: 0)) \(source) \(date)  \(f.path)\(f.isPackage ? "  [pacote]" : "")")
        }
        print("\nSem atividade há \(days) dias ou mais, com \(bytesString(minBytes)) ou mais: \(report.files.count) itens, \(bytesString(report.bytes))")
        if !report.files.isEmpty {
            print("""
            "último uso" é a última abertura registrada pelo Spotlight; "modificado" só diz quando o
            arquivo mudou. Leituras por scripts (R, Python) não aparecem em nenhuma das duas datas:
            confira antes de arquivar dados usados por análises. Arquivos que só funcionam juntos (um
            shapefile .shp/.dbf/.shx, uma biblioteca do EndNote .enl/.Data) devem ser movidos juntos.
            """)
        }
        excludedNote(report.excluded).map { print($0) }
        if report.unreadable > 0 {
            print("Aviso: \(report.unreadable) itens não puderam ser lidos. Conceda Acesso Total ao Disco ao Terminal e rode de novo.")
        }
    }
    if interrupted { exit(130) }

case "dupes":
    guard let minBytes = Cold.parseSize(takeOption("--min-size") ?? "1MB") else {
        fail("--min-size exige um tamanho, como 1MB ou 1.5GB")
    }
    guard args.count == 2, !args[1].hasPrefix("-") else { fail(usage) }
    guard let real = realpath(args[1], nil) else { fail("Caminho não existe: \(args[1])") }
    let url = URL(fileURLWithPath: String(cString: real))
    free(real)
    guard (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true else {
        fail("Não é uma pasta: \(url.path)")
    }
    warnIfNetwork(url)
    let exclusions = loadExclusions()
    let (report, interrupted) = measuring {
        Duplicates.find(in: url, minBytes: minBytes, excluding: exclusions, progress: $0)
    }
    if wantsJSON {
        printJSON(report)
    } else {
        let useful = report.groups.filter { $0.reclaimableBytes > 0 }
        for g in useful {
            print("\(bytesString(g.reclaimableBytes)) a liberar: \(g.copies.count) cópias de \(bytesString(g.size))")
            for c in g.copies {
                let note = c.hardlinks > 1 ? "  [\(c.hardlinks) hardlinks]" : c.sharesSpace ? "  [clone]" : ""
                print("    \(c.path)\(note)")
            }
        }
        print("\nDuplicados com \(bytesString(minBytes)) ou mais: \(useful.count) grupos, até \(bytesString(report.reclaimableBytes)) a liberar")
        if !useful.isEmpty {
            print("""
            Confira antes de apagar: uma cópia pode ser necessária onde está (um PDF dentro da
            biblioteca do EndNote ou do Mendeley, dados de um projeto, um backup). Numa pasta
            sincronizada com o iCloud, apagar aqui apaga em todos os aparelhos. Com snapshots do
            Time Machine, o espaço pode demorar a aparecer.
            Para mandar cópias à Lixeira: macdoctor trash-copy <cópia>... --keep <cópia que fica>
            """)
        }
        let shared = report.groups.count - useful.count
        if shared > 0 {
            print("\(shared) grupos não listados já dividem o mesmo espaço no disco (clones ou hardlinks); apagar cópias deles não libera nada.")
        }
        if !report.packages.isEmpty { print("\(report.packages.count) pacotes (apps, bibliotecas do Fotos…) não foram examinados por dentro; --json lista quais.") }
        if report.onlyInCloud > 0 { print("\(report.onlyInCloud) arquivos que estão só na nuvem não foram comparados.") }
        excludedNote(report.excluded).map { print($0) }
        if report.unreadable > 0 {
            print("Aviso: \(report.unreadable) itens não puderam ser lidos. Conceda Acesso Total ao Disco ao Terminal e rode de novo.")
        }
    }
    if interrupted { exit(130) }

case "tree":
    var depth = 1
    if let i = args.firstIndex(of: "--depth") {
        guard args.indices.contains(i + 1), let n = Int(args[i + 1]), n >= 0 else {
            fail("--depth exige um inteiro >= 0")
        }
        depth = n
        args.removeSubrange(i...(i + 1))
    }
    guard args.count >= 2 else { fail(usage) }
    // realpath resolve symlinks: uma raiz que é link para pasta seria medida como vazia.
    // (Não usar URL.resolvingSymlinksInPath: ele tira o /private de /private/tmp, e o caminho
    // da raiz ficaria diferente do caminho dos filhos no JSON.)
    guard let real = realpath(args[1], nil) else { fail("Caminho não existe: \(args[1])") }
    let url = URL(fileURLWithPath: String(cString: real))
    free(real)
    var isDir: ObjCBool = false
    guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue else {
        fail("Não é uma pasta: \(url.path)")
    }
    warnIfNetwork(url)
    let exclusions = loadExclusions()
    let (root, interrupted) = measuring {
        Tree.build(at: url, depth: depth, progress: $0, excluding: exclusions)
    }
    if wantsJSON {
        printJSON(root)
    } else {
        func show(_ node: TreeNode, indent: String) {
            let label = indent.isEmpty ? url.path : node.name
            // Sem a marca, uma pasta ilegível apareceria como "Zero KB", igual a uma vazia.
            var mark = node.unreadable > 0 ? "  [\(node.unreadable) ilegíveis]" : ""
            if node.excluded > 0 { mark += "  [\(node.excluded) excluídas]" }
            print("\(bytesString(node.bytes).padding(toLength: 10, withPad: " ", startingAt: 0)) \(indent)\(label)\(mark)")
            node.children.forEach { show($0, indent: indent + "  ") }
        }
        show(root, indent: "")
        print("\n\(root.fileCount) arquivos")
        excludedNote(root.excluded).map { print($0) }
        if root.unreadable > 0 {
            print("Aviso: \(root.unreadable) itens não puderam ser lidos (os totais ficam subestimados). Conceda Acesso Total ao Disco ao Terminal e rode de novo.")
        }
    }
    if interrupted { exit(130) }

case "space":
    let url = URL(fileURLWithPath: args.count >= 2 ? args[1] : "/")
    let report: SpaceReport
    do {
        report = try Space.report(for: url)
    } catch {
        fail("Não foi possível ler o volume de \(url.path)")
    }
    if wantsJSON {
        printJSON(report)
    } else {
        print("Volume: \(report.volumeName ?? report.volumePath) (\(report.volumePath)), \(bytesString(report.totalBytes))")
        print("Livre de fato (como no df):      \(bytesString(report.availableBytes))")
        print("Disponível (como no Finder):     \(bytesString(report.availableForImportantUsageBytes))")
        print("Diferença, espaço purgeable:     \(bytesString(report.purgeableBytes))")
        print("""

        O Finder conta como disponível o espaço que o macOS pode liberar sozinho quando
        precisar, como os snapshots locais do Time Machine (marcados como purgeable no
        diskutil). O df e o du não contam esse espaço.
        """)
        if let error = report.snapshotsError {
            print("\nSnapshots locais: não foi possível listar (\(error)).")
        } else if report.localSnapshots.isEmpty {
            print("\nSnapshots locais do Time Machine: nenhum.")
        } else {
            print("\nSnapshots locais do Time Machine: \(report.localSnapshots.count) (tamanho individual não informado sem privilégio)")
            report.localSnapshots.forEach { print("  \($0)") }
        }
    }

case "system":
    let (outcome, interrupted) = measuring { progress in
        Result {
            try SystemDiagnosis.run(onArea: { path in
                writeErr("\(stderrIsTerminal ? "\r\u{1B}[K" : "")medindo \(path)…\n")
            }, progress: progress)
        }
    }
    let report: SystemReport
    do {
        report = try outcome.get()
    } catch {
        fail("Não foi possível ler o volume de inicialização: \(error)")
    }
    if wantsJSON {
        printJSON(report)
    } else {
        func line(_ bytes: Int64, _ label: String) {
            print("\(bytesString(bytes).padding(toLength: 10, withPad: " ", startingAt: 0)) \(label)")
        }
        let c = report.container
        print("Container APFS \(c.reference): \(bytesString(c.capacityBytes)), livre \(bytesString(c.freeBytes))")
        for v in c.volumes.sorted(by: { $0.bytesInUse > $1.bytesInUse }) {
            line(v.bytesInUse, "  volume \(v.name) (\(v.roles.joined(separator: ", ")))")
        }
        line(c.outsideVolumesBytes, "  fora dos volumes (uso do container − soma dos volumes)")

        print("\nVolume de dados: \(bytesString(report.dataVolumeBytes))")
        for m in report.areas {
            let mark = m.unreadable > 0 ? "  [\(m.unreadable) ilegíveis]" : ""
            line(m.bytes, "  \(m.area.title) (\(m.area.path))\(mark)")
            print("             O que é: \(m.area.what)")
            print("             Como liberar: \(m.area.howToFree ?? "sem orientação verificada.")")
        }
        line(report.unattributedBytes, "  Não atribuído")
        print("             Snapshots locais, itens sem permissão de leitura e pastas fora da lista.")
        print("             Deste total, até \(bytesString(report.space.purgeableBytes)) é espaço purgeable (ver `macdoctor space`).")

        let snaps = report.space.localSnapshots.count
        print("\nSnapshots locais do Time Machine: \(report.space.snapshotsError == nil ? "\(snaps)" : "não foi possível listar")")
        print(SystemDiagnosis.snapshotGuidance)
        print("\nO MacDoctor só mede e explica; não apaga nada fora da sua pasta pessoal.")
        if report.areas.contains(where: { $0.unreadable > 0 }) {
            print("Aviso: sem privilégio de administrador, parte do sistema não pode ser lida; esses bytes ficam em \"Não atribuído\".")
        }
    }
    if interrupted { exit(130) }

case "rules":
    guard args.count >= 2, args[1] == "validate" else { fail(usage) }
    let file: URL
    if args.count >= 3 {
        file = URL(fileURLWithPath: args[2])
    } else {
        guard let bundled = RuleSet.bundledURL else { fail(RuleError.missingResource.message) }
        file = bundled
    }
    let data: Data
    do {
        data = try Data(contentsOf: file)
    } catch {
        fail("Não foi possível ler \(file.path): \(error.localizedDescription)")
    }
    let problems = RuleSet.validate(data)
    if problems.isEmpty {
        let set = try? RuleSet.load(from: file)
        print("OK: \(set?.rules.count ?? 0) regras válidas (versão \(RuleSet.supportedVersion)) em \(file.path)")
    } else {
        print("\(problems.count) problema(s) em \(file.path):")
        problems.forEach { print("  - \($0.message)") }
        exit(1)
    }

case "volumes":
    let volumes = Volumes.list()
    if wantsJSON {
        printJSON(volumes)
    } else {
        let kinds: [VolumeInfo.Kind: String] = [.internal: "interno", .external: "externo", .network: "rede"]
        for v in volumes {
            print("\(v.name ?? v.path) (\(v.path)) — \(kinds[v.kind]!), \(v.format ?? "formato desconhecido")")
            print("  total \(bytesString(v.totalBytes)), livre \(bytesString(v.availableBytes)), ocupado \(bytesString(v.usedBytes))")
        }
        print("""

        Ocupado = total − livre. No APFS os volumes de um mesmo disco dividem o espaço, então
        isto inclui os outros volumes do disco (ver `macdoctor system` para o de inicialização).
        """)
    }

default:
    print(usage)
}
