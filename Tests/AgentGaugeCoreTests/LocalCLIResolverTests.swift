import Foundation
import os
import XCTest
@testable import AgentGaugeCore

/// Let the real wait expire as soon as the shell has installed its signal handler or started its child.
private func deadlineWhenReady(_ shell: Process, in home: URL) -> DispatchTime {
    let marker = home.appendingPathComponent("\(shell.processIdentifier).ready")
    let limit = DispatchTime.now() + 3
    while DispatchTime.now() < limit, shell.isRunning {
        if let pid = try? String(contentsOf: marker, encoding: .utf8), pid.hasSuffix("\n") {
            return .now()
        }
        Thread.sleep(forTimeInterval: 0.002)
    }
    XCTFail("Shell never reported readiness at \(marker.lastPathComponent)")
    return .now()
}

final class LocalCLIResolverTests: XCTestCase {
    private let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)

    override func setUpWithError() throws {
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: home)
    }

    private var environment: [String: String] {
        ["HOME": home.path, "ZDOTDIR": home.path, "PATH": "/usr/bin:/bin", "SHELL": "/bin/zsh"]
    }

    @discardableResult
    private func write(_ relative: String, _ contents: String, executable: Bool = false) throws -> String {
        let url = home.appendingPathComponent(relative)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try contents.write(to: url, atomically: true, encoding: .utf8)
        if executable {
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
        }
        return url.path
    }

    @discardableResult
    private func link(_ relative: String, to target: URL) throws -> String {
        let url = home.appendingPathComponent(relative)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: url, withDestinationURL: target)
        return url.path
    }

    private func assertLaunch(_ cli: ResolvedCLI, exitsWith status: Int32, file: StaticString = #filePath, line: UInt = #line) throws {
        let child = Process()
        child.executableURL = URL(fileURLWithPath: cli.path)
        child.environment = ["PATH": cli.searchPath]
        let done = DispatchSemaphore(value: 0)
        child.terminationHandler = { _ in done.signal() }
        try child.run()
        guard done.wait(timeout: .now() + 3) == .success else {
            SubprocessReaper.terminateAndReap(child)
            return XCTFail("CLI did not exit", file: file, line: line)
        }
        XCTAssertEqual(child.terminationStatus, status, file: file, line: line)
    }

    private func assertRecordedProcessesReaped(count: Int, file: StaticString = #filePath, line: UInt = #line) throws {
        let markers = try FileManager.default.contentsOfDirectory(at: home, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "ready" }
        XCTAssertEqual(markers.count, count, file: file, line: line)
        for marker in markers {
            let text = try String(contentsOf: marker, encoding: .utf8)
            let pid = try XCTUnwrap(pid_t(text.trimmingCharacters(in: .whitespacesAndNewlines)), file: file, line: line)
            let limit = DispatchTime.now() + .milliseconds(500)
            while kill(pid, 0) == 0, DispatchTime.now() < limit { Thread.sleep(forTimeInterval: 0.005) }
            let result = kill(pid, 0)
            let error = errno
            XCTAssertEqual(result, -1, "Process \(pid) survived the timeout", file: file, line: line)
            XCTAssertEqual(error, ESRCH, file: file, line: line)
        }
    }

    func testBundledCodexFallbackAndShellPrecedence() throws {
        let apps = home.path + "/Applications"
        let root = "Applications/ChatGPT.app/Contents/Resources/codex-cli/"
        let nested = try write(root + "CodexCLI.app/Contents/MacOS/codex", "#!/bin/sh\n", executable: true)
        let resolver = LocalCLIResolver(.codex, home: home.path, environment: environment,
                                        applicationsDirectory: apps, legacyPaths: [])
        XCTAssertEqual(try resolver.resolve()?.path, nested)
        let launcher = try write(root + "bin/codex", "#!/bin/sh\n", executable: true)
        resolver.invalidate()
        XCTAssertEqual(try resolver.resolve()?.path, launcher)
        let dedicated = try write("Applications/Codex.app/Contents/Resources/codex-cli/bin/codex", "#!/bin/sh\n", executable: true)
        resolver.invalidate()
        XCTAssertEqual(try resolver.resolve()?.path, dedicated)
        try write(".zprofile", #"export PATH="$HOME/bin:/usr/bin:/bin""#)
        let terminal = try write("bin/codex", "#!/bin/sh\n", executable: true)
        resolver.invalidate()
        XCTAssertEqual(try resolver.resolve()?.path, terminal)
    }

    func testOriginalCandidateWinsForBothTools() throws {
        for tool in QuotaCLI.allCases {
            let path = try write(".local/bin/" + tool.rawValue, "#!/bin/sh\n", executable: true)
            try write("other/" + tool.rawValue, "#!/bin/sh\n", executable: true)
            var env = environment
            env["PATH"] = home.path + "/other"
            let resolver = LocalCLIResolver(tool, home: home.path, environment: env, applicationsDirectory: home.path + "/Applications")
            XCTAssertEqual(try resolver.resolve()?.path, path)
        }
    }

    func testLoginProfileAndInteractiveRCResolveAndLaunchWithRuntimePath() throws {
        try write(".zprofile", #"export PATH="$HOME/profile tools:/usr/bin:/bin""#)
        try write(".zshrc", #"""
            echo 'shell startup banner'
            export PATH="$HOME/interactive tools:$HOME/runtime:$PATH"
            echo lookup >> "$HOME/calls"
            """#)
        try link("runtime/gauge-runtime", to: URL(fileURLWithPath: "/bin/sh"))
        let wrapper = try cliFixture("env-wrapper")

        for tool in QuotaCLI.allCases {
            let directory = tool == .codex ? "profile tools" : "interactive tools"
            let path = try link(directory + "/" + tool.rawValue, to: wrapper)
            let resolver = LocalCLIResolver(tool, home: home.path, environment: environment, applicationsDirectory: home.path + "/Applications", legacyPaths: [])
            let match = try XCTUnwrap(try resolver.resolve())
            XCTAssertEqual(match.path, path)
            XCTAssertEqual(try resolver.resolve(), match)

            try assertLaunch(match, exitsWith: 42)
        }
        let calls = try String(contentsOf: home.appendingPathComponent("calls"), encoding: .utf8)
        XCTAssertEqual(calls.components(separatedBy: "lookup\n").count - 1, 2)
    }

    func testMissingToolsStayNilUntilRefreshAfterInstall() throws {
        try write(".zprofile", #"export PATH="$HOME/new:/usr/bin:/bin""#)
        for tool in QuotaCLI.allCases {
            let name = "new/" + tool.rawValue
            let resolver = LocalCLIResolver(tool, home: home.path, environment: environment, applicationsDirectory: home.path + "/Applications", legacyPaths: [])
            XCTAssertNil(try resolver.resolve())
            try write(name, "#!/bin/sh\n")
            resolver.invalidate()
            XCTAssertNil(try resolver.resolve(), "Files without execute permission are misses")
            let path = try write(name, "#!/bin/sh\n", executable: true)
            XCTAssertNil(try resolver.resolve(), "A cached miss should not spawn another shell")
            resolver.invalidate()
            XCTAssertEqual(try resolver.resolve()?.path, path)
        }
    }

    func testSlowInteractiveStartupFallsBackToLoginProfileAndReapsDescendants() throws {
        try write(".zprofile", #"export PATH="$HOME/custom:/usr/bin:/bin""#)
        try write(".zshrc", #"/bin/sh "$HOME/slow-init" "$$""#)
        try write("slow-init", #"""
            /bin/sleep 10 &
            echo $! > "$HOME/$1.ready"
            wait
            """#)
        for tool in QuotaCLI.allCases {
            let expected = try write("custom/" + tool.rawValue, "#!/bin/sh\n", executable: true)
            let resolver = LocalCLIResolver(tool, home: home.path, environment: environment, applicationsDirectory: home.path + "/Applications", legacyPaths: [],
                                           shellDeadline: { [home] shell in
                shell.arguments?.first == "-lic" ? deadlineWhenReady(shell, in: home) : .now() + 2
            })
            XCTAssertEqual(try resolver.resolve()?.path, expected)
        }
        try assertRecordedProcessesReaped(count: QuotaCLI.allCases.count)
    }

    func testShellWrappersUseTerminalRuntimeOrderEvenAtLegacyPaths() throws {
        try write(".zshrc", #"export PATH="$HOME/runtime:$HOME/.local/bin:/usr/bin:/bin""#)
        try link("runtime/gauge-runtime", to: URL(fileURLWithPath: "/usr/bin/true"))
        try link(".local/bin/gauge-runtime", to: URL(fileURLWithPath: "/usr/bin/false"))
        let wrapper = try cliFixture("sh-wrapper")
        for tool in QuotaCLI.allCases {
            let expected = try link(".local/bin/" + tool.rawValue, to: wrapper)
            let resolver = LocalCLIResolver(tool, home: home.path, environment: environment, applicationsDirectory: home.path + "/Applications")
            let match = try XCTUnwrap(try resolver.resolve())
            XCTAssertEqual(match.path, expected)
            try assertLaunch(match, exitsWith: 0)
        }
    }

    func testCodexUsesOneAccountDirectoryForRPCBadgeAndCache() async throws {
        try write(".zprofile", #"export CODEX_HOME="$HOME/account one""#)
        let claims = Data(#"{"email":"fixture@example.test","https://api.openai.com/auth":{"chatgpt_plan_type":"plus"}}"#.utf8).base64EncodedString()
        let auth = #"{"tokens":{"id_token":"fixture.\#(claims).fixture"}}"#
        try write("account one/auth.json", auth)
        try write("account two/auth.json", auth) // Same metadata, but the stub rejects this session.
        let wrapper = try link(".local/bin/codex", to: cliFixture("codex-app-server"))
        try write("account one/authorized", "")

        let first = LocalCLIResolver(.codex, home: home.path, environment: environment, applicationsDirectory: home.path + "/Applications", legacyPaths: [wrapper])
        let good = await CodexProvider(resolver: first).fetchSnapshot()
        XCTAssertEqual(good.remainingPercent, 88)
        XCTAssertEqual(good.accountEmail, "fixture@example.test")
        XCTAssertEqual(good.planTier, "ChatGPT Plus")

        var env = environment
        env["CODEX_HOME"] = home.appendingPathComponent("account two").path
        let second = LocalCLIResolver(.codex, home: home.path, environment: env, applicationsDirectory: home.path + "/Applications", legacyPaths: [wrapper])
        let rejected = await CodexProvider(resolver: second).fetchSnapshot()
        XCTAssertNil(rejected.remainingPercent)
        XCTAssertNil(rejected.accountEmail)
        XCTAssertNil(rejected.compactPlanBadge)
        XCTAssertTrue(rejected.errorMessage?.contains("codex login") == true)
    }

    func testCodexRecoversWhenItsLinkDisappearsBeforeLaunch() async throws {
        let executable = try cliFixture("codex-app-server")
        let bundled = try link("Applications/ChatGPT.app/Contents/Resources/codex-cli/bin/codex", to: executable)
        let legacy = try link(".local/bin/codex", to: executable)
        try write(".zprofile", #"export CODEX_HOME="$HOME/account""#)
        try write("account/authorized", "")
        let resolver = LocalCLIResolver(.codex, home: home.path, environment: environment,
                                        applicationsDirectory: home.path + "/Applications", legacyPaths: [legacy])
        let launches = OSAllocatedUnfairLock(initialState: [String]())
        let provider = CodexProvider(resolver: resolver) { cli in
            launches.withLock { $0.append(cli.path) }
            if cli.path == legacy {
                try FileManager.default.removeItem(atPath: legacy)
            }
            return try await CodexProvider.queryAccountAndRateLimits(cli: cli)
        }

        let snapshot = await provider.fetchSnapshot()

        XCTAssertEqual(snapshot.remainingPercent, 88)
        XCTAssertNil(snapshot.errorMessage)
        XCTAssertEqual(launches.withLock { $0 }, [legacy, bundled])
    }

    func testManagedInstallsWithoutShell() throws {
        let directories = [".nvm/versions/node/v22.1.0/bin", "Library/Application Support/fnm/node-versions/v20/installation/bin",
                           ".volta/bin", ".local/share/mise/shims", ".asdf/shims", "custom npm/bin", "Library/pnpm"]
        var env = environment
        env["npm_config_prefix"] = home.path + "/custom npm"
        for dir in directories {
            let path = try write(dir + "/agy", "#!/bin/sh\n", executable: true)
            let resolver = LocalCLIResolver(.agy, home: home.path, environment: env, applicationsDirectory: home.path + "/Applications", legacyPaths: [], shells: [])
            XCTAssertEqual(try resolver.resolve()?.path, path)
            try FileManager.default.removeItem(atPath: path)
        }
    }

    func testStalledLoginShellIsReaped() throws {
        let shell = try cliFixture("stalled-shell")
        let attempts = OSAllocatedUnfairLock(initialState: [Process]())
        let resolver = LocalCLIResolver(.agy, home: home.path, environment: environment, applicationsDirectory: home.path + "/Applications",
                                       legacyPaths: [], shells: [shell.path], shellDeadline: { [home] child in
            attempts.withLock { $0.append(child) }
            return deadlineWhenReady(child, in: home)
        })
        let start = ProcessInfo.processInfo.systemUptime
        XCTAssertThrowsError(try resolver.resolve()) { XCTAssertEqual($0 as? ShellLookupError, .timedOut) }
        XCTAssertLessThan(ProcessInfo.processInfo.systemUptime - start, 3)
        try assertRecordedProcessesReaped(count: 2)
        for child in attempts.withLock({ $0 }) {
            guard !child.isRunning else { return XCTFail("Shell is still running") }
            XCTAssertEqual(child.terminationReason, .uncaughtSignal)
            XCTAssertEqual(child.terminationStatus, SIGKILL)
        }
    }
}
