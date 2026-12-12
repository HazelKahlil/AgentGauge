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
        let codexProfiles = CodexProfileActivityStore.shared.refreshIfStaleSync()
        let residentCache = LockedTokenSpendFileCache(TokenSpendFileCache.load(from: TokenSpendFileCache.defaultCacheURL()))
        let bundle = TokenSpendAggregator.scanLocal(existingCache: residentCache, codexProfiles: codexProfiles)
        let tWarm0 = CFAbsoluteTimeGetCurrent()
        let warmBundle = TokenSpendAggregator.scanLocal(existingCache: residentCache, codexProfiles: codexProfiles)
        let warmMs = (CFAbsoluteTimeGetCurrent() - tWarm0) * 1000.0
        _ = sem.wait(timeout: .now() + 15)
        let prices = box.prices

        let tRep0 = CFAbsoluteTimeGetCurrent()
        let rToday = TokenSpendAggregator.buildReport(from: warmBundle, span: .today, extraCatalog: prices)
        let r7 = TokenSpendAggregator.buildReport(from: warmBundle, span: .sevenDays, extraCatalog: prices)
        let r30 = TokenSpendAggregator.buildReport(from: warmBundle, span: .thirtyDays, extraCatalog: prices)
        let rYTD = TokenSpendAggregator.buildReport(from: warmBundle, span: .thisYear, extraCatalog: prices)
        let rAll = TokenSpendAggregator.buildReport(from: warmBundle, span: .allTime, extraCatalog: prices)
        let repBuildMs = (CFAbsoluteTimeGetCurrent() - tRep0) * 1000.0 / 5.0

        print("=== AgentGauge Local Token Spend Audit ===")
        print(String(format: "Scan time: %d ms (resident warm: %.2f ms, report build: %.2f ms) | Live models.dev catalog: %d models | Accounts tracked: %d",
                     bundle.scanDurationMs, warmMs, repBuildMs, prices.count, rAll.accounts.count))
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
        let codexProfiles = CodexProfileActivityStore.shared.refreshIfStaleSync()
        let rawBundle = TokenSpendAggregator.scanLocal(codexProfiles: codexProfiles)
        _ = sem.wait(timeout: .now() + 15)
        let prices = box.prices

        func maskEmail(_ label: String) -> String {
            guard let atIdx = label.firstIndex(of: "@") else { return label }
            let user = label[..<atIdx]
            let domain = label[atIdx...]
            let prefix = String(user.prefix(2))
            return "\(prefix)***\(domain)"
        }
        var redactedProfiles: [String: TokenSpendAccountProfile] = [:]
        for (k, var p) in rawBundle.accountProfiles {
            p.displayLabel = maskEmail(p.displayLabel)
            redactedProfiles[k] = p
        }
        let realBundle = TokenSpendAggregator.ScanBundle(
            scannedAt: rawBundle.scannedAt,
            scanDurationMs: rawBundle.scanDurationMs,
            clientResults: rawBundle.clientResults,
            accountProfiles: redactedProfiles
        )

        // Load clean promo demo snapshots for the Quota tab + REAL local scan for the Spend tab!
        let store = AgentGaugeStore.shared
        store.enablePromoDemoMode()

        // Preserve the user's real currency & span preferences in UserDefaults while rendering demos
        let savedCurrencyPref = UserDefaults.standard.string(forKey: "AgentGauge.tokenSpendCurrency")
        let savedSpanPref = UserDefaults.standard.string(forKey: "AgentGauge.tokenSpendSpan")
        defer {
            if let savedCurrencyPref {
                UserDefaults.standard.set(savedCurrencyPref, forKey: "AgentGauge.tokenSpendCurrency")
            } else {
                UserDefaults.standard.removeObject(forKey: "AgentGauge.tokenSpendCurrency")
            }
            if let savedSpanPref {
                UserDefaults.standard.set(savedSpanPref, forKey: "AgentGauge.tokenSpendSpan")
            } else {
                UserDefaults.standard.removeObject(forKey: "AgentGauge.tokenSpendSpan")
            }
        }

        let spendStore = TokenSpendStore()
        spendStore.currency = .usd
        spendStore.loadBundle(realBundle, prices: prices, span: .thisYear)

        // 1. Menu Bar Popover — Quota Tab (`Codex` selected, showing multi-account recognition shortcut)
        let quotaView = popoverBackdrop(isDark: true) {
            MenuBarPopoverView(
                store: store,
                spendStore: spendStore,
                onOpenSettings: {},
                onOpenLogin: { _ in },
                onQuit: {},
                initialAgent: .codex,
                initialTab: .quota,
                offscreenSafeGlass: true
            )
        }
        renderPNG(quotaView, size: CGSize(width: 488, height: 384), isDark: true,
                  to: outputDir.appendingPathComponent("demo-1-menubar-quota-switcher.png"))

        // 2. Menu Bar Popover — Spend Tab (Dark, `今年` real data)
        let spendDark = popoverBackdrop(isDark: true) {
            MenuBarPopoverView(
                store: store,
                spendStore: spendStore,
                onOpenSettings: {},
                onOpenLogin: { _ in },
                onQuit: {},
                initialAgent: .codex,
                initialTab: .spend,
                offscreenSafeGlass: true
            )
        }
        renderPNG(spendDark, size: CGSize(width: 488, height: 384), isDark: true,
                  to: outputDir.appendingPathComponent("demo-2-menubar-spend-all-dark.png"))

        // 3. Menu Bar Popover — Spend Tab (`今年` CNY + `按账号` filtered to Codex showing `当前 · 0` + preserved `56.03B` + `总账`)
        let spendStoreAccounts = TokenSpendStore()
        spendStoreAccounts.currency = .cny
        spendStoreAccounts.loadBundle(realBundle, prices: prices, span: .thisYear)
        spendStoreAccounts.focusClientAccounts(.codex)
        let spendLight = popoverBackdrop(isDark: false) {
            MenuBarPopoverView(
                store: store,
                spendStore: spendStoreAccounts,
                onOpenSettings: {},
                onOpenLogin: { _ in },
                onQuit: {},
                initialAgent: .codex,
                initialTab: .spend,
                offscreenSafeGlass: true
            )
        }
        renderPNG(spendLight, size: CGSize(width: 488, height: 384), isDark: false,
                  to: outputDir.appendingPathComponent("demo-3-menubar-spend-cny-light.png"))

        // 4. Deep-Dive Sheet — 16-week Braun Heatmap + Full Multi-Account Grid + Accuracy Audit Table (Dark, `今年` CNY)
        let spendStoreSheet = TokenSpendStore()
        spendStoreSheet.currency = .cny
        spendStoreSheet.loadBundle(realBundle, prices: prices, span: .thisYear)
        let sheetDark = sheetBackdrop(isDark: true) {
            TokenSpendDetailSheet(spendStore: spendStoreSheet, fixedHeight: 820, onClose: {})
        }
        renderPNG(sheetDark, size: CGSize(width: 692, height: 860), isDark: true,
                  to: outputDir.appendingPathComponent("demo-4-detail-sheet-dark.png"))

        // 5. Menu Bar Popover — Spend Tab filtered onto active switched Codex account (`6.69B / 66.9 亿` + `¥15,248` non-zero CNY spend)
        let spendStoreSecondary = TokenSpendStore()
        spendStoreSecondary.currency = .cny
        spendStoreSecondary.loadBundle(realBundle, prices: prices, span: .thisYear)
        spendStoreSecondary.focusClientAccounts(.codex)
        if let activeCodex = spendStoreSecondary.report.accounts.first(where: { $0.client == .codex && $0.isActive && $0.tokens.total > 0 })
            ?? spendStoreSecondary.report.accounts.first(where: { $0.client == .codex && $0.tokens.total > 0 }) {
            spendStoreSecondary.accountFilter = activeCodex.accountKey
        }
        let spendSecondaryDark = popoverBackdrop(isDark: true) {
            MenuBarPopoverView(
                store: store,
                spendStore: spendStoreSecondary,
                onOpenSettings: {},
                onOpenLogin: { _ in },
                onQuit: {},
                initialAgent: .codex,
                initialTab: .spend,
                offscreenSafeGlass: true
            )
        }
        renderPNG(spendSecondaryDark, size: CGSize(width: 488, height: 384), isDark: true,
                  to: outputDir.appendingPathComponent("demo-5-menubar-spend-secondary-account-dark.png"))

        print("Rendered 5 @2x Token Spend Demo PNGs to \(outputDir.path)")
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

    /// Renders @2x Light & Dark visual QA previews of the pure-AppKit top-bar right-click menu
    /// (Header + 6×2 Quick Grid side-by-side with the 48-icon Side Submenu) and prints draw timings.
    static func renderContextMenuPreviews(to outputDir: URL) {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        try? FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true)

        // Prewarm and measure pure-AppKit draw latency
        for preset in MenuBarIconStore.presets {
            _ = MenuBarIconStore.shared.presetImage(for: preset.id, pointSize: 18)
            _ = MenuBarIconStore.shared.presetImage(for: preset.id, pointSize: 20)
        }

        for isDark in [false, true] {
            let appearance = NSAppearance(named: isDark ? .darkAqua : .aqua)!
            NSApp.appearance = appearance

            let t0 = CFAbsoluteTimeGetCurrent()
            let header = StatusBarMenuHeaderView(onToggleMaster: {}, onTriggerUpdate: {})
            let quick = StatusBarQuickIconNSView(onSelectIcon: { _, _ in }, onSelectScale: { _ in })
            let full = StatusBarFullIconSubmenuNSView(onSelectIcon: { _, _ in })

            let leftW = StatusBarQuickIconNSView.preferredSize.width
            let leftH = header.frame.height + 1 + quick.frame.height + 12
            let rightW = StatusBarFullIconSubmenuNSView.preferredSize.width
            let rightH = StatusBarFullIconSubmenuNSView.preferredSize.height
            let canvasSize = NSSize(width: leftW + rightW + 56, height: max(leftH, rightH) + 48)

            let container = NSView(frame: NSRect(origin: .zero, size: canvasSize))
            container.appearance = appearance
            container.wantsLayer = true
            container.layer?.backgroundColor = (isDark ? NSColor(calibratedWhite: 0.08, alpha: 1) : NSColor(calibratedWhite: 0.90, alpha: 1)).cgColor

            // Left menu card (Header + divider + Quick 6x2 Grid)
            let leftCard = NSView(frame: NSRect(x: 20, y: canvasSize.height - 24 - leftH, width: leftW, height: leftH))
            leftCard.wantsLayer = true
            leftCard.layer?.cornerRadius = 12
            leftCard.layer?.backgroundColor = (isDark ? NSColor(calibratedWhite: 0.16, alpha: 0.96) : NSColor(calibratedWhite: 0.985, alpha: 0.96)).cgColor
            leftCard.layer?.borderColor = (isDark ? NSColor.white.withAlphaComponent(0.14) : NSColor.black.withAlphaComponent(0.10)).cgColor
            leftCard.layer?.borderWidth = 0.75

            header.frame = NSRect(x: 0, y: leftH - 6 - header.frame.height, width: leftW, height: header.frame.height)
            quick.frame = NSRect(x: 0, y: 6, width: leftW, height: quick.frame.height)
            leftCard.addSubview(header)
            leftCard.addSubview(quick)
            container.addSubview(leftCard)

            // Right side-expanding submenu card (Full 48-icon grid)
            let rightCard = NSView(frame: NSRect(x: 20 + leftW + 16, y: 24, width: rightW, height: rightH))
            rightCard.wantsLayer = true
            rightCard.layer?.cornerRadius = 12
            rightCard.layer?.backgroundColor = (isDark ? NSColor(calibratedWhite: 0.16, alpha: 0.96) : NSColor(calibratedWhite: 0.985, alpha: 0.96)).cgColor
            rightCard.layer?.borderColor = (isDark ? NSColor.white.withAlphaComponent(0.14) : NSColor.black.withAlphaComponent(0.10)).cgColor
            rightCard.layer?.borderWidth = 0.75
            full.frame = NSRect(origin: .zero, size: StatusBarFullIconSubmenuNSView.preferredSize)
            rightCard.addSubview(full)
            container.addSubview(rightCard)

            let win = NSWindow(
                contentRect: NSRect(origin: CGPoint(x: -10_000, y: -10_000), size: canvasSize),
                styleMask: [.borderless],
                backing: .buffered,
                defer: false
            )
            win.appearance = appearance
            win.contentView = container
            win.layoutIfNeeded()

            let scale = 2
            guard let rep = NSBitmapImageRep(
                bitmapDataPlanes: nil,
                pixelsWide: Int(canvasSize.width) * scale,
                pixelsHigh: Int(canvasSize.height) * scale,
                bitsPerSample: 8,
                samplesPerPixel: 4,
                hasAlpha: true,
                isPlanar: false,
                colorSpaceName: .deviceRGB,
                bytesPerRow: 0,
                bitsPerPixel: 0
            ) else { continue }
            rep.size = canvasSize
            appearance.performAsCurrentDrawingAppearance {
                container.cacheDisplay(in: container.bounds, to: rep)
            }
            let ms = (CFAbsoluteTimeGetCurrent() - t0) * 1000.0
            let name = isDark ? "context-menu-dark.png" : "context-menu-light.png"
            if let png = rep.representation(using: .png, properties: [:]) {
                try? png.write(to: outputDir.appendingPathComponent(name), options: .atomic)
            }
            print(String(format: "Rendered %@ in %.2f ms", name, ms))
            win.orderOut(nil)
        }
    }
}
