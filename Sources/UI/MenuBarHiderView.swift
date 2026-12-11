import AppKit
import SwiftUI

// MARK: - MenuBarHiderView

public struct MenuBarHiderView: View {
    @ObservedObject var module: MenuBarHiderModule
    @ObservedObject private var registry = ModuleRegistry.shared
    @ObservedObject private var hotkeyManager = HotkeyManager.shared

    public var onOpenHotkeys: (() -> Void)?

    public init(module: MenuBarHiderModule, onOpenHotkeys: (() -> Void)? = nil) {
        self.module = module
        self.onOpenHotkeys = onOpenHotkeys
    }

    private var isEnabled: Bool {
        registry.isModuleEnabled(module.id)
    }

    private var enabledBinding: Binding<Bool> {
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

    public var body: some View {
        KKFloatingPageShell("菜单栏收纳") {
            KKStateBadge(
                statusBadgeText,
                tone: statusBadgeTone,
                showDot: isEnabled && module.isRunning
            )

            Toggle("", isOn: enabledBinding)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
                .help(isEnabled ? "停用菜单栏收纳" : "启用菜单栏收纳")
                .accessibilityLabel("启用菜单栏收纳")

            KKHelpPopoverButton(
                title: "菜单栏收纳",
                tips: [
                    "按住 ⌘ 拖动菜单栏图标至竖线 | 左侧，点击箭头即可一键收起或展开。",
                    "竖线 | 与箭头同样可按住 ⌘ 自由调整位置，保持 | 在箭头左侧即可。",
                    "开启始终隐藏区后会新增虚线 ⋮，按住 ⌥ 并点击箭头可临时显示该区域。",
                    "菜单栏较拥挤看不到 | 时，可先点击重置位置再重新拖动摆放。",
                    "支持多显示器与不同分辨率自动适配，无隐藏图标数量上限。"
                ],
                helpText: "查看使用说明",
                width: 320
            )
        } content: {
            if module.hasPositionWarning && isEnabled {
                positionWarningBanner
            }

            liveControlSection
            optionsSection
        }
    }

    // MARK: - Warning Banner

    private var positionWarningBanner: some View {
        HStack(spacing: KKSpace.sm) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 13, weight: .semibold))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(KKTheme.statusWarning)
            Text("分隔符 | 位于折叠箭头右侧，已暂停收起。按住 ⌘ 将其拖回左侧或重置位置。")
                .font(KKFont.body)
                .foregroundStyle(KKTheme.textPrimary)
            Spacer(minLength: KKSpace.sm)
            Button("重置位置") {
                module.resetPositions()
            }
            .buttonStyle(KKSecondaryButtonStyle())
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

    // MARK: - Live Controls & Compact Schematic (First Screen Priority)

    private var liveControlSection: some View {
        KKGroupedSection("实时控制") {
            if module.config.useAlwaysHiddenSection {
                KKStateBadge("双分区", tone: .neutral)
            }
        } content: {
            VStack(alignment: .leading, spacing: KKSpace.md) {
                if isEnabled {
                    KKGlassControlGroup(spacing: KKSpace.sm) {
                        HStack(spacing: KKSpace.sm) {
                            Button(module.isCollapsed ? "展开图标" : "收起图标") {
                                module.toggleCollapse(showFeedback: true)
                            }
                            .buttonStyle(KKPrimaryButtonStyle())

                            if module.config.useAlwaysHiddenSection {
                                Button(module.isShowingAlwaysHidden ? "仅常规区" : "显示全部") {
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

                            Spacer(minLength: 0)
                        }
                    }
                } else {
                    HStack(spacing: KKSpace.sm) {
                        Text("模块已停用，顶部菜单栏图标已全部恢复显示")
                            .font(KKFont.body)
                            .foregroundStyle(KKTheme.textSecondary)
                        Spacer(minLength: KKSpace.sm)
                        Button("启用") {
                            enabledBinding.wrappedValue = true
                        }
                        .buttonStyle(KKPrimaryButtonStyle())
                    }
                }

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
                        .foregroundStyle(isEnabled ? KKTheme.accent : KKTheme.textTertiary)
                        .frame(width: 22, height: 22)
                        .background(
                            Circle()
                                .fill(isEnabled ? KKTheme.accentSubtle : Color.primary.opacity(0.05))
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

    // MARK: - Grouped Options

    private var optionsSection: some View {
        KKGroupedSection("收纳选项") {
            VStack(alignment: .leading, spacing: 0) {
                // Collapse on Launch
                HStack {
                    Text("启动时自动收起")
                        .font(KKFont.body)
                        .foregroundStyle(isEnabled ? KKTheme.textPrimary : KKTheme.textTertiary)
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
                    .disabled(!isEnabled)
                }
                .padding(.vertical, 8)

                KKHairlineDivider()

                // Always-Hidden Section
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("始终隐藏区")
                            .font(KKFont.body)
                            .foregroundStyle(isEnabled ? KKTheme.textPrimary : KKTheme.textTertiary)
                        Text("⌥ + 点击箭头临时显示始终隐藏区")
                            .font(KKFont.meta)
                            .foregroundStyle(KKTheme.textSecondary)
                    }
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
                    .disabled(!isEnabled)
                }
                .padding(.vertical, 8)

                KKHairlineDivider()

                // Auto-Collapse Delay
                HStack {
                    Text("展开后自动收起")
                        .font(KKFont.body)
                        .foregroundStyle(isEnabled ? KKTheme.textPrimary : KKTheme.textTertiary)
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
                    .disabled(!isEnabled)
                }
                .padding(.vertical, 8)

                KKHairlineDivider()

                // Global Shortcut Row
                HStack(spacing: KKSpace.sm) {
                    Text("收起 / 展开全局快捷键")
                        .font(KKFont.body)
                        .foregroundStyle(isEnabled ? KKTheme.textPrimary : KKTheme.textTertiary)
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

    // MARK: - Status Helpers

    private var statusBadgeText: String {
        guard isEnabled && module.isRunning else { return "已停用" }
        if module.hasPositionWarning { return "分隔符需调整" }
        if module.isCollapsed { return "已收起" }
        if module.isShowingAlwaysHidden { return "已展开全部" }
        return "已展开"
    }

    private var statusBadgeTone: KKStateBadge.Tone {
        guard isEnabled && module.isRunning else { return .neutral }
        if module.hasPositionWarning { return .warning }
        return module.isCollapsed ? .accent : .success
    }
}
