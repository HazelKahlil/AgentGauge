import AppKit
import Foundation

// MARK: - Menu Bar Icon Categories & Metadata

public enum MenuBarIconCategory: String, CaseIterable, Identifiable, Codable, Sendable {
    case all
    case gauges
    case agents
    case compute
    case focus
    case mascot

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .all: return "全部"
        case .gauges: return "液位量规"
        case .agents: return "AI 智能体"
        case .compute: return "算力 Token"
        case .focus: return "效率专注"
        case .mascot: return "趣味微标"
        }
    }

    /// Ultra-compact pill title for tight horizontal bars (zero overflow in side submenus).
    public var compactTitle: String {
        switch self {
        case .all: return "全部"
        case .gauges: return "液位"
        case .agents: return "AI"
        case .compute: return "算力"
        case .focus: return "专注"
        case .mascot: return "趣味"
        }
    }

    public var englishTitle: String {
        switch self {
        case .all: return "All"
        case .gauges: return "Gauges"
        case .agents: return "Agents"
        case .compute: return "Compute"
        case .focus: return "Focus"
        case .mascot: return "Mascot"
        }
    }

    public var pillLabel: String { "\(title) / \(englishTitle)" }

    /// Categories that directly hold icons (excludes `.all`).
    public static var concreteCategories: [MenuBarIconCategory] {
        [.gauges, .agents, .compute, .focus, .mascot]
    }
}

public struct MenuBarIconPreset: Identifiable, Hashable, Sendable {
    public let id: String
    public let title: String
    public let englishTitle: String
    public let category: MenuBarIconCategory
    public let keywords: [String]

    public init(id: String, title: String, englishTitle: String, category: MenuBarIconCategory, keywords: [String] = []) {
        self.id = id
        self.title = title
        self.englishTitle = englishTitle
        self.category = category
        self.keywords = keywords
    }

    public func matches(query: String) -> Bool {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return true }
        if title.lowercased().contains(q) || englishTitle.lowercased().contains(q) || id.lowercased().contains(q) {
            return true
        }
        if category.title.lowercased().contains(q) || category.englishTitle.lowercased().contains(q) {
            return true
        }
        return keywords.contains { $0.lowercased().contains(q) }
    }
}

public struct CustomMenuBarIcon: Identifiable, Codable, Hashable, Sendable {
    public let id: String
    public var name: String
    public var fileName: String
    public var isTemplate: Bool
    public let createdAt: Date

    public init(id: String = UUID().uuidString, name: String, fileName: String, isTemplate: Bool = true, createdAt: Date = Date()) {
        self.id = id
        self.name = name
        self.fileName = fileName
        self.isTemplate = isTemplate
        self.createdAt = createdAt
    }
}

public enum MenuBarIconScale: String, CaseIterable, Identifiable, Codable, Sendable {
    case compact
    case standard
    case large

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .compact: return "小"
        case .standard: return "标准"
        case .large: return "大"
        }
    }

    public var pointSize: CGFloat {
        switch self {
        case .compact: return 16
        case .standard: return 18
        case .large: return 20
        }
    }
}

public enum MenuBarIconSelection: Equatable, Hashable, Codable, Sendable {
    case defaultLiquid
    case preset(String)
    case custom(String)

    private enum CodingKeys: String, CodingKey {
        case kind, value
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let kind = try c.decode(String.self, forKey: .kind)
        switch kind {
        case "preset":
            self = .preset(try c.decode(String.self, forKey: .value))
        case "custom":
            self = .custom(try c.decode(String.self, forKey: .value))
        default:
            self = .defaultLiquid
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .defaultLiquid:
            try c.encode("default", forKey: .kind)
        case .preset(let id):
            try c.encode("preset", forKey: .kind)
            try c.encode(id, forKey: .value)
        case .custom(let id):
            try c.encode("custom", forKey: .kind)
            try c.encode(id, forKey: .value)
        }
    }
}

public enum MenuBarIconImportError: LocalizedError, Sendable {
    case unreadableImage
    case encodingFailed
    case fileWriteFailed(String)

    public var errorDescription: String? {
        switch self {
        case .unreadableImage:
            return "无法读取该图片文件，请选择 PNG、SVG、PDF、JPG、WebP 或 ICNS 格式的图标。"
        case .encodingFailed:
            return "图标标准化处理失败，请换一张清晰的方形图片重试。"
        case .fileWriteFailed(let reason):
            return "保存自定义图标失败：\(reason)"
        }
    }
}

// MARK: - MenuBarIconStore

@MainActor
public final class MenuBarIconStore: ObservableObject {
    public static let shared = MenuBarIconStore()

    private static let selectionDefaultsKey = "AgentGauge.menuBarIconSelection.v1"
    private static let recentsDefaultsKey = "AgentGauge.menuBarIconRecents.v1"
    private static let scaleDefaultsKey = "AgentGauge.menuBarIconScale.v1"

    /// Complete 48 curated monochrome template icons bundled in `Resources/MenuBarIcons/`.
    public static let presets: [MenuBarIconPreset] = [
        // Row 1 · 液位量规 / Gauges (8)
        .init(id: "gauge-tank-drop", title: "液位水滴槽", englishTitle: "Liquid Tank", category: .gauges, keywords: ["water", "tank", "drop", "水", "液位", "默认"]),
        .init(id: "gauge-dial-wave", title: "液位表盘", englishTitle: "Liquid Dial", category: .gauges, keywords: ["dial", "meter", "gauge", "表盘", "仪表"]),
        .init(id: "gauge-capsule", title: "液位胶囊", englishTitle: "Liquid Capsule", category: .gauges, keywords: ["pill", "capsule", "胶囊", "药丸"]),
        .init(id: "gauge-flask-tri", title: "三角烧瓶", englishTitle: "Erlenmeyer Flask", category: .gauges, keywords: ["lab", "flask", "science", "实验", "烧瓶"]),
        .init(id: "gauge-flask-round", title: "圆底烧瓶", englishTitle: "Round Flask", category: .gauges, keywords: ["potion", "flask", "chemistry", "炼金", "烧瓶"]),
        .init(id: "gauge-beaker", title: "刻度烧杯", englishTitle: "Graduated Beaker", category: .gauges, keywords: ["beaker", "measure", "刻度", "量杯"]),
        .init(id: "gauge-cup-drop", title: "滴注液杯", englishTitle: "Drip Vessel", category: .gauges, keywords: ["cup", "drop", "wave", "水杯", "液面"]),
        .init(id: "gauge-dual-pill", title: "双柱量规", englishTitle: "Dual Gauge", category: .gauges, keywords: ["dual", "twin", "bars", "双池", "双柱"]),

        // Row 2 · AI 智能体 / Agents (8)
        .init(id: "agent-bot-smile", title: "微笑机器人", englishTitle: "Smile Bot", category: .agents, keywords: ["robot", "bot", "ai", "机器人", "智能体"]),
        .init(id: "agent-bot-drop", title: "水滴助手", englishTitle: "Droplet Bot", category: .agents, keywords: ["robot", "assistant", "water", "助手"]),
        .init(id: "agent-monitor", title: "微笑屏幕", englishTitle: "Smile Monitor", category: .agents, keywords: ["screen", "mac", "desktop", "电脑", "屏幕"]),
        .init(id: "agent-brain", title: "神经网络", englishTitle: "Neural Brain", category: .agents, keywords: ["brain", "neural", "llm", "大脑", "思考"]),
        .init(id: "agent-rover", title: "巡检小车", englishTitle: "Rover Bot", category: .agents, keywords: ["rover", "droid", "wheel", "小车", "机器人"]),
        .init(id: "agent-bulb", title: "灵感灯泡", englishTitle: "Idea Bulb", category: .agents, keywords: ["idea", "light", "spark", "灵感", "灯泡"]),
        .init(id: "agent-astro-cat", title: "宇航猫", englishTitle: "Astro Cat", category: .agents, keywords: ["cat", "space", "astronaut", "猫", "太空"]),
        .init(id: "agent-drone", title: "无人机", englishTitle: "Agent Drone", category: .agents, keywords: ["drone", "fly", "autonomous", "飞行", "无人"]),

        // Row 3 · 算力 Token / Compute (8)
        .init(id: "compute-coins", title: "算力币堆", englishTitle: "Token Stack", category: .compute, keywords: ["token", "coin", "cost", "spend", "花费", "金币"]),
        .init(id: "compute-token-slot", title: "代币卡槽", englishTitle: "Token Slot", category: .compute, keywords: ["token", "slot", "credit", "积分", "额度"]),
        .init(id: "compute-terminal", title: "微笑终端", englishTitle: "Smile Terminal", category: .compute, keywords: ["cli", "terminal", "shell", "code", "终端", "代码"]),
        .init(id: "compute-network", title: "节点网络", englishTitle: "Node Mesh", category: .compute, keywords: ["network", "graph", "node", "cluster", "网络", "节点"]),
        .init(id: "compute-chip", title: "微笑芯片", englishTitle: "Smile Chip", category: .compute, keywords: ["cpu", "gpu", "chip", "silicon", "芯片", "算力"]),
        .init(id: "compute-meter-bar", title: "分段电量", englishTitle: "Segment Bar", category: .compute, keywords: ["bar", "progress", "quota", "进度", "刻度"]),
        .init(id: "compute-speed", title: "速度仪表", englishTitle: "Speedometer", category: .compute, keywords: ["speed", "rate", "burn", "rpm", "速率", "仪表"]),
        .init(id: "compute-cloud-wave", title: "液态云端", englishTitle: "Liquid Cloud", category: .compute, keywords: ["cloud", "api", "sync", "云端", "云"]),

        // Row 4 · 效率专注 / Focus (8)
        .init(id: "focus-carafe", title: "咖啡壶", englishTitle: "Coffee Carafe", category: .focus, keywords: ["coffee", "pot", "brew", "咖啡", "提神"]),
        .init(id: "focus-mug", title: "热咖啡杯", englishTitle: "Hot Mug", category: .focus, keywords: ["coffee", "tea", "cup", "杯子", "咖啡"]),
        .init(id: "focus-bean", title: "咖啡豆", englishTitle: "Coffee Bean", category: .focus, keywords: ["coffee", "bean", "caffeine", "咖啡豆"]),
        .init(id: "focus-battery", title: "格状电池", englishTitle: "Battery Bars", category: .focus, keywords: ["battery", "energy", "power", "电池", "能量"]),
        .init(id: "focus-hourglass", title: "专注沙漏", englishTitle: "Hourglass", category: .focus, keywords: ["time", "reset", "timer", "沙漏", "倒计时"]),
        .init(id: "focus-plug", title: "电力插头", englishTitle: "Power Plug", category: .focus, keywords: ["power", "plug", "charge", "插头", "充电"]),
        .init(id: "focus-thermometer", title: "温度量计", englishTitle: "Thermometer", category: .focus, keywords: ["temp", "heat", "gauge", "温度", "热度"]),
        .init(id: "focus-faucet", title: "水龙头", englishTitle: "Water Faucet", category: .focus, keywords: ["tap", "water", "flow", "水流", "阀门"]),

        // Row 5 · 趣味微标 / Mascot (8)
        .init(id: "mascot-owl", title: "猫头鹰", englishTitle: "Night Owl", category: .mascot, keywords: ["owl", "bird", "night", "熬夜", "猫头鹰"]),
        .init(id: "mascot-music-cat", title: "耳机猫", englishTitle: "Music Cat", category: .mascot, keywords: ["cat", "headphones", "lofi", "猫", "音乐"]),
        .init(id: "mascot-duck", title: "小黄鸭", englishTitle: "Rubber Duck", category: .mascot, keywords: ["duck", "debug", "小鸭", "调试"]),
        .init(id: "mascot-penguin", title: "冰川企鹅", englishTitle: "Ice Penguin", category: .mascot, keywords: ["penguin", "linux", "ice", "企鹅"]),
        .init(id: "mascot-fox-gear", title: "齿轮狐狸", englishTitle: "Gear Fox", category: .mascot, keywords: ["fox", "gear", "smart", "狐狸"]),
        .init(id: "mascot-robo-dog", title: "机器小狗", englishTitle: "Robo Dog", category: .mascot, keywords: ["dog", "pet", "robot", "小狗"]),
        .init(id: "mascot-bear-mug", title: "捧杯小熊", englishTitle: "Coffee Bear", category: .mascot, keywords: ["bear", "coffee", "cute", "小熊"]),
        .init(id: "mascot-octopus", title: "小章鱼", englishTitle: "Octopus", category: .mascot, keywords: ["octopus", "multi", "agent", "章鱼", "多线程"]),

        // Row 6 · 效率专注 / Focus & Utility (8)
        .init(id: "focus-book", title: "书签书本", englishTitle: "Bookmark Book", category: .focus, keywords: ["book", "read", "docs", "书", "阅读"]),
        .init(id: "focus-checklist", title: "待办清单", englishTitle: "Checklist", category: .focus, keywords: ["todo", "list", "task", "清单", "任务"]),
        .init(id: "focus-gear-smile", title: "微笑齿轮", englishTitle: "Smile Gear", category: .focus, keywords: ["gear", "settings", "auto", "齿轮", "设置"]),
        .init(id: "focus-compass", title: "指南针", englishTitle: "Compass", category: .focus, keywords: ["compass", "navigate", "explore", "指南针", "方向"]),
        .init(id: "focus-heart-pulse", title: "心跳脉搏", englishTitle: "Heart Pulse", category: .focus, keywords: ["health", "pulse", "status", "心跳", "状态"]),
        .init(id: "focus-heart-key", title: "爱心钥匙", englishTitle: "Heart Key", category: .focus, keywords: ["key", "api", "secret", "钥匙", "密钥"]),
        .init(id: "focus-bell", title: "提示铃铛", englishTitle: "Alert Bell", category: .focus, keywords: ["bell", "alert", "notify", "铃铛", "提醒"]),
        .init(id: "focus-sprout", title: "盆栽嫩芽", englishTitle: "Potted Sprout", category: .focus, keywords: ["plant", "grow", "focus", "植物", "绿植"]),
    ]

    /// Hand-picked quick-switch favorites covering all 5 visual categories.
    public static let quickFavoritePresetIDs: [String] = [
        "gauge-tank-drop",
        "gauge-dial-wave",
        "agent-bot-smile",
        "compute-terminal",
        "compute-chip",
        "compute-coins",
        "focus-mug",
        "focus-hourglass",
        "mascot-music-cat",
        "mascot-duck",
        "focus-sprout",
    ]

    @Published public private(set) var selection: MenuBarIconSelection
    @Published public private(set) var iconScale: MenuBarIconScale
    @Published public private(set) var customIcons: [CustomMenuBarIcon]
    @Published public private(set) var recentPresetIDs: [String]

    private let defaults: UserDefaults
    private let storageDirectory: URL
    private let presetResourceRoots: [URL]
    private var rawPresetImageCache: [String: NSImage] = [:]
    private var sizedPresetImageCache: [String: NSImage] = [:]
    private var defaultLiquidImageCache: [Int: NSImage] = [:]
    private var customImageCache: [String: NSImage] = [:]
    private var didPrewarm = false

    public init(
        defaults: UserDefaults = .standard,
        storageDirectory: URL? = nil,
        presetResourceRoots: [URL]? = nil
    ) {
        self.defaults = defaults
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        self.storageDirectory = storageDirectory
            ?? appSupport.appendingPathComponent("AgentGauge/custom-menubar-icons", isDirectory: true)

        if let roots = presetResourceRoots {
            self.presetResourceRoots = roots
        } else {
            var roots: [URL] = []
            if let resURL = Bundle.main.resourceURL {
                roots.append(resURL.appendingPathComponent("MenuBarIcons", isDirectory: true))
            }
            // Fallback for swift run / swift test from repo checkout
            let cwd = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
            roots.append(cwd.appendingPathComponent("Resources/MenuBarIcons", isDirectory: true))
            self.presetResourceRoots = roots
        }

        // Load saved custom icons index
        let loadedCustom = Self.loadCustomIndex(from: self.storageDirectory)
        self.customIcons = loadedCustom

        // Load saved selection (validate against existing presets / custom icons)
        if let data = defaults.data(forKey: Self.selectionDefaultsKey),
           let decoded = try? JSONDecoder().decode(MenuBarIconSelection.self, from: data) {
            switch decoded {
            case .defaultLiquid:
                self.selection = .defaultLiquid
            case .preset(let id) where Self.presets.contains(where: { $0.id == id }):
                self.selection = .preset(id)
            case .custom(let id) where loadedCustom.contains(where: { $0.id == id }):
                self.selection = .custom(id)
            default:
                self.selection = .defaultLiquid
            }
        } else {
            self.selection = .defaultLiquid
        }

        if let rawScale = defaults.string(forKey: Self.scaleDefaultsKey),
           let parsedScale = MenuBarIconScale(rawValue: rawScale) {
            self.iconScale = parsedScale
        } else {
            self.iconScale = .standard
        }

        self.recentPresetIDs = (defaults.stringArray(forKey: Self.recentsDefaultsKey) ?? [])
            .filter { id in Self.presets.contains(where: { $0.id == id }) }
    }

    // MARK: - Public Actions

    public func select(_ newSelection: MenuBarIconSelection) {
        selection = newSelection
        if let data = try? JSONEncoder().encode(newSelection) {
            defaults.set(data, forKey: Self.selectionDefaultsKey)
        }
        if case .preset(let id) = newSelection {
            var updated = recentPresetIDs.filter { $0 != id }
            updated.insert(id, at: 0)
            recentPresetIDs = Array(updated.prefix(6))
            defaults.set(recentPresetIDs, forKey: Self.recentsDefaultsKey)
        }
    }

    public func setScale(_ newScale: MenuBarIconScale) {
        guard iconScale != newScale else { return }
        iconScale = newScale
        defaults.set(newScale.rawValue, forKey: Self.scaleDefaultsKey)
    }

    public func title(for target: MenuBarIconSelection) -> String {
        switch target {
        case .defaultLiquid:
            return "默认 · 液位量规"
        case .preset(let id):
            return Self.presets.first(where: { $0.id == id })?.title ?? "默认 · 液位量规"
        case .custom(let id):
            return customIcons.first(where: { $0.id == id })?.name ?? "自定义图标"
        }
    }

    public var currentSelectionTitle: String {
        title(for: selection)
    }

    /// Returns exactly 12 visually diverse selections for the top-bar right-click 6×2 quick-pick grid:
    /// Default liquid vessel + active selection + up to 2 custom icons + recents + curated favorites.
    public var quickGridSelections: [MenuBarIconSelection] {
        var result: [MenuBarIconSelection] = [.defaultLiquid]
        func appendUnique(_ sel: MenuBarIconSelection) {
            guard result.count < 12, !result.contains(sel) else { return }
            result.append(sel)
        }
        appendUnique(selection)
        for custom in customIcons.prefix(2) {
            appendUnique(.custom(custom.id))
        }
        for id in recentPresetIDs {
            appendUnique(.preset(id))
        }
        for id in Self.quickFavoritePresetIDs {
            appendUnique(.preset(id))
        }
        for preset in Self.presets where result.count < 12 {
            appendUnique(.preset(preset.id))
        }
        return result
    }

    public static func preset(for id: String) -> MenuBarIconPreset? {
        presets.first { $0.id == id }
    }

    /// Imports an arbitrary user image (PNG/SVG/PDF/JPG/ICNS/WebP), normalizes it to a crisp 72×72 PNG
    /// inside Application Support, and activates it immediately.
    @discardableResult
    public func importCustomIcon(
        from sourceURL: URL,
        preferredName: String? = nil,
        renderAsTemplate: Bool = true
    ) throws -> CustomMenuBarIcon {
        let fm = FileManager.default
        let isSVG = sourceURL.pathExtension.lowercased() == "svg"
        guard let rawImage = NSImage(contentsOf: sourceURL) else {
            throw MenuBarIconImportError.unreadableImage
        }

        let payloadData: Data
        let ext: String
        if isSVG, let svgData = try? Data(contentsOf: sourceURL), !svgData.isEmpty {
            payloadData = svgData
            ext = "svg"
        } else {
            guard let pngData = Self.normalizeToMenuBarPNG(rawImage, asMonochromeTemplate: renderAsTemplate) else {
                throw MenuBarIconImportError.encodingFailed
            }
            payloadData = pngData
            ext = "png"
        }

        do {
            try fm.createDirectory(at: storageDirectory, withIntermediateDirectories: true)
            let id = UUID().uuidString.lowercased()
            let fileName = "\(id).\(ext)"
            let destURL = storageDirectory.appendingPathComponent(fileName)
            try payloadData.write(to: destURL, options: .atomic)
            try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: destURL.path)

            let rawName = preferredName?.trimmingCharacters(in: .whitespacesAndNewlines)
            let baseName = (rawName?.isEmpty == false)
                ? rawName!
                : sourceURL.deletingPathExtension().lastPathComponent
            let cleanName = baseName.isEmpty ? "自定义图标" : String(baseName.prefix(24))

            let item = CustomMenuBarIcon(id: id, name: cleanName, fileName: fileName, isTemplate: renderAsTemplate)
            customIcons.insert(item, at: 0)
            customImageCache.removeValue(forKey: id)
            persistCustomIndex()
            select(.custom(id))
            return item
        } catch let err as MenuBarIconImportError {
            throw err
        } catch {
            throw MenuBarIconImportError.fileWriteFailed(error.localizedDescription)
        }
    }

    public func toggleCustomIconTemplate(id: String) {
        guard let idx = customIcons.firstIndex(where: { $0.id == id }) else { return }
        customIcons[idx].isTemplate.toggle()
        invalidateCustomCache(for: id)
        persistCustomIndex()
        // Trigger UI refresh if currently active
        if selection == .custom(id) {
            objectWillChange.send()
        }
    }

    public func deleteCustomIcon(id: String) {
        guard let idx = customIcons.firstIndex(where: { $0.id == id }) else { return }
        let removed = customIcons.remove(at: idx)
        invalidateCustomCache(for: id)
        let fileURL = storageDirectory.appendingPathComponent(removed.fileName)
        try? FileManager.default.removeItem(at: fileURL)
        persistCustomIndex()
        if selection == .custom(id) {
            select(.defaultLiquid)
        }
    }

    private func invalidateCustomCache(for id: String) {
        let prefix = "\(id)@"
        customImageCache = customImageCache.filter { !$0.key.hasPrefix(prefix) }
    }

    /// Pre-loads all 48 lightweight SVG templates off `@MainActor` on launch so the very first
    /// right-click menu open has 0ms disk I/O and 0ms XML parsing latency.
    public func prewarmPresetsAsync() {
        guard !didPrewarm else { return }
        didPrewarm = true
        let roots = presetResourceRoots
        let ids = Self.presets.map(\.id)
        Task.detached(priority: .utility) {
            var loaded: [(String, NSImage)] = []
            loaded.reserveCapacity(ids.count)
            for id in ids {
                for root in roots {
                    let svgURL = root.appendingPathComponent("\(id).svg")
                    if let img = NSImage(contentsOf: svgURL) {
                        img.isTemplate = true
                        loaded.append((id, img))
                        break
                    }
                    let pngURL = root.appendingPathComponent("\(id).png")
                    if let img = NSImage(contentsOf: pngURL) {
                        img.isTemplate = true
                        loaded.append((id, img))
                        break
                    }
                }
            }
            await MainActor.run {
                for (id, img) in loaded where self.rawPresetImageCache[id] == nil {
                    self.rawPresetImageCache[id] = img
                }
            }
        }
    }

    // MARK: - Image Loading & Rendering (Zero-Copy Quantized Cache)

    public func presetImage(for id: String, pointSize: CGFloat = 18) -> NSImage? {
        let bucket = Int(round(pointSize * 2))
        let sizedKey = "\(id)@\(bucket)"
        if let hit = sizedPresetImageCache[sizedKey] {
            return hit
        }

        let base: NSImage
        if let raw = rawPresetImageCache[id] {
            base = raw
        } else {
            var found: NSImage?
            for root in presetResourceRoots {
                for ext in ["svg", "png"] {
                    let url = root.appendingPathComponent("\(id).\(ext)")
                    if let img = NSImage(contentsOf: url) {
                        img.isTemplate = true
                        found = img
                        break
                    }
                }
                if found != nil { break }
            }
            guard let loaded = found else { return nil }
            rawPresetImageCache[id] = loaded
            base = loaded
        }

        let sized = (base.copy() as? NSImage) ?? base
        sized.size = NSSize(width: pointSize, height: pointSize)
        sized.isTemplate = true
        sizedPresetImageCache[sizedKey] = sized
        return sized
    }

    public func customImage(for item: CustomMenuBarIcon, pointSize: CGFloat = 18) -> NSImage? {
        let bucket = Int(round(pointSize * 2))
        let key = "\(item.id)@\(bucket)_\(item.isTemplate ? 1 : 0)"
        if let cached = customImageCache[key] {
            return cached
        }
        let url = storageDirectory.appendingPathComponent(item.fileName)
        guard let img = NSImage(contentsOf: url) else { return nil }
        img.size = NSSize(width: pointSize, height: pointSize)
        img.isTemplate = item.isTemplate
        customImageCache[key] = img
        return img
    }

    /// Renders an 18×18pt (or user-selected `iconScale` / custom size) image ready for `NSStatusBarButton` or `NSMenuItem`.
    public func image(for target: MenuBarIconSelection? = nil, pointSize: CGFloat? = nil) -> NSImage {
        let resolvedSize = pointSize ?? iconScale.pointSize
        let resolved = target ?? selection
        switch resolved {
        case .defaultLiquid:
            let bucket = Int(round(resolvedSize * 2))
            if let hit = defaultLiquidImageCache[bucket] {
                return hit
            }
            let img = Self.makeDefaultLiquidTemplateIcon(pointSize: resolvedSize)
            defaultLiquidImageCache[bucket] = img
            return img
        case .preset(let id):
            if let img = presetImage(for: id, pointSize: resolvedSize) {
                return img
            }
            return image(for: .defaultLiquid, pointSize: resolvedSize)
        case .custom(let id):
            if let item = customIcons.first(where: { $0.id == id }),
               let img = customImage(for: item, pointSize: resolvedSize) {
                return img
            }
            return image(for: .defaultLiquid, pointSize: resolvedSize)
        }
    }

    /// Crisp 18×18 monochrome template icon matching AgentGauge's signature Liquid Wave Vessel.
    public static func makeDefaultLiquidTemplateIcon(pointSize: CGFloat = 18) -> NSImage {
        let size = NSSize(width: pointSize, height: pointSize)
        let s = pointSize / 18.0
        let img = NSImage(size: size, flipped: false) { _ in
            let rect = NSRect(x: 1.8 * s, y: 1.8 * s, width: 14.4 * s, height: 14.4 * s)
            let squircle = NSBezierPath(roundedRect: rect, xRadius: 3.6 * s, yRadius: 3.6 * s)

            NSColor.black.setStroke()
            squircle.lineWidth = 1.4 * s
            squircle.stroke()

            NSGraphicsContext.saveGraphicsState()
            let inner = NSBezierPath(roundedRect: rect.insetBy(dx: 1.15 * s, dy: 1.15 * s), xRadius: 2.5 * s, yRadius: 2.5 * s)
            inner.addClip()

            let backWave = NSBezierPath()
            backWave.move(to: NSPoint(x: 2.2 * s, y: 9.8 * s))
            backWave.curve(
                to: NSPoint(x: 15.8 * s, y: 9.6 * s),
                controlPoint1: NSPoint(x: 6.2 * s, y: 11.8 * s),
                controlPoint2: NSPoint(x: 11.2 * s, y: 7.8 * s)
            )
            NSColor.black.withAlphaComponent(0.48).setStroke()
            backWave.lineWidth = 1.0 * s
            backWave.stroke()

            let front = NSBezierPath()
            front.windingRule = .evenOdd
            front.move(to: NSPoint(x: 2.0 * s, y: 2.0 * s))
            front.line(to: NSPoint(x: 2.0 * s, y: 8.2 * s))
            front.curve(
                to: NSPoint(x: 16.0 * s, y: 8.6 * s),
                controlPoint1: NSPoint(x: 6.4 * s, y: 6.4 * s),
                controlPoint2: NSPoint(x: 11.4 * s, y: 10.6 * s)
            )
            front.line(to: NSPoint(x: 16.0 * s, y: 2.0 * s))
            front.close()

            front.appendOval(in: NSRect(x: 5.5 * s, y: 4.1 * s, width: 2.3 * s, height: 2.3 * s))

            NSColor.black.setFill()
            front.fill()
            NSGraphicsContext.restoreGraphicsState()
            return true
        }
        img.isTemplate = true
        return img
    }

    // MARK: - Persistence & Normalization Helpers

    private static func loadCustomIndex(from dir: URL) -> [CustomMenuBarIcon] {
        let indexURL = dir.appendingPathComponent("index.json")
        guard let data = try? Data(contentsOf: indexURL),
              let items = try? JSONDecoder().decode([CustomMenuBarIcon].self, from: data) else {
            return []
        }
        let fm = FileManager.default
        return items.filter { fm.fileExists(atPath: dir.appendingPathComponent($0.fileName).path) }
    }

    private func persistCustomIndex() {
        let fm = FileManager.default
        try? fm.createDirectory(at: storageDirectory, withIntermediateDirectories: true)
        let indexURL = storageDirectory.appendingPathComponent("index.json")
        if let data = try? JSONEncoder().encode(customIcons) {
            try? data.write(to: indexURL, options: .atomic)
            try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: indexURL.path)
        }
    }

    /// Normalizes any imported image to a crisp centered 72×72 PNG.
    /// If `asMonochromeTemplate` is true and the source image has an opaque light background (like a JPG or white-canvas PNG),
    /// knocks out the light background into smooth anti-aliased alpha so it adapts natively to Dark/Light macOS Menu Bars!
    public static func normalizeToMenuBarPNG(_ source: NSImage, asMonochromeTemplate: Bool) -> Data? {
        let pixelDim = 72
        let targetInner: CGFloat = 60

        guard let srcCG = source.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            return nil
        }

        let sw = CGFloat(srcCG.width)
        let sh = CGFloat(srcCG.height)
        guard sw > 0, sh > 0 else { return nil }

        let scale = min(targetInner / sw, targetInner / sh)
        let drawW = max(1, (sw * scale).rounded())
        let drawH = max(1, (sh * scale).rounded())
        let drawX = ((CGFloat(pixelDim) - drawW) / 2.0).rounded()
        let drawY = ((CGFloat(pixelDim) - drawH) / 2.0).rounded()

        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pixelDim,
            pixelsHigh: pixelDim,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: pixelDim * 4,
            bitsPerPixel: 32
        ) else {
            return nil
        }

        NSGraphicsContext.saveGraphicsState()
        guard let ctx = NSGraphicsContext(bitmapImageRep: rep) else {
            NSGraphicsContext.restoreGraphicsState()
            return nil
        }
        NSGraphicsContext.current = ctx
        ctx.imageInterpolation = .high
        let cgCtx = ctx.cgContext
        cgCtx.clear(CGRect(x: 0, y: 0, width: pixelDim, height: pixelDim))
        cgCtx.draw(srcCG, in: CGRect(x: drawX, y: drawY, width: drawW, height: drawH))
        NSGraphicsContext.restoreGraphicsState()

        if asMonochromeTemplate, let ptr = rep.bitmapData {
            // Detect whether corners inside the drawn rect are opaque white (e.g. JPEG or white-background icon)
            var opaqueWhiteCorners = 0
            let samplePts = [
                (Int(drawX), Int(drawY)),
                (min(pixelDim - 1, Int(drawX + drawW) - 1), Int(drawY)),
                (Int(drawX), min(pixelDim - 1, Int(drawY + drawH) - 1)),
                (min(pixelDim - 1, Int(drawX + drawW) - 1), min(pixelDim - 1, Int(drawY + drawH) - 1))
            ]
            for (px, py) in samplePts {
                let off = (py * pixelDim + px) * 4
                let r = ptr[off], g = ptr[off + 1], b = ptr[off + 2], a = ptr[off + 3]
                if a > 235 && r > 220 && g > 220 && b > 220 {
                    opaqueWhiteCorners += 1
                }
            }
            let knockOutWhite = (opaqueWhiteCorners >= 3)

            for i in 0..<(pixelDim * pixelDim) {
                let off = i * 4
                let r = Double(ptr[off])
                let g = Double(ptr[off + 1])
                let b = Double(ptr[off + 2])
                let a = Double(ptr[off + 3])
                if a < 4 {
                    ptr[off] = 0; ptr[off + 1] = 0; ptr[off + 2] = 0; ptr[off + 3] = 0
                    continue
                }
                if knockOutWhite {
                    let lum = 0.299 * r + 0.587 * g + 0.114 * b
                    let normA = max(0.0, min(1.0, (234.0 - lum) / (234.0 - 46.0)))
                    let finalA = UInt8((normA * (a / 255.0) * 255.0).rounded())
                    ptr[off] = 0
                    ptr[off + 1] = 0
                    ptr[off + 2] = 0
                    ptr[off + 3] = finalA
                } else {
                    // Already transparent artwork: keep clean alpha silhouette as monochrome black template
                    ptr[off] = 0
                    ptr[off + 1] = 0
                    ptr[off + 2] = 0
                }
            }
        }

        return rep.representation(using: .png, properties: [:])
    }
}
