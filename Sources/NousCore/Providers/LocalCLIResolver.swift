import Darwin
import Foundation

public enum SubprocessEnvSanitizer {
    private static let certFileEnvKeys: Set<String> = [
        "SSL_CERT_FILE",
        "CURL_CA_BUNDLE",
        "NODE_EXTRA_CA_CERTS",
        "GRPC_DEFAULT_SSL_ROOTS_FILE_PATH",
        "REQUESTS_CA_BUNDLE",
        "PIP_CERT",
        "AWS_CA_BUNDLE",
        "GIT_SSL_CAINFO",
        "npm_config_cafile"
    ]

    private static let proxyEnvKeys: Set<String> = [
        "HTTP_PROXY", "HTTPS_PROXY", "ALL_PROXY",
        "http_proxy", "https_proxy", "all_proxy"
    ]

    /// Strips dead terminal-sandbox loopback proxies, deleted temporary CA bundle paths, and parent AI-IDE
    /// internal bootstrap variables from the current `AgentGauge.app` process before WebKit or CLI probes start.
    public static func sanitizeCurrentProcessEnvironment() {
        let current = ProcessInfo.processInfo.environment
        let cleaned = sanitizedEnvironment(from: current, stripAntigravityHostVars: true)
        for key in current.keys where cleaned[key] == nil {
            unsetenv(key)
        }
    }

    /// Produces a clean child-process environment so `agy`, `codex app-server`, and login-shell lookups
    /// never fail when `AgentGauge.app` was launched from inside an AI IDE terminal with an ephemeral proxy.
    public static func sanitizedEnvironment(
        from base: [String: String],
        stripAntigravityHostVars: Bool = true
    ) -> [String: String] {
        var result: [String: String] = [:]
        var loopbackPortReachability: [UInt16: Bool] = [:]

        for (key, value) in base {
            if stripAntigravityHostVars {
                let upper = key.uppercased()
                if upper.hasPrefix("ANTIGRAVITY_") || upper.hasPrefix("AGY_") {
                    continue
                }
            }

            if certFileEnvKeys.contains(key) {
                let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmed.isEmpty || !FileManager.default.fileExists(atPath: trimmed) {
                    continue
                }
            }

            if proxyEnvKeys.contains(key) {
                if let port = extractLoopbackPort(fromProxyURLString: value) {
                    let reachable: Bool
                    if let cached = loopbackPortReachability[port] {
                        reachable = cached
                    } else {
                        let probed = isLocalTCPPortListening(port)
                        loopbackPortReachability[port] = probed
                        reachable = probed
                    }
                    if !reachable {
                        continue
                    }
                }
            }

            result[key] = value
        }
        return result
    }

    static func extractLoopbackPort(fromProxyURLString raw: String) -> UInt16? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let candidate = trimmed.contains("://") ? trimmed : "http://\(trimmed)"
        guard let comps = URLComponents(string: candidate),
              let host = comps.host?.lowercased(),
              let portInt = comps.port,
              (1...65535).contains(portInt) else {
            return nil
        }
        guard host == "127.0.0.1" || host == "localhost" || host == "::1" else {
            return nil
        }
        return UInt16(portInt)
    }

    static func isLocalTCPPortListening(_ port: UInt16) -> Bool {
        let sock = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        guard sock >= 0 else { return false }
        defer { Darwin.close(sock) }

        let flags = fcntl(sock, F_GETFL, 0)
        if flags >= 0 {
            _ = fcntl(sock, F_SETFL, flags | O_NONBLOCK)
        }

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")

        let rc = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(sock, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        if rc == 0 { return true }
        guard errno == EINPROGRESS else { return false }

        var pfd = pollfd(fd: sock, events: Int16(POLLOUT), revents: 0)
        let pollRC = Darwin.poll(&pfd, 1, 80)
        guard pollRC > 0, (pfd.revents & Int16(POLLOUT)) != 0 else { return false }

        var soError: Int32 = 0
        var len = socklen_t(MemoryLayout<Int32>.size)
        guard getsockopt(sock, SOL_SOCKET, SO_ERROR, &soError, &len) == 0 else { return false }
        return soError == 0
    }
}

enum QuotaCLI: String, CaseIterable {
    case codex, agy

    func bundledFallbackPaths(in applications: String) -> [String] {
        guard self == .codex else { return [] }
        return ["Codex.app", "ChatGPT.app"].flatMap { app in
            let root = "\(applications)/\(app)/Contents/Resources/codex-cli"
            return [root + "/bin/codex", root + "/CodexCLI.app/Contents/MacOS/codex"]
        }
    }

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
    let codexHome: String?

    init(path: String, searchPath: String, codexHome: String? = nil) {
        self.path = path
        self.searchPath = searchPath
        self.codexHome = codexHome
    }
}

private struct LoginEnvironment {
    let binary: String?
    let directories: [String]
    let codexHome: String?
}

enum ShellLookupError: LocalizedError {
    case timedOut

    var errorDescription: String? { "读取终端 PATH 超时，请检查 shell 启动配置后刷新" }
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
    private let bundledFallbacks: [String]
    private let shells: [String]
    private let shellDeadline: @Sendable (Process) -> DispatchTime
    private var cached: (result: Result<ResolvedCLI?, ShellLookupError>, expires: TimeInterval)?

    init(_ tool: QuotaCLI, home: String = FileManager.default.homeDirectoryForCurrentUser.path,
         environment: [String: String] = SubprocessEnvSanitizer.sanitizedEnvironment(from: ProcessInfo.processInfo.environment),
         applicationsDirectory: String = "/Applications", legacyPaths: [String]? = nil, shells: [String]? = nil,
         shellDeadline: @escaping @Sendable (Process) -> DispatchTime = { _ in .now() + 2 }) {
        self.tool = tool
        self.home = home
        self.environment = environment
        self.bundledFallbacks = tool.bundledFallbackPaths(in: applicationsDirectory)
        self.legacyPaths = legacyPaths ?? tool.legacyPaths(home: home)
        let userShell = environment["SHELL"] ?? getpwuid(getuid()).map { String(cString: $0.pointee.pw_shell) }
        self.shells = shells ?? (userShell == "/bin/zsh" ? ["/bin/zsh"] : [userShell, "/bin/zsh"].compactMap { $0 })
        self.shellDeadline = shellDeadline
        queue = DispatchQueue(label: "AgentGauge.resolve.\(tool.rawValue)", qos: .utility)
    }

    func invalidate() {
        queue.async { self.cached = nil }
    }

    func resolve() throws -> ResolvedCLI? {
        try queue.sync {
            if let cached, ProcessInfo.processInfo.systemUptime < cached.expires {
                let cli = try cached.result.get()
                if cli.map({ isExecutable($0.path) }) ?? true { return cli }
            }
            let result = lookup()
            let ttl: TimeInterval = (try? result.get()) == nil ? 30 : 300
            cached = (result, ProcessInfo.processInfo.systemUptime + ttl)
            return try result.get()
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

    private func lookup() -> Result<ResolvedCLI?, ShellLookupError> {
        let inherited = directories(in: environment["PATH"])
        let standard = [home + "/.local/bin", home + "/.npm-global/bin", "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin", "/usr/sbin", "/sbin"]
        let known = legacyPaths.first(where: isExecutable) ?? firstBinary(in: inherited)

        func resolved(_ path: String, login: LoginEnvironment?, fallback: [String] = []) -> ResolvedCLI {
            let parent = (path as NSString).deletingLastPathComponent
            var seen = Set<String>()
            let dirs = ((login?.directories ?? []) + [parent] + inherited + fallback + standard).filter { seen.insert($0).inserted }
            let configured = environment["CODEX_HOME"]?.nilIfEmpty ?? login?.codexHome
            let codexHome = configured.map {
                URL(fileURLWithPath: $0, relativeTo: URL(fileURLWithPath: home, isDirectory: true)).standardizedFileURL.path
            } ?? home + "/.codex"
            return ResolvedCLI(path: path, searchPath: dirs.joined(separator: ":"), codexHome: tool == .codex ? codexHome : nil)
        }

        // Shell wrappers (including #!/bin/sh shims) can delegate to another runtime.
        // Codex also needs the terminal's account directory, even for native executables.
        if tool == .agy, let known, !isScript(known) {
            return .success(resolved(known, login: nil))
        }
        var lastLogin: LoginEnvironment?
        var timedOut = false
        for shell in shells where isExecutable(shell) {
            for mode in ["-lic", "-lc"] {
                do {
                    guard let login = try loginLookup(shell: shell, mode: mode) else { continue }
                    if let path = known ?? login.binary { return .success(resolved(path, login: login)) }
                    if lastLogin == nil { lastLogin = login }
                } catch {
                    timedOut = true
                }
            }
        }
        let managed = managedDirectories()
        if let path = known ?? firstBinary(in: managed) ?? bundledFallbacks.first(where: isExecutable) {
            return .success(resolved(path, login: lastLogin, fallback: managed))
        }
        return timedOut ? .failure(.timedOut) : .success(nil)
    }

    private func isScript(_ path: String) -> Bool {
        guard let file = FileHandle(forReadingAtPath: path) else { return false }
        defer { try? file.close() }
        return (try? file.read(upToCount: 2)) == Data("#!".utf8)
    }

    private func loginLookup(shell: String, mode: String) throws -> LoginEnvironment? {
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
        proc.arguments = [mode, #"exec /bin/sh -c 'printf "%s\0%s\0%s\0" "$(command -v \#(tool.rawValue))" "$PATH" "${CODEX_HOME:-}" > "$AGENTGAUGE_LOOKUP_RESULT"'"#]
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
        let pid = proc.processIdentifier
        let ownsGroup = pid > 1 && getpgid(pid) == pid
        if done.wait(timeout: shellDeadline(proc)) == .timedOut {
            // Foundation starts the child in its own process group on macOS. A startup
            // helper can outlive the shell, so escalate for the group even if the leader exits.
            if ownsGroup {
                kill(-pid, SIGTERM)
                let deadline = ProcessInfo.processInfo.systemUptime + 0.14
                while kill(-pid, 0) == 0, ProcessInfo.processInfo.systemUptime < deadline {
                    Thread.sleep(forTimeInterval: 0.01)
                }
                if kill(-pid, 0) == 0 { kill(-pid, SIGKILL) }
                proc.waitUntilExit()
            } else {
                SubprocessReaper.terminateAndReap(proc, killChildrenOfScriptPID: pid)
            }
            throw ShellLookupError.timedOut
        }
        guard proc.terminationStatus == 0, let file = FileHandle(forReadingAtPath: output.path) else { return nil }
        defer { try? file.close() }
        guard let data = try? file.read(upToCount: 65_536), data.last == 0 else { return nil }
        let fields = data.dropLast().split(separator: 0, omittingEmptySubsequences: false)
        guard fields.count == 3 else { return nil }
        let binary = String(decoding: fields[0], as: UTF8.self)
        return LoginEnvironment(binary: isExecutable(binary) ? binary : nil,
                                directories: directories(in: String(decoding: fields[1], as: UTF8.self)),
                                codexHome: String(decoding: fields[2], as: UTF8.self).nilIfEmpty)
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
