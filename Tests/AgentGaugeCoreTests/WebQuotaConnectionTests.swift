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

    func testPeriodicRefreshCannotDisplaceLoginCheckOrValidateOldCache() async {
        let store = AgentGaugeStore.shared
        let started = AsyncStream.makeStream(of: Void.self)
        let release = AsyncStream.makeStream(of: Void.self)
        let cached = QuotaSnapshot(agentID: .cursor, remainingPercent: 89, sourceDescription: "fixture",
                                   updatedAt: .distantPast)
        let check = Task {
            let provider = FixtureProvider {
                started.continuation.finish()
                for await _ in release.stream {}
                return cached
            }
            return await store.refreshProvider(provider, forceWebProbe: true, checkingLogin: true)
        }
        for await _ in started.stream {}
        let periodic = FixtureProvider {
            XCTFail("A periodic probe displaced the user-initiated check")
            return cached
        }
        let skipped = await store.refreshProvider(periodic, forceWebProbe: false)
        XCTAssertNil(skipped)
        release.continuation.finish()
        let result = await check.value
        XCTAssertNil(result, "The previous account's cached percentage cannot validate this check")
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

private struct FixtureProvider: UsageProvider {
    let agentID = AgentID.cursor
    let fetch: @Sendable () async -> QuotaSnapshot
    func fetchSnapshot() async -> QuotaSnapshot { await fetch() }
}
