import AgentGaugeCore
import AppKit
import SwiftUI

struct QuotaConnectionActions: View {
    let url: URL
    let needsLogin: Bool
    var compact = false
    let onRefresh: (() -> Void)?
    let onLogin: () -> Void
    var onEmbeddedLogin: (() -> Void)? = nil
    var onRestoreLocal: (() -> Void)? = nil

    @State private var browserError: String?

    var body: some View {
        Group {
            if compact {
                HStack(alignment: .center, spacing: 4) {
                    if needsLogin {
                        Button(action: onLogin) {
                            HStack(alignment: .center, spacing: 2.5) {
                                Image(systemName: "arrow.up.forward.app")
                                    .font(.system(size: 8.5, weight: .semibold))
                                Text("登录同步")
                                    .font(.system(size: 9.5, weight: .medium))
                            }
                            .padding(.horizontal, 6.5)
                            .frame(height: 20)
                            .background(Color.primary.opacity(0.08), in: Capsule())
                            .overlay(Capsule().strokeBorder(Color.primary.opacity(0.14), lineWidth: 0.6))
                        }
                        .buttonStyle(.plain)
                        .focusEffectDisabled()
                        .help("跳转默认浏览器（如 Chrome）登录并自动拉取额度")
                    } else if let onRefresh {
                        Button(action: onRefresh) {
                            HStack(alignment: .center, spacing: 2.5) {
                                Image(systemName: "arrow.clockwise")
                                    .font(.system(size: 8.5, weight: .semibold))
                                Text("重试")
                                    .font(.system(size: 9.5, weight: .medium))
                            }
                            .padding(.horizontal, 6.5)
                            .frame(height: 20)
                            .background(Color.primary.opacity(0.08), in: Capsule())
                            .overlay(Capsule().strokeBorder(Color.primary.opacity(0.14), lineWidth: 0.6))
                        }
                        .buttonStyle(.plain)
                        .focusEffectDisabled()
                        .help("自动从默认浏览器同步登录态并重新检测额度")
                    }

                    Menu {
                        Button("浏览器登录同步", action: onLogin)
                        if let onEmbeddedLogin {
                            Button("应用内网页登录（免磁盘权限）", action: onEmbeddedLogin)
                        }
                        if let onRefresh {
                            Button("重新检测额度", action: onRefresh)
                        }
                        if let onRestoreLocal {
                            Divider()
                            Button("恢复本地自动检测", action: onRestoreLocal)
                        }
                        Divider()
                        websiteButton
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                    .accessibilityLabel("额度连接操作")
                    .help("浏览器登录同步、重新检测或查看官网")
                    .menuStyle(.borderlessButton)
                }
            } else {
                HStack(spacing: 7) {
                    if needsLogin {
                        Button("登录同步", action: onLogin)
                            .help("跳转默认浏览器（如 Chrome）登录并自动同步额度")
                    }
                    if let onRefresh {
                        Button("重新检测", action: onRefresh)
                            .help("直接同步默认浏览器登录态并重新检测额度")
                    }
                    if let onRestoreLocal {
                        Button("恢复自动", action: onRestoreLocal)
                            .help("恢复优先使用本地桌面端/CLI 凭证检测")
                    }
                    websiteButton
                    if !needsLogin {
                        Menu {
                            Button("浏览器登录同步", action: onLogin)
                            if let onEmbeddedLogin {
                                Button("应用内网页登录（免磁盘权限）", action: onEmbeddedLogin)
                            }
                            if let onRestoreLocal {
                                Divider()
                                Button("恢复本地自动检测", action: onRestoreLocal)
                            }
                        } label: {
                            Image(systemName: "ellipsis.circle")
                        }
                        .accessibilityLabel("更多连接选项")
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
                do { try await DefaultBrowserLauncher.openInDefaultBrowser(url) }
                catch { browserError = error.localizedDescription }
            }
        }
        .help("用默认浏览器查看，沿用浏览器的登录状态")
    }
}
