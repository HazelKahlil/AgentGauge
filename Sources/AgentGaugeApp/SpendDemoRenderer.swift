import AgentGaugeCore
import AppKit
import SwiftUI

/// Headless CLI audit & high-DPI `@2x` SwiftUI preview renderer for local Token Spend verification.
@MainActor
enum SpendDemoRenderer {
    static func runCLIAudit() {
        let sem = DispatchSemaphore(value: 0)
        final class Box: @unchecked Sendable { var prices: [String: ModelAPIPricing] = [:] }
        let box = Box()
        Task.detached {
            box.prices = await TokenSpendPricingCatalog.shared.loadPrices()
            sem.signal()
        }
        let bundle = TokenSpendAggregator.scanLocal()
        _ = sem.wait(timeout: .now() + 15)
        let prices = box.prices

        let rToday = TokenSpendAggregator.buildReport(from: bundle, span: .today, extraCatalog: prices)
        let r7 = TokenSpendAggregator.buildReport(from: bundle, span: .sevenDays, extraCatalog: prices)
        let r30 = TokenSpendAggregator.buildReport(from: bundle, span: .thirtyDays, extraCatalog: prices)
        let rYTD = TokenSpendAggregator.buildReport(from: bundle, span: .thisYear, extraCatalog: prices)
        let rAll = TokenSpendAggregator.buildReport(from: bundle, span: .allTime, extraCatalog: prices)

        print("=== AgentGauge Local Token Spend Audit ===")
        print("Scan time: \(bundle.scanDurationMs) ms | Live models.dev catalog: \(prices.count) models | Accounts tracked: \(rAll.accounts.count)")
        print(String(format: "Today:    $%.2f  (%@ tokens, %d events, cache saved $%.2f)",
                     rToday.totalCost.total, TokenSpendReport.formatCompactTokens(rToday.totalTokens.total), rToday.eventsCount, rToday.totalCost.cacheSavings))
        print(String(format: "Last 7d:  $%.2f  (%@ tokens, %d events, cache saved $%.2f)",
                     r7.totalCost.total, TokenSpendReport.formatCompactTokens(r7.totalTokens.total), r7.eventsCount, r7.totalCost.cacheSavings))
        print(String(format: "Last 30d: $%.2f  (%@ tokens, %d events, cache saved $%.2f)",
                     r30.totalCost.total, TokenSpendReport.formatCompactTokens(r30.totalTokens.total), r30.eventsCount, r30.totalCost.cacheSavings))
        print(String(format: "This Yr:  $%.2f  (%@ tokens%@ , %d events, cache saved $%.2f)",
                     rYTD.totalCost.total, TokenSpendReport.formatCompactTokens(rYTD.totalTokens.total),
                     TokenSpendReport.formatChineseYi(rYTD.totalTokens.total).map { " / \($0)" } ?? "",
                     rYTD.eventsCount, rYTD.totalCost.cacheSavings))
        print(String(format: "All-time: $%.2f  (%@ tokens%@, %d events, cache saved $%.2f, unpriced %@)",
                     rAll.totalCost.total, TokenSpendReport.formatCompactTokens(rAll.totalTokens.total),
                     TokenSpendReport.formatChineseYi(rAll.totalTokens.total).map { " / \($0)" } ?? "",
                     rAll.eventsCount, rAll.totalCost.cacheSavings,
                     TokenSpendReport.formatCompactTokens(rAll.unpricedTokens)))
        print("\n--- Multi-Account Breakdown (All-time, redacted labels) ---")
        for acc in rAll.accounts {
            let cli = acc.client.shortName.padding(toLength: 12, withPad: " ", startingAt: 0)
            let tok = TokenSpendReport.formatCompactTokens(acc.tokens.total).padding(toLength: 8, withPad: " ", startingAt: 0)
            let cost = String(format: "$%.2f", acc.cost.total).padding(toLength: 9, withPad: " ", startingAt: 0)
            let masked = acc.displayLabel.contains("@") ? "\(acc.displayLabel.prefix(3))***@***" : acc.displayLabel
            print("\(cli) \(masked.padding(toLength: 22, withPad: " ", startingAt: 0)) active=\(acc.isActive ? "Y" : "N") tokens=\(tok) cost=\(cost) events=\(acc.eventsCount)")
        }
        print("\n--- Per-Client Audit (All-time) ---")
        for a in rAll.audit {
            let name = a.client.displayName.padding(toLength: 16, withPad: " ", startingAt: 0)
            let tok = TokenSpendReport.formatCompactTokens(a.totalTokens).padding(toLength: 8, withPad: " ", startingAt: 0)
            let unp = TokenSpendReport.formatCompactTokens(a.unpricedTokens).padding(toLength: 8, withPad: " ", startingAt: 0)
            let cost = String(format: "$%.2f", a.costUSD).padding(toLength: 9, withPad: " ", startingAt: 0)
            print("\(name) files=\(a.filesScanned) raw=\(a.rawEvents) counted=\(a.countedEvents) dupDrop=\(a.duplicatesDropped) forkDrop=\(a.forkReplaysDropped) zstDec=\(a.compressedDecoded) zstSkip=\(a.compressedSkipped) tokens=\(tok) cost=\(cost) unpriced=\(unp) \(a.note ?? "")")
        }
        print("\n--- Top 14 Models (All-time) ---")
        for m in rAll.models.prefix(14) {
            let name = m.displayName.padding(toLength: 26, withPad: " ", startingAt: 0)
            let priced = (m.isPriced ? "yes" : "no ").padding(toLength: 4, withPad: " ", startingAt: 0)
            let tok = TokenSpendReport.formatCompactTokens(m.tokens.total).padding(toLength: 8, withPad: " ", startingAt: 0)
            let cost = String(format: "$%.2f", m.cost.total).padding(toLength: 9, withPad: " ", startingAt: 0)
            print("\(name) priced=\(priced) tokens=\(tok) cost=\(cost) (in=\(TokenSpendReport.formatCompactTokens(m.tokens.input)) cr=\(TokenSpendReport.formatCompactTokens(m.tokens.cacheRead)) cw=\(TokenSpendReport.formatCompactTokens(m.tokens.cacheWrite)) cw1h=\(TokenSpendReport.formatCompactTokens(m.tokens.cacheWrite1h)) out=\(TokenSpendReport.formatCompactTokens(m.tokens.output)))")
        }
        if !rAll.unpricedModels.isEmpty {
            print("\nUnpriced model IDs (\(rAll.unpricedModels.count)): \(rAll.unpricedModels.prefix(20).joined(separator: ", "))")
        }
    }

    static func renderDemoScreenshots(to outputDir: URL) {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)

        try? FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true)

        let sem = DispatchSemaphore(value: 0)
        final class Box: @unchecked Sendable { var prices: [String: ModelAPIPricing] = [:] }
        let box = Box()
        Task.detached {
            box.prices = await TokenSpendPricingCatalog.shared.loadPrices()
            sem.signal()
        }
        let realBundle = TokenSpendAggregator.scanLocal()
        _ = sem.wait(timeout: .now() + 15)
        let prices = box.prices

        // Load clean promo demo snapshots for the Quota tab + REAL local scan for the Spend tab!
        let store = AgentGaugeStore.shared
        store.enablePromoDemoMode()

        // Preserve the user's real currency preference in UserDefaults while rendering both USD and CNY demos
        let savedCurrencyPref = UserDefaults.standard.string(forKey: "AgentGauge.tokenSpendCurrency")
        defer {
            if let savedCurrencyPref {
                UserDefaults.standard.set(savedCurrencyPref, forKey: "AgentGauge.tokenSpendCurrency")
            } else {
                UserDefaults.standard.removeObject(forKey: "AgentGauge.tokenSpendCurrency")
            }
        }

        let spendStore = TokenSpendStore()
        spendStore.currency = .usd
        spendStore.loadBundle(realBundle, prices: prices, span: .allTime)

        // 1. Menu Bar Popover — Quota Tab with geometrically centered `额度 | 花费` switcher (Dark)
        let quotaView = popoverBackdrop(isDark: true) {
            MenuBarPopoverView(
                store: store,
                spendStore: spendStore,
                onOpenSettings: {},
                onOpenLogin: { _ in },
                onQuit: {},
                initialAgent: .claude,
                initialTab: .quota,
                offscreenSafeGlass: true
            )
        }
        renderPNG(quotaView, size: CGSize(width: 488, height: 384), isDark: true,
                  to: outputDir.appendingPathComponent("demo-1-menubar-quota-switcher.png"))

        // 2. Menu Bar Popover — Spend Tab (Dark, `All` real data)
        let spendDark = popoverBackdrop(isDark: true) {
            MenuBarPopoverView(
                store: store,
                spendStore: spendStore,
                onOpenSettings: {},
                onOpenLogin: { _ in },
                onQuit: {},
                initialAgent: .claude,
                initialTab: .spend,
                offscreenSafeGlass: true
            )
        }
        renderPNG(spendDark, size: CGSize(width: 488, height: 384), isDark: true,
                  to: outputDir.appendingPathComponent("demo-2-menubar-spend-all-dark.png"))

        // 3. Menu Bar Popover — Spend Tab (Light, 30d real data in CNY to stress horizontal pill fit!)
        let spendStore30d = TokenSpendStore()
        spendStore30d.currency = .cny
        spendStore30d.loadBundle(realBundle, prices: prices, span: .thirtyDays)
        let spendLight = popoverBackdrop(isDark: false) {
            MenuBarPopoverView(
                store: store,
                spendStore: spendStore30d,
                onOpenSettings: {},
                onOpenLogin: { _ in },
                onQuit: {},
                initialAgent: .claude,
                initialTab: .spend,
                offscreenSafeGlass: true
            )
        }
        renderPNG(spendLight, size: CGSize(width: 488, height: 384), isDark: false,
                  to: outputDir.appendingPathComponent("demo-3-menubar-spend-cny-light.png"))

        // 4. Deep-Dive Sheet — 16-week Braun Heatmap + Models + Full Accuracy Audit Table (Dark, All)
        let sheetDark = sheetBackdrop(isDark: true) {
            TokenSpendDetailSheet(spendStore: spendStore, fixedHeight: 770, onClose: {})
        }
        renderPNG(sheetDark, size: CGSize(width: 692, height: 810), isDark: true,
                  to: outputDir.appendingPathComponent("demo-4-detail-sheet-dark.png"))

        print("Rendered 4 @2x Token Spend Demo PNGs to \(outputDir.path)")
    }

    private static func popoverBackdrop<Content: View>(isDark: Bool, @ViewBuilder content: () -> Content) -> some View {
        ZStack {
            LinearGradient(
                colors: isDark
                    ? [Color(red: 0.08, green: 0.09, blue: 0.11), Color(red: 0.11, green: 0.12, blue: 0.15)]
                    : [Color(red: 0.89, green: 0.90, blue: 0.92), Color(red: 0.83, green: 0.85, blue: 0.88)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            content()
                .background(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(isDark ? Color(red: 0.135, green: 0.14, blue: 0.16) : Color(red: 0.975, green: 0.975, blue: 0.98))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(isDark ? Color.white.opacity(0.14) : Color.black.opacity(0.10), lineWidth: 0.75)
                )
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .shadow(color: Color.black.opacity(isDark ? 0.48 : 0.16), radius: 14, y: 6)
        }
        .environment(\.colorScheme, isDark ? .dark : .light)
    }

    private static func sheetBackdrop<Content: View>(isDark: Bool, @ViewBuilder content: () -> Content) -> some View {
        ZStack {
            Color(red: 0.08, green: 0.09, blue: 0.11)
            content()
                .background(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(isDark ? Color(red: 0.13, green: 0.135, blue: 0.155) : Color(red: 0.975, green: 0.975, blue: 0.98))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.75)
                )
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .shadow(color: Color.black.opacity(0.5), radius: 16, y: 8)
        }
        .environment(\.colorScheme, isDark ? .dark : .light)
    }

    private static func renderPNG<V: View>(_ view: V, size: CGSize, isDark: Bool, to url: URL) {
        let appearance = NSAppearance(named: isDark ? .darkAqua : .aqua)
        NSApp.appearance = appearance

        let hosting = NSHostingView(rootView: view)
        hosting.frame = CGRect(origin: .zero, size: size)
        hosting.appearance = appearance
        hosting.wantsLayer = true

        // Host inside an offscreen window so SwiftUI layout, `.onAppear`, and fonts resolve identically to runtime
        let win = NSWindow(
            contentRect: CGRect(origin: CGPoint(x: -10_000, y: -10_000), size: size),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        win.appearance = appearance
        win.isOpaque = false
        win.backgroundColor = .clear
        win.contentView = hosting
        win.layoutIfNeeded()
        hosting.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.12))
        hosting.layoutSubtreeIfNeeded()

        let scale = 2
        let pixW = Int(size.width) * scale
        let pixH = Int(size.height) * scale
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pixW,
            pixelsHigh: pixH,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else { return }
        rep.size = size

        NSGraphicsContext.saveGraphicsState()
        if let ctx = NSGraphicsContext(bitmapImageRep: rep) {
            NSGraphicsContext.current = ctx
            ctx.cgContext.scaleBy(x: CGFloat(scale), y: CGFloat(scale))
            hosting.cacheDisplay(in: hosting.bounds, to: rep)
        }
        NSGraphicsContext.restoreGraphicsState()

        if let png = rep.representation(using: .png, properties: [:]) {
            try? png.write(to: url, options: .atomic)
        }
        win.orderOut(nil)
    }
}
