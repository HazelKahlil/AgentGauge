import AppKit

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
    private var loading: Set<URL> = []
    private let preference: @Sendable () -> String?
    private let fallbackIcon: @Sendable (URL) -> Data?

    init(preference: @escaping @Sendable () -> String? = {
        UserDefaults(suiteName: "com.openai.codex")?.string(forKey: "DockIconResourceName")
    }, fallbackIcon: @escaping @Sendable (URL) -> Data? = {
        NSWorkspace.shared.icon(forFile: $0.path).tiffRepresentation
    }) {
        self.preference = preference
        self.fallbackIcon = fallbackIcon
    }

    public func image(for app: URL) -> NSImage? {
        if watched.insert(app).inserted {
            Task { await refresh() }
        }
        return entries[app]?.image
    }

    func refresh() async {
        let apps = watched.subtracting(loading)
        guard !apps.isEmpty else { return }
        loading.formUnion(apps)
        defer { loading.subtract(apps) }
        let previous = entries.mapValues(\.source)
        let preference = self.preference
        let fallbackIcon = self.fallbackIcon
        let changes = await Task.detached(priority: .utility) {
            let name = preference()?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            var result: [URL: (Source, Data)] = [:]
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
                let custom = url != app ? NSImage(contentsOf: url)?.tiffRepresentation : nil
                if let data = custom ?? fallbackIcon(app) {
                    result[app] = (stamp, data)
                }
            }
            return result
        }.value
        var changed = false
        for (app, (source, data)) in changes {
            if let image = NSImage(data: data) {
                entries[app] = Entry(source: source, image: image)
                changed = true
            }
        }
        if changed { revision &+= 1 }
    }
}
