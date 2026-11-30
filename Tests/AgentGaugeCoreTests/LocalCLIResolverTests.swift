import Foundation
import XCTest
@testable import AgentGaugeCore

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

    func testOriginalCandidateWinsForBothTools() throws {
        for tool in QuotaCLI.allCases {
            let path = try write(".local/bin/" + tool.rawValue, "#!/bin/sh\n", executable: true)
            try write("other/" + tool.rawValue, "#!/bin/sh\n", executable: true)
            var env = environment
            env["PATH"] = home.path + "/other"
            let resolver = LocalCLIResolver(tool, home: home.path, environment: env)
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
            let resolver = LocalCLIResolver(tool, home: home.path, environment: environment, legacyPaths: [])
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
            let resolver = LocalCLIResolver(tool, home: home.path, environment: environment, legacyPaths: [])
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
        try write(".zshrc", #"/bin/sh "$HOME/slow-init""#)
        try write("slow-init", #"""
            /bin/sleep 10 &
            echo $! > "$HOME/descendant"
            wait
            """#)
        for tool in QuotaCLI.allCases {
            let expected = try write("custom/" + tool.rawValue, "#!/bin/sh\n", executable: true)
            let resolver = LocalCLIResolver(tool, home: home.path, environment: environment, legacyPaths: [], shellTimeout: 0.4)
            XCTAssertEqual(try resolver.resolve()?.path, expected)

            let pidText = try String(contentsOf: home.appendingPathComponent("descendant"), encoding: .utf8)
            let pid = try XCTUnwrap(Int32(pidText.trimmingCharacters(in: .whitespacesAndNewlines)))
            let end = ProcessInfo.processInfo.systemUptime + 0.5
            while kill(pid, 0) == 0 && ProcessInfo.processInfo.systemUptime < end { Thread.sleep(forTimeInterval: 0.01) }
            XCTAssertEqual(kill(pid, 0), -1, "The shell's grandchild must not outlive the timeout")
            XCTAssertEqual(errno, ESRCH)
        }
    }

    func testShellWrappersUseTerminalRuntimeOrderEvenAtLegacyPaths() throws {
        try write(".zshrc", #"export PATH="$HOME/runtime:$HOME/.local/bin:/usr/bin:/bin""#)
        try link("runtime/gauge-runtime", to: URL(fileURLWithPath: "/usr/bin/true"))
        try link(".local/bin/gauge-runtime", to: URL(fileURLWithPath: "/usr/bin/false"))
        let wrapper = try cliFixture("sh-wrapper")
        for tool in QuotaCLI.allCases {
            let expected = try link(".local/bin/" + tool.rawValue, to: wrapper)
            let resolver = LocalCLIResolver(tool, home: home.path, environment: environment)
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

        let first = LocalCLIResolver(.codex, home: home.path, environment: environment, legacyPaths: [wrapper])
        let good = await CodexProvider(resolver: first).fetchSnapshot()
        XCTAssertEqual(good.remainingPercent, 88)
        XCTAssertEqual(good.accountEmail, "fixture@example.test")
        XCTAssertEqual(good.planTier, "ChatGPT Plus")

        var env = environment
        env["CODEX_HOME"] = home.appendingPathComponent("account two").path
        let second = LocalCLIResolver(.codex, home: home.path, environment: env, legacyPaths: [wrapper])
        let rejected = await CodexProvider(resolver: second).fetchSnapshot()
        XCTAssertNil(rejected.remainingPercent)
        XCTAssertNil(rejected.accountEmail)
        XCTAssertNil(rejected.compactPlanBadge)
        XCTAssertTrue(rejected.errorMessage?.contains("codex login") == true)
    }

    func testManagedInstallsWithoutShell() throws {
        let directories = [".nvm/versions/node/v22.1.0/bin", "Library/Application Support/fnm/node-versions/v20/installation/bin",
                           ".volta/bin", ".local/share/mise/shims", ".asdf/shims", "custom npm/bin", "Library/pnpm"]
        var env = environment
        env["npm_config_prefix"] = home.path + "/custom npm"
        for dir in directories {
            let path = try write(dir + "/agy", "#!/bin/sh\n", executable: true)
            let resolver = LocalCLIResolver(.agy, home: home.path, environment: env, legacyPaths: [], shells: [])
            XCTAssertEqual(try resolver.resolve()?.path, path)
            try FileManager.default.removeItem(atPath: path)
        }
    }

    func testStalledLoginShellIsReaped() throws {
        let shell = try write("shell", "#!/bin/sh\ntrap '' TERM\necho $$ > \"$HOME/pid\"\nwhile :; do :; done\n", executable: true)
        let resolver = LocalCLIResolver(.agy, home: home.path, environment: environment,
                                       legacyPaths: [], shells: [shell], shellTimeout: 0.3)
        let start = ProcessInfo.processInfo.systemUptime
        XCTAssertThrowsError(try resolver.resolve()) { XCTAssertTrue($0 is ShellLookupError) }
        XCTAssertLessThan(ProcessInfo.processInfo.systemUptime - start, 3)
        let text = try String(contentsOf: home.appendingPathComponent("pid"), encoding: .utf8)
        let pid = try XCTUnwrap(Int32(text.trimmingCharacters(in: .whitespacesAndNewlines)))
        XCTAssertEqual(kill(pid, 0), -1)
        XCTAssertEqual(errno, ESRCH)
    }
}
