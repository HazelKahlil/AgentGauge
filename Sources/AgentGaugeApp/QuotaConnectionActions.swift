import AppKit
import SwiftUI

struct QuotaConnectionActions: View {
    let url: URL
    let needsLogin: Bool
    let onRefresh: () -> Void
    let onLogin: () -> Void

    @State private var browserError: String?

    var body: some View {
        HStack(spacing: 7) {
            Button("查看官网") {
                Task {
                    do { try await openWebsite() }
                    catch { browserError = error.localizedDescription }
                }
            }
            .buttonStyle(.plain)
            .foregroundStyle(Color.accentColor)
            .help("用默认浏览器查看，沿用浏览器的登录状态")
            if needsLogin {
                Button("登录同步", action: onLogin)
                    .buttonStyle(.plain)
                    .foregroundStyle(Color.accentColor)
                    .help("在 AgentGauge 内登录，以便后台读取额度")
            } else {
                Menu("同步") {
                    Button("重新检测额度", action: onRefresh)
                    Button("在 AgentGauge 内登录…", action: onLogin)
                }
                .menuStyle(.borderlessButton)
            }
        }
        .fixedSize()
        .alert("无法打开默认浏览器", isPresented: Binding(
            get: { browserError != nil }, set: { if !$0 { browserError = nil } }
        )) { Button("好") {} } message: { Text(browserError ?? "") }
    }

    private func openWebsite() async throws {
        // Resolve the HTTPS handler independently of vendor-specific universal links.
        // Only the official product URL is sent to the selected browser.
        let workspace = NSWorkspace.shared
        guard let schemeProbe = URL(string: "https://default-browser.invalid/"),
              let browser = workspace.urlForApplication(toOpen: schemeProbe) else {
            throw CocoaError(.fileNoSuchFile, userInfo: [NSLocalizedDescriptionKey: "系统未找到可打开 HTTPS 网页的默认浏览器。"])
        }
        _ = try await workspace.open([url], withApplicationAt: browser, configuration: .init())
    }
}
