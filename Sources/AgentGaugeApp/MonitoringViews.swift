import AgentGaugeCore
import AppKit
import SwiftUI

// MARK: - Per-Agent Credential, Gateway, Multi-Site & Manual Cookie Editor (Inside AgentDetailPopover)

struct ProviderCredentialEditorView: View {
    let agentID: AgentID
    @ObservedObject var store: AgentGaugeStore
    var compact: Bool = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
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
                            .help(revealSecret ? "隐藏凭据" : "显示凭据以核对")
                        }
                    }
                }

                // 4) Optional collapsible manual Cookie header field for browser-session providers
                if authKind.acceptsManualCookie && !compact {
                    VStack(alignment: .leading, spacing: 4) {
                        Button {
                            withAnimation(GaugeMotion.selection(reduceMotion)) { showManualCookie.toggle() }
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
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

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
                            .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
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
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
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
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(report.state.isIncident ? dotColor : .secondary)
                .lineLimit(1)
            Spacer(minLength: 4)
            Button("状态页 ↗") {
                NSWorkspace.shared.open(report.statusPageURL)
            }
            .font(.system(size: 10.5, weight: .medium))
            .buttonStyle(.plain)
            .foregroundStyle(Color.accentColor)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(
            (report.state.isIncident ? dotColor.opacity(0.11) : Color.primary.opacity(0.045)),
            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
        )
    }
}

// MARK: - Redacted In-Memory Connection Diagnostics Inspector

struct ConnectionDiagnosticsDisclosure: View {
    let summary: QuotaResponseLog.Summary
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isExpanded = false
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Divider().opacity(0.42)
            HStack(spacing: 5) {
                Button {
                    withAnimation(GaugeMotion.selection(reduceMotion)) { isExpanded.toggle() }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                            .font(.system(size: 8.5, weight: .bold))
                        Text("连接诊断（\(summary.entries.count) 条 · 仅内存）")
                            .font(.system(size: 10, weight: .medium))
                    }
                    .foregroundStyle(.secondary)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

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
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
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

// MARK: - Monitoring, Alerts & Scriptable CLI Preferences Page

struct MonitoringPreferencesView: View {
    @ObservedObject var store: AgentGaugeStore
    @State private var copiedCLI = false
    @State private var isCheckingStatus = false

    private var alertsActive: Bool {
        MonitoringPreferencesGate.canEditConditions(notificationsEnabled: store.alertSettings.enabled)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SettingsPageHeader("监控预警", subtitle: "消耗速率预测、阈值提醒与本机脚本接口")

            VStack(spacing: 0) {
                SettingsToggleRule(
                    "消耗速率预测",
                    hint: "预计在当前周期重置前提前耗尽时提示",
                    isOn: $store.burnRateForecastEnabled
                )
                Divider().opacity(0.45).padding(.leading, 17)
                SettingsToggleRule(
                    "本地通知",
                    hint: "同一个重置周期内同一条件仅提醒一次",
                    isOn: $store.alertSettings.enabled
                )
            }
            .settingsPlate()

            SettingsSectionHeader("通知条件") {
                if !alertsActive {
                    Text("开启本地通知后生效")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                }
            }

            VStack(spacing: 0) {
                SettingsRule("低余量阈值") {
                    SmoothCapsuleSegment(
                        options: [5, 10, 20, 25].map { .init(title: "\($0)%", value: $0) },
                        selection: $store.alertSettings.lowRemainingThresholdPercent,
                        width: 222,
                        height: 28,
                        accessibilityTitle: "低余量阈值"
                    )
                }
                alertRow("低于阈值", $store.alertSettings.notifyLowQuota)
                alertRow("额度耗尽", $store.alertSettings.notifyExhausted)
                alertRow("额度重置恢复", $store.alertSettings.notifyResetRecovery)
                alertRow("连续 3 次刷新失败", $store.alertSettings.notifyConsecutiveFailures)
                alertRow("官方服务异常", $store.alertSettings.notifyServiceOutage)
            }
            .settingsPlate()
            .disabled(!alertsActive)
            .allowsHitTesting(alertsActive)
            .opacity(alertsActive ? 1.0 : 0.48)

            HStack(spacing: 10) {
                Button("发送测试通知") {
                    guard alertsActive else { return }
                    QuotaNotificationDispatcher.sendTestNotification()
                }
                .buttonStyle(SettingsCapsuleButtonStyle())
                .disabled(!alertsActive)

                Spacer()

                Button {
                    guard !isCheckingStatus else { return }
                    isCheckingStatus = true
                    Task {
                        await store.refreshServiceStatuses(force: true)
                        isCheckingStatus = false
                    }
                } label: {
                    HStack(spacing: 6) {
                        if isCheckingStatus {
                            ProgressView().controlSize(.mini)
                        } else {
                            Image(systemName: "waveform.path.ecg")
                                .font(.system(size: 11.5, weight: .medium))
                        }
                        Text(isCheckingStatus ? "检查中…" : "检查官方服务状态")
                    }
                }
                .buttonStyle(SettingsCapsuleButtonStyle())
                .disabled(isCheckingStatus)
            }
            .padding(.vertical, 14)

            // Scriptable `--json` CLI card
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Label("脚本 / 状态栏 `--json` 接口", systemImage: "terminal")
                        .font(.system(size: 12.5, weight: .semibold))
                    Spacer()
                    Button(copiedCLI ? "已复制命令" : "复制命令") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString("/Applications/AgentGauge.app/Contents/MacOS/AgentGauge --json", forType: .string)
                        copiedCLI = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copiedCLI = false }
                    }
                    .buttonStyle(SettingsCapsuleButtonStyle(compact: true))
                }
                Text("/Applications/AgentGauge.app/Contents/MacOS/AgentGauge --json [--agent codex]")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                Text("直接读取本机脱敏缓存，零网络耗时，适用于 Raycast / SketchyBar / tmux。")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary.opacity(0.85))
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 13)
            .settingsPlate()
        }
    }

    @ViewBuilder
    private func alertRow(_ title: String, _ binding: Binding<Bool>) -> some View {
        Divider().opacity(0.45).padding(.leading, 17)
        SettingsToggleRule(title, isOn: binding)
    }
}
