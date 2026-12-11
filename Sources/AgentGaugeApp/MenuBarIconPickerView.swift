import AgentGaugeCore
import AppKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Menu Bar Icon Picker Sheet (Matches AgentGauge Tahoe / Braun Aesthetic)

struct MenuBarIconPickerSheet: View {
    @ObservedObject var iconStore: MenuBarIconStore
    let onDismiss: () -> Void

    init(iconStore: MenuBarIconStore, isPresented: Binding<Bool>) {
        self.iconStore = iconStore
        self.onDismiss = { isPresented.wrappedValue = false }
    }

    init(iconStore: MenuBarIconStore, onDismiss: @escaping () -> Void) {
        self.iconStore = iconStore
        self.onDismiss = onDismiss
    }

    @State private var selectedCategory: MenuBarIconCategory = .all
    @State private var showCustomOnly = false
    @State private var searchQuery = ""
    @State private var importAsTemplate = true
    @State private var importError: String?
    @State private var hoveredKey: String?
    @Environment(\.colorScheme) private var colorScheme

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 8), count: 8)

    private var filteredPresets: [MenuBarIconPreset] {
        guard !showCustomOnly else { return [] }
        return MenuBarIconStore.presets.filter { preset in
            let catOK = (selectedCategory == .all || preset.category == selectedCategory)
            return catOK && preset.matches(query: searchQuery)
        }
    }

    private var filteredCustomIcons: [CustomMenuBarIcon] {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let showInCurrentCategory = showCustomOnly || selectedCategory == .all
        guard showInCurrentCategory else { return [] }
        if q.isEmpty { return iconStore.customIcons }
        return iconStore.customIcons.filter { $0.name.lowercased().contains(q) }
    }

    private var showDefaultTile: Bool {
        guard !showCustomOnly else { return false }
        let catOK = (selectedCategory == .all || selectedCategory == .gauges)
        guard catOK else { return false }
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if q.isEmpty { return true }
        return "默认 液位量规 default liquid gauge".contains(q)
    }

    var body: some View {
        VStack(spacing: 0) {
            headerSection
                .padding(.horizontal, 18)
                .padding(.top, 16)
                .padding(.bottom, 10)

            categoryBar
                .padding(.horizontal, 18)
                .padding(.bottom, 12)

            Divider().opacity(0.38)

            ScrollView(.vertical, showsIndicators: true) {
                VStack(alignment: .leading, spacing: 14) {
                    if !filteredCustomIcons.isEmpty {
                        VStack(alignment: .leading, spacing: 7) {
                            HStack(spacing: 6) {
                                Text("已导入的自定义图标")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(.secondary)
                                Text("右键可切换模板反色或删除")
                                    .font(.system(size: 10))
                                    .foregroundStyle(.tertiary)
                                Spacer()
                            }

                            LazyVGrid(columns: columns, spacing: 8) {
                                ForEach(filteredCustomIcons) { item in
                                    customIconTile(item)
                                }
                            }
                        }
                    }

                    if showDefaultTile || !filteredPresets.isEmpty {
                        LazyVGrid(columns: columns, spacing: 8) {
                            if showDefaultTile {
                                defaultIconTile
                            }
                            ForEach(filteredPresets) { preset in
                                presetIconTile(preset)
                            }
                        }
                    } else if filteredCustomIcons.isEmpty {
                        VStack(spacing: 8) {
                            Image(systemName: "magnifyingglass")
                                .font(.system(size: 20, weight: .medium))
                                .foregroundStyle(.tertiary)
                            Text("未找到匹配的菜单栏图标")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 56)
                    }
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 14)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            if let importError {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(.orange)
                    Text(importError)
                        .font(.system(size: 11))
                        .foregroundStyle(.orange)
                        .lineLimit(2)
                    Spacer()
                    Button {
                        self.importError = nil
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 7)
                .background(Color.orange.opacity(0.10))
            }

            Divider().opacity(0.38)

            footerBar
                .padding(.horizontal, 16)
                .padding(.vertical, 11)
        }
        .frame(width: 560, height: 500)
        .background(VisualEffectBackdrop(material: .popover, blendingMode: .withinWindow))
    }

    // MARK: - Header & Search

    private var headerSection: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2.5) {
                HStack(spacing: 7) {
                    Text("菜单栏图标")
                        .font(.system(size: 15, weight: .semibold, design: .rounded))
                    HStack(spacing: 4) {
                        let previewImg = iconStore.image(pointSize: 13)
                        Image(nsImage: previewImg)
                            .renderingMode(previewImg.isTemplate ? .template : .original)
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .foregroundStyle(Color.primary)
                            .frame(width: 13, height: 13)
                        Text(iconStore.currentSelectionTitle)
                            .font(.system(size: 10.5, weight: .medium))
                            .lineLimit(1)
                    }
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2.5)
                    .background(Color.primary.opacity(0.065), in: Capsule())
                }

                Text("选择适合 AgentGauge 调性的矢量微标 · 也可直接右键顶部菜单栏图标快捷切换")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                TextField("搜索图标 / Search…", text: $searchQuery)
                    .textFieldStyle(.plain)
                    .font(.system(size: 11.5))
                if !searchQuery.isEmpty {
                    Button {
                        searchQuery = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(.tertiary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 9)
            .frame(width: 168, height: 27)
            .background(
                colorScheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.05),
                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.65)
            )
        }
    }

    // MARK: - Category Pills + Scale Ratio Control

    private var categoryBar: some View {
        HStack(spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(MenuBarIconCategory.allCases) { category in
                        let isSelected = (!showCustomOnly && selectedCategory == category)
                        categoryPill(title: category.title, isSelected: isSelected) {
                            showCustomOnly = false
                            selectedCategory = category
                        }
                    }
                    if !iconStore.customIcons.isEmpty {
                        categoryPill(title: "自定义 (\(iconStore.customIcons.count))", isSelected: showCustomOnly) {
                            showCustomOnly = true
                        }
                    }
                }
            }

            HStack(spacing: 2) {
                ForEach(MenuBarIconScale.allCases) { scale in
                    let isSelected = (iconStore.iconScale == scale)
                    Button {
                        iconStore.setScale(scale)
                    } label: {
                        Text(scale.title)
                            .font(.system(size: 10.5, weight: isSelected ? .semibold : .medium))
                            .foregroundStyle(isSelected ? Color.primary : Color.secondary)
                            .padding(.horizontal, 7)
                            .frame(height: 20)
                            .background(
                                isSelected
                                    ? (colorScheme == .dark ? Color.white.opacity(0.18) : Color.white.opacity(0.95))
                                    : Color.clear,
                                in: Capsule()
                            )
                    }
                    .buttonStyle(.plain)
                    .focusEffectDisabled()
                }
            }
            .padding(2)
            .background(Color.primary.opacity(0.055), in: Capsule())
            .overlay(Capsule().strokeBorder(Color.primary.opacity(0.09), lineWidth: 0.6))
            .help("调整顶部菜单栏图标显示比例（小 16pt · 标准 18pt · 大 20pt）")
        }
    }

    private func categoryPill(title: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11, weight: isSelected ? .semibold : .medium))
                .foregroundStyle(isSelected ? Color.primary : Color.secondary)
                .padding(.horizontal, 10)
                .frame(height: 24)
                .background(
                    isSelected
                        ? (colorScheme == .dark ? Color.white.opacity(0.16) : Color.black.opacity(0.09))
                        : Color.primary.opacity(0.04),
                    in: Capsule()
                )
                .overlay(
                    Capsule().strokeBorder(
                        isSelected ? Color.primary.opacity(0.22) : Color.primary.opacity(0.07),
                        lineWidth: 0.7
                    )
                )
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
    }

    // MARK: - Icon Tiles

    private var defaultIconTile: some View {
        let isSelected = (iconStore.selection == .defaultLiquid)
        let isHovered = (hoveredKey == "__default__")
        return Button {
            iconStore.select(.defaultLiquid)
        } label: {
            ZStack(alignment: .topTrailing) {
                VStack(spacing: 2) {
                    Image(nsImage: MenuBarIconStore.makeDefaultLiquidTemplateIcon(pointSize: 24))
                        .renderingMode(.template)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(width: 24, height: 24)
                        .foregroundStyle(isSelected ? Color.accentColor : Color.primary)
                }
                .frame(maxWidth: .infinity)
                .frame(height: 54)

                Text("默认")
                    .font(.system(size: 8.5, weight: .semibold))
                    .foregroundStyle(isSelected ? Color.white : Color.secondary)
                    .padding(.horizontal, 4)
                    .padding(.vertical, 1)
                    .background(
                        isSelected ? Color.accentColor : Color.primary.opacity(0.09),
                        in: Capsule()
                    )
                    .padding(4)
            }
            .tileChrome(isSelected: isSelected, isHovered: isHovered, colorScheme: colorScheme)
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .onHover { hoveredKey = $0 ? "__default__" : (hoveredKey == "__default__" ? nil : hoveredKey) }
        .help("默认 · 液位量规（AgentGauge 招牌液态容器）")
    }

    private func presetIconTile(_ preset: MenuBarIconPreset) -> some View {
        let isSelected = (iconStore.selection == .preset(preset.id))
        let isHovered = (hoveredKey == preset.id)
        let img = iconStore.presetImage(for: preset.id, pointSize: 26)
            ?? MenuBarIconStore.makeDefaultLiquidTemplateIcon(pointSize: 24)

        return Button {
            iconStore.select(.preset(preset.id))
        } label: {
            Image(nsImage: img)
                .renderingMode(.template)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: 25, height: 25)
                .foregroundStyle(isSelected ? Color.accentColor : Color.primary)
                .frame(maxWidth: .infinity)
                .frame(height: 54)
                .tileChrome(isSelected: isSelected, isHovered: isHovered, colorScheme: colorScheme)
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .onHover { hoveredKey = $0 ? preset.id : (hoveredKey == preset.id ? nil : hoveredKey) }
        .help("\(preset.title) · \(preset.englishTitle)")
    }

    private func customIconTile(_ item: CustomMenuBarIcon) -> some View {
        let isSelected = (iconStore.selection == .custom(item.id))
        let key = "custom_\(item.id)"
        let isHovered = (hoveredKey == key)
        let img = iconStore.customImage(for: item, pointSize: 26)
            ?? MenuBarIconStore.makeDefaultLiquidTemplateIcon(pointSize: 24)

        return Button {
            iconStore.select(.custom(item.id))
        } label: {
            ZStack(alignment: .topTrailing) {
                Group {
                    if item.isTemplate {
                        Image(nsImage: img)
                            .renderingMode(.template)
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .foregroundStyle(isSelected ? Color.accentColor : Color.primary)
                    } else {
                        Image(nsImage: img)
                            .renderingMode(.original)
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                    }
                }
                .frame(width: 25, height: 25)
                .frame(maxWidth: .infinity)
                .frame(height: 54)

                if isHovered {
                    Button {
                        iconStore.deleteCustomIcon(id: item.id)
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .padding(3)
                    .help("删除此自定义图标")
                }
            }
            .tileChrome(isSelected: isSelected, isHovered: isHovered, colorScheme: colorScheme)
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .onHover { hoveredKey = $0 ? key : (hoveredKey == key ? nil : hoveredKey) }
        .contextMenu {
            Button(item.isTemplate ? "切换为保留原色" : "切换为自动适配深浅色（模板）") {
                iconStore.toggleCustomIconTemplate(id: item.id)
            }
            Divider()
            Button("删除自定义图标", role: .destructive) {
                iconStore.deleteCustomIcon(id: item.id)
            }
        }
        .help("\(item.name)（\(item.isTemplate ? "模板自适应深浅色" : "保留原色") · 右键可切换或删除）")
    }

    // MARK: - Footer Bar

    private var footerBar: some View {
        HStack(spacing: 10) {
            Button {
                openCustomIconImporter()
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "plus")
                        .font(.system(size: 11, weight: .semibold))
                    Text("自定义图标…")
                        .font(.system(size: 11.5, weight: .medium))
                }
                .padding(.horizontal, 11)
                .frame(height: 26)
                .background(Color.primary.opacity(0.065), in: Capsule())
                .overlay(Capsule().strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.65))
            }
            .buttonStyle(.plain)
            .focusEffectDisabled()
            .help("从本机导入 SVG / PNG / PDF / JPG / ICNS 图标作为菜单栏图标")

            Toggle("单色适配明暗", isOn: $importAsTemplate)
                .toggleStyle(.checkbox)
                .controlSize(.small)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .help("开启后导入的图标将按 macOS 菜单栏模板渲染，自动随深浅色和壁纸反色；导入彩色微标时可取消勾选")

            Spacer()

            if iconStore.selection != .defaultLiquid {
                Button {
                    iconStore.select(.defaultLiquid)
                } label: {
                    Text("恢复默认")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 10)
                        .frame(height: 26)
                        .background(Color.primary.opacity(0.05), in: Capsule())
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()
            }

            Button {
                onDismiss()
            } label: {
                Text("完成")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .frame(height: 26)
                    .background(Color.accentColor, in: Capsule())
            }
            .buttonStyle(.plain)
            .focusEffectDisabled()
        }
    }

    private func openCustomIconImporter() {
        importError = nil
        MenuBarIconImportPanel.present(renderAsTemplate: importAsTemplate, iconStore: iconStore) { err in
            self.importError = err
        }
    }
}

// MARK: - Shared Native File Import Helper (Usable from both Sheet & Top-Bar Right-Click Menu)

@MainActor
enum MenuBarIconImportPanel {
    static func present(
        renderAsTemplate: Bool = true,
        iconStore: MenuBarIconStore = .shared,
        onError: ((String) -> Void)? = nil
    ) {
        let panel = NSOpenPanel()
        panel.title = "选择自定义菜单栏图标"
        panel.message = "推荐使用简洁清晰的 SVG 或透明底 PNG 图标（将自动适配 macOS 菜单栏尺寸）"
        panel.prompt = "导入并使用"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        var types: [UTType] = [.svg, .png, .pdf, .jpeg, .icns]
        if let webp = UTType(filenameExtension: "webp") {
            types.append(webp)
        }
        panel.allowedContentTypes = types

        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try iconStore.importCustomIcon(from: url, renderAsTemplate: renderAsTemplate)
        } catch {
            if let onError {
                onError(error.localizedDescription)
            } else {
                let alert = NSAlert()
                alert.alertStyle = .warning
                alert.messageText = "导入自定义图标失败"
                alert.informativeText = error.localizedDescription
                alert.runModal()
            }
        }
    }
}

// MARK: - Embedded Visual 6×2 Quick-Pick Icon Grid for Top Menu Bar Right-Click NSMenu

struct StatusBarQuickIconMenuView: View {
    static let preferredSize = NSSize(width: 268, height: 132)

    @ObservedObject var iconStore: MenuBarIconStore
    let onSelectIcon: (MenuBarIconSelection) -> Void

    @State private var hoveredSelection: MenuBarIconSelection?
    @Environment(\.colorScheme) private var colorScheme

    private let columns = Array(repeating: GridItem(.fixed(36), spacing: 6), count: 6)

    private var captionTitle: String {
        if let hovered = hoveredSelection {
            return iconStore.title(for: hovered)
        }
        return iconStore.currentSelectionTitle
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            // Top micro-header: label + live hovered/active icon name
            HStack(spacing: 6) {
                Text("菜单栏图标")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 4)
                Text(captionTitle)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(hoveredSelection != nil ? Color.accentColor : Color.secondary)
                    .lineLimit(1)
            }

            // 6×2 visual shape grid (12 immediate click-to-switch icons)
            LazyVGrid(columns: columns, spacing: 6) {
                ForEach(iconStore.quickGridSelections, id: \.self) { sel in
                    quickTile(sel)
                }
            }

            // Bottom micro-bar: live size ratio (小 · 标准 · 大)
            HStack(spacing: 6) {
                Text("图标比例")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.secondary)

                Spacer(minLength: 4)

                HStack(spacing: 1.5) {
                    ForEach(MenuBarIconScale.allCases) { scale in
                        let isSelected = (iconStore.iconScale == scale)
                        Button {
                            iconStore.setScale(scale)
                        } label: {
                            Text(scale.title)
                                .font(.system(size: 10, weight: isSelected ? .semibold : .medium))
                                .foregroundStyle(isSelected ? Color.primary : Color.secondary)
                                .padding(.horizontal, 8)
                                .frame(height: 19)
                                .background(
                                    isSelected
                                        ? (colorScheme == .dark ? Color.white.opacity(0.20) : Color.white.opacity(0.95))
                                        : Color.clear,
                                    in: Capsule()
                                )
                        }
                        .buttonStyle(.plain)
                        .focusEffectDisabled()
                    }
                }
                .padding(2)
                .background(Color.primary.opacity(0.065), in: Capsule())
                .overlay(Capsule().strokeBorder(Color.primary.opacity(0.09), lineWidth: 0.6))
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 8)
        .padding(.bottom, 6)
        .frame(width: Self.preferredSize.width, height: Self.preferredSize.height, alignment: .topLeading)
    }

    private func quickTile(_ sel: MenuBarIconSelection) -> some View {
        let isSelected = (iconStore.selection == sel)
        let isHovered = (hoveredSelection == sel)
        let img = iconStore.image(for: sel, pointSize: 20)
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)

        return Button {
            onSelectIcon(sel)
        } label: {
            Group {
                if img.isTemplate {
                    Image(nsImage: img)
                        .renderingMode(.template)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .foregroundStyle(isSelected ? Color.accentColor : Color.primary)
                } else {
                    Image(nsImage: img)
                        .renderingMode(.original)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                }
            }
            .frame(width: 19, height: 19)
            .frame(width: 36, height: 32)
            .contentShape(shape)
            .background(
                isSelected
                    ? Color.accentColor.opacity(colorScheme == .dark ? 0.24 : 0.14)
                    : (isHovered
                        ? Color.primary.opacity(colorScheme == .dark ? 0.14 : 0.08)
                        : Color.primary.opacity(colorScheme == .dark ? 0.06 : 0.038)),
                in: shape
            )
            .overlay(
                shape.strokeBorder(
                    isSelected
                        ? Color.accentColor.opacity(0.85)
                        : (isHovered ? Color.primary.opacity(0.24) : Color.primary.opacity(0.09)),
                    lineWidth: isSelected ? 1.4 : 0.65
                )
            )
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .onHover { hoveredSelection = $0 ? sel : (hoveredSelection == sel ? nil : hoveredSelection) }
    }
}

// MARK: - Side-Expanding Full 48-Icon Submenu Grid (Zero Scrolling, Pure Native Side-Expansion!)

struct StatusBarFullIconSubmenuView: View {
    static let preferredSize = NSSize(width: 420, height: 392)

    @ObservedObject var iconStore: MenuBarIconStore
    let onSelectIcon: (MenuBarIconSelection) -> Void
    let onImportCustom: () -> Void

    @State private var selectedCategory: MenuBarIconCategory = .all
    @State private var showCustomOnly = false
    @State private var hoveredSelection: MenuBarIconSelection?
    @Environment(\.colorScheme) private var colorScheme

    private let columns = Array(repeating: GridItem(.fixed(44), spacing: 6), count: 8)

    private var visibleSelections: [MenuBarIconSelection] {
        var list: [MenuBarIconSelection] = []
        if showCustomOnly {
            return iconStore.customIcons.map { .custom($0.id) }
        }
        if selectedCategory == .all || selectedCategory == .gauges {
            list.append(.defaultLiquid)
        }
        let matchingPresets = MenuBarIconStore.presets.filter {
            selectedCategory == .all || $0.category == selectedCategory
        }
        list.append(contentsOf: matchingPresets.map { .preset($0.id) })
        if selectedCategory == .all {
            // 8×7 = 56 slots total: 1 default + 48 presets leaves 7 inline slots for custom icons without scrolling
            let remaining = max(0, 56 - list.count)
            list.append(contentsOf: iconStore.customIcons.prefix(remaining).map { .custom($0.id) })
        }
        return list
    }

    private var hoveredLabel: String {
        if let hovered = hoveredSelection {
            if case .preset(let id) = hovered, let p = MenuBarIconStore.preset(for: id) {
                return "\(p.title) · \(p.englishTitle)"
            }
            return iconStore.title(for: hovered)
        }
        return iconStore.currentSelectionTitle
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            // Header: title + live hovered icon name
            HStack(spacing: 6) {
                Text("全部图标")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 6)
                Text(hoveredLabel)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(hoveredSelection != nil ? Color.accentColor : Color.secondary)
                    .lineLimit(1)
            }

            // Category filter pills (click filters live without closing the side submenu!)
            HStack(spacing: 4) {
                ForEach(MenuBarIconCategory.allCases) { category in
                    let isSelected = (!showCustomOnly && selectedCategory == category)
                    submenuCategoryPill(title: category.title, isSelected: isSelected) {
                        showCustomOnly = false
                        selectedCategory = category
                    }
                }
                if !iconStore.customIcons.isEmpty {
                    submenuCategoryPill(title: "自定义", isSelected: showCustomOnly) {
                        showCustomOnly = true
                    }
                }
            }

            // 8-column zero-scroll icon grid (fits all 1 default + 48 presets + up to 7 custom icons cleanly!)
            LazyVGrid(columns: columns, spacing: 6) {
                ForEach(visibleSelections, id: \.self) { sel in
                    submenuTile(sel)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

            // Compact footer: import custom + restore default
            HStack(spacing: 8) {
                Button {
                    onImportCustom()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "plus")
                            .font(.system(size: 9.5, weight: .semibold))
                        Text("导入自定义图标…")
                            .font(.system(size: 10.5, weight: .medium))
                    }
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 9)
                    .frame(height: 22)
                    .background(Color.primary.opacity(0.065), in: Capsule())
                    .overlay(Capsule().strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.6))
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()

                Spacer()

                if iconStore.selection != .defaultLiquid {
                    Button {
                        onSelectIcon(.defaultLiquid)
                    } label: {
                        Text("恢复默认")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 8)
                            .frame(height: 22)
                            .background(Color.primary.opacity(0.05), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .focusEffectDisabled()
                }
            }
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 10)
        .frame(width: Self.preferredSize.width, height: Self.preferredSize.height, alignment: .topLeading)
    }

    private func submenuCategoryPill(title: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 10, weight: isSelected ? .semibold : .medium))
                .foregroundStyle(isSelected ? Color.primary : Color.secondary)
                .padding(.horizontal, 7.5)
                .frame(height: 21)
                .background(
                    isSelected
                        ? (colorScheme == .dark ? Color.white.opacity(0.18) : Color.black.opacity(0.09))
                        : Color.primary.opacity(0.045),
                    in: Capsule()
                )
                .overlay(
                    Capsule().strokeBorder(
                        isSelected ? Color.primary.opacity(0.22) : Color.primary.opacity(0.07),
                        lineWidth: 0.6
                    )
                )
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
    }

    private func submenuTile(_ sel: MenuBarIconSelection) -> some View {
        let isSelected = (iconStore.selection == sel)
        let isHovered = (hoveredSelection == sel)
        let img = iconStore.image(for: sel, pointSize: 21)
        let shape = RoundedRectangle(cornerRadius: 8.5, style: .continuous)

        return Button {
            onSelectIcon(sel)
        } label: {
            ZStack(alignment: .topTrailing) {
                Group {
                    if img.isTemplate {
                        Image(nsImage: img)
                            .renderingMode(.template)
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .foregroundStyle(isSelected ? Color.accentColor : Color.primary)
                    } else {
                        Image(nsImage: img)
                            .renderingMode(.original)
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                    }
                }
                .frame(width: 20, height: 20)
                .frame(width: 44, height: 37)

                if sel == .defaultLiquid {
                    Circle()
                        .fill(isSelected ? Color.accentColor : Color.secondary.opacity(0.55))
                        .frame(width: 4.5, height: 4.5)
                        .padding(4)
                }
            }
            .contentShape(shape)
            .background(
                isSelected
                    ? Color.accentColor.opacity(colorScheme == .dark ? 0.24 : 0.14)
                    : (isHovered
                        ? Color.primary.opacity(colorScheme == .dark ? 0.14 : 0.08)
                        : Color.primary.opacity(colorScheme == .dark ? 0.06 : 0.036)),
                in: shape
            )
            .overlay(
                shape.strokeBorder(
                    isSelected
                        ? Color.accentColor.opacity(0.85)
                        : (isHovered ? Color.primary.opacity(0.24) : Color.primary.opacity(0.085)),
                    lineWidth: isSelected ? 1.4 : 0.65
                )
            )
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .onHover { hoveredSelection = $0 ? sel : (hoveredSelection == sel ? nil : hoveredSelection) }
    }
}

// MARK: - Tile Chrome Modifier

private extension View {
    func tileChrome(isSelected: Bool, isHovered: Bool, colorScheme: ColorScheme) -> some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        return self
            .contentShape(shape)
            .background(
                isSelected
                    ? Color.accentColor.opacity(colorScheme == .dark ? 0.20 : 0.12)
                    : (isHovered
                        ? Color.primary.opacity(colorScheme == .dark ? 0.11 : 0.065)
                        : Color.primary.opacity(colorScheme == .dark ? 0.055 : 0.032)),
                in: shape
            )
            .overlay(
                shape.strokeBorder(
                    isSelected
                        ? Color.accentColor.opacity(0.85)
                        : (isHovered ? Color.primary.opacity(0.20) : Color.primary.opacity(0.085)),
                    lineWidth: isSelected ? 1.5 : 0.75
                )
            )
            .scaleEffect(isHovered && !isSelected ? 1.03 : 1.0)
            .animation(.snappy(duration: 0.16, extraBounce: 0), value: isHovered)
            .animation(.snappy(duration: 0.16, extraBounce: 0), value: isSelected)
    }
}
