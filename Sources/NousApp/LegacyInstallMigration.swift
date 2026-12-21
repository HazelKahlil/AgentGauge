import AppKit
import Darwin
import Security

enum LegacyInstallMigration {
    struct Identity: Equatable, Sendable {
        let dev: dev_t
        let ino: ino_t
    }
    private static let legacyPath = "/Applications/AgentGauge.app"
    private static let targetPath = "/Applications/Nous.app"
    private static let expectedID = "com.kahlil.AgentGauge"
    @MainActor private static var scheduled = false

    @MainActor static func schedule(isIdle: @escaping @MainActor () -> Bool) {
        guard !scheduled else { return }
        let args = ProcessInfo.processInfo.arguments
        guard Bundle.main.bundleIdentifier == expectedID,
              Bundle.main.bundleURL.path == legacyPath,
              !args.contains(where: { $0.hasPrefix("--promo-") }),
              let original = regularDirIdentity(legacyPath), lstatAbsent(targetPath) else { return }
        scheduled = true
        Task { @MainActor in
            // Previous updaters watch the *old* executable path for up to 3.75 s.
            // Allow that check to finish before requesting a background relaunch.
            try? await Task.sleep(for: .seconds(5))
            for _ in 0..<60 {
                if !Task.isCancelled, isIdle(), NSApp?.activationPolicy() == .accessory, NSApp?.isActive == false { break }
                try? await Task.sleep(for: .seconds(2))
            }
            guard !Task.isCancelled, isIdle(),
                  let app = NSApp, app.activationPolicy() == .accessory, !app.isActive,
                  let id = await Task.detached(priority: .utility, operation: { verifiedIdentity() }).value,
                  id == original, app.activationPolicy() == .accessory, !app.isActive, isIdle() else { return }
            let myPID = ProcessInfo.processInfo.processIdentifier
            _ = await migrate(from: legacyPath, to: targetPath, expected: id) { url in
                let cfg = NSWorkspace.OpenConfiguration()
                cfg.createsNewApplicationInstance = true
                cfg.activates = false
                cfg.addsToRecentItems = false
                cfg.promptsUserIfNeeded = false
                // The new instance takes over at applicationDidFinishLaunching.
                // The old process stays alive if Launch Services rejects the open.
                let launched = try await NSWorkspace.shared.openApplication(at: url, configuration: cfg)
                return launched.processIdentifier != myPID &&
                    launched.bundleIdentifier == expectedID &&
                    launched.bundleURL?.path == url.path &&
                    !launched.isTerminated
            }
        }
    }

    private nonisolated static func verifiedIdentity() -> Identity? {
        guard let id = regularDirIdentity(legacyPath), lstatAbsent(targetPath) else { return nil }
        guard validateSignature(at: URL(fileURLWithPath: legacyPath)),
              regularDirIdentity(legacyPath) == id, lstatAbsent(targetPath) else { return nil }
        return id
    }

    private static func validateSignature(at bundleURL: URL) -> Bool {
        var selfCode: SecCode?
        guard SecCodeCopySelf(SecCSFlags(), &selfCode) == errSecSuccess,
              let selfCode else {
            return false
        }

        var selfStatic: SecStaticCode?
        guard SecCodeCopyStaticCode(selfCode, SecCSFlags(), &selfStatic) == errSecSuccess,
              let selfStatic else {
            return false
        }

        var designatedReq: SecRequirement?
        guard SecCodeCopyDesignatedRequirement(selfStatic, SecCSFlags(), &designatedReq) == errSecSuccess,
              let designatedReq else {
            return false
        }

        var diskStatic: SecStaticCode?
        guard SecStaticCodeCreateWithPath(bundleURL as CFURL, SecCSFlags(), &diskStatic) == errSecSuccess,
              let diskStatic else {
            return false
        }

        let flags = SecCSFlags(rawValue: kSecCSStrictValidate | kSecCSCheckAllArchitectures | kSecCSCheckNestedCode)
        return SecStaticCodeCheckValidity(diskStatic, flags, designatedReq) == errSecSuccess
    }

    nonisolated static func regularDirIdentity(_ path: String) -> Identity? {
        var ls = stat(), st = stat()
        guard lstat(path, &ls) == 0, (ls.st_mode & S_IFMT) == S_IFDIR,
              stat(path, &st) == 0, ls.st_dev == st.st_dev, ls.st_ino == st.st_ino else { return nil }
        return Identity(dev: ls.st_dev, ino: ls.st_ino)
    }

    private nonisolated static func lstatAbsent(_ path: String) -> Bool {
        var ls = stat()
        return lstat(path, &ls) != 0 && errno == ENOENT
    }

    @MainActor static func migrate(
        from src: String, to dst: String, expected: Identity,
        launch: @MainActor (URL) async throws -> Bool
    ) async -> Bool {
        guard src != dst, regularDirIdentity(src) == expected, lstatAbsent(dst) else { return false }
        guard (src as NSString).deletingLastPathComponent == (dst as NSString).deletingLastPathComponent,
              renamex_np(src, dst, UInt32(RENAME_EXCL)) == 0 else { return false }
        guard regularDirIdentity(dst) == expected else { return false }
        let ok = (try? await launch(URL(fileURLWithPath: dst, isDirectory: true))) ?? false
        if ok { return true }
        if regularDirIdentity(dst) == expected && lstatAbsent(src) {
            _ = renamex_np(dst, src, UInt32(RENAME_EXCL))
        }
        return false
    }
}
