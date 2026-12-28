import Darwin
import Foundation
import Security

/// Programa que o `launchd` inicia ou mantém rodando, descrito por um arquivo `.plist`.
public struct StartupItem: Codable, Sendable, Equatable {
    public enum Kind: String, Codable, Sendable {
        /// `~/Library/LaunchAgents`: só para este usuário.
        case userAgent
        /// `/Library/LaunchAgents`: para todos os usuários.
        case sharedAgent
        /// `/Library/LaunchDaemons`: roda sem ninguém entrar, em geral como root.
        case daemon
    }

    public enum Signature: String, Codable, Sendable {
        case apple
        /// Certificado de desenvolvedor emitido pela Apple; o nome está em `developer`.
        case developer
        /// Assinado, mas sem certificado válido da Apple (assinatura avulsa, certificado revogado…).
        case unidentified
        case unsigned
    }

    public let label: String
    public let kind: Kind
    public let plist: String
    /// O programa, ou o arquivo que um programa do sistema (`open`, `zsh`, `java`…) recebe.
    /// Se ele não recebe um arquivo (`open -b com.empresa.app`), o comando inteiro.
    public let target: String
    /// Inicia sozinho (`RunAtLoad` ou `KeepAlive`); senão, só em horários ou sob demanda.
    public let startsAutomatically: Bool
    /// O programa está em execução, mesmo que aberto de outro jeito.
    /// `nil` quando não dá para saber (ex.: script, que aparece como o interpretador).
    public let running: Bool?
    /// Caminho que o item usa e que não existe mais.
    public let missing: String?
    /// `nil` para scripts e para o que não pôde ser lido.
    public let signature: Signature?
    public let developer: String?
}

public struct StartupReport: Codable, Sendable, Equatable {
    public let items: [StartupItem]
    /// Arquivos ou pastas que não puderam ser lidos.
    public let unreadable: [String]
    /// Arquivos sem nome ou sem programa: o `launchd` não tem o que iniciar.
    public let inactive: [String]
}

/// O que apps instalaram para rodar sozinho (M5). Somente leitura.
///
/// Não inclui os itens que os próprios apps registram nos Ajustes do Sistema (`SMAppService`):
/// o macOS não oferece uma forma documentada de listá-los.
public enum Startup {
    public static func defaultFolders(
        home: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> [(URL, StartupItem.Kind)] {
        [(home.appendingPathComponent("Library/LaunchAgents"), .userAgent),
         (URL(fileURLWithPath: "/Library/LaunchAgents"), .sharedAgent),
         (URL(fileURLWithPath: "/Library/LaunchDaemons"), .daemon)]
    }

    public static func run(
        folders: [(URL, StartupItem.Kind)] = defaultFolders(),
        runningPrograms: Set<String> = currentPrograms()
    ) -> StartupReport {
        var items: [StartupItem] = []
        var unreadable: [String] = []
        var inactive: [String] = []
        for (folder, kind) in folders where exists(folder.path) != false {
            guard let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path) else {
                unreadable.append(folder.path)
                continue
            }
            for name in names.sorted() where name.hasSuffix(".plist") {
                let file = folder.appendingPathComponent(name)
                if exists(file.path) == false {  // link para um arquivo que não existe mais
                    let target = (try? FileManager.default.destinationOfSymbolicLink(atPath: file.path)) ?? file.path
                    items.append(StartupItem(
                        label: String(name.dropLast(6)), kind: kind, plist: file.path, target: target,
                        startsAutomatically: false, running: false, missing: target,
                        signature: nil, developer: nil))
                    continue
                }
                guard let data = try? Data(contentsOf: file),
                      let content = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
                else {
                    unreadable.append(file.path)
                    continue
                }
                let arguments = content["ProgramArguments"] as? [String] ?? []
                guard let label = content["Label"] as? String,
                      let program = content["Program"] as? String ?? arguments.first
                else {
                    inactive.append(file.path)
                    continue
                }
                items.append(item(label: label, kind: kind, plist: file.path, program: program,
                                  arguments: Array(arguments.dropFirst()), content: content,
                                  runningPrograms: runningPrograms))
            }
        }
        return StartupReport(items: items, unreadable: unreadable, inactive: inactive)
    }

    private static func item(
        label: String, kind: StartupItem.Kind, plist: String, program: String, arguments: [String],
        content: [String: Any], runningPrograms: Set<String>
    ) -> StartupItem {
        // Nome sem caminho (ex.: "open"): o launchd procura nas pastas padrão do sistema.
        let systemFolders = ["/usr/bin/", "/bin/", "/usr/sbin/", "/sbin/"]
        let path = program.hasPrefix("/") ? program
            : systemFolders.map { $0 + program }.first { exists($0) == true } ?? program
        // Um programa do macOS que recebe um arquivo só serve para abri-lo.
        let isSystem = systemFolders.contains { path.hasPrefix($0) }
        let given = isSystem ? arguments.first { $0.hasPrefix("/") } : nil
        let target = given ?? path
        let missing = [path, target].first { exists($0) == false }
        // `open -b com.empresa.app`: a assinatura do `open` não diz nada sobre o que ele abre.
        let isOpaque = isSystem && given == nil && !arguments.isEmpty
        let (signature, developer) = missing == nil && !isOpaque ? signature(of: target) : (nil, nil)

        var running: Bool? = false
        if missing == nil {
            let real = URL(fileURLWithPath: target).resolvingSymlinksInPath().path
            running = runningPrograms.contains(real) || runningPrograms.contains { $0.hasPrefix(real + "/") }
            // `open` e interpretadores não aparecem com o nome do que abriram.
            if running == false, isSystem, !target.hasSuffix(".app"), !arguments.isEmpty { running = nil }
        }
        let keepAlive = content["KeepAlive"]
        return StartupItem(
            label: label, kind: kind, plist: plist,
            target: isOpaque ? ([path] + arguments).joined(separator: " ") : target,
            // `KeepAlive` também pode ser um dicionário de condições.
            startsAutomatically: content["RunAtLoad"] as? Bool == true
                || keepAlive as? Bool == true || keepAlive is [String: Any],
            running: running, missing: missing, signature: signature, developer: developer)
    }

    /// `nil` se não dá para saber (sem permissão para olhar a pasta).
    private static func exists(_ path: String) -> Bool? {
        var info = stat()
        if stat(path, &info) == 0 { return true }
        return errno == ENOENT || errno == ENOTDIR ? false : nil
    }

    /// Caminhos dos programas em execução, de todos os usuários.
    public static func currentPrograms() -> Set<String> {
        var pids = [pid_t](repeating: 0, count: Int(proc_listallpids(nil, 0)) + 100)
        let count = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        var paths = Set<String>()
        var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        for pid in pids.prefix(max(0, Int(count))) where proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 {
            paths.insert(String(cString: buffer))
        }
        return paths
    }

    // MARK: Assinatura

    /// Quem assinou o programa. Confere o certificado, não cada arquivo do app (seria lento).
    static func signature(of path: String) -> (StartupItem.Signature?, String?) {
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isFolder),
              isFolder.boolValue || isMachO(path) else { return (nil, nil) }
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(URL(fileURLWithPath: path) as CFURL, [], &code) == errSecSuccess,
              let code else { return (nil, nil) }

        func matches(_ rule: String) -> OSStatus {
            var requirement: SecRequirement?
            SecRequirementCreateWithString(rule as CFString, [], &requirement)
            // Sem rede: o MacDoctor não faz conexões (PRIVACY.md).
            let flags = SecCSFlags(rawValue: kSecCSBasicValidateOnly).union(.noNetworkAccess)
            return SecStaticCodeCheckValidity(code, flags, requirement)
        }
        let status = matches("anchor apple")
        if status == errSecSuccess { return (.apple, nil) }
        if status == errSecCSUnsigned { return (.unsigned, nil) }
        guard matches("anchor apple generic") == errSecSuccess else { return (.unidentified, nil) }

        var information: CFDictionary?
        SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &information)
        let certificates = (information as? [String: Any])?[kSecCodeInfoCertificates as String] as? [SecCertificate]
        // "Developer ID Application: Empresa (ABCDE12345)"
        let name = certificates?.first.flatMap { SecCertificateCopySubjectSummary($0) as String? }
        return (.developer, name?.components(separatedBy: ": ").last)
    }

    private static func isMachO(_ path: String) -> Bool {
        guard let handle = FileHandle(forReadingAtPath: path) else { return false }
        defer { try? handle.close() }
        guard let start = try? handle.read(upToCount: 4), start.count == 4 else { return false }
        let magic = start.reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
        return [0xCFFA_EDFE, 0xCEFA_EDFE, 0xCAFE_BABE, 0xCAFE_BABF].contains(magic)
    }
}
