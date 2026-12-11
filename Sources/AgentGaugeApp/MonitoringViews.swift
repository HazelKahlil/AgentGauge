import AgentGaugeCore
import AppKit
import SwiftUI

// MARK: - Per-Agent Credential, Gateway, Multi-Site & Manual Cookie Editor (Inside AgentDetailPopover)

struct ProviderCredentialEditorView: View {
    let agentID: AgentID
    @ObservedObject var store: AgentGaugeStore
    var compact: Bool = false

    @State private var selectedSiteID: String = ""
    @State private var apiKeyDraft: String = ""
    @State private var gatewayDraft: String = ""
    @State private var cookieDraft: String = ""
    @State private var showManualCookie: Bool = false
    @State private var revealSecret: Bool = false
    @State private var isConnecting: Bool = false
    @State private var statusFeedback: (ok: Bool, text: String)? = nil
    @State private var pastedField: String? = nil

    private var authKind: ProviderAuthKind { agentID.authKind }
    private var siteOptions: [ProviderSiteOption] { agentID.siteOptions }

    private var shouldShowEditor: Bool {
        !siteOptions.isEmpty || authKind.acceptsAPIKey || authKind.requiresGatewayURL || authKind.acceptsManualCookie
    }

    var body: some View {
        if shouldShowEditor {
            VStack(alignment: .leading, spacing: compact ? 6 : 7) {
                if !compact {
                    Divider().opacity(0.45)
                }

                // 1) Multi-site segmented picker (e.g. MiniMax Intl/CN, Qoder, StepFun, Helmcode, Qwen, Kimi)
                if siteOptions.count >= 2 {
                    HStack(spacing: 6) {
                        Text("站点")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(.secondary)
                        Spacer()
                        HStack(spacing: 2) {
                            ForEach(siteOptions) { opt in
                                let active = selectedSiteID == opt.id
                                Button {
                                    selectedSiteID = opt.id
                                    loadDrafts(forSite: opt.id)
                                    commitCredentials()
                                } label: {
                                    Text(opt.shortLabel)
                                        .font(.system(size: 10, weight: active ? .semibold : .medium))
                                        .foregroundStyle(active ? .primary : .secondary)
                                        .padding(.horizontal, 7)
                                        .frame(height: 19)
                                        .background(active ? Color.primary.opacity(0.12) : Color.clear, in: Capsule())
                                }
                                .buttonStyle(.plain)
                                .focusEffectDisabled()
                            }
                        }
                        .padding(2)
                        .background(Color.primary.opacity(0.055), in: Capsule())
                    }
                }

                // 2) Self-hosted Gateway URL field
                if case .keyAndGateway(_, let gatewayPlaceholder, _, _) = authKind {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            Text("服务器地址")
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(.secondary)
                            Spacer()
                            pasteInlineButton(fieldID: "gateway") { raw in
                                gatewayDraft = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                            }
                        }
                        TextField(gatewayPlaceholder, text: $gatewayDraft)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 11))
                            .onSubmit { commitCredentials() }
                    }
                }

                // 3) API Key / Bearer Token field (Supports Cmd+V, one-click Paste, Show/Hide, and Enter to connect)
                if authKind.acceptsAPIKey {
                    let placeholder: String = {
                        switch authKind {
                        case .apiKey(_, let p, _, _): return p
                        case .keyAndGateway(let p, _, _, _): return p
                        case .browserStorage(_, let p, _): return p ?? "Token"
                        default: return "API Key"
                        }
                    }()
                    let helpURL: URL? = {
                        switch authKind {
                        case .apiKey(_, _, let u, _): return u
                        case .keyAndGateway(_, _, let u, _): return u
                        default: return nil
                        }
                    }()
                    VStack(alignment: .leading, spacing: 3.5) {
                        HStack(spacing: 6) {
                            Text("凭据 / API Key")
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(.secondary)
                            Spacer()
                            pasteInlineButton(fieldID: "apikey") { raw in
                                apiKeyDraft = ProviderCredentialStore.sanitizeAPIKey(raw) ?? raw.trimmingCharacters(in: .whitespacesAndNewlines)
                            }
                            if let helpURL {
                                Button("获取 Key") {
                                    NSWorkspace.shared.open(helpURL)
                                }
                                .font(.system(size: 10, weight: .medium))
                                .buttonStyle(.plain)
                                .foregroundStyle(Color.accentColor)
                                .focusEffectDisabled()
                            }
                        }

                        HStack(spacing: 4) {
                            Group {
                                if revealSecret {
                                    TextField(placeholder, text: $apiKeyDraft)
                                } else {
                                    SecureField(placeholder, text: $apiKeyDraft)
                                }
                            }
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 11, design: revealSecret ? .monospaced : .default))
                            .onSubmit { commitCredentials() }

                            Button {
                                revealSecret.toggle()
                            } label: {
                                Image(systemName: revealSecret ? "eye.slash" : "eye")
                                    .font(.system(size: 10, weight: .medium))
                                    .foregroundStyle(.secondary)
                                    .frame(width: 22, height: 22)
                                    .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                            }
                            .buttonStyle(.plain)
                            .focusEffectDisabled()
                            .help(revealSecret ? "隐藏凭据" : "显示凭据以核对")
                        }
                    }
                }

                // 4) Optional collapsible manual Cookie header field for browser-session providers
                if authKind.acceptsManualCookie && !compact {
                    VStack(alignment: .leading, spacing: 4) {
                        Button {
                            withAnimation(.snappy(duration: 0.18)) { showManualCookie.toggle() }
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: showManualCookie ? "chevron.down" : "chevron.right")
                                    .font(.system(size: 8.5, weight: .bold))
                                Text("手动粘贴 Cookie（免磁盘权限备选）")
                                    .font(.system(size: 10, weight: .medium))
                                Spacer()
                                if !cookieDraft.isEmpty {
                                    Text("已配置")
                                        .font(.system(size: 9.5, weight: .semibold))
                                        .foregroundStyle(Color.green)
                                }
                            }
                            .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .focusEffectDisabled()

                        if showManualCookie {
                            HStack(spacing: 4) {
                                SecureField("Cookie: session=...", text: $cookieDraft)
                                    .textFieldStyle(.roundedBorder)
                                    .font(.system(size: 10.5))
                                    .onSubmit { commitCredentials() }

                                pasteInlineButton(fieldID: "cookie") { raw in
                                    cookieDraft = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                                }
                            }
                        }
                    }
                }

                // 5) Save / Clear actions when any text field is shown
                if authKind.acceptsAPIKey || authKind.requiresGatewayURL || showManualCookie {
                    HStack(spacing: 6) {
                        Button {
                            commitCredentials()
                        } label: {
                            HStack(spacing: 4) {
                                if isConnecting {
                                    ProgressView()
                                        .controlSize(.mini)
                                        .scaleEffect(0.72)
                                    Text("连接中…")
                                        .font(.system(size: 10.5, weight: .semibold))
                                } else if let fb = statusFeedback, fb.ok {
                                    Image(systemName: "checkmark.circle.fill")
                                        .font(.system(size: 9.5, weight: .semibold))
                                    Text(fb.text)
                                        .font(.system(size: 10.5, weight: .semibold))
                                } else {
                                    Image(systemName: "key.fill")
                                        .font(.system(size: 9, weight: .semibold))
                                    Text("保存并连接")
                                        .font(.system(size: 10.5, weight: .semibold))
                                }
                            }
                            .padding(.horizontal, 9)
                            .frame(height: 22)
                            .background(
                                (statusFeedback?.ok == true ? Color.green : Color.accentColor).opacity(0.16),
                                in: Capsule()
                            )
                            .foregroundStyle(statusFeedback?.ok == true ? Color.green : Color.accentColor)
                        }
                        .buttonStyle(.plain)
                        .focusEffectDisabled()
                        .disabled(isConnecting)

                        if ProviderCredentialStore.shared.hasAnyCredential(for: agentID)
                            || ProviderCredentialStore.shared.gatewayURL(for: agentID) != nil {
                            Button("清除") {
                                apiKeyDraft = ""
                                gatewayDraft = ""
                                cookieDraft = ""
                                statusFeedback = nil
                                store.clearCredentials(for: agentID)
                            }
                            .font(.system(size: 10.5, weight: .medium))
                            .buttonStyle(.plain)
                            .foregroundStyle(.secondary)
                            .focusEffectDisabled()
                            .disabled(isConnecting)
                        }

                        Spacer()
                        if !compact {
                            Text("0600 本机加密权限")
                                .font(.system(size: 9))
                                .foregroundStyle(.tertiary)
                        }
                    }
                }
            }
            .onAppear {
                syncInitialDrafts()
            }
            .onChange(of: agentID) { _, _ in
                statusFeedback = nil
                isConnecting = false
                revealSecret = false
                syncInitialDrafts()
            }
        }
    }

    @ViewBuilder
    private func pasteInlineButton(fieldID: String, apply: @escaping (String) -> Void) -> some View {
        let justPasted = (pastedField == fieldID)
        Button {
            if let raw = NSPasteboard.general.string(forType: .string),
               !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                apply(raw)
                pastedField = fieldID
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                    if pastedField == fieldID { pastedField = nil }
                }
            }
        } label: {
            HStack(spacing: 2.5) {
                Image(systemName: justPasted ? "checkmark" : "doc.on.clipboard")
                    .font(.system(size: 8.5, weight: .semibold))
                Text(justPasted ? "已粘贴" : "粘贴")
                    .font(.system(size: 9.5, weight: .medium))
            }
            .padding(.horizontal, 6)
            .frame(height: 17)
            .background((justPasted ? Color.green : Color.primary).opacity(justPasted ? 0.14 : 0.07), in: Capsule())
            .foregroundStyle(justPasted ? Color.green : Color.primary)
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .help("从剪贴板一键粘贴（也可直接使用 ⌘V）")
    }

    private func syncInitialDrafts() {
        let site = ProviderCredentialStore.shared.selectedSiteID(for: agentID) ?? siteOptions.first?.id ?? ""
        selectedSiteID = site
        loadDrafts(forSite: site)
    }

    private func commitCredentials() {
        guard !isConnecting else { return }
        if authKind.acceptsAPIKey, let clean = ProviderCredentialStore.sanitizeAPIKey(apiKeyDraft) {
            apiKeyDraft = clean
        }
        isConnecting = true
        statusFeedback = nil
        let targetAgent = agentID
        let keyVal = apiKeyDraft
        let gwVal = gatewayDraft
        let ckVal = cookieDraft
        let siteVal = selectedSiteID.isEmpty ? nil : selectedSiteID
        Task { @MainActor in
            let snap = await store.saveCredentialsAndRefresh(
                for: targetAgent,
                apiKey: keyVal,
                gatewayURL: gwVal,
                manualCookie: ckVal,
                siteID: siteVal
            )
            isConnecting = false
            if let snap, snap.hasLiveReading {
                statusFeedback = (true, "已连接")
                DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
                    if statusFeedback?.ok == true { statusFeedback = nil }
                }
            } else {
                statusFeedback = nil
            }
        }
    }

    private func loadDrafts(forSite site: String) {
        let vault = ProviderCredentialStore.shared
        let s: String? = site.isEmpty ? nil : site
        apiKeyDraft = vault.apiKey(for: agentID, siteID: s) ?? ""
        gatewayDraft = vault.gatewayURL(for: agentID) ?? ""
        cookieDraft = vault.manualCookie(for: agentID, siteID: s) ?? ""
    }
}

// MARK: - Live Service Status Row (44 Official Status Pages)

struct ServiceStatusBadgeRow: View {
    let report: ServiceHealthReport

    private var dotColor: Color {
        switch report.state {
        case .operational: return .green
        case .maintenance: return .blue
        case .degraded: return .yellow
        case .partialOutage: return .orange
        case .majorOutage: return .red
        case .unknown: return .secondary
        }
    }

    var body: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(dotColor)
                .frame(width: 6.5, height: 6.5)
            Text(report.summaryText)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(report.state.isIncident ? dotColor : .secondary)
                .lineLimit(1)
            Spacer(minLength: 4)
            Button("状态页") {
                NSWorkspace.shared.open(report.statusPageURL)
            }
            .font(.system(size: 9.5, weight: .medium))
            .buttonStyle(.plain)
            .foregroundStyle(Color.accentColor)
            .focusEffectDisabled()
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(
            (report.state.isIncident ? dotColor.opacity(0.11) : Color.primary.opacity(0.045)),
            in: RoundedRectangle(cornerRadius: 7, style: .continuous)
        )
    }
}

// MARK: - Redacted In-Memory Connection Diagnostics Inspector

struct ConnectionDiagnosticsDisclosure: View {
    let summary: QuotaResponseLog.Summary
    @State private var isExpanded = false
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Divider().opacity(0.42)
            HStack(spacing: 5) {
                Button {
                    withAnimation(.snappy(duration: 0.18)) { isExpanded.toggle() }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                            .font(.system(size: 8.5, weight: .bold))
                        Text("连接诊断（\(summary.entries.count) 条 · 仅内存）")
                            .font(.system(size: 10, weight: .medium))
                    }
                    .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()

                Spacer()

                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(summary.redactedReportText, forType: .string)
                    copied = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { copied = false }
                } label: {
                    HStack(spacing: 2.5) {
                        Image(systemName: copied ? "checkmark" : "doc.on.doc")
                            .font(.system(size: 8.5, weight: .semibold))
                        Text(copied ? "已复制" : "复制脱敏报告")
                            .font(.system(size: 9.5, weight: .medium))
                    }
                    .foregroundStyle(Color.accentColor)
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()
            }

            if isExpanded {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(summary.entries.suffix(5)) { entry in
                        HStack(spacing: 5) {
                            let code = entry.statusCode.map(String.init) ?? "ERR"
                            let isOK = (entry.statusCode ?? 0) >= 200 && (entry.statusCode ?? 0) < 300
                            Text(code)
                                .font(.system(size: 9, weight: .bold, design: .monospaced))
                                .foregroundStyle(isOK ? Color.green : Color.orange)
                                .frame(width: 26, alignment: .leading)
                            Text(entry.endpoint)
                                .font(.system(size: 9, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Spacer(minLength: 2)
                            Text("\(entry.durationMs)ms")
                                .font(.system(size: 8.5, design: .monospaced))
                                .foregroundStyle(.tertiary)
                        }
                    }
                }
                .padding(6)
                .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
        }
    }
}

// MARK: - Monitoring, Alerts & Scriptable CLI Preferences Sheet

struct MonitoringPreferencesSheet: View {
    @ObservedObject var store: AgentGaugeStore
    @Binding var isPresented: Bool
    @State private var copiedCLI = false

    private let thresholds = [25, 20, 10, 5]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("监控预警与自动化")
                        .font(.system(size: 13.5, weight: .semibold))
                    Text("消耗速率预测、可选本地通知与 CLI `--json` 导出")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("完成") { isPresented = false }
                    .controlSize(.regular)
                    .focusEffectDisabled()
            }

            VStack(spacing: 0) {
                // Burn-rate forecast toggle
                HStack {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("消耗速率预测 (Burn-Rate)")
                            .font(.system(size: 12, weight: .medium))
                        Text("仅在窗口时长明确且预计重置前耗尽时提示")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Toggle("", isOn: $store.burnRateForecastEnabled)
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .labelsHidden()
                        .focusEffectDisabled()
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)

                Divider().padding(.leading, 12).opacity(0.45)

                // Master opt-in notifications toggle
                HStack {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("本地系统通知（默认关闭）")
                            .font(.system(size: 12, weight: .medium))
                        Text("按重置周期自动去重，不会重复刷屏")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Toggle("", isOn: $store.alertSettings.enabled)
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .labelsHidden()
                        .focusEffectDisabled()
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)

                if store.alertSettings.enabled {
                    Divider().padding(.leading, 12).opacity(0.45)

                    HStack {
                        Text("低余量预警阈值")
                            .font(.system(size: 11.5))
                        Spacer()
                        HStack(spacing: 3) {
                            ForEach(thresholds, id: \.self) { val in
                                let active = store.alertSettings.lowRemainingThresholdPercent == val
                                Button("\(val)%") {
                                    store.alertSettings.lowRemainingThresholdPercent = val
                                }
                                .font(.system(size: 10.5, weight: active ? .semibold : .medium, design: .rounded))
                                .padding(.horizontal, 8)
                                .frame(height: 21)
                                .background(active ? Color.accentColor.opacity(0.18) : Color.primary.opacity(0.055), in: Capsule())
                                .foregroundStyle(active ? Color.accentColor : .secondary)
                                .buttonStyle(.plain)
                                .focusEffectDisabled()
                            }
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)

                    Divider().padding(.leading, 12).opacity(0.35)

                    VStack(spacing: 6) {
                        alertToggleRow("低余量阈值提醒", binding: $store.alertSettings.notifyLowQuota)
                        alertToggleRow("额度耗尽（0%）提醒", binding: $store.alertSettings.notifyExhausted)
                        alertToggleRow("新一轮重置恢复提醒", binding: $store.alertSettings.notifyResetRecovery)
                        alertToggleRow("连续 3 次刷新失败提醒", binding: $store.alertSettings.notifyConsecutiveFailures)
                        alertToggleRow("官方服务故障 / 性能下降提醒（44 款服务）", binding: $store.alertSettings.notifyServiceOutage)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)

                    Divider().padding(.leading, 12).opacity(0.35)

                    HStack {
                        Button("发送测试通知") {
                            QuotaNotificationDispatcher.sendTestNotification()
                        }
                        .font(.system(size: 11, weight: .medium))
                        .controlSize(.small)
                        .focusEffectDisabled()
                        Spacer()
                        Button("立即检查官方状态") {
                            Task { await store.refreshServiceStatuses(force: true) }
                        }
                        .font(.system(size: 11, weight: .medium))
                        .controlSize(.small)
                        .focusEffectDisabled()
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                }
            }
            .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 12, style: .continuous))

            // Scriptable `--json` CLI card
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text("脚本 / 状态栏 `--json` 接口")
                        .font(.system(size: 11.5, weight: .semibold))
                    Spacer()
                    Button(copiedCLI ? "已复制命令" : "复制命令") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString("/Applications/AgentGauge.app/Contents/MacOS/AgentGauge --json", forType: .string)
                        copiedCLI = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copiedCLI = false }
                    }
                    .font(.system(size: 10.5, weight: .medium))
                    .buttonStyle(.plain)
                    .foregroundStyle(Color.accentColor)
                    .focusEffectDisabled()
                }
                Text("/Applications/AgentGauge.app/Contents/MacOS/AgentGauge --json [--agent codex]")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                Text("直接读取本机脱敏缓存，零网络耗时，适用于 Raycast / SketchyBar / tmux。")
                    .font(.system(size: 9.5))
                    .foregroundStyle(.tertiary)
            }
            .padding(10)
            .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .padding(16)
        .frame(width: 400)
    }

    private func alertToggleRow(_ title: String, binding: Binding<Bool>) -> some View {
        HStack {
            Text(title)
                .font(.system(size: 11))
                .foregroundStyle(.primary)
            Spacer()
            Toggle("", isOn: binding)
                .toggleStyle(.switch)
                .controlSize(.mini)
                .labelsHidden()
                .focusEffectDisabled()
        }
    }
}
