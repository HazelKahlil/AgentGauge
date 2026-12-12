import AgentGaugeCore
import AppKit
import SwiftUI

// MARK: - Mineral Color Helper

private extension Color {
    static func mineralHex(_ hex: String) -> Color {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var rgb: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&rgb)
        let r = Double((rgb >> 16) & 0xFF) / 255.0
        let g = Double((rgb >> 8) & 0xFF) / 255.0
        let b = Double(rgb & 0xFF) / 255.0
        return Color(red: r, green: g, blue: b)
    }

    static let agSlate = Color.mineralHex("#587BA3")
    static let agSage = Color.mineralHex("#478577")
    static let agTerracotta = Color.mineralHex("#C67A52")
    static let agViolet = Color.mineralHex("#857599")
    static let agStone = Color.mineralHex("#8C8E94")
}

// MARK: - 1. Menu Bar Popover Token Spend Tab (448 x 302pt / 270pt Harmony)

struct MenuBarTokenSpendView: View {
    @ObservedObject var spendStore: TokenSpendStore
    var isCompactHeight: Bool = false
    let onOpenDetailSheet: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var leftBreakdownMode: LeftBreakdownMode = .clients

    private enum LeftBreakdownMode: String {
        case clients
        case accounts
    }

    private var report: TokenSpendReport { spendStore.report }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            headerBand
                .padding(.horizontal, 13)
                .padding(.top, isCompactHeight ? 8 : 10)
                .padding(.bottom, isCompactHeight ? 5 : 7)

            if spendStore.isScanning && !spendStore.hasScannedOnce {
                scanningPlaceholder
            } else if report.isEmpty && spendStore.accountFilter == nil && spendStore.clientFilter == nil && report.accounts.isEmpty {
                emptyPlaceholder
            } else {
                MenuBarSpendChartSection(
                    report: report,
                    span: spendStore.selectedSpan,
                    currency: spendStore.currency,
                    clientFilter: spendStore.clientFilter,
                    isCompactHeight: isCompactHeight
                )
                .padding(.horizontal, 13)
                .padding(.bottom, isCompactHeight ? 5 : 7)

                Divider().opacity(0.32)

                splitBreakdownBand
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                Divider().opacity(0.28)

                honestyFooter
                    .padding(.horizontal, 13)
                    .frame(height: 25)
            }
        }
        .onAppear {
            if spendStore.preferAccountBreakdown {
                leftBreakdownMode = .accounts
                spendStore.preferAccountBreakdown = false
            }
            spendStore.ensureLoaded()
        }
        .onChange(of: spendStore.preferAccountBreakdown) { _, preferAccounts in
            if preferAccounts {
                leftBreakdownMode = .accounts
                spendStore.preferAccountBreakdown = false
            }
        }
    }

    // MARK: Header Band

    private var headerBand: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .center, spacing: 6) {
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Text(spendStore.currency.format(report.totalCost.total))
                        .font(.system(size: 20.5, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.78)
                        .layoutPriority(1)
                        .contentTransition(.numericText())

                    Button {
                        spendStore.toggleCurrency()
                    } label: {
                        Text(spendStore.currency.rawValue)
                            .font(.system(size: 9, weight: .semibold, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1.5)
                            .background(Color.primary.opacity(0.065), in: Capsule())
                            .lineLimit(1)
                    }
                    .buttonStyle(.plain)
                    .focusEffectDisabled()
                    .fixedSize(horizontal: true, vertical: false)
                    .help("切换 USD / CNY 显示（按固定参考汇率 1 USD = 7.25 CNY 折算）")

                    if report.totalCost.cacheSavings >= 0.01 {
                        Text("缓存省 \(spendStore.currency.format(report.totalCost.cacheSavings, compact: true))")
                            .font(.system(size: 9, weight: .semibold, design: .rounded).monospacedDigit())
                            .foregroundStyle(Color.agSage)
                            .lineLimit(1)
                            .minimumScaleFactor(0.82)
                            .padding(.horizontal, 5.5)
                            .padding(.vertical, 1.5)
                            .background(Color.agSage.opacity(colorScheme == .dark ? 0.18 : 0.12), in: Capsule())
                    }
                }

                Spacer(minLength: 4)

                // Period Micro-Pills (`今日 · 7天 · 30天 · 今年 · All`) — fixed horizontal size prevents wrapping under large CNY values
                HStack(spacing: 1) {
                    ForEach(TokenSpendSpan.allCases) { span in
                        let active = spendStore.selectedSpan == span
                        Button {
                            withAnimation(.easeOut(duration: 0.16)) {
                                spendStore.selectedSpan = span
                            }
                        } label: {
                            Text(span.compactLabel)
                                .font(.system(size: 9, weight: active ? .semibold : .medium))
                                .foregroundStyle(active ? .primary : .secondary)
                                .lineLimit(1)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 3.5)
                                .background {
                                    if active {
                                        Capsule()
                                            .fill(colorScheme == .dark ? Color.white.opacity(0.14) : Color.white.opacity(0.90))
                                            .shadow(color: Color.black.opacity(0.08), radius: 1.5, y: 0.5)
                                    }
                                }
                        }
                        .buttonStyle(.plain)
                        .focusEffectDisabled()
                    }
                }
                .padding(2)
                .background(Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.055), in: Capsule())
                .fixedSize(horizontal: true, vertical: false)
            }

            // Full-width sub-header row so active client + account filter pills + `总账` readout never get squeezed by the period capsule
            HStack(spacing: 5) {
                let hasActiveFilter = (spendStore.clientFilter != nil || spendStore.accountFilter != nil)
                let yiHint = TokenSpendReport.formatChineseYi(report.totalTokens.total).map { " (\($0))" } ?? ""
                let tokSuffix = hasActiveFilter ? "" : " tokens"
                Text("\(TokenSpendReport.formatCompactTokens(report.totalTokens.total))\(yiHint)\(tokSuffix)")
                    .font(.system(size: 10.5, weight: .medium, design: .rounded).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)

                if !hasActiveFilter, let ratio = report.totalTokens.cacheHitRatio {
                    Text("·")
                        .foregroundStyle(.quaternary)
                    Text("命中 \(Int((ratio * 100).rounded()))%")
                        .font(.system(size: 10, weight: .medium).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                if let filter = spendStore.clientFilter {
                    Button {
                        withAnimation(.easeOut(duration: 0.16)) {
                            spendStore.clientFilter = nil
                        }
                    } label: {
                        HStack(spacing: 3) {
                            Circle()
                                .fill(Color.mineralHex(filter.accentHex))
                                .frame(width: 5, height: 5)
                            Text(filter.shortName)
                                .font(.system(size: 9.5, weight: .semibold))
                                .lineLimit(1)
                            Image(systemName: "xmark")
                                .font(.system(size: 7.5, weight: .bold))
                        }
                        .foregroundStyle(.primary)
                        .padding(.horizontal, 5.5)
                        .padding(.vertical, 1.5)
                        .background(Color.primary.opacity(0.08), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .focusEffectDisabled()
                    .fixedSize(horizontal: true, vertical: false)
                }

                if let accKey = spendStore.accountFilter,
                   let acc = report.accounts.first(where: { $0.accountKey == accKey }) {
                    Button {
                        withAnimation(.easeOut(duration: 0.16)) {
                            spendStore.accountFilter = nil
                        }
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: "person.crop.circle")
                                .font(.system(size: 8.5, weight: .semibold))
                            Text(acc.displayLabel)
                                .font(.system(size: 9, weight: .semibold))
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Image(systemName: "xmark")
                                .font(.system(size: 7, weight: .bold))
                        }
                        .foregroundStyle(.primary)
                        .padding(.horizontal, 5.5)
                        .padding(.vertical, 1.5)
                        .background(Color.primary.opacity(0.08), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .focusEffectDisabled()
                }

                if (spendStore.clientFilter != nil || spendStore.accountFilter != nil),
                   report.unfilteredSpanTotalTokens > report.totalTokens.total {
                    Text("· 总账 \(spendStore.currency.format(report.unfilteredSpanTotalCostUSD, compact: true))")
                        .font(.system(size: 9.5, weight: .medium, design: .rounded).monospacedDigit())
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                        .help("本机全部账号在「\(spendStore.selectedSpan.fullLabel)」内的合并总花费（旧账号永久保留 + 新账号累加）")
                }

                Spacer(minLength: 0)
            }
        }
    }

    // MARK: Split Breakdown Band (Clients | Models + Braun Composition Strip)

    private var splitBreakdownBand: some View {
        let maxRows = isCompactHeight ? 3 : 4
        return HStack(spacing: 0) {
            // Left Column: Top Local Tools OR Multi-Account Breakdown (click to filter)
            VStack(alignment: .leading, spacing: isCompactHeight ? 3.5 : 4) {
                HStack(spacing: 4) {
                    HStack(spacing: 1) {
                        ForEach([(LeftBreakdownMode.clients, "按工具"), (LeftBreakdownMode.accounts, "按账号")], id: \.0.rawValue) { mode, label in
                            let selected = leftBreakdownMode == mode
                            Button {
                                withAnimation(.easeOut(duration: 0.14)) {
                                    leftBreakdownMode = mode
                                }
                            } label: {
                                Text(label)
                                    .font(.system(size: 9, weight: selected ? .semibold : .medium))
                                    .foregroundStyle(selected ? .primary : .secondary)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1.5)
                                    .background(selected ? Color.primary.opacity(0.09) : Color.clear, in: Capsule())
                            }
                            .buttonStyle(.plain)
                            .focusEffectDisabled()
                        }
                    }
                    Spacer()
                    let countLabel = leftBreakdownMode == .clients ? "\(report.clients.count) 项" : "\(report.accounts.count) 号"
                    Text(countLabel)
                        .font(.system(size: 9, weight: .medium, design: .monospaced))
                        .foregroundStyle(.tertiary)
                }

                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: isCompactHeight ? 3.5 : 4) {
                        if leftBreakdownMode == .clients {
                            ForEach(report.clients) { item in
                                let isSelected = spendStore.clientFilter == item.client
                                let accent = Color.mineralHex(item.client.accentHex)
                                Button {
                                    withAnimation(.easeOut(duration: 0.15)) {
                                        spendStore.clientFilter = isSelected ? nil : item.client
                                    }
                                } label: {
                                    VStack(spacing: 2) {
                                        HStack(spacing: 5) {
                                            Circle()
                                                .fill(accent)
                                                .frame(width: 5.5, height: 5.5)
                                            Text(item.client.shortName)
                                                .font(.system(size: 10.5, weight: isSelected ? .semibold : .medium))
                                                .foregroundStyle(.primary)
                                                .lineLimit(1)
                                            Spacer(minLength: 4)
                                            Text(item.cost.total > 0.0001
                                                 ? spendStore.currency.format(item.cost.total)
                                                 : TokenSpendReport.formatCompactTokens(item.tokens.total))
                                                .font(.system(size: 10.5, weight: .semibold, design: .rounded).monospacedDigit())
                                                .foregroundStyle(item.cost.total > 0.0001 ? .primary : .secondary)
                                                .lineLimit(1)
                                        }
                                        GeometryReader { g in
                                            ZStack(alignment: .leading) {
                                                Capsule().fill(Color.primary.opacity(0.065))
                                                Capsule()
                                                    .fill(accent.opacity(isSelected ? 0.95 : 0.65))
                                                    .frame(width: max(3, g.size.width * CGFloat(min(1, max(0, max(item.costShare, item.tokenShare))))))
                                            }
                                        }
                                        .frame(height: 2.5)
                                    }
                                    .padding(.horizontal, 4)
                                    .padding(.vertical, 1.5)
                                    .background(isSelected ? Color.primary.opacity(0.07) : Color.clear, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .focusEffectDisabled()
                            }
                        } else {
                            ForEach(report.accounts) { acc in
                                let isSelected = spendStore.accountFilter == acc.accountKey
                                let accent = Color.mineralHex(acc.client.accentHex)
                                Button {
                                    withAnimation(.easeOut(duration: 0.15)) {
                                        spendStore.accountFilter = isSelected ? nil : acc.accountKey
                                    }
                                } label: {
                                    VStack(spacing: 2) {
                                        HStack(spacing: 4.5) {
                                            Circle()
                                                .fill(accent)
                                                .frame(width: 5.5, height: 5.5)
                                            Text(acc.displayLabel)
                                                .font(.system(size: 10, weight: (isSelected || acc.isActive) ? .semibold : .medium))
                                                .foregroundStyle(.primary)
                                                .lineLimit(1)
                                                .truncationMode(.middle)
                                            if acc.isActive && acc.tokens.total > 0 {
                                                Circle()
                                                    .fill(Color.agSage)
                                                    .frame(width: 4.5, height: 4.5)
                                            }
                                            Spacer(minLength: 4)
                                            if acc.tokens.total > 0 {
                                                HStack(spacing: 3.5) {
                                                    Text(TokenSpendReport.formatCompactTokens(acc.tokens.total))
                                                        .font(.system(size: 9.5, weight: .medium, design: .rounded).monospacedDigit())
                                                        .foregroundStyle(acc.cost.total > 0.0001 ? .secondary : .primary)
                                                        .lineLimit(1)
                                                    if acc.cost.total > 0.0001 {
                                                        Text(spendStore.currency.format(acc.cost.total, compact: true))
                                                            .font(.system(size: 10, weight: .semibold, design: .rounded).monospacedDigit())
                                                            .foregroundStyle(.primary)
                                                            .lineLimit(1)
                                                    }
                                                }
                                                .fixedSize(horizontal: true, vertical: false)
                                            } else if acc.isActive {
                                                Text("当前 · 0")
                                                    .font(.system(size: 9.5, weight: .semibold, design: .rounded).monospacedDigit())
                                                    .foregroundStyle(Color.agSage)
                                                    .lineLimit(1)
                                            } else {
                                                Text("已录 · 0")
                                                    .font(.system(size: 9.5, weight: .medium, design: .rounded).monospacedDigit())
                                                    .foregroundStyle(.tertiary)
                                                    .lineLimit(1)
                                            }
                                        }
                                        GeometryReader { g in
                                            ZStack(alignment: .leading) {
                                                Capsule().fill(Color.primary.opacity(0.065))
                                                Capsule()
                                                    .fill((acc.isActive && acc.tokens.total == 0 ? Color.agSage : accent).opacity(isSelected ? 0.95 : 0.65))
                                                    .frame(width: max(acc.tokens.total > 0 ? 3 : 0, g.size.width * CGFloat(min(1, max(0, max(acc.costShare, acc.tokenShare))))))
                                            }
                                        }
                                        .frame(height: 2.5)
                                    }
                                    .padding(.horizontal, 4)
                                    .padding(.vertical, 1.5)
                                    .background(isSelected ? Color.primary.opacity(0.07) : Color.clear, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .focusEffectDisabled()
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, isCompactHeight ? 5 : 7)
            .frame(width: 204)

            Divider().opacity(0.30)

            // Right Column: Top Models + Razor-Thin Braun Token Composition Strip
            VStack(alignment: .leading, spacing: isCompactHeight ? 3.5 : 4) {
                HStack {
                    Text("主力模型")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text("牌价折算")
                        .font(.system(size: 9, weight: .medium))
                        .foregroundStyle(.tertiary)
                }

                if report.models.isEmpty {
                    Spacer(minLength: 4)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(spendStore.accountFilter != nil ? "该账号在此时间段暂无本地消耗" : "当前时间段暂无模型消耗")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(.secondary)
                        Text(spendStore.accountFilter != nil ? "账号已识别并纳入本机账本，产生新对话后自动独立累计。" : "可切换右上角时间范围查看历史记录。")
                            .font(.system(size: 9.5))
                            .foregroundStyle(.tertiary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 4)
                } else {
                    ForEach(report.models.prefix(maxRows)) { m in
                        HStack(spacing: 5) {
                            Text(m.displayName)
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Spacer(minLength: 4)
                            if m.isPriced {
                                Text(spendStore.currency.format(m.cost.total))
                                    .font(.system(size: 10.5, weight: .semibold, design: .rounded).monospacedDigit())
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                            } else {
                                Text("\(TokenSpendReport.formatCompactTokens(m.tokens.total)) · 未定价")
                                    .font(.system(size: 9, weight: .medium).monospacedDigit())
                                    .foregroundStyle(.tertiary)
                                    .lineLimit(1)
                            }
                        }
                        .padding(.vertical, 0.5)
                    }

                    Spacer(minLength: 2)

                    tokenCompositionStrip(report.totalTokens)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, isCompactHeight ? 5 : 7)
            .frame(maxWidth: .infinity)
        }
    }

    private func tokenCompositionStrip(_ t: TokenBreakdown) -> some View {
        // Use total (including unclassified) as denominator so partial sources like Hermes never falsely claim 100% output.
        let hasUnclassified = t.unclassified > 0
        let denom = max(Double(hasUnclassified ? t.total : t.classifiedTotal), 1.0)
        let fIn = Double(t.input) / denom
        let fCR = Double(t.cacheRead) / denom
        let fCW = Double(t.cacheWrite) / denom
        let fOut = Double(t.output) / denom
        let fUncl = Double(t.unclassified) / denom

        return VStack(alignment: .leading, spacing: 3.5) {
            GeometryReader { geo in
                let w = max(0, geo.size.width - 4)
                HStack(spacing: 1) {
                    if fCR > 0.005 {
                        Capsule().fill(Color.agSage).frame(width: max(2, w * fCR))
                    }
                    if fCW > 0.005 {
                        Capsule().fill(Color.agTerracotta).frame(width: max(2, w * fCW))
                    }
                    if fIn > 0.005 {
                        Capsule().fill(Color.agSlate).frame(width: max(2, w * fIn))
                    }
                    if fOut > 0.005 {
                        Capsule().fill(Color.agViolet).frame(width: max(2, w * fOut))
                    }
                    if hasUnclassified && fUncl > 0.005 {
                        Capsule().fill(Color.agStone.opacity(0.75)).frame(width: max(2, w * fUncl))
                    }
                }
            }
            .frame(height: 4.5)

            let legendItems: [(title: String, frac: Double, tokens: Int, color: Color)] = {
                var items: [(String, Double, Int, Color)] = []
                if t.cacheRead > 0 || !hasUnclassified { items.append(("缓读", fCR, t.cacheRead, .agSage)) }
                if t.input > 0 || !hasUnclassified { items.append(("输入", fIn, t.input, .agSlate)) }
                if t.cacheWrite > 0 { items.append(("缓写", fCW, t.cacheWrite, .agTerracotta)) }
                if t.output > 0 || items.isEmpty { items.append(("输出", fOut, t.output, .agViolet)) }
                if hasUnclassified && (fUncl >= 0.01 || items.count < 4) {
                    items.append(("未分", fUncl, t.unclassified, .agStone))
                }
                // Cap at 4 legend entries (keeping largest shares) so 218pt right column NEVER truncates to `...`
                if items.count > 4 {
                    items = Array(items.sorted { $0.2 > $1.2 }.prefix(4))
                }
                return items
            }()

            HStack(spacing: 5) {
                ForEach(Array(legendItems.enumerated()), id: \.offset) { _, item in
                    legendDot(item.title, frac: item.frac, tokens: item.tokens, color: item.color)
                }
            }
        }
    }

    private func legendDot(_ title: String, frac: Double, tokens: Int, color: Color) -> some View {
        let rounded = Int((frac * 100).rounded())
        let pctStr = (tokens > 0 && rounded == 0) ? "<1%" : "\(rounded)%"
        return HStack(spacing: 2.5) {
            Circle().fill(color).frame(width: 4.5, height: 4.5)
            Text("\(title) \(pctStr)")
                .font(.system(size: 8.5, weight: .medium).monospacedDigit())
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
    }

    // MARK: Honesty Footer & Placeholders

    private var honestyFooter: some View {
        HStack(spacing: 6) {
            Image(systemName: "checkmark.shield")
                .font(.system(size: 9, weight: .medium))
                .foregroundStyle(Color.agSage)
            Text(honestyFooterText)
                .font(.system(size: 9.5, weight: .medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)

            Spacer(minLength: 4)

            Button {
                onOpenDetailSheet()
            } label: {
                HStack(spacing: 2.5) {
                    Text("详表与校验")
                        .font(.system(size: 9.5, weight: .semibold))
                    Image(systemName: "arrow.up.right")
                        .font(.system(size: 8, weight: .semibold))
                }
                .foregroundStyle(Color.agSlate)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Color.agSlate.opacity(0.10), in: Capsule())
            }
            .buttonStyle(.plain)
            .focusEffectDisabled()
        }
    }

    private var honestyFooterText: String {
        let dropped = report.audit.reduce(0) { $0 + $1.duplicatesDropped + $1.forkReplaysDropped }
        if report.unpricedTokens > 0 {
            return "API 牌价折算 · 全库去重 \(dropped) 条 · 含 \(TokenSpendReport.formatCompactTokens(report.unpricedTokens)) 未定价"
        }
        return "API 牌价折算 · 全库日志已去重 \(dropped) 条"
    }

    private var scanningPlaceholder: some View {
        VStack(spacing: 8) {
            Spacer()
            ProgressView().controlSize(.small)
            Text("正在扫描本地 AI 工具日志并去重核验…")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var emptyPlaceholder: some View {
        VStack(spacing: 7) {
            Spacer()
            Image(systemName: "chart.bar.doc.horizontal")
                .font(.system(size: 22, weight: .light))
                .foregroundStyle(.tertiary)
            Text("当前时间段暂无本地 Token 记录")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)
            Text("自动扫描 Claude Code、Codex、Antigravity、Gemini CLI、OpenCode、Kimi Code 等本地会话日志。")
                .font(.system(size: 10.5))
                .foregroundStyle(.tertiary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 300)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Isolated Menu Bar Chart Section (Hover state never diffs parent popover!)

private struct MenuBarSpendChartSection: View {
    let report: TokenSpendReport
    let span: TokenSpendSpan
    let currency: TokenSpendCurrency
    let clientFilter: TokenSpendClient?
    let isCompactHeight: Bool

    @State private var hoveredDayIndex: Int? = nil
    @State private var hoveredHour: Int? = nil

    private struct ChartBarBucket {
        let startDate: Date
        let endDate: Date
        let dayCount: Int
        let tokens: Int
        let costUSD: Double
        /// Normalized per-day average so trailing partial buckets in `All` mode never show an artificial cliff drop.
        var dailyAvgCostUSD: Double { costUSD / Double(max(1, dayCount)) }
        var dailyAvgTokens: Double { Double(tokens) / Double(max(1, dayCount)) }
    }

    private static func buildDisplayBars(from items: [TokenSpendDayBucket]) -> [ChartBarBucket] {
        guard !items.isEmpty else { return [] }
        if items.count <= 42 {
            return items.map {
                ChartBarBucket(startDate: $0.date, endDate: $0.date, dayCount: 1, tokens: $0.tokens.total, costUSD: $0.cost.total)
            }
        }
        let targetBars = 36
        let groupSize = Int(ceil(Double(items.count) / Double(targetBars)))
        var out: [ChartBarBucket] = []
        out.reserveCapacity(targetBars)
        var i = 0
        while i < items.count {
            let end = min(i + groupSize, items.count)
            let slice = items[i..<end]
            let sumTok = slice.reduce(0) { $0 + $1.tokens.total }
            let sumCost = slice.reduce(0.0) { $0 + $1.cost.total }
            out.append(ChartBarBucket(
                startDate: slice.first!.date,
                endDate: slice.last!.date,
                dayCount: end - i,
                tokens: sumTok,
                costUSD: sumCost
            ))
            i = end
        }
        return out
    }

    var body: some View {
        let bars = (span == .today) ? [] : Self.buildDisplayBars(from: report.days)
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(captionLeft(bars: bars))
                    .font(.system(size: 10, weight: .medium, design: .rounded).monospacedDigit())
                    .foregroundStyle((hoveredDayIndex != nil || hoveredHour != nil) ? .primary : .secondary)
                    .lineLimit(1)

                Spacer()

                Text(peakLabel)
                    .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }

            if span == .today {
                hourlyBars
                    .frame(height: isCompactHeight ? 42 : 48)
            } else {
                dailyBars(bars)
                    .frame(height: isCompactHeight ? 42 : 48)
            }
        }
        .onChange(of: span) { _, _ in
            hoveredDayIndex = nil
            hoveredHour = nil
        }
    }

    private func captionLeft(bars: [ChartBarBucket]) -> String {
        if span == .today {
            if let hr = hoveredHour, hr < report.todayHours.count {
                let b = report.todayHours[hr]
                return String(format: "%02d:00–%02d:59 · %@ · %@", hr, hr,
                              currency.format(b.cost.total),
                              TokenSpendReport.formatCompactTokens(b.tokens.total))
            }
            return "今日 24 小时节奏 · \(report.eventsCount) 次请求"
        }

        if let idx = hoveredDayIndex, idx >= 0, idx < bars.count {
            let b = bars[idx]
            if b.dayCount == 1 {
                return "\(Self.shortDateFormatter.string(from: b.startDate)) · \(currency.format(b.costUSD)) · \(TokenSpendReport.formatCompactTokens(b.tokens))"
            }
            return "\(Self.axisDateFormatter.string(from: b.startDate))–\(Self.axisDateFormatter.string(from: b.endDate)) · 日均 \(currency.format(b.dailyAvgCostUSD)) · 共 \(currency.format(b.costUSD))"
        }
        let divisor = max(1, report.activeDays)
        let avg = report.totalCost.total / Double(divisor)
        let streakText = report.currentStreakDays > 0 ? " · 连续 \(report.currentStreakDays) 天" : ""
        return "活跃日均 \(currency.format(avg))\(streakText)"
    }

    private var peakLabel: String {
        if span == .today {
            let peak = report.todayHours.map(\.cost.total).max() ?? 0
            return peak > 0 ? "峰值 \(currency.format(peak, compact: true))/h" : ""
        }
        let peak = report.days.map(\.cost.total).max() ?? 0
        return peak > 0 ? "峰值 \(currency.format(peak, compact: true))/日" : ""
    }

    private func dailyBars(_ items: [ChartBarBucket]) -> some View {
        let maxAvgCost = items.map(\.dailyAvgCostUSD).max() ?? 0
        let maxVal = max(maxAvgCost, 0.0001)
        let useTokens = maxAvgCost <= 0.0001
        let maxTok = max(items.map(\.dailyAvgTokens).max() ?? 0, 1.0)
        let barColor = clientFilter.map { Color.mineralHex($0.accentHex) } ?? Color.agSlate

        return GeometryReader { geo in
            let count = max(1, items.count)
            let spacing: CGFloat = count <= 10 ? 5.0 : 2.5
            let barW = max(2.0, (geo.size.width - spacing * CGFloat(count - 1)) / CGFloat(count))
            let maxH = geo.size.height - 13

            VStack(spacing: 3) {
                HStack(alignment: .bottom, spacing: spacing) {
                    ForEach(Array(items.enumerated()), id: \.offset) { idx, bar in
                        let val = useTokens ? bar.dailyAvgTokens : bar.dailyAvgCostUSD
                        let frac = useTokens ? (val / maxTok) : (val / maxVal)
                        let h: CGFloat = val > 0 ? max(4.0, CGFloat(frac) * maxH) : 2.0
                        let isHovered = hoveredDayIndex == idx
                        let isLatest = idx == items.count - 1

                        VStack(spacing: 0) {
                            Spacer(minLength: 0)
                            RoundedRectangle(cornerRadius: count <= 10 ? 3.5 : 2.0, style: .continuous)
                                .fill(
                                    val > 0
                                        ? barColor.opacity(isHovered ? 1.0 : (isLatest ? 0.88 : 0.56))
                                        : Color.primary.opacity(0.08)
                                )
                                .frame(width: barW, height: h)
                        }
                        .frame(width: barW, height: maxH)
                        .contentShape(Rectangle())
                        .onHover { inside in
                            hoveredDayIndex = inside ? idx : (hoveredDayIndex == idx ? nil : hoveredDayIndex)
                        }
                    }
                }
                .overlay(alignment: .bottom) {
                    Rectangle().fill(Color.primary.opacity(0.08)).frame(height: 0.5)
                }

                HStack {
                    if let first = items.first {
                        Text(Self.axisDateFormatter.string(from: first.startDate))
                    }
                    Spacer()
                    if items.count >= 7 {
                        Text(Self.axisDateFormatter.string(from: items[items.count / 2].startDate))
                        Spacer()
                    }
                    Text("今天")
                }
                .font(.system(size: 8.5, weight: .medium, design: .monospaced))
                .foregroundStyle(.tertiary)
            }
        }
    }

    private var hourlyBars: some View {
        let items = report.todayHours
        let maxCost = items.map(\.cost.total).max() ?? 0
        let useTokens = maxCost <= 0.0001
        let maxTok = max(Double(items.map(\.tokens.total).max() ?? 0), 1.0)
        let barColor = clientFilter.map { Color.mineralHex($0.accentHex) } ?? Color.agSage

        return GeometryReader { geo in
            let spacing: CGFloat = 2.5
            let barW = max(3.0, (geo.size.width - spacing * 23) / 24.0)
            let maxH = geo.size.height - 13

            VStack(spacing: 3) {
                HStack(alignment: .bottom, spacing: spacing) {
                    ForEach(items) { bucket in
                        let val = useTokens ? Double(bucket.tokens.total) : bucket.cost.total
                        let frac = useTokens ? (val / maxTok) : (val / max(maxCost, 0.0001))
                        let h: CGFloat = val > 0 ? max(4.0, CGFloat(frac) * maxH) : 2.0
                        let isHovered = hoveredHour == bucket.hour

                        VStack(spacing: 0) {
                            Spacer(minLength: 0)
                            RoundedRectangle(cornerRadius: 2.0, style: .continuous)
                                .fill(val > 0 ? barColor.opacity(isHovered ? 1.0 : 0.70) : Color.primary.opacity(0.08))
                                .frame(width: barW, height: h)
                        }
                        .frame(width: barW, height: maxH)
                        .contentShape(Rectangle())
                        .onHover { inside in
                            hoveredHour = inside ? bucket.hour : (hoveredHour == bucket.hour ? nil : hoveredHour)
                        }
                    }
                }
                .overlay(alignment: .bottom) {
                    Rectangle().fill(Color.primary.opacity(0.08)).frame(height: 0.5)
                }

                HStack {
                    Text("00:00")
                    Spacer()
                    Text("06:00")
                    Spacer()
                    Text("12:00")
                    Spacer()
                    Text("18:00")
                    Spacer()
                    Text("23:00")
                }
                .font(.system(size: 8.5, weight: .medium, design: .monospaced))
                .foregroundStyle(.tertiary)
            }
        }
    }

    private static let shortDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MM月dd日"
        return f
    }()

    private static let axisDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MM/dd"
        return f
    }()
}

// MARK: - 2. Spacious Deep-Dive Window / Sheet (Braun Heatmap + Full Models + Accuracy Audit)

struct TokenSpendDetailSheet: View {
    @ObservedObject var spendStore: TokenSpendStore
    var fixedHeight: CGFloat = 580
    var isStandaloneWindow: Bool = false
    let onClose: () -> Void

    @Environment(\.colorScheme) private var colorScheme

    private var report: TokenSpendReport { spendStore.report }

    var body: some View {
        ZStack {
            if isStandaloneWindow {
                VisualEffectBackdrop(material: .underWindowBackground, blendingMode: .behindWindow)
                    .ignoresSafeArea()
            }

            VStack(spacing: 0) {
                // Top Bar
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("本地 Token 花费与统计校验")
                            .font(.system(size: 15, weight: .semibold))
                        Text("本机直读日志 · 按公开 API 牌价折算（非实付账单）")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }

                    Spacer()

                    // Span Picker (`今日 · 7天 · 30天 · All`)
                    HStack(spacing: 2) {
                        ForEach(TokenSpendSpan.allCases) { span in
                            let active = spendStore.selectedSpan == span
                            Button {
                                withAnimation(.easeOut(duration: 0.16)) {
                                    spendStore.selectedSpan = span
                                }
                            } label: {
                                Text(span.compactLabel)
                                    .font(.system(size: 10.5, weight: active ? .semibold : .medium))
                                    .foregroundStyle(active ? .primary : .secondary)
                                    .lineLimit(1)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background {
                                        if active {
                                            Capsule()
                                                .fill(colorScheme == .dark ? Color.white.opacity(0.14) : Color.white.opacity(0.90))
                                                .shadow(color: Color.black.opacity(0.08), radius: 1.5, y: 0.5)
                                        }
                                    }
                            }
                            .buttonStyle(.plain)
                            .focusEffectDisabled()
                        }
                    }
                    .padding(2)
                    .background(Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.055), in: Capsule())
                    .fixedSize(horizontal: true, vertical: false)

                    Button {
                        spendStore.toggleCurrency()
                    } label: {
                        Text(spendStore.currency.rawValue)
                            .font(.system(size: 10, weight: .semibold, design: .monospaced))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Color.primary.opacity(0.07), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .focusEffectDisabled()
                    .help("切换 USD / CNY 显示（按固定参考汇率 1 USD = 7.25 CNY 折算）")

                    Button {
                        spendStore.rescan()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 11, weight: .medium))
                            .frame(width: 24, height: 24)
                            .background(Color.primary.opacity(0.07), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .disabled(spendStore.isScanning)
                    .help("重新扫描本地日志")

                    if !isStandaloneWindow {
                        Button("关闭", action: onClose)
                            .controlSize(.small)
                    }
                }
                .padding(.horizontal, 18)
                .padding(.top, isStandaloneWindow ? 32 : 13)
                .padding(.bottom, 12)

                Divider().opacity(0.35)

                ScrollView(.vertical, showsIndicators: true) {
                    VStack(alignment: .leading, spacing: 11) {
                        if spendStore.clientFilter != nil || spendStore.accountFilter != nil {
                            activeFilterBanner
                        }
                        kpiStrip
                        BraunHeatmapSection(
                            days: report.heatmapDays,
                            currency: spendStore.currency,
                            cardSurface: cardSurface
                        )
                        if !report.accounts.isEmpty {
                            accountBreakdownCard
                        }
                        breakdownSplitCards
                        accuracyAuditCard
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 13)
                }
            }
        }
        .frame(width: 652, height: fixedHeight)
        .onAppear { spendStore.ensureLoaded() }
    }

    private var activeFilterBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: "line.3.horizontal.decrease.circle.fill")
                .font(.system(size: 11))
                .foregroundStyle(Color.agSlate)
            Text("已筛选视图：")
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(.secondary)
            if let cf = spendStore.clientFilter {
                Button {
                    withAnimation(.easeOut(duration: 0.15)) { spendStore.clientFilter = nil }
                } label: {
                    HStack(spacing: 4) {
                        Circle().fill(Color.mineralHex(cf.accentHex)).frame(width: 6, height: 6)
                        Text(cf.displayName)
                        Image(systemName: "xmark").font(.system(size: 8, weight: .bold))
                    }
                    .font(.system(size: 10, weight: .semibold))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2.5)
                    .background(Color.primary.opacity(0.08), in: Capsule())
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()
            }
            if let ak = spendStore.accountFilter,
               let acc = report.accounts.first(where: { $0.accountKey == ak }) {
                Button {
                    withAnimation(.easeOut(duration: 0.15)) { spendStore.accountFilter = nil }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "person.crop.circle").font(.system(size: 9))
                        Text(acc.displayLabel)
                        Image(systemName: "xmark").font(.system(size: 8, weight: .bold))
                    }
                    .font(.system(size: 10, weight: .semibold))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2.5)
                    .background(Color.primary.opacity(0.08), in: Capsule())
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()
            }
            Spacer()
            if report.unfilteredSpanTotalTokens > report.totalTokens.total {
                Text("全部账号\(spendStore.selectedSpan.compactLabel)总账：\(spendStore.currency.format(report.unfilteredSpanTotalCostUSD))（\(TokenSpendReport.formatCompactTokens(report.unfilteredSpanTotalTokens))）")
                    .font(.system(size: 10, weight: .medium, design: .rounded).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Button("查看全部") {
                withAnimation(.easeOut(duration: 0.15)) {
                    spendStore.clientFilter = nil
                    spendStore.accountFilter = nil
                }
            }
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(Color.agSlate)
            .buttonStyle(.plain)
            .focusEffectDisabled()
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 6)
        .background(cardSurface, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }

    private var kpiStrip: some View {
        let promptCost = report.totalCost.input + report.totalCost.cacheWrite + report.totalCost.cacheRead
        let yiText = TokenSpendReport.formatChineseYi(report.totalTokens.total)
        let tokSub = yiText.map { "\($0) · \(report.eventsCount) 次去重请求" } ?? "\(report.eventsCount) 次去重后请求"
        return HStack(spacing: 9) {
            kpiTile(
                title: "折算花费（\(spendStore.selectedSpan.compactLabel)）",
                value: spendStore.currency.format(report.totalCost.total),
                sub: "提示词 \(spendStore.currency.format(promptCost, compact: true)) · 输出 \(spendStore.currency.format(report.totalCost.output, compact: true))",
                tint: .agSlate
            )
            kpiTile(
                title: "有效 Token",
                value: TokenSpendReport.formatCompactTokens(report.totalTokens.total),
                sub: tokSub,
                tint: .primary
            )
            kpiTile(
                title: "Prompt 缓存",
                value: report.totalTokens.cacheHitRatio.map { "\(Int(($0 * 100).rounded()))%" } ?? "—",
                sub: report.totalCost.cacheSavings > 0.01 ? "已省 \(spendStore.currency.format(report.totalCost.cacheSavings, compact: true))" : "无缓存字段",
                tint: .agSage
            )
            kpiTile(
                title: "活跃节奏",
                value: "\(report.activeDays) 天",
                sub: report.currentStreakDays > 0 ? "当前连续 \(report.currentStreakDays) 天" : "扫描耗时 \(report.scanDurationMs)ms",
                tint: .agTerracotta
            )
        }
    }

    // MARK: Multi-Account Breakdown Card

    private var accountBreakdownCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "person.2.fill")
                    .font(.system(size: 10.5))
                    .foregroundStyle(Color.agSlate)
                Text("多账号分类统计")
                    .font(.system(size: 11.5, weight: .semibold))
                Text("同号去重 · 跨号累计 · 切换不丢")
                    .font(.system(size: 9.5))
                    .foregroundStyle(.tertiary)
                Spacer()
                Text("\(report.accounts.count) 个账号")
                    .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(.secondary)
            }

            LazyVGrid(
                columns: [
                    GridItem(.flexible(), spacing: 8),
                    GridItem(.flexible(), spacing: 8)
                ],
                spacing: 6
            ) {
                ForEach(report.accounts) { acc in
                    accountGridCell(acc)
                }
            }
        }
        .padding(12)
        .background(cardSurface, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.7)
        )
    }

    private func accountGridCell(_ acc: TokenSpendAccountSummary) -> some View {
        let isSelected = spendStore.accountFilter == acc.accountKey
        let accent = Color.mineralHex(acc.client.accentHex)
        let zeroColor: Color = acc.isActive ? Color.agSage : Color.secondary
        let cardFill: Color = isSelected
            ? accent.opacity(colorScheme == .dark ? 0.18 : 0.10)
            : Color.primary.opacity(colorScheme == .dark ? 0.035 : 0.025)
        let strokeColor: Color = isSelected ? accent.opacity(0.55) : Color.primary.opacity(0.06)

        return Button {
            withAnimation(.easeOut(duration: 0.15)) {
                spendStore.accountFilter = isSelected ? nil : acc.accountKey
            }
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 5) {
                    Circle().fill(accent).frame(width: 6, height: 6)
                    Text(acc.client.shortName)
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(accent)
                        .padding(.horizontal, 4.5)
                        .padding(.vertical, 1)
                        .background(accent.opacity(0.12), in: Capsule())
                    Text(acc.displayLabel)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if acc.isActive {
                        Text("当前")
                            .font(.system(size: 8.5, weight: .semibold))
                            .foregroundStyle(Color.agSage)
                            .padding(.horizontal, 4.5)
                            .padding(.vertical, 1)
                            .background(Color.agSage.opacity(colorScheme == .dark ? 0.20 : 0.13), in: Capsule())
                            .help("当前活跃登录账号")
                    }
                    Spacer(minLength: 2)
                }

                HStack(spacing: 6) {
                    if acc.tokens.total > 0 {
                        Text(TokenSpendReport.formatCompactTokens(acc.tokens.total))
                            .font(.system(size: 10.5, weight: .bold, design: .rounded).monospacedDigit())
                            .foregroundStyle(.primary)
                    } else {
                        Text("0")
                            .font(.system(size: 10.5, weight: .bold, design: .rounded).monospacedDigit())
                            .foregroundStyle(zeroColor)
                        Text(acc.isActive ? "当前登录 · 暂无消耗" : "已记录 · 暂无消耗")
                            .font(.system(size: 9, weight: .medium))
                            .foregroundStyle(zeroColor.opacity(acc.isActive ? 1.0 : 0.72))
                    }
                    if let yi = TokenSpendReport.formatChineseYi(acc.tokens.total) {
                        Text(yi)
                            .font(.system(size: 9, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                    if let plan = acc.planTier, !plan.isEmpty, plan.lowercased() != "free" {
                        Text(plan)
                            .font(.system(size: 8.5, weight: .medium))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer()
                    if acc.cost.total > 0.001 {
                        Text(spendStore.currency.format(acc.cost.total))
                            .font(.system(size: 10, weight: .semibold, design: .rounded).monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }

                GeometryReader { g in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.primary.opacity(0.06))
                        Capsule()
                            .fill(accent.opacity(isSelected ? 0.95 : 0.72))
                            .frame(width: max(acc.tokens.total > 0 ? 3 : 0, g.size.width * CGFloat(min(1, max(0, acc.tokenShare)))))
                    }
                }
                .frame(height: 2.5)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 7)
            .background(cardFill, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(strokeColor, lineWidth: isSelected ? 1.0 : 0.6)
            )
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
    }

    private func kpiTile(title: String, value: String, sub: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 3.5) {
            Text(title)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Text(value)
                .font(.system(size: 18, weight: .bold, design: .rounded).monospacedDigit())
                .foregroundStyle(tint)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Text(sub)
                .font(.system(size: 9.5, weight: .medium).monospacedDigit())
                .foregroundStyle(.tertiary)
                .lineLimit(1)
                .minimumScaleFactor(0.82)
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(cardSurface, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.7)
        )
    }

    // MARK: Breakdown Cards

    private var breakdownSplitCards: some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 8) {
                Text("工具消耗排行")
                    .font(.system(size: 11.5, weight: .semibold))
                ForEach(report.clients) { c in
                    let isSelected = spendStore.clientFilter == c.client
                    let accent = Color.mineralHex(c.client.accentHex)
                    Button {
                        withAnimation(.easeOut(duration: 0.15)) {
                            spendStore.clientFilter = isSelected ? nil : c.client
                        }
                    } label: {
                        VStack(spacing: 3) {
                            HStack(spacing: 6) {
                                Circle().fill(accent).frame(width: 6.5, height: 6.5)
                                Text(c.client.displayName)
                                    .font(.system(size: 11, weight: isSelected ? .semibold : .medium))
                                Spacer()
                                Text(TokenSpendReport.formatCompactTokens(c.tokens.total))
                                    .font(.system(size: 10, design: .monospaced))
                                    .foregroundStyle(.secondary)
                                Text(c.cost.total > 0.001 ? spendStore.currency.format(c.cost.total) : "—")
                                    .font(.system(size: 11, weight: .semibold, design: .rounded).monospacedDigit())
                                    .foregroundStyle(c.cost.total > 0.001 ? .primary : .tertiary)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.82)
                                    .frame(minWidth: 62, alignment: .trailing)
                            }
                            GeometryReader { g in
                                ZStack(alignment: .leading) {
                                    Capsule().fill(Color.primary.opacity(0.06))
                                    Capsule().fill(accent.opacity(isSelected ? 0.95 : 0.75))
                                        .frame(width: max(3, g.size.width * CGFloat(min(1, max(0, max(c.costShare, c.tokenShare))))))
                                }
                            }
                            .frame(height: 3)
                        }
                        .padding(.horizontal, 4)
                        .padding(.vertical, 2)
                        .background(isSelected ? accent.opacity(0.10) : Color.clear, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .focusEffectDisabled()
                }
                Spacer(minLength: 0)
            }
            .padding(12)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(cardSurface, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.7))

            VStack(alignment: .leading, spacing: 8) {
                Text("模型消耗排行")
                    .font(.system(size: 11.5, weight: .semibold))
                ForEach(report.models.prefix(8)) { m in
                    HStack(spacing: 6) {
                        Text(m.displayName)
                            .font(.system(size: 11, weight: .medium))
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer()
                        Text(TokenSpendReport.formatCompactTokens(m.tokens.total))
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(.secondary)
                        Text(m.isPriced ? spendStore.currency.format(m.cost.total) : "未定价")
                            .font(.system(size: 11, weight: .semibold, design: .rounded).monospacedDigit())
                            .foregroundStyle(m.isPriced ? .primary : .tertiary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.82)
                            .frame(minWidth: 62, alignment: .trailing)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(12)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(cardSurface, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.7))
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: Transparent Accuracy & Deduplication Audit Card

    private var accuracyAuditCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Image(systemName: "checkmark.seal.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(Color.agSage)
                Text("统计校验与去重审计（全量历史扫描）")
                    .font(.system(size: 11.5, weight: .semibold))
                Spacer()
                Text("耗时 \(report.scanDurationMs)ms")
                    .font(.system(size: 9.5, design: .monospaced))
                    .foregroundStyle(.tertiary)
            }

            HStack(spacing: 6) {
                Text("数据源").frame(width: 106, alignment: .leading)
                Text("文件").frame(width: 44, alignment: .trailing)
                Text("有效轮次").frame(width: 58, alignment: .trailing)
                Text("已去重/回放").frame(width: 72, alignment: .trailing)
                Text("Token").frame(width: 66, alignment: .trailing)
                Text("全期折算").frame(width: 78, alignment: .trailing)
                Spacer()
                Text("说明").frame(alignment: .trailing)
            }
            .font(.system(size: 9.5, weight: .semibold))
            .foregroundStyle(.secondary)

            Divider().opacity(0.3)

            ForEach(report.audit) { entry in
                HStack(spacing: 6) {
                    HStack(spacing: 4) {
                        Circle().fill(Color.mineralHex(entry.client.accentHex)).frame(width: 5.5, height: 5.5)
                        Text(entry.client.displayName).lineLimit(1)
                    }
                    .frame(width: 106, alignment: .leading)

                    Text("\(entry.filesScanned)").frame(width: 44, alignment: .trailing)
                    Text("\(entry.countedEvents)").frame(width: 58, alignment: .trailing)
                    let dropped = entry.duplicatesDropped + entry.forkReplaysDropped
                    Text(dropped > 0 ? "-\(dropped)" : "0")
                        .foregroundStyle(dropped > 0 ? Color.agTerracotta : .secondary)
                        .frame(width: 72, alignment: .trailing)
                    Text(TokenSpendReport.formatCompactTokens(entry.totalTokens))
                        .frame(width: 66, alignment: .trailing)
                    Text(entry.costUSD > 0 ? spendStore.currency.format(entry.costUSD) : "未定价")
                        .foregroundStyle(entry.costUSD > 0 ? .primary : .tertiary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                        .frame(width: 78, alignment: .trailing)
                    Spacer()
                    Text(auditBadgeNote(entry))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
                .font(.system(size: 10, design: .monospaced))
            }
        }
        .padding(13)
        .background(cardSurface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.7)
        )
    }

    private func auditBadgeNote(_ e: TokenSpendAuditEntry) -> String {
        if e.compressedDecoded > 0 { return "含 \(e.compressedDecoded) 个 .zst" }
        if let n = e.note { return n }
        if e.unpricedTokens > 0 { return "含未定价" }
        return "完整核验"
    }

    private var cardSurface: Color {
        colorScheme == .dark ? Color.white.opacity(0.055) : Color.black.opacity(0.032)
    }
}

// MARK: - Isolated 16-Week Braun Heatmap Section (Hover never re-renders KPI / Audit tables!)

private struct BraunHeatmapSection: View {
    let days: [TokenSpendDayBucket]
    let currency: TokenSpendCurrency
    let cardSurface: Color

    @State private var hoveredDay: TokenSpendDayBucket? = nil
    @State private var cachedWeeks: [[(bucket: TokenSpendDayBucket, level: Int)]] = []
    @Environment(\.colorScheme) private var colorScheme

    private static func computeGrid(from days: [TokenSpendDayBucket]) -> [[(bucket: TokenSpendDayBucket, level: Int)]] {
        let nonZeroVals = days
            .map { $0.cost.total > 0 ? $0.cost.total : Double($0.tokens.total) / 1_000_000.0 }
            .filter { $0 > 0 }
            .sorted()
        let p25 = nonZeroVals.isEmpty ? 0.0 : nonZeroVals[nonZeroVals.count / 4]
        let p55 = nonZeroVals.isEmpty ? 0.0 : nonZeroVals[(nonZeroVals.count * 55) / 100]
        let p85 = nonZeroVals.isEmpty ? 0.0 : nonZeroVals[(nonZeroVals.count * 85) / 100]

        func level(_ val: Double) -> Int {
            guard val > 0 else { return 0 }
            if val <= p25 { return 1 }
            if val <= p55 { return 2 }
            if val <= p85 { return 3 }
            return 4
        }

        return stride(from: 0, to: days.count, by: 7).map { idx in
            days[idx..<min(idx + 7, days.count)].map { b in
                let raw = b.cost.total > 0 ? b.cost.total : Double(b.tokens.total) / 1_000_000.0
                return (b, level(raw))
            }
        }
    }

    private func cellColor(_ level: Int) -> Color {
        switch level {
        case 0: return Color.primary.opacity(colorScheme == .dark ? 0.06 : 0.055)
        case 1: return Color.agSage.opacity(colorScheme == .dark ? 0.24 : 0.22)
        case 2: return Color.agSage.opacity(colorScheme == .dark ? 0.46 : 0.44)
        case 3: return Color.agSage.opacity(colorScheme == .dark ? 0.74 : 0.72)
        default: return Color.agSage.opacity(1.0)
        }
    }

    var body: some View {
        let weeks = cachedWeeks.isEmpty ? Self.computeGrid(from: days) : cachedWeeks
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text("近 16 周消耗密度（Braun 分位点阵）")
                    .font(.system(size: 11.5, weight: .semibold))
                Spacer()
                if let hd = hoveredDay {
                    Text("\(Self.dayFmt.string(from: hd.date)) · \(currency.format(hd.cost.total)) · \(TokenSpendReport.formatCompactTokens(hd.tokens.total))")
                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                        .foregroundStyle(.primary)
                } else {
                    HStack(spacing: 4) {
                        Text("低")
                            .font(.system(size: 9))
                            .foregroundStyle(.tertiary)
                        ForEach(0..<5, id: \.self) { lvl in
                            RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                                .fill(cellColor(lvl))
                                .frame(width: 9, height: 9)
                        }
                        Text("高")
                            .font(.system(size: 9))
                            .foregroundStyle(.tertiary)
                    }
                }
            }

            HStack(spacing: 4) {
                ForEach(Array(weeks.enumerated()), id: \.offset) { _, week in
                    VStack(spacing: 3.5) {
                        ForEach(week, id: \.bucket.id) { cell in
                            let isHovered = hoveredDay?.date == cell.bucket.date
                            RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                                .fill(cellColor(cell.level))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                                        .strokeBorder(isHovered ? Color.primary.opacity(0.65) : Color.clear, lineWidth: 1)
                                )
                                .frame(maxWidth: .infinity)
                                .frame(height: 9.5)
                                .onHover { inside in
                                    hoveredDay = inside ? cell.bucket : (hoveredDay?.date == cell.bucket.date ? nil : hoveredDay)
                                }
                        }
                    }
                }
            }

            HStack {
                Text("16 周前")
                Spacer()
                Text("8 周前")
                Spacer()
                Text("今天")
            }
            .font(.system(size: 8.5, weight: .medium, design: .monospaced))
            .foregroundStyle(.tertiary)
        }
        .padding(11)
        .background(cardSurface, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.7)
        )
        .onAppear { cachedWeeks = Self.computeGrid(from: days) }
        .onChange(of: days) { _, newDays in
            cachedWeeks = Self.computeGrid(from: newDays)
            hoveredDay = nil
        }
    }

    private static let dayFmt: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()
}
