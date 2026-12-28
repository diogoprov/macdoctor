import Darwin
import Foundation

public enum MemoryPressure: String, Codable, Sendable {
    case normal, warning, critical
}

public struct MemoryUsage: Codable, Sendable, Equatable {
    /// Memória dos programas, sem a que o macOS pode descartar.
    public let apps: Int64
    /// Memória que não pode ser comprimida nem ir para o disco.
    public let wired: Int64
    /// Espaço que a memória comprimida ocupa.
    public let compressed: Int64
    /// Cópias de arquivos do disco e memória descartável: liberadas quando for preciso.
    public let cached: Int64

    public var used: Int64 { apps + wired + compressed }
}

public struct SwapUsage: Codable, Sendable, Equatable {
    /// Tamanho atual dos arquivos de swap; o macOS os cria e remove conforme a necessidade.
    public let total: Int64
    public let used: Int64
}

/// Processos do mesmo app somados.
public struct MemoryProgram: Codable, Sendable, Equatable {
    public let name: String
    public let processes: Int
    /// Inclui o que está comprimido ou no swap, então a soma pode passar da memória do Mac.
    public let bytes: Int64
}

public struct MemoryReport: Codable, Sendable, Equatable {
    public let physical: Int64
    /// Cada medida é `nil` quando o macOS não a informa.
    public let pressure: MemoryPressure?
    public let usage: MemoryUsage?
    public let swap: SwapUsage?
    /// Do maior para o menor.
    public let programs: [MemoryProgram]
    /// Processos de outros usuários (inclusive do sistema), que só o administrador pode medir.
    public let unmeasuredProcesses: Int
}

/// Uso de memória e swap (M5). Somente leitura.
public enum Memory {
    public static func run() -> MemoryReport {
        let (processes, unmeasured) = currentProcesses()
        var swap = xsw_usage()
        return MemoryReport(
            physical: Int64(ProcessInfo.processInfo.physicalMemory),
            pressure: pressure(level: currentPressureLevel()),
            usage: currentPages().map { usage(pages: $0, pageSize: Int64(vm_kernel_page_size)) },
            swap: sysctl("vm.swapusage", into: &swap)
                ? SwapUsage(total: Int64(swap.xsu_total), used: Int64(swap.xsu_used)) : nil,
            programs: group(processes),
            unmeasuredProcesses: unmeasured)
    }

    /// Mesmos valores de `DISPATCH_MEMORYPRESSURE_*` (`dispatch/source.h`).
    static func pressure(level: Int32?) -> MemoryPressure? {
        switch level {
        case 1: return .normal
        case 2: return .warning
        case 4: return .critical
        default: return nil
        }
    }

    static func usage(pages: vm_statistics64, pageSize: Int64) -> MemoryUsage {
        let purgeable = Int64(pages.purgeable_count)
        return MemoryUsage(
            apps: max(0, Int64(pages.internal_page_count) - purgeable) * pageSize,
            wired: Int64(pages.wire_count) * pageSize,
            compressed: Int64(pages.compressor_page_count) * pageSize,
            cached: (Int64(pages.external_page_count) + purgeable) * pageSize)
    }

    /// O app mais externo do caminho (os auxiliares ficam dentro dele) ou o nome do executável.
    static func programName(_ path: String) -> String {
        let parts = path.split(separator: "/").map(String.init)
        if let app = parts.first(where: { $0.hasSuffix(".app") }) { return String(app.dropLast(4)) }
        // Executável com a versão como nome (".../claude/versions/2.1.306"): sozinho não diz nada.
        if let name = parts.last, !name.contains(where: \.isLetter) { return parts.suffix(3).joined(separator: "/") }
        return parts.last ?? path
    }

    static func group(_ processes: [(path: String, bytes: Int64)]) -> [MemoryProgram] {
        Dictionary(grouping: processes) { programName($0.path) }
            .map { MemoryProgram(name: $0.key, processes: $0.value.count, bytes: $0.value.reduce(0) { $0 + $1.bytes }) }
            .sorted { ($1.bytes, $0.name) < ($0.bytes, $1.name) }
    }

    // MARK: Leitura do sistema

    private static func sysctl<T>(_ name: String, into value: inout T) -> Bool {
        var size = MemoryLayout<T>.size
        let status = withUnsafeMutablePointer(to: &value) { sysctlbyname(name, $0, &size, nil, 0) }
        return status == 0 && size == MemoryLayout<T>.size
    }

    private static func currentPressureLevel() -> Int32? {
        var level: Int32 = 0
        return sysctl("kern.memorystatus_vm_pressure_level", into: &level) ? level : nil
    }

    private static func currentPages() -> vm_statistics64? {
        var pages = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        let status = withUnsafeMutablePointer(to: &pages) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(host, HOST_VM_INFO64, $0, &count)
            }
        }
        return status == KERN_SUCCESS ? pages : nil
    }

    private static func currentProcesses() -> (measured: [(path: String, bytes: Int64)], unmeasured: Int) {
        var pids = [pid_t](repeating: 0, count: Int(proc_listallpids(nil, 0)) + 100)
        let count = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        var measured: [(path: String, bytes: Int64)] = []
        var unmeasured = 0
        var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        for pid in pids.prefix(max(0, Int(count))) {
            var info = rusage_info_v0()
            let status = withUnsafeMutablePointer(to: &info) {
                $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                    proc_pid_rusage(pid, RUSAGE_INFO_V0, $0)
                }
            }
            if status != 0 {
                if errno == EPERM { unmeasured += 1 }  // senão, o processo já terminou
                continue
            }
            guard proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 else { continue }
            measured.append((String(cString: buffer), Int64(info.ri_phys_footprint)))
        }
        return (measured, unmeasured)
    }
}
