import Darwin
import Foundation

/// Processos do mesmo app somados.
public struct CPUProgram: Codable, Sendable, Equatable {
    public let name: String
    public let processes: Int
    /// 100 = um núcleo inteiro ocupado; passa de 100 se o programa usa vários.
    public let percentOfOneCore: Double
}

public struct CPUReport: Codable, Sendable, Equatable {
    public let cores: Int
    /// Duração da medição.
    public let seconds: Double
    /// Uso do Mac inteiro (0 a 100); `nil` se o macOS não informou.
    public let busyPercent: Double?
    /// Só os que usaram CPU durante a medição, do maior para o menor.
    /// O `ps` não lista o núcleo do macOS (`kernel_task`).
    public let programs: [CPUProgram]
}

/// Quem está usando o processador (M5). Somente leitura.
public enum CPU {
    struct ProcessID: Hashable {
        let pid: Int
        let path: String
    }

    struct UnexpectedOutput: Error, CustomStringConvertible {
        let description = "a saída do `ps` não pôde ser lida"
    }

    public static func run(seconds: Double = 3) throws -> CPUReport {
        try run(seconds: seconds) { try Space.run("/bin/ps", ["-Axo", "pid=,time=,comm="]) }
    }

    /// Compara o tempo de CPU acumulado em duas leituras. O `%cpu` do `ps` não serve:
    /// é uma média do último minuto (`man ps`).
    static func run(seconds: Double, ps: () throws -> String) throws -> CPUReport {
        let ticksBefore = currentTicks()
        let start = ProcessInfo.processInfo.systemUptime
        let before = parse(try ps())
        guard !before.isEmpty else { throw UnexpectedOutput() }
        Thread.sleep(forTimeInterval: seconds)
        let elapsed = ProcessInfo.processInfo.systemUptime - start
        let after = parse(try ps())
        return CPUReport(
            cores: ProcessInfo.processInfo.processorCount, seconds: elapsed,
            busyPercent: busyPercent(before: ticksBefore, after: currentTicks()),
            programs: programs(before: before, after: after, seconds: elapsed))
    }

    /// Linhas "pid minutos:segundos caminho"; devolve o tempo em segundos.
    static func parse(_ output: String) -> [ProcessID: Double] {
        var times: [ProcessID: Double] = [:]
        for line in output.split(separator: "\n") {
            let fields = line.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: true)
            guard fields.count == 3, let pid = Int(fields[0]) else { continue }
            let parts = fields[1].split(separator: ":").map { Double($0.replacingOccurrences(of: ",", with: ".")) }
            guard !parts.contains(nil) else { continue }
            let path = fields[2].trimmingCharacters(in: .whitespaces)
            times[ProcessID(pid: pid, path: path)] = parts.reduce(0) { $0 * 60 + ($1 ?? 0) }
        }
        return times
    }

    /// Processo que começou durante a medição conta desde o início; o que terminou não aparece.
    static func programs(before: [ProcessID: Double], after: [ProcessID: Double], seconds: Double) -> [CPUProgram] {
        let used = after.map { (name: Memory.programName($0.key.path), time: $0.value - (before[$0.key] ?? 0)) }
            .filter { $0.time > 0 }
        return Dictionary(grouping: used, by: \.name)
            .map { CPUProgram(name: $0.key, processes: $0.value.count,
                              percentOfOneCore: $0.value.reduce(0) { $0 + $1.time } / seconds * 100) }
            .sorted { ($1.percentOfOneCore, $0.name) < ($0.percentOfOneCore, $1.name) }
    }

    /// Contadores na ordem de `CPU_STATE_*`: usuário, sistema, ocioso, baixa prioridade.
    static func busyPercent(before: [UInt32]?, after: [UInt32]?) -> Double? {
        guard let before, let after else { return nil }
        let spent = zip(before, after).map { Double($1 &- $0) }
        let total = spent.reduce(0, +)
        return total > 0 ? (total - spent[Int(CPU_STATE_IDLE)]) / total * 100 : nil
    }

    private static func currentTicks() -> [UInt32]? {
        var load = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.size / MemoryLayout<integer_t>.size)
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        let status = withUnsafeMutablePointer(to: &load) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(host, HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        let t = load.cpu_ticks
        return status == KERN_SUCCESS ? [t.0, t.1, t.2, t.3] : nil
    }
}
