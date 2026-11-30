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

    func testOriginalCandidateWinsForBothTools() throws {
        for tool in QuotaCLI.allCases {
            let path = try write(".local/bin/" + tool.rawValue, "#!/bin/sh\n", executable: true)
            try write("other/" + tool.rawValue, "#!/bin/sh\n", executable: true)
            var env = environment
            env["PATH"] = home.path + "/other"
            let resolver = LocalCLIResolver(tool, home: home.path, environment: env)
            XCTAssertEqual(resolver.resolve()?.path, path)
        }
    }

    func testLoginProfileAndInteractiveRCResolveAndLaunchWithRuntimePath() throws {
        try write(".zprofile", #"export PATH="$HOME/profile tools:/usr/bin:/bin""#)
        try write(".zshrc", #"""
            echo 'shell startup banner'
            export PATH="$HOME/interactive tools:$HOME/runtime:$PATH"
            echo lookup >> "$HOME/calls"
            """#)
        try write("runtime/gauge-runtime", "#!/bin/sh\nexit 42\n", executable: true)

        for tool in QuotaCLI.allCases {
            let directory = tool == .codex ? "profile tools" : "interactive tools"
            let path = try write(directory + "/" + tool.rawValue, "#!/usr/bin/env gauge-runtime\n", executable: true)
            let resolver = LocalCLIResolver(tool, home: home.path, environment: environment, legacyPaths: [])
            let match = try XCTUnwrap(resolver.resolve())
            XCTAssertEqual(match.path, path)
            XCTAssertEqual(resolver.resolve(), match)

            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: match.path)
            proc.environment = ["PATH": match.searchPath]
            try proc.run()
            proc.waitUntilExit()
            XCTAssertEqual(proc.terminationStatus, 42)
        }
        let calls = try String(contentsOf: home.appendingPathComponent("calls"), encoding: .utf8)
        XCTAssertEqual(calls.components(separatedBy: "lookup\n").count - 1, 2)
    }

    func testMissingToolsStayNilUntilRefreshAfterInstall() throws {
        try write(".zprofile", #"export PATH="$HOME/new:/usr/bin:/bin""#)
        for tool in QuotaCLI.allCases {
            let name = "new/" + tool.rawValue
            let resolver = LocalCLIResolver(tool, home: home.path, environment: environment, legacyPaths: [])
            XCTAssertNil(resolver.resolve())
            try write(name, "#!/bin/sh\n")
            resolver.invalidate()
            XCTAssertNil(resolver.resolve(), "Files without execute permission are misses")
            let path = try write(name, "#!/bin/sh\n", executable: true)
            XCTAssertNil(resolver.resolve(), "A cached miss should not spawn another shell")
            resolver.invalidate()
            XCTAssertEqual(resolver.resolve()?.path, path)
        }
    }

    func testManagedInstallsWithoutShell() throws {
        let directories = [".nvm/versions/node/v22.1.0/bin", "Library/Application Support/fnm/node-versions/v20/installation/bin",
                           ".volta/bin", ".local/share/mise/shims", ".asdf/shims", "custom npm/bin", "Library/pnpm"]
        var env = environment
        env["npm_config_prefix"] = home.path + "/custom npm"
        for dir in directories {
            let path = try write(dir + "/agy", "#!/bin/sh\n", executable: true)
            let resolver = LocalCLIResolver(.agy, home: home.path, environment: env, legacyPaths: [], shells: [])
            XCTAssertEqual(resolver.resolve()?.path, path)
            try FileManager.default.removeItem(atPath: path)
        }
    }

    func testStalledLoginShellIsReaped() throws {
        let shell = try write("shell", "#!/bin/sh\ntrap '' TERM\necho $$ > \"$HOME/pid\"\nwhile :; do :; done\n", executable: true)
        let resolver = LocalCLIResolver(.agy, home: home.path, environment: environment,
                                       legacyPaths: [], shells: [shell], shellTimeout: 0.3)
        let start = ProcessInfo.processInfo.systemUptime
        XCTAssertNil(resolver.resolve())
        XCTAssertLessThan(ProcessInfo.processInfo.systemUptime - start, 3)
        let text = try String(contentsOf: home.appendingPathComponent("pid"), encoding: .utf8)
        let pid = try XCTUnwrap(Int32(text.trimmingCharacters(in: .whitespacesAndNewlines)))
        XCTAssertEqual(kill(pid, 0), -1)
        XCTAssertEqual(errno, ESRCH)
    }
}
