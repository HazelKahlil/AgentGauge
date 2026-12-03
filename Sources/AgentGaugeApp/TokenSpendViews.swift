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
}

// MARK: - 1. Menu Bar Popover Token Spend Tab (448 x 302pt Harmony)

struct MenuBarTokenSpendView: View {
    @ObservedObject var spendStore: TokenSpendStore
    let onOpenDetailSheet: () -> Void

    @State private var hoveredDayIndex: Int? = nil
    @State private var hoveredHour: Int? = nil
    @Environment(\.colorScheme) private var colorScheme

    private var report: TokenSpendReport { spendStore.report }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            headerBand
                .padding(.horizontal, 14)
                .padding(.top, 11)
                .padding(.bottom, 8)

            if spendStore.isScanning && !spendStore.hasScannedOnce {
                scanningPlaceholder
            } else if report.isEmpty {
                emptyPlaceholder
            } else {
                chartBand
                    .padding(.horizontal, 14)
                    .padding(.bottom, 8)

                Divider().opacity(0.32)

                splitBreakdownBand
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                Divider().opacity(0.28)

                honestyFooter
                    .padding(.horizontal, 13)
                    .frame(height: 26)
            }
        }
        .onAppear {
            spendStore.ensureLoaded()
        }
    }

    // MARK: Header Band

    private var headerBand: some View {
        HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(spendStore.currency.format(report.totalCost.total))
                        .font(.system(size: 21, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(.primary)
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
                    }
                    .buttonStyle(.plain)
                    .focusEffectDisabled()
                    .help("切换美元 / 人民币折算显示")

                    if report.totalCost.cacheSavings >= 0.01 {
                        Text("缓存省 \(spendStore.currency.format(report.totalCost.cacheSavings, compact: true))")
                            .font(.system(size: 9.5, weight: .semibold, design: .rounded).monospacedDigit())
                            .foregroundStyle(Color.agSage)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background(Color.agSage.opacity(colorScheme == .dark ? 0.18 : 0.12), in: Capsule())
                    }
                }

                HStack(spacing: 6) {
                    Text("\(TokenSpendReport.formatCompactTokens(report.totalTokens.total)) tokens")
                        .font(.system(size: 10.5, weight: .medium, design: .rounded).monospacedDigit())
                        .foregroundStyle(.secondary)

                    if let ratio = report.totalTokens.cacheHitRatio {
                        Text("·")
                            .foregroundStyle(.quaternary)
                        Text("命中 \(Int((ratio * 100).rounded()))%")
                            .font(.system(size: 10, weight: .medium).monospacedDigit())
                            .foregroundStyle(.secondary)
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
                    }
                }
            }

            Spacer(minLength: 4)

            // Period Micro-Pills (`今日 · 7天 · 30天`)
            HStack(spacing: 2) {
                ForEach([TokenSpendSpan.today, .sevenDays, .thirtyDays]) { span in
                    let active = spendStore.selectedSpan == span
                    Button {
                        withAnimation(.easeOut(duration: 0.16)) {
                            spendStore.selectedSpan = span
                            hoveredDayIndex = nil
                            hoveredHour = nil
                        }
                    } label: {
                        Text(span.compactLabel)
                            .font(.system(size: 10, weight: active ? .semibold : .medium))
                            .foregroundStyle(active ? .primary : .secondary)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3.5)
                            .background {
                                if active {
                                    Capsule()
                                        .fill(colorScheme == .dark ? Color.white.opacity(0.14) : Color.white.opacity(0.88))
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
        }
    }

    // MARK: Braun Rhythm Micro-Bar Chart

    private var chartBand: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Text(chartCaptionLeft)
                    .font(.system(size: 10, weight: .medium, design: .rounded).monospacedDigit())
                    .foregroundStyle(isHoveringChart ? .primary : .secondary)
                    .lineLimit(1)

                Spacer()

                Text(chartPeakLabel)
                    .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(.tertiary)
            }

            if spendStore.selectedSpan == .today {
                hourlyBars
                    .frame(height: 52)
            } else {
                dailyBars
                    .frame(height: 52)
            }
        }
    }

    private var isHoveringChart: Bool {
        hoveredDayIndex != nil || hoveredHour != nil
    }

    private var chartCaptionLeft: String {
        if spendStore.selectedSpan == .today {
            if let hr = hoveredHour, hr < report.todayHours.count {
                let b = report.todayHours[hr]
                return String(format: "%02d:00–%02d:59 · %@ · %@", hr, hr,
                              spendStore.currency.format(b.cost.total),
                              TokenSpendReport.formatCompactTokens(b.tokens.total))
            }
            return "今日 24 小时节奏 · \(report.eventsCount) 次请求"
        }

        if let idx = hoveredDayIndex, idx >= 0, idx < report.days.count {
            let d = report.days[idx]
            return "\(Self.shortDateFormatter.string(from: d.date)) · \(spendStore.currency.format(d.cost.total)) · \(TokenSpendReport.formatCompactTokens(d.tokens.total))"
        }
        let divisor = max(1, report.activeDays)
        let avg = report.totalCost.total / Double(divisor)
        let streakText = report.currentStreakDays > 0 ? " · 连续 \(report.currentStreakDays) 天" : ""
        return "活跃日均 \(spendStore.currency.format(avg))\(streakText)"
    }

    private var chartPeakLabel: String {
        if spendStore.selectedSpan == .today {
            let peak = report.todayHours.map(\.cost.total).max() ?? 0
            return peak > 0 ? "峰值 \(spendStore.currency.format(peak, compact: true))/h" : ""
        }
        let peak = report.days.map(\.cost.total).max() ?? 0
        return peak > 0 ? "峰值 \(spendStore.currency.format(peak, compact: true))/日" : ""
    }

    private var dailyBars: some View {
        let items = report.days
        let maxVal = max(items.map(\.cost.total).max() ?? 0, 0.0001)
        let useTokens = (items.map(\.cost.total).max() ?? 0) <= 0.0001
        let maxTok = max(Double(items.map(\.tokens.total).max() ?? 0), 1.0)
        let barColor = spendStore.clientFilter.map { Color.mineralHex($0.accentHex) } ?? Color.agSlate

        return GeometryReader { geo in
            let count = max(1, items.count)
            let spacing: CGFloat = count <= 10 ? 5.0 : 2.5
            let barW = max(3.0, (geo.size.width - spacing * CGFloat(count - 1)) / CGFloat(count))
            let maxH = geo.size.height - 13

            VStack(spacing: 3) {
                HStack(alignment: .bottom, spacing: spacing) {
                    ForEach(Array(items.enumerated()), id: \.offset) { idx, day in
                        let val = useTokens ? Double(day.tokens.total) : day.cost.total
                        let frac = useTokens ? (val / maxTok) : (val / maxVal)
                        let h: CGFloat = val > 0 ? max(4.0, CGFloat(frac) * maxH) : 2.0
                        let isHovered = hoveredDayIndex == idx
                        let isToday = idx == items.count - 1

                        VStack(spacing: 0) {
                            Spacer(minLength: 0)
                            RoundedRectangle(cornerRadius: count <= 10 ? 3.5 : 2.0, style: .continuous)
                                .fill(
                                    val > 0
                                        ? barColor.opacity(isHovered ? 1.0 : (isToday ? 0.88 : 0.56))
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

                // Clean axis endpoints (start / mid / today)
                HStack {
                    if let first = items.first {
                        Text(Self.axisDateFormatter.string(from: first.date))
                    }
                    Spacer()
                    if items.count >= 7 {
                        Text(Self.axisDateFormatter.string(from: items[items.count / 2].date))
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
        let barColor = spendStore.clientFilter.map { Color.mineralHex($0.accentHex) } ?? Color.agSage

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

    // MARK: Split Breakdown Band (Clients | Models + Braun Composition Strip)

    private var splitBreakdownBand: some View {
        HStack(spacing: 0) {
            // Left Column: Top Local Tools (click to filter)
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text("按工具")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text("\(report.clients.count) 项")
                        .font(.system(size: 9, weight: .medium, design: .monospaced))
                        .foregroundStyle(.tertiary)
                }

                ForEach(report.clients.prefix(4)) { item in
                    let isActive = spendStore.clientFilter == item.client
                    let accent = Color.mineralHex(item.client.accentHex)
                    Button {
                        withAnimation(.easeOut(duration: 0.15)) {
                            spendStore.clientFilter = isActive ? nil : item.client
                        }
                    } label: {
                        VStack(spacing: 2.5) {
                            HStack(spacing: 5) {
                                Circle()
                                    .fill(accent)
                                    .frame(width: 6, height: 6)
                                Text(item.client.shortName)
                                    .font(.system(size: 10.5, weight: isActive ? .semibold : .medium))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                Spacer(minLength: 4)
                                Text(item.cost.total > 0.0001
                                     ? spendStore.currency.format(item.cost.total)
                                     : TokenSpendReport.formatCompactTokens(item.tokens.total))
                                    .font(.system(size: 10.5, weight: .semibold, design: .rounded).monospacedDigit())
                                    .foregroundStyle(item.cost.total > 0.0001 ? .primary : .secondary)
                            }
                            GeometryReader { g in
                                ZStack(alignment: .leading) {
                                    Capsule().fill(Color.primary.opacity(0.065))
                                    Capsule()
                                        .fill(accent.opacity(isActive ? 0.95 : 0.65))
                                        .frame(width: max(3, g.size.width * CGFloat(min(1, max(0, item.costShare)))))
                                }
                            }
                            .frame(height: 2.5)
                        }
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2.5)
                        .background(isActive ? Color.primary.opacity(0.07) : Color.clear, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .focusEffectDisabled()
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .frame(width: 204)

            Divider().opacity(0.30)

            // Right Column: Top Models + Razor-Thin 4-Part Braun Token Bar
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text("主力模型")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text("牌价折算")
                        .font(.system(size: 9, weight: .medium))
                        .foregroundStyle(.tertiary)
                }

                ForEach(report.models.prefix(4)) { m in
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
                        } else {
                            Text("\(TokenSpendReport.formatCompactTokens(m.tokens.total)) · 未定价")
                                .font(.system(size: 9, weight: .medium).monospacedDigit())
                                .foregroundStyle(.tertiary)
                        }
                    }
                    .padding(.vertical, 0.5)
                }

                Spacer(minLength: 3)

                // Braun 4-part Token Composition Micro-Strip
                tokenCompositionStrip(report.totalTokens)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity)
        }
    }

    private func tokenCompositionStrip(_ t: TokenBreakdown) -> some View {
        let total = max(Double(t.classifiedTotal), 1.0)
        let fIn = Double(t.input) / total
        let fCR = Double(t.cacheRead) / total
        let fCW = Double(t.cacheWrite) / total
        let fOut = Double(t.output) / total

        return VStack(alignment: .leading, spacing: 4) {
            GeometryReader { geo in
                let w = max(0, geo.size.width - 3)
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
                }
            }
            .frame(height: 4.5)

            HStack(spacing: 6) {
                legendDot("缓读", frac: fCR, tokens: t.cacheRead, color: .agSage)
                legendDot("输入", frac: fIn, tokens: t.input, color: .agSlate)
                if t.cacheWrite > 0 {
                    legendDot("缓写", frac: fCW, tokens: t.cacheWrite, color: .agTerracotta)
                }
                legendDot("输出", frac: fOut, tokens: t.output, color: .agViolet)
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
            return "API 牌价折算 · 已去重 \(dropped) 条 · 含 \(TokenSpendReport.formatCompactTokens(report.unpricedTokens)) 未定价"
        }
        return "API 牌价折算 · 本地日志已去重 \(dropped) 条"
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

// MARK: - 2. Spacious Deep-Dive Sheet (Braun Heatmap + Full Models + Accuracy Audit)

struct TokenSpendDetailSheet: View {
    @ObservedObject var spendStore: TokenSpendStore
    var fixedHeight: CGFloat = 580
    var isStandaloneWindow: Bool = false
    let onClose: () -> Void

    @State private var hoveredHeatmapDay: TokenSpendDayBucket? = nil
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
                        Text("完全在本机读取日志，按公开 API 牌价折算（非实付账单）")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }

                    Spacer()

                    // Span Picker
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
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background(active ? Color.primary.opacity(0.10) : Color.clear, in: Capsule())
                            }
                            .buttonStyle(.plain)
                            .focusEffectDisabled()
                        }
                    }
                    .padding(2)
                    .background(Color.primary.opacity(0.05), in: Capsule())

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
                        kpiStrip
                        braunHeatmapCard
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

    private var kpiStrip: some View {
        HStack(spacing: 9) {
            kpiTile(
                title: "折算花费（\(spendStore.selectedSpan.compactLabel)）",
                value: spendStore.currency.format(report.totalCost.total),
                sub: "输入 \(spendStore.currency.format(report.totalCost.input, compact: true)) · 输出 \(spendStore.currency.format(report.totalCost.output, compact: true))",
                tint: .agSlate
            )
            kpiTile(
                title: "有效 Token",
                value: TokenSpendReport.formatCompactTokens(report.totalTokens.total),
                sub: "\(report.eventsCount) 次去重后请求",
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
            Text(sub)
                .font(.system(size: 9.5, weight: .medium).monospacedDigit())
                .foregroundStyle(.tertiary)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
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

    // MARK: 16-Week Braun Dot-Matrix Heatmap

    private var braunHeatmapCard: some View {
        let days = report.heatmapDays
        let weeks = stride(from: 0, to: days.count, by: 7).map { idx in
            Array(days[idx..<min(idx + 7, days.count)])
        }
        let nonZeroVals = days
            .map { $0.cost.total > 0 ? $0.cost.total : Double($0.tokens.total) / 1_000_000.0 }
            .filter { $0 > 0 }
            .sorted()
        let p25 = nonZeroVals.isEmpty ? 0.0 : nonZeroVals[nonZeroVals.count / 4]
        let p55 = nonZeroVals.isEmpty ? 0.0 : nonZeroVals[(nonZeroVals.count * 55) / 100]
        let p85 = nonZeroVals.isEmpty ? 0.0 : nonZeroVals[(nonZeroVals.count * 85) / 100]

        func heatLevel(_ val: Double) -> Int {
            guard val > 0 else { return 0 }
            if val <= p25 { return 1 }
            if val <= p55 { return 2 }
            if val <= p85 { return 3 }
            return 4
        }

        func cellColor(_ level: Int) -> Color {
            switch level {
            case 0: return Color.primary.opacity(colorScheme == .dark ? 0.06 : 0.055)
            case 1: return Color.agSage.opacity(colorScheme == .dark ? 0.24 : 0.22)
            case 2: return Color.agSage.opacity(colorScheme == .dark ? 0.46 : 0.44)
            case 3: return Color.agSage.opacity(colorScheme == .dark ? 0.74 : 0.72)
            default: return Color.agSage.opacity(1.0)
            }
        }

        return VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text("近 16 周消耗密度（Braun 分位点阵）")
                    .font(.system(size: 11.5, weight: .semibold))
                Spacer()
                if let hd = hoveredHeatmapDay {
                    Text("\(Self.dayFmt.string(from: hd.date)) · \(spendStore.currency.format(hd.cost.total)) · \(TokenSpendReport.formatCompactTokens(hd.tokens.total))")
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
                        ForEach(week) { bucket in
                            let raw = bucket.cost.total > 0 ? bucket.cost.total : Double(bucket.tokens.total) / 1_000_000.0
                            let lvl = heatLevel(raw)
                            let isHovered = hoveredHeatmapDay?.date == bucket.date
                            RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                                .fill(cellColor(lvl))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                                        .strokeBorder(isHovered ? Color.primary.opacity(0.65) : Color.clear, lineWidth: 1)
                                )
                                .frame(maxWidth: .infinity)
                                .frame(height: 9.5)
                                .onHover { inside in
                                    hoveredHeatmapDay = inside ? bucket : (hoveredHeatmapDay?.date == bucket.date ? nil : hoveredHeatmapDay)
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
    }

    // MARK: Breakdown Cards

    private var breakdownSplitCards: some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 8) {
                Text("工具消耗排行")
                    .font(.system(size: 11.5, weight: .semibold))
                ForEach(report.clients.prefix(6)) { c in
                    let accent = Color.mineralHex(c.client.accentHex)
                    VStack(spacing: 3) {
                        HStack(spacing: 6) {
                            Circle().fill(accent).frame(width: 6.5, height: 6.5)
                            Text(c.client.displayName)
                                .font(.system(size: 11, weight: .medium))
                            Spacer()
                            Text(TokenSpendReport.formatCompactTokens(c.tokens.total))
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(.secondary)
                            Text(spendStore.currency.format(c.cost.total))
                                .font(.system(size: 11, weight: .semibold, design: .rounded).monospacedDigit())
                                .frame(width: 58, alignment: .trailing)
                        }
                        GeometryReader { g in
                            ZStack(alignment: .leading) {
                                Capsule().fill(Color.primary.opacity(0.06))
                                Capsule().fill(accent.opacity(0.75))
                                    .frame(width: max(3, g.size.width * CGFloat(c.costShare)))
                            }
                        }
                        .frame(height: 3)
                    }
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
                ForEach(report.models.prefix(6)) { m in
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
                            .frame(width: 58, alignment: .trailing)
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

            // Table Header
            HStack(spacing: 6) {
                Text("数据源").frame(width: 106, alignment: .leading)
                Text("文件").frame(width: 44, alignment: .trailing)
                Text("有效轮次").frame(width: 58, alignment: .trailing)
                Text("已去重/回放").frame(width: 72, alignment: .trailing)
                Text("Token").frame(width: 66, alignment: .trailing)
                Text("全期折算").frame(width: 68, alignment: .trailing)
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
                        .frame(width: 68, alignment: .trailing)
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

    private static let dayFmt: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()
}
