import AppKit
import Foundation
import WebKit

public enum WebFetchOutcome: Sendable {
    case payload(Data)
    case missingCookies
    case transientFailure
}

typealias QuotaPageReader = @Sendable (URL, String, [String]) async -> WebFetchOutcome

@MainActor
public final class WebUsageFetcher: NSObject, WKNavigationDelegate {
    public static let shared = WebUsageFetcher()
    static let quotaUserAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.4 Safari/605.1.15"

    private var loginWindows: [AgentID: WebQuotaLoginController] = [:]
    public static let loginWindowsDidChange = Notification.Name("AgentGauge.loginWindowsDidChange")
    public var hasOpenLoginWindows: Bool { !loginWindows.isEmpty }
    private var hiddenWebView: WKWebView?
    private var activeRequestID: UInt64 = 0
    private var pendingContinuation: CheckedContinuation<WebFetchOutcome, Never>?
    private var pendingScript: String?
    private var pollTask: Task<Void, Never>?
    private var timeoutTask: Task<Void, Never>?
    private var isEvaluating: Bool = false
    private var waiters: [CheckedContinuation<Void, Never>] = []
    private var cachedBlockRules: WKContentRuleList?
    private var didCompileRules: Bool = false
    private var cookieGeneration: UInt64 = 0
    private var cachedCookieDomains: [String]?
    private var lastCookieFetch: Date = .distantPast

    nonisolated static func readQuotaPage(_ url: URL, _ script: String, _ domains: [String]) async -> WebFetchOutcome {
        await shared.evaluatePageOutcome(url: url, script: script, requireExistingCookiesFor: domains)
    }

    private override init() {
        super.init()
    }

    public func openLoginWindow(for agentID: AgentID, url: URL, onClose: @escaping @MainActor () -> Void) {
        presentLoginWindow(for: agentID, url: url, check: nil) { [weak self] in
            self?.invalidateCookieCache()
            onClose()
        }
    }

    @discardableResult
    func presentLoginWindow(for agentID: AgentID, url: URL, useLocal: (@MainActor () -> Void)? = nil, check: (@MainActor () async -> QuotaSnapshot?)?,
                            onClose: @escaping @MainActor () -> Void = {}) -> WebQuotaLoginController {
        if let existing = loginWindows[agentID], existing.finished { existing.close() }
        let controller: WebQuotaLoginController
        if let existing = loginWindows[agentID] {
            controller = existing
        } else {
            controller = WebQuotaLoginController(agentID: agentID, url: url, useLocal: useLocal, check: check) { [weak self] in
                self?.loginWindows.removeValue(forKey: agentID)
                onClose()
                NotificationCenter.default.post(name: Self.loginWindowsDidChange, object: self)
            }
            loginWindows[agentID] = controller
            NotificationCenter.default.post(name: Self.loginWindowsDidChange, object: self)
        }
        controller.showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
        return controller
    }

    // Ephemeral equality token, scoped to cookies that can reach this exact product URL.
    // Never persisted or logged. Do not compare anonymous/empty stores as proof of identity.
    static func sessionStamp(for id: AgentID) async -> Int? {
        await sessionStamp(for: id, in: .default())
    }

    static func sessionStamp(for id: AgentID, in dataStore: WKWebsiteDataStore) async -> Int? {
        guard let url = id.webLoginURL else { return nil }
        let cookies = await dataStore.httpCookieStore.allCookies()
        return sessionStamp(cookies: cookies, url: url, now: Date())
    }

    static func makeEphemeralSessionContext(
        seededWith records: [ImportedCookieRecord]
    ) async -> (readPage: QuotaPageReader, sessionStamp: @MainActor (AgentID) async -> Int?) {
        let store = WKWebsiteDataStore.nonPersistent()
        for record in records {
            if let cookie = record.toHTTPCookie() {
                await store.httpCookieStore.setCookie(cookie)
            }
        }
        let reader: QuotaPageReader = { url, script, suffixes in
            await WebUsageFetcher.shared.evaluatePageOutcome(
                url: url,
                script: script,
                requireExistingCookiesFor: suffixes,
                dataStore: store
            )
        }
        let stampReader: @MainActor (AgentID) async -> Int? = { id in
            await WebUsageFetcher.sessionStamp(for: id, in: store)
        }
        return (reader, stampReader)
    }

    nonisolated static func sessionStamp(cookies: [HTTPCookie], url: URL, now: Date = Date()) -> Int? {
        guard let host = url.host?.lowercased() else { return nil }
        let requestPath = url.path.isEmpty ? "/" : url.path
        let relevant = cookies.filter {
            let path = $0.path
            guard requestPath == path || (requestPath.hasPrefix(path) && (path.hasSuffix("/") || requestPath.dropFirst(path.count).first == "/")),
                  $0.expiresDate.map({ $0 > now }) ?? true else { return false }
            let domain = $0.domain.lowercased()
            return domain == host || (domain.hasPrefix(".") && (host == domain.dropFirst() || host.hasSuffix(domain)))
        }.sorted { ($0.domain, $0.path, $0.name) < ($1.domain, $1.path, $1.name) }
        // Analytics, consent and anti-bot cookies can survive sign-out. Without a
        // recognizable session cookie a fresh reading is usable, but cannot protect stale data.
        let sessionCookies = relevant.filter {
            let name = $0.name.lowercased()
            guard !name.contains("csrf"), !name.contains("xsrf") else { return false }
            return name.contains("session") || name.contains("auth") || name.contains("token")
                || ["sid", "ssid", "hsid", "sapisid", "apisid", "sso", "sso-rw", "skey", "p_skey", "jwt", "__secure-1psid", "__secure-3psid"].contains(name)
        }
        guard !sessionCookies.isEmpty else { return nil }
        var hash = Hasher()
        for cookie in sessionCookies {
            hash.combine(cookie.domain)
            hash.combine(cookie.path)
            hash.combine(cookie.name)
            hash.combine(cookie.value)
        }
        return hash.finalize()
    }

    public func invalidateCookieCache() {
        cookieGeneration &+= 1
        cachedCookieDomains = nil
        lastCookieFetch = .distantPast
    }

    public func hasCookies(matchingDomainSuffixes suffixes: [String], in dataStore: WKWebsiteDataStore = .default()) async -> Bool {
        guard !suffixes.isEmpty else { return false }
        let now = Date()
        let domains: [String]
        if dataStore === WKWebsiteDataStore.default(),
           let cached = cachedCookieDomains,
           now.timeIntervalSince(lastCookieFetch) < 30.0 {
            domains = cached
        } else {
            let generation = cookieGeneration
            let cookies = await dataStore.httpCookieStore.allCookies()
            domains = Array(Set(cookies.map {
                $0.domain.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
            }))
            if dataStore === WKWebsiteDataStore.default(), cookieGeneration == generation {
                cachedCookieDomains = domains
                lastCookieFetch = Date()
            }
        }

        let cleanSuffixes = suffixes.map {
            $0.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
        }
        return domains.contains { dom in
            cleanSuffixes.contains { suf in
                dom == suf || dom.hasSuffix("." + suf)
            }
        }
    }

    private func ensureLightweightRules() async -> WKContentRuleList? {
        if let cachedBlockRules { return cachedBlockRules }
        guard !didCompileRules else { return nil }
        didCompileRules = true
        let rulesJSON = """
        [{"trigger":{"url-filter":".*","resource-type":["image","media","font"]},"action":{"type":"block"}}]
        """
        if let list = try? await WKContentRuleListStore.default().compileContentRuleList(
            forIdentifier: "AgentGaugeScraperSlim",
            encodedContentRuleList: rulesJSON
        ) {
            cachedBlockRules = list
            return list
        }
        return nil
    }

    /// Strict FIFO single-consumer acquisition with zero ownership-handoff window:
    /// When a slot is handed to the next waiter, `isEvaluating` stays `true` seamlessly so no third caller can barge in.
    private func acquireEvaluationSlot() async {
        if !isEvaluating {
            isEvaluating = true
            return
        }
        await withCheckedContinuation { cont in
            waiters.append(cont)
        }
    }

    private func releaseEvaluationSlot() {
        if !waiters.isEmpty {
            // Transfer ownership directly while keeping `isEvaluating == true`!
            let next = waiters.removeFirst()
            next.resume()
        } else {
            isEvaluating = false
        }
    }

    public func evaluatePageOutcome(
        url: URL,
        script: String,
        requireExistingCookiesFor suffixes: [String]? = nil,
        dataStore: WKWebsiteDataStore = .default()
    ) async -> WebFetchOutcome {
        if let suffixes, !(await hasCookies(matchingDomainSuffixes: suffixes, in: dataStore)) {
            return .missingCookies
        }

        await acquireEvaluationSlot()
        defer { releaseEvaluationSlot() }

        guard !Task.isCancelled else { return .transientFailure }
        let ruleList = await ensureLightweightRules()
        guard !Task.isCancelled else { return .transientFailure }
        activeRequestID &+= 1
        let reqID = activeRequestID

        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                self.pendingContinuation = continuation
                self.pendingScript = script

                let config = WKWebViewConfiguration()
                config.websiteDataStore = dataStore
                config.suppressesIncrementalRendering = true
                if let ruleList {
                    config.userContentController.add(ruleList)
                }

                let wv = WKWebView(frame: NSRect(x: -10000, y: -10000, width: 640, height: 480), configuration: config)
                wv.customUserAgent = Self.quotaUserAgent
                wv.navigationDelegate = self
                self.hiddenWebView = wv

                self.timeoutTask?.cancel()
                self.timeoutTask = Task { @MainActor [weak self] in
                    do {
                        try await Task.sleep(nanoseconds: 18_000_000_000)
                    } catch {
                        // Cancelled cleanly — never finish a newer or already-settled request!
                        return
                    }
                    guard !Task.isCancelled else { return }
                    self?.finishPending(requestID: reqID, result: .transientFailure)
                }

                // Keep JS/CSS bundles cached so SPA pages hydrate in <1s without main-thread stalls!
                wv.load(URLRequest(url: url, cachePolicy: .useProtocolCachePolicy, timeoutInterval: 15))
            }
        } onCancel: {
            Task { @MainActor in self.finishPending(requestID: reqID, result: .transientFailure) }
        }
    }

    public func evaluatePage(url: URL, script: String, requireExistingCookiesFor suffixes: [String]? = nil) async -> Data? {
        if case let .payload(data) = await evaluatePageOutcome(url: url, script: script, requireExistingCookiesFor: suffixes) {
            return data
        }
        return nil
    }

    public func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        guard webView === hiddenWebView else { return }
        // Start polling right after DOM commit so slow 3rd-party analytics subresources NEVER cause timeouts!
        startDOMPolling(for: webView, requestID: activeRequestID, initialDelayNs: 1_200_000_000)
    }

    public func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard webView === hiddenWebView else { return }
        startDOMPolling(for: webView, requestID: activeRequestID, initialDelayNs: 450_000_000)
    }

    private func startDOMPolling(for webView: WKWebView, requestID reqID: UInt64, initialDelayNs: UInt64) {
        guard reqID == activeRequestID, let script = pendingScript else { return }
        pollTask?.cancel()
        pollTask = Task { @MainActor [weak self] in
            let delays: [UInt64] = [initialDelayNs, 1_000_000_000, 1_300_000_000, 1_600_000_000, 2_000_000_000, 2_400_000_000]
            var lastData: Data? = nil
            for (idx, delay) in delays.enumerated() {
                do {
                    try await Task.sleep(nanoseconds: delay)
                } catch {
                    return
                }
                guard !Task.isCancelled,
                      let self,
                      self.activeRequestID == reqID,
                      self.hiddenWebView === webView else {
                    return
                }
                do {
                    let cleanExpr = script
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                        .trimmingCharacters(in: CharacterSet(charactersIn: ";"))
                    let wrapped = "return await (\(cleanExpr));"
                    let raw: Any? = try await webView.callAsyncJavaScript(wrapped, arguments: [:], in: nil, contentWorld: .page)

                    // Re-verify identity & cancellation AFTER suspension so a late JS callback NEVER corrupts a newer request!
                    guard !Task.isCancelled,
                          self.activeRequestID == reqID,
                          self.hiddenWebView === webView else {
                        return
                    }

                    var data: Data? = nil
                    if let str = raw as? String {
                        data = str.data(using: .utf8)
                    } else if let dict = raw as? [String: Any] {
                        data = try? JSONSerialization.data(withJSONObject: dict)
                    }
                    if let data {
                        lastData = data
                        if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                            if (obj["loggedIn"] as? Bool) == true {
                                self.finishPending(requestID: reqID, result: .payload(data))
                                return
                            }
                            if (obj["isLoginRedirect"] as? Bool) == true {
                                self.finishPending(requestID: reqID, result: .payload(data))
                                return
                            }
                        }
                    }
                } catch {
                    guard !Task.isCancelled,
                          self.activeRequestID == reqID,
                          self.hiddenWebView === webView else {
                        return
                    }
                    // Page still loading JS context; retry on next poll tick
                }
                if idx == delays.count - 1 {
                    guard !Task.isCancelled,
                          self.activeRequestID == reqID,
                          self.hiddenWebView === webView else {
                        return
                    }
                    if let lastData {
                        self.finishPending(requestID: reqID, result: .payload(lastData))
                    } else {
                        self.finishPending(requestID: reqID, result: .transientFailure)
                    }
                }
            }
        }
    }

    nonisolated public static func isBenignRedirectInterruption(_ error: Error) -> Bool {
        let nsError = error as NSError
        if nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled {
            return true
        }
        // WebKitErrorDomain 102 = Frame load interrupted (normal during HTTP/OAuth/SPA client redirects)
        if nsError.domain == "WebKitErrorDomain" && nsError.code == 102 {
            return true
        }
        return false
    }

    public func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        guard webView === hiddenWebView else { return }
        if Self.isBenignRedirectInterruption(error) { return }
        finishPending(requestID: activeRequestID, result: .transientFailure)
    }

    public func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        guard webView === hiddenWebView else { return }
        if Self.isBenignRedirectInterruption(error) { return }
        finishPending(requestID: activeRequestID, result: .transientFailure)
    }

    private func finishPending(requestID: UInt64, result: WebFetchOutcome) {
        guard requestID == activeRequestID, let cont = pendingContinuation else {
            return
        }
        pendingContinuation = nil
        pollTask?.cancel()
        pollTask = nil
        timeoutTask?.cancel()
        timeoutTask = nil
        hiddenWebView?.navigationDelegate = nil
        hiddenWebView?.stopLoading()
        hiddenWebView?.loadHTMLString("", baseURL: nil)
        hiddenWebView = nil
        pendingScript = nil
        cont.resume(returning: result)
    }
}
