import Darwin
import Foundation

enum QuotaCLI: String, CaseIterable {
    case codex, agy

    func legacyPaths(home: String) -> [String] {
        var paths = ["\(home)/.local/bin/\(rawValue)"]
        if self == .codex { paths.append("\(home)/.npm-global/bin/codex") }
        paths += ["/opt/homebrew/bin/\(rawValue)", "/usr/local/bin/\(rawValue)"]
        switch self {
        case .codex:
            return paths + [
                "/Applications/Codex.app/Contents/Resources/codex",
                "/Applications/ChatGPT.app/Contents/Resources/codex",
                "/Applications/ChatGPT.app/Contents/Resources/app/bin/codex"
            ]
        case .agy:
            return paths + [
                "/Applications/Antigravity.app/Contents/Resources/bin/agy",
                "/Applications/Antigravity.app/Contents/Resources/app/bin/agy"
            ]
        }
    }
}

struct ResolvedCLI: Equatable, Sendable {
    let path: String
    let searchPath: String
}

/// Each provider owns a serial lookup queue. Manual refresh invalidates even a cached miss.
final class LocalCLIResolver: @unchecked Sendable {
    static let codex = LocalCLIResolver(.codex)
    static let agy = LocalCLIResolver(.agy)

    private let tool: QuotaCLI
    private let queue: DispatchQueue
    private let home: String
    private let environment: [String: String]
    private let legacyPaths: [String]
    private let shells: [String]
    private let shellTimeout: TimeInterval
    private var cached: (result: ResolvedCLI?, expires: TimeInterval)?

    init(_ tool: QuotaCLI, home: String = FileManager.default.homeDirectoryForCurrentUser.path,
         environment: [String: String] = ProcessInfo.processInfo.environment,
         legacyPaths: [String]? = nil, shells: [String]? = nil, shellTimeout: TimeInterval = 2) {
        self.tool = tool
        self.home = home
        self.environment = environment
        self.legacyPaths = legacyPaths ?? tool.legacyPaths(home: home)
        let userShell = environment["SHELL"] ?? getpwuid(getuid()).map { String(cString: $0.pointee.pw_shell) }
        self.shells = shells ?? (userShell == "/bin/zsh" ? ["/bin/zsh"] : [userShell, "/bin/zsh"].compactMap { $0 })
        self.shellTimeout = shellTimeout
        queue = DispatchQueue(label: "AgentGauge.resolve.\(tool.rawValue)", qos: .utility)
    }

    func invalidate() {
        queue.async { self.cached = nil }
    }

    func resolve() -> ResolvedCLI? {
        queue.sync {
            if let cached, ProcessInfo.processInfo.systemUptime < cached.expires,
               cached.result.map({ isExecutable($0.path) }) ?? true {
                return cached.result
            }
            let result = lookup()
            cached = (result, ProcessInfo.processInfo.systemUptime + (result == nil ? 30 : 300))
            return result
        }
    }

    private func isExecutable(_ path: String) -> Bool {
        var info = stat()
        return path.hasPrefix("/") && stat(path, &info) == 0 && (info.st_mode & S_IFMT) == S_IFREG
            && FileManager.default.isExecutableFile(atPath: path)
    }

    private func directories(in path: String?) -> [String] {
        (path ?? "").split(separator: ":").filter { $0.hasPrefix("/") }.map(String.init)
    }

    private func firstBinary(in directories: [String]) -> String? {
        directories.lazy.map { $0 + "/" + self.tool.rawValue }.first(where: isExecutable)
    }

    private func lookup() -> ResolvedCLI? {
        let inherited = directories(in: environment["PATH"])
        let standard = [home + "/.local/bin", home + "/.npm-global/bin", "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin", "/usr/sbin", "/sbin"]
        let known = legacyPaths.first(where: isExecutable) ?? firstBinary(in: inherited)

        func resolved(_ path: String, extra: [String] = []) -> ResolvedCLI {
            let parent = (path as NSString).deletingLastPathComponent
            var seen = Set<String>()
            let dirs = ([parent] + extra + inherited + standard).filter { seen.insert($0).inserted }
            return ResolvedCLI(path: path, searchPath: dirs.joined(separator: ":"))
        }

        // Native binaries can run immediately. An npm launcher may need Node from a different prefix.
        if let known, !usesEnvShebang(known) { return resolved(known) }
        var loginDirectories: [String] = []
        for shell in shells where isExecutable(shell) {
            if let login = loginLookup(shell: shell) {
                if let path = known ?? login.binary { return resolved(path, extra: login.directories) }
                loginDirectories += login.directories
            }
        }

        let managed = managedDirectories()
        return (known ?? firstBinary(in: managed)).map { resolved($0, extra: loginDirectories + managed) }
    }

    private func usesEnvShebang(_ path: String) -> Bool {
        guard let file = FileHandle(forReadingAtPath: path) else { return false }
        defer { try? file.close() }
        return (try? file.read(upToCount: 32))?.starts(with: "#!/usr/bin/env".utf8) == true
    }

    private func loginLookup(shell: String) -> (binary: String?, directories: [String])? {
        // A private result file keeps startup banners out of the result and avoids waiting on
        // pipes inherited by background processes started from a user's interactive profile.
        let fm = FileManager.default
        let directory = fm.temporaryDirectory.appendingPathComponent("agentgauge-lookup-" + UUID().uuidString)
        do {
            try fm.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        } catch { return nil }
        defer { try? fm.removeItem(at: directory) }
        let output = directory.appendingPathComponent("result")
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: shell)
        // The login shell loads .zprofile/.zshrc (or its equivalents). POSIX sh then searches
        // that PATH for an external executable, independently of aliases and shell syntax.
        proc.arguments = ["-lic", #"exec /bin/sh -c 'printf "%s\0%s\0" "$(command -v \#(tool.rawValue))" "$PATH" > "$AGENTGAUGE_LOOKUP_RESULT"'"#]
        var env = environment
        env["AGENTGAUGE_LOOKUP_RESULT"] = output.path
        proc.environment = env
        proc.currentDirectoryURL = URL(fileURLWithPath: home)
        proc.standardInput = FileHandle.nullDevice
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = FileHandle.nullDevice
        let done = DispatchSemaphore(value: 0)
        proc.terminationHandler = { _ in done.signal() }
        do { try proc.run() } catch { return nil }
        if done.wait(timeout: .now() + shellTimeout) == .timedOut {
            SubprocessReaper.terminateAndReap(proc, killChildrenOfScriptPID: proc.processIdentifier)
            return nil
        }
        guard proc.terminationStatus == 0, let file = FileHandle(forReadingAtPath: output.path) else { return nil }
        defer { try? file.close() }
        guard let data = try? file.read(upToCount: 65_536), data.last == 0 else { return nil }
        let fields = data.dropLast().split(separator: 0, omittingEmptySubsequences: false)
        guard fields.count == 2 else { return nil }
        let binary = String(decoding: fields[0], as: UTF8.self)
        return (isExecutable(binary) ? binary : nil, directories(in: String(decoding: fields[1], as: UTF8.self)))
    }

    private func managedDirectories() -> [String] {
        func root(_ variable: String, _ fallback: String) -> String {
            guard let path = environment[variable], path.hasPrefix("/") else { return fallback }
            return path
        }
        let data = root("XDG_DATA_HOME", home + "/.local/share")
        var dirs = [
            root("VOLTA_HOME", home + "/.volta") + "/bin",
            root("MISE_DATA_DIR", data + "/mise") + "/shims",
            root("ASDF_DATA_DIR", home + "/.asdf") + "/shims",
            root("NPM_CONFIG_PREFIX", root("npm_config_prefix", home + "/.npm-global")) + "/bin",
            root("PNPM_HOME", home + "/Library/pnpm"), data + "/pnpm"
        ]
        if let nvm = environment["NVM_BIN"], nvm.hasPrefix("/") { dirs.append(nvm) }
        if let fnm = environment["FNM_MULTISHELL_PATH"], fnm.hasPrefix("/") { dirs.append(fnm + "/bin") }
        let versions = [
            (root("NVM_DIR", home + "/.nvm") + "/versions/node", "/bin"),
            (root("FNM_DIR", home + "/Library/Application Support/fnm") + "/node-versions", "/installation/bin"),
            (data + "/fnm/node-versions", "/installation/bin")
        ]
        for (base, suffix) in versions {
            let url = URL(fileURLWithPath: base)
            guard let entries = FileManager.default.enumerator(at: url, includingPropertiesForKeys: nil,
                options: [.skipsSubdirectoryDescendants, .skipsHiddenFiles]) else { continue }
            let names = entries.prefix(64).compactMap { ($0 as? URL)?.lastPathComponent }
            for name in names.sorted(by: { $0.localizedStandardCompare($1) == .orderedDescending }) {
                dirs.append(base + "/" + name + suffix)
            }
        }
        return dirs
    }
}
