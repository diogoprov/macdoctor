import Foundation
import MacDoctorCore

let usage = """
macdoctor — diagnóstico de disco do Mac (somente leitura)

USO:
  macdoctor diagnose [--rules arquivo.json] [--json]
  macdoctor scan <caminho> [--json]

O app não apaga nem move nada.
"""

func bytesString(_ n: Int64) -> String {
    ByteCountFormatter.string(fromByteCount: n, countStyle: .file)
}

func printJSON<T: Encodable>(_ value: T) {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    if let data = try? encoder.encode(value), let text = String(data: data, encoding: .utf8) {
        print(text)
    }
}

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

var args = Array(CommandLine.arguments.dropFirst())
let wantsJSON = args.contains("--json")
args.removeAll { $0 == "--json" }

switch args.first {
case "diagnose":
    var rulesFile: String?
    if let i = args.firstIndex(of: "--rules") {
        guard args.indices.contains(i + 1) else { fail("--rules exige um caminho") }
        rulesFile = args[i + 1]
    }
    let ruleSet: RuleSet
    do {
        ruleSet = try rulesFile.map { try RuleSet.load(from: URL(fileURLWithPath: $0)) }
            ?? RuleSet.bundled()
    } catch {
        fail("Falha ao carregar regras: \(error)")
    }
    let findings = Diagnose.run(rules: ruleSet)
    if wantsJSON {
        printJSON(findings)
    } else {
        for f in findings {
            print("\(bytesString(f.bytes).padding(toLength: 10, withPad: " ", startingAt: 0)) [\(f.rule.risk.rawValue)] \(f.rule.title) → \(f.rule.action.rawValue)")
            print("           \(f.resolvedPath)")
        }
        let total = findings.reduce(Int64(0)) { $0 + $1.bytes }
        print("\nTotal analisado: \(bytesString(total))")
        if findings.contains(where: { $0.unreadable > 0 }) {
            print("Aviso: alguns itens não puderam ser lidos. Conceda Acesso Total ao Disco ao Terminal e rode de novo.")
        }
    }

case "scan":
    guard args.count >= 2 else { fail(usage) }
    let url = URL(fileURLWithPath: args[1])
    guard FileManager.default.fileExists(atPath: url.path) else { fail("Caminho não existe: \(url.path)") }
    let result = Scanner.size(of: url)
    if wantsJSON {
        printJSON(result)
    } else {
        print("\(bytesString(result.bytes)) em \(result.fileCount) arquivos (\(result.unreadable) ilegíveis)")
    }

default:
    print(usage)
}
