import AppKit
import ImageIO

/// Snapshot of the icon selected by the desktop app. Renderers only look up memory.
@MainActor
public final class CodexDockIcons: ObservableObject {
    public static let shared = CodexDockIcons()
    @Published public private(set) var revision: UInt64 = 0

    private struct Source: Equatable, Sendable {
        let url: URL
        let modified: Date?
    }

    private struct Entry {
        let source: Source
        let image: NSImage
    }

    private var entries: [URL: Entry] = [:]
    private var watched: Set<URL> = []
    private var scan: Task<Void, Never>?
    private var scanRequested = false
    private var lastPassiveCheckAt: Date = .distantPast
    private let preference: @Sendable () -> String?
    private let fallbackIcon: @MainActor (URL) -> NSImage

    init(preference: @escaping @Sendable () -> String? = {
        UserDefaults(suiteName: "com.openai.codex")?.string(forKey: "DockIconResourceName")
    }, fallbackIcon: @escaping @MainActor (URL) -> NSImage = {
        NSWorkspace.shared.icon(forFile: $0.path)
    }) {
        self.preference = preference
        self.fallbackIcon = fallbackIcon
    }

    public func image(for app: URL) -> NSImage? {
        if watched.insert(app).inserted {
            lastPassiveCheckAt = .distantPast
            requestRefresh()
        }
        return entries[app]?.image
    }

    func refresh() async {
        lastPassiveCheckAt = Date()
        await requestRefresh().value
    }

    func refreshIfDue(minInterval: TimeInterval = 10.0) async {
        guard !watched.isEmpty else { return }
        let now = Date()
        if scan == nil && now.timeIntervalSince(lastPassiveCheckAt) < minInterval {
            return
        }
        lastPassiveCheckAt = now
        await requestRefresh().value
    }

    @discardableResult
    func requestRefresh() -> Task<Void, Never> {
        scanRequested = true
        if let scan { return scan }
        let task = Task {
            while scanRequested {
                scanRequested = false
                await updateWatchedIcons()
            }
            scan = nil
        }
        scan = task
        return task
    }

    private func updateWatchedIcons() async {
        let apps = watched
        guard !apps.isEmpty else { return }
        let previous = entries.mapValues(\.source)
        let preference = self.preference
        let changes = await Task.detached(priority: .utility) {
            let name = preference()?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            var result: [URL: (Source, CGImage?)] = [:]
            for app in apps {
                var url = app
                if Bundle(url: app)?.bundleIdentifier == "com.openai.codex", !name.isEmpty,
                   name == (name as NSString).lastPathComponent, name != ".", name != ".." {
                    let directory = app.appendingPathComponent("Contents/Resources").resolvingSymlinksInPath()
                    let icon = directory.appendingPathComponent(name).resolvingSymlinksInPath()
                    if icon.deletingLastPathComponent().path == directory.path,
                       (try? icon.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true { url = icon }
                }
                let stamp = Source(url: url, modified: try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)
                guard previous[app] != stamp else { continue }
                let imageSource = url == app ? nil : CGImageSourceCreateWithURL(url as CFURL, nil)
                let options = [kCGImageSourceShouldCacheImmediately: true] as CFDictionary
                let image = imageSource.flatMap { CGImageSourceCreateImageAtIndex($0, 0, options) }
                result[app] = (stamp, image)
            }
            return result
        }.value
        guard !changes.isEmpty else { return }
        for (app, (source, pixels)) in changes {
            let image = pixels.map { NSImage(cgImage: $0, size: .zero) } ?? fallbackIcon(app)
            entries[app] = Entry(source: source, image: image)
        }
        revision &+= 1
    }
}
