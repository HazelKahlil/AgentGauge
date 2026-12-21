import AgentGaugeCore
import AppKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Inline Menu Bar Icon Studio (No Sheet, No Nested Vertical ScrollView)

struct InlineMenuBarIconSection: View {
    @ObservedObject var iconStore: MenuBarIconStore

    @State private var searchQuery = ""
    @State private var importAsTemplate = true
    @State private var importError: String?
    @Environment(\.colorScheme) private var colorScheme

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 7), count: 8)

    private var filteredPresets: [MenuBarIconPreset] {
        MenuBarIconStore.presets.filter { $0.matches(query: searchQuery) }
    }

    private var filteredCustomIcons: [CustomMenuBarIcon] {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if q.isEmpty { return iconStore.customIcons }
        return iconStore.customIcons.filter { $0.name.lowercased().contains(q) }
    }

    private var showDefaultTile: Bool {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if q.isEmpty { return true }
        return "默认 液位量规 default liquid gauge".contains(q)
    }

    private var livePointSize: CGFloat {
        iconStore.iconScale.pointSize
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            menuBarPreviewStage

            filterAndImportCard

            if let importError {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(.orange)
                    Text(importError)
                        .font(.system(size: 12))
                        .foregroundStyle(.orange)
                        .lineLimit(2)
                    Spacer()
                    Button {
                        self.importError = nil
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(SettingsIconButtonStyle(diameter: 22, subtle: true))
                    .accessibilityLabel("关闭错误提示")
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .background(Color.orange.opacity(0.11), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(Color.orange.opacity(0.28), lineWidth: 0.7)
                )
            }

            if !filteredCustomIcons.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        Text("自定义图标")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Color.primary.opacity(0.88))
                        Text("右键可切换单色模板或删除")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                        Spacer()
                    }
                    .padding(.horizontal, 2)

                    LazyVGrid(columns: columns, spacing: 7) {
                        ForEach(filteredCustomIcons) { item in
                            customIconTile(item)
                        }
                    }
                    .padding(10)
                    .settingsPlate()
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Text("精选矢量微标")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color.primary.opacity(0.88))
                    Text("也可直接右键顶部菜单栏图标快捷切换")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                    Spacer()
                    let totalCount = (showDefaultTile ? 1 : 0) + filteredPresets.count
                    Text("\(totalCount) 款")
                        .font(.system(size: 11.5, weight: .medium).monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 2)

                if showDefaultTile || !filteredPresets.isEmpty {
                    LazyVGrid(columns: columns, spacing: 7) {
                        if showDefaultTile {
                            defaultIconTile
                        }
                        ForEach(filteredPresets) { preset in
                            presetIconTile(preset)
                        }
                    }
                    .padding(10)
                    .settingsPlate()
                } else if filteredCustomIcons.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 20, weight: .medium))
                            .foregroundStyle(.tertiary)
                        Text("未找到匹配的菜单栏图标")
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 32)
                    .settingsPlate()
                }
            }
        }
    }

    // MARK: - Live Menu Bar Stage

    private var menuBarPreviewStage: some View {
        let previewImg = iconStore.image(pointSize: livePointSize)

        return HStack(spacing: 12) {
            // Faux macOS status bar strip showing 1:1 menu bar proportion & contrast
            HStack(spacing: 13) {
                HStack(spacing: 5) {
                    Image(nsImage: previewImg)
                        .renderingMode(previewImg.isTemplate ? .template : .original)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .foregroundStyle(Color.primary)
                        .frame(width: livePointSize, height: livePointSize)
                }
                .padding(.horizontal, 8)
                .frame(height: 24)
                .background(
                    Color.primary.opacity(colorScheme == .dark ? 0.14 : 0.085),
                    in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                )

                Image(systemName: "wifi")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary.opacity(0.65))
                Image(systemName: "switch.2")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.secondary.opacity(0.65))
                Text("09:41")
                    .font(.system(size: 12, weight: .medium).monospacedDigit())
                    .foregroundStyle(.secondary.opacity(0.75))
            }
            .padding(.horizontal, 12)
            .frame(height: 36)
            .background(
                colorScheme == .dark
                    ? Color.white.opacity(0.065)
                    : Color(red: 0.92, green: 0.935, blue: 0.955).opacity(0.85),
                in: RoundedRectangle(cornerRadius: 11, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.09), lineWidth: 0.65)
            )
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("顶部菜单栏预览，当前图标 \(iconStore.currentSelectionTitle)")

            Text(iconStore.currentSelectionTitle)
                .font(.system(size: 13.5, weight: .semibold))
                .lineLimit(1)

            Spacer(minLength: 8)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .settingsPlate()
    }

    // MARK: - Search & Custom Import Controls

    private var filterAndImportCard: some View {
        HStack(spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.secondary)
                TextField("搜索菜单栏图标…", text: $searchQuery)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12.5))
                if !searchQuery.isEmpty {
                    Button {
                        searchQuery = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.tertiary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("清空搜索")
                }
            }
            .padding(.horizontal, 10)
            .frame(width: 186, height: 28)
            .background(
                colorScheme == .dark ? Color.white.opacity(0.075) : Color.black.opacity(0.045),
                in: RoundedRectangle(cornerRadius: 9, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.095), lineWidth: 0.65)
            )

            Spacer(minLength: 4)

            Toggle("导入按单色模板适配明暗", isOn: $importAsTemplate)
                .toggleStyle(.checkbox)
                .controlSize(.small)
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .help("开启后导入的图标将按 macOS 菜单栏模板渲染，随深浅色和壁纸自动反色；彩色微标可取消勾选")

            Button {
                openCustomIconImporter()
            } label: {
                Label("导入图标…", systemImage: "plus")
            }
            .buttonStyle(SettingsCapsuleButtonStyle(compact: true))
            .help("从本机导入 SVG / PNG / PDF / JPG / ICNS 图标作为菜单栏图标")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .settingsPlate()
    }

    // MARK: - Icon Tiles (Per-Tile Isolated Hover & Press — Zero Full-Grid Re-Renders)

    private var defaultIconTile: some View {
        let isSelected = (iconStore.selection == .defaultLiquid)
        return IsolatedHoverTile(isSelected: isSelected, accessibilityLabel: "默认 · 液位量规") {
            iconStore.select(.defaultLiquid)
        } content: { _ in
            ZStack(alignment: .topTrailing) {
                Image(nsImage: iconStore.image(for: .defaultLiquid, pointSize: 22))
                    .renderingMode(.template)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 22, height: 22)
                    .foregroundStyle(isSelected ? Color.accentColor : Color.primary)
                    .frame(maxWidth: .infinity)
                    .frame(height: 44)

                Text("默认")
                    .font(.system(size: 8.5, weight: .semibold))
                    .foregroundStyle(isSelected ? Color.white : Color.secondary)
                    .padding(.horizontal, 4)
                    .padding(.vertical, 1)
                    .background(
                        isSelected ? Color.accentColor : Color.primary.opacity(0.09),
                        in: Capsule()
                    )
                    .padding(3.5)
            }
        }
        .help("默认 · 液位量规")
    }

    private func presetIconTile(_ preset: MenuBarIconPreset) -> some View {
        let isSelected = (iconStore.selection == .preset(preset.id))
        let img = iconStore.presetImage(for: preset.id, pointSize: 22)
            ?? iconStore.image(for: .defaultLiquid, pointSize: 22)

        return IsolatedHoverTile(isSelected: isSelected, accessibilityLabel: "\(preset.title) (\(preset.englishTitle))") {
            iconStore.select(.preset(preset.id))
        } content: { _ in
            Image(nsImage: img)
                .renderingMode(.template)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: 22, height: 22)
                .foregroundStyle(isSelected ? Color.accentColor : Color.primary)
                .frame(maxWidth: .infinity)
                .frame(height: 44)
        }
        .help("\(preset.title) · \(preset.englishTitle)")
    }

    private func customIconTile(_ item: CustomMenuBarIcon) -> some View {
        let isSelected = (iconStore.selection == .custom(item.id))
        let img = iconStore.customImage(for: item, pointSize: 22)
            ?? iconStore.image(for: .defaultLiquid, pointSize: 22)

        return IsolatedHoverTile(isSelected: isSelected, accessibilityLabel: "自定义图标 \(item.name)") {
            iconStore.select(.custom(item.id))
        } content: { _ in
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
            .frame(width: 22, height: 22)
            .frame(maxWidth: .infinity)
            .frame(height: 44)
        }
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

    private func openCustomIconImporter() {
        importError = nil
        MenuBarIconImportPanel.present(renderAsTemplate: importAsTemplate, iconStore: iconStore) { err in
            self.importError = err
        }
    }
}

// MARK: - Shared Native File Import Helper (Usable from Settings & Top-Bar Right-Click Menu)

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

// MARK: - Isolated Per-Tile Hover & Press Wrapper

struct IsolatedHoverTile<Content: View>: View {
    let isSelected: Bool
    var accessibilityLabel: String = ""
    let action: () -> Void
    @ViewBuilder let content: (Bool) -> Content

    @State private var isHovered = false
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            content(isHovered)
        }
        .buttonStyle(
            IsolatedTileChromeButtonStyle(
                isSelected: isSelected,
                isHovered: isHovered,
                colorScheme: colorScheme,
                reduceMotion: reduceMotion
            )
        )
        .onHover { isHovered = $0 }
        .accessibilityLabel(accessibilityLabel)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

private struct IsolatedTileChromeButtonStyle: ButtonStyle {
    let isSelected: Bool
    let isHovered: Bool
    let colorScheme: ColorScheme
    let reduceMotion: Bool

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        let pressed = configuration.isPressed
        let fill: Color = {
            if isSelected {
                return Color.accentColor.opacity(colorScheme == .dark ? 0.22 : 0.13)
            }
            if pressed {
                return Color.primary.opacity(colorScheme == .dark ? 0.15 : 0.095)
            }
            if isHovered {
                return Color.primary.opacity(colorScheme == .dark ? 0.105 : 0.068)
            }
            return Color.primary.opacity(colorScheme == .dark ? 0.048 : 0.032)
        }()

        configuration.label
            .contentShape(shape)
            .background(fill, in: shape)
            .overlay(
                shape.strokeBorder(
                    isSelected
                        ? Color.accentColor.opacity(0.85)
                        : (isHovered ? Color.primary.opacity(0.20) : Color.primary.opacity(0.08)),
                    lineWidth: isSelected ? 1.35 : 0.65
                )
            )
            .opacity(pressed ? 0.80 : 1)
            .animation(GaugeMotion.hover(reduceMotion), value: isHovered)
            .animation(GaugeMotion.selection(reduceMotion), value: isSelected)
            .animation(GaugeMotion.press(reduceMotion), value: pressed)
    }
}
