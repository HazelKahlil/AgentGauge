import AppKit
import WebKit

/// The menu bar app can be in accessory mode with no Edit menu. Route standard
/// editing actions to WebKit's focused responder, including secure input fields.
final class WebQuotaLoginWindow: NSWindow {
    weak var editingView: NSView?

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection([.command, .control, .option, .shift])
        if modifiers == .command, let key = event.charactersIgnoringModifiers?.lowercased(),
           let action = ["v": #selector(NSText.paste(_:)), "c": #selector(NSText.copy(_:)),
                         "x": #selector(NSText.cut(_:)), "a": #selector(NSResponder.selectAll(_:))][key],
           let editingView, let responder = firstResponder as? NSView,
           responder === editingView || responder.isDescendant(of: editingView),
           responder.tryToPerform(action, with: self) {
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}

@MainActor
final class WebQuotaLoginController: NSWindowController, NSWindowDelegate, WKNavigationDelegate, WKUIDelegate {
    private let agentID: AgentID
    private let webView: WKWebView
    private let status = NSTextField(wrappingLabelWithString: "在此窗口登录后，点击“检查额度”。")
    private let checkButton = NSButton(title: "检查额度", target: nil, action: nil)
    private let check: (@MainActor () async -> QuotaSnapshot?)?
    private let onClose: @MainActor () -> Void
    private enum CheckState { case idle, checking, finished, closed }
    private var state: CheckState = .idle
    private var checkTask: Task<Void, Never>?
    private var popupWindows: [ObjectIdentifier: WebQuotaLoginWindow] = [:]
    private let useLocal: (@MainActor () -> Void)?
    var finished: Bool { state == .finished }

    init(agentID: AgentID, url: URL, useLocal: (@MainActor () -> Void)? = nil, check: (@MainActor () async -> QuotaSnapshot?)?,
         onClose: @escaping @MainActor () -> Void) {
        self.useLocal = useLocal
        self.agentID = agentID
        self.check = check
        self.onClose = onClose
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        webView = WKWebView(frame: .zero, configuration: config)
        let window = WebQuotaLoginWindow(contentRect: NSRect(x: 0, y: 0, width: 960, height: 700),
                                        styleMask: [.titled, .closable, .resizable, .miniaturizable],
                                        backing: .buffered, defer: false)
        super.init(window: window)
        window.title = "\(agentID.shortName) · \(AppIdentity.name) 网页同步"
        window.minSize = NSSize(width: 530, height: 320)
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.editingView = webView

        if check == nil {
            checkButton.isHidden = true
            status.stringValue = "在此窗口完成登录后，请关闭窗口以刷新额度。"
        }
        checkButton.target = self
        checkButton.action = #selector(checkQuota)
        status.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        let bar = NSStackView(views: [status, checkButton])
        if useLocal != nil {
            bar.addArrangedSubview(NSButton(title: "恢复自动检测", target: self, action: #selector(restoreAutomatic)))
        }
        bar.orientation = .horizontal
        bar.edgeInsets = NSEdgeInsets(top: 8, left: 12, bottom: 8, right: 12)
        status.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let content = NSView()
        window.contentView = content
        for view in [bar, webView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(view)
        }
        NSLayoutConstraint.activate([
            bar.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            bar.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            bar.topAnchor.constraint(equalTo: content.topAnchor),
            webView.topAnchor.constraint(equalTo: bar.bottomAnchor),
            webView.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            webView.bottomAnchor.constraint(equalTo: content.bottomAnchor)
        ])
        window.initialFirstResponder = webView
        window.makeFirstResponder(webView)
        window.center()
        webView.customUserAgent = WebUsageFetcher.quotaUserAgent
        webView.uiDelegate = self
        webView.navigationDelegate = self
        webView.load(URLRequest(url: url))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    @objc private func restoreAutomatic() {
        close()
        useLocal?()
    }

    @objc private func checkQuota() {
        if state == .finished {
            close()
            return
        }
        guard let check, state == .idle else { return }
        state = .checking
        checkButton.isEnabled = false
        status.stringValue = "正在读取 \(agentID.shortName) 额度…"
        checkTask = Task {
            let snapshot = await check()
            guard !Task.isCancelled, state == .checking else { return }
            checkTask = nil
            if let snapshot, snapshot.remainingPercent != nil {
                state = .finished
                let account = snapshot.accountEmail.map { " · \($0)" } ?? ""
                status.stringValue = "已读取 \(snapshot.formattedCardValue(showPercentageSign: true)) · \(snapshot.sourceDescription)\(account)"
                webView.isHidden = true
                window?.minSize = NSSize(width: 530, height: 92)
                window?.setContentSize(NSSize(width: 600, height: 92))
                checkButton.title = "完成"
                checkButton.isEnabled = true
            } else {
                status.stringValue = snapshot?.errorMessage ?? "本次未读到额度。请确认登录完成后重试。"
                state = .idle
                checkButton.isEnabled = true
            }
        }
    }

    func windowWillClose(_ notification: Notification) {
        if let closing = notification.object as? NSWindow, closing !== window {
            popupWindows.removeValue(forKey: ObjectIdentifier(closing))
            return
        }
        guard state != .closed else { return }
        state = .closed
        checkTask?.cancel()
        checkTask = nil
        for popup in Array(popupWindows.values) { popup.close() }
        webView.stopLoading()
        onClose()
    }

    // Use WebKit's supplied configuration so opener, postMessage and window.close
    // work for OAuth popups. Closing a child must never dismiss its login session.
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        let url = navigationAction.request.url
        guard navigationAction.targetFrame == nil, state != .closed,
              (url?.absoluteString.isEmpty ?? true) || url?.scheme == "https" || url?.absoluteString == "about:blank" else { return nil }
        let popup = WebQuotaLoginWindow(contentRect: NSRect(x: 0, y: 0, width: 660, height: 620),
                                        styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.customUserAgent = webView.customUserAgent
        view.uiDelegate = self
        view.navigationDelegate = self
        popup.isReleasedWhenClosed = false
        popup.delegate = self
        popup.contentView = view
        popup.editingView = view
        popup.title = "\(agentID.shortName) · 登录验证"
        popupWindows[ObjectIdentifier(popup)] = popup
        window?.addChildWindow(popup, ordered: .above)
        popup.center()
        popup.makeFirstResponder(view)
        popup.makeKeyAndOrderFront(nil)
        return view
    }

    func webViewDidClose(_ webView: WKWebView) {
        if let popup = webView.window, popupWindows[ObjectIdentifier(popup)] != nil { popup.close() }
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        if let host = webView.url?.host {
            webView.window?.title = "\(host) · \(agentID.shortName) 网页同步"
        }
    }
}
