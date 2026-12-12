import AppKit
import SwiftUI

// MARK: - MenuBarSettingsView

public struct MenuBarSettingsView: View {
    public enum SectionTab: String, CaseIterable, Identifiable {
        case display = "图标与显示"
        case hider = "菜单栏收纳"

        public var id: String { rawValue }

        var iconName: String {
            switch self {
            case .display: return "menubar.rectangle"
            case .hider: return "chevron.right.2"
            }
        }
    }

    @ObservedObject private var module: MenuBarHiderModule
    @ObservedObject private var settings = SettingsStore.shared
    @ObservedObject private var registry = ModuleRegistry.shared
    @ObservedObject private var hotkeyManager = HotkeyManager.shared

    @State private var selectedTab: SectionTab = .display
    @State private var monogramTextDraft: String = ""

    public var onOpenHotkeys: (() -> Void)?

    public init(module: MenuBarHiderModule, onOpenHotkeys: (() -> Void)? = nil) {
        self.module = module
        self.onOpenHotkeys = onOpenHotkeys
    }

    private var isHiderEnabled: Bool {
        registry.isModuleEnabled(module.id)
    }

    private var hiderEnabledBinding: Binding<Bool> {
        Binding(
            get: { registry.isModuleEnabled(module.id) },
            set: { enabled in
                registry.setModuleEnabled(module.id, enabled: enabled)
                HUDToast.shared.show(
                    enabled ? "已启用菜单栏收纳" : "已停用菜单栏收纳",
                    style: .info
                )
            }
        )
    }

    private var toggleHotkeyText: String? {
        let actionId = "menubar_hider.toggle"
        if hotkeyManager.isExplicitlyCleared(actionId: actionId) {
            return nil
        }
        return hotkeyManager.binding(forActionId: actionId).map { HotkeyManager.format(binding: $0) }
    }

    private var normalizedMenuBarConfig: MenuBarConfig {
        settings.menuBarConfig.normalized()
    }

    private var symbolGridColumns: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: KKSpace.sm), count: 6)
    }

    public var body: some View {
        KKFloatingPageShell(scrollable: true) {
            tabSwitcherBar
        } trailing: {
            if selectedTab == .hider {
                KKStateBadge(
                    hiderStatusBadgeText,
                    tone: hiderStatusBadgeTone,
                    showDot: isHiderEnabled && module.isRunning
                )

                Toggle("", isOn: hiderEnabledBinding)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .help(isHiderEnabled ? "停用菜单栏收纳" : "启用菜单栏收纳")
                    .accessibilityLabel("启用菜单栏收纳")

                KKHelpPopoverButton(
                    title: "菜单栏收纳",
                    tips: [
                        "按住 ⌘ 拖动图标至 | 左侧，点击箭头收起或展开。",
                        "开启始终隐藏区后，按住 ⌥ + 点击箭头临时显示。"
                    ],
                    helpText: "操作提示",
                    width: 280
                )
            }
        } content: {
            if selectedTab == .display {
                displaySettingsContent
            } else {
                hiderSettingsContent
            }
        }
        .onAppear {
            monogramTextDraft = normalizedMenuBarConfig.customMonogramText
        }
        .onChange(of: settings.menuBarConfig.customMonogramText) { _, newValue in
            let trimmedDraft = String(monogramTextDraft.trimmingCharacters(in: .whitespacesAndNewlines).prefix(4))
            if trimmedDraft != newValue && !monogramTextDraft.isEmpty {
                monogramTextDraft = newValue
            }
        }
    }

    // MARK: - Toolbar Capsule Tab Switcher

    private var tabSwitcherBar: some View {
        KKSegmentedControl(
            items: SectionTab.allCases,
            selection: $selectedTab,
            title: { $0.rawValue },
            icon: { $0.iconName }
        )
    }

    // MARK: - Tab 1: Icon & Display Settings

    @ViewBuilder
    private var displaySettingsContent: some View {
        let config = normalizedMenuBarConfig
        let previewSegments = MenuBarFormatter.renderSegments(config: config, values: .samplePreview)
        let isHiddenFallbackActive = config.iconStyle == "hidden" && previewSegments.isEmpty

        // 1. Live Menu Bar Preview
        KKGroupedSection("菜单栏实时预览", padding: KKSpace.md) {
            Button("恢复默认") {
                let def = MenuBarConfig.makeDefault()
                settings.menuBarConfig = def
                monogramTextDraft = def.customMonogramText
                HUDToast.shared.show("菜单栏配置已恢复默认", style: .info)
            }
            .buttonStyle(KKSecondaryButtonStyle())
            .lineLimit(1)
        } content: {
            VStack(alignment: .leading, spacing: KKSpace.sm) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 0) {
                        menuBarPreviewIcon(config: config)

                        if previewSegments.isEmpty {
                            if config.iconStyle == "hidden" {
                                Text("kk")
                                    .font(KKFont.metaMediumNumeric)
                                    .foregroundStyle(KKTheme.textPrimary)
                            }
                        } else {
                            if config.iconStyle != "hidden" {
                                Spacer().frame(width: 6)
                            }
                            ForEach(Array(previewSegments.enumerated()), id: \.element.id) { idx, seg in
                                if idx > 0 {
                                    Text(config.separator)
                                        .font(KKFont.metaNumeric)
                                        .foregroundStyle(KKTheme.textSecondary)
                                }
                                HStack(spacing: 3) {
                                    if config.showIconsInMetrics {
                                        Image(systemName: seg.symbolName)
                                            .font(.system(size: 10.5, weight: .medium))
                                            .foregroundStyle(KKTheme.textPrimary)
                                    }
                                    Text(seg.text)
                                        .font(KKFont.metaMediumNumeric)
                                        .foregroundStyle(KKTheme.textPrimary)
                                        .lineLimit(1)
                                        .fixedSize(horizontal: true, vertical: false)
                                }
                            }
                        }
                    }
                    .frame(minHeight: 22)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                }
                .frame(maxWidth: .infinity)
                .background(
                    RoundedRectangle(cornerRadius: KKSpace.radiusInner, style: .continuous)
                        .fill(KKTheme.windowBackground)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: KKSpace.radiusInner, style: .continuous)
                        .strokeBorder(KKTheme.hairlineSeparator, lineWidth: 0.75)
                )

                if isHiddenFallbackActive {
                    Text("全部隐藏时将自动保留 kk 入口")
                        .font(KKFont.meta)
                        .foregroundStyle(KKTheme.accent)
                }
            }
        }

        // 2. Menu Bar Icon Card
        KKGroupedSection("菜单栏图标", padding: KKSpace.md) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: KKSpace.md) {
                    Text("图标样式")
                        .font(KKFont.body)
                        .foregroundStyle(KKTheme.textPrimary)
                    Spacer(minLength: KKSpace.sm)
                    Picker(
                        "",
                        selection: Binding(
                            get: { config.iconStyle },
                            set: { newStyle in
                                var updated = settings.menuBarConfig.normalized()
                                updated.iconStyle = newStyle
                                updated.showAppIcon = (newStyle != "hidden")
                                settings.menuBarConfig = updated
                            }
                        )
                    ) {
                        Text("徽章").tag("monogram")
                        Text("系统符号").tag("sfSymbol")
                        Text("纯文本").tag("customText")
                        Text("隐藏").tag("hidden")
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 280)
                }
                .padding(.vertical, 7)

                if config.iconStyle == "sfSymbol" {
                    KKHairlineDivider()

                    VStack(alignment: .leading, spacing: KKSpace.sm) {
                        Text("选择系统符号")
                            .font(KKFont.metaMedium)
                            .foregroundStyle(KKTheme.textSecondary)

                        LazyVGrid(columns: symbolGridColumns, spacing: KKSpace.sm) {
                            ForEach(MenuBarConfig.presetSymbolNames, id: \.self) { symbolName in
                                let isSelected = config.customSymbolName == symbolName
                                Button {
                                    var updated = settings.menuBarConfig.normalized()
                                    updated.customSymbolName = symbolName
                                    settings.menuBarConfig = updated
                                } label: {
                                    Image(systemName: symbolName)
                                        .font(.system(size: 14, weight: .medium))
                                        .symbolRenderingMode(.hierarchical)
                                        .foregroundStyle(isSelected ? KKTheme.accent : KKTheme.textPrimary)
                                        .frame(maxWidth: .infinity)
                                        .frame(height: 32)
                                        .background(
                                            RoundedRectangle(cornerRadius: KKSpace.radiusInner, style: .continuous)
                                                .fill(isSelected ? KKTheme.accentSubtle : KKTheme.windowBackground)
                                        )
                                        .overlay(
                                            RoundedRectangle(cornerRadius: KKSpace.radiusInner, style: .continuous)
                                                .strokeBorder(
                                                    isSelected ? KKTheme.accent.opacity(0.65) : KKTheme.hairlineSeparator,
                                                    lineWidth: isSelected ? 1.25 : 0.75
                                                )
                                        )
                                        .contentShape(RoundedRectangle(cornerRadius: KKSpace.radiusInner, style: .continuous))
                                }
                                .buttonStyle(.plain)
                                .help(symbolName)
                                .accessibilityLabel("图标 \(symbolName)")
                            }
                        }
                    }
                    .padding(.vertical, 9)
                } else if config.iconStyle == "monogram" || config.iconStyle == "customText" {
                    KKHairlineDivider()

                    HStack(spacing: KKSpace.md) {
                        Text(config.iconStyle == "monogram" ? "徽章文字" : "前缀文字")
                            .font(KKFont.body)
                            .foregroundStyle(KKTheme.textPrimary)

                        Spacer(minLength: KKSpace.sm)

                        TextField("kk", text: $monogramTextDraft)
                            .textFieldStyle(.roundedBorder)
                            .font(KKFont.bodyMedium)
                            .frame(width: 112)
                            .onChange(of: monogramTextDraft) { _, newValue in
                                let clipped = String(newValue.prefix(4))
                                if clipped != newValue {
                                    monogramTextDraft = clipped
                                }
                                let trimmed = clipped.trimmingCharacters(in: .whitespacesAndNewlines)
                                if !trimmed.isEmpty {
                                    var updated = settings.menuBarConfig.normalized()
                                    if updated.customMonogramText != trimmed {
                                        updated.customMonogramText = trimmed
                                        settings.menuBarConfig = updated
                                    }
                                }
                            }
                            .onSubmit {
                                commitMonogramTextDraft()
                            }

                        if config.customMonogramText != MenuBarConfig.defaultMonogramText {
                            Button("还原 kk") {
                                monogramTextDraft = MenuBarConfig.defaultMonogramText
                                var updated = settings.menuBarConfig.normalized()
                                updated.customMonogramText = MenuBarConfig.defaultMonogramText
                                settings.menuBarConfig = updated
                            }
                            .buttonStyle(KKSecondaryButtonStyle())
                            .lineLimit(1)
                        }
                    }
                    .padding(.vertical, 7)
                }
            }
        }

        // 3. Display Format Card
        KKGroupedSection("显示格式", padding: KKSpace.md) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: KKSpace.md) {
                    Text("指标分隔符")
                        .font(KKFont.body)
                        .foregroundStyle(KKTheme.textPrimary)
                    Spacer(minLength: KKSpace.sm)
                    Picker(
                        "",
                        selection: Binding(
                            get: { config.separator },
                            set: { newSep in
                                var updated = settings.menuBarConfig.normalized()
                                updated.separator = newSep
                                settings.menuBarConfig = updated
                            }
                        )
                    ) {
                        Text("中点 ( · )").tag(" · ")
                        Text("空格").tag(" ")
                        Text("竖线 ( | )").tag(" | ")
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 240)
                }
                .padding(.vertical, 7)

                KKHairlineDivider()

                HStack(spacing: KKSpace.md) {
                    Text("紧凑格式")
                        .font(KKFont.body)
                        .foregroundStyle(KKTheme.textPrimary)
                    Spacer(minLength: KKSpace.sm)
                    Toggle(
                        "",
                        isOn: Binding(
                            get: { config.compactFormat },
                            set: { val in
                                var updated = settings.menuBarConfig.normalized()
                                updated.compactFormat = val
                                settings.menuBarConfig = updated
                            }
                        )
                    )
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
                }
                .padding(.vertical, 7)

                KKHairlineDivider()

                HStack(spacing: KKSpace.md) {
                    Text("显示指标图标")
                        .font(KKFont.body)
                        .foregroundStyle(KKTheme.textPrimary)
                    Spacer(minLength: KKSpace.sm)
                    Toggle(
                        "",
                        isOn: Binding(
                            get: { config.showIconsInMetrics },
                            set: { val in
                                var updated = settings.menuBarConfig.normalized()
                                updated.showIconsInMetrics = val
                                settings.menuBarConfig = updated
                            }
                        )
                    )
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
                }
                .padding(.vertical, 7)
            }
        }

        // 4. Metrics & Ordering Card (All 15 metrics)
        KKGroupedSection("显示内容与排序", padding: KKSpace.md) {
            Text("\(config.enabledMetricIDs.count) / \(config.items.count) 已开启")
                .font(KKFont.metaNumeric)
                .foregroundStyle(KKTheme.textSecondary)
        } content: {
            ForEach(Array(config.items.enumerated()), id: \.element.id) { index, item in
                let displayName = MenuBarFormatter.displayName(for: item.id)
                HStack(spacing: KKSpace.md) {
                    Image(systemName: MenuBarFormatter.symbolName(for: item.id))
                        .font(.system(size: 13, weight: .medium))
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(item.enabled ? KKTheme.accent : KKTheme.textSecondary)
                        .frame(width: 18)

                    Text(displayName)
                        .font(KKFont.body)
                        .foregroundStyle(KKTheme.textPrimary)

                    Spacer(minLength: KKSpace.sm)

                    HStack(spacing: 4) {
                        Button {
                            var updated = settings.menuBarConfig.normalized()
                            updated.moveItem(at: index, by: -1)
                            settings.menuBarConfig = updated
                        } label: {
                            Image(systemName: "chevron.up")
                                .font(.system(size: 10, weight: .semibold))
                                .frame(width: 22, height: 22)
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(index == 0 ? KKTheme.textTertiary.opacity(0.45) : KKTheme.textSecondary)
                        .disabled(index == 0)
                        .help("上移")
                        .accessibilityLabel("上移 \(displayName)")

                        Button {
                            var updated = settings.menuBarConfig.normalized()
                            updated.moveItem(at: index, by: 1)
                            settings.menuBarConfig = updated
                        } label: {
                            Image(systemName: "chevron.down")
                                .font(.system(size: 10, weight: .semibold))
                                .frame(width: 22, height: 22)
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(
                            index == config.items.count - 1
                                ? KKTheme.textTertiary.opacity(0.45)
                                : KKTheme.textSecondary
                        )
                        .disabled(index == config.items.count - 1)
                        .help("下移")
                        .accessibilityLabel("下移 \(displayName)")
                    }

                    Toggle(
                        "",
                        isOn: Binding(
                            get: { item.enabled },
                            set: { val in
                                var updated = settings.menuBarConfig.normalized()
                                updated.setEnabled(item.id, enabled: val)
                                settings.menuBarConfig = updated
                            }
                        )
                    )
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
                }
                .padding(.vertical, 8)

                if index < config.items.count - 1 {
                    KKHairlineDivider(leadingInset: 30)
                }
            }
        }
    }

    private func commitMonogramTextDraft() {
        let sanitized = MenuBarConfig.sanitizeMonogramText(monogramTextDraft)
        monogramTextDraft = sanitized
        var updated = settings.menuBarConfig.normalized()
        if updated.customMonogramText != sanitized {
            updated.customMonogramText = sanitized
            settings.menuBarConfig = updated
        }
    }

    @ViewBuilder
    private func menuBarPreviewIcon(config: MenuBarConfig) -> some View {
        switch config.iconStyle {
        case "hidden":
            EmptyView()
        case "sfSymbol":
            let validName = NSImage(systemSymbolName: config.customSymbolName, accessibilityDescription: nil) != nil
                ? config.customSymbolName
                : MenuBarConfig.defaultSymbolName
            Image(systemName: validName)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(KKTheme.textPrimary)
        case "customText":
            Text(config.customMonogramText)
                .font(KKFont.metaMediumNumeric)
                .foregroundStyle(KKTheme.textPrimary)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
        default:
            Text(config.customMonogramText)
                .font(.system(size: 9.5, weight: .bold))
                .foregroundStyle(KKTheme.textPrimary)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .padding(.horizontal, 4)
                .padding(.vertical, 1)
                .overlay(
                    RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                        .strokeBorder(KKTheme.textPrimary, lineWidth: 1.2)
                )
        }
    }

    // MARK: - Tab 2: Menu Bar Icon Hider

    @ViewBuilder
    private var hiderSettingsContent: some View {
        if module.hasPositionWarning && isHiderEnabled {
            positionWarningBanner
        }

        liveControlSection
        hiderOptionsSection
    }

    private var positionWarningBanner: some View {
        HStack(spacing: KKSpace.sm) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 13, weight: .semibold))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(KKTheme.statusWarning)
            Text("分隔符 | 位于折叠箭头右侧，请按住 ⌘ 拖回左侧或重置位置。")
                .font(KKFont.body)
                .foregroundStyle(KKTheme.textPrimary)
            Spacer(minLength: KKSpace.sm)
        }
        .padding(KKSpace.md)
        .background(
            RoundedRectangle(cornerRadius: KKSpace.radiusGroup, style: .continuous)
                .fill(KKTheme.statusWarning.opacity(0.09))
        )
        .overlay(
            RoundedRectangle(cornerRadius: KKSpace.radiusGroup, style: .continuous)
                .strokeBorder(KKTheme.statusWarning.opacity(0.30), lineWidth: 0.75)
        )
    }

    private var liveControlSection: some View {
        KKGroupedSection("实时控制") {
            if module.config.useAlwaysHiddenSection {
                KKStateBadge("两级隐藏", tone: .neutral)
            }
        } content: {
            VStack(alignment: .leading, spacing: KKSpace.md) {
                HStack(spacing: KKSpace.sm) {
                    if isHiderEnabled {
                        Button(module.isCollapsed ? "展开图标" : "收起图标") {
                            module.toggleCollapse(showFeedback: true)
                        }
                        .buttonStyle(KKPrimaryButtonStyle())

                        if module.config.useAlwaysHiddenSection {
                            Button(module.isShowingAlwaysHidden ? "隐藏次要图标" : "显示全部图标") {
                                if module.isShowingAlwaysHidden {
                                    module.expand(showFeedback: false)
                                } else {
                                    module.expandAllIncludingAlwaysHidden(showFeedback: true)
                                }
                            }
                            .buttonStyle(KKSecondaryButtonStyle())
                        }

                        Button("重置位置") {
                            module.resetPositions()
                        }
                        .buttonStyle(KKSecondaryButtonStyle())
                    } else {
                        Text("菜单栏收纳已停用")
                            .font(KKFont.body)
                            .foregroundStyle(KKTheme.textSecondary)
                    }

                    Spacer(minLength: 0)
                }
                .frame(minHeight: 28, alignment: .leading)

                menuBarSchematic
            }
        }
    }

    private var menuBarSchematic: some View {
        VStack(alignment: .leading, spacing: KKSpace.xs + 2) {
            HStack(spacing: 6) {
                if module.config.useAlwaysHiddenSection {
                    zonePill(
                        label: "始终隐藏",
                        icons: ["app.dashed", "gearshape"],
                        dimmed: module.isCollapsed || !module.isShowingAlwaysHidden
                    )

                    dividerSymbolPill(symbol: "⋮")
                }

                zonePill(
                    label: module.isCollapsed ? "已收起" : "常规隐藏区",
                    icons: ["wifi", "waveform", "bubble.left"],
                    dimmed: module.isCollapsed
                )

                dividerSymbolPill(symbol: "|")

                zonePill(
                    label: "常驻区",
                    icons: ["magnifyingglass"],
                    dimmed: false
                )

                HStack(spacing: 5) {
                    Image(systemName: module.isCollapsed ? "chevron.left" : "chevron.right")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(isHiderEnabled ? KKTheme.accent : KKTheme.textTertiary)
                        .frame(width: 22, height: 22)
                        .background(
                            Circle()
                                .fill(isHiderEnabled ? KKTheme.accentSubtle : Color.primary.opacity(0.05))
                        )
                    Image(systemName: "switch.2")
                        .font(.system(size: 11))
                        .foregroundStyle(KKTheme.textTertiary)
                    Text("14:00")
                        .font(KKFont.metaNumeric)
                        .foregroundStyle(KKTheme.textSecondary)
                }
            }
            .padding(.horizontal, KKSpace.md)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .trailing)
            .background(
                RoundedRectangle(cornerRadius: KKSpace.radiusInner, style: .continuous)
                    .fill(KKTheme.windowBackground)
            )
            .overlay(
                RoundedRectangle(cornerRadius: KKSpace.radiusInner, style: .continuous)
                    .strokeBorder(KKTheme.hairlineSeparator, lineWidth: 0.75)
            )

            Text(module.isCollapsed ? "点击菜单栏箭头展开隐藏图标" : "按住 ⌘ 拖动图标至 | 左侧")
                .font(KKFont.meta)
                .foregroundStyle(KKTheme.textTertiary)
        }
    }

    private func zonePill(label: String, icons: [String], dimmed: Bool) -> some View {
        HStack(spacing: 5) {
            ForEach(icons, id: \.self) { sym in
                Image(systemName: sym)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(dimmed ? KKTheme.textTertiary.opacity(0.45) : KKTheme.textSecondary)
            }
            Text(label)
                .font(KKFont.meta)
                .foregroundStyle(dimmed ? KKTheme.textTertiary : KKTheme.textSecondary)
                .lineLimit(1)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .background(
            Capsule()
                .fill(dimmed ? Color.primary.opacity(0.03) : Color.primary.opacity(0.06))
        )
        .overlay(
            Capsule()
                .strokeBorder(
                    dimmed ? KKTheme.hairlineSeparator.opacity(0.6) : KKTheme.hairlineSeparator,
                    style: StrokeStyle(lineWidth: 0.75, dash: dimmed ? [3, 2] : [])
                )
        )
    }

    private func dividerSymbolPill(symbol: String) -> some View {
        Text(symbol)
            .font(.system(size: 12, weight: .bold, design: .monospaced))
            .foregroundStyle(KKTheme.accent)
            .padding(.horizontal, 3)
    }

    private var hiderOptionsSection: some View {
        KKGroupedSection("收纳选项") {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text("启动时自动收起")
                        .font(KKFont.body)
                        .foregroundStyle(isHiderEnabled ? KKTheme.textPrimary : KKTheme.textTertiary)
                    Spacer()
                    Toggle(
                        "",
                        isOn: Binding(
                            get: { module.config.collapseOnLaunch },
                            set: { val in
                                var updated = module.config
                                updated.collapseOnLaunch = val
                                module.config = updated
                            }
                        )
                    )
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .disabled(!isHiderEnabled)
                }
                .padding(.vertical, 8)

                KKHairlineDivider()

                HStack {
                    Text("始终隐藏区")
                        .font(KKFont.body)
                        .foregroundStyle(isHiderEnabled ? KKTheme.textPrimary : KKTheme.textTertiary)
                    Spacer()
                    Toggle(
                        "",
                        isOn: Binding(
                            get: { module.config.useAlwaysHiddenSection },
                            set: { val in
                                var updated = module.config
                                updated.useAlwaysHiddenSection = val
                                module.config = updated
                            }
                        )
                    )
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .disabled(!isHiderEnabled)
                }
                .padding(.vertical, 8)

                KKHairlineDivider()

                HStack {
                    Text("展开后自动收起")
                        .font(KKFont.body)
                        .foregroundStyle(isHiderEnabled ? KKTheme.textPrimary : KKTheme.textTertiary)
                    Spacer()
                    Picker(
                        "",
                        selection: Binding(
                            get: { module.config.autoCollapseSeconds },
                            set: { sec in
                                var updated = module.config
                                updated.autoCollapseSeconds = sec
                                module.config = updated
                            }
                        )
                    ) {
                        ForEach(MenuBarHiderConfig.validAutoCollapseOptions, id: \.self) { sec in
                            Text(MenuBarHiderConfig.autoCollapseLabel(for: sec)).tag(sec)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 120)
                    .disabled(!isHiderEnabled)
                }
                .padding(.vertical, 8)

                KKHairlineDivider()

                HStack(spacing: KKSpace.sm) {
                    Text("收起 / 展开快捷键")
                        .font(KKFont.body)
                        .foregroundStyle(isHiderEnabled ? KKTheme.textPrimary : KKTheme.textTertiary)
                    Spacer()
                    if let keyText = toggleHotkeyText {
                        KKKeycap(keyText)
                    } else {
                        KKStateBadge("未设置", tone: .neutral)
                    }
                    if let onOpenHotkeys {
                        Button("快捷键…") {
                            onOpenHotkeys()
                        }
                        .buttonStyle(KKSecondaryButtonStyle())
                    }
                }
                .padding(.vertical, 8)
            }
        }
    }

    // MARK: - Hider Status Helpers

    private var hiderStatusBadgeText: String {
        guard isHiderEnabled && module.isRunning else { return "已停用" }
        if module.hasPositionWarning { return "分隔符需调整" }
        if module.isCollapsed { return "已收起" }
        if module.isShowingAlwaysHidden { return "已展开全部" }
        return "已展开"
    }

    private var hiderStatusBadgeTone: KKStateBadge.Tone {
        guard isHiderEnabled && module.isRunning else { return .neutral }
        if module.hasPositionWarning { return .warning }
        return module.isCollapsed ? .accent : .success
    }
}
