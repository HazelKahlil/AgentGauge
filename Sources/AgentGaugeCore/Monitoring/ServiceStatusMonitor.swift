import Foundation

/// Official service status monitor covering 44 AI services across 12 status-page platforms:
/// Statuspage, incident.io, Flashcat, Better Stack, Instatus, Upptime, Gatus,
/// UptimeRobot, OpenCode, DeepInfra, IBM Bob, and Google Cloud.
/// Deduplicates shared company feeds (e.g. `status.openai.com` for Codex + OpenAI API,
/// `status.cursor.com` for Cursor + Grok Bot, `status.moonshot.cn` for Kimi Code + Kimi).
public enum ServiceHealthState: String, Codable, Sendable, Equatable, Comparable {
    case operational
    case maintenance
    case degraded
    case partialOutage
    case majorOutage
    case unknown

    private var severity: Int {
        switch self {
        case .unknown: return 0
        case .operational: return 1
        case .maintenance: return 2
        case .degraded: return 3
        case .partialOutage: return 4
        case .majorOutage: return 5
        }
    }

    public static func < (lhs: ServiceHealthState, rhs: ServiceHealthState) -> Bool {
        lhs.severity < rhs.severity
    }

    public var isIncident: Bool {
        self == .degraded || self == .partialOutage || self == .majorOutage
    }

    public var displayLabel: String {
        switch self {
        case .operational: return "运行正常"
        case .maintenance: return "维护中"
        case .degraded: return "性能下降"
        case .partialOutage: return "部分故障"
        case .majorOutage: return "重大中断"
        case .unknown: return "状态未知"
        }
    }
}

public struct ServiceStatusComponent: Sendable, Equatable, Codable, Identifiable {
    public let id: String
    public let name: String
    public let group: String?
    public let state: ServiceHealthState

    public init(id: String, name: String, group: String? = nil, state: ServiceHealthState) {
        self.id = id
        self.name = name
        self.group = group
        self.state = state
    }
}

public struct ServiceHealthReport: Sendable, Equatable, Codable {
    public let agentID: AgentID
    public let company: String
    public let statusPageURL: URL
    public let state: ServiceHealthState
    public let components: [ServiceStatusComponent]
    public let affectedNotifyingComponents: [ServiceStatusComponent]
    public let checkedAt: Date

    public init(
        agentID: AgentID,
        company: String,
        statusPageURL: URL,
        state: ServiceHealthState,
        components: [ServiceStatusComponent],
        affectedNotifyingComponents: [ServiceStatusComponent],
        checkedAt: Date = Date()
    ) {
        self.agentID = agentID
        self.company = company
        self.statusPageURL = statusPageURL
        self.state = state
        self.components = components
        self.affectedNotifyingComponents = affectedNotifyingComponents
        self.checkedAt = checkedAt
    }

    public var summaryText: String {
        if affectedNotifyingComponents.isEmpty && !state.isIncident {
            return "\(company) \(state.displayLabel)"
        }
        let names = (affectedNotifyingComponents.isEmpty ? components.filter { $0.state.isIncident } : affectedNotifyingComponents)
            .prefix(2)
            .map(\.name)
            .joined(separator: "、")
        return names.isEmpty ? "\(company) \(state.displayLabel)" : "\(state.displayLabel)：\(names)"
    }
}

public enum StatusFeedPlatform: Hashable, Sendable {
    case statuspage(URL)
    case incidentIO(URL)
    case flashcat(URL)
    case betterStack(URL)
    case instatus(URL)
    case upptime(URL)
    case gatus(URL)
    case uptimeRobot(URL)
    case openCode(URL)
    case deepInfra(URL)
    case ibmBob(URL)
    case googleCloud(URL, productID: String, productName: String)

    public var fetchURL: URL {
        switch self {
        case .statuspage(let root): return root.appendingPathComponent("api/v2/summary.json")
        case .incidentIO(let url): return url
        case .flashcat(let url): return url
        case .betterStack(let url): return url
        case .instatus(let url): return url
        case .upptime(let url): return url
        case .gatus(let url): return url
        case .uptimeRobot(let url): return url
        case .openCode(let url): return url
        case .deepInfra(let url): return url
        case .ibmBob(let url): return url
        case .googleCloud(let url, _, _): return url
        }
    }
}

public indirect enum StatusComponentFilter: Hashable, Sendable {
    case all
    case ids(Set<String>)
    case groups(Set<String>)
    case nameContains([String])
    case except(StatusComponentFilter)

    public func matches(_ c: ServiceStatusComponent) -> Bool {
        switch self {
        case .all: return true
        case .ids(let set): return set.contains(c.id)
        case .groups(let set): return c.group.map(set.contains) ?? false
        case .nameContains(let parts): return parts.contains { c.name.localizedCaseInsensitiveContains($0) }
        case .except(let inner): return !inner.matches(c)
        }
    }
}

public struct ServiceStatusPageDefinition: Hashable, Sendable {
    public let agentID: AgentID
    public let company: String
    public let pageURL: URL
    public let feed: StatusFeedPlatform
    public let shows: StatusComponentFilter
    public let notifies: StatusComponentFilter

    public init(
        agentID: AgentID,
        company: String,
        pageURL: URL,
        feed: StatusFeedPlatform,
        shows: StatusComponentFilter = .all,
        notifies: StatusComponentFilter = .all
    ) {
        self.agentID = agentID
        self.company = company
        self.pageURL = pageURL
        self.feed = feed
        self.shows = shows
        self.notifies = notifies
    }
}

public final class ServiceStatusMonitor: @unchecked Sendable {
    public static let shared = ServiceStatusMonitor()

    private let lock = NSLock()
    private var feedCache: [StatusFeedPlatform: (components: [ServiceStatusComponent], fetchedAt: Date)] = [:]
    private let cacheTTL: TimeInterval = 300.0 // 5 minutes

    public init() {}

    public func invalidateCache() {
        lock.lock()
        feedCache.removeAll()
        lock.unlock()
    }

    /// Official status page definition for an agent (44 built-in providers + MiniMax dual-site support).
    public static func definition(for agentID: AgentID, minimaxSiteID: String? = nil) -> ServiceStatusPageDefinition? {
        func sp(_ root: String, _ company: String, shows: StatusComponentFilter = .all, notifies: StatusComponentFilter = .all) -> ServiceStatusPageDefinition {
            let u = URL(string: root)!
            return ServiceStatusPageDefinition(agentID: agentID, company: company, pageURL: u, feed: .statuspage(u), shows: shows, notifies: notifies)
        }
        func inc(_ root: String, _ company: String, shows: StatusComponentFilter = .all, notifies: StatusComponentFilter = .all) -> ServiceStatusPageDefinition {
            let u = URL(string: root)!
            let host = u.host ?? ""
            return ServiceStatusPageDefinition(agentID: agentID, company: company, pageURL: u, feed: .incidentIO(u.appendingPathComponent("proxy/\(host)")), shows: shows, notifies: notifies)
        }
        func bs(_ root: String, _ company: String, notifies: StatusComponentFilter = .all) -> ServiceStatusPageDefinition {
            let u = URL(string: root)!
            return ServiceStatusPageDefinition(agentID: agentID, company: company, pageURL: u, feed: .betterStack(u.appendingPathComponent("index.json")), notifies: notifies)
        }
        func ins(_ root: String, _ company: String, shows: StatusComponentFilter = .all, notifies: StatusComponentFilter = .all) -> ServiceStatusPageDefinition {
            let u = URL(string: root)!
            return ServiceStatusPageDefinition(agentID: agentID, company: company, pageURL: u, feed: .instatus(u.appendingPathComponent("v2/components.json")), shows: shows, notifies: notifies)
        }

        switch agentID {
        // 1) Atlassian Statuspage (17)
        case .claude: return sp("https://status.claude.com", "Anthropic", notifies: .ids(["yyzkbfz2thpt", "k8w3r06qmzrp"]))
        case .cursor: return sp("https://status.cursor.com", "Cursor", shows: .except(.ids(["sm5wkcnqkvr9"])), notifies: .ids(["rflc60xp5jp2", "vsny1qv7v86c", "mwv1g9sc7kdh"]))
        case .grokbot: return sp("https://status.cursor.com", "Cursor", shows: .ids(["sm5wkcnqkvr9"]))
        case .vscode: return sp("https://www.githubstatus.com", "GitHub", shows: .ids(["pjmpxvq2cmr2", "cnnb39dkkk82"]))
        case .devin: return sp("https://www.devinstatus.com", "Cognition", shows: .except(.groups(["92j5h0ttqxfb", "9ydbk2b55pk1"])), notifies: .ids(["q72cy1kjpk4r", "d87cp5jknh1c"]))
        case .windsurf: return sp("https://status.windsurf.com", "Windsurf", shows: .ids(["r5wf1ykd7y1m", "8q19cygxvshj"]))
        case .augment: return sp("https://status.augmentcode.com", "Augment Code", notifies: .ids(["1k3gvg4j889s"]))
        case .factory: return sp("https://status.factory.ai", "Factory", shows: .except(.groups(["c9sjq8nsz2kq"])), notifies: .ids(["kfqc4mfdkrqx", "jfcmwr3grbyc", "z1frly8fm1l5"]))
        case .kilocode: return sp("https://status.kilo.ai", "Kilo", shows: .except(.groups(["frgc645htq00"])), notifies: .ids(["kdk5t7ljzmm1", "rkvq7kvz2zlh"]))
        case .minimax:
            let site = minimaxSiteID ?? ProviderCredentialStore.shared.selectedSiteID(for: .minimax) ?? "intl"
            if site == "china" {
                return sp("https://status.minimaxi.com", "MiniMax", notifies: .ids(["vwp8mgy34fck"]))
            }
            return sp("https://status.minimax.io", "MiniMax", notifies: .ids(["pr0d8qr59svt"]))
        case .kimicode: return sp("https://status.moonshot.cn", "Moonshot AI", shows: .groups(["cyrtlddz0q8c"]))
        case .kimi: return sp("https://status.moonshot.cn", "Moonshot AI", shows: .groups(["87jpctq5cp71"]), notifies: .ids(["8psr5dfdld0s", "pjrph68g94yr"]))
        case .warp: return sp("https://status.warp.dev", "Warp", notifies: .ids(["z7hlxwbqx7ry", "z90zfbttkx9f", "7z5yq9wznb4f"]))
        case .manus: return sp("https://status.manus.im", "Manus")
        case .venice: return sp("https://veniceai-status.com", "Venice", notifies: .ids(["6knqw5vybqzk"]))
        case .zoommate: return sp("https://www.zoomstatus.com", "Zoom", shows: .ids(["n1llzwc1cxtr"]))
        case .replicate: return sp("https://www.cloudflarestatus.com", "Cloudflare", shows: .ids(["fvgfcmy66tdr"]))

        // 2) incident.io (10, plus JetBrains family IDEs sharing JetBrains Cloud status)
        case .codex: return inc("https://status.openai.com", "OpenAI", shows: .groups(["Codex"]))
        case .openaiapi: return inc("https://status.openai.com", "OpenAI", shows: .groups(["APIs"]))
        case .jetbrainsai, .intellij, .pycharm, .webstorm:
            return inc("https://status.jetbrains.cloud", "JetBrains", shows: .except(.groups(["AI Providers"])), notifies: .ids(["01KX3EN535A0SKSZK3S84949V1"]))
        case .amp: return inc("https://ampcodestatus.com", "Amp", shows: .ids(["01KBQ3ZK9NMBWKR7DY9H7NQ17D", "01M0WN9KPF89TDEHSPQ918XHTH"]))
        case .aixy: return inc("https://status.aixy-gateway.com", "AIXY", notifies: .ids(["01M08789J59XQG5AR373SVQZ6Z"]))
        case .elevenlabs: return inc("https://status.elevenlabs.io", "ElevenLabs", shows: .groups(["ElevenAPI"]))
        case .notionai: return inc("https://www.notion-status.com", "Notion", shows: .groups(["Notion AI"]))
        case .perplexity: return inc("https://status.perplexity.com", "Perplexity", notifies: .ids(["01M2R6E5FPASTEW3A3V8TSYHJ0"]))
        case .poe: return inc("https://status.poe.com", "Poe")
        case .v0: return inc("https://v0-status.com", "Vercel", notifies: .ids(["01KHYYTCKK0NS8FN857PCJB63W", "01J5EED92VTMVYNWYKYS9B1G1F"]))

        // 3) Flashcat (1)
        case .deepseek:
            return ServiceStatusPageDefinition(agentID: .deepseek, company: "DeepSeek", pageURL: URL(string: "https://status.deepseek.com")!, feed: .flashcat(URL(string: "https://status.deepseek.com/")!), notifies: .nameContains(["API"]))

        // 4) Better Stack (6)
        case .huggingface: return bs("https://status.huggingface.co", "Hugging Face", notifies: .ids(["306621", "84641"]))
        case .chutes: return bs("https://status.chutes.ai", "Chutes", notifies: .ids(["8599285"]))
        case .synthetic: return bs("https://status.synthetic.new", "Synthetic", notifies: .groups(["Synthetic - API (Synthetic hosted Models)"]))
        case .devpass: return bs("https://status.llmgateway.io", "LLM Gateway", notifies: .ids(["8768001"]))
        case .raycastai: return bs("https://status.raycast.com", "Raycast", notifies: .ids(["5341215"]))
        case .typesafe: return bs("https://status.typesafe.ai", "TypeSafe", notifies: .ids(["8735312"]))

        // 5) Instatus (3)
        case .zed: return ins("https://status.zed.dev", "Zed", shows: .except(.groups(["Delta"])), notifies: .ids(["cmaw974wo0001xh7v9vfihlul", "cm75bq8t9000rsdcb9bfls8wt"]))
        case .gitkraken: return ins("https://cloud.gitkrakenstatus.com", "GitKraken", notifies: .ids(["clvkz1ojq2917bgo9peyj3bha", "clvkz1ok12924bgo956mkaa0r"]))
        case .atlascloud: return ins("https://atlascloud.instatus.com", "Atlas Cloud")

        // 6-12) Upptime, Gatus, UptimeRobot, OpenCode, DeepInfra, IBM Bob, Google Cloud (7)
        case .commandcode:
            return ServiceStatusPageDefinition(agentID: .commandcode, company: "Command Code", pageURL: URL(string: "https://status.commandcode.ai")!, feed: .upptime(URL(string: "https://raw.githubusercontent.com/CommandCodeAI/commandcode-status/master/history/summary.json")!))
        case .clinepass:
            return ServiceStatusPageDefinition(agentID: .clinepass, company: "Cline", pageURL: URL(string: "https://status.cline.bot")!, feed: .gatus(URL(string: "https://status.cline.bot/api/v1/endpoints/statuses")!))
        case .hyper:
            return ServiceStatusPageDefinition(agentID: .hyper, company: "Charm", pageURL: URL(string: "https://status.charm.sh")!, feed: .uptimeRobot(URL(string: "https://status.charm.sh/api/getMonitorList/JrppyTBzE3?page=1")!), shows: .ids(["803945156"]))
        case .opencodego:
            return ServiceStatusPageDefinition(agentID: .opencodego, company: "OpenCode", pageURL: URL(string: "https://status.opencode.ai")!, feed: .openCode(URL(string: "https://status.opencode.ai/api/status")!), notifies: .ids(["go"]))
        case .deepinfra:
            return ServiceStatusPageDefinition(agentID: .deepinfra, company: "DeepInfra", pageURL: URL(string: "https://status.deepinfra.com")!, feed: .deepInfra(URL(string: "https://status.deepinfra.com/api/v1/status")!), notifies: .ids(["api"]))
        case .ibmbob:
            return ServiceStatusPageDefinition(agentID: .ibmbob, company: "IBM", pageURL: URL(string: "https://status.bob.ibm.com")!, feed: .ibmBob(URL(string: "https://status.bob.ibm.com/api/v1/status")!), notifies: .ids(["Chat/Code Completion", "Login/SSO"]))
        case .geminicli:
            return ServiceStatusPageDefinition(agentID: .geminicli, company: "Google Cloud", pageURL: URL(string: "https://status.cloud.google.com")!, feed: .googleCloud(URL(string: "https://status.cloud.google.com/incidents.json")!, productID: "deUeOEPYanfJ9w8cpyBJ", productName: "Gemini Code Assist"))

        default:
            return nil
        }
    }

    public static var supportedAgents: [AgentID] {
        AgentID.allCases.filter { definition(for: $0) != nil }
    }

    /// Refreshes status reports for a batch of agents, deduplicating shared upstream feeds automatically.
    public func checkStatuses(for agents: [AgentID], force: Bool = false) async -> [AgentID: ServiceHealthReport] {
        let defs = agents.compactMap { Self.definition(for: $0) }
        guard !defs.isEmpty else { return [:] }

        // Deduplicate unique upstream feeds
        var uniqueFeeds: Set<StatusFeedPlatform> = []
        for d in defs { uniqueFeeds.insert(d.feed) }

        var fetchedComponents: [StatusFeedPlatform: [ServiceStatusComponent]] = [:]
        await withTaskGroup(of: (StatusFeedPlatform, [ServiceStatusComponent]?).self) { group in
            for feed in uniqueFeeds {
                group.addTask {
                    let comps = await self.fetchFeed(feed, force: force)
                    return (feed, comps)
                }
            }
            for await (feed, comps) in group {
                if let comps { fetchedComponents[feed] = comps }
            }
        }

        let now = Date()
        var reports: [AgentID: ServiceHealthReport] = [:]
        for def in defs {
            guard let allComps = fetchedComponents[def.feed] else { continue }
            reports[def.agentID] = Self.buildReport(definition: def, allComponents: allComps, now: now)
        }
        return reports
    }

    public static func buildReport(
        definition def: ServiceStatusPageDefinition,
        allComponents: [ServiceStatusComponent],
        now: Date = Date()
    ) -> ServiceHealthReport {
        let shown = allComponents.filter { def.shows.matches($0) }
        let notifying = shown.filter { def.notifies.matches($0) && $0.state.isIncident }
        let worstState = shown.map(\.state).max() ?? .operational
        return ServiceHealthReport(
            agentID: def.agentID,
            company: def.company,
            statusPageURL: def.pageURL,
            state: worstState,
            components: shown,
            affectedNotifyingComponents: notifying,
            checkedAt: now
        )
    }

    private func cachedComponents(for feed: StatusFeedPlatform) -> [ServiceStatusComponent]? {
        lock.lock()
        defer { lock.unlock() }
        if let hit = feedCache[feed], Date().timeIntervalSince(hit.fetchedAt) < cacheTTL {
            return hit.components
        }
        return nil
    }

    private func storeComponents(_ components: [ServiceStatusComponent], for feed: StatusFeedPlatform) {
        lock.lock()
        defer { lock.unlock() }
        feedCache[feed] = (components, Date())
    }

    private func fetchFeed(_ feed: StatusFeedPlatform, force: Bool) async -> [ServiceStatusComponent]? {
        if !force, let cached = cachedComponents(for: feed) {
            return cached
        }

        let accept: String = {
            if case .flashcat = feed { return "text/html,application/xhtml+xml" }
            return "application/json"
        }()
        let req = ProviderHTTPClient.makeRequest(
            url: feed.fetchURL,
            extraHeaders: ["Accept": accept, "User-Agent": ProviderHTTPClient.standardBrowserUserAgent],
            timeout: 4.5
        )
        guard case .success(let resp) = await ProviderHTTPClient.send(req),
              (200..<300).contains(resp.statusCode),
              let parsed = Self.parseFeed(feed, data: resp.data) else {
            return nil
        }

        storeComponents(parsed, for: feed)
        return parsed
    }

    // MARK: - Parsers for All 12 Official Status Platforms

    public static func parseFeed(_ feed: StatusFeedPlatform, data: Data) -> [ServiceStatusComponent]? {
        switch feed {
        case .statuspage: return parseStatuspage(data)
        case .incidentIO: return parseIncidentIO(data)
        case .flashcat: return parseFlashcat(data)
        case .betterStack: return parseBetterStack(data)
        case .instatus: return parseInstatus(data)
        case .upptime: return parseUpptime(data)
        case .gatus: return parseGatus(data)
        case .uptimeRobot: return parseUptimeRobot(data)
        case .openCode: return parseOpenCode(data)
        case .deepInfra: return parseDeepInfra(data)
        case .ibmBob: return parseIBMBob(data)
        case .googleCloud(_, let productID, let productName):
            return parseGoogleCloud(data, productID: productID, productName: productName)
        }
    }

    /// 1. Atlassian Statuspage (`/api/v2/summary.json`)
    public static func parseStatuspage(_ data: Data) -> [ServiceStatusComponent]? {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let list = root["components"] as? [[String: Any]] else { return nil }
        return list.compactMap { c -> ServiceStatusComponent? in
            if ProviderHTTPClient.boolValue(c["group"]) == true { return nil }
            guard let id = ProviderHTTPClient.stringValue(c["id"]),
                  let name = ProviderHTTPClient.stringValue(c["name"]) else { return nil }
            let groupID = ProviderHTTPClient.stringValue(c["group_id"])
            let state = mapStatusString(ProviderHTTPClient.stringValue(c["status"]))
            return ServiceStatusComponent(id: id, name: name, group: groupID, state: state)
        }
    }

    /// 2. incident.io (`/proxy/<host>`)
    public static func parseIncidentIO(_ data: Data) -> [ServiceStatusComponent]? {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        let summary = (root["summary"] as? [String: Any]) ?? root
        let structure = (summary["structure"] as? [String: Any]) ?? root
        let items = (structure["items"] as? [[String: Any]]) ?? (summary["affected_components"] as? [[String: Any]]) ?? []

        // Collect currently impacted component IDs from active incidents
        var impactByID: [String: ServiceHealthState] = [:]
        for inc in (summary["ongoing_incidents"] as? [[String: Any]]) ?? [] {
            for ci in (inc["affected_components"] as? [[String: Any]]) ?? [] {
                if let cid = ProviderHTTPClient.stringValue(ci["component_id"]) ?? ProviderHTTPClient.stringValue(ci["id"]) {
                    let st = mapStatusString(ProviderHTTPClient.stringValue(ci["status"]) ?? ProviderHTTPClient.stringValue(inc["current_worst_impact"]))
                    impactByID[cid] = max(impactByID[cid] ?? .operational, st)
                }
            }
        }

        var out: [ServiceStatusComponent] = []
        func walk(_ list: [[String: Any]], groupName: String?) {
            for item in list {
                if let group = item["group"] as? [String: Any] {
                    let gName = ProviderHTTPClient.stringValue(group["name"]) ?? groupName
                    let children = (group["components"] as? [[String: Any]]) ?? []
                    walk(children, groupName: gName)
                } else if let comp = (item["component"] as? [String: Any]) ?? (item["id"] != nil ? item : nil) {
                    guard let id = ProviderHTTPClient.stringValue(comp["id"]),
                          let name = ProviderHTTPClient.stringValue(comp["name"]) else { continue }
                    let direct = mapStatusString(ProviderHTTPClient.stringValue(comp["status"]))
                    let state = max(direct == .unknown ? .operational : direct, impactByID[id] ?? .operational)
                    out.append(ServiceStatusComponent(id: id, name: name, group: groupName, state: state))
                }
            }
        }
        walk(items, groupName: nil)
        return out.isEmpty && !impactByID.isEmpty
            ? impactByID.map { ServiceStatusComponent(id: $0.key, name: $0.key, state: $0.value) }
            : out
    }

    /// 3. Flashcat (DeepSeek HTML `__NEXT_DATA__` or embedded component JSON)
    public static func parseFlashcat(_ data: Data) -> [ServiceStatusComponent]? {
        let html = String(decoding: data, as: UTF8.self)
        guard let regex = try? NSRegularExpression(pattern: #"<script[^>]*id="__NEXT_DATA__"[^>]*>([\s\S]*?)</script>"#, options: [.caseInsensitive]),
              let match = regex.firstMatch(in: html, range: NSRange(html.startIndex..., in: html)),
              let range = Range(match.range(at: 1), in: html),
              let obj = try? JSONSerialization.jsonObject(with: Data(html[range].utf8)) else {
            return nil
        }
        var components: [ServiceStatusComponent] = []
        func scan(_ node: Any) {
            if let dict = node as? [String: Any] {
                if let name = ProviderHTTPClient.stringValue(dict["name"]),
                   let status = dict["status"] {
                    let id = ProviderHTTPClient.stringValue(dict["id"]) ?? name
                    let state: ServiceHealthState = {
                        if let n = ProviderHTTPClient.intValue(status) {
                            return n == 1 || n == 0 ? .operational : (n == 2 ? .degraded : .majorOutage)
                        }
                        return mapStatusString(ProviderHTTPClient.stringValue(status))
                    }()
                    components.append(ServiceStatusComponent(id: id, name: name, state: state))
                }
                for v in dict.values { scan(v) }
            } else if let arr = node as? [Any] {
                for v in arr { scan(v) }
            }
        }
        scan(obj)
        return components.isEmpty ? nil : components
    }

    /// 4. Better Stack (`/index.json`)
    public static func parseBetterStack(_ data: Data) -> [ServiceStatusComponent]? {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let included = root["included"] as? [[String: Any]] else { return nil }

        var sectionNames: [String: String] = [:]
        for item in included where (item["type"] as? String) == "status_page_section" {
            if let id = ProviderHTTPClient.stringValue(item["id"]),
               let name = ProviderHTTPClient.dict(item, "attributes").flatMap({ ProviderHTTPClient.stringValue($0["name"]) }) {
                sectionNames[id] = name
            }
        }

        var out: [ServiceStatusComponent] = []
        for item in included where (item["type"] as? String) == "status_page_resource" {
            guard let id = ProviderHTTPClient.stringValue(item["id"]),
                  let attrs = item["attributes"] as? [String: Any],
                  let name = ProviderHTTPClient.stringValue(attrs["public_name"]) else { continue }
            let secID = attrs["status_page_section_id"].map { "\($0)" }
            let state = mapStatusString(ProviderHTTPClient.stringValue(attrs["status"]))
            out.append(ServiceStatusComponent(id: id, name: name, group: secID.flatMap { sectionNames[$0] }, state: state))
        }
        return out
    }

    /// 5. Instatus (`/v2/components.json`)
    public static func parseInstatus(_ data: Data) -> [ServiceStatusComponent]? {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let list = root["components"] as? [[String: Any]] else { return nil }
        return list.compactMap { c -> ServiceStatusComponent? in
            guard let id = ProviderHTTPClient.stringValue(c["id"]),
                  let name = ProviderHTTPClient.stringValue(c["name"]) else { return nil }
            let group = ProviderHTTPClient.dict(c, "group").flatMap { ProviderHTTPClient.stringValue($0["name"]) }
            let state = mapStatusString(ProviderHTTPClient.stringValue(c["status"]))
            return ServiceStatusComponent(id: id, name: name, group: group, state: state)
        }
    }

    /// 6. Upptime (`history/summary.json`)
    public static func parseUpptime(_ data: Data) -> [ServiceStatusComponent]? {
        guard let list = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]] else { return nil }
        return list.compactMap { item -> ServiceStatusComponent? in
            guard let name = ProviderHTTPClient.stringValue(item["name"]) else { return nil }
            let id = ProviderHTTPClient.stringValue(item["slug"]) ?? name
            let status = (item["status"] as? String)?.lowercased()
            let state: ServiceHealthState = status == "up" ? .operational : (status == "degraded" ? .degraded : (status == "down" ? .majorOutage : .unknown))
            return ServiceStatusComponent(id: id, name: name, state: state)
        }
    }

    /// 7. Gatus (`/api/v1/endpoints/statuses`)
    public static func parseGatus(_ data: Data) -> [ServiceStatusComponent]? {
        guard let list = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]] else { return nil }
        return list.compactMap { ep -> ServiceStatusComponent? in
            guard let name = ProviderHTTPClient.stringValue(ep["name"]) else { return nil }
            let id = ProviderHTTPClient.stringValue(ep["key"]) ?? name
            let group = ProviderHTTPClient.stringValue(ep["group"])
            let results = (ep["results"] as? [[String: Any]]) ?? []
            let lastSuccess = results.last.flatMap { ProviderHTTPClient.boolValue($0["success"]) }
            let state: ServiceHealthState = lastSuccess == true ? .operational : (lastSuccess == false ? .majorOutage : .unknown)
            return ServiceStatusComponent(id: id, name: name, group: group, state: state)
        }
    }

    /// 8. UptimeRobot (`getMonitorList`)
    public static func parseUptimeRobot(_ data: Data) -> [ServiceStatusComponent]? {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let monitors = (ProviderHTTPClient.dict(root, "psp")?["monitors"] as? [[String: Any]]) ?? (root["monitors"] as? [[String: Any]]) else {
            return nil
        }
        return monitors.compactMap { m -> ServiceStatusComponent? in
            guard let name = ProviderHTTPClient.stringValue(m["name"]) else { return nil }
            let id = m["monitorId"].map { "\($0)" } ?? m["id"].map { "\($0)" } ?? name
            let statusClass = (m["statusClass"] as? String)?.lowercased()
            let state: ServiceHealthState = statusClass == "success" ? .operational : (statusClass == "warning" ? .degraded : (statusClass == "danger" ? .majorOutage : .unknown))
            return ServiceStatusComponent(id: id, name: name, state: state)
        }
    }

    /// 9. OpenCode (`/api/status`)
    public static func parseOpenCode(_ data: Data) -> [ServiceStatusComponent]? {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        let services = (root["services"] as? [[String: Any]]) ?? (root["components"] as? [[String: Any]]) ?? []
        if !services.isEmpty {
            return services.compactMap { s in
                guard let id = ProviderHTTPClient.firstString(s, keys: ["id", "slug", "name"]),
                      let name = ProviderHTTPClient.firstString(s, keys: ["name", "id"]) else { return nil }
                return ServiceStatusComponent(id: id, name: name, state: mapStatusString(ProviderHTTPClient.stringValue(s["status"])))
            }
        }
        if let overall = ProviderHTTPClient.stringValue(root["status"]) {
            return [ServiceStatusComponent(id: "go", name: "OpenCode Go", state: mapStatusString(overall))]
        }
        return nil
    }

    /// 10. DeepInfra (`/api/v1/status`)
    public static func parseDeepInfra(_ data: Data) -> [ServiceStatusComponent]? {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        var out: [ServiceStatusComponent] = []
        if let services = root["services"] as? [[String: Any]] {
            for s in services {
                guard let id = ProviderHTTPClient.firstString(s, keys: ["id", "name"]),
                      let name = ProviderHTTPClient.firstString(s, keys: ["name", "id"]) else { continue }
                out.append(ServiceStatusComponent(id: id, name: name, state: mapStatusString(ProviderHTTPClient.stringValue(s["status"]))))
            }
        } else if let status = ProviderHTTPClient.stringValue(root["status"]) {
            out.append(ServiceStatusComponent(id: "api", name: "DeepInfra API", state: mapStatusString(status)))
        }
        return out.isEmpty ? nil : out
    }

    /// 11. IBM Bob (`/api/v1/status`)
    public static func parseIBMBob(_ data: Data) -> [ServiceStatusComponent]? {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        let items = (root["components"] as? [[String: Any]]) ?? (root["services"] as? [[String: Any]]) ?? []
        if !items.isEmpty {
            return items.compactMap { c in
                guard let name = ProviderHTTPClient.firstString(c, keys: ["name", "id"]) else { return nil }
                return ServiceStatusComponent(id: name, name: name, state: mapStatusString(ProviderHTTPClient.stringValue(c["status"])))
            }
        }
        if let st = ProviderHTTPClient.stringValue(root["status"]) {
            return [ServiceStatusComponent(id: "Chat/Code Completion", name: "IBM Bob", state: mapStatusString(st))]
        }
        return nil
    }

    /// 12. Google Cloud (`incidents.json`)
    public static func parseGoogleCloud(_ data: Data, productID: String, productName: String) -> [ServiceStatusComponent]? {
        guard let incidents = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]] else { return nil }
        var worst: ServiceHealthState = .operational
        for inc in incidents {
            // Only active incidents (`end == nil`)
            if let endStr = inc["end"] as? String, !endStr.isEmpty { continue }
            let affected = (inc["affected_products"] as? [[String: Any]]) ?? []
            let matchesProduct = affected.contains { ($0["id"] as? String) == productID || ($0["title"] as? String) == productName }
            guard matchesProduct else { continue }
            let sev = (inc["severity"] as? String)?.lowercased() ?? ""
            let st: ServiceHealthState = sev == "high" ? .majorOutage : (sev == "medium" ? .partialOutage : .degraded)
            worst = max(worst, st)
        }
        return [ServiceStatusComponent(id: productID, name: productName, state: worst)]
    }

    public static func mapStatusString(_ raw: String?) -> ServiceHealthState {
        guard let s = raw?.lowercased().trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty else {
            return .unknown
        }
        switch s {
        case "operational", "up", "ok", "healthy", "none", "normal", "resolved":
            return .operational
        case "under_maintenance", "maintenance", "scheduled":
            return .maintenance
        case "degraded", "degraded_performance", "minor", "downtime", "warning":
            return .degraded
        case "partial_outage", "partial", "partialoutage":
            return .partialOutage
        case "major_outage", "major", "critical", "outage", "down", "majoroutage", "full_outage":
            return .majorOutage
        default:
            if s.contains("major") || s.contains("critical") || s.contains("down") { return .majorOutage }
            if s.contains("partial") { return .partialOutage }
            if s.contains("degrad") || s.contains("minor") || s.contains("issue") { return .degraded }
            if s.contains("maint") { return .maintenance }
            if s.contains("operat") || s.contains("up") || s.contains("ok") { return .operational }
            return .unknown
        }
    }
}
