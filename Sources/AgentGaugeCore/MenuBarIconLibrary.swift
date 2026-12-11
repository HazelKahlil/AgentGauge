import AppKit
import Combine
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

    /// Complete 60 curated monochrome template SVG icons bundled in `Resources/MenuBarIcons/`.
    public static let presets: [MenuBarIconPreset] = [
        // 液位量规 / Gauges (15)
        .init(id: "gauge-dial-wave", title: "液位表盘", englishTitle: "Liquid Dial", category: .gauges, keywords: ["dial", "wave", "gauge", "表盘", "液位"]),
        .init(id: "gauge-bar-vertical", title: "竖向刻度柱", englishTitle: "Vertical Gauge", category: .gauges, keywords: ["bar", "vertical", "meter", "刻度", "量柱"]),
        .init(id: "gauge-dial-drop", title: "水波仪表盘", englishTitle: "Wave Dial", category: .gauges, keywords: ["dial", "water", "meter", "水波", "仪表"]),
        .init(id: "gauge-beaker", title: "刻度烧杯", englishTitle: "Graduated Beaker", category: .gauges, keywords: ["beaker", "lab", "measure", "烧杯", "量杯"]),
        .init(id: "gauge-dual-pill", title: "双柱量规", englishTitle: "Dual Pill Gauge", category: .gauges, keywords: ["dual", "twin", "pill", "双柱", "双池"]),
        .init(id: "gauge-dual-capsule", title: "双液位胶囊", englishTitle: "Dual Capsules", category: .gauges, keywords: ["capsule", "dual", "level", "胶囊", "双池"]),
        .init(id: "gauge-flask-bubbles", title: "气泡圆底瓶", englishTitle: "Bubble Flask", category: .gauges, keywords: ["flask", "potion", "bubble", "烧瓶", "气泡"]),
        .init(id: "gauge-fuel-50", title: "燃油余量表", englishTitle: "Fuel Gauge", category: .gauges, keywords: ["fuel", "50%", "quota", "油表", "余量"]),
        .init(id: "gauge-barrel-tube", title: "储液桶量计", englishTitle: "Tank Barrel", category: .gauges, keywords: ["barrel", "tank", "drum", "油桶", "液位"]),
        .init(id: "gauge-twin-tanks", title: "双联液位罐", englishTitle: "Twin Tanks", category: .gauges, keywords: ["tank", "twin", "dual", "双罐", "双池"]),
        .init(id: "gauge-chat-level", title: "液位气泡框", englishTitle: "Level Bubble", category: .gauges, keywords: ["chat", "bubble", "wave", "气泡", "对话"]),
        .init(id: "gauge-drop-dial", title: "水滴刻度盘", englishTitle: "Droplet Dial", category: .gauges, keywords: ["drop", "water", "dial", "水滴", "表盘"]),
        .init(id: "gauge-wave-pulse", title: "液位脉冲屏", englishTitle: "Wave Pulse", category: .gauges, keywords: ["pulse", "wave", "monitor", "脉冲", "心电"]),
        .init(id: "gauge-speed-ring", title: "极简表盘", englishTitle: "Minimal Dial", category: .gauges, keywords: ["speed", "dial", "minimal", "表盘", "极简"]),
        .init(id: "gauge-tachometer", title: "指针转速表", englishTitle: "Tachometer", category: .gauges, keywords: ["speed", "rpm", "rate", "转速", "速率"]),

        // 算力仪表 / Compute (11)
        .init(id: "compute-terminal-box", title: "终端窗口", englishTitle: "Terminal Box", category: .compute, keywords: ["cli", "terminal", "code", "终端", "代码"]),
        .init(id: "compute-terminal-chat", title: "星光终端", englishTitle: "Spark Terminal", category: .compute, keywords: ["cli", "terminal", "ai", "spark", "终端", "星光"]),
        .init(id: "compute-meter-case", title: "算力仪表箱", englishTitle: "Meter Briefcase", category: .compute, keywords: ["case", "work", "meter", "公文包", "工具箱"]),
        .init(id: "compute-radar", title: "扫描雷达", englishTitle: "Radar Scope", category: .compute, keywords: ["radar", "scan", "monitor", "雷达", "监测"]),
        .init(id: "compute-donut-chart", title: "环形占比图", englishTitle: "Donut Chart", category: .compute, keywords: ["chart", "pie", "donut", "环形", "占比"]),
        .init(id: "compute-signal-bars", title: "阶梯柱状图", englishTitle: "Signal Bars", category: .compute, keywords: ["bars", "signal", "stats", "柱状", "统计"]),
        .init(id: "compute-api-coins", title: "API 币堆", englishTitle: "API Stack", category: .compute, keywords: ["api", "token", "coin", "cost", "花费", "金币"]),
        .init(id: "compute-api-meter", title: "API 额度槽", englishTitle: "API Meter", category: .compute, keywords: ["api", "quota", "percent", "额度", "接口"]),
        .init(id: "compute-balance-scale", title: "算力天平", englishTitle: "Balance Scale", category: .compute, keywords: ["scale", "balance", "cost", "天平", "平衡"]),
        .init(id: "compute-piggy-bank", title: "算力存钱罐", englishTitle: "Piggy Bank", category: .compute, keywords: ["piggy", "save", "budget", "存钱罐", "省钱"]),
        .init(id: "compute-bar-screen", title: "图表监控屏", englishTitle: "Chart Monitor", category: .compute, keywords: ["screen", "chart", "dashboard", "监控", "图表"]),

        // AI 智能 / Agents (6)
        .init(id: "agent-satellite", title: "信号雷达锅", englishTitle: "Satellite Dish", category: .agents, keywords: ["satellite", "signal", "sync", "卫星", "信号"]),
        .init(id: "agent-sparkles", title: "AI 星芒", englishTitle: "AI Sparkles", category: .agents, keywords: ["sparkle", "ai", "magic", "gemini", "星芒", "星星"]),
        .init(id: "agent-node-smile", title: "微笑节点网", englishTitle: "Smile Nodes", category: .agents, keywords: ["node", "network", "agent", "节点", "网络"]),
        .init(id: "agent-brain-profile", title: "神经网络脑", englishTitle: "Neural Mind", category: .agents, keywords: ["brain", "neural", "llm", "大脑", "思考"]),
        .init(id: "agent-astro-cat", title: "宇航猫", englishTitle: "Astro Cat", category: .agents, keywords: ["cat", "astro", "space", "宇航", "猫"]),
        .init(id: "agent-brain-bar", title: "思考进度条", englishTitle: "Mind Meter", category: .agents, keywords: ["brain", "progress", "think", "思考", "进度"]),

        // 效率生活 / Focus (9)
        .init(id: "focus-tea-cup", title: "液位茶杯", englishTitle: "Liquid Mug", category: .focus, keywords: ["cup", "tea", "coffee", "茶杯", "水杯"]),
        .init(id: "focus-teapot", title: "蒸汽茶壶", englishTitle: "Steam Teapot", category: .focus, keywords: ["teapot", "tea", "brew", "茶壶", "泡茶"]),
        .init(id: "focus-coffee-cup", title: "浓香咖啡杯", englishTitle: "Hot Coffee", category: .focus, keywords: ["coffee", "cup", "hot", "咖啡", "提神"]),
        .init(id: "focus-hourglass", title: "专注沙漏", englishTitle: "Hourglass", category: .focus, keywords: ["hourglass", "timer", "reset", "沙漏", "倒计时"]),
        .init(id: "focus-bicycle", title: "轻骑单车", englishTitle: "Bicycle", category: .focus, keywords: ["bike", "bicycle", "ride", "单车", "骑行"]),
        .init(id: "focus-carafe", title: "手冲咖啡壶", englishTitle: "Coffee Carafe", category: .focus, keywords: ["carafe", "coffee", "pot", "咖啡壶", "手冲"]),
        .init(id: "focus-mug-steam", title: "暖手咖啡杯", englishTitle: "Steaming Mug", category: .focus, keywords: ["mug", "coffee", "steam", "咖啡杯", "热饮"]),
        .init(id: "focus-sprout", title: "盆栽嫩芽", englishTitle: "Potted Sprout", category: .focus, keywords: ["plant", "sprout", "grow", "植物", "绿植"]),
        .init(id: "focus-brew-pot", title: "玻璃茶壶", englishTitle: "Glass Teapot", category: .focus, keywords: ["teapot", "glass", "liquid", "茶壶", "液位"]),

        // 趣味萌宠 / Mascot (19)
        .init(id: "mascot-owl-face", title: "大眼猫头鹰", englishTitle: "Owl Face", category: .mascot, keywords: ["owl", "night", "bird", "猫头鹰", "熬夜"]),
        .init(id: "mascot-cat-face", title: "乖巧小猫", englishTitle: "Cute Cat", category: .mascot, keywords: ["cat", "kitty", "pet", "小猫", "猫咪"]),
        .init(id: "mascot-puppy-face", title: "垂耳小狗", englishTitle: "Cute Puppy", category: .mascot, keywords: ["dog", "puppy", "pet", "小狗", "狗狗"]),
        .init(id: "mascot-bunny-face", title: "长耳小兔", englishTitle: "Cute Bunny", category: .mascot, keywords: ["rabbit", "bunny", "cute", "兔子", "小兔"]),
        .init(id: "mascot-bear-face", title: "圆耳小熊", englishTitle: "Cute Bear", category: .mascot, keywords: ["bear", "cute", "pet", "小熊", "熊"]),
        .init(id: "mascot-fox-face", title: "灵动小狐", englishTitle: "Cute Fox", category: .mascot, keywords: ["fox", "smart", "cute", "狐狸", "小狐"]),
        .init(id: "mascot-crown-octopus", title: "皇冠小章鱼", englishTitle: "Crown Octopus", category: .mascot, keywords: ["octopus", "crown", "king", "章鱼", "皇冠"]),
        .init(id: "mascot-whale", title: "喷水鲸鱼", englishTitle: "Spout Whale", category: .mascot, keywords: ["whale", "ocean", "water", "鲸鱼", "海洋"]),
        .init(id: "mascot-squirrel", title: "捧果松鼠", englishTitle: "Squirrel", category: .mascot, keywords: ["squirrel", "acorn", "cute", "松鼠"]),
        .init(id: "mascot-bird", title: "枝头小鸟", englishTitle: "Songbird", category: .mascot, keywords: ["bird", "fly", "tweet", "小鸟", "鸟"]),
        .init(id: "mascot-hedgehog", title: "小刺猬", englishTitle: "Hedgehog", category: .mascot, keywords: ["hedgehog", "cute", "pet", "刺猬"]),
        .init(id: "mascot-dolphin", title: "跃海海豚", englishTitle: "Dolphin", category: .mascot, keywords: ["dolphin", "wave", "ocean", "海豚"]),
        .init(id: "mascot-snail", title: "慢行蜗牛", englishTitle: "Snail", category: .mascot, keywords: ["snail", "slow", "shell", "蜗牛"]),
        .init(id: "mascot-dino", title: "小恐龙", englishTitle: "Little Dino", category: .mascot, keywords: ["dino", "dinosaur", "trex", "恐龙"]),
        .init(id: "mascot-owl-stand", title: "站姿猫头鹰", englishTitle: "Standing Owl", category: .mascot, keywords: ["owl", "bird", "wise", "猫头鹰"]),
        .init(id: "mascot-music-cat", title: "耳机猫", englishTitle: "Music Cat", category: .mascot, keywords: ["cat", "headphones", "lofi", "耳机猫", "音乐"]),
        .init(id: "mascot-robo-dog", title: "天线小狗", englishTitle: "Robo Dog", category: .mascot, keywords: ["dog", "robot", "antenna", "机器狗", "小狗"]),
        .init(id: "mascot-octopus", title: "微笑小章鱼", englishTitle: "Smile Octopus", category: .mascot, keywords: ["octopus", "multi", "agent", "章鱼"]),
        .init(id: "mascot-ruler-owl", title: "刻度猫头鹰", englishTitle: "Ruler Owl", category: .mascot, keywords: ["owl", "ruler", "gauge", "刻度", "猫头鹰"]),
    ]

    /// Hand-picked quick-switch favorites covering all 5 visual categories.
    public static let quickFavoritePresetIDs: [String] = [
        "gauge-dial-wave",
        "gauge-fuel-50",
        "compute-terminal-chat",
        "compute-api-meter",
        "agent-sparkles",
        "agent-astro-cat",
        "focus-coffee-cup",
        "focus-hourglass",
        "mascot-cat-face",
        "mascot-whale",
        "mascot-dino",
    ]

    @Published public private(set) var selection: MenuBarIconSelection
    @Published public private(set) var iconScale: MenuBarIconScale
    @Published public private(set) var customIcons: [CustomMenuBarIcon]
    @Published public private(set) var recentPresetIDs: [String]

    /// Synchronous post-mutation signal fired strictly AFTER `selection`, `iconScale`, or `customIcons`
    /// have already been written (avoids `@Published`'s `willSet` trap where synchronous listeners read stale values!).
    public let didChange = PassthroughSubject<Void, Never>()

    private let defaults: UserDefaults
    private let storageDirectory: URL
    private let presetResourceRoots: [URL]
    private var rawPresetImageCache: [String: NSImage] = [:]
    private var sizedPresetImageCache: [String: NSImage] = [:]
    private var defaultLiquidImageCache: [Int: NSImage] = [:]
    private var customImageCache: [String: NSImage] = [:]
    private var tintedCGImageCache: [String: CGImage] = [:]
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
        let changed = (selection != newSelection)
        selection = newSelection
        if case .preset(let id) = newSelection {
            var updated = recentPresetIDs.filter { $0 != id }
            updated.insert(id, at: 0)
            recentPresetIDs = Array(updated.prefix(6))
            defaults.set(recentPresetIDs, forKey: Self.recentsDefaultsKey)
        }
        if let data = try? JSONEncoder().encode(newSelection) {
            defaults.set(data, forKey: Self.selectionDefaultsKey)
        }
        if changed {
            didChange.send()
        }
    }

    public func setScale(_ newScale: MenuBarIconScale) {
        guard iconScale != newScale else { return }
        iconScale = newScale
        defaults.set(newScale.rawValue, forKey: Self.scaleDefaultsKey)
        didChange.send()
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
        didChange.send()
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
        } else {
            didChange.send()
        }
    }

    private func invalidateCustomCache(for id: String) {
        let prefix = "\(id)@"
        customImageCache = customImageCache.filter { !$0.key.hasPrefix(prefix) }
        tintedCGImageCache = tintedCGImageCache.filter { !$0.key.contains(id) }
    }

    /// Pre-rasterizes all 60 curated SVG templates at crisp 2x Retina into immutable bitmap NSImages off `@MainActor`
    /// so every menu open, hover, and status bar switch has 0ms disk I/O and 0ms CPU SVG parsing.
    public func prewarmPresetsAsync() {
        guard !didPrewarm else { return }
        didPrewarm = true
        let roots = presetResourceRoots
        let ids = Self.presets.map(\.id)
        Task.detached(priority: .utility) {
            var loaded: [(String, NSImage, NSImage, NSImage)] = []
            loaded.reserveCapacity(ids.count)
            for id in ids {
                var base: NSImage?
                for root in roots {
                    let svgURL = root.appendingPathComponent("\(id).svg")
                    if let img = NSImage(contentsOf: svgURL) {
                        img.isTemplate = true
                        base = img
                        break
                    }
                    let pngURL = root.appendingPathComponent("\(id).png")
                    if let img = NSImage(contentsOf: pngURL) {
                        img.isTemplate = true
                        base = img
                        break
                    }
                }
                if let base,
                   let r18 = Self.rasterizeTemplateBitmap(base, pointSize: 18),
                   let r20 = Self.rasterizeTemplateBitmap(base, pointSize: 20) {
                    loaded.append((id, base, r18, r20))
                }
            }
            await MainActor.run {
                for (id, base, r18, r20) in loaded {
                    if self.rawPresetImageCache[id] == nil {
                        self.rawPresetImageCache[id] = base
                    }
                    let k18 = "\(id)@36"
                    if self.sizedPresetImageCache[k18] == nil {
                        self.sizedPresetImageCache[k18] = r18
                    }
                    let k20 = "\(id)@40"
                    if self.sizedPresetImageCache[k20] == nil {
                        self.sizedPresetImageCache[k20] = r20
                    }
                }
            }
        }
    }

    /// Converts an SVG or vector NSImage into a crisp 2x Retina bitmap template NSImage once so AppKit/WindowServer
    /// can blit it instantaneously without re-parsing SVG paths on every redraw.
    nonisolated private static func rasterizeTemplateBitmap(_ source: NSImage, pointSize: CGFloat) -> NSImage? {
        let scale: CGFloat = 2.0
        let px = max(1, Int((pointSize * scale).rounded()))
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: px,
            pixelsHigh: px,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else { return nil }
        rep.size = NSSize(width: pointSize, height: pointSize)

        NSGraphicsContext.saveGraphicsState()
        guard let ctx = NSGraphicsContext(bitmapImageRep: rep) else {
            NSGraphicsContext.restoreGraphicsState()
            return nil
        }
        NSGraphicsContext.current = ctx
        ctx.imageInterpolation = .high
        source.draw(
            in: NSRect(x: 0, y: 0, width: pointSize, height: pointSize),
            from: .zero,
            operation: .copy,
            fraction: 1.0
        )
        NSGraphicsContext.restoreGraphicsState()

        let out = NSImage(size: NSSize(width: pointSize, height: pointSize))
        out.addRepresentation(rep)
        out.isTemplate = source.isTemplate
        return out
    }

    /// Returns a pre-baked 2x Retina tinted `CGImage` ready for microsecond `CGContext.draw` blitting
    /// (zero transparency-layer allocation and zero SVG re-rasterization during 120Hz hover!).
    public func cachedDisplayCGImage(
        for target: MenuBarIconSelection,
        pointSize: CGFloat,
        tint: NSColor
    ) -> CGImage? {
        let img = image(for: target, pointSize: pointSize)
        let bucket = Int(round(pointSize * 2))
        let srgb = tint.usingColorSpace(.sRGB) ?? tint
        let r8 = Int(round(srgb.redComponent * 255))
        let g8 = Int(round(srgb.greenComponent * 255))
        let b8 = Int(round(srgb.blueComponent * 255))
        let a8 = Int(round(srgb.alphaComponent * 255))
        let selKey: String = {
            switch target {
            case .defaultLiquid: return "def"
            case .preset(let id): return "p_\(id)"
            case .custom(let id): return "c_\(id)_\(img.isTemplate ? 1 : 0)"
            }
        }()
        let cacheKey = "\(selKey)@\(bucket)_\(img.isTemplate ? "\(r8)_\(g8)_\(b8)_\(a8)" : "orig")"
        if let hit = tintedCGImageCache[cacheKey] {
            return hit
        }

        let scale: CGFloat = 2.0
        let px = max(1, Int((pointSize * scale).rounded()))
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: px,
            pixelsHigh: px,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else { return nil }
        rep.size = NSSize(width: pointSize, height: pointSize)

        NSGraphicsContext.saveGraphicsState()
        guard let ctx = NSGraphicsContext(bitmapImageRep: rep) else {
            NSGraphicsContext.restoreGraphicsState()
            return nil
        }
        NSGraphicsContext.current = ctx
        ctx.imageInterpolation = .high
        let drawRect = NSRect(x: 0, y: 0, width: pointSize, height: pointSize)
        img.draw(in: drawRect, from: .zero, operation: .sourceOver, fraction: 1.0)
        if img.isTemplate {
            let cg = ctx.cgContext
            cg.setBlendMode(.sourceIn)
            cg.setFillColor(srgb.cgColor)
            cg.fill(drawRect)
        }
        NSGraphicsContext.restoreGraphicsState()

        guard let cgImg = rep.cgImage else { return nil }
        // Bound cache cleanly (at most ~400 entries = ~2.5 MB across all sizes/themes)
        if tintedCGImageCache.count > 420 {
            tintedCGImageCache.removeAll(keepingCapacity: true)
        }
        tintedCGImageCache[cacheKey] = cgImg
        return cgImg
    }

    // MARK: - Image Loading & Rendering (Zero-Copy Pre-Rasterized Retina Cache)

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

        let sized = Self.rasterizeTemplateBitmap(base, pointSize: pointSize) ?? {
            let c = (base.copy() as? NSImage) ?? base
            c.size = NSSize(width: pointSize, height: pointSize)
            c.isTemplate = true
            return c
        }()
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
