import Foundation

/// Resumo de todos os diagnósticos (M5). Só categorias, tamanhos e contagens: nenhum caminho,
/// nome de arquivo, programa em execução, disco ou desenvolvedor, para poder ser compartilhado.
/// Os títulos das regras do pacote aparecem e revelam ferramentas instaladas (ex.: Docker).
/// Os detalhes ficam no comando de cada seção.
public struct SummaryReport: Codable, Sendable, Equatable {
    /// O valor é o nome do comando que mostra os detalhes.
    public enum Section: String, Codable, Sendable, CaseIterable {
        case cpu, memory, disks, battery, space, cleanup = "diagnose", leftovers, startup
    }

    public struct Space: Codable, Sendable, Equatable {
        public let totalBytes: Int64
        public let availableBytes: Int64
        public let purgeableBytes: Int64
        /// `nil` se a lista não pôde ser lida.
        public let localSnapshots: Int?
    }

    public struct Cleanup: Codable, Sendable, Equatable {
        public struct Item: Codable, Sendable, Equatable {
            public let ruleID: String
            public let title: String
            public let risk: Risk
            public let bytes: Int64
            /// Já contado em outro item.
            public let insideRuleID: String?
            /// Parte da pasta, ou ela toda, não pôde ser lida: `bytes` 0 aqui não quer dizer vazia.
            public let isPartial: Bool
        }

        /// Tamanho das pastas analisadas, não o quanto dá para liberar.
        public let totalBytes: Int64
        public let items: [Item]
    }

    public struct Leftovers: Codable, Sendable, Equatable {
        public let folders: Int
        public let bytes: Int64
        /// Pastas que não abriram: não entram em `bytes`.
        public let sizeUnknown: Int
    }

    public struct Startup: Codable, Sendable, Equatable {
        public let items: Int
        public let startAutomatically: Int
        /// Apontam para algo que não existe mais.
        public let missing: Int
        /// Sem assinatura ou com assinatura que a Apple não reconhece.
        public let unrecognizedSignature: Int
        public let unreadable: Int
    }

    public struct Memory: Codable, Sendable, Equatable {
        public let physicalBytes: Int64
        public let pressure: MemoryPressure?
        public let usedBytes: Int64?
        public let swapUsedBytes: Int64?
    }

    public struct CPU: Codable, Sendable, Equatable {
        public let cores: Int
        public let busyPercent: Double?
    }

    public struct Disks: Codable, Sendable, Equatable {
        public struct Disk: Codable, Sendable, Equatable {
            public let condition: DiskHealth.Condition
            public let isInternal: Bool?
            public let percentageUsed: Int?
            public let mediaErrors: Int64?
        }

        public let disks: [Disk]
        public let unreadable: Int
    }

    public struct Battery: Codable, Sendable, Equatable {
        /// `false` num Mac sem bateria; aí os outros campos são `nil`.
        public let isPresent: Bool
        public let condition: BatteryHealth.Condition?
        public let maximumCapacityPercent: Int?
        public let cycleCount: Int?
    }

    public let date: Date
    public let macOSVersion: String
    /// Seções com sinal de problema. Só memória, discos e bateria têm um critério para isso.
    public let attention: [Section]
    /// Seções que não puderam ser medidas; o campo delas é `nil`.
    public let unavailable: [Section]
    public let cpu: CPU?
    public let memory: Memory?
    public let disks: Disks?
    public let battery: Battery?
    public let space: Space?
    public let cleanup: Cleanup?
    public let leftovers: Leftovers?
    public let startup: Startup?

    init(date: Date, macOSVersion: String, cpu: CPUReport?, memory: MemoryReport?, disks: DisksReport?,
         battery: BatteryReport?, space: SpaceReport?, findings: [Finding]?, leftovers: LeftoverReport?,
         startup: StartupReport?) {
        self.date = date
        self.macOSVersion = macOSVersion
        self.cpu = cpu.map { CPU(cores: $0.cores, busyPercent: $0.busyPercent) }
        self.memory = memory.map {
            Memory(physicalBytes: $0.physical, pressure: $0.pressure, usedBytes: $0.usage?.used, swapUsedBytes: $0.swap?.used)
        }
        self.disks = disks.map {
            Disks(disks: $0.disks.map {
                Disks.Disk(condition: $0.condition, isInternal: $0.isInternal,
                           percentageUsed: $0.percentageUsed, mediaErrors: $0.mediaErrors)
            }, unreadable: $0.unreadable.count)
        }
        self.battery = battery.map {
            Battery(isPresent: $0.battery != nil, condition: $0.battery?.condition,
                    maximumCapacityPercent: $0.battery?.maximumCapacityPercent, cycleCount: $0.battery?.cycleCount)
        }
        self.space = space.map {
            Space(totalBytes: $0.totalBytes, availableBytes: $0.availableBytes, purgeableBytes: $0.purgeableBytes,
                  localSnapshots: $0.snapshotsError == nil ? $0.localSnapshots.count : nil)
        }
        self.cleanup = findings.map {
            Cleanup(totalBytes: Diagnose.total($0), items: $0.map {
                Cleanup.Item(ruleID: $0.rule.id, title: $0.rule.title, risk: $0.rule.risk, bytes: $0.bytes,
                             insideRuleID: $0.insideRuleID, isPartial: $0.unreadable > 0)
            })
        }
        self.leftovers = leftovers.map {
            Leftovers(folders: $0.leftovers.count, bytes: $0.leftovers.reduce(0) { $0 + $1.bytes },
                      sizeUnknown: $0.leftovers.filter(\.sizeUnknown).count)
        }
        self.startup = startup.map {
            Startup(items: $0.items.count,
                    startAutomatically: $0.items.filter { $0.startsAutomatically && $0.missing == nil }.count,
                    missing: $0.items.filter { $0.missing != nil }.count,
                    unrecognizedSignature: $0.items.filter { $0.signature == .unsigned || $0.signature == .unidentified }.count,
                    unreadable: $0.unreadable.count)
        }

        var attention: [Section] = []
        if memory?.pressure == .warning || memory?.pressure == .critical { attention.append(.memory) }
        if disks?.disks.contains(where: { $0.condition == .attention || $0.condition == .failing }) == true {
            attention.append(.disks)
        }
        if battery?.battery?.condition == .worn || battery?.battery?.condition == .service { attention.append(.battery) }
        self.attention = attention

        let measured: [(Section, Bool)] = [
            (.cpu, cpu != nil), (.memory, memory != nil), (.disks, disks != nil), (.battery, battery != nil),
            (.space, space != nil), (.cleanup, findings != nil), (.leftovers, leftovers != nil), (.startup, startup != nil),
        ]
        self.unavailable = measured.filter { !$0.1 }.map(\.0)
    }
}

/// Relatório único dos diagnósticos. Somente leitura.
public enum Report {
    /// Mede uma seção por vez: a CPU vem primeiro, para o próprio MacDoctor não aparecer no
    /// uso do processador. Uma seção que falha não impede as outras.
    public static func run(excluding: Exclusions = .none, onSection: (SummaryReport.Section) -> Void = { _ in }) -> SummaryReport {
        onSection(.cpu)
        let cpu = try? CPU.run()
        onSection(.memory)
        let memory = Memory.run()
        onSection(.disks)
        let disks = try? Disks.run()
        onSection(.battery)
        let battery = try? Battery.run()
        onSection(.space)
        let space = try? Space.report(for: URL(fileURLWithPath: "/"))
        onSection(.cleanup)
        let findings = (try? RuleSet.bundled()).map { Diagnose.run(rules: $0, excluding: excluding) }
        onSection(.leftovers)
        let leftovers = try? Leftovers.run(excluding: excluding)
        onSection(.startup)
        let startup = Startup.run()

        let v = ProcessInfo.processInfo.operatingSystemVersion
        return SummaryReport(date: Date(), macOSVersion: "\(v.majorVersion).\(v.minorVersion).\(v.patchVersion)",
                             cpu: cpu, memory: memory, disks: disks, battery: battery, space: space,
                             findings: findings, leftovers: leftovers, startup: startup)
    }
}
