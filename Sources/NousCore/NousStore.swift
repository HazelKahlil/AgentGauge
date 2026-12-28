import AppKit
import Foundation
import ServiceManagement

@MainActor
public final class NousStore: ObservableObject {
    public static let shared = NousStore()

    @Published public var snapshots: [AgentID: QuotaSnapshot] = [:]
    @Published public var serviceStatuses: [AgentID: ServiceHealthReport] = [:]
    @Published public var diagnosticsByAgent: [AgentID: QuotaResponseLog.Summary] = [:]
    @Published private var initialProbes: [AgentID: Int] = [:]

    @Published public var burnRateForecastEnabled: Bool {
        didSet {
            defaults.set(burnRateForecastEnabled, forKey: "AgentGauge.burnRateForecastEnabled")
        }
    }

    @Published public var alertSettings: QuotaAlertSettings {
        didSet {
            if let data = try? JSONEncoder().encode(alertSettings) {
                defaults.set(data, forKey: "AgentGauge.alertSettings")
            }
            if alertSettings.enabled {
                QuotaNotificationDispatcher.requestAuthorizationIfNeeded()
            }
        }
    }

    private var alertEngine: QuotaAlertEngine = QuotaAlertEngine()
    private var jsonReportPersistTask: Task<Void, Never>?

    public func isFetchingFirstSnapshot(for id: AgentID) -> Bool {
        initialProbes[id] != nil
    }

    @Published public var isRefreshing: Bool = false
    @Published public var refreshingAgents: Set<AgentID> = []
    private var inFlightRefreshCounts: [AgentID: Int] = [:]
    @Published public var accessibilityTrusted: Bool = false

    @Published public var isMasterEnabled: Bool {
        didSet {
            UserDefaults.standard.set(isMasterEnabled, forKey: "AgentGauge.masterEnabled")
            pushSettingsToOverlay()
        }
    }

    @Published public var pinnedAgents: [AgentID] {
        didSet {
            guard !promoFrozen else { return }
            UserDefaults.standard.set(pinnedAgents.map(\.rawValue), forKey: "AgentGauge.pinnedAgents.v2")
        }
    }

    @Published public var enabledAgents: Set<AgentID> {
        didSet {
            guard !promoFrozen else { return }
            UserDefaults.standard.set(enabledAgents.map(\.rawValue), forKey: "AgentGauge.enabledAgents")
            pushSettingsToOverlay()
        }
    }

    @Published public var showDockBadge: Bool {
        didSet {
            UserDefaults.standard.set(showDockBadge, forKey: "AgentGauge.showDockBadge")
            pushSettingsToOverlay()
        }
    }

    @Published public var showPercentageSign: Bool {
        didSet {
            UserDefaults.standard.set(showPercentageSign, forKey: "AgentGauge.showPercentageSign")
            pushSettingsToOverlay()
        }
    }

    @Published public var tooltipDetailMode: TooltipDetailMode {
        didSet {
            if tooltipDetailMode != .off {
                lastNonOffTooltipMode = tooltipDetailMode
                UserDefaults.standard.set(tooltipDetailMode.rawValue, forKey: "AgentGauge.lastNonOffTooltipMode")
            }
            UserDefaults.standard.set(tooltipDetailMode.rawValue, forKey: "AgentGauge.tooltipDetailMode")
            overlayManager.updateTooltipDetailMode(tooltipDetailMode)
        }
    }

    private var lastNonOffTooltipMode: TooltipDetailMode = .multiModel

    @Published public var antigravityPoolFocus: AntigravityPoolFocus {
        didSet {
            UserDefaults.standard.set(antigravityPoolFocus.rawValue, forKey: "AgentGauge.antigravityPoolFocus")
            refreshCachedAntigravitySnapshot()
        }
    }

    @Published public var planMultipliersByAccount: [String: PlanMultiplierChoice] = [:]
    /// Incremented whenever a local multi-account switch or newly discovered account is recorded so Quota UI badges update live.
    @Published public private(set) var accountRegistryRevision: UInt64 = 0
    private var rawSnapshots: [AgentID: QuotaSnapshot] = [:]
    private var refreshGeneration: [AgentID: UInt64] = [:]

    /// Pure identity-scoped key: requires a confirmed non-empty email so multipliers NEVER leak globally or across products!
    public static func planMultiplierAccountKey(agentID: AgentID, email: String?) -> String? {
        guard let em = email?.lowercased().trimmingCharacters(in: .whitespacesAndNewlines), !em.isEmpty else {
            return nil
        }
        return "\(agentID.rawValue)|\(em)"
    }

    public func planMultiplier(for agentID: AgentID, email: String?) -> PlanMultiplierChoice {
        guard let key = Self.planMultiplierAccountKey(agentID: agentID, email: email) else {
            return .auto
        }
        return planMultipliersByAccount[key] ?? .auto
    }

    public func setPlanMultiplier(_ choice: PlanMultiplierChoice, for agentID: AgentID, email: String?) {
        guard let key = Self.planMultiplierAccountKey(agentID: agentID, email: email) else {
            return
        }
        if choice == .auto {
            planMultipliersByAccount.removeValue(forKey: key)
        } else {
            planMultipliersByAccount[key] = choice
        }
        persistPlanMultipliers()

        if let raw = rawSnapshots[agentID] {
            let updated = applySavedPlanMultiplier(to: raw)
            snapshots[agentID] = updated
            overlayManager.updateSnapshots(snapshots)
        } else if let current = snapshots[agentID] {
            // If raw snapshot hasn't been populated yet, strip any prior suffix before re-applying cleanly
            let strippedTier = current.planTier.map { QuotaSnapshot.stripMultiplierSuffix(from: $0) }
            let base = QuotaSnapshot(
                agentID: current.agentID,
                remainingPercent: current.remainingPercent,
                creditsRemaining: current.creditsRemaining,
                creditsTotal: current.creditsTotal,
                balanceDisplay: current.balanceDisplay,
                dockBalanceShort: current.dockBalanceShort,
                accountEmail: current.accountEmail,
                accountHandle: current.accountHandle,
                planTier: strippedTier,
                primaryLabel: current.primaryLabel,
                resetsAt: current.resetsAt,
                resetText: current.resetText,
                windows: current.windows,
                subtitle: current.subtitle,
                isWorking: current.isWorking,
                sourceDescription: current.sourceDescription,
                updatedAt: current.updatedAt,
                requiresWebLogin: current.requiresWebLogin,
                errorMessage: current.errorMessage
            )
            rawSnapshots[agentID] = base
            snapshots[agentID] = applySavedPlanMultiplier(to: base)
            overlayManager.updateSnapshots(snapshots)
        }
    }

    private func persistPlanMultipliers() {
        var dict: [String: String] = [:]
        for (k, v) in planMultipliersByAccount where v != .auto {
            dict[k] = v.rawValue
        }
        UserDefaults.standard.set(dict, forKey: "AgentGauge.planMultipliersByAccount")
    }

    func applySavedPlanMultiplier(to snap: QuotaSnapshot) -> QuotaSnapshot {
        let choice = planMultiplier(for: snap.agentID, email: snap.accountEmail)
        return snap.applyingPlanMultiplier(choice)
    }

    /// Pure state transition helper: preserves previous quota on transient errors ONLY when
    /// account identity AND active pool have not changed (never stamps Account A's quota onto Account B or Pool A onto Pool B!).
    public static func shouldPreservePreviousQuota(previous: QuotaSnapshot, fresh: QuotaSnapshot,
                                                  checkingLogin: Bool = false) -> Bool {
        guard !checkingLogin, previous.remainingPercent != nil,
              fresh.remainingPercent == nil,
              !fresh.requiresWebLogin else {
            return false
        }

        // Both local CLI probes report a completed failure explicitly. Keeping the previous
        // number here would hide that result even after a user-initiated refresh.
        if (fresh.agentID == .codex || fresh.agentID == .antigravity), fresh.errorMessage != nil {
            return false
        }

        let prevEmail = previous.accountEmail?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().nilIfEmpty
        let freshEmail = fresh.accountEmail?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().nilIfEmpty
        if prevEmail != freshEmail {
            return false
        }

        if let prevPool = previous.primaryLabel?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty,
           let freshPool = fresh.primaryLabel?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty,
           fresh.agentID == .antigravity,
           prevPool != freshPool {
            return false
        }

        return true
    }

    public func antigravityUltraMultiplier(forEmail email: String?) -> PlanMultiplierChoice {
        planMultiplier(for: .antigravity, email: email)
    }

    public func setAntigravityUltraMultiplier(_ mult: PlanMultiplierChoice, forEmail email: String?) {
        setPlanMultiplier(mult, for: .antigravity, email: email)
    }

    @Published public var numberColorMode: NumberColorMode {
        didSet {
            UserDefaults.standard.set(numberColorMode.rawValue, forKey: "AgentGauge.numberColorMode")
            pushSettingsToOverlay()
        }
    }

    @Published public var badgeStyle: DockBadgeStyle {
        didSet {
            UserDefaults.standard.set(badgeStyle.rawValue, forKey: "AgentGauge.badgeStyle")
            pushSettingsToOverlay()
        }
    }

    @Published public var badgeScale: Double {
        didSet {
            scheduleDebouncedSliderPersist()
            pushSettingsToOverlay()
        }
    }

    @Published public var badgeOpacity: Double {
        didSet {
            scheduleDebouncedSliderPersist()
            pushSettingsToOverlay()
        }
    }

    private var sliderPersistWorkItem: DispatchWorkItem?

    private func scheduleDebouncedSliderPersist() {
        sliderPersistWorkItem?.cancel()
        let scale = badgeScale
        let opacity = badgeOpacity
        let item = DispatchWorkItem {
            UserDefaults.standard.set(scale, forKey: "AgentGauge.badgeScale")
            UserDefaults.standard.set(opacity, forKey: "AgentGauge.badgeOpacity")
        }
        sliderPersistWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: item)
    }

    @Published public var customWaterColors: [AgentID: String] {
        didSet {
            scheduleDebouncedColorPersist()
            pushSettingsToOverlay()
        }
    }

    private var colorPersistWorkItem: DispatchWorkItem?

    private func scheduleDebouncedColorPersist() {
        colorPersistWorkItem?.cancel()
        let snapshotColors = customWaterColors
        let item = DispatchWorkItem {
            var dict: [String: String] = [:]
            for (k, v) in snapshotColors {
                dict[k.rawValue] = v
            }
            UserDefaults.standard.set(dict, forKey: "AgentGauge.customWaterColors")
        }
        colorPersistWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: item)
    }

    @Published public var uiAccentHex: String {
        didSet {
            scheduleDebouncedUIAccentPersist()
        }
    }

    private var uiAccentPersistWorkItem: DispatchWorkItem?

    private func scheduleDebouncedUIAccentPersist() {
        uiAccentPersistWorkItem?.cancel()
        let hex = uiAccentHex
        let item = DispatchWorkItem {
            UserDefaults.standard.set(hex, forKey: "AgentGauge.uiAccentHex")
        }
        uiAccentPersistWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.20, execute: item)
    }

    public var uiAccentColor: NSColor {
        NSColor.fromHex(uiAccentHex) ?? NSColor.fromHex(MineralColorPreset.defaultUIAccentHex) ?? .systemBlue
    }

    public func setUIAccentHex(_ hex: String?) {
        let resolved = (hex?.isEmpty == false) ? hex! : MineralColorPreset.defaultUIAccentHex
        guard uiAccentHex.caseInsensitiveCompare(resolved) != .orderedSame else { return }
        uiAccentHex = resolved
    }

    @Published public var launchAtLogin: Bool = false

    private var webAuthVerified: Set<AgentID> {
        didSet {
            defaults.set(webAuthVerified.map(\.rawValue), forKey: "AgentGauge.webAuthVerified")
        }
    }

    private var browserSyncedAgents: Set<AgentID> {
        didSet {
            defaults.set(browserSyncedAgents.map(\.rawValue), forKey: "AgentGauge.browserSyncedAgents")
        }
    }

    private var pendingFDAAutoSyncAgents: Set<AgentID> {
        didSet {
            defaults.set(pendingFDAAutoSyncAgents.map(\.rawValue), forKey: "AgentGauge.pendingFDAAutoSync")
        }
    }

    private let overlayManager = OverlayManager()
    private let providers: [any UsageProvider] = ProviderRegistry.allProviders()
    private var refreshTimer: Timer?
    private var permissionCheckTimer: Timer?
    private var workspaceObservers: [NSObjectProtocol] = []
    private var isSystemSleeping: Bool = false
    private var lastFastWakeSyncAt: Date = .distantPast
    private var lastAuthFingerprintsByAgent: [AgentID: UInt64] = [:]

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.preferredWeb = Set((defaults.stringArray(forKey: "AgentGauge.preferredWeb") ?? []).compactMap(AgentID.init(rawValue:)))
        if defaults.object(forKey: "AgentGauge.masterEnabled") != nil {
            self.isMasterEnabled = defaults.bool(forKey: "AgentGauge.masterEnabled")
        } else {
            self.isMasterEnabled = true
        }

        // Only auto-discover authentic AI Coding Agent / Foundation Model Token-Plan apps installed on this Mac
        let autoDiscoverCandidates: [AgentID] = [
            .antigravity, .cursor, .grokbot, .codex, .claude, .workbuddy, .kimicode,
            .gemini, .grok, .deepseek, .windsurf, .trae, .kiro, .qoder,
            .zed, .vscode, .warp, .kimi, .chatglm, .qwen, .doubao, .minimax, .perplexity
        ]
        let needsPureVendorSync = !defaults.bool(forKey: "AgentGauge.migratedPureVendors.v1")

        let resolvedPinned: [AgentID]
        if let savedPinned = defaults.stringArray(forKey: "AgentGauge.pinnedAgents.v2") {
            // compactMap(AgentID.init) automatically purges removed non-vendor browsers/shells (kaze, multica, quark, muse, chatcut, etc.)!
            var parsed = savedPinned.compactMap(AgentID.init(rawValue:))
            if parsed.isEmpty { parsed = AgentID.defaultCoreSet }
            if needsPureVendorSync {
                for extra in autoDiscoverCandidates where extra.isInstalledOnMac && !parsed.contains(extra) {
                    parsed.append(extra)
                }
            }
            resolvedPinned = parsed
        } else {
            var initial = autoDiscoverCandidates.filter { $0.isInstalledOnMac }
            if initial.isEmpty {
                initial = AgentID.defaultCoreSet
            }
            resolvedPinned = initial
        }
        self.pinnedAgents = resolvedPinned

        if let savedRaw = defaults.stringArray(forKey: "AgentGauge.enabledAgents") {
            var set = Set(savedRaw.compactMap(AgentID.init(rawValue:)))
            if needsPureVendorSync {
                for extra in autoDiscoverCandidates where extra.isInstalledOnMac {
                    set.insert(extra)
                }
                defaults.set(true, forKey: "AgentGauge.migratedPureVendors.v1")
                defaults.set(resolvedPinned.map(\.rawValue), forKey: "AgentGauge.pinnedAgents.v2")
                defaults.set(Array(set).map(\.rawValue), forKey: "AgentGauge.enabledAgents")
            }
            self.enabledAgents = set
        } else {
            defaults.set(true, forKey: "AgentGauge.migratedPureVendors.v1")
            self.enabledAgents = Set(resolvedPinned)
        }

        if defaults.object(forKey: "AgentGauge.showDockBadge") != nil {
            self.showDockBadge = defaults.bool(forKey: "AgentGauge.showDockBadge")
        } else {
            self.showDockBadge = true
        }

        if defaults.object(forKey: "AgentGauge.showPercentageSign") != nil {
            self.showPercentageSign = defaults.bool(forKey: "AgentGauge.showPercentageSign")
        } else {
            self.showPercentageSign = true
        }

        if let lastRaw = defaults.string(forKey: "AgentGauge.lastNonOffTooltipMode"),
           let lastMode = TooltipDetailMode(rawValue: lastRaw),
           lastMode != .off {
            self.lastNonOffTooltipMode = lastMode
        } else {
            self.lastNonOffTooltipMode = .multiModel
        }

        if let tipRaw = defaults.string(forKey: "AgentGauge.tooltipDetailMode"),
           let tipMode = TooltipDetailMode(rawValue: tipRaw) {
            self.tooltipDetailMode = tipMode
            if tipMode != .off {
                self.lastNonOffTooltipMode = tipMode
            }
        } else {
            self.tooltipDetailMode = .multiModel
        }

        if let poolRaw = defaults.string(forKey: "AgentGauge.antigravityPoolFocus"),
           let poolMode = AntigravityPoolFocus(rawValue: poolRaw) {
            self.antigravityPoolFocus = poolMode
        } else {
            self.antigravityPoolFocus = .autoActiveModel
        }

        var loadedMultipliers: [String: PlanMultiplierChoice] = [:]
        if let rawUnified = defaults.dictionary(forKey: "AgentGauge.planMultipliersByAccount") as? [String: String] {
            for (k, v) in rawUnified {
                let normKey = k.lowercased()
                // Only load strictly account-scoped `agent|email` keys (drop any legacy email-less product-global keys)
                if normKey.contains("|"), let m = PlanMultiplierChoice(rawValue: v), m != .auto {
                    loadedMultipliers[normKey] = m
                }
            }
        }
        // One-time migration from legacy `AgentGauge.antigravityUltraMultipliersByEmail` into single unified store
        if let rawAgyMap = defaults.dictionary(forKey: "AgentGauge.antigravityUltraMultipliersByEmail") as? [String: String] {
            for (em, v) in rawAgyMap {
                let cleanEm = em.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
                guard !cleanEm.isEmpty else { continue }
                let key = "antigravity|\(cleanEm)"
                if loadedMultipliers[key] == nil, let m = PlanMultiplierChoice(rawValue: v), m != .auto {
                    loadedMultipliers[key] = m
                }
            }
            var migratedDict: [String: String] = [:]
            for (k, v) in loadedMultipliers { migratedDict[k] = v.rawValue }
            defaults.set(migratedDict, forKey: "AgentGauge.planMultipliersByAccount")
            defaults.removeObject(forKey: "AgentGauge.antigravityUltraMultipliersByEmail")
        }
        self.planMultipliersByAccount = loadedMultipliers

        if !defaults.bool(forKey: "AgentGauge.migratedSmartInvert.v1") {
            defaults.set(true, forKey: "AgentGauge.migratedSmartInvert.v1")
            defaults.set(NumberColorMode.smartInvert.rawValue, forKey: "AgentGauge.numberColorMode")
            self.numberColorMode = .smartInvert
        } else if let numRaw = defaults.string(forKey: "AgentGauge.numberColorMode"),
                  let numMode = NumberColorMode(rawValue: numRaw) {
            self.numberColorMode = numMode
        } else {
            self.numberColorMode = .smartInvert
        }

        if let styleRaw = defaults.string(forKey: "AgentGauge.badgeStyle"),
           let style = DockBadgeStyle(rawValue: styleRaw) {
            self.badgeStyle = style
        } else {
            self.badgeStyle = .refTopTimerScrim
        }

        if defaults.object(forKey: "AgentGauge.badgeScale") != nil {
            self.badgeScale = max(0.65, min(1.80, defaults.double(forKey: "AgentGauge.badgeScale")))
        } else {
            self.badgeScale = 1.50
        }

        if defaults.object(forKey: "AgentGauge.badgeOpacity") != nil {
            self.badgeOpacity = max(0.40, min(0.98, defaults.double(forKey: "AgentGauge.badgeOpacity")))
        } else {
            self.badgeOpacity = 0.85
        }

        if let savedColors = defaults.dictionary(forKey: "AgentGauge.customWaterColors") as? [String: String] {
            var parsed: [AgentID: String] = [:]
            var cleanedDict: [String: String] = [:]
            for (k, v) in savedColors {
                if let id = AgentID(rawValue: k) {
                    parsed[id] = v
                    cleanedDict[k] = v
                }
            }
            if cleanedDict.count != savedColors.count {
                defaults.set(cleanedDict, forKey: "AgentGauge.customWaterColors")
            }
            self.customWaterColors = parsed
        } else {
            self.customWaterColors = [:]
        }

        if let savedUIAccent = defaults.string(forKey: "AgentGauge.uiAccentHex"), !savedUIAccent.isEmpty {
            self.uiAccentHex = savedUIAccent
        } else {
            self.uiAccentHex = MineralColorPreset.defaultUIAccentHex
        }

        if let savedVerified = defaults.stringArray(forKey: "AgentGauge.webAuthVerified") {
            self.webAuthVerified = Set(savedVerified.compactMap(AgentID.init(rawValue:)))
        } else {
            self.webAuthVerified = []
        }

        if let savedBrowserSynced = defaults.stringArray(forKey: "AgentGauge.browserSyncedAgents") {
            self.browserSyncedAgents = Set(savedBrowserSynced.compactMap(AgentID.init(rawValue:)))
        } else {
            self.browserSyncedAgents = []
        }

        if let savedPendingFDA = defaults.stringArray(forKey: "AgentGauge.pendingFDAAutoSync") {
            self.pendingFDAAutoSyncAgents = Set(savedPendingFDA.compactMap(AgentID.init(rawValue:)))
        } else {
            self.pendingFDAAutoSyncAgents = []
        }

        if defaults.object(forKey: "AgentGauge.burnRateForecastEnabled") != nil {
            self.burnRateForecastEnabled = defaults.bool(forKey: "AgentGauge.burnRateForecastEnabled")
        } else {
            self.burnRateForecastEnabled = true
        }

        if let rawAlerts = defaults.data(forKey: "AgentGauge.alertSettings"),
           let decoded = try? JSONDecoder().decode(QuotaAlertSettings.self, from: rawAlerts) {
            self.alertSettings = decoded
        } else {
            self.alertSettings = QuotaAlertSettings()
        }

        if let rawMem = defaults.data(forKey: "AgentGauge.alertMemory"),
           let decodedMem = try? JSONDecoder().decode(QuotaAlertEngine.self, from: rawMem) {
            self.alertEngine = decodedMem
        }

        self.accessibilityTrusted = overlayManager.isAccessibilityTrusted
        self.launchAtLogin = (SMAppService.mainApp.status == .enabled)
    }

    /// Saves per-agent credentials / gateway URL / site selection into the `0600` vault and triggers an immediate refresh.
    public func saveCredentials(
        for agentID: AgentID,
        apiKey: String?,
        gatewayURL: String? = nil,
        manualCookie: String? = nil,
        siteID: String? = nil
    ) {
        Task {
            _ = await saveCredentialsAndRefresh(
                for: agentID,
                apiKey: apiKey,
                gatewayURL: gatewayURL,
                manualCookie: manualCookie,
                siteID: siteID
            )
        }
    }

    /// Saves per-agent credentials into the `0600` vault, cancels any competing browser-login sync,
    /// switches priority back to direct API when an API key / gateway is saved, and awaits the live probe result.
    @discardableResult
    public func saveCredentialsAndRefresh(
        for agentID: AgentID,
        apiKey: String?,
        gatewayURL: String? = nil,
        manualCookie: String? = nil,
        siteID: String? = nil
    ) async -> QuotaSnapshot? {
        let vault = ProviderCredentialStore.shared
        if let siteID {
            vault.setSelectedSiteID(siteID, for: agentID)
        }
        if agentID.authKind.acceptsAPIKey {
            vault.setAPIKey(apiKey, for: agentID, siteID: siteID)
        }
        if agentID.authKind.requiresGatewayURL {
            vault.setGatewayURL(gatewayURL, for: agentID)
        }
        if agentID.authKind.acceptsManualCookie {
            vault.setManualCookie(manualCookie, for: agentID, siteID: siteID)
        }

        // Cancel any lingering browser-login polling so the saved credential refreshes immediately
        // instead of being dropped by `loginCheckGeneration[id] != nil` or hijacked by `preferredWeb`!
        cancelBrowserLoginSync(for: agentID)
        let hasDirectKey = ProviderCredentialStore.sanitizeAPIKey(apiKey) != nil
        let hasGateway = !(gatewayURL?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        if hasDirectKey || hasGateway {
            preferredWeb.remove(agentID)
            browserSyncedAgents.remove(agentID)
            lastWebStamp[agentID] = nil
        }

        ProviderRegistry.invalidateCaches(for: agentID)
        let snap = await refreshAndReturn(agentID: agentID, forceWebProbe: true, allowKeychainPrompt: false)
        if agentID == .minimax {
            Task { [weak self] in
                await self?.refreshServiceStatuses(force: true)
            }
        }
        return snap
    }

    public func clearCredentials(for agentID: AgentID) {
        cancelBrowserLoginSync(for: agentID)
        ProviderCredentialStore.shared.clearAll(for: agentID)
        ProviderRegistry.invalidateCaches(for: agentID)
        Task { await refresh(agentID: agentID, forceWebProbe: true, allowKeychainPrompt: false) }
    }

    public func refreshServiceStatuses(force: Bool = false) async {
        guard !promoFrozen else { return }
        let targetAgents = Array(enabledAgents)
        let reports = await ServiceStatusMonitor.shared.checkStatuses(for: targetAgents, force: force)
        guard !reports.isEmpty else { return }
        var deliveredEvents: [QuotaAlertEvent] = []
        for (id, report) in reports {
            serviceStatuses[id] = report
            let events = alertEngine.evaluateServiceHealth(report, settings: alertSettings)
            deliveredEvents.append(contentsOf: events)
        }
        if !deliveredEvents.isEmpty {
            persistAlertMemory()
            QuotaNotificationDispatcher.deliver(deliveredEvents)
        }
        scheduleJSONReportPersist()
    }

    private func persistAlertMemory() {
        if let data = try? JSONEncoder().encode(alertEngine) {
            defaults.set(data, forKey: "AgentGauge.alertMemory")
        }
    }

    private func scheduleJSONReportPersist() {
        guard !promoFrozen, defaults === UserDefaults.standard else { return }
        jsonReportPersistTask?.cancel()
        let currentSnapshots = snapshots
        let currentStatuses = serviceStatuses
        let currentEnabled = enabledAgents
        jsonReportPersistTask = Task.detached(priority: .utility) {
            try? await Task.sleep(nanoseconds: 600_000_000)
            guard !Task.isCancelled else { return }
            let report = QuotaJSONReport.build(
                from: currentSnapshots,
                statuses: currentStatuses,
                enabledAgents: currentEnabled
            )
            QuotaJSONReport.save(report)
        }
    }

    public func start() {
        let appVer = (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "dev"
        AppLogger.shared.log("System", "\(AppIdentity.name) v\(appVer) 已启动 · AX=\(overlayManager.isAccessibilityTrusted)")
        overlayManager.onWakeNearDock = { [weak self] in
            self?.syncFastLocalStateOnUIWake()
        }
        pushSettingsToOverlay()
        accessibilityTrusted = overlayManager.isAccessibilityTrusted
        overlayManager.setAccessibilityTrusted(accessibilityTrusted)
        registerSleepWakeObservers()

        refreshTimer?.invalidate()
        let rTimer = Timer.scheduledTimer(withTimeInterval: 120.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, !self.isSystemSleeping, !self.overlayManager.isActivelyHovering else { return }
                await self.refreshAll()
            }
        }
        rTimer.tolerance = 12.0
        refreshTimer = rTimer

        permissionCheckTimer?.invalidate()
        lastAuthFingerprintsByAgent = TokenSpendAccountRegistry.perAgentAuthFingerprints()
        let pTimer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
            if Thread.isMainThread {
                MainActor.assumeIsolated {
                    guard let self, !self.isSystemSleeping else { return }
                    let trusted = self.overlayManager.isAccessibilityTrusted
                    if trusted != self.accessibilityTrusted {
                        self.accessibilityTrusted = trusted
                        AppLogger.shared.log("AX", trusted ? "辅助功能权限已授予" : "辅助功能权限未授予")
                        self.overlayManager.setAccessibilityTrusted(trusted)
                    }
                    self.checkAndSyncLocalAccountSwitches()
                    Task { await CodexDockIcons.shared.refreshIfDue(minInterval: 10.0) }
                }
            }
        }
        pTimer.tolerance = 0.35
        permissionCheckTimer = pTimer

        Task {
            await refreshAll()
            let resumeIDs = pendingFDAAutoSyncAgents.filter { enabledAgents.contains($0) }
            if !resumeIDs.isEmpty, Self.blockedDefaultBrowserDataStoreName() == nil {
                for id in resumeIDs {
                    await refresh(agentID: id, forceWebProbe: true, allowKeychainPrompt: true)
                    if snapshots[id]?.remainingPercent != nil {
                        pendingFDAAutoSyncAgents.remove(id)
                    }
                }
            }
        }
    }

    private func registerSleepWakeObservers() {
        let wsCenter = NSWorkspace.shared.notificationCenter
        for obs in workspaceObservers {
            wsCenter.removeObserver(obs)
        }
        workspaceObservers.removeAll()

        let sleepNames: [Notification.Name] = [
            NSWorkspace.screensDidSleepNotification,
            NSWorkspace.willSleepNotification,
            NSWorkspace.sessionDidResignActiveNotification
        ]
        for name in sleepNames {
            let token = wsCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    self?.isSystemSleeping = true
                    self?.overlayManager.hideAll()
                }
            }
            workspaceObservers.append(token)
        }

        let wakeNames: [Notification.Name] = [
            NSWorkspace.screensDidWakeNotification,
            NSWorkspace.didWakeNotification,
            NSWorkspace.sessionDidBecomeActiveNotification
        ]
        for name in wakeNames {
            let token = wsCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    guard let self else { return }
                    let wasSleeping = self.isSystemSleeping
                    self.isSystemSleeping = false
                    if wasSleeping {
                        await self.refreshAll()
                    }
                }
            }
            workspaceObservers.append(token)
        }

        if let prevActiveObs = appActiveObserver {
            NotificationCenter.default.removeObserver(prevActiveObs)
        }
        appActiveObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                await self?.handleAppDidBecomeActiveForPendingLogins()
            }
        }
    }

    public func shutdown() {
        if let appActiveObserver {
            NotificationCenter.default.removeObserver(appActiveObserver)
            self.appActiveObserver = nil
        }
        pendingBrowserLoginParams.removeAll()
        for (_, task) in browserLoginSyncTasks {
            task.cancel()
        }
        browserLoginSyncTasks.removeAll()
        let wsCenter = NSWorkspace.shared.notificationCenter
        for obs in workspaceObservers {
            wsCenter.removeObserver(obs)
        }
        workspaceObservers.removeAll()
        refreshTimer?.invalidate()
        refreshTimer = nil
        permissionCheckTimer?.invalidate()
        permissionCheckTimer = nil
        overlayManager.cleanupAll()
        AppLogger.shared.log("System", "\(AppIdentity.name) 已清理覆盖层并退出")
    }

    public func requestAccessibility() {
        overlayManager.requestAccessibilityPermission()
    }

    public func toggleLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            launchAtLogin = (SMAppService.mainApp.status == .enabled)
        } catch {
            AppLogger.shared.log("System", "设置开机自启失败: \(error.localizedDescription)")
            launchAtLogin = (SMAppService.mainApp.status == .enabled)
        }
    }

    public func waterColor(for agentID: AgentID) -> NSColor {
        if let hex = customWaterColors[agentID], let custom = NSColor.fromHex(hex) {
            return custom
        }
        return agentID.defaultAccentColor
    }

    public func setCustomWaterColor(_ hex: String?, for agentID: AgentID) {
        if let hex, !hex.isEmpty {
            if customWaterColors[agentID]?.caseInsensitiveCompare(hex) == .orderedSame {
                return
            }
            customWaterColors[agentID] = hex
        } else {
            guard customWaterColors[agentID] != nil else { return }
            customWaterColors.removeValue(forKey: agentID)
        }
    }

    public func toggleAgent(_ agentID: AgentID, enabled: Bool) {
        if enabled {
            enabledAgents.insert(agentID)
            if !pinnedAgents.contains(agentID) {
                pinnedAgents.append(agentID)
            }
            Task { await refresh(agentID: agentID) }
        } else {
            cancelBrowserLoginSync(for: agentID)
            enabledAgents.remove(agentID)
        }
    }

    public func setAgentPinned(_ agentID: AgentID, pinned: Bool) {
        if pinned {
            if !pinnedAgents.contains(agentID) {
                pinnedAgents.append(agentID)
            }
            enabledAgents.insert(agentID)
            Task { await refresh(agentID: agentID) }
        } else {
            cancelBrowserLoginSync(for: agentID)
            pinnedAgents.removeAll { $0 == agentID }
            enabledAgents.remove(agentID)
        }
    }

    public typealias BrowserCookieSyncer = @Sendable (AgentID, Bool, Bool, (@MainActor @Sendable () -> Bool)?) async -> BrowserCookieSyncOutcome

    private static let noopBrowserCookieSync: BrowserCookieSyncer = { _, _, _, _ in .unavailable }

    private static let liveBrowserCookieSync: BrowserCookieSyncer = { id, allowInteractive, forcePrompt, shouldCommit in
        await BrowserCookieImporter.shared.syncCookiesToWebKit(
            for: id,
            allowInteractiveKeychain: allowInteractive,
            forcePromptAfterDenial: forcePrompt,
            shouldCommit: shouldCommit
        )
    }

    private var appActiveObserver: NSObjectProtocol?
    private var browserLoginSyncTasks: [AgentID: Task<Void, Never>] = [:]
    private var browserLoginSyncTokens: [AgentID: UUID] = [:]
    private var pendingBrowserLoginParams: [AgentID: (
        useEphemeralStore: Bool,
        syncCookies: BrowserCookieSyncer,
        readPage: QuotaPageReader,
        sessionStamp: @MainActor (AgentID) async -> Int?
    )] = [:]

    public func hasPreferredWebOverride(for agentID: AgentID) -> Bool {
        preferredWeb.contains(agentID)
    }

    public func restoreLocalAutoDetection(for agentID: AgentID) {
        cancelBrowserLoginSync(for: agentID)
        preferredWeb.remove(agentID)
        webAuthVerified.remove(agentID)
        browserSyncedAgents.remove(agentID)
        lastWebStamp[agentID] = nil
        Task { await refresh(agentID: agentID, forceWebProbe: true, allowKeychainPrompt: false) }
    }

    public func cancelBrowserLoginSync(for agentID: AgentID) {
        pendingBrowserLoginParams.removeValue(forKey: agentID)
        browserLoginSyncTokens.removeValue(forKey: agentID)
        browserLoginSyncTasks[agentID]?.cancel()
        browserLoginSyncTasks.removeValue(forKey: agentID)
        cancelLoginCheck(for: agentID)
    }

    func handleAppDidBecomeActiveForPendingLogins() async {
        guard !promoFrozen, !isSystemSleeping else { return }
        // Only trigger for pending browser logins whose initial polling loop has already finished
        let readyIDs = Array(pendingBrowserLoginParams.keys).filter { browserLoginSyncTasks[$0] == nil && enabledAgents.contains($0) }
        for id in readyIDs {
            guard let params = pendingBrowserLoginParams[id],
                  let provider = providers.first(where: { $0.agentID == id }) else { continue }
            let snap = await refreshProvider(
                provider,
                forceWebProbe: true,
                checkingLogin: true,
                requireBrowserCookieSync: true,
                useEphemeralBrowserStore: params.useEphemeralStore,
                allowInteractiveKeychain: false,
                forcePromptAfterDenial: false,
                syncBrowserCookies: params.syncCookies,
                readPage: params.readPage,
                sessionStamp: params.sessionStamp
            )
            if snap?.remainingPercent != nil, displayedWebReadings.contains(id) {
                pendingBrowserLoginParams.removeValue(forKey: id)
            }
        }
    }

    /// Syncs session directly from the system default browser if already signed in there;
    /// guides Full Disk Access if macOS blocks reading the browser directory, or opens the browser when logged out.
    public func openWebLogin(for agentID: AgentID) {
        startBrowserLoginSync(
            for: agentID,
            useEphemeralBrowserStore: true,
            checkDiskPermissionBlock: { Self.blockedDefaultBrowserDataStoreName() },
            openPrivacySettings: Self.openFullDiskAccessSettings
        )
    }

    /// Optional in-app WebKit login window (requires zero Full Disk Access or Keychain permissions).
    public func openEmbeddedWebLogin(for agentID: AgentID) {
        guard agentID.usesWebKitSessionForQuota, let url = agentID.webLoginURL else { return }
        cancelBrowserLoginSync(for: agentID)
        browserSyncedAgents.remove(agentID)
        pendingFDAAutoSyncAgents.remove(agentID)
        guard let provider = providers.first(where: { $0.agentID == agentID }) else { return }
        let canRestoreLocal = (provider is any LocalQuotaSource) && hasPreferredWebOverride(for: agentID)
        let restoreAction: (@MainActor () -> Void)? = canRestoreLocal ? { @MainActor [weak self] in
            self?.restoreLocalAutoDetection(for: agentID)
        } : nil
        WebUsageFetcher.shared.presentLoginWindow(
            for: agentID,
            url: url,
            useLocal: restoreAction,
            check: { @MainActor [weak self] () async -> QuotaSnapshot? in
                guard let self else { return nil }
                return await self.refreshProvider(
                    provider,
                    forceWebProbe: true,
                    checkingLogin: true,
                    requireBrowserCookieSync: false,
                    useEphemeralBrowserStore: false,
                    allowInteractiveKeychain: false
                )
            },
            onClose: { @MainActor [weak self] in
                self?.cancelLoginCheck(for: agentID)
            }
        )
    }

    nonisolated public static func openFullDiskAccessSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") {
            NSWorkspace.shared.open(url)
        }
    }

    /// Detects whether macOS System Policy (`EPERM` / `NSFileReadNoPermissionError`) is blocking read access
    /// to the user's active default browser data directory (e.g. `~/Library/Application Support/Google/Chrome` on macOS 15.4+/26+).
    nonisolated public static func blockedDefaultBrowserDataStoreName(
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        defaultBundleID: String? = nil
    ) -> String? {
        let resolvedBundle: String?
        if let defaultBundleID {
            resolvedBundle = defaultBundleID
        } else {
            guard let appURL = DefaultBrowserLauncher.defaultBrowserApplicationURL() else { return nil }
            resolvedBundle = Bundle(url: appURL)?.bundleIdentifier
        }
        guard let bid = resolvedBundle?.lowercased(), !bid.isEmpty,
              let source = BrowserCookieImporter.standardSources.first(where: { src in
                  src.bundleIDs.contains { $0.lowercased() == bid }
              }) else {
            return nil
        }

        func isPermissionError(_ error: Error) -> Bool {
            let ns = error as NSError
            if ns.domain == NSCocoaErrorDomain && ns.code == NSFileReadNoPermissionError { return true }
            if ns.domain == NSPOSIXErrorDomain && (ns.code == Int(EPERM) || ns.code == Int(EACCES)) { return true }
            if let underlying = ns.userInfo[NSUnderlyingErrorKey] as? NSError {
                if underlying.domain == NSPOSIXErrorDomain && (underlying.code == Int(EPERM) || underlying.code == Int(EACCES)) {
                    return true
                }
            }
            return false
        }

        let fm = FileManager.default
        switch source {
        case .chromium(let name, _, let relPath, _):
            let dir = homeDirectory.appendingPathComponent(relPath, isDirectory: true)
            let localState = dir.appendingPathComponent("Local State")
            if fm.fileExists(atPath: localState.path) {
                do {
                    let fh = try FileHandle(forReadingFrom: localState)
                    try? fh.close()
                } catch where isPermissionError(error) {
                    return name
                } catch {}
            } else if fm.fileExists(atPath: dir.path) {
                do {
                    _ = try fm.contentsOfDirectory(atPath: dir.path)
                } catch where isPermissionError(error) {
                    return name
                } catch {}
            }
        case .firefox(let name, _, let relPath):
            let dir = homeDirectory.appendingPathComponent(relPath, isDirectory: true)
            if fm.fileExists(atPath: dir.path) {
                do {
                    _ = try fm.contentsOfDirectory(atPath: dir.path)
                } catch where isPermissionError(error) {
                    return name
                } catch {}
            }
        case .safari(let name, _, let relFiles):
            for rel in relFiles {
                let file = homeDirectory.appendingPathComponent(rel)
                if fm.fileExists(atPath: file.path) {
                    do {
                        let fh = try FileHandle(forReadingFrom: file)
                        try? fh.close()
                    } catch where isPermissionError(error) {
                        return name
                    } catch {}
                }
            }
        }
        return nil
    }

    @MainActor
    private static func waitForDelayOrAppActivation(nanoseconds: UInt64) async {
        final class ResumeGate: @unchecked Sendable {
            private let lock = NSLock()
            private var cont: CheckedContinuation<Void, Never>?
            private var resumed = false

            func arm(_ c: CheckedContinuation<Void, Never>) {
                lock.lock()
                if resumed {
                    lock.unlock()
                    c.resume()
                } else {
                    cont = c
                    lock.unlock()
                }
            }

            func fire() {
                lock.lock()
                guard !resumed else {
                    lock.unlock()
                    return
                }
                resumed = true
                let c = cont
                cont = nil
                lock.unlock()
                c?.resume()
            }
        }

        let gate = ResumeGate()
        let observer = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { _ in
            gate.fire()
        }
        let sleepTask = Task.detached {
            try? await Task.sleep(nanoseconds: nanoseconds)
            gate.fire()
        }
        defer {
            NotificationCenter.default.removeObserver(observer)
            sleepTask.cancel()
        }
        await withTaskCancellationHandler {
            await withCheckedContinuation { cont in
                gate.arm(cont)
            }
        } onCancel: {
            gate.fire()
        }
    }

    static func canApplyBrowserOpen(_ token: UUID, current: UUID?) -> Bool {
        !Task.isCancelled && current == token
    }

    @discardableResult
    func startBrowserLoginSync(
        for agentID: AgentID,
        useEphemeralBrowserStore: Bool = false,
        checkDiskPermissionBlock: @escaping @Sendable () -> String? = { nil },
        openPrivacySettings: @escaping @Sendable () -> Void = {},
        openBrowser: @escaping @Sendable (URL) async throws -> Void = { try await DefaultBrowserLauncher.openInDefaultBrowser($0) },
        syncCookies: @escaping BrowserCookieSyncer = NousStore.liveBrowserCookieSync,
        readPage: @escaping QuotaPageReader = WebUsageFetcher.readQuotaPage,
        sessionStamp: @escaping @MainActor (AgentID) async -> Int? = WebUsageFetcher.sessionStamp,
        pollDelaysNs: [UInt64] = [1_200_000_000, 3_200_000_000, 5_500_000_000, 9_000_000_000, 14_000_000_000, 20_000_000_000, 28_000_000_000]
    ) -> Task<Void, Never>? {
        guard agentID.supportsBrowserLoginSync,
              let url = ProviderCredentialStore.shared.selectedSite(for: agentID).flatMap({ URL(string: $0.loginURL) }) ?? agentID.webLoginURL else { return nil }
        cancelBrowserLoginSync(for: agentID)

        guard let provider = providers.first(where: { $0.agentID == agentID }) else { return nil }

        // Check upfront if macOS System Policy (`com.apple.macl`) is blocking read access to the default browser folder
        if let blockedBrowser = checkDiskPermissionBlock() {
            pendingFDAAutoSyncAgents.insert(agentID)
            pendingBrowserLoginParams[agentID] = (
                useEphemeralStore: useEphemeralBrowserStore,
                syncCookies: syncCookies,
                readPage: readPage,
                sessionStamp: sessionStamp
            )
            let msg = "请在「完全磁盘访问权限」勾选 \(AppIdentity.name) 以同步 \(blockedBrowser)（或点 ⋯ 内置登录）"
            let blockedSnap = QuotaSnapshot(
                agentID: agentID,
                remainingPercent: nil,
                isWorking: snapshots[agentID]?.isWorking ?? false,
                sourceDescription: agentID.shortName,
                requiresWebLogin: true,
                errorMessage: msg
            )
            rawSnapshots[agentID] = blockedSnap
            snapshots[agentID] = blockedSnap
            overlayManager.updateSnapshots(snapshots)
            AppLogger.shared.log(agentID.displayName, "macOS 拦截读取 \(blockedBrowser) 目录，已打开「完全磁盘访问权限」（勾选重启后自动同步，或点 ⋯ 用内置网页登录）")
            openPrivacySettings()
            return nil
        }
        let syncToken = UUID()
        browserLoginSyncTokens[agentID] = syncToken
        pendingBrowserLoginParams[agentID] = (
            useEphemeralStore: useEphemeralBrowserStore,
            syncCookies: syncCookies,
            readPage: readPage,
            sessionStamp: sessionStamp
        )

        if appActiveObserver == nil {
            appActiveObserver = NotificationCenter.default.addObserver(
                forName: NSApplication.didBecomeActiveNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor in
                    await self?.handleAppDidBecomeActiveForPendingLogins()
                }
            }
        }

        if snapshots[agentID]?.remainingPercent == nil {
            let waiting = QuotaSnapshot(
                agentID: agentID,
                remainingPercent: nil,
                isWorking: snapshots[agentID]?.isWorking ?? false,
                sourceDescription: agentID.shortName,
                requiresWebLogin: false,
                errorMessage: "正在读取默认浏览器登录态…"
            )
            rawSnapshots[agentID] = waiting
            snapshots[agentID] = waiting
            overlayManager.updateSnapshots(snapshots)
        }

        let syncTask = Task { @MainActor [weak self] in
            guard let self, !Task.isCancelled, self.browserLoginSyncTokens[agentID] == syncToken else { return }

            // 1) Try immediate sync while AgentGauge is frontmost:
            //    If the user is ALREADY signed in inside Chrome/Safari/Firefox, pull quota right away without jumping out!
            let directSnap = await self.refreshProvider(
                provider,
                forceWebProbe: true,
                checkingLogin: true,
                requireBrowserCookieSync: true,
                useEphemeralBrowserStore: useEphemeralBrowserStore,
                allowInteractiveKeychain: true,
                forcePromptAfterDenial: true,
                syncBrowserCookies: syncCookies,
                readPage: readPage,
                sessionStamp: sessionStamp
            )
            guard !Task.isCancelled, self.browserLoginSyncTokens[agentID] == syncToken else { return }
            if directSnap?.remainingPercent != nil {
                self.pendingBrowserLoginParams.removeValue(forKey: agentID)
                self.browserLoginSyncTokens.removeValue(forKey: agentID)
                self.browserLoginSyncTasks.removeValue(forKey: agentID)
                AppLogger.shared.log(agentID.displayName, "已直接同步默认浏览器登录态与额度")
                return
            }

            // 2) Not signed in yet (or session expired) -> open official page in the default browser for native login
            let openResult: Result<Void, Error>
            do {
                try await openBrowser(url)
                openResult = .success(())
            } catch {
                openResult = .failure(error)
            }
            // The launcher may finish after cancellation or a replacement login.
            guard Self.canApplyBrowserOpen(syncToken, current: self.browserLoginSyncTokens[agentID]) else { return }
            switch openResult {
            case .success:
                AppLogger.shared.log(agentID.displayName, "已在默认浏览器打开登录页，等待自动同步额度…")
                if self.snapshots[agentID]?.remainingPercent == nil {
                    let opened = QuotaSnapshot(
                        agentID: agentID,
                        remainingPercent: nil,
                        isWorking: self.snapshots[agentID]?.isWorking ?? false,
                        sourceDescription: agentID.shortName,
                        requiresWebLogin: false,
                        errorMessage: "已在浏览器打开，登录后自动拉取额度…"
                    )
                    self.rawSnapshots[agentID] = opened
                    self.snapshots[agentID] = opened
                    self.overlayManager.updateSnapshots(self.snapshots)
                }
            case .failure(let error):
                let msg = "无法打开默认浏览器：\(error.localizedDescription)"
                AppLogger.shared.log(agentID.displayName, msg)
                if self.snapshots[agentID]?.remainingPercent == nil {
                    let failed = QuotaSnapshot(
                        agentID: agentID,
                        remainingPercent: nil,
                        sourceDescription: agentID.shortName,
                        requiresWebLogin: true,
                        errorMessage: msg
                    )
                    self.rawSnapshots[agentID] = failed
                    self.snapshots[agentID] = failed
                    self.overlayManager.updateSnapshots(self.snapshots)
                }
                if self.browserLoginSyncTokens[agentID] == syncToken {
                    self.pendingBrowserLoginParams.removeValue(forKey: agentID)
                    self.browserLoginSyncTokens.removeValue(forKey: agentID)
                    self.browserLoginSyncTasks.removeValue(forKey: agentID)
                }
                return
            }

            for delayNs in pollDelaysNs {
                guard !Task.isCancelled else { return }
                await Self.waitForDelayOrAppActivation(nanoseconds: delayNs)
                guard !Task.isCancelled, self.browserLoginSyncTokens[agentID] == syncToken else { return }

                let snap = await self.refreshProvider(
                    provider,
                    forceWebProbe: true,
                    checkingLogin: true,
                    requireBrowserCookieSync: true,
                    useEphemeralBrowserStore: useEphemeralBrowserStore,
                    allowInteractiveKeychain: false,
                    forcePromptAfterDenial: false,
                    syncBrowserCookies: syncCookies,
                    readPage: readPage,
                    sessionStamp: sessionStamp
                )
                if snap?.remainingPercent != nil {
                    if self.browserLoginSyncTokens[agentID] == syncToken {
                        self.pendingBrowserLoginParams.removeValue(forKey: agentID)
                        self.browserLoginSyncTokens.removeValue(forKey: agentID)
                        self.browserLoginSyncTasks.removeValue(forKey: agentID)
                    }
                    return
                }
            }
            if self.browserLoginSyncTokens[agentID] == syncToken {
                self.browserLoginSyncTokens.removeValue(forKey: agentID)
                self.browserLoginSyncTasks.removeValue(forKey: agentID)
            }
        }
        browserLoginSyncTasks[agentID] = syncTask
        return syncTask
    }

    /// Promo capture mode: replace live snapshots with synthetic demo data (no real account info) and freeze refreshes.
    /// Never touches persisted pinned / enabled settings.
    private var promoFrozen = false

    public func enablePromoDemoMode() {
        promoFrozen = true
        pinnedAgents = [.antigravity, .cursor, .workbuddy, .deepseek, .grokbot, .gemini, .claude, .codex]
        enabledAgents = [.antigravity, .cursor, .workbuddy, .deepseek, .grokbot, .claude, .codex]
        snapshots = PromoDemoData.snapshots()
        overlayManager.updateSnapshots(snapshots)
    }

    private func refreshCachedAntigravitySnapshot() {
        let focus = antigravityPoolFocus
        let generation = refreshGeneration[.antigravity]
        Task.detached(priority: .userInitiated) {
            guard let snapshot = AntigravityProvider.reevaluateFromCache(poolFocus: focus) else { return }
            await MainActor.run {
                // A fetch may have completed while the cached reading was being reformatted.
                guard !self.promoFrozen, self.antigravityPoolFocus == focus,
                      self.refreshGeneration[.antigravity] == generation,
                      self.rawSnapshots[.antigravity]?.updatedAt == snapshot.updatedAt else { return }
                self.rawSnapshots[.antigravity] = snapshot
                let adjusted = self.applySavedPlanMultiplier(to: snapshot)
                if self.snapshots[.antigravity] != adjusted {
                    self.snapshots[.antigravity] = adjusted
                    self.overlayManager.updateSnapshots(self.snapshots)
                }
            }
        }
    }

    /// Ultra-fast (<0.05ms pure POSIX `stat`) watcher for local account/auth file switches across
    /// ChatGPT/Codex, Antigravity, Claude, Gemini CLI, Grok/Cursor, and WorkBuddy.
    /// Immediately updates `TokenSpendStore` account profiles and refreshes live Quota for any switched tool.
    public func checkAndSyncLocalAccountSwitches() {
        guard !promoFrozen, !isSystemSleeping else { return }
        let current = TokenSpendAccountRegistry.perAgentAuthFingerprints()
        if lastAuthFingerprintsByAgent.isEmpty {
            lastAuthFingerprintsByAgent = current
            return
        }
        var changedAgents: [AgentID] = []
        for (agentID, fp) in current where lastAuthFingerprintsByAgent[agentID] != fp {
            changedAgents.append(agentID)
        }
        guard !changedAgents.isEmpty else { return }
        lastAuthFingerprintsByAgent = current

        TokenSpendStore.shared.syncAccountsIfNeeded(force: true)
        accountRegistryRevision &+= 1

        for agentID in changedAgents where enabledAgents.contains(agentID) {
            ProviderRegistry.invalidateCaches(for: agentID)
            Task { [weak self] in
                await self?.refresh(agentID: agentID, forceWebProbe: false)
            }
        }
    }

    /// Ultra-lightweight (<0.5ms off-main-thread) sync triggered when the pointer approaches the Dock or opens the Menu Bar popover:
    /// 1) Detects local account switches immediately (<0.05ms `stat`) with zero throttle delay;
    /// 2) Re-resolves Antigravity's active model pool (`Gemini` vs `Anthropic`) immediately after model dropdown switches;
    /// 3) Triggers background refresh for any enabled provider whose `resetsAt` deadline has just passed.
    public func syncFastLocalStateOnUIWake() {
        guard !promoFrozen, !isSystemSleeping else { return }
        checkAndSyncLocalAccountSwitches()

        let now = Date()
        guard now.timeIntervalSince(lastFastWakeSyncAt) >= 2.0 else { return }
        lastFastWakeSyncAt = now

        if enabledAgents.contains(.antigravity) {
            refreshCachedAntigravitySnapshot()
        }

        for id in enabledAgents {
            if let snap = snapshots[id], let r = snap.resetsAt, now >= r {
                Task { await refresh(agentID: id, forceWebProbe: false) }
            }
        }
    }

    public func refreshAll(forceWebProbe: Bool = false) async {
        guard !promoFrozen else { return }
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }

        if forceWebProbe {
            ProviderRegistry.invalidateCaches(for: nil)
        }

        let activeProviders = providers.filter { enabledAgents.contains($0.agentID) }
        // Fire external status-page checks independently so slow status feeds NEVER block quota refresh completion!
        Task { [weak self] in
            await self?.refreshServiceStatuses(force: forceWebProbe)
        }
        await withTaskGroup(of: Void.self) { group in
            for provider in activeProviders {
                let id = provider.agentID
                let isBrowserManaged = browserSyncedAgents.contains(id)
                group.addTask { [weak self] in
                    _ = await self?.refreshProvider(
                        provider,
                        forceWebProbe: forceWebProbe,
                        requireBrowserCookieSync: isBrowserManaged,
                        useEphemeralBrowserStore: true,
                        allowInteractiveKeychain: false,
                        syncBrowserCookies: isBrowserManaged ? Self.liveBrowserCookieSync : Self.noopBrowserCookieSync
                    )
                }
            }
        }
    }

    public func refresh(agentID: AgentID, forceWebProbe: Bool = false, allowKeychainPrompt: Bool = false) async {
        _ = await refreshAndReturn(agentID: agentID, forceWebProbe: forceWebProbe, allowKeychainPrompt: allowKeychainPrompt)
    }

    @discardableResult
    public func refreshAndReturn(agentID: AgentID, forceWebProbe: Bool = false, allowKeychainPrompt: Bool = false) async -> QuotaSnapshot? {
        guard !promoFrozen else { return nil }
        if forceWebProbe {
            ProviderRegistry.invalidateCaches(for: agentID)
        }
        guard let provider = providers.first(where: { $0.agentID == agentID }) else { return nil }
        let isBrowserManaged = browserSyncedAgents.contains(agentID)
        let shouldSyncFromBrowser = allowKeychainPrompt || isBrowserManaged
        return await refreshProvider(
            provider,
            forceWebProbe: forceWebProbe,
            requireBrowserCookieSync: isBrowserManaged,
            useEphemeralBrowserStore: true,
            allowInteractiveKeychain: allowKeychainPrompt,
            syncBrowserCookies: shouldSyncFromBrowser ? Self.liveBrowserCookieSync : Self.noopBrowserCookieSync
        )
    }

    private var attemptedWebDiscovery: Set<AgentID> = []
    private var displayedWebReadings: Set<AgentID> = []
    private var lastWebStamp: [AgentID: Int] = [:]
    private var geminiNativeQuotaState = GeminiNativeQuotaState.undiscovered
    // An explicit source choice survives logout; a periodic refresh must not switch accounts.
    @Published private(set) var preferredWeb: Set<AgentID> {
        didSet { defaults.set(preferredWeb.map(\.rawValue), forKey: "AgentGauge.preferredWeb") }
    }
    private var loginCheckGeneration: [AgentID: UInt64] = [:]

    func cancelLoginCheck(for id: AgentID) {
        if loginCheckGeneration.removeValue(forKey: id) != nil { refreshGeneration[id, default: 0] &+= 1 }
    }

    @discardableResult
    func refreshProvider(_ provider: any UsageProvider, forceWebProbe: Bool,
                         checkingLogin: Bool = false,
                         requireBrowserCookieSync: Bool = false,
                         useEphemeralBrowserStore: Bool = false,
                         allowInteractiveKeychain: Bool = false,
                         forcePromptAfterDenial: Bool = false,
                         syncBrowserCookies: @escaping BrowserCookieSyncer = { _, _, _, _ in .unavailable },
                         readPage: @escaping QuotaPageReader = WebUsageFetcher.readQuotaPage,
                         sessionStamp: @escaping @MainActor (AgentID) async -> Int? = WebUsageFetcher.sessionStamp) async -> QuotaSnapshot? {
        let id = provider.agentID
        guard !promoFrozen, checkingLogin || loginCheckGeneration[id] == nil else { return nil }
        let nextGen = (refreshGeneration[id] ?? 0) &+ 1
        refreshGeneration[id] = nextGen
        if checkingLogin { loginCheckGeneration[id] = nextGen }
        defer {
            if loginCheckGeneration[id] == nextGen { loginCheckGeneration[id] = nil }
        }

        let firstSnapshotPending = snapshots[id] == nil
        if firstSnapshotPending { initialProbes[id, default: 0] += 1 }
        inFlightRefreshCounts[id, default: 0] += 1
        refreshingAgents.insert(id)
        defer {
            if firstSnapshotPending, let count = initialProbes[id] {
                initialProbes[id] = count > 1 ? count - 1 : nil
            }
            if let rc = inFlightRefreshCounts[id] {
                if rc > 1 {
                    inFlightRefreshCounts[id] = rc - 1
                } else {
                    inFlightRefreshCounts[id] = nil
                    refreshingAgents.remove(id)
                }
            }
        }

        func isCurrent() -> Bool {
            !Task.isCancelled && !promoFrozen && refreshGeneration[id] == nextGen
        }

        let previous = snapshots[id]
        let previouslyWeb = displayedWebReadings.contains(id)
        var freshRaw: QuotaSnapshot
        var sameWebSession = false
        var fromWeb = false
        let local = provider as? any LocalQuotaSource
        // A manual Gemini consumer probe may use the shared Google session; a passive
        // developer CLI refresh must never treat that cookie as a connected consumer account.
        let manualGemini = id == .gemini && forceWebProbe
        let useWeb = checkingLogin || preferredWeb.contains(id) || (id == .gemini && webAuthVerified.contains(id))
        var native: QuotaSnapshot?
        var capturedDiag: QuotaResponseLog.Summary?
        var geminiPanel: GeminiNativeQuotaState.Presentation?
        if let gemini = provider as? GeminiProvider, !checkingLogin, !preferredWeb.contains(id) {
            let read = await gemini.fetchNativeAppQuota()
            guard isCurrent() else { return nil }
            geminiPanel = geminiNativeQuotaState.present(read)
        }
        if let geminiPanel {
            native = geminiPanel.snapshot
        } else if !id.usesWebKitSessionForQuota {
            let captured = await ProviderRefreshContext.$allowInteractiveKeychain.withValue(allowInteractiveKeychain) {
                await ProviderRefreshContext.$forcePromptAfterDenial.withValue(forcePromptAfterDenial) {
                    await ProviderRefreshContext.$forceRefresh.withValue(forceWebProbe) {
                        await QuotaResponseLog.capture(for: id) {
                            await provider.fetchSnapshot()
                        }
                    }
                }
            }
            native = captured.result
            capturedDiag = captured.summary
        } else if !useWeb, !manualGemini, let local {
            let captured = await ProviderRefreshContext.$allowInteractiveKeychain.withValue(allowInteractiveKeychain) {
                await ProviderRefreshContext.$forcePromptAfterDenial.withValue(forcePromptAfterDenial) {
                    await ProviderRefreshContext.$forceRefresh.withValue(forceWebProbe) {
                        await QuotaResponseLog.capture(for: id) {
                            await local.fetchLocalQuota()
                        }
                    }
                }
            }
            native = captured.result
            capturedDiag = captured.summary
        }
        guard isCurrent() else { return nil }
        if let diag = capturedDiag, !diag.entries.isEmpty {
            diagnosticsByAgent[id] = diag
        }
        if let native {
            freshRaw = native
            lastWebStamp[id] = nil
        } else {
            let verified = webAuthVerified.contains(id)
            let mayDiscover = (id != .gemini || id.isInstalledOnMac) && !attemptedWebDiscovery.contains(id)
            if !forceWebProbe && !verified && !mayDiscover {
                // Preserve the first actionable failure until a deliberate retry.
                if let previous, previous.remainingPercent == nil { return previous }
                freshRaw = QuotaSnapshot(agentID: id, remainingPercent: nil, sourceDescription: id.shortName,
                                         requiresWebLogin: true, errorMessage: "请点击「登录同步」在默认浏览器登录")
            } else {
                let syncOutcome = await syncBrowserCookies(
                    id,
                    allowInteractiveKeychain,
                    forcePromptAfterDenial,
                    { [weak self] in
                        guard let self else { return false }
                        return !Task.isCancelled && !self.promoFrozen && self.refreshGeneration[id] == nextGen
                    }
                )
                guard isCurrent() else { return nil }

                let shouldProceedToWebFetch: Bool
                var activeReadPage = readPage
                var activeSessionStamp = sessionStamp
                var syncedFromDefaultBrowser = false
                let hasExistingNativeWebSession = !browserSyncedAgents.contains(id) && verified && !checkingLogin

                switch syncOutcome {
                case .noActiveSessionInBrowser(let browserName):
                    if hasExistingNativeWebSession {
                        // Keep reading an already-established WebKit session (e.g. WorkBuddy) when browser has no cookie for it
                        freshRaw = QuotaSnapshot(agentID: id, remainingPercent: nil, sourceDescription: id.shortName)
                        shouldProceedToWebFetch = true
                    } else {
                        fromWeb = true
                        attemptedWebDiscovery.insert(id)
                        if verified { webAuthVerified.remove(id) }
                        lastWebStamp[id] = nil
                        freshRaw = QuotaSnapshot(
                            agentID: id,
                            remainingPercent: nil,
                            isWorking: previous?.isWorking ?? false,
                            sourceDescription: "\(id.shortName) 未连接",
                            requiresWebLogin: true,
                            errorMessage: "\(browserName) 当前尚未登录 \(id.shortName)，请点击「登录同步」"
                        )
                        shouldProceedToWebFetch = false
                    }
                case .unavailable where requireBrowserCookieSync:
                    fromWeb = true
                    attemptedWebDiscovery.insert(id)
                    lastWebStamp[id] = nil
                    freshRaw = QuotaSnapshot(
                        agentID: id,
                        remainingPercent: nil,
                        isWorking: previous?.isWorking ?? false,
                        sourceDescription: id.shortName,
                        requiresWebLogin: true,
                        errorMessage: "未能读取默认浏览器登录态，请点击「登录同步」并允许访问"
                    )
                    shouldProceedToWebFetch = false
                case .syncedSession(_, let records):
                    syncedFromDefaultBrowser = true
                    if useEphemeralBrowserStore {
                        let ctx = await WebUsageFetcher.makeEphemeralSessionContext(seededWith: records)
                        guard isCurrent() else { return nil }
                        activeReadPage = ctx.readPage
                        activeSessionStamp = ctx.sessionStamp
                    }
                    freshRaw = QuotaSnapshot(agentID: id, remainingPercent: nil, sourceDescription: id.shortName)
                    shouldProceedToWebFetch = true
                case .unavailable:
                    freshRaw = QuotaSnapshot(agentID: id, remainingPercent: nil, sourceDescription: id.shortName)
                    shouldProceedToWebFetch = true
                }

                if shouldProceedToWebFetch {
                    let isIsolatedEphemeralRead = syncedFromDefaultBrowser && useEphemeralBrowserStore
                    let before = await activeSessionStamp(id)
                    guard isCurrent() else { return nil }
                    if !forceWebProbe, let before, before == lastWebStamp[id], let previous,
                       previous.remainingPercent != nil, previous.errorMessage == nil,
                       Date().timeIntervalSince(previous.updatedAt) < 120,
                       previous.resetsAt.map({ $0 > Date() }) ?? true { return previous }
                    freshRaw = await WebSessionQuota.fetch(id, readPage: activeReadPage)
                    var after = await activeSessionStamp(id)
                    guard isCurrent() else { return nil }
                    let sessionUnchanged = isIsolatedEphemeralRead ? (after != nil || before != nil) : (before == after)
                    var cacheableStamp = after ?? before
                    if !isIsolatedEphemeralRead, !sessionUnchanged, freshRaw.remainingPercent != nil {
                        // A quota request in shared persistent WebKit store can itself issue or renew a login cookie.
                        // Read once under the new cookie, discarding the first response across the boundary.
                        let firstEmail = freshRaw.accountEmail?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                        let retryStamp = after
                        freshRaw = await WebSessionQuota.fetch(id, readPage: activeReadPage)
                        after = await activeSessionStamp(id)
                        guard isCurrent() else { return nil }
                        cacheableStamp = retryStamp == after ? after : nil
                        if retryStamp != after, freshRaw.remainingPercent != nil {
                            let retryEmail = freshRaw.accountEmail?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                            let sameAccount = firstEmail?.isEmpty == false && firstEmail == retryEmail
                            let interactive = checkingLogin || WebUsageFetcher.shared.hasOpenLoginWindows
                            if after == nil || (interactive && !sameAccount) {
                                freshRaw = QuotaSnapshot(agentID: id, remainingPercent: nil, sourceDescription: id.shortName,
                                                         errorMessage: "网页登录状态已变化，请重新检查额度")
                            }
                        }
                    }
                    fromWeb = true
                    sameWebSession = sessionUnchanged && cacheableStamp != nil && cacheableStamp == lastWebStamp[id]
                    attemptedWebDiscovery.insert(id)
                    if freshRaw.remainingPercent != nil {
                        lastWebStamp[id] = cacheableStamp
                        if !verified { webAuthVerified.insert(id) }
                        if syncedFromDefaultBrowser, !browserSyncedAgents.contains(id) {
                            browserSyncedAgents.insert(id)
                        }
                        if checkingLogin, local != nil, !preferredWeb.contains(id) { preferredWeb.insert(id) }
                    } else if freshRaw.requiresWebLogin && verified {
                        webAuthVerified.remove(id)
                    }
                    if freshRaw.remainingPercent == nil && (!sameWebSession || freshRaw.requiresWebLogin) {
                        lastWebStamp[id] = nil
                    }
                }

                if manualGemini, !useWeb, freshRaw.remainingPercent == nil, let local,
                   let cli = await local.fetchLocalQuota() {
                    guard isCurrent() else { return nil }
                    freshRaw = cli
                    fromWeb = false
                    lastWebStamp[id] = nil
                }
            }
        }
        guard isCurrent() else { return nil }
        let fresh = applySavedPlanMultiplier(to: freshRaw)
        // Checking a candidate web account commits a source switch only on success.
        // The window still gets its fresh error while the working native source stays visible.
        if checkingLogin, fresh.remainingPercent == nil, local != nil, !previouslyWeb,
           !preferredWeb.contains(id), previous?.remainingPercent != nil {
            return fresh
        }
        let preserve: Bool
        if fromWeb {
            // A timeout usually carries no email. Only a previously successful read from
            // this same product session can be retained for display. Return fresh to the window.
            preserve = sameWebSession && previous?.remainingPercent != nil && fresh.remainingPercent == nil
                && !fresh.requiresWebLogin && (fresh.accountEmail == nil || fresh.accountEmail == previous?.accountEmail)
        } else {
            preserve = geminiPanel == nil && !previouslyWeb
                && (previous.map { Self.shouldPreservePreviousQuota(previous: $0, fresh: fresh) } ?? false)
        }

        if !preserve {
            if fromWeb && fresh.remainingPercent != nil { displayedWebReadings.insert(id) }
            else { displayedWebReadings.remove(id) }
        }
        if fresh.remainingPercent != nil {
            if fromWeb {
                pendingBrowserLoginParams.removeValue(forKey: id)
            }
            rawSnapshots[id] = freshRaw
            snapshots[id] = fresh
            if fresh.hasMeaningfulChange(from: previous) {
                let valDesc = fresh.formattedTooltipValue(showPercentageSign: showPercentageSign)
                let tierTag = fresh.compactPlanBadge.map { " [\($0)]" } ?? ""
                AppLogger.shared.log(id.displayName, "\(valDesc)\(tierTag) · 重置: \(fresh.formattedCountdown()) · 来源: \(fresh.sourceDescription)")
            }
        } else if let prev = previous, preserve {
            let preserved = QuotaSnapshot(
                agentID: id,
                remainingPercent: prev.remainingPercent,
                creditsRemaining: prev.creditsRemaining,
                creditsTotal: prev.creditsTotal,
                balanceDisplay: prev.balanceDisplay,
                dockBalanceShort: prev.dockBalanceShort,
                accountEmail: prev.accountEmail,
                accountHandle: prev.accountHandle,
                planTier: fresh.planTier ?? prev.planTier,
                primaryLabel: prev.primaryLabel,
                resetsAt: prev.resetsAt,
                resetText: prev.resetText,
                windows: prev.windows,
                subtitle: prev.subtitle,
                isWorking: fresh.isWorking,
                sourceDescription: prev.sourceDescription,
                updatedAt: prev.updatedAt,
                requiresWebLogin: false,
                errorMessage: fresh.errorMessage
            )
            snapshots[id] = preserved
            if let err = fresh.errorMessage, err != prev.errorMessage {
                AppLogger.shared.log(id.displayName, err)
            }
        } else {
            rawSnapshots[id] = freshRaw
            snapshots[id] = fresh
            if let err = fresh.errorMessage, fresh.hasMeaningfulChange(from: previous) {
                AppLogger.shared.log(id.displayName, err)
            }
        }

        overlayManager.updateSnapshots(snapshots)
        if !checkingLogin, let effective = snapshots[id] {
            if effective.accountEmail != nil || effective.accountHandle != nil {
                let agentID = effective.agentID
                let email = effective.accountEmail
                let handle = effective.accountHandle
                let planTier = effective.planTier
                let identityChanged = (email != previous?.accountEmail) || (handle != previous?.accountHandle)
                Task.detached(priority: .utility) { [weak self] in
                    TokenSpendAccountRegistry.shared.recordObservedAccount(
                        agentID: agentID,
                        email: email,
                        handle: handle,
                        planTier: planTier
                    )
                    if identityChanged {
                        await MainActor.run {
                            self?.accountRegistryRevision &+= 1
                            TokenSpendStore.shared.syncAccountsIfNeeded(force: true)
                        }
                    }
                }
            }
            if geminiPanel?.isFresh != false {
                let events = alertEngine.evaluateSnapshot(effective, settings: alertSettings)
                if !events.isEmpty {
                    persistAlertMemory()
                    QuotaNotificationDispatcher.deliver(events)
                }
            }
            scheduleJSONReportPersist()
        }
        return fresh
    }

    public func setHoverTooltipEnabled(_ enabled: Bool) {
        if enabled {
            if tooltipDetailMode == .off {
                tooltipDetailMode = lastNonOffTooltipMode
            }
        } else {
            tooltipDetailMode = .off
        }
    }

    public func resetBadgeCustomization() {
        showDockBadge = true
        showPercentageSign = true
        badgeStyle = .refTopTimerScrim
        numberColorMode = .smartInvert
        badgeScale = 1.50
        badgeOpacity = 0.85
    }

    private func pushSettingsToOverlay() {
        overlayManager.updateSettings(
            isMasterEnabled: isMasterEnabled,
            enabledAgents: enabledAgents,
            showDockBadge: showDockBadge,
            showPercentageSign: showPercentageSign,
            tooltipDetailMode: tooltipDetailMode,
            numberColorMode: numberColorMode,
            badgeStyle: badgeStyle,
            badgeScale: badgeScale,
            badgeOpacity: badgeOpacity,
            customWaterColors: customWaterColors
        )
    }
}
