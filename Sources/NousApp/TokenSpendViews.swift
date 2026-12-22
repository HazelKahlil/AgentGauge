import NousCore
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

/// Keep adjacent targets contiguous, including the inset around the selected
/// capsule. A span change should not animate the entire report hierarchy.
private struct SpendSpanPicker: View {
    @Binding var selection: TokenSpendSpan
    let compact: Bool
    @ObservedObject private var langStore = AppLanguageStore.shared
    @Environment(\.colorScheme) private var colorScheme

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let spans = TokenSpendSpan.allCases
        let index = spans.firstIndex(of: selection) ?? 0
        let width: CGFloat = compact ? 30 : 41
        let height: CGFloat = compact ? 23 : 26

        HStack(spacing: 0) {
            ForEach(spans) { span in
                let active = selection == span
                Text(span.compactLabel)
                    .font(.system(size: compact ? 9 : 10.5, weight: active ? .semibold : .medium))
                    .foregroundStyle(active ? .primary : .secondary)
                    .lineLimit(1)
                    .frame(width: width, height: height)
            }
        }
        .accessibilityHidden(true)
        .background(alignment: .leading) {
            Capsule()
                .fill(Color.white.opacity(colorScheme == .dark ? 0.14 : 0.90))
                .shadow(color: Color.black.opacity(0.08), radius: 1.5, y: 0.5)
                .padding(.horizontal, compact ? 1 : 1.5)
                .padding(.vertical, 2)
                .frame(width: width, height: height)
                .offset(x: CGFloat(index) * width)
                .animation(GaugeMotion.selection(reduceMotion), value: index)
        }
        .background(Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.055), in: Capsule())
        .overlay {
            PressSegments(titles: spans.map(\.compactLabel), selected: selection.compactLabel) { i in
                if selection != spans[i] { selection = spans[i] }
            }
        }
        .fixedSize()
    }
}

private struct SpendDetailLink<Label: View>: View {
    let action: () -> Void
    @ViewBuilder let label: () -> Label
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            label()
                .contentShape(Rectangle())
                .opacity(hovering ? 0.80 : 1)
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .onHover { hovering = $0 }
        .accessibilityHint("打开 Token 花费详表与校验")
    }
}

// MARK: - 1. Menu Bar Popover Token Spend Tab (448 x 302pt / 270pt Harmony)

struct MenuBarTokenSpendView: View {
    @ObservedObject var spendStore: TokenSpendStore
    var isCompactHeight: Bool = false
    let onOpenDetailSheet: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var leftBreakdownMode: LeftBreakdownMode = .clients

    private enum LeftBreakdownMode: String {
        case clients
        case accounts
    }

    private var report: TokenSpendReport { spendStore.report }
    private var hideReport: Bool {
        (spendStore.isPreparingReport && !spendStore.isSwitchingSpan)
            || (spendStore.isScanning && !spendStore.hasScannedOnce)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            headerBand
                .padding(.horizontal, 13)
                .padding(.top, isCompactHeight ? 8 : 10)
                .padding(.bottom, isCompactHeight ? 5 : 7)

            if spendStore.isPreparingReport && !spendStore.isSwitchingSpan {
                ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if spendStore.isScanning && !spendStore.hasScannedOnce {
                scanningPlaceholder
            } else if report.isEmpty && spendStore.accountFilter == nil && spendStore.clientFilter == nil && report.accounts.isEmpty {
                emptyPlaceholder
            } else {
                SpendDetailLink(action: onOpenDetailSheet) {
                    MenuBarSpendChartSection(
                        report: report,
                        currency: spendStore.currency,
                        isCompactHeight: isCompactHeight
                    )
                }
                .accessibilityLabel("查看花费趋势与明细")
                .padding(.horizontal, 13)
                .padding(.bottom, isCompactHeight ? 5 : 7)

                Divider().opacity(0.32)

                splitBreakdownBand
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            Divider().opacity(0.28)
            honestyFooter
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
                    SpendDetailLink(action: onOpenDetailSheet) {
                        Text(spendStore.currency.format(report.totalCost.total))
                            .font(.system(size: 20.5, weight: .bold, design: .rounded).monospacedDigit())
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.78)
                            .contentTransition(.numericText())
                            .animation(GaugeMotion.value(reduceMotion), value: report.span)
                    }
                    .layoutPriority(1)
                    .help("打开 Token 花费详表与校验")

                    Button {
                        spendStore.toggleCurrency()
                    } label: {
                        Text(spendStore.currency.rawValue)
                            .font(.system(size: 9, weight: .semibold, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1.5)
                            .background(Color.primary.opacity(0.065), in: Capsule())
                            .frame(minHeight: 20)
                            .contentShape(Rectangle())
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
                .opacity(hideReport ? 0 : 1)
                .allowsHitTesting(!hideReport)
                .accessibilityHidden(hideReport)

                Spacer(minLength: 4)

                SpendSpanPicker(selection: $spendStore.selectedSpan, compact: true)
            }

            // Full-width sub-header row so active client + account filter pills + `总账` readout never get squeezed by the period capsule
            HStack(spacing: 5) {
                let hasActiveFilter = (spendStore.clientFilter != nil || spendStore.accountFilter != nil)
                let yiHint = TokenSpendReport.formatChineseYi(report.totalTokens.total).map { " (\($0))" } ?? ""
                let tokSuffix = hasActiveFilter ? "" : " tokens"
                SpendDetailLink(action: onOpenDetailSheet) {
                    Text("\(TokenSpendReport.formatCompactTokens(report.totalTokens.total))\(yiHint)\(tokSuffix)")
                        .font(.system(size: 10.5, weight: .medium, design: .rounded).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                        .frame(minHeight: 16)
                        .contentTransition(.numericText())
                        .animation(GaugeMotion.value(reduceMotion), value: report.span)
                }
                .help("打开 Token 花费详表与校验")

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
                        spendStore.clientFilter = nil
                    } label: {
                        HStack(spacing: 3) {
                            Circle()
                                .fill(Color.mineralHex(filter.accentHex))
                                .frame(width: 5, height: 5)
                            Text(filter.shortName)
                                .font(NousType.label(filter.shortName, size: 9.5, weight: .semibold))
                                .lineLimit(1)
                            Image(systemName: "xmark")
                                .font(.system(size: 7.5, weight: .bold))
                        }
                        .foregroundStyle(.primary)
                        .padding(.horizontal, 5.5)
                        .padding(.vertical, 1.5)
                        .background(Color.primary.opacity(0.08), in: Capsule())
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .focusEffectDisabled()
                    .fixedSize(horizontal: true, vertical: false)
                }

                if let accKey = spendStore.accountFilter,
                   let acc = report.accounts.first(where: { $0.accountKey == accKey }) {
                    Button {
                        spendStore.accountFilter = nil
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: "person.crop.circle")
                                .font(.system(size: 8.5, weight: .semibold))
                            PrivateAccountText(acc.displayLabel)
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
                        .contentShape(Rectangle())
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
                        .help("本机全部账号在「\(report.span.fullLabel)」内的合并总花费（旧账号永久保留 + 新账号累加）")
                }

                Spacer(minLength: 0)
            }
            .opacity(hideReport ? 0 : 1)
            .allowsHitTesting(!hideReport)
            .accessibilityHidden(hideReport)
        }
    }

    // MARK: Split Breakdown Band (Clients | Models + Braun Composition Strip)

    private var splitBreakdownBand: some View {
        let maxRows = isCompactHeight ? 3 : 4
        return HStack(spacing: 0) {
            // Left Column: Top Local Tools OR Multi-Account Breakdown (click to filter)
            VStack(alignment: .leading, spacing: isCompactHeight ? 3.5 : 4) {
                HStack(spacing: 4) {
                    HStack(spacing: 0) {
                        ForEach([(LeftBreakdownMode.clients, "按工具"), (LeftBreakdownMode.accounts, "按账号")], id: \.0.rawValue) { mode, label in
                            let selected = leftBreakdownMode == mode
                            Button {
                                withAnimation(GaugeMotion.selection(reduceMotion)) {
                                    leftBreakdownMode = mode
                                }
                            } label: {
                                Text(label)
                                    .font(.system(size: 9, weight: selected ? .semibold : .medium))
                                    .foregroundStyle(selected ? .primary : .secondary)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1.5)
                                    .background(selected ? Color.primary.opacity(0.09) : Color.clear, in: Capsule())
                                    .frame(minHeight: 18)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .focusEffectDisabled()
                            .accessibilityAddTraits(selected ? .isSelected : [])
                        }
                    }
                    Spacer()
                    let countLabel = leftBreakdownMode == .clients ? "\(report.clients.count) 项" : "\(report.accounts.count) 号"
                    Text(countLabel)
                        .font(.system(size: 9, weight: .medium, design: .monospaced))
                        .foregroundStyle(.tertiary)
                }

                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 0) {
                        if leftBreakdownMode == .clients {
                            ForEach(report.clients) { item in
                                let isSelected = spendStore.clientFilter == item.client
                                let accent = Color.mineralHex(item.client.accentHex)
                                Button {
                                    spendStore.clientFilter = isSelected ? nil : item.client
                                } label: {
                                    VStack(spacing: 2) {
                                        HStack(spacing: 5) {
                                            Circle()
                                                .fill(accent)
                                                .frame(width: 5.5, height: 5.5)
                                            Text(item.client.shortName)
                                                .font(NousType.label(item.client.shortName, size: 10.5, weight: isSelected ? .semibold : .medium))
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
                                                    .animation(GaugeMotion.value(reduceMotion), value: report.span)
                                            }
                                        }
                                        .frame(height: 2.5)
                                    }
                                    .padding(.horizontal, 4)
                                    .padding(.vertical, 1.5)
                                    .background(isSelected ? Color.primary.opacity(0.07) : Color.clear, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                                    .padding(.vertical, isCompactHeight ? 1.75 : 2)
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
                                    spendStore.accountFilter = isSelected ? nil : acc.accountKey
                                } label: {
                                    VStack(spacing: 2) {
                                        HStack(spacing: 4.5) {
                                            Circle()
                                                .fill(accent)
                                                .frame(width: 5.5, height: 5.5)
                                            PrivateAccountText(acc.displayLabel, compact: true)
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
                                                    .animation(GaugeMotion.value(reduceMotion), value: report.span)
                                            }
                                        }
                                        .frame(height: 2.5)
                                    }
                                    .padding(.horizontal, 4)
                                    .padding(.vertical, 1.5)
                                    .background(isSelected ? Color.primary.opacity(0.07) : Color.clear, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                                    .padding(.vertical, isCompactHeight ? 1.75 : 2)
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
                                .font(NousType.label(m.displayName, size: 10.5, weight: .medium))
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
                        .animation(GaugeMotion.value(reduceMotion), value: report.span)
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
        SpendDetailLink(action: onOpenDetailSheet) {
            HStack(spacing: 6) {
                Image(systemName: "checkmark.shield")
                    .font(.system(size: 9, weight: .medium))
                    .foregroundStyle(Color.agSage)
                Text(honestyFooterText)
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)

                Spacer(minLength: 4)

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
            .padding(.horizontal, 13)
            .frame(maxWidth: .infinity)
            .frame(height: 25)
        }
    }

    private var honestyFooterText: String {
        if spendStore.isSwitchingSpan {
            return "当前显示\(report.span.fullLabel) · 汇总\(spendStore.selectedSpan.compactLabel)…"
        }
        if hideReport {
            return "正在汇总本地记录…"
        }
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

struct SpendBarGrid {
    let width: CGFloat
    let count: Int
    private var spacing: CGFloat { count <= 10 ? 5 : 2.5 }
    var pitch: CGFloat { (width + spacing) / CGFloat(max(count, 1)) }
    var barWidth: CGFloat { max(0, pitch - spacing) }

    func index(at x: CGFloat) -> Int? {
        guard count > 0, x >= 0, x < width else { return nil }
        return min(count - 1, Int((x + spacing / 2) / pitch))
    }
}

private struct MenuBarSpendChartSection: View {
    let report: TokenSpendReport
    private var span: TokenSpendSpan { report.span }
    let currency: TokenSpendCurrency
    let isCompactHeight: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hoveredBar: Int?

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
                    .foregroundStyle((hoveredBar != nil) ? .primary : .secondary)
                    .lineLimit(1)

                Spacer()

                Text(peakLabel)
                    .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }

            barPlot(bars)
                .frame(height: isCompactHeight ? 42 : 48)
        }
        .onChange(of: span) { hoveredBar = nil }
    }

    private func captionLeft(bars: [ChartBarBucket]) -> String {
        if span == .today {
            if let hr = hoveredBar, hr < report.todayHours.count {
                let b = report.todayHours[hr]
                return String(format: "%02d:00–%02d:59 · %@ · %@", hr, hr,
                              currency.format(b.cost.total),
                              TokenSpendReport.formatCompactTokens(b.tokens.total))
            }
            return "今日 24 小时节奏 · \(report.eventsCount) 次请求"
        }

        if let idx = hoveredBar, idx >= 0, idx < bars.count {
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

    /// Only the plot changes identity when the time scale changes. One hover
    /// surface stays put while the old and new sets of bars crossfade.
    private func barPlot(_ bars: [ChartBarBucket]) -> some View {
        let hourly = span == .today
        let costs = hourly ? report.todayHours.map(\.cost.total) : bars.map(\.dailyAvgCostUSD)
        let useTokens = (costs.max() ?? 0) <= 0.0001
        let values = useTokens
            ? (hourly ? report.todayHours.map { Double($0.tokens.total) } : bars.map(\.dailyAvgTokens))
            : costs
        let peak = max(values.max() ?? 0, useTokens ? 1 : 0.0001)
        let color = report.clientFilter.map { Color.mineralHex($0.accentHex) } ?? (hourly ? .agSage : .agSlate)
        let hover = hoveredBar
        let motion = GaugeMotion.value(reduceMotion)
        return VStack(spacing: 3) {
            GeometryReader { proxy in
                let grid = SpendBarGrid(width: proxy.size.width, count: values.count)
                ZStack {
                    Canvas { context, size in
                        for (index, value) in values.enumerated() {
                            let height = value > 0 ? max(4, size.height * value / peak) : 2
                            let rect = CGRect(x: CGFloat(index) * grid.pitch, y: size.height - height,
                                              width: grid.barWidth, height: height)
                            let opacity = hourly ? 0.70 : (index == values.count - 1 ? 0.88 : 0.56)
                            let fill = value > 0 ? color.opacity(hover == index ? 1 : opacity) : Color.primary.opacity(0.08)
                            context.fill(Path(roundedRect: rect, cornerRadius: values.count <= 10 ? 3.5 : 2),
                                         with: .color(fill))
                        }
                    }
                    .id(span)
                    .transition(reduceMotion ? .identity : .opacity.combined(with: .offset(y: 3)))
                }
                .clipped()
                .animation(motion, value: span)
                .overlay(alignment: .bottom) {
                    Rectangle().fill(Color.primary.opacity(0.08)).frame(height: 0.5)
                }
                .contentShape(Rectangle())
                .onContinuousHover { phase in
                    let next: Int?
                    switch phase {
                    case .active(let point): next = grid.index(at: point.x)
                    case .ended: next = nil
                    }
                    if next != hoveredBar { hoveredBar = next }
                }
            }
            HStack {
                if hourly {
                    Text("00:00")
                    Spacer()
                    Text("06:00")
                    Spacer()
                    Text("12:00")
                    Spacer()
                    Text("18:00")
                    Spacer()
                    Text("23:00")
                } else {
                    if let first = bars.first { Text(Self.axisDateFormatter.string(from: first.startDate)) }
                    Spacer()
                    if bars.count >= 7 {
                        Text(Self.axisDateFormatter.string(from: bars[bars.count / 2].startDate))
                        Spacer()
                    }
                    Text("今天")
                }
            }
            .frame(height: 10)
            .font(.system(size: 8.5, weight: .medium, design: .monospaced))
            .foregroundStyle(.tertiary)
            .contentTransition(.opacity)
            .animation(motion, value: span)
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

private struct SpendSubtlePressStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.76 : 1.0)
            .animation(GaugeMotion.press(reduceMotion), value: configuration.isPressed)
    }
}

private struct SpendShareBar: View {
    let share: Double
    let hasPositiveValue: Bool
    let trackColor: Color
    let fillColor: Color

    var body: some View {
        Canvas { context, size in
            let radius = size.height * 0.5
            let trackRect = CGRect(origin: .zero, size: size)
            context.fill(Path(roundedRect: trackRect, cornerRadius: radius), with: .color(trackColor))
            let clamped = min(1, max(0, share))
            let fillWidth = hasPositiveValue ? max(3, size.width * CGFloat(clamped)) : 0
            if fillWidth > 0 {
                let rect = CGRect(x: 0, y: 0, width: min(size.width, fillWidth), height: size.height)
                context.fill(Path(roundedRect: rect, cornerRadius: radius), with: .color(fillColor))
            }
        }
        .frame(height: 2.5)
        .accessibilityHidden(true)
    }
}

private struct AccountSummaryCellContent: View, Equatable {
    let acc: TokenSpendAccountSummary
    let isSelected: Bool
    let currency: TokenSpendCurrency
    let isDark: Bool

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.acc.client == rhs.acc.client
            && lhs.acc.accountKey == rhs.acc.accountKey
            && lhs.acc.isActive == rhs.acc.isActive
            && lhs.acc.tokens.total == rhs.acc.tokens.total
            && lhs.acc.cost.total == rhs.acc.cost.total
            && lhs.acc.tokenShare == rhs.acc.tokenShare
            && lhs.acc.planTier == rhs.acc.planTier
            && lhs.acc.displayLabel == rhs.acc.displayLabel
            && lhs.isSelected == rhs.isSelected
            && lhs.currency == rhs.currency
            && lhs.isDark == rhs.isDark
    }

    var body: some View {
        let accent = Color.mineralHex(acc.client.accentHex)
        let zeroColor: Color = acc.isActive ? Color.agSage : Color.secondary
        let cardFill: Color = isSelected
            ? accent.opacity(isDark ? 0.18 : 0.10)
            : Color.primary.opacity(isDark ? 0.04 : 0.025)
        let strokeColor: Color = isSelected
            ? accent.opacity(0.55)
            : Color.primary.opacity(isDark ? 0.08 : 0.06)

        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 5) {
                Circle()
                    .fill(accent)
                    .frame(width: 6, height: 6)
                Text(acc.client.shortName)
                    .font(NousType.label(acc.client.shortName, size: 9, weight: .semibold))
                    .foregroundStyle(accent)
                    .lineLimit(1)
                    .fixedSize()
                    .padding(.horizontal, 4.5)
                    .padding(.vertical, 1)
                    .background(accent.opacity(isDark ? 0.16 : 0.12), in: Capsule())
                PrivateAccountText(acc.displayLabel)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                if acc.isActive {
                    Text("当前")
                        .font(.system(size: 8.5, weight: .semibold))
                        .foregroundStyle(Color.agSage)
                        .lineLimit(1)
                        .fixedSize()
                        .padding(.horizontal, 4.5)
                        .padding(.vertical, 1)
                        .background(Color.agSage.opacity(isDark ? 0.20 : 0.13), in: Capsule())
                        .help("当前活跃登录账号")
                }
                Spacer(minLength: 2)
            }

            HStack(spacing: 6) {
                if acc.tokens.total > 0 {
                    Text(TokenSpendReport.formatCompactTokens(acc.tokens.total))
                        .font(.system(size: 10.5, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .fixedSize()
                } else {
                    Text("0")
                        .font(.system(size: 10.5, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(zeroColor)
                        .lineLimit(1)
                        .fixedSize()
                    Text(acc.isActive ? "当前登录 · 暂无消耗" : "已记录 · 暂无消耗")
                        .font(.system(size: 9, weight: .medium))
                        .foregroundStyle(zeroColor.opacity(acc.isActive ? 1.0 : 0.72))
                        .lineLimit(1)
                }
                if let yi = TokenSpendReport.formatChineseYi(acc.tokens.total) {
                    Text(yi)
                        .font(.system(size: 9, weight: .medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .fixedSize()
                }
                if let plan = acc.planTier, !plan.isEmpty, plan.lowercased() != "free" {
                    Text(plan)
                        .font(.system(size: 8.5, weight: .medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                Spacer(minLength: 4)
                if acc.cost.total > 0.001 {
                    Text(currency.format(acc.cost.total))
                        .font(.system(size: 10, weight: .semibold, design: .rounded).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .fixedSize()
                }
            }

            SpendShareBar(
                share: acc.tokenShare,
                hasPositiveValue: acc.tokens.total > 0,
                trackColor: Color.primary.opacity(isDark ? 0.08 : 0.06),
                fillColor: accent.opacity(isSelected ? 0.95 : 0.72)
            )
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
}

// Interpolate raw values only. Always use the same rounding and unit thresholds
// as the report, including when the animation is interrupted or disabled.
enum SpendMetricFormat: Hashable {
    case cost(TokenSpendCurrency), tokens, cache, days

    func string(_ value: Double) -> String {
        guard value.isFinite else { return "—" }
        switch self {
        case .cost(let currency): return currency.format(value)
        case .tokens: return TokenSpendReport.formatCompactTokens(value >= Double(Int.max) ? Int.max : Int(max(0, value.rounded())))
        case .cache: return "\(Int((value * 100).rounded()))%"
        case .days: return "\(Int(value.rounded())) 天"
        }
    }
}

struct SpendCounter: View, Animatable {
    let format: SpendMetricFormat
    var amount: Double

    nonisolated var animatableData: Double {
        get { amount }
        set { amount = newValue }
    }

    var body: some View {
        Text(verbatim: format.string(amount))
            .contentTransition(.identity)
    }
}

struct TokenSpendDetailSheet: View {
    @Environment(\.controlActiveState) private var windowState
    @ObservedObject var spendStore: TokenSpendStore
    var fixedHeight: CGFloat = 580
    var isStandaloneWindow: Bool = false
    var isEmbedded: Bool = false
    var onClose: () -> Void = {}

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var report: TokenSpendReport { spendStore.report }

    private static let accountColumns: [GridItem] = [
        GridItem(.flexible(minimum: 0), spacing: 8),
        GridItem(.flexible(minimum: 0), spacing: 8)
    ]

    private var hasResolvedData: Bool {
        spendStore.hasScannedOnce
            || !report.audit.isEmpty
            || !report.accounts.isEmpty
            || !report.clients.isEmpty
            || report.eventsCount > 0
    }

    var body: some View {
        Group {
            if isEmbedded {
                embeddedLayout
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            } else {
                ZStack {
                    if isStandaloneWindow {
                        VisualEffectBackdrop(material: .underWindowBackground, blendingMode: .behindWindow)
                            .ignoresSafeArea()
                    }
                    standaloneOrSheetLayout
                }
                .frame(width: 652, height: fixedHeight)
            }
        }
        .onAppear { spendStore.ensureLoaded() }
    }

    private var embeddedLayout: some View {
        VStack(spacing: 0) {
            SettingsPageHeader("Token 花费", subtitle: embeddedSubtitle) {
                headerControls(includeClose: false)
            }
            .padding(.horizontal, 22)

            Divider()
                .opacity(colorScheme == .dark ? 0.26 : 0.20)
                .padding(.horizontal, 22)

            reportScrollView(horizontalPadding: 22, topPadding: 12, bottomPadding: 20)
        }
    }

    private var standaloneOrSheetLayout: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.tr("本地 Token 花费与统计校验"))
                        .font(.system(size: 15, weight: .semibold))
                    Text(L10n.tr(standaloneSubtitle))
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer()

                headerControls(includeClose: !isStandaloneWindow)
            }
            .padding(.horizontal, 18)
            .padding(.top, isStandaloneWindow ? 32 : 13)
            .padding(.bottom, 12)

            Divider().opacity(0.35)

            reportScrollView(horizontalPadding: 16, topPadding: 13, bottomPadding: 13)
        }
    }

    private var embeddedSubtitle: String? {
        if !hasResolvedData {
            return "正在汇总本机日志…"
        }
        if spendStore.isSwitchingSpan {
            return "显示\(report.span.compactLabel) · 正在汇总\(spendStore.selectedSpan.fullLabel)…"
        }
        return nil
    }

    private var standaloneSubtitle: String {
        if !hasResolvedData {
            return "正在汇总本地 Token 记录…"
        }
        if spendStore.isSwitchingSpan {
            return "当前显示\(report.span.fullLabel) · 正在汇总\(spendStore.selectedSpan.fullLabel)…"
        }
        return "本机直读日志 · 按公开 API 牌价折算"
    }

    private func headerControls(includeClose: Bool) -> some View {
        let controlFill = Color.primary.opacity(colorScheme == .dark ? 0.09 : 0.06)
        return HStack(spacing: 8) {
            SpendSpanPicker(selection: $spendStore.selectedSpan, compact: false)

            Button {
                spendStore.toggleCurrency()
            } label: {
                Text(spendStore.currency.rawValue)
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.primary)
                    .contentTransition(.numericText())
                    .animation(GaugeMotion.value(reduceMotion), value: spendStore.currency)
                    .padding(.horizontal, 8.5)
                    .frame(height: 26)
                    .background(controlFill, in: Capsule())
                    .contentShape(Capsule())
            }
            .buttonStyle(SpendSubtlePressStyle())
            .focusEffectDisabled()
            .help("切换 USD / CNY 显示（按固定参考汇率 1 USD = 7.25 CNY 折算）")

            Button {
                spendStore.rescan()
            } label: {
                SettingsRefreshIcon(isRefreshing: spendStore.isScanning, size: 12)
                    .frame(width: 26, height: 26)
                    .background(controlFill, in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(SpendSubtlePressStyle())
            .focusEffectDisabled()
            .accessibilityLabel("重新扫描本地日志")
            .disabled(spendStore.isScanning)
            .help("重新扫描本地日志")

            if includeClose {
                Button(L10n.tr("关闭"), action: onClose)
                    .controlSize(.small)
            }
        }
        .fixedSize()
    }

    private func reportScrollView(
        horizontalPadding: CGFloat,
        topPadding: CGFloat,
        bottomPadding: CGFloat
    ) -> some View {
        SettingsScrollColumn(inset: horizontalPadding) {
            LazyVStack(alignment: .leading, spacing: 11) {
                if hasResolvedData {
                    if spendStore.clientFilter != nil || spendStore.accountFilter != nil {
                        activeFilterBanner
                    }
                    kpiStrip
                    BraunHeatmapSection(
                        days: report.heatmapDays,
                        span: report.span,
                        currency: spendStore.currency,
                        cardSurface: cardSurface
                    )
                    if !report.accounts.isEmpty {
                        accountBreakdownCard
                    }
                    breakdownSplitCards
                    SpendAuditCard(
                        entries: report.audit,
                        scanDurationMs: report.scanDurationMs,
                        currency: spendStore.currency,
                        cardSurface: cardSurface
                    )
                    .equatable()
                } else {
                    initialPlaceholderContent
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, topPadding)
            .padding(.bottom, bottomPadding)
        }
    }

    private var initialPlaceholderContent: some View {
        let placeholderBar = Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.055)
        let neutralCell = Color.primary.opacity(colorScheme == .dark ? 0.07 : 0.045)
        let stroke = Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.08)

        return VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 9) {
                placeholderKpiTile(title: "折算花费", barFill: placeholderBar, stroke: stroke)
                placeholderKpiTile(title: "有效 Token", barFill: placeholderBar, stroke: stroke)
                placeholderKpiTile(title: "Prompt 缓存", barFill: placeholderBar, stroke: stroke)
                placeholderKpiTile(title: "活跃节奏", barFill: placeholderBar, stroke: stroke)
            }

            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 6) {
                    Text("近 16 周消耗密度（Braun 分位点阵）")
                        .font(.system(size: 11.5, weight: .semibold))
                    Spacer()
                    ProgressView()
                        .controlSize(.mini)
                    Text("正在汇总…")
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundStyle(.secondary)
                }

                SpendHeatmapPlot(
                    colors: Array(repeating: neutralCell, count: 112),
                    hovered: nil,
                    highlightedDays: 0
                )
                .frame(maxWidth: .infinity, minHeight: SpendHeatmapGrid.height, maxHeight: SpendHeatmapGrid.height)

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
                    .strokeBorder(stroke, lineWidth: 0.7)
            )
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("正在汇总本地 Token 花费数据")
    }

    private func placeholderKpiTile(title: String, barFill: Color, stroke: Color) -> some View {
        VStack(alignment: .leading, spacing: 3.5) {
            Text(title)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Text("—")
                .font(.system(size: 18, weight: .bold, design: .rounded).monospacedDigit())
                .foregroundStyle(.tertiary)
                .lineLimit(1)
            Capsule()
                .fill(barFill)
                .frame(width: 76, height: 9)
                .padding(.vertical, 1.5)
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(cardSurface, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(stroke, lineWidth: 0.7)
        )
    }

    private var activeFilterBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: "line.3.horizontal.decrease.circle.fill")
                .font(.system(size: 11))
                .foregroundStyle(Color.agSlate)
            Text("已筛选视图：")
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(.secondary)
                .fixedSize()
            if let cf = spendStore.clientFilter {
                Button {
                    spendStore.clientFilter = nil
                } label: {
                    HStack(spacing: 4) {
                        Circle().fill(Color.mineralHex(cf.accentHex)).frame(width: 6, height: 6)
                        Text(cf.displayName)
                            .font(NousType.label(cf.displayName, size: 10, weight: .semibold))
                            .lineLimit(1)
                        Image(systemName: "xmark").font(.system(size: 8, weight: .bold))
                    }
                    .font(.system(size: 10, weight: .semibold))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2.5)
                    .background(Color.primary.opacity(0.08), in: Capsule())
                    .contentShape(Capsule())
                }
                .buttonStyle(SpendSubtlePressStyle())
                .focusEffectDisabled()
            }
            if let ak = spendStore.accountFilter,
               let acc = report.accounts.first(where: { $0.accountKey == ak }) {
                Button {
                    spendStore.accountFilter = nil
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "person.crop.circle").font(.system(size: 9))
                        PrivateAccountText(acc.displayLabel)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Image(systemName: "xmark").font(.system(size: 8, weight: .bold))
                    }
                    .font(.system(size: 10, weight: .semibold))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2.5)
                    .background(Color.primary.opacity(0.08), in: Capsule())
                    .contentShape(Capsule())
                }
                .buttonStyle(SpendSubtlePressStyle())
                .focusEffectDisabled()
            }
            Spacer(minLength: 4)
            if report.unfilteredSpanTotalTokens > report.totalTokens.total {
                Text("全部账号\(report.span.compactLabel)总账：\(spendStore.currency.format(report.unfilteredSpanTotalCostUSD))（\(TokenSpendReport.formatCompactTokens(report.unfilteredSpanTotalTokens))）")
                    .font(.system(size: 10, weight: .medium, design: .rounded).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Button("查看全部") {
                spendStore.clientFilter = nil
                spendStore.accountFilter = nil
            }
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(Color.agSlate)
            .fixedSize()
            .buttonStyle(SpendSubtlePressStyle())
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
                title: "折算花费（\(report.span.compactLabel)）",
                value: report.totalCost.total, format: .cost(spendStore.currency),
                sub: "提示词 \(spendStore.currency.format(promptCost, compact: true)) · 输出 \(spendStore.currency.format(report.totalCost.output, compact: true))",
                tint: .agSlate
            )
            kpiTile(
                title: "有效 Token",
                value: Double(report.totalTokens.total), format: .tokens,
                sub: tokSub,
                tint: .primary
            )
            kpiTile(
                title: "Prompt 缓存",
                value: report.totalTokens.cacheHitRatio, format: .cache,
                sub: report.totalCost.cacheSavings > 0.01 ? "已省 \(spendStore.currency.format(report.totalCost.cacheSavings, compact: true))" : "无缓存字段",
                tint: .agSage
            )
            kpiTile(
                title: "活跃节奏",
                value: Double(report.activeDays), format: .days,
                sub: report.currentStreakDays > 0 ? "当前连续 \(report.currentStreakDays) 天" : "扫描耗时 \(report.scanDurationMs)ms",
                tint: .agTerracotta
            )
        }
    }

    // MARK: Multi-Account Breakdown Card

    private var accountBreakdownCard: some View {
        let isDark = colorScheme == .dark
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "person.2.fill")
                    .font(.system(size: 10.5))
                    .foregroundStyle(Color.agSlate)
                Text("多账号分类统计")
                    .font(.system(size: 11.5, weight: .semibold))
                Text("同号去重 · 跨号累计 · 切换不丢")
                    .font(.system(size: 9.5))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                Spacer()
                Text("\(report.accounts.count) 个账号")
                    .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .fixedSize()
            }

            LazyVGrid(columns: Self.accountColumns, spacing: 6) {
                ForEach(report.accounts) { acc in
                    let isSelected = spendStore.accountFilter == acc.accountKey
                    Button {
                        spendStore.accountFilter = isSelected ? nil : acc.accountKey
                    } label: {
                        AccountSummaryCellContent(
                            acc: acc,
                            isSelected: isSelected,
                            currency: spendStore.currency,
                            isDark: isDark
                        )
                        .equatable()
                    }
                    .buttonStyle(SpendSubtlePressStyle())
                    .focusEffectDisabled()
                }
            }
        }
        .padding(12)
        .background(cardSurface, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(Color.primary.opacity(isDark ? 0.10 : 0.08), lineWidth: 0.7)
        )
    }

    private func kpiTile(title: String, value: Double?, format: SpendMetricFormat, sub: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 3.5) {
            Text(title)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Group {
                if let value, value.isFinite {
                    SpendCounter(format: format, amount: value)
                        .animation(GaugeMotion.count(reduceMotion || windowState == .inactive), value: report.span)
                        .id(format)
                        .accessibilityLabel(format.string(value))
                } else {
                    Text("—")
                }
            }
                .font(.system(size: 18, weight: .bold, design: .rounded).monospacedDigit())
                .foregroundStyle(tint)
                .lineLimit(1)
                .minimumScaleFactor(0.78)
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
                .strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.08), lineWidth: 0.7)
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
                        spendStore.clientFilter = isSelected ? nil : c.client
                    } label: {
                        VStack(spacing: 3) {
                            HStack(spacing: 6) {
                                Circle().fill(accent).frame(width: 6.5, height: 6.5)
                                Text(c.client.displayName)
                                    .font(NousType.label(c.client.displayName, size: 11, weight: isSelected ? .semibold : .medium))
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
                            .font(NousType.label(m.displayName, size: 11, weight: .medium))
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

    private var cardSurface: Color {
        colorScheme == .dark ? Color.white.opacity(0.055) : Color.black.opacity(0.032)
    }
}

/// This covers the full history. Do not reformat every audit row on span changes.
private struct SpendAuditCard: View, Equatable {
    let entries: [TokenSpendAuditEntry]
    let scanDurationMs: Int
    let currency: TokenSpendCurrency
    let cardSurface: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Image(systemName: "checkmark.seal.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(Color.agSage)
                Text("统计校验与去重审计（全量历史扫描）")
                    .font(.system(size: 11.5, weight: .semibold))
                Spacer()
                Text("耗时 \(scanDurationMs)ms")
                    .font(.system(size: 9.5, design: .monospaced))
                    .foregroundStyle(.tertiary)
            }

            Grid(alignment: .center, horizontalSpacing: 8, verticalSpacing: 5) {
                GridRow {
                    Text("数据源")
                        .gridColumnAlignment(.leading)
                        .fixedSize(horizontal: true, vertical: false)
                        .frame(minWidth: 100, alignment: .leading)
                    Text("文件")
                        .gridColumnAlignment(.trailing)
                        .fixedSize(horizontal: true, vertical: false)
                        .frame(minWidth: 34, alignment: .trailing)
                    Text("有效轮次")
                        .gridColumnAlignment(.trailing)
                        .fixedSize(horizontal: true, vertical: false)
                        .frame(minWidth: 50, alignment: .trailing)
                    Text("已去重/回放")
                        .gridColumnAlignment(.trailing)
                        .fixedSize(horizontal: true, vertical: false)
                        .frame(minWidth: 64, alignment: .trailing)
                    Text("Token")
                        .gridColumnAlignment(.trailing)
                        .fixedSize(horizontal: true, vertical: false)
                        .frame(minWidth: 54, alignment: .trailing)
                    Text("全期折算")
                        .gridColumnAlignment(.trailing)
                        .fixedSize(horizontal: true, vertical: false)
                        .frame(minWidth: 70, alignment: .trailing)
                    Text("说明")
                        .gridColumnAlignment(.trailing)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(.secondary)
                .lineLimit(1)

                Divider().opacity(0.3)

                ForEach(entries) { entry in
                    let dropped = entry.duplicatesDropped + entry.forkReplaysDropped
                    let note = auditBadgeNote(entry)
                    GridRow {
                        HStack(spacing: 4) {
                            Circle()
                                .fill(Color.mineralHex(entry.client.accentHex))
                                .frame(width: 5.5, height: 5.5)
                            Text(entry.client.displayName)
                                .lineLimit(1)
                        }
                        .fixedSize(horizontal: true, vertical: false)
                        .frame(minWidth: 100, alignment: .leading)

                        Text("\(entry.filesScanned)")
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)

                        Text("\(entry.countedEvents)")
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)

                        Text(dropped > 0 ? "-\(dropped)" : "0")
                            .foregroundStyle(dropped > 0 ? Color.agTerracotta : .secondary)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)

                        Text(TokenSpendReport.formatCompactTokens(entry.totalTokens))
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)

                        Text(entry.costUSD > 0 ? currency.format(entry.costUSD) : "未定价")
                            .foregroundStyle(entry.costUSD > 0 ? .primary : .tertiary)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)

                        Text(note)
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .frame(maxWidth: .infinity, alignment: .trailing)
                            .help(note)
                    }
                    .font(.system(size: 10, design: .monospaced))
                }
            }
            .frame(maxWidth: .infinity)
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
        if let n = e.note { return AccountPrivacy.redacted(n) }
        if e.unpricedTokens > 0 { return "含未定价" }
        return "完整核验"
    }
}

// MARK: - Isolated 16-Week Braun Heatmap Section (Hover never re-renders KPI / Audit tables!)

/// One geometry for drawing and hit testing the 16 x 7 day grid.
struct SpendHeatmapGrid {
    let width: CGFloat
    static let height: CGFloat = 7 * 13 - 3.5
    private var pitch: CGFloat { (width + 4) / 16 }

    func rect(for index: Int) -> CGRect {
        CGRect(x: CGFloat(index / 7) * pitch, y: CGFloat(index % 7) * 13,
               width: max(0, pitch - 4), height: 9.5)
    }

    func index(at point: CGPoint) -> Int? {
        guard point.x >= 0, point.x < width, point.y >= 0, point.y < Self.height else { return nil }
        let index = Int(point.x / pitch) * 7 + Int(point.y / 13)
        return rect(for: index).contains(point) ? index : nil
    }

    static func selectedDays(_ span: TokenSpendSpan, ending end: Date, calendar: Calendar = .current) -> Int {
        switch span {
        case .today: return 1
        case .sevenDays: return 7
        case .thirtyDays: return 30
        case .thisYear: return min(112, calendar.ordinality(of: .day, in: .year, for: end) ?? 112)
        case .allTime: return 112
        }
    }
}

/// Draw all 112 cells once per selection. Keep the moving range indicator
/// in the picker so rapid scrubbing never redraws a chart for each frame.
private struct SpendHeatmapPlot: View {
    let colors: [Color]
    let hovered: Int?
    let highlightedDays: Int

    var body: some View {
        Canvas { context, size in
            let grid = SpendHeatmapGrid(width: size.width)
            for (index, color) in colors.enumerated() {
                let path = Path(roundedRect: grid.rect(for: index), cornerRadius: 2.5)
                let inRange = index >= colors.count - highlightedDays
                let selected = index == hovered
                context.opacity = selected || inRange ? 1 : 0.42
                context.fill(path, with: .color(color))
                if selected {
                    context.stroke(path, with: .color(.primary.opacity(0.65)), lineWidth: 1)
                }
            }
        }
    }
}

private struct BraunHeatmapSection: View {
    let days: [TokenSpendDayBucket]
    let span: TokenSpendSpan
    let currency: TokenSpendCurrency
    let cardSurface: Color

    @State private var hoveredIndex: Int?
    @Environment(\.colorScheme) private var colorScheme

    private static func levels(for days: [TokenSpendDayBucket]) -> [Int] {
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

        return days.map { bucket in
            level(bucket.cost.total > 0 ? bucket.cost.total : Double(bucket.tokens.total) / 1_000_000.0)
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
        let highlighted = days.last.map { SpendHeatmapGrid.selectedDays(span, ending: $0.date) } ?? 0
        let palette = (0...4).map(cellColor)
        let colors = Self.levels(for: days).map { palette[$0] }
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text("近 16 周消耗密度（Braun 分位点阵）")
                    .font(.system(size: 11.5, weight: .semibold))
                Spacer()
                if let hoveredIndex, days.indices.contains(hoveredIndex) {
                    let hd = days[hoveredIndex]
                    Text("\(Self.dayFmt.string(from: hd.date)) · \(currency.format(hd.cost.total)) · \(TokenSpendReport.formatCompactTokens(hd.tokens.total))")
                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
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

            GeometryReader { proxy in
                let grid = SpendHeatmapGrid(width: proxy.size.width)
                SpendHeatmapPlot(colors: colors, hovered: hoveredIndex, highlightedDays: highlighted)
                    .contentShape(Rectangle())
                    .onContinuousHover { phase in
                        let next: Int?
                        switch phase {
                        case .active(let point): next = grid.index(at: point)
                        case .ended: next = nil
                        }
                        if next != hoveredIndex { hoveredIndex = next }
                    }
                    .accessibilityLabel("近 16 周消耗密度，突出显示\(span.fullLabel)")
            }
            .frame(height: SpendHeatmapGrid.height)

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
    }

    private static let dayFmt: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()
}
