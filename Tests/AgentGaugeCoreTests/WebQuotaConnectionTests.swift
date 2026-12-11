import AppKit
import WebKit
import XCTest
@testable import AgentGaugeCore

@MainActor
private final class FixturePage: NSObject, WKNavigationDelegate {
    let web: WKWebView
    var loaded = false
    init(html: String, url: URL) {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        web = WKWebView(frame: NSRect(x: 0, y: 0, width: 640, height: 400), configuration: config)
        super.init()
        web.navigationDelegate = self
        web.loadHTMLString(html, baseURL: url)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { loaded = true }

    func read(_ script: String) async throws -> WebFetchOutcome {
        let limit = ContinuousClock.now + .seconds(5)
        while !loaded && ContinuousClock.now < limit { try await Task.sleep(for: .milliseconds(10)) }
        guard loaded else { throw URLError(.timedOut) }
        let result = try await web.callAsyncJavaScript("return await " + script, arguments: [:], in: nil, contentWorld: .page)
        return .payload(Data(try XCTUnwrap(result as? String).utf8))
    }
}

@MainActor
final class WebQuotaConnectionTests: XCTestCase {
    private func reader(html: String, finalURL: URL, expected: AgentID) -> QuotaPageReader {
        { url, script, domains in
            XCTAssertEqual(url, expected.webLoginURL)
            XCTAssertEqual(domains, expected.cookieDomainSuffixes)
            do { return try await FixturePage(html: html, url: finalURL).read(script) }
            catch { XCTFail("Offline WebKit fixture: \(error)"); return .transientFailure }
        }
    }

    func testFirstGrokSessionReadsQuotaAndRejectsUnrelatedPercentages() async throws {
        let url = try XCTUnwrap(AgentID.grok.webLoginURL)
        let quota = "<section><h2>Usage limits</h2><p>21% remaining</p></section>"
        let fixtures: [(URL, String, Double?)] = [
            (url, "<div>90% remaining</div>" + quota, 21),
            (url, "<div>90% remaining</div>", nil),
            (try XCTUnwrap(URL(string: "https://grok.com/share/example")), quota, nil),
            (try XCTUnwrap(URL(string: "https://example.invalid/")), quota, nil)
        ]
        defer { GenericWebUsageProvider.invalidateCache(for: .grok) }
        for (finalURL, html, expected) in fixtures {
            GenericWebUsageProvider.invalidateCache(for: .grok)
            let grok = GrokDesktopProvider(readPage: reader(html: html, finalURL: finalURL, expected: .grok))
            let snapshot = await grok.fetchSnapshot()
            XCTAssertEqual(snapshot.remainingPercent, expected)
            XCTAssertFalse(snapshot.requiresWebLogin, "An unrecognized page alone does not prove logout")
        }
    }

    func testGeminiConsumerCheckReadsLimitingWindowWithoutDeveloperAccount() async throws {
        let url = try XCTUnwrap(AgentID.gemini.webLoginURL)
        let html = "<p>Current usage</p><p>25% used</p><p>Weekly limit</p><p>100% used</p>"
        defer { GeminiProvider.invalidateCache() }
        let snapshot = await GeminiProvider().fetchConsumerQuota(isWorking: false,
            readPage: reader(html: html, finalURL: url, expected: .gemini))
        XCTAssertEqual(snapshot.remainingPercent, 0)
        XCTAssertEqual(snapshot.windows.count, 2)
        XCTAssertEqual(snapshot.sourceDescription, "Gemini 用量限额")
        let foreign = await GeminiProvider().fetchConsumerQuota(isWorking: false,
            readPage: reader(html: html, finalURL: try XCTUnwrap(URL(string: "https://example.invalid/")), expected: .gemini))
        XCTAssertNil(foreign.remainingPercent)
        XCTAssertFalse(foreign.requiresWebLogin)
    }

    func testLoginRequiredIsDistinctFromTimeoutAndMissingUsage() async {
        let cases: [(WebFetchOutcome, Bool)] = [
            (.missingCookies, true), (.transientFailure, false),
            (.payload(Data(#"{"isLoginRedirect":true}"#.utf8)), true),
            (.payload(Data(#"{"loggedIn":false,"isLoginRedirect":false}"#.utf8)), false)
        ]
        for (outcome, needsLogin) in cases {
            let snapshot = await GeminiProvider().fetchConsumerQuota(isWorking: false) { _, _, _ in outcome }
            XCTAssertNil(snapshot.remainingPercent)
            XCTAssertEqual(snapshot.requiresWebLogin, needsLogin)
            XCTAssertFalse(snapshot.errorMessage?.isEmpty ?? true)
        }
    }

    func testAccountCheckCannotReuseUnidentifiedPreviousAccount() {
        let previous = QuotaSnapshot(agentID: .workbuddy, remainingPercent: 73, sourceDescription: "fixture")
        let timeout = QuotaSnapshot(agentID: .workbuddy, remainingPercent: nil, sourceDescription: "fixture",
                                    errorMessage: "网络超时")
        XCTAssertTrue(AgentGaugeStore.shouldPreservePreviousQuota(previous: previous, fresh: timeout))
        XCTAssertFalse(AgentGaugeStore.shouldPreservePreviousQuota(previous: previous, fresh: timeout, checkingLogin: true))
    }

    private func isolatedStore() -> AgentGaugeStore {
        let name = "AgentGaugeTests-" + UUID().uuidString
        let defaults = UserDefaults(suiteName: name)!
        addTeardownBlock { UserDefaults.standard.removePersistentDomain(forName: name) }
        return AgentGaugeStore(defaults: defaults)
    }

    private func cursorWeb(_ store: AgentGaugeStore, stamp: Int?, outcome: WebFetchOutcome,
                           checking: Bool = true) async -> QuotaSnapshot? {
        let provider = FixtureProvider {
            XCTFail("Web checks cannot read desktop credentials")
            return QuotaSnapshot(agentID: .cursor, remainingPercent: 36, sourceDescription: "local A")
        }
        return await store.refreshProvider(provider, forceWebProbe: true, checkingLogin: checking,
            readPage: { _, _, _ in outcome }, sessionStamp: { _ in stamp })
    }

    func testWebCheckAndLaterRefreshStayOnSelectedAccount() async {
        let store = isolatedStore()
        let quota = WebFetchOutcome.payload(Data(#"{"loggedIn":true,"windows":[{"label":"Web","remaining":21}],"email":"b@example.invalid"}"#.utf8))
        let first = await cursorWeb(store, stamp: 1, outcome: quota)
        XCTAssertEqual(first?.accountEmail, "b@example.invalid")
        XCTAssertEqual(first?.remainingPercent, 21)
        let same = await cursorWeb(store, stamp: 1, outcome: .transientFailure)
        XCTAssertNil(same?.remainingPercent)
        XCTAssertEqual(store.snapshots[.cursor]?.remainingPercent, 21)
        let changed = await cursorWeb(store, stamp: 2, outcome: .transientFailure, checking: false)
        XCTAssertNil(changed?.remainingPercent)
        XCTAssertNil(store.snapshots[.cursor]?.remainingPercent)
        let logout = await cursorWeb(store, stamp: nil, outcome: .missingCookies, checking: false)
        XCTAssertEqual(logout?.requiresWebLogin, true)
    }

    func testLoginCheckWinsOverPollingAndCancelledCheckCannotWrite() async {
        let store = isolatedStore()
        let started = AsyncStream.makeStream(of: Void.self)
        let release = AsyncStream.makeStream(of: Void.self)
        let provider = FixtureProvider { XCTFail("Unexpected local check"); return nil }
        let check = Task {
            await store.refreshProvider(provider, forceWebProbe: true, checkingLogin: true, readPage: { _,_,_ in
                started.continuation.finish()
                for await _ in release.stream {}
                return .missingCookies
            }, sessionStamp: { _ in 1 })
        }
        for await _ in started.stream {}
        let skipped = await store.refreshProvider(provider, forceWebProbe: false)
        XCTAssertNil(skipped)
        store.cancelLoginCheck(for: .cursor)
        let fresh = await cursorWeb(store, stamp: 2, outcome: .payload(Data(#"{"loggedIn":true,"windows":[{"label":"B","remaining":42}]}"#.utf8)))
        XCTAssertEqual(fresh?.remainingPercent, 42)
        release.continuation.finish()
        let obsolete = await check.value
        XCTAssertNil(obsolete)
        XCTAssertEqual(store.snapshots[.cursor]?.remainingPercent, 42)
    }

    func testGeminiExpiryStopsPassiveReadsButExplicitRetryReadsAgain() async {
        let store = isolatedStore()
        let provider = GeminiProvider(fetchNativeAppQuota: { nil })
        let ok = WebFetchOutcome.payload(Data(#"{"loggedIn":true,"windows":[{"label":"Consumer","remaining":50}]}"#.utf8))
        _ = await store.refreshProvider(provider, forceWebProbe: true, checkingLogin: true,
            readPage: { _,_,_ in ok }, sessionStamp: { _ in 2 })
        let expired = await store.refreshProvider(provider, forceWebProbe: false,
            readPage: { _,_,_ in .missingCookies }, sessionStamp: { _ in nil })
        XCTAssertEqual(expired?.requiresWebLogin, true)
        _ = await store.refreshProvider(provider, forceWebProbe: false, readPage: { _,_,_ in
            XCTFail("Expired web connection polled the shared Google session"); return ok
        })
        let retry = await store.refreshProvider(provider, forceWebProbe: true, readPage: { _,_,_ in ok }, sessionStamp: { _ in 3 })
        XCTAssertEqual(retry?.remainingPercent, 50)
    }

    func testGeminiNativeUsageReadsBothWindowsAndKeepsTheLimitingOne() throws {
        let snapshot = try XCTUnwrap(GeminiNativeQuotaReader.snapshot(from: [
            "方案的用量限额。 更新时间：刚刚 当前用量",
            "已使用 0%",
            "已使用 0%, Details: 0%",
            "重置时间：06:34 每周限额 重置时间：12月 17日 02:34 已使用 84% 使用 AI 点数 剩余点数：0"
        ]))
        XCTAssertEqual(snapshot.remainingPercent, 16)
        XCTAssertEqual(snapshot.windows.map(\.remainingPercent), [16, 100])
        XCTAssertEqual(snapshot.windows.map(\.resetText), ["12月 17日 02:34", "06:34"])
        XCTAssertEqual(snapshot.sourceDescription, "Gemini 客户端用量限额")
        XCTAssertNil(GeminiNativeQuotaReader.snapshot(from: ["Current usage", "80% used", "Weekly limit"]))
        let exhausted = GeminiNativeQuotaReader.snapshot(from: ["Current usage", "5% used", "Weekly limit", "100% used"])
        XCTAssertEqual(exhausted?.remainingPercent, 0)
    }

    func testGeminiManualRefreshUsesNativeUsageAndExplicitWebConnectionPreservesItsSource() async {
        let store = isolatedStore()
        let native = QuotaSnapshot(agentID: .gemini, remainingPercent: 77, sourceDescription: "Gemini 客户端用量限额")
        let provider = GeminiProvider(fetchNativeAppQuota: { GeminiNativeQuotaRead(pid: 10, snapshot: native) })
        let local = await store.refreshProvider(provider, forceWebProbe: true, readPage: { _, _, _ in
            XCTFail("A readable native usage panel should satisfy refresh")
            return .missingCookies
        })
        XCTAssertEqual(local?.remainingPercent, 77)
        XCTAssertEqual(store.snapshots[.gemini]?.sourceDescription, native.sourceDescription)

        let web: QuotaPageReader = { _, _, _ in
            .payload(Data(#"{"loggedIn":true,"windows":[{"label":"Consumer","remaining":34}]}"#.utf8))
        }
        let login = await store.refreshProvider(provider, forceWebProbe: true, checkingLogin: true,
                                                readPage: web, sessionStamp: { _ in 1 })
        XCTAssertEqual(login?.remainingPercent, 34)
        let refreshed = await store.refreshProvider(provider, forceWebProbe: true, readPage: web, sessionStamp: { _ in 1 })
        XCTAssertEqual(refreshed?.remainingPercent, 34)
        XCTAssertEqual(store.snapshots[.gemini]?.sourceDescription, "Gemini 用量限额")
    }

    func testGeminiKeepsLastNativeReadingThroughAnUnobservedPanel() async {
        let store = isolatedStore()
        let native = QuotaSnapshot(agentID: .gemini, remainingPercent: 77, sourceDescription: GeminiNativeQuotaReader.sourceName)
        let readable = GeminiProvider(fetchNativeAppQuota: { GeminiNativeQuotaRead(pid: 10, snapshot: native) })
        let hidden = GeminiProvider(fetchNativeAppQuota: { GeminiNativeQuotaRead(pid: 10, snapshot: nil) })
        let restarted = GeminiProvider(fetchNativeAppQuota: { GeminiNativeQuotaRead(pid: 11, snapshot: nil) })
        let unexpectedWeb: QuotaPageReader = { _, _, _ in
            XCTFail("A missing native panel should not silently switch to the web")
            return .missingCookies
        }

        _ = await store.refreshProvider(readable, forceWebProbe: true, readPage: unexpectedWeb)
        let retained = await store.refreshProvider(hidden, forceWebProbe: true, readPage: unexpectedWeb)
        XCTAssertEqual(retained?.remainingPercent, 77)
        XCTAssertEqual(retained?.updatedAt, native.updatedAt)
        XCTAssertTrue(retained?.sourceDescription.contains("上次读取") == true)

        let waiting = await store.refreshProvider(restarted, forceWebProbe: false, readPage: unexpectedWeb)
        XCTAssertNil(store.snapshots[.gemini]?.remainingPercent)
        XCTAssertFalse(waiting?.requiresWebLogin ?? true)
        XCTAssertTrue(waiting?.errorMessage?.contains("用量限额") == true)
    }

    func testGeminiNativeReadingExpiresWithoutRefreshingItsTimestamp() {
        let now = Date()
        let native = QuotaSnapshot(agentID: .gemini, remainingPercent: 58,
                                   sourceDescription: GeminiNativeQuotaReader.sourceName, updatedAt: now)
        let hidden = GeminiNativeQuotaRead(pid: 10, snapshot: nil)
        var state = GeminiNativeQuotaState.undiscovered
        XCTAssertNil(state.present(hidden, now: now))
        _ = state.present(GeminiNativeQuotaRead(pid: 10, snapshot: native), now: now)
        XCTAssertEqual(state.present(hidden, now: now.addingTimeInterval(299))?.snapshot.updatedAt, now)
        let expired = state.present(hidden, now: now.addingTimeInterval(300))
        XCTAssertNil(expired?.snapshot.remainingPercent)
        XCTAssertFalse(expired?.isFresh ?? true)
    }

    func testGrokLandingPagePromptsLoginAndAnonymousPollsStop() async throws {
        let store = isolatedStore()
        let grok = GrokDesktopProvider()
        let url = try XCTUnwrap(AgentID.grok.webLoginURL)
        XCTAssertEqual(url.query, "_s=usage")
        let first = await store.refreshProvider(grok, forceWebProbe: false, readPage:
            reader(html: "<button>Sign in</button><p>90% remaining</p>", finalURL: url, expected: .grok),
            sessionStamp: { _ in nil })
        XCTAssertEqual(first?.requiresWebLogin, true)
        XCTAssertNil(first?.remainingPercent)
        _ = await store.refreshProvider(grok, forceWebProbe: false, readPage: { _,_,_ in
            XCTFail("Anonymous landing page was probed again"); return .missingCookies
        })
    }

    func testCommandPasteUsesFocusedEditorAndRespectsModifiers() throws {
        _ = NSApplication.shared
        let window = WebQuotaLoginWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 150),
                                         styleMask: .titled, backing: .buffered, defer: false)
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        pasteboard.setString("quota-fixture", forType: .string)
        let field = FixtureEditor(frame: window.contentLayoutRect)
        field.fixtureBoard = pasteboard
        window.contentView = field
        window.editingView = field
        XCTAssertTrue(window.makeFirstResponder(field))
        func key(_ modifiers: NSEvent.ModifierFlags) throws -> NSEvent {
            try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers,
                timestamp: 0, windowNumber: window.windowNumber, context: nil,
                characters: "v", charactersIgnoringModifiers: "v", isARepeat: false, keyCode: 9))
        }
        XCTAssertTrue(window.performKeyEquivalent(with: try key(.command)))
        XCTAssertEqual(field.string, "quota-fixture")
        _ = window.performKeyEquivalent(with: try key([.command, .option]))
        XCTAssertEqual(field.string, "quota-fixture")
    }

    func testDismissingIdleLoginWindowDoesNotProbe() async throws {
        _ = NSApplication.shared
        var checks = 0
        let controller = WebQuotaLoginController(agentID: .cursor, url: try XCTUnwrap(URL(string: "about:blank"))) {
            checks += 1
            return nil
        } onClose: {}
        controller.close()
        await Task.yield()
        XCTAssertEqual(checks, 0)
    }

    func testWindowRetriesAndShowsFreshSourceBeforeClosingOnce() async throws {
        _ = NSApplication.shared
        var checks = 0
        var dismissals = 0
        let controller = WebQuotaLoginController(agentID: .gemini, url: try XCTUnwrap(URL(string: "about:blank"))) {
            checks += 1
            return QuotaSnapshot(agentID: .gemini, remainingPercent: checks == 1 ? nil : 0,
                                 sourceDescription: "Gemini 用量限额", errorMessage: checks == 1 ? "页面超时" : nil)
        } onClose: { dismissals += 1 }
        let window = try XCTUnwrap(controller.window as? WebQuotaLoginWindow)
        let toolbar = try XCTUnwrap(window.contentView?.subviews.compactMap { $0 as? NSStackView }.first)
        let button = try XCTUnwrap(toolbar.views.compactMap { $0 as? NSButton }.first)
        let status = try XCTUnwrap(toolbar.views.compactMap { $0 as? NSTextField }.first)
        XCTAssertTrue(window.initialFirstResponder is WKWebView)
        button.performClick(nil)
        button.performClick(nil)
        try await waitUntil { status.stringValue == "页面超时" }
        XCTAssertEqual(checks, 1)
        XCTAssertEqual(status.stringValue, "页面超时")
        button.performClick(nil)
        try await waitUntil { button.title == "完成" }
        XCTAssertEqual(checks, 2)
        XCTAssertTrue(status.stringValue.contains("0%"))
        XCTAssertTrue(status.stringValue.contains("Gemini 用量限额"))
        XCTAssertEqual(button.title, "完成")
        button.performClick(nil)
        try await waitUntil { dismissals == 1 }
        XCTAssertEqual(dismissals, 1)
        XCTAssertEqual(checks, 2)
    }
    func testReopeningFinishedWindowStartsANewSessionAndCancelsInFlightWorkOnClose() async throws {
        _ = NSApplication.shared
        let url = try XCTUnwrap(URL(string: "about:blank"))
        let fetcher = WebUsageFetcher.shared
        let first = fetcher.presentLoginWindow(for: .cursor, url: url, check: {
            QuotaSnapshot(agentID: .cursor, remainingPercent: 5, sourceDescription: "fixture")
        })
        func button(_ controller: WebQuotaLoginController) throws -> NSButton {
            let bar = try XCTUnwrap(controller.window?.contentView?.subviews.compactMap { $0 as? NSStackView }.first)
            return try XCTUnwrap(bar.views.compactMap { $0 as? NSButton }.first)
        }
        try button(first).performClick(nil)
        try await waitUntil { first.finished }
        var started = false
        var cancelled = false
        let next = fetcher.presentLoginWindow(for: .cursor, url: url, check: {
            started = true
            do { try await Task.sleep(for: .seconds(5)) } catch { cancelled = Task.isCancelled }
            return nil
        })
        defer { next.close() }
        XCTAssertFalse(first === next)
        XCTAssertEqual((next.window as? WebQuotaLoginWindow)?.editingView?.isHidden, false)
        try button(next).performClick(nil)
        try await waitUntil { started }
        next.close()
        try await waitUntil { cancelled }
    }

    func testOnlyProductSessionCookiesIdentifyAnExistingReading() throws {
        let url = try XCTUnwrap(AgentID.cursor.webLoginURL)
        func stamp(_ name: String, _ value: String, domain: String = ".cursor.com") throws -> Int? {
            let cookie = try XCTUnwrap(HTTPCookie(properties: [.domain: domain, .path: "/", .name: name, .value: value]))
            return WebUsageFetcher.sessionStamp(cookies: [cookie], url: url)
        }
        let root = try XCTUnwrap(URL(string: "https://app.kiro.dev"))
        let rootCookie = try XCTUnwrap(HTTPCookie(properties: [.domain: "app.kiro.dev", .path: "/", .name: "session", .value: "A"]))
        XCTAssertNotNil(WebUsageFetcher.sessionStamp(cookies: [rootCookie], url: root))
        let otherPath = try XCTUnwrap(HTTPCookie(properties: [.domain: url.host!, .path: "/admin", .name: "session", .value: "A"]))
        XCTAssertNil(WebUsageFetcher.sessionStamp(cookies: [otherPath], url: url))
        XCTAssertNil(try stamp("_ga", "anonymous"))
        XCTAssertNil(try stamp("XSRF-TOKEN", "nonce"))
        XCTAssertNil(try stamp("csrf_session_token", "nonce"))
        XCTAssertNil(try stamp("session", "A", domain: ".other.invalid"))
        XCTAssertNotEqual(try XCTUnwrap(stamp("session", "A")), try XCTUnwrap(stamp("session", "B")))
    }

    func testFailedCandidateWebSourceLeavesNativeSnapshotIntact() async {
        let store = isolatedStore()
        let local = FixtureProvider {
            QuotaSnapshot(agentID: .cursor, remainingPercent: 36, accountEmail: "a@example.invalid",
                          sourceDescription: "native A")
        }
        _ = await store.refreshProvider(local, forceWebProbe: false)
        let native = store.snapshots[.cursor]
        for failure in [WebFetchOutcome.missingCookies, .transientFailure] {
            let result = await cursorWeb(store, stamp: nil, outcome: failure)
            XCTAssertNil(result?.remainingPercent)
            XCTAssertNotNil(result?.errorMessage)
            XCTAssertEqual(store.snapshots[.cursor]?.remainingPercent, 36)
            XCTAssertEqual(store.snapshots[.cursor]?.sourceDescription, "native A")
            XCTAssertEqual(store.snapshots[.cursor]?.updatedAt, native?.updatedAt)
        }
    }

    func testCookieIssuedDuringCheckVerifiesTheCurrentAccountWithOneReread() async {
        let store = isolatedStore()
        var stamps: [Int?] = [nil, 9, 9]
        let provider = FixtureProvider { XCTFail("Unexpected local check"); return nil }
        let pages = CursorQuotaPages([("a@example.invalid", 70), ("b@example.invalid", 35)])
        let result = await store.refreshProvider(provider, forceWebProbe: true, checkingLogin: true,
            readPage: { _,_,_ in await pages.next() }, sessionStamp: { _ in stamps.removeFirst() })
        XCTAssertTrue(stamps.isEmpty)
        XCTAssertEqual(result?.accountEmail, "b@example.invalid")
        XCTAssertEqual(store.snapshots[.cursor]?.remainingPercent, 35)
    }

    func testRollingCookiesReturnFreshAccountReadingWithoutCachingIt() async {
        let store = isolatedStore()
        var stamp = 0
        let provider = FixtureProvider { XCTFail("Unexpected local check"); return nil }
        let pages = CursorQuotaPages([("b@example.invalid", 40), ("b@example.invalid", 38)])
        let result = await store.refreshProvider(provider, forceWebProbe: true, checkingLogin: true,
            readPage: { _,_,_ in await pages.next() }, sessionStamp: { _ in stamp += 1; return stamp })
        XCTAssertEqual(result?.remainingPercent, 38)
        _ = await store.refreshProvider(provider, forceWebProbe: false,
            readPage: { _,_,_ in .transientFailure }, sessionStamp: { _ in stamp })
        XCTAssertNil(store.snapshots[.cursor]?.remainingPercent)
    }

    func testChangedSessionDuringReadCannotVerifyQuota() async {
        let store = isolatedStore()
        var generation = 0
        let provider = FixtureProvider { XCTFail("Unexpected local check"); return nil }
        let result = await store.refreshProvider(provider, forceWebProbe: true, checkingLogin: true,
            readPage: { _,_,_ in .payload(Data(#"{"loggedIn":true,"windows":[{"label":"A","remaining":91}]}"#.utf8)) },
            sessionStamp: { _ in generation += 1; return generation })
        XCTAssertNil(result?.remainingPercent)
        XCTAssertNil(store.snapshots[.cursor]?.remainingPercent)
    }

    func testRealWebKitEditorAndPopupShareTheParentLifecycle() async throws {
        _ = NSApplication.shared
        var closed = 0
        let controller = WebQuotaLoginController(agentID: .cursor, url: try XCTUnwrap(URL(string: "about:blank")),
                                                check: nil, onClose: { closed += 1 })
        let window = try XCTUnwrap(controller.window as? WebQuotaLoginWindow)
        let web = try XCTUnwrap(window.editingView as? WKWebView)
        web.configuration.preferences.javaScriptCanOpenWindowsAutomatically = true
        window.orderFront(nil)
        defer { controller.close() }
        let ready = NavigationFinished()
        web.navigationDelegate = ready
        ready.navigation = web.loadHTMLString("<input id='entry' type='password' value='fixture'>", baseURL: nil)
        try await waitUntil { ready.finished }
        web.navigationDelegate = controller

        _ = try await pageJS(web, "entry.focus(); entry.setSelectionRange(2,2); return true")
        XCTAssertTrue(window.makeFirstResponder(web))
        let select = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
            timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: "a",
            charactersIgnoringModifiers: "a", isARepeat: false, keyCode: 0))
        XCTAssertTrue(window.performKeyEquivalent(with: select))

        let selection = try await pageJS(web, "return entry.selectionEnd - entry.selectionStart") as? Int
        XCTAssertEqual(selection, 7)
        // Exercise actual WebKit paste dispatch without reading or replacing the owner's clipboard.

        _ = try await pageJS(web, "window.didPaste=false; entry.onpaste=e=>{e.preventDefault();window.didPaste=true}; return true")
        let paste = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
            timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: "v",
            charactersIgnoringModifiers: "v", isARepeat: false, keyCode: 9))
        XCTAssertTrue(window.performKeyEquivalent(with: paste))

        let pasted = try await pageJS(web, "return window.didPaste") as? Bool
        XCTAssertEqual(pasted, true)

        let opened = try await pageJS(web, "window.child = window.open('about:blank'); return !!window.child") as? Bool
        XCTAssertEqual(opened, true)
        try await waitUntil { window.childWindows?.count == 1 }
        let child = try XCTUnwrap(window.childWindows?.first?.contentView as? WKWebView)

        let opener = try await pageJS(child, "return window.opener !== null") as? Bool
        XCTAssertEqual(opener, true)

        _ = try await pageJS(web, "window.child.close(); return true")
        try await waitUntil { window.childWindows?.isEmpty != false }
        XCTAssertEqual(closed, 0)
    }

    private func pageJS(_ web: WKWebView, _ script: String) async throws -> Any? {
        try await web.callAsyncJavaScript(script, arguments: [:], in: nil, contentWorld: .page)
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        let limit = ContinuousClock.now + .seconds(2)
        while !condition() && ContinuousClock.now < limit { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertTrue(condition())
    }

}

@MainActor
private final class FixtureEditor: NSTextView {
    var fixtureBoard: NSPasteboard?
    override func paste(_ sender: Any?) {
        if let fixtureBoard, let value = fixtureBoard.string(forType: .string) { insertText(value, replacementRange: selectedRange()) }
    }
}

private actor CursorQuotaPages {
    private var readings: [(String, Int)]
    init(_ readings: [(String, Int)]) { self.readings = readings }

    func next() -> WebFetchOutcome {
        guard !readings.isEmpty else { XCTFail("Unexpected extra page read"); return .transientFailure }
        let (email, remaining) = readings.removeFirst()
        let payload: [String: Any] = ["loggedIn": true, "email": email,
                                      "windows": [["label": "Web", "remaining": remaining]]]
        return .payload(try! JSONSerialization.data(withJSONObject: payload))
    }
}

private struct FixtureProvider: LocalQuotaSource {
    let agentID = AgentID.cursor
    let fetch: @Sendable () async -> QuotaSnapshot?
    func fetchLocalQuota() async -> QuotaSnapshot? { await fetch() }
}

@MainActor
private final class NavigationFinished: NSObject, WKNavigationDelegate {
    var navigation: WKNavigation?
    var finished = false
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        if self.navigation === navigation { finished = true }
    }
}
