import AppKit
import Foundation

/// Authentication / data-acquisition model for a provider, driving both UI setup forms
/// and runtime refresh strategy without hardcoded per-agent switch sprawl.
public enum ProviderAuthKind: Sendable, Equatable {
    /// Local CLI, IDE XML/SQLite, or desktop daemon (no user-entered secret required).
    case nativeLocal
    /// Requires (or optionally accepts) a user-pasted API key / bearer token.
    case apiKey(optional: Bool, placeholder: String, helpURL: URL?, hint: String)
    /// Self-hosted or custom gateway requiring both a base URL and an API key / token.
    case keyAndGateway(keyPlaceholder: String, gatewayPlaceholder: String, helpURL: URL?, hint: String)
    /// Authenticated via the user's signed-in default browser session (and optional manual Cookie header).
    case browserSession(loginURL: URL, allowsManualCookie: Bool, hint: String)
    /// Reads Chromium `localStorage` / local IDE cache, with optional pasted key/token fallback.
    case browserStorage(loginURL: URL, keyPlaceholder: String?, hint: String)

    public var badgeLabel: String {
        switch self {
        case .nativeLocal: return "本地"
        case .apiKey(let optional, _, _, _): return optional ? "本地/Key" : "API Key"
        case .keyAndGateway: return "自建网关"
        case .browserSession: return "网页会话"
        case .browserStorage: return "浏览器/Key"
        }
    }

    public var acceptsAPIKey: Bool {
        switch self {
        case .apiKey, .keyAndGateway: return true
        case .browserStorage(_, let placeholder, _): return placeholder != nil
        case .nativeLocal, .browserSession: return false
        }
    }

    public var requiresGatewayURL: Bool {
        if case .keyAndGateway = self { return true }
        return false
    }

    public var acceptsManualCookie: Bool {
        if case .browserSession(_, let allows, _) = self { return allows }
        return false
    }
}

public struct ProviderSiteOption: Sendable, Equatable, Identifiable {
    public let id: String
    public let label: String
    public let shortLabel: String
    public let baseURL: String
    public let loginURL: String

    public init(id: String, label: String, shortLabel: String, baseURL: String, loginURL: String) {
        self.id = id
        self.label = label
        self.shortLabel = shortLabel
        self.baseURL = baseURL
        self.loginURL = loginURL
    }
}

public struct ProviderCatalogEntry: Sendable {
    public let category: AgentCategory
    public let displayName: String
    public let shortName: String
    public let accentHex: String
    public let themeColorName: String
    public let bundleIdentifiers: [String]
    public let webLoginURLString: String?
    public let usesWebKitSessionForQuota: Bool
    public let supportsDirectBrowserCookieSync: Bool
    public let localAuthGuidance: String?
    public let cookieDomainSuffixes: [String]
    public let extraCookieRequestHosts: [String]
    public let authKind: ProviderAuthKind
    public let siteOptions: [ProviderSiteOption]
    public let searchKeywords: [String]

    public init(
        category: AgentCategory,
        displayName: String,
        shortName: String,
        accentHex: String,
        themeColorName: String,
        bundleIdentifiers: [String] = [],
        webLoginURLString: String? = nil,
        usesWebKitSessionForQuota: Bool = false,
        supportsDirectBrowserCookieSync: Bool = false,
        localAuthGuidance: String? = nil,
        cookieDomainSuffixes: [String] = [],
        extraCookieRequestHosts: [String] = [],
        authKind: ProviderAuthKind = .nativeLocal,
        siteOptions: [ProviderSiteOption] = [],
        searchKeywords: [String] = []
    ) {
        self.category = category
        self.displayName = displayName
        self.shortName = shortName
        self.accentHex = accentHex
        self.themeColorName = themeColorName
        self.bundleIdentifiers = bundleIdentifiers
        self.webLoginURLString = webLoginURLString
        self.usesWebKitSessionForQuota = usesWebKitSessionForQuota
        self.supportsDirectBrowserCookieSync = supportsDirectBrowserCookieSync
        self.localAuthGuidance = localAuthGuidance
        self.cookieDomainSuffixes = cookieDomainSuffixes
        self.extraCookieRequestHosts = extraCookieRequestHosts
        self.authKind = authKind
        self.siteOptions = siteOptions
        self.searchKeywords = searchKeywords
    }
}

/// Central catalog of all 90 supported AI Coding Agents, Foundation Models, and API Gateways.
/// Preserves strict product-boundary isolation (`.gemini` vs `.antigravity` vs `.geminicli`;
/// `.grok` vs `.grokbot` vs `.grokcli`; `.kimi` vs `.kimicode`; `.chatglm` vs `.zai`).
public enum ProviderCatalog {
    public static func entry(for id: AgentID) -> ProviderCatalogEntry {
        if let entry = entries[id] {
            return entry
        }
        return ProviderCatalogEntry(
            category: .apiGateway,
            displayName: id.rawValue,
            shortName: id.rawValue,
            accentHex: "#587BA3",
            themeColorName: "钛雾蓝"
        )
    }

    private static func url(_ s: String) -> URL {
        URL(string: s)!
    }

    public static let entries: [AgentID: ProviderCatalogEntry] = [
        // =========================================================================
        // I · Coding Agents & AI IDEs (37)
        // =========================================================================
        .codex: ProviderCatalogEntry(
            category: .codingAgent,
            displayName: "ChatGPT / Codex",
            shortName: "Codex",
            accentHex: "#3E8C79",
            themeColorName: "OpenAI 翡翠绿",
            bundleIdentifiers: ["com.openai.codex", "com.openai.chat"],
            localAuthGuidance: "请在终端运行 `codex login` 完成登录，随后点击刷新",
            authKind: .nativeLocal,
            searchKeywords: ["openai", "chatgpt", "codex", "plus", "pro"]
        ),
        .antigravity: ProviderCatalogEntry(
            category: .codingAgent,
            displayName: "Antigravity",
            shortName: "Antigravity",
            accentHex: "#5479B2",
            themeColorName: "Gemini 宝石蓝",
            bundleIdentifiers: ["com.google.antigravity"],
            localAuthGuidance: "请在终端运行 `agy` 或打开 Antigravity 完成登录",
            authKind: .nativeLocal,
            searchKeywords: ["google", "agy", "antigravity", "ultra"]
        ),
        .claude: ProviderCatalogEntry(
            category: .codingAgent,
            displayName: "Claude",
            shortName: "Claude",
            accentHex: "#AD6E54",
            themeColorName: "Claude 陶土橙",
            bundleIdentifiers: ["com.anthropic.claudefordesktop"],
            webLoginURLString: "https://claude.ai/settings/usage",
            usesWebKitSessionForQuota: true,
            cookieDomainSuffixes: ["claude.ai"],
            authKind: .browserSession(loginURL: url("https://claude.ai/settings/usage"), allowsManualCookie: false, hint: "优先读取 Claude Code 本地凭据，或同步默认浏览器登录态"),
            searchKeywords: ["anthropic", "claude", "claude code", "max", "pro"]
        ),
        .cursor: ProviderCatalogEntry(
            category: .codingAgent,
            displayName: "Grok Build",
            shortName: "Grok Build",
            accentHex: "#7165AD",
            themeColorName: "Grok Build 棱镜紫",
            bundleIdentifiers: ["com.todesktop.230313mzl4w4u92", "com.xai.grokbuild", "ai.x.grokbuild"],
            webLoginURLString: "https://cursor.com/dashboard/spending",
            usesWebKitSessionForQuota: true,
            cookieDomainSuffixes: ["cursor.com"],
            extraCookieRequestHosts: ["www.cursor.com"],
            authKind: .browserSession(loginURL: url("https://cursor.com/dashboard/spending"), allowsManualCookie: false, hint: "优先读取 Cursor / Grok Build 本地会话，或同步浏览器登录态"),
            searchKeywords: ["cursor", "grok build", "ide", "anysphere"]
        ),
        .grokbot: ProviderCatalogEntry(
            category: .codingAgent,
            displayName: "Grok Bot",
            shortName: "Grok Bot",
            accentHex: "#B37452",
            themeColorName: "Grok Bot 曜橙",
            bundleIdentifiers: ["com.anysphere.sand", "ai.x.grokbot"],
            localAuthGuidance: "请打开 Grok Bot 桌面端登录 xAI 账号，随后点击刷新",
            authKind: .nativeLocal,
            searchKeywords: ["grok", "grok bot", "xai", "sand"]
        ),
        .windsurf: ProviderCatalogEntry(
            category: .codingAgent,
            displayName: "Windsurf",
            shortName: "Windsurf",
            accentHex: "#428E85",
            themeColorName: "Windsurf 浪潮青",
            bundleIdentifiers: ["com.exafunction.windsurf"],
            webLoginURLString: "https://windsurf.com/subscription/usage",
            usesWebKitSessionForQuota: true,
            cookieDomainSuffixes: ["windsurf.com", "codeium.com"],
            extraCookieRequestHosts: ["codeium.com"],
            authKind: .browserStorage(loginURL: url("https://windsurf.com/profile"), keyPlaceholder: nil, hint: "自动读取运行中的 Windsurf 本地服务、Chrome 浏览器登录态或网页会话"),
            searchKeywords: ["windsurf", "codeium", "cascade", "ide"]
        ),
        .workbuddy: ProviderCatalogEntry(
            category: .codingAgent,
            displayName: "WorkBuddy",
            shortName: "WorkBuddy",
            accentHex: "#498596",
            themeColorName: "腾讯云青蓝",
            bundleIdentifiers: ["com.tencent.workbuddy.mac", "com.tencent.codebuddy"],
            webLoginURLString: "https://www.codebuddy.cn/profile/plan",
            usesWebKitSessionForQuota: true,
            cookieDomainSuffixes: ["codebuddy.cn", "workbuddy.cn"],
            extraCookieRequestHosts: ["www.workbuddy.cn"],
            authKind: .browserSession(loginURL: url("https://www.codebuddy.cn/profile/plan"), allowsManualCookie: true, hint: "同步默认浏览器 CodeBuddy / WorkBuddy 会话或粘贴 Cookie"),
            searchKeywords: ["workbuddy", "codebuddy", "tencent", "腾讯"]
        ),
        .kimicode: ProviderCatalogEntry(
            category: .codingAgent,
            displayName: "Kimi Code",
            shortName: "Kimi Code",
            accentHex: "#4B749F",
            themeColorName: "Kimi Code 曜蓝",
            bundleIdentifiers: ["com.kimi.code.desktop", "com.moonshot.kimi-code", "com.moonshot.kimicode", "com.moonshot.KimiCode", "ai.moonshot.kimi-code", "cn.moonshot.kimi-code", "com.kimi.code"],
            webLoginURLString: "https://www.kimi.com/code/console",
            usesWebKitSessionForQuota: true,
            cookieDomainSuffixes: ["kimi.com", "kimi.ai"],
            extraCookieRequestHosts: ["kimi.com", "auth.kimi.com"],
            authKind: .browserSession(loginURL: url("https://www.kimi.com/code/console"), allowsManualCookie: false, hint: "优先读取 Kimi Code 本地凭据，或同步 kimi.com 浏览器会话"),
            searchKeywords: ["kimi", "kimi code", "moonshot", "月之暗面"]
        ),
        .trae: ProviderCatalogEntry(
            category: .codingAgent,
            displayName: "Trae",
            shortName: "Trae",
            accentHex: "#4C9468",
            themeColorName: "Trae 极光绿",
            bundleIdentifiers: ["com.trae.app", "com.bytedance.trae", "com.trae.cn"],
            webLoginURLString: "https://www.trae.ai/account-setting",
            usesWebKitSessionForQuota: true,
            cookieDomainSuffixes: ["trae.ai"],
            authKind: .browserSession(loginURL: url("https://www.trae.ai/account-setting"), allowsManualCookie: false, hint: "点击「登录同步」在默认浏览器登录 Trae"),
            searchKeywords: ["trae", "bytedance", "字节"]
        ),
        .kiro: ProviderCatalogEntry(
            category: .codingAgent,
            displayName: "Kiro",
            shortName: "Kiro",
            accentHex: "#7C62AD",
            themeColorName: "Kiro 幻紫",
            bundleIdentifiers: ["dev.kiro.desktop"],
            webLoginURLString: "https://app.kiro.dev",
            usesWebKitSessionForQuota: true,
            cookieDomainSuffixes: ["kiro.dev"],
            authKind: .nativeLocal,
            searchKeywords: ["kiro", "aws", "amazon", "acp"]
        ),
        .vscode: ProviderCatalogEntry(
            category: .codingAgent,
            displayName: "VS Code (Copilot)",
            shortName: "Copilot",
            accentHex: "#4878A8",
            themeColorName: "Copilot 钢蓝",
            bundleIdentifiers: ["com.microsoft.VSCode", "com.microsoft.VSCodeInsiders"],
            localAuthGuidance: "请在终端运行 `gh auth login` 完成 GitHub 登录",
            authKind: .nativeLocal,
            searchKeywords: ["vscode", "github", "copilot", "microsoft"]
        ),
        .qoder: ProviderCatalogEntry(
            category: .codingAgent,
            displayName: "Qoder",
            shortName: "Qoder",
            accentHex: "#6368A8",
            themeColorName: "Qoder 靛蓝",
            bundleIdentifiers: ["com.qoder.ide", "com.alibaba.qoder"],
            webLoginURLString: "https://qoder.com/account",
            usesWebKitSessionForQuota: true,
            supportsDirectBrowserCookieSync: true,
            cookieDomainSuffixes: ["qoder.com", "qoder.com.cn"],
            extraCookieRequestHosts: ["qoder.com.cn"],
            authKind: .browserSession(loginURL: url("https://qoder.com/account"), allowsManualCookie: true, hint: "自动读取 qoder.com / qoder.com.cn 浏览器会话，支持国际站与中国站切换"),
            siteOptions: [
                ProviderSiteOption(id: "intl", label: "国际站 (qoder.com)", shortLabel: "国际站", baseURL: "https://qoder.com", loginURL: "https://qoder.com/account"),
                ProviderSiteOption(id: "china", label: "中国站 (qoder.com.cn)", shortLabel: "中国站", baseURL: "https://qoder.com.cn", loginURL: "https://qoder.com.cn/account")
            ],
            searchKeywords: ["qoder", "alibaba", "阿里", "ide"]
        ),
        .zed: ProviderCatalogEntry(
            category: .codingAgent,
            displayName: "Zed",
            shortName: "Zed",
            accentHex: "#4A6FA5",
            themeColorName: "Zed 深海蓝",
            bundleIdentifiers: ["dev.zed.Zed", "dev.zed.Zed-Preview"],
            webLoginURLString: "https://zed.dev/account",
            usesWebKitSessionForQuota: true,
            supportsDirectBrowserCookieSync: true,
            cookieDomainSuffixes: ["zed.dev"],
            extraCookieRequestHosts: ["cloud.zed.dev"],
            authKind: .browserSession(loginURL: url("https://zed.dev/account"), allowsManualCookie: true, hint: "自动读取 zed.dev 浏览器会话直连账单接口"),
            searchKeywords: ["zed", "editor", "ide"]
        ),
        .warp: ProviderCatalogEntry(
            category: .codingAgent,
            displayName: "Warp",
            shortName: "Warp",
            accentHex: "#4A86A8",
            themeColorName: "Warp 霓虹蓝",
            bundleIdentifiers: ["dev.warp.Warp-Stable", "dev.warp.Warp"],
            webLoginURLString: "https://app.warp.dev/billing",
            usesWebKitSessionForQuota: true,
            cookieDomainSuffixes: ["warp.dev"],
            authKind: .apiKey(optional: true, placeholder: "wk-1.xxx（Warp API Key）", helpURL: url("https://app.warp.dev/billing"), hint: "填写 Warp API Key 直连 GraphQL 用量接口，或同步浏览器会话"),
            searchKeywords: ["warp", "terminal", "终端"]
        ),
        .devin: ProviderCatalogEntry(
            category: .codingAgent,
            displayName: "Devin",
            shortName: "Devin",
            accentHex: "#458C86",
            themeColorName: "Devin 碧青",
            bundleIdentifiers: ["ai.cognition.devin", "com.cognition.devin"],
            webLoginURLString: "https://app.devin.ai/settings/billing",
            usesWebKitSessionForQuota: true,
            cookieDomainSuffixes: ["devin.ai"],
            authKind: .browserStorage(loginURL: url("https://app.devin.ai/settings/billing"), keyPlaceholder: "<BearerToken> <org-id>（可选）", hint: "自动读取浏览器 Devin 会话或本地 IDE 缓存，也可粘贴 Token + Org ID"),
            searchKeywords: ["devin", "cognition", "acu"]
        ),
        .intellij: ProviderCatalogEntry(
            category: .codingAgent,
            displayName: "IntelliJ IDEA",
            shortName: "IDEA",
            accentHex: "#AD5F6E",
            themeColorName: "JetBrains 绯红",
            bundleIdentifiers: ["com.jetbrains.intellij", "com.jetbrains.intellij.ce"],
            webLoginURLString: "https://account.jetbrains.com",
            usesWebKitSessionForQuota: true,
            cookieDomainSuffixes: ["jetbrains.com"],
            authKind: .nativeLocal,
            searchKeywords: ["intellij", "idea", "jetbrains", "java"]
        ),
        .pycharm: ProviderCatalogEntry(
            category: .codingAgent,
            displayName: "PyCharm",
            shortName: "PyCharm",
            accentHex: "#4A9476",
            themeColorName: "PyCharm 翠绿",
            bundleIdentifiers: ["com.jetbrains.pycharm", "com.jetbrains.pycharm.ce"],
            webLoginURLString: "https://account.jetbrains.com",
            usesWebKitSessionForQuota: true,
            cookieDomainSuffixes: ["jetbrains.com"],
            authKind: .nativeLocal,
            searchKeywords: ["pycharm", "jetbrains", "python"]
        ),
        .webstorm: ProviderCatalogEntry(
            category: .codingAgent,
            displayName: "WebStorm",
            shortName: "WebStorm",
            accentHex: "#468996",
            themeColorName: "WebStorm 湖青",
            bundleIdentifiers: ["com.jetbrains.WebStorm"],
            webLoginURLString: "https://account.jetbrains.com",
            usesWebKitSessionForQuota: true,
            cookieDomainSuffixes: ["jetbrains.com"],
            authKind: .nativeLocal,
            searchKeywords: ["webstorm", "jetbrains", "js", "ts"]
        ),
        .geminicli: ProviderCatalogEntry(
            category: .codingAgent,
            displayName: "Gemini CLI",
            shortName: "Gemini CLI",
            accentHex: "#4E78B5",
            themeColorName: "Gemini CLI 钴蓝",
            localAuthGuidance: "请在终端运行 `gemini` 登录 Google 账号（读取 ~/.gemini/oauth_creds.json）",
            authKind: .nativeLocal,
            searchKeywords: ["gemini", "gemini cli", "google", "cloudcode"]
        ),
        .grokcli: ProviderCatalogEntry(
            category: .codingAgent,
            displayName: "Grok CLI",
            shortName: "Grok CLI",
            accentHex: "#6D798A",
            themeColorName: "Grok CLI 钛灰",
            localAuthGuidance: "请在终端完成 `grok` CLI 登录（读取 ~/.grok/auth.json）",
            authKind: .nativeLocal,
            searchKeywords: ["grok", "grok cli", "xai"]
        ),
        .jetbrainsai: ProviderCatalogEntry(
            category: .codingAgent,
            displayName: "JetBrains AI",
            shortName: "JetBrains AI",
            accentHex: "#9C5E7B",
            themeColorName: "JetBrains 紫红",
            bundleIdentifiers: ["com.jetbrains.goland", "com.jetbrains.CLion", "com.jetbrains.rider", "com.jetbrains.rustrover", "com.google.android.studio", "com.jetbrains.fleet"],
            localAuthGuidance: "请打开任意 JetBrains IDE 并登录 JetBrains AI Assistant（自动读取 AIAssistantQuotaManager2.xml）",
            authKind: .nativeLocal,
            searchKeywords: ["jetbrains", "junie", "goland", "clion", "rider", "rustrover", "fleet", "android studio"]
        ),
        .opencodego: ProviderCatalogEntry(
            category: .codingAgent,
            displayName: "OpenCode Go",
            shortName: "OpenCode Go",
            accentHex: "#4B867A",
            themeColorName: "OpenCode 青绿",
            bundleIdentifiers: ["ai.opencode.desktop"],
            webLoginURLString: "https://opencode.ai/zen",
            supportsDirectBrowserCookieSync: true,
            localAuthGuidance: "自动读取 ~/.local/share/opencode/auth.json，也可粘贴 OpenCode Go Key 或同步浏览器会话",
            cookieDomainSuffixes: ["opencode.ai"],
            authKind: .apiKey(optional: true, placeholder: "opencode-go API Key（留空自动读取本机 auth.json）", helpURL: url("https://opencode.ai/zen"), hint: "支持本机 opencode auth.json、手动 Key 与浏览器会话"),
            searchKeywords: ["opencode", "opencode go", "zen"]
        ),
        .commandcode: ProviderCatalogEntry(
            category: .codingAgent,
            displayName: "Command Code",
            shortName: "Command Code",
            accentHex: "#5579A8",
            themeColorName: "Command 钢蓝",
            webLoginURLString: "https://commandcode.ai",
            localAuthGuidance: "请在终端登录 Command Code（~/.commandcode/auth.json）或填写 API Key",
            authKind: .apiKey(optional: true, placeholder: "Command Code Token（留空自动读取 ~/.commandcode/auth.json）", helpURL: url("https://commandcode.ai"), hint: "支持本地 auth.json 自动读取或手动粘贴 Token"),
            searchKeywords: ["command", "commandcode", "cli"]
        ),
        .clinepass: ProviderCatalogEntry(
            category: .codingAgent,
            displayName: "Cline Pass",
            shortName: "Cline Pass",
            accentHex: "#5E72A8",
            themeColorName: "Cline 蓝紫",
            webLoginURLString: "https://app.cline.bot",
            localAuthGuidance: "请在详情页填入 Cline API Key",
            authKind: .apiKey(optional: false, placeholder: "Cline API Key", helpURL: url("https://app.cline.bot"), hint: "直连 api.cline.bot 查询 5 小时与每周额度"),
            searchKeywords: ["cline", "cline pass", "vscode"]
        ),
        .dimagent: ProviderCatalogEntry(
            category: .codingAgent,
            displayName: "DimAgent",
            shortName: "DimAgent",
            accentHex: "#62739E",
            themeColorName: "Dim 暮蓝",
            localAuthGuidance: "请安装并登录 `dim` CLI（执行 `dim usage --json`）",
            authKind: .nativeLocal,
            searchKeywords: ["dim", "dimagent", "cli"]
        ),
        .factory: ProviderCatalogEntry(
            category: .codingAgent,
            displayName: "Factory (Droid)",
            shortName: "Factory",
            accentHex: "#8C6D58",
            themeColorName: "Factory 琥珀棕",
            webLoginURLString: "https://app.factory.ai",
            localAuthGuidance: "请在详情页填入 Factory Bearer Token",
            authKind: .apiKey(optional: false, placeholder: "Factory API / Session Token", helpURL: url("https://app.factory.ai"), hint: "直连 api.factory.ai 查询订阅积分与用量"),
            searchKeywords: ["factory", "droid", "coding"]
        ),
        .kilocode: ProviderCatalogEntry(
            category: .codingAgent,
            displayName: "Kilo Code",
            shortName: "Kilo Code",
            accentHex: "#96744C",
            themeColorName: "Kilo 暖金",
            webLoginURLString: "https://app.kilo.ai",
            localAuthGuidance: "请在终端登录 Kilo Code CLI 或填入 Kilo API Key",
            authKind: .apiKey(optional: true, placeholder: "Kilo API Key（留空自动读取本机 CLI 登录）", helpURL: url("https://app.kilo.ai"), hint: "支持本地 CLI 登录或手动粘贴 Kilo Key"),
            searchKeywords: ["kilo", "kilocode", "kilo.ai"]
        ),
        .augment: ProviderCatalogEntry(
            category: .codingAgent,
            displayName: "Augment Code",
            shortName: "Augment",
            accentHex: "#557D8F",
            themeColorName: "Augment 蓝灰",
            webLoginURLString: "https://app.augmentcode.com",
            supportsDirectBrowserCookieSync: true,
            localAuthGuidance: "请在默认浏览器登录 app.augmentcode.com 后点击刷新，或粘贴 Cookie",
            cookieDomainSuffixes: ["augmentcode.com"],
            authKind: .browserSession(loginURL: url("https://app.augmentcode.com"), allowsManualCookie: true, hint: "读取 app.augmentcode.com 浏览器会话查询订阅积分"),
            searchKeywords: ["augment", "augmentcode"]
        ),
        .ibmbob: ProviderCatalogEntry(
            category: .codingAgent,
            displayName: "IBM Bob",
            shortName: "IBM Bob",
            accentHex: "#4973A6",
            themeColorName: "IBM 蔚蓝",
            webLoginURLString: "https://bob.ibm.com",
            localAuthGuidance: "请在详情页填入 IBM Bob API Key",
            authKind: .apiKey(optional: false, placeholder: "IBM Bob API Key", helpURL: url("https://bob.ibm.com"), hint: "直连 IBM Bob API 查询额度"),
            searchKeywords: ["ibm", "bob", "ibm bob"]
        ),
        .gitkraken: ProviderCatalogEntry(
            category: .codingAgent,
            displayName: "GitKraken AI",
            shortName: "GitKraken",
            accentHex: "#45877B",
            themeColorName: "GitKraken 碧绿",
            bundleIdentifiers: ["com.axosoft.gitkraken"],
            webLoginURLString: "https://app.gitkraken.com",
            localAuthGuidance: "请在详情页填入 GitKraken Bearer Token",
            authKind: .apiKey(optional: false, placeholder: "GitKraken Bearer Token", helpURL: url("https://app.gitkraken.com"), hint: "直连 api.gitkraken.dev 查询 AI Tasks 额度"),
            searchKeywords: ["gitkraken", "git", "kraken"]
        ),
        .xkiro: ProviderCatalogEntry(
            category: .codingAgent,
            displayName: "xKiro",
            shortName: "xKiro",
            accentHex: "#7A67A8",
            themeColorName: "xKiro 幽紫",
            webLoginURLString: "https://xkiro.com",
            localAuthGuidance: "请在详情页填入 xKiro API Key",
            authKind: .apiKey(optional: false, placeholder: "xKiro API Key", helpURL: url("https://xkiro.com"), hint: "直连 api.xkiro.com/v1/usage 查询订阅与余额"),
            searchKeywords: ["xkiro", "kiro"]
        ),
        .amp: ProviderCatalogEntry(
            category: .codingAgent,
            displayName: "Amp",
            shortName: "Amp",
            accentHex: "#A66356",
            themeColorName: "Amp 砖红",
            webLoginURLString: "https://ampcode.com/settings",
            localAuthGuidance: "请在详情页填入 Amp Token（或设置 ~/.local/share/amp/secrets.json）",
            authKind: .apiKey(optional: true, placeholder: "sgamp_user_xxx（留空自动读本机 Amp 凭据）", helpURL: url("https://ampcode.com/settings"), hint: "查询 Amp 每日免费额与付费余额"),
            searchKeywords: ["amp", "sourcegraph", "ampcode"]
        ),
        .codebuff: ProviderCatalogEntry(
            category: .codingAgent,
            displayName: "Codebuff",
            shortName: "Codebuff",
            accentHex: "#4F8A6E",
            themeColorName: "Codebuff 翠青",
            webLoginURLString: "https://www.codebuff.com/usage",
            localAuthGuidance: "请在终端登录 Codebuff CLI 或填入 Codebuff Token",
            authKind: .apiKey(optional: true, placeholder: "Codebuff Token（留空读 ~/.config/manicode/credentials.json）", helpURL: url("https://www.codebuff.com/usage"), hint: "查询 Codebuff 订阅周期与可用积分"),
            searchKeywords: ["codebuff", "manicode"]
        ),
        .v0: ProviderCatalogEntry(
            category: .codingAgent,
            displayName: "v0 (Vercel)",
            shortName: "v0",
            accentHex: "#66707D",
            themeColorName: "v0 炭灰",
            webLoginURLString: "https://v0.dev/chat/settings/billing",
            localAuthGuidance: "请在详情页填入 v0 API Key",
            authKind: .apiKey(optional: false, placeholder: "v1:xxx（v0 API Key）", helpURL: url("https://v0.dev/chat/settings/billing"), hint: "查询 v0 账单周期与速率限制"),
            searchKeywords: ["v0", "vercel", "ui"]
        ),
        .devpass: ProviderCatalogEntry(
            category: .codingAgent,
            displayName: "DevPass",
            shortName: "DevPass",
            accentHex: "#5B74A6",
            themeColorName: "DevPass 靛青",
            webLoginURLString: "https://llmgateway.io",
            localAuthGuidance: "请在详情页填入 DevPass / LLMGateway API Key",
            authKind: .apiKey(optional: false, placeholder: "DevPass API Key", helpURL: url("https://llmgateway.io"), hint: "直连 api.llmgateway.io/v1/key 查询额度"),
            searchKeywords: ["devpass", "llmgateway"]
        ),
        .helmcode: ProviderCatalogEntry(
            category: .codingAgent,
            displayName: "Helmcode",
            shortName: "Helmcode",
            accentHex: "#4E7A96",
            themeColorName: "Helmcode 远海蓝",
            webLoginURLString: "https://cloud.helmcode.com",
            supportsDirectBrowserCookieSync: true,
            localAuthGuidance: "请在默认浏览器登录 Helmcode Cloud 或 NaN Builders 后点击刷新",
            cookieDomainSuffixes: ["helmcode.com", "nan.builders"],
            extraCookieRequestHosts: ["cloud-api.helmcode.com", "nan.builders"],
            authKind: .browserSession(loginURL: url("https://cloud.helmcode.com"), allowsManualCookie: true, hint: "支持 Helmcode Cloud 与 NaN Builders 双站点切换"),
            siteOptions: [
                ProviderSiteOption(id: "cloud", label: "Helmcode Cloud", shortLabel: "Cloud", baseURL: "https://cloud-api.helmcode.com", loginURL: "https://cloud.helmcode.com"),
                ProviderSiteOption(id: "nan", label: "NaN Builders", shortLabel: "NaN", baseURL: "https://nan.builders", loginURL: "https://nan.builders")
            ],
            searchKeywords: ["helmcode", "nan", "builders"]
        ),
        .opendesign: ProviderCatalogEntry(
            category: .codingAgent,
            displayName: "Open Design",
            shortName: "Open Design",
            accentHex: "#8C6599",
            themeColorName: "Open Design 丁香紫",
            webLoginURLString: "https://open-design.ai/cloud/dashboard",
            supportsDirectBrowserCookieSync: true,
            localAuthGuidance: "支持 ~/.amr 本机登录或同步默认浏览器 open-design.ai 会话",
            cookieDomainSuffixes: ["open-design.ai"],
            extraCookieRequestHosts: ["amr-api.open-design.ai"],
            authKind: .browserSession(loginURL: url("https://open-design.ai/cloud/dashboard"), allowsManualCookie: true, hint: "自动读取 ~/.amr/config.json 凭据或浏览器会话"),
            searchKeywords: ["opendesign", "amr", "design"]
        ),

        // =========================================================================
        // II · Foundation Model Vendors & Consumer AI (34)
        // =========================================================================
        .gemini: ProviderCatalogEntry(
            category: .modelVendor,
            displayName: "Gemini",
            shortName: "Gemini",
            accentHex: "#597AB2",
            themeColorName: "Gemini 星辉蓝",
            bundleIdentifiers: ["com.google.GeminiMacOS"],
            webLoginURLString: "https://gemini.google.com/usage",
            usesWebKitSessionForQuota: true,
            cookieDomainSuffixes: ["google.com"],
            extraCookieRequestHosts: ["accounts.google.com"],
            authKind: .browserSession(loginURL: url("https://gemini.google.com/usage"), allowsManualCookie: false, hint: "同步默认浏览器 gemini.google.com 个人消费端会话（与 Gemini CLI / Antigravity 严格隔离）"),
            searchKeywords: ["gemini", "google", "消费端"]
        ),
        .grok: ProviderCatalogEntry(
            category: .modelVendor,
            displayName: "Grok",
            shortName: "Grok",
            accentHex: "#788494",
            themeColorName: "Grok 钛银",
            bundleIdentifiers: ["com.grokapp.desktop", "ai.x.grok"],
            webLoginURLString: "https://grok.com/?_s=usage",
            usesWebKitSessionForQuota: true,
            cookieDomainSuffixes: ["grok.com", "x.ai"],
            extraCookieRequestHosts: ["accounts.x.ai"],
            authKind: .browserSession(loginURL: url("https://grok.com/?_s=usage"), allowsManualCookie: false, hint: "同步默认浏览器 grok.com 消费端会话（与 Grok Bot / Grok CLI 严格隔离）"),
            searchKeywords: ["grok", "xai", "supergrok"]
        ),
        .deepseek: ProviderCatalogEntry(
            category: .modelVendor,
            displayName: "DeepSeek",
            shortName: "DeepSeek",
            accentHex: "#536DA8",
            themeColorName: "DeepSeek 深蓝",
            bundleIdentifiers: ["com.deepseek.dsh", "com.deepseek.chat"],
            webLoginURLString: "https://platform.deepseek.com/usage",
            usesWebKitSessionForQuota: true,
            cookieDomainSuffixes: ["deepseek.com"],
            authKind: .apiKey(optional: true, placeholder: "sk-xxx（DeepSeek API Key）", helpURL: url("https://platform.deepseek.com/api_keys"), hint: "支持填入 API Key、DEEPSEEK_API_KEY 环境变量或同步网页余额"),
            searchKeywords: ["deepseek", "深度求索", "余额"]
        ),
        .kimi: ProviderCatalogEntry(
            category: .modelVendor,
            displayName: "Kimi (Moonshot API)",
            shortName: "Kimi",
            accentHex: "#6B7685",
            themeColorName: "Kimi 曜石灰",
            bundleIdentifiers: ["com.moonshot.kimi", "cn.moonshot.kimi"],
            webLoginURLString: "https://platform.moonshot.cn/console/account",
            usesWebKitSessionForQuota: true,
            cookieDomainSuffixes: ["moonshot.cn", "moonshot.ai"],
            authKind: .apiKey(optional: true, placeholder: "sk-xxx（Moonshot 开放平台 Key，非 sk-kimi-）", helpURL: url("https://platform.moonshot.cn/console/api-keys"), hint: "支持中国站 (.cn) 与国际站 (.ai) 余额查询，与 Kimi Code 严格隔离"),
            siteOptions: [
                ProviderSiteOption(id: "china", label: "中国站 (api.moonshot.cn)", shortLabel: "中国站", baseURL: "https://api.moonshot.cn", loginURL: "https://platform.moonshot.cn/console/account"),
                ProviderSiteOption(id: "intl", label: "国际站 (api.moonshot.ai)", shortLabel: "国际站", baseURL: "https://api.moonshot.ai", loginURL: "https://platform.moonshot.ai/console/account")
            ],
            searchKeywords: ["kimi", "moonshot", "月之暗面"]
        ),
        .chatglm: ProviderCatalogEntry(
            category: .modelVendor,
            displayName: "智谱 GLM (中国站)",
            shortName: "智谱 GLM",
            accentHex: "#4F6FB0",
            themeColorName: "智谱 靛蓝",
            bundleIdentifiers: ["com.zhipu.chatglm", "cn.zhipuai.chatglm"],
            webLoginURLString: "https://open.bigmodel.cn/usercenter/proj-mgmt/rate-limits",
            usesWebKitSessionForQuota: true,
            cookieDomainSuffixes: ["bigmodel.cn"],
            authKind: .apiKey(optional: true, placeholder: "智谱 BigModel API Key", helpURL: url("https://open.bigmodel.cn/usercenter/proj-mgmt/apikeys"), hint: "直连 open.bigmodel.cn 查询 GLM Coding Plan 5h/周/MCP 额度，自动读取本机 GLM Key 文件"),
            searchKeywords: ["chatglm", "glm", "zhipu", "智谱", "bigmodel"]
        ),
        .zai: ProviderCatalogEntry(
            category: .modelVendor,
            displayName: "Z.ai (GLM 国际站)",
            shortName: "Z.ai",
            accentHex: "#5975B8",
            themeColorName: "Z.ai 钴蓝",
            webLoginURLString: "https://z.ai/manage-apikey/apikey-list",
            localAuthGuidance: "请在详情页填入 Z.ai 国际站 API Key（与智谱中国站分开计费）",
            authKind: .apiKey(optional: false, placeholder: "Z.ai API Key", helpURL: url("https://z.ai/manage-apikey/apikey-list"), hint: "直连 api.z.ai 查询 GLM 国际站 5h/周/MCP 额度"),
            searchKeywords: ["zai", "z.ai", "glm", "智谱国际"]
        ),
        .qwen: ProviderCatalogEntry(
            category: .modelVendor,
            displayName: "阿里云百炼 Coding Plan",
            shortName: "百炼 Coding",
            accentHex: "#6A64A8",
            themeColorName: "通义 星紫",
            bundleIdentifiers: ["com.alibaba.qwen", "com.aliyun.tongyi", "com.alibaba.tongyi"],
            webLoginURLString: "https://bailian.console.aliyun.com/#/efm/coding_plan",
            usesWebKitSessionForQuota: true,
            cookieDomainSuffixes: ["aliyun.com", "alibabacloud.com"],
            authKind: .apiKey(optional: true, placeholder: "sk-sp-xxx（百炼 Coding Plan Key）", helpURL: url("https://bailian.console.aliyun.com/#/efm/coding_plan"), hint: "支持百炼中国站与 ModelStudio 国际站 Coding Plan API Key 或浏览器同步"),
            siteOptions: [
                ProviderSiteOption(id: "china", label: "百炼中国站 (aliyun.com)", shortLabel: "中国站", baseURL: "https://bailian.console.aliyun.com", loginURL: "https://bailian.console.aliyun.com/cn-beijing/?tab=model#/efm/coding_plan"),
                ProviderSiteOption(id: "intl", label: "ModelStudio 国际站", shortLabel: "国际站", baseURL: "https://modelstudio.console.alibabacloud.com", loginURL: "https://modelstudio.console.alibabacloud.com/ap-southeast-1/?tab=coding-plan#/efm/coding_plan")
            ],
            searchKeywords: ["qwen", "通义", "千问", "阿里", "百炼", "bailian", "dashscope", "modelstudio"]
        ),
        .alibabatokenplan: ProviderCatalogEntry(
            category: .modelVendor,
            displayName: "阿里云百炼 Token Plan",
            shortName: "百炼 Token",
            accentHex: "#7A69B0",
            themeColorName: "百炼 暮紫",
            localAuthGuidance: "请安装并登录阿里云 `bl` CLI（自动执行 `bl` 查询 Token Plan 额度）",
            authKind: .nativeLocal,
            searchKeywords: ["alibaba", "bailian", "token plan", "百炼", "bl", "阿里"]
        ),
        .qwencloud: ProviderCatalogEntry(
            category: .modelVendor,
            displayName: "Qwen Cloud (Token Plan)",
            shortName: "Qwen Cloud",
            accentHex: "#686EB2",
            themeColorName: "千问 靛紫",
            webLoginURLString: "https://home.qwencloud.com/billing/subscription/token-plan-individual",
            supportsDirectBrowserCookieSync: true,
            localAuthGuidance: "请在默认浏览器登录 home.qwencloud.com 后点击刷新",
            cookieDomainSuffixes: ["qwencloud.com"],
            extraCookieRequestHosts: ["cs-data.qwencloud.com"],
            authKind: .browserSession(loginURL: url("https://home.qwencloud.com/billing/subscription/token-plan-individual"), allowsManualCookie: true, hint: "读取 qwencloud.com 浏览器会话查询 Token Plan 5h/周/月额度"),
            searchKeywords: ["qwen", "qwen cloud", "千问", "qwencloud"]
        ),
        .doubao: ProviderCatalogEntry(
            category: .modelVendor,
            displayName: "火山方舟 / 豆包",
            shortName: "豆包 / 方舟",
            accentHex: "#547EB0",
            themeColorName: "豆包 晴蓝",
            bundleIdentifiers: ["com.bytedance.doubao.desktop", "com.bot.doubao", "com.bot.neotix.doubao"],
            webLoginURLString: "https://console.volcengine.com/ark",
            usesWebKitSessionForQuota: true,
            cookieDomainSuffixes: ["volcengine.com"],
            authKind: .apiKey(optional: true, placeholder: "AccessKeyID:SecretAccessKey（留空自动尝试 arkcli）", helpURL: url("https://console.volcengine.com/iam/keymanage/"), hint: "支持火山引擎 AK:SK 签名直连 Coding Plan / AFP 额度、arkcli CLI 与网页同步"),
            searchKeywords: ["doubao", "豆包", "volcengine", "火山", "方舟", "ark", "arkcli"]
        ),
        .minimax: ProviderCatalogEntry(
            category: .modelVendor,
            displayName: "MiniMax",
            shortName: "MiniMax",
            accentHex: "#A8667A",
            themeColorName: "MiniMax 珊瑚粉",
            bundleIdentifiers: ["com.minimaxi.hailuo", "io.minimax.desktop"],
            webLoginURLString: "https://platform.minimaxi.com/user-center/payment/balance",
            usesWebKitSessionForQuota: true,
            cookieDomainSuffixes: ["minimaxi.com", "minimax.io"],
            extraCookieRequestHosts: ["api.minimax.io", "api.minimaxi.com"],
            authKind: .apiKey(optional: true, placeholder: "MiniMax API Key", helpURL: url("https://platform.minimaxi.com/user-center/basic-information/interface-key"), hint: "支持国际站 (minimax.io) 与国内站 (minimaxi.com) 独立 Key，查询 Token Plan 5h/周窗口"),
            siteOptions: [
                ProviderSiteOption(id: "intl", label: "国际站 (api.minimax.io)", shortLabel: "国际站", baseURL: "https://api.minimax.io", loginURL: "https://platform.minimax.io/user-center/payment/coding-plan"),
                ProviderSiteOption(id: "china", label: "中国站 (api.minimaxi.com)", shortLabel: "中国站", baseURL: "https://api.minimaxi.com", loginURL: "https://platform.minimaxi.com/user-center/payment/coding-plan")
            ],
            searchKeywords: ["minimax", "海螺", "hailuo", "token plan"]
        ),
        .stepfun: ProviderCatalogEntry(
            category: .modelVendor,
            displayName: "阶跃星辰 StepFun",
            shortName: "StepFun",
            accentHex: "#4C7CA8",
            themeColorName: "阶跃 沧蓝",
            bundleIdentifiers: ["com.stepfun.desktop"],
            webLoginURLString: "https://platform.stepfun.com/account",
            supportsDirectBrowserCookieSync: true,
            localAuthGuidance: "请在默认浏览器登录阶跃开放平台（platform.stepfun.com / .ai）后刷新",
            cookieDomainSuffixes: ["stepfun.com", "stepfun.ai"],
            authKind: .browserSession(loginURL: url("https://platform.stepfun.com/account"), allowsManualCookie: true, hint: "支持中国站与国际站双站点，查询 Step Plan Token / Coding 额度"),
            siteOptions: [
                ProviderSiteOption(id: "china", label: "中国站 (platform.stepfun.com)", shortLabel: "中国站", baseURL: "https://platform.stepfun.com", loginURL: "https://platform.stepfun.com/account"),
                ProviderSiteOption(id: "intl", label: "国际站 (platform.stepfun.ai)", shortLabel: "国际站", baseURL: "https://platform.stepfun.ai", loginURL: "https://platform.stepfun.ai/account")
            ],
            searchKeywords: ["stepfun", "阶跃", "阶跃星辰", "step"]
        ),
        .xiaomimimo: ProviderCatalogEntry(
            category: .modelVendor,
            displayName: "小米 MiMo",
            shortName: "小米 MiMo",
            accentHex: "#B5734A",
            themeColorName: "小米 暖橙",
            webLoginURLString: "https://platform.xiaomimimo.com",
            supportsDirectBrowserCookieSync: true,
            localAuthGuidance: "请在默认浏览器登录 platform.xiaomimimo.com 后刷新，或粘贴 Cookie",
            cookieDomainSuffixes: ["xiaomimimo.com"],
            authKind: .browserSession(loginURL: url("https://platform.xiaomimimo.com"), allowsManualCookie: true, hint: "直连小米 MiMo 开放平台查询月度 Token 套餐与余额"),
            searchKeywords: ["xiaomi", "mimo", "小米"]
        ),
        .ollamacloud: ProviderCatalogEntry(
            category: .modelVendor,
            displayName: "Ollama Cloud",
            shortName: "Ollama Cloud",
            accentHex: "#6D7682",
            themeColorName: "Ollama 石墨",
            bundleIdentifiers: ["com.electron.ollama"],
            webLoginURLString: "https://ollama.com/settings",
            supportsDirectBrowserCookieSync: true,
            localAuthGuidance: "请在默认浏览器登录 ollama.com 后点击刷新，或粘贴 Cookie",
            cookieDomainSuffixes: ["ollama.com"],
            authKind: .browserSession(loginURL: url("https://ollama.com/settings"), allowsManualCookie: true, hint: "读取 ollama.com/settings 浏览器会话解析 Session 与 Weekly 额度"),
            searchKeywords: ["ollama", "cloud", "本地模型"]
        ),
        .openaiapi: ProviderCatalogEntry(
            category: .modelVendor,
            displayName: "OpenAI Platform (API)",
            shortName: "OpenAI API",
            accentHex: "#3C8271",
            themeColorName: "OpenAI 翠青",
            webLoginURLString: "https://platform.openai.com/settings/organization/billing/overview",
            localAuthGuidance: "请在详情页填入 OpenAI Admin API Key（sk-admin-...）",
            authKind: .apiKey(optional: false, placeholder: "sk-admin-xxx（OpenAI Admin Key）", helpURL: url("https://platform.openai.com/settings/organization/admin-keys"), hint: "查询 OpenAI 组织本月 API 花费与账单"),
            searchKeywords: ["openai", "api", "platform", "billing"]
        ),
        .xaiapi: ProviderCatalogEntry(
            category: .modelVendor,
            displayName: "xAI API (Console)",
            shortName: "xAI API",
            accentHex: "#697585",
            themeColorName: "xAI 钛黑",
            webLoginURLString: "https://console.x.ai",
            localAuthGuidance: "请在详情页填入 `<team-id>:<management-api-key>`",
            authKind: .apiKey(optional: false, placeholder: "<team-id>:<management-key>", helpURL: url("https://console.x.ai"), hint: "使用冒号分隔 Team ID 与 Management API Key 查询预付余额"),
            searchKeywords: ["xai", "grok api", "console"]
        ),
        .perplexity: ProviderCatalogEntry(
            category: .modelVendor,
            displayName: "Perplexity",
            shortName: "Perplexity",
            accentHex: "#3E7C87",
            themeColorName: "Perplexity 墨青",
            bundleIdentifiers: ["ai.perplexity.mac"],
            webLoginURLString: "https://www.perplexity.ai/settings/account",
            usesWebKitSessionForQuota: true,
            supportsDirectBrowserCookieSync: true,
            cookieDomainSuffixes: ["perplexity.ai"],
            authKind: .browserSession(loginURL: url("https://www.perplexity.ai/settings/account"), allowsManualCookie: true, hint: "直连 perplexity.ai 接口查询 Pro / Deep Research 剩余次数"),
            searchKeywords: ["perplexity", "pplx", "搜索"]
        ),
        .lechat: ProviderCatalogEntry(
            category: .modelVendor,
            displayName: "Le Chat (Mistral)",
            shortName: "Le Chat",
            accentHex: "#B57A4E",
            themeColorName: "Mistral 橙金",
            bundleIdentifiers: ["ai.mistral.lechat", "ai.mistral.chat"],
            webLoginURLString: "https://chat.mistral.ai",
            usesWebKitSessionForQuota: true,
            supportsDirectBrowserCookieSync: true,
            cookieDomainSuffixes: ["mistral.ai"],
            extraCookieRequestHosts: ["admin.mistral.ai", "console.mistral.ai"],
            authKind: .browserSession(loginURL: url("https://admin.mistral.ai/organization/billing"), allowsManualCookie: true, hint: "直连 Mistral 浏览器会话查询 API / Vibe 预算与钱包余额"),
            searchKeywords: ["mistral", "le chat", "lechat"]
        ),
        .manus: ProviderCatalogEntry(
            category: .modelVendor,
            displayName: "Manus",
            shortName: "Manus",
            accentHex: "#6B7685",
            themeColorName: "Manus 石墨灰",
            bundleIdentifiers: ["ai.manus.agents", "im.manus.desktop"],
            webLoginURLString: "https://manus.im",
            usesWebKitSessionForQuota: true,
            supportsDirectBrowserCookieSync: true,
            cookieDomainSuffixes: ["manus.im"],
            extraCookieRequestHosts: ["api.manus.im"],
            authKind: .browserSession(loginURL: url("https://manus.im"), allowsManualCookie: true, hint: "直连 Manus 浏览器会话查询每日/每月积分余额"),
            searchKeywords: ["manus", "agent"]
        ),
        .poe: ProviderCatalogEntry(
            category: .modelVendor,
            displayName: "Poe",
            shortName: "Poe",
            accentHex: "#7B66AD",
            themeColorName: "Poe 暮紫",
            bundleIdentifiers: ["com.quora.poe.electron", "com.quora.poe"],
            webLoginURLString: "https://poe.com/settings",
            usesWebKitSessionForQuota: true,
            cookieDomainSuffixes: ["poe.com"],
            authKind: .apiKey(optional: true, placeholder: "Poe API Key（可选，留空走网页会话）", helpURL: url("https://poe.com/api_key"), hint: "填入 Poe API Key 直连积分余额接口，或使用浏览器会话"),
            searchKeywords: ["poe", "quora", "积分"]
        ),
        .t3chat: ProviderCatalogEntry(
            category: .modelVendor,
            displayName: "T3 Chat",
            shortName: "T3 Chat",
            accentHex: "#9C5B7C",
            themeColorName: "T3 玫瑰紫",
            webLoginURLString: "https://t3.chat/settings/customization",
            supportsDirectBrowserCookieSync: true,
            localAuthGuidance: "请在默认浏览器登录 t3.chat 后点击刷新",
            cookieDomainSuffixes: ["t3.chat"],
            authKind: .browserSession(loginURL: url("https://t3.chat/settings/customization"), allowsManualCookie: true, hint: "直连 t3.chat tRPC 接口查询消息与高级模型额度"),
            searchKeywords: ["t3", "t3chat", "theo"]
        ),
        .elevenlabs: ProviderCatalogEntry(
            category: .modelVendor,
            displayName: "ElevenLabs",
            shortName: "ElevenLabs",
            accentHex: "#626C7A",
            themeColorName: "ElevenLabs 炭银",
            webLoginURLString: "https://elevenlabs.io/app/settings/api-keys",
            localAuthGuidance: "请在详情页填入 ElevenLabs API Key",
            authKind: .apiKey(optional: false, placeholder: "xi-api-key（ElevenLabs API Key）", helpURL: url("https://elevenlabs.io/app/settings/api-keys"), hint: "查询语音合成月度字符额度与重置时间"),
            searchKeywords: ["elevenlabs", "tts", "voice", "语音"]
        ),
        .longcat: ProviderCatalogEntry(
            category: .modelVendor,
            displayName: "美团 LongCat",
            shortName: "LongCat",
            accentHex: "#B58D43",
            themeColorName: "LongCat 暖黄",
            webLoginURLString: "https://longcat.chat",
            supportsDirectBrowserCookieSync: true,
            localAuthGuidance: "请在默认浏览器登录 longcat.chat 后点击刷新",
            cookieDomainSuffixes: ["longcat.chat"],
            authKind: .browserSession(loginURL: url("https://longcat.chat"), allowsManualCookie: true, hint: "直连美团 LongCat 查询每日免费/套餐 Token 额度"),
            searchKeywords: ["longcat", "meituan", "美团"]
        ),
        .zoommate: ProviderCatalogEntry(
            category: .modelVendor,
            displayName: "ZoomMate",
            shortName: "ZoomMate",
            accentHex: "#467AB3",
            themeColorName: "Zoom 蔚蓝",
            webLoginURLString: "https://zoommate.zoom.us",
            supportsDirectBrowserCookieSync: true,
            localAuthGuidance: "请在默认浏览器登录 zoommate.zoom.us 后点击刷新",
            cookieDomainSuffixes: ["zoom.us"],
            authKind: .browserSession(loginURL: url("https://zoommate.zoom.us"), allowsManualCookie: true, hint: "读取 zoommate.zoom.us 浏览器会话查询额度"),
            searchKeywords: ["zoom", "zoommate"]
        ),
        .notionai: ProviderCatalogEntry(
            category: .modelVendor,
            displayName: "Notion AI",
            shortName: "Notion AI",
            accentHex: "#6E737A",
            themeColorName: "Notion 纸墨",
            bundleIdentifiers: ["notion.id"],
            webLoginURLString: "https://app.notion.com",
            supportsDirectBrowserCookieSync: true,
            localAuthGuidance: "请在默认浏览器登录 notion.so / app.notion.com 后点击刷新",
            cookieDomainSuffixes: ["notion.so", "notion.com"],
            extraCookieRequestHosts: ["www.notion.so"],
            authKind: .browserSession(loginURL: url("https://app.notion.com"), allowsManualCookie: true, hint: "读取 Notion 浏览器会话（token_v2）查询 Notion AI 额度"),
            searchKeywords: ["notion", "notion ai", "笔记"]
        ),
        .nousportal: ProviderCatalogEntry(
            category: .modelVendor,
            displayName: "Nous Portal",
            shortName: "Nous Portal",
            accentHex: "#557C7D",
            themeColorName: "Nous 苍青",
            webLoginURLString: "https://portal.nousresearch.com",
            localAuthGuidance: "请在终端登录 Hermes / Nous Portal（读取 ~/.hermes 凭据）或填入 API Key",
            authKind: .apiKey(optional: true, placeholder: "Nous Portal Token（留空自动读取 ~/.hermes）", helpURL: url("https://portal.nousresearch.com"), hint: "支持 ~/.hermes 本机登录或手动 Token"),
            searchKeywords: ["nous", "hermes", "portal"]
        ),
        .raycastai: ProviderCatalogEntry(
            category: .modelVendor,
            displayName: "Raycast AI",
            shortName: "Raycast AI",
            accentHex: "#AD5C5C",
            themeColorName: "Raycast 绯红",
            bundleIdentifiers: ["com.raycast.macos"],
            webLoginURLString: "https://www.raycast.com/settings",
            supportsDirectBrowserCookieSync: true,
            localAuthGuidance: "请在默认浏览器登录 raycast.com 后点击刷新",
            cookieDomainSuffixes: ["raycast.com"],
            authKind: .browserSession(loginURL: url("https://www.raycast.com/settings"), allowsManualCookie: true, hint: "直连 raycast.com 查询 AI Credits 剩余额度"),
            searchKeywords: ["raycast", "raycast ai"]
        ),
        .abacus: ProviderCatalogEntry(
            category: .modelVendor,
            displayName: "Abacus.AI (ChatLLM)",
            shortName: "Abacus.AI",
            accentHex: "#4E78A3",
            themeColorName: "Abacus 蓝石",
            webLoginURLString: "https://apps.abacus.ai",
            supportsDirectBrowserCookieSync: true,
            localAuthGuidance: "请在默认浏览器登录 apps.abacus.ai 后点击刷新",
            cookieDomainSuffixes: ["abacus.ai"],
            authKind: .browserSession(loginURL: url("https://apps.abacus.ai"), allowsManualCookie: true, hint: "直连 apps.abacus.ai 查询 Compute Points 余额"),
            searchKeywords: ["abacus", "chatllm", "compute points"]
        ),
        .venice: ProviderCatalogEntry(
            category: .modelVendor,
            displayName: "Venice AI",
            shortName: "Venice AI",
            accentHex: "#8F6652",
            themeColorName: "Venice 暖陶",
            webLoginURLString: "https://venice.ai/settings/api",
            localAuthGuidance: "请在详情页填入 Venice API Key",
            authKind: .apiKey(optional: false, placeholder: "Venice API Key", helpURL: url("https://venice.ai/settings/api"), hint: "直连 api.venice.ai 查询 DIEM 与 USD 余额"),
            searchKeywords: ["venice", "diem"]
        ),
        .sakana: ProviderCatalogEntry(
            category: .modelVendor,
            displayName: "Sakana AI",
            shortName: "Sakana AI",
            accentHex: "#B06875",
            themeColorName: "Sakana 樱红",
            webLoginURLString: "https://console.sakana.ai/billing",
            supportsDirectBrowserCookieSync: true,
            localAuthGuidance: "请在默认浏览器登录 console.sakana.ai 后点击刷新",
            cookieDomainSuffixes: ["sakana.ai"],
            authKind: .browserSession(loginURL: url("https://console.sakana.ai/billing"), allowsManualCookie: true, hint: "读取 console.sakana.ai 浏览器会话查询余额"),
            searchKeywords: ["sakana", "鱼"]
        ),
        .huggingface: ProviderCatalogEntry(
            category: .modelVendor,
            displayName: "Hugging Face",
            shortName: "Hugging Face",
            accentHex: "#B59348",
            themeColorName: "HF 暖琥珀",
            webLoginURLString: "https://huggingface.co/settings/tokens",
            localAuthGuidance: "请登录 `hf` CLI（~/.cache/huggingface/token）或填入 HF Token",
            authKind: .apiKey(optional: true, placeholder: "hf_xxx（留空自动读取本机 HF Token）", helpURL: url("https://huggingface.co/settings/tokens"), hint: "查询 ZeroGPU 配额与剩余时长"),
            searchKeywords: ["huggingface", "hf", "zerogpu"]
        ),
        .replicate: ProviderCatalogEntry(
            category: .modelVendor,
            displayName: "Replicate",
            shortName: "Replicate",
            accentHex: "#6D737D",
            themeColorName: "Replicate 石板",
            webLoginURLString: "https://replicate.com/account/billing",
            supportsDirectBrowserCookieSync: true,
            localAuthGuidance: "请在默认浏览器登录 replicate.com 后点击刷新",
            cookieDomainSuffixes: ["replicate.com"],
            authKind: .browserSession(loginURL: url("https://replicate.com/account/billing"), allowsManualCookie: true, hint: "读取 replicate.com 账单页会话查询花费与限额"),
            searchKeywords: ["replicate", "gpu"]
        ),
        .tripo: ProviderCatalogEntry(
            category: .modelVendor,
            displayName: "Tripo 3D",
            shortName: "Tripo",
            accentHex: "#4E8496",
            themeColorName: "Tripo 冰蓝",
            webLoginURLString: "https://platform.tripo3d.ai",
            localAuthGuidance: "请在详情页填入 Tripo API Key",
            authKind: .apiKey(optional: false, placeholder: "tsk_xxx（Tripo API Key）", helpURL: url("https://platform.tripo3d.ai"), hint: "直连 openapi.tripo3d.ai 查询 3D 生成积分余额"),
            searchKeywords: ["tripo", "3d", "建模"]
        ),
        .v2ex: ProviderCatalogEntry(
            category: .modelVendor,
            displayName: "V2EX AI",
            shortName: "V2EX AI",
            accentHex: "#6E7782",
            themeColorName: "V2EX 铅灰",
            webLoginURLString: "https://www.v2ex.com/settings/tokens",
            localAuthGuidance: "请在详情页填入 V2EX Personal Access Token",
            authKind: .apiKey(optional: false, placeholder: "V2EX Personal Access Token", helpURL: url("https://www.v2ex.com/settings/tokens"), hint: "直连 edge.v2ex.com 查询 5h/周/额外包额度"),
            searchKeywords: ["v2ex", "v站"]
        ),

        // =========================================================================
        // III · API Balances, Model Routers & Self-Hosted Gateways (19)
        // =========================================================================
        .sub2api: ProviderCatalogEntry(
            category: .apiGateway,
            displayName: "sub2api",
            shortName: "sub2api",
            accentHex: "#49828C",
            themeColorName: "sub2api 浅靛",
            localAuthGuidance: "请在详情页配置 sub2api 网关地址与 API Key",
            authKind: .keyAndGateway(keyPlaceholder: "sk-xxx（sub2api Key）", gatewayPlaceholder: "https://your-sub2api.example.com", helpURL: nil, hint: "直连自建 sub2api 网关查询日/周/总余额与订阅周期"),
            searchKeywords: ["sub2api", "gateway", "自建", "中转"]
        ),
        .newapi: ProviderCatalogEntry(
            category: .apiGateway,
            displayName: "New API / One API",
            shortName: "New API",
            accentHex: "#557AA8",
            themeColorName: "New API 蔚蓝",
            localAuthGuidance: "请在详情页配置 New API / One API 地址与令牌 Key",
            authKind: .keyAndGateway(keyPlaceholder: "sk-xxx（API 令牌）", gatewayPlaceholder: "https://your-newapi.example.com", helpURL: nil, hint: "兼容 New API / One API 站点查询令牌额度与已用花费"),
            searchKeywords: ["newapi", "oneapi", "one-api", "中转", "网关"]
        ),
        .litellm: ProviderCatalogEntry(
            category: .apiGateway,
            displayName: "LiteLLM Proxy",
            shortName: "LiteLLM",
            accentHex: "#627EA3",
            themeColorName: "LiteLLM 雾蓝",
            localAuthGuidance: "请在详情页配置 LiteLLM Proxy 地址与 Virtual Key",
            authKind: .keyAndGateway(keyPlaceholder: "sk-xxx（Virtual Key）", gatewayPlaceholder: "https://your-litellm.example.com", helpURL: nil, hint: "直连 LiteLLM `/key/info` 查询预算与花费"),
            searchKeywords: ["litellm", "proxy", "gateway"]
        ),
        .bifrost: ProviderCatalogEntry(
            category: .apiGateway,
            displayName: "Bifrost Gateway",
            shortName: "Bifrost",
            accentHex: "#7A69A6",
            themeColorName: "Bifrost 虹紫",
            localAuthGuidance: "请在详情页配置 Bifrost 网关地址与 Virtual Key",
            authKind: .keyAndGateway(keyPlaceholder: "Bifrost Virtual Key", gatewayPlaceholder: "https://your-bifrost.example.com", helpURL: nil, hint: "查询 Bifrost 网关预算与速率限额"),
            searchKeywords: ["bifrost", "gateway"]
        ),
        .llmproxy: ProviderCatalogEntry(
            category: .apiGateway,
            displayName: "LLM API Key Proxy",
            shortName: "LLM Proxy",
            accentHex: "#5B7D78",
            themeColorName: "LLM Proxy 苔青",
            localAuthGuidance: "请在详情页配置 LLM Proxy 地址与 Key",
            authKind: .keyAndGateway(keyPlaceholder: "Proxy API Key", gatewayPlaceholder: "https://your-proxy.example.com", helpURL: nil, hint: "查询自建 LLM API Key Proxy 预算与用量"),
            searchKeywords: ["llmproxy", "proxy", "gateway"]
        ),
        .synthetic: ProviderCatalogEntry(
            category: .apiGateway,
            displayName: "Synthetic",
            shortName: "Synthetic",
            accentHex: "#4E8577",
            themeColorName: "Synthetic 翠绿",
            webLoginURLString: "https://synthetic.new",
            localAuthGuidance: "请在详情页填入 Synthetic API Key",
            authKind: .apiKey(optional: false, placeholder: "syn_xxx（Synthetic API Key）", helpURL: url("https://synthetic.new"), hint: "直连 api.synthetic.new/v2/quotas 查询周期额度"),
            searchKeywords: ["synthetic", "router"]
        ),
        .chutes: ProviderCatalogEntry(
            category: .apiGateway,
            displayName: "Chutes",
            shortName: "Chutes",
            accentHex: "#5579A6",
            themeColorName: "Chutes 海蓝",
            webLoginURLString: "https://chutes.ai",
            localAuthGuidance: "请在详情页填入 Chutes API Key",
            authKind: .apiKey(optional: false, placeholder: "cpk_xxx（Chutes API Key）", helpURL: url("https://chutes.ai"), hint: "直连 api.chutes.ai 查询订阅请求配额"),
            searchKeywords: ["chutes", "bittensor"]
        ),
        .hyper: ProviderCatalogEntry(
            category: .apiGateway,
            displayName: "Hyper (Charm)",
            shortName: "Hyper",
            accentHex: "#9C658C",
            themeColorName: "Hyper 梅紫",
            webLoginURLString: "https://hyper.charm.land",
            localAuthGuidance: "请在详情页填入 Hyper API Key",
            authKind: .apiKey(optional: false, placeholder: "Hyper API Key", helpURL: url("https://hyper.charm.land"), hint: "直连 hyper.charm.land/v1/credits 查询余额"),
            searchKeywords: ["hyper", "charm", "crush"]
        ),
        .atlascloud: ProviderCatalogEntry(
            category: .apiGateway,
            displayName: "Atlas Cloud",
            shortName: "Atlas Cloud",
            accentHex: "#4D7DA1",
            themeColorName: "Atlas 蔚蓝",
            webLoginURLString: "https://www.atlascloud.ai",
            localAuthGuidance: "请在详情页填入 Atlas Cloud API Key",
            authKind: .apiKey(optional: false, placeholder: "Atlas Cloud API Key", helpURL: url("https://www.atlascloud.ai"), hint: "直连 api.atlascloud.ai/public/v1/balance 查询余额"),
            searchKeywords: ["atlas", "atlascloud"]
        ),
        .aixy: ProviderCatalogEntry(
            category: .apiGateway,
            displayName: "Aixy",
            shortName: "Aixy",
            accentHex: "#6971A6",
            themeColorName: "Aixy 靛蓝",
            webLoginURLString: "https://aixy-gateway.com",
            localAuthGuidance: "请在详情页填入 Aixy API Key",
            authKind: .apiKey(optional: false, placeholder: "Aixy API Key", helpURL: url("https://aixy-gateway.com"), hint: "直连 api.aixy-gateway.com/v1/usage 查询额度"),
            searchKeywords: ["aixy", "gateway"]
        ),
        .neuralwatt: ProviderCatalogEntry(
            category: .apiGateway,
            displayName: "Neuralwatt",
            shortName: "Neuralwatt",
            accentHex: "#4E8C73",
            themeColorName: "Neuralwatt 电能绿",
            webLoginURLString: "https://neuralwatt.com",
            localAuthGuidance: "请在详情页填入 Neuralwatt API Key",
            authKind: .apiKey(optional: false, placeholder: "Neuralwatt API Key", helpURL: url("https://neuralwatt.com"), hint: "查询 Neuralwatt 算力与订阅用量"),
            searchKeywords: ["neuralwatt", "energy"]
        ),
        .clawrouter: ProviderCatalogEntry(
            category: .apiGateway,
            displayName: "ClawRouter",
            shortName: "ClawRouter",
            accentHex: "#A66A54",
            themeColorName: "ClawRouter 陶红",
            webLoginURLString: "https://openclaw.ai",
            localAuthGuidance: "请在详情页填入 ClawRouter API Key",
            authKind: .apiKey(optional: false, placeholder: "ClawRouter API Key", helpURL: url("https://openclaw.ai"), hint: "直连 clawrouter.openclaw.ai/v1/usage 查询额度"),
            searchKeywords: ["clawrouter", "openclaw", "router"]
        ),
        .zenmux: ProviderCatalogEntry(
            category: .apiGateway,
            displayName: "ZenMux",
            shortName: "ZenMux",
            accentHex: "#537C8C",
            themeColorName: "ZenMux 禅青",
            webLoginURLString: "https://zenmux.ai",
            localAuthGuidance: "请在详情页填入 ZenMux Management API Key",
            authKind: .apiKey(optional: false, placeholder: "ZenMux Management API Key", helpURL: url("https://zenmux.ai"), hint: "查询 ZenMux 订阅配额与 PAYG 余额"),
            searchKeywords: ["zenmux", "router"]
        ),
        .deepinfra: ProviderCatalogEntry(
            category: .apiGateway,
            displayName: "DeepInfra",
            shortName: "DeepInfra",
            accentHex: "#5571A6",
            themeColorName: "DeepInfra 深蓝",
            webLoginURLString: "https://deepinfra.com/dash/billing",
            localAuthGuidance: "请在详情页填入 DeepInfra API Key",
            authKind: .apiKey(optional: false, placeholder: "DeepInfra API Key", helpURL: url("https://deepinfra.com/dash/api_keys"), hint: "直连 api.deepinfra.com 查询可用余额与欠费状态"),
            searchKeywords: ["deepinfra", "inference"]
        ),
        .typesafe: ProviderCatalogEntry(
            category: .apiGateway,
            displayName: "TypeSafe",
            shortName: "TypeSafe",
            accentHex: "#4E78A8",
            themeColorName: "TypeSafe 钢蓝",
            webLoginURLString: "https://console.typesafe.ai/settings/billing",
            supportsDirectBrowserCookieSync: true,
            localAuthGuidance: "请在默认浏览器登录 console.typesafe.ai 后点击刷新",
            cookieDomainSuffixes: ["typesafe.ai"],
            authKind: .browserSession(loginURL: url("https://console.typesafe.ai/settings/billing"), allowsManualCookie: true, hint: "读取 console.typesafe.ai 浏览器会话查询余额"),
            searchKeywords: ["typesafe", "router"]
        ),
        .vercelaigateway: ProviderCatalogEntry(
            category: .apiGateway,
            displayName: "Vercel AI Gateway",
            shortName: "Vercel AI",
            accentHex: "#66707D",
            themeColorName: "Vercel 曜黑",
            webLoginURLString: "https://vercel.com/ai-gateway",
            localAuthGuidance: "请在详情页填入 Vercel AI Gateway Key",
            authKind: .apiKey(optional: false, placeholder: "vck_xxx（Vercel AI Gateway Key）", helpURL: url("https://vercel.com/ai-gateway"), hint: "直连 ai-gateway.vercel.sh/v1/credits 查询额度"),
            searchKeywords: ["vercel", "ai gateway"]
        ),
        .trustedrouter: ProviderCatalogEntry(
            category: .apiGateway,
            displayName: "TrustedRouter",
            shortName: "TrustedRouter",
            accentHex: "#49807B",
            themeColorName: "Trusted 玉青",
            webLoginURLString: "https://trustedrouter.com",
            localAuthGuidance: "请在详情页填入 TrustedRouter API Key",
            authKind: .apiKey(optional: false, placeholder: "TrustedRouter API Key", helpURL: url("https://trustedrouter.com"), hint: "直连 api.trustedrouter.com/v1/key 查询配额"),
            searchKeywords: ["trustedrouter", "router"]
        ),
        .siliconflow: ProviderCatalogEntry(
            category: .apiGateway,
            displayName: "SiliconFlow (国际站)",
            shortName: "SiliconFlow",
            accentHex: "#6966AD",
            themeColorName: "SiliconFlow 紫蓝",
            webLoginURLString: "https://cloud.siliconflow.com/account/ak",
            localAuthGuidance: "请在详情页填入 SiliconFlow 国际站 API Key",
            authKind: .apiKey(optional: false, placeholder: "sk-xxx（SiliconFlow .com API Key）", helpURL: url("https://cloud.siliconflow.com/account/ak"), hint: "直连 api.siliconflow.com/v1/user/info 查询 USD 余额"),
            searchKeywords: ["siliconflow", "硅基流动", "intl"]
        ),
        .siliconflowcn: ProviderCatalogEntry(
            category: .apiGateway,
            displayName: "硅基流动 SiliconFlow CN",
            shortName: "硅基流动",
            accentHex: "#7363B0",
            themeColorName: "硅基流动 紫靛",
            webLoginURLString: "https://cloud.siliconflow.cn/me/expensebill",
            supportsDirectBrowserCookieSync: true,
            localAuthGuidance: "请在默认浏览器登录 cloud.siliconflow.cn 或填入硅基流动中国站 API Key",
            cookieDomainSuffixes: ["siliconflow.cn"],
            authKind: .browserSession(loginURL: url("https://cloud.siliconflow.cn/me/expensebill"), allowsManualCookie: true, hint: "优先读取 cloud.siliconflow.cn 浏览器会话，也支持填入中国站 API Key"),
            searchKeywords: ["siliconflow", "硅基流动", "china", "cn"]
        )
    ]
}
