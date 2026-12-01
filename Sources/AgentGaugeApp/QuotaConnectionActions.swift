import AppKit
import SwiftUI

struct QuotaConnectionActions: View {
    let url: URL
    let needsLogin: Bool
    var compact = false
    let onRefresh: (() -> Void)?
    let onLogin: () -> Void

    @State private var browserError: String?

    var body: some View {
        Group {
            if compact {
                Menu {
                    Button("登录同步…", action: onLogin)
                    if let onRefresh { Button("重新检测额度", action: onRefresh) }
                    websiteButton
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .accessibilityLabel("额度连接操作")
                .help("查看官网、登录同步或重新检测")
                .menuStyle(.borderlessButton)
            } else {
                HStack(spacing: 7) {
                    websiteButton
                    if needsLogin || onRefresh == nil {
                        Button(needsLogin ? "登录同步" : "在 App 内登录…", action: onLogin)
                            .help("在 AgentGauge 内验证网页登录和额度")
                    } else {
                        Menu("同步") {
                            if let onRefresh { Button("重新检测额度", action: onRefresh) }
                            Button("在 AgentGauge 内登录…", action: onLogin)
                        }
                        .menuStyle(.borderlessButton)
                    }
                }
                .buttonStyle(.plain)
                .foregroundStyle(Color.accentColor)
            }
        }
        .fixedSize()
        .alert("无法打开默认浏览器", isPresented: Binding(
            get: { browserError != nil }, set: { if !$0 { browserError = nil } }
        )) { Button("好") {} } message: { Text(browserError ?? "") }
    }

    private var websiteButton: some View {
        Button("查看官网") {
            Task {
                do { try await openWebsite() }
                catch { browserError = error.localizedDescription }
            }
        }
        .help("用默认浏览器查看，沿用浏览器的登录状态")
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
