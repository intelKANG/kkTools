import AppKit
import Carbon
import SwiftUI
import UniformTypeIdentifiers

public struct QuickShortcutsView: View {
    public enum ModeTab: String, CaseIterable, Identifiable, Hashable {
        case globalHotkeys = "全局快捷键"
        case direct = "应用直达"
        case leader = "快捷键面板"

        public var id: String { rawValue }

        var icon: String {
            switch self {
            case .globalHotkeys: return "keyboard"
            case .direct: return "command.square"
            case .leader: return "list.bullet.indent"
            }
        }
    }

    @ObservedObject private var module: QuickShortcutsModule
    @ObservedObject private var registry = ModuleRegistry.shared
    @ObservedObject private var hotkeyManager = HotkeyManager.shared
    @ObservedObject private var settings = SettingsStore.shared

    private var externalTab: Binding<ModeTab>?
    @State private var localTab: ModeTab = .globalHotkeys
    @State private var recordingTargetID: String?
    @State private var conflictMessage: String?
    @State private var conflictIsSystemShortcut: Bool = false

    // Direct shortcut editor sheet state
    @State private var showingDirectEditor = false
    @State private var editingDirectItem: DirectShortcutItem?

    // Leader node editor sheet state
    @State private var leaderEditorContext: LeaderEditorContext?

    private struct LeaderEditorContext: Identifiable {
        let id = UUID()
        let parentID: UUID
        let existing: LeaderNode?
        let initialIsGroup: Bool
    }

    private struct GlobalHotkeyModuleGroup: Identifiable {
        let moduleId: String
        let moduleName: String
        let entries: [HotkeyManager.RegisteredEntry]

        var id: String { moduleId }
    }

    public init(module: QuickShortcutsModule, selectedTab: Binding<ModeTab>? = nil) {
        self.module = module
        self.externalTab = selectedTab
        _localTab = State(initialValue: selectedTab?.wrappedValue ?? .globalHotkeys)
    }

    private var activeTab: ModeTab {
        externalTab?.wrappedValue ?? localTab
    }

    private func setActiveTab(_ tab: ModeTab) {
        if let externalTab {
            externalTab.wrappedValue = tab
        } else {
            localTab = tab
        }
    }

    public var body: some View {
        KKFloatingPageShell(scrollable: true) {
            modeSwitcherBar
        } trailing: {
            switch activeTab {
            case .globalHotkeys:
                Button("全部恢复默认") {
                    resetAllGlobalHotkeys()
                }
                .buttonStyle(KKSecondaryButtonStyle())
                .disabled(globalHotkeyEntries.isEmpty)
                .lineLimit(1)

            case .direct:
                Button("添加快捷键") {
                    stopRecording()
                    editingDirectItem = nil
                    showingDirectEditor = true
                }
                .buttonStyle(KKPrimaryButtonStyle())

            case .leader:
                Button("添加动作") {
                    stopRecording()
                    leaderEditorContext = LeaderEditorContext(
                        parentID: module.leaderRoot.id,
                        existing: nil,
                        initialIsGroup: false
                    )
                }
                .buttonStyle(KKPrimaryButtonStyle())

                KKHelpPopoverButton(
                    title: "使用技巧",
                    tips: [
                        "按下触发快捷键弹出面板，再按字母键执行动作，兼容中文输入法。",
                        "按住 ⌥ 可连续触发多个动作，按住 ⌃ 可一次运行整组动作。"
                    ],
                    helpText: "快捷键面板使用技巧",
                    width: 280
                )
            }
        } content: {
            if activeTab != .globalHotkeys {
                KKModuleDisabledBanner(moduleId: module.id, moduleName: module.name)
            }

            if let conflict = conflictMessage {
                conflictBanner(conflict)
            }

            switch activeTab {
            case .globalHotkeys:
                globalHotkeysSection
            case .direct:
                directShortcutsSection
            case .leader:
                leaderKeySection
            }
        }
        .onChange(of: activeTab) { _, _ in
            stopRecording()
            conflictMessage = nil
            conflictIsSystemShortcut = false
        }
        .onDisappear {
            stopRecording()
        }
        .sheet(isPresented: $showingDirectEditor) {
            DirectShortcutEditorSheet(existing: editingDirectItem) { saved in
                if editingDirectItem != nil {
                    module.updateDirectShortcut(saved)
                    HUDToast.shared.show("已更新 \(saved.resolvedTitle)", style: .success)
                } else {
                    module.addDirectShortcut(saved)
                    HUDToast.shared.show("已添加 \(saved.resolvedTitle)", style: .success)
                }
            }
        }
        .sheet(item: $leaderEditorContext) { ctx in
            LeaderNodeEditorSheet(
                existing: ctx.existing,
                initialIsGroup: ctx.initialIsGroup
            ) { saved in
                if ctx.existing != nil {
                    module.updateLeaderNode(saved)
                    HUDToast.shared.show("已更新 \(saved.resolvedTitle)", style: .success)
                } else {
                    module.addLeaderNode(saved, toParentID: ctx.parentID)
                    HUDToast.shared.show("已添加 \(saved.resolvedTitle)", style: .success)
                }
            }
        }
    }

    // MARK: - Toolbar Mode Switcher

    private var modeSwitcherBar: some View {
        KKSegmentedControl(
            items: ModeTab.allCases,
            selection: activeTab,
            onSelect: { setActiveTab($0) },
            title: { $0.rawValue },
            icon: { $0.icon }
        )
    }

    // MARK: - Conflict Banner

    private func conflictBanner(_ message: String) -> some View {
        HStack(spacing: KKSpace.sm) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 13, weight: .semibold))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(KKTheme.statusWarning)
            Text(message)
                .font(KKFont.meta)
                .foregroundStyle(KKTheme.textPrimary)
            Spacer(minLength: KKSpace.sm)
            if conflictIsSystemShortcut {
                Button("键盘设置") {
                    openKeyboardSettings()
                }
                .buttonStyle(KKSecondaryButtonStyle())
                .lineLimit(1)
            }

            Button("关闭") {
                conflictMessage = nil
                conflictIsSystemShortcut = false
            }
            .buttonStyle(.plain)
            .font(KKFont.metaMedium)
            .foregroundStyle(KKTheme.textSecondary)
            .lineLimit(1)
        }
        .padding(.horizontal, KKSpace.md)
        .padding(.vertical, KKSpace.sm)
        .background(
            RoundedRectangle(cornerRadius: KKSpace.radiusGroup, style: .continuous)
                .fill(KKTheme.statusWarning.opacity(0.09))
        )
        .overlay(
            RoundedRectangle(cornerRadius: KKSpace.radiusGroup, style: .continuous)
                .strokeBorder(KKTheme.statusWarning.opacity(0.30), lineWidth: 0.75)
        )
    }

    // MARK: - Tab 0: Global Hotkeys (Grouped by Module)

    private var globalHotkeyEntries: [HotkeyManager.RegisteredEntry] {
        hotkeyManager.allActions().filter { !$0.action.id.hasPrefix("quick_shortcuts.direct.") }
    }

    private var globalHotkeyGroups: [GlobalHotkeyModuleGroup] {
        let grouped = Dictionary(grouping: globalHotkeyEntries, by: \.moduleId)
        let orderedIds = registry.modules.map(\.id)
        let extraIds = grouped.keys.filter { !orderedIds.contains($0) }.sorted()
        let allIds = orderedIds + extraIds
        return allIds.compactMap { moduleId in
            guard let items = grouped[moduleId], !items.isEmpty else { return nil }
            return GlobalHotkeyModuleGroup(
                moduleId: moduleId,
                moduleName: moduleDisplayName(moduleId),
                entries: items
            )
        }
    }

    @ViewBuilder
    private var globalHotkeysSection: some View {
        let groups = globalHotkeyGroups
        if groups.isEmpty {
            KKPlatter(padding: KKSpace.lg) {
                KKEmptyState(
                    icon: "keyboard",
                    title: "当前没有已注册的全局快捷键",
                    detail: "请先在“设置”中启用需要快捷键的模块。"
                )
            }
        } else {
            ForEach(Array(groups.enumerated()), id: \.element.id) { _, group in
                KKGroupedSection(group.moduleName, padding: KKSpace.md) {
                    Text("\(group.entries.count) 项")
                        .font(KKFont.metaNumeric)
                        .foregroundStyle(KKTheme.textSecondary)
                        .lineLimit(1)
                } content: {
                    ForEach(Array(group.entries.enumerated()), id: \.element.action.id) { index, entry in
                        globalHotkeyRow(entry)
                        if index < group.entries.count - 1 {
                            KKHairlineDivider()
                        }
                    }
                }
            }
        }
    }

    private func globalHotkeyRow(_ entry: HotkeyManager.RegisteredEntry) -> some View {
        let actionId = entry.action.id
        let recID = "global:\(actionId)"
        let regErr = hotkeyManager.registrationError(forActionId: actionId)
        let sysWarn = hotkeyManager.systemConflictWarning(forActionId: actionId)

        return HStack(spacing: KKSpace.sm) {
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.action.title)
                    .font(KKFont.body)
                    .foregroundStyle(KKTheme.textPrimary)
                    .lineLimit(1)

                if let regErr {
                    HStack(spacing: KKSpace.xs) {
                        Text(regErr)
                            .font(KKFont.meta)
                            .foregroundStyle(KKTheme.statusDanger)
                            .lineLimit(1)
                        Button("键盘设置") {
                            openKeyboardSettings()
                        }
                        .buttonStyle(.plain)
                        .font(KKFont.metaMedium)
                        .foregroundStyle(KKTheme.accent)
                        .lineLimit(1)
                    }
                } else if let sysWarn {
                    HStack(spacing: KKSpace.xs) {
                        Text(sysWarn)
                            .font(KKFont.meta)
                            .foregroundStyle(KKTheme.statusWarning)
                            .lineLimit(1)
                        Button("键盘设置") {
                            openKeyboardSettings()
                        }
                        .buttonStyle(.plain)
                        .font(KKFont.metaMedium)
                        .foregroundStyle(KKTheme.accent)
                        .lineLimit(1)
                    }
                }
            }

            Spacer(minLength: KKSpace.sm)

            KKShortcutRecorder(
                binding: entry.binding,
                isRecording: recordingTargetID == recID,
                hasError: regErr != nil,
                hasWarning: sysWarn != nil,
                onStartRecording: {
                    startRecording(targetID: recID)
                },
                onCancelRecording: {
                    if recordingTargetID == recID {
                        stopRecording()
                    }
                },
                onClearShortcut: {
                    stopRecording()
                    conflictMessage = nil
                    conflictIsSystemShortcut = false
                    hotkeyManager.updateBinding(nil, forActionId: actionId, settings: settings)
                },
                onRecordCandidate: { candidate in
                    applyGlobalHotkeyCandidate(candidate, for: actionId, currentBinding: entry.binding)
                }
            )
            .frame(width: 112, height: 26)

            if entry.binding != nil {
                Button {
                    stopRecording()
                    conflictMessage = nil
                    conflictIsSystemShortcut = false
                    hotkeyManager.updateBinding(nil, forActionId: actionId, settings: settings)
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(KKTheme.textTertiary)
                        .frame(width: 20, height: 20)
                }
                .buttonStyle(.plain)
                .help("清除此快捷键")
                .accessibilityLabel("清除 \(entry.action.title) 快捷键")
            } else {
                Color.clear.frame(width: 20, height: 20)
            }

            Button("恢复默认") {
                stopRecording()
                conflictMessage = nil
                conflictIsSystemShortcut = false
                hotkeyManager.resetToDefault(
                    forActionId: actionId,
                    settings: settings
                )
                if let sysErr = hotkeyManager.registrationError(forActionId: actionId) {
                    conflictMessage = sysErr
                    conflictIsSystemShortcut = true
                } else if let warn = hotkeyManager.systemConflictWarning(forActionId: actionId) {
                    conflictMessage = warn
                    conflictIsSystemShortcut = true
                }
            }
            .buttonStyle(.plain)
            .font(KKFont.meta)
            .foregroundStyle(KKTheme.textSecondary)
            .lineLimit(1)
        }
        .padding(.vertical, 7)
    }

    private func resetAllGlobalHotkeys() {
        stopRecording()
        conflictMessage = nil
        conflictIsSystemShortcut = false
        let entries = globalHotkeyEntries
        for entry in entries {
            hotkeyManager.resetToDefault(forActionId: entry.action.id, settings: settings)
        }
        if let firstErr = entries.compactMap({ hotkeyManager.registrationError(forActionId: $0.action.id) }).first {
            conflictMessage = firstErr
            conflictIsSystemShortcut = true
        } else if let firstWarn = entries.compactMap({ hotkeyManager.systemConflictWarning(forActionId: $0.action.id) }).first {
            conflictMessage = firstWarn
            conflictIsSystemShortcut = true
        }
        HUDToast.shared.show("已恢复全部全局快捷键默认设置", style: .info)
    }

    private func applyGlobalHotkeyCandidate(
        _ candidate: HotkeyBinding,
        for actionId: String,
        currentBinding: HotkeyBinding?
    ) {
        let formatted = HotkeyManager.format(binding: candidate)

        // 1. Check conflict against other kkTools actions (including direct & leader shortcuts)
        if let conflict = hotkeyManager.conflict(for: candidate, excludingActionId: actionId) {
            NSSound.beep()
            stopRecording()
            conflictMessage = "快捷键 \(formatted) 与 \(conflict.title) 冲突，请更换其他组合键。"
            conflictIsSystemShortcut = false
            return
        }

        // 2. Check conflict against kkTools' own NSApp.mainMenu (`⌘Q`, `⌘W`, `⌘M`, `⌘C`, `⌘V`, etc.)
        if candidate != currentBinding,
           let menuTitle = HotkeyManager.mainMenuConflictTitle(for: candidate) {
            NSSound.beep()
            stopRecording()
            conflictMessage = "快捷键 \(formatted) 已被应用菜单 \(menuTitle) 保留，请更换其他组合键。"
            conflictIsSystemShortcut = false
            return
        }

        // 3. Resume global hotkeys first so updateBinding immediately registers with Carbon and checks OS Symbolic HotKeys
        stopRecording()
        conflictMessage = nil
        conflictIsSystemShortcut = false
        hotkeyManager.updateBinding(candidate, forActionId: actionId, settings: settings)

        if let sysErr = hotkeyManager.registrationError(forActionId: actionId) {
            conflictMessage = sysErr
            conflictIsSystemShortcut = true
        } else if let sysDesc = HotkeyManager.systemShortcutDescription(for: candidate) {
            conflictMessage = "快捷键 \(formatted) 已被系统 \(sysDesc) 占用，可能被优先拦截。"
            conflictIsSystemShortcut = true
        }
    }

    private func moduleDisplayName(_ id: String) -> String {
        registry.module(id: id)?.name ?? id
    }

    // MARK: - Tab 1: Direct Shortcuts

    private var directShortcutsSection: some View {
        Group {
            if module.directShortcuts.isEmpty {
                KKGroupedSection {
                    KKEmptyState(
                        icon: "command.square",
                        title: "尚未添加直达快捷键"
                    )
                }
            } else {
                KKGroupedSection("直达列表", padding: 0) {
                    Text("\(module.directShortcuts.count) 项")
                        .font(KKFont.metaNumeric)
                        .foregroundStyle(KKTheme.textSecondary)
                } content: {
                    ForEach(Array(module.directShortcuts.enumerated()), id: \.element.id) { index, item in
                        directShortcutRow(item)
                        if index < module.directShortcuts.count - 1 {
                            KKHairlineDivider(leadingInset: 52)
                        }
                    }
                }
            }
        }
    }

    private func directShortcutRow(_ item: DirectShortcutItem) -> some View {
        let recID = "direct:\(item.id.uuidString)"
        let regError = hotkeyManager.registrationErrors[item.actionID]
        let sysWarning = hotkeyManager.systemConflictWarnings[item.actionID]

        return HStack(spacing: KKSpace.md) {
            actionIconView(kind: item.actionKind, value: item.value)
                .frame(width: 24, height: 24)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: KKSpace.xs) {
                    Text(item.resolvedTitle)
                        .font(KKFont.bodyMedium)
                        .foregroundStyle(item.enabled ? KKTheme.textPrimary : KKTheme.textTertiary)
                        .lineLimit(1)
                        .layoutPriority(1)
                    KKStateBadge(item.actionKind.displayName, tone: .neutral)
                    if item.actionKind == .application && item.toggleHideIfFrontmost {
                        KKStateBadge("再按隐藏", tone: .accent)
                    }
                }
                Text(item.value)
                    .font(KKFont.monoMeta)
                    .foregroundStyle(KKTheme.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                if let err = regError {
                    HStack(spacing: KKSpace.xs) {
                        Text(err)
                            .font(KKFont.meta)
                            .foregroundStyle(KKTheme.statusDanger)
                            .lineLimit(1)
                        Button("键盘设置") {
                            openKeyboardSettings()
                        }
                        .buttonStyle(.plain)
                        .font(KKFont.metaMedium)
                        .foregroundStyle(KKTheme.accent)
                        .lineLimit(1)
                    }
                } else if let warn = sysWarning {
                    HStack(spacing: KKSpace.xs) {
                        Text(warn)
                            .font(KKFont.meta)
                            .foregroundStyle(KKTheme.statusWarning)
                            .lineLimit(1)
                        Button("键盘设置") {
                            openKeyboardSettings()
                        }
                        .buttonStyle(.plain)
                        .font(KKFont.metaMedium)
                        .foregroundStyle(KKTheme.accent)
                        .lineLimit(1)
                    }
                }
            }

            Spacer(minLength: KKSpace.sm)

            KKShortcutRecorder(
                binding: item.binding,
                isRecording: recordingTargetID == recID,
                hasError: regError != nil,
                hasWarning: sysWarning != nil,
                onStartRecording: {
                    startRecording(targetID: recID)
                },
                onCancelRecording: {
                    if recordingTargetID == recID {
                        stopRecording()
                    }
                },
                onClearShortcut: {
                    stopRecording()
                    conflictMessage = nil
                    conflictIsSystemShortcut = false
                    _ = module.setDirectShortcutBinding(id: item.id, binding: nil)
                },
                onRecordCandidate: { candidate in
                    if candidate != item.binding,
                       let menuTitle = HotkeyManager.mainMenuConflictTitle(for: candidate) {
                        NSSound.beep()
                        stopRecording()
                        let formatted = HotkeyManager.format(binding: candidate)
                        conflictMessage = "快捷键 \(formatted) 已被应用菜单 \(menuTitle) 保留，请更换其他组合键。"
                        conflictIsSystemShortcut = false
                        return
                    }
                    stopRecording()
                    if let err = module.setDirectShortcutBinding(id: item.id, binding: candidate) {
                        NSSound.beep()
                        conflictMessage = err
                        conflictIsSystemShortcut = false
                    } else if let sysErr = hotkeyManager.registrationError(forActionId: item.actionID) {
                        conflictMessage = sysErr
                        conflictIsSystemShortcut = true
                    } else if let sysDesc = HotkeyManager.systemShortcutDescription(for: candidate) {
                        let formatted = HotkeyManager.format(binding: candidate)
                        conflictMessage = "快捷键 \(formatted) 已被系统 \(sysDesc) 占用，可能被优先拦截。"
                        conflictIsSystemShortcut = true
                    } else {
                        conflictMessage = nil
                        conflictIsSystemShortcut = false
                    }
                }
            )
            .frame(width: 112, height: 26)

            Toggle(
                "",
                isOn: Binding(
                    get: { item.enabled },
                    set: { enabled in
                        var copy = item
                        copy.enabled = enabled
                        module.updateDirectShortcut(copy)
                    }
                )
            )
            .labelsHidden()
            .toggleStyle(.switch)
            .controlSize(.small)
            .accessibilityLabel("启用 \(item.resolvedTitle)")

            Button {
                module.execute(directItem: item)
            } label: {
                Image(systemName: "play.fill")
                    .font(.system(size: 11))
                    .frame(width: 22, height: 22)
            }
            .buttonStyle(.plain)
            .foregroundStyle(KKTheme.textSecondary)
            .help("测试运行")
            .accessibilityLabel("测试运行 \(item.resolvedTitle)")

            Button {
                stopRecording()
                editingDirectItem = item
                showingDirectEditor = true
            } label: {
                Image(systemName: "pencil")
                    .font(.system(size: 12))
                    .frame(width: 22, height: 22)
            }
            .buttonStyle(.plain)
            .foregroundStyle(KKTheme.textSecondary)
            .help("编辑")
            .accessibilityLabel("编辑 \(item.resolvedTitle)")

            Button {
                stopRecording()
                module.deleteDirectShortcut(id: item.id)
                HUDToast.shared.show("已删除 \(item.resolvedTitle)", style: .info)
            } label: {
                Image(systemName: "trash")
                    .font(.system(size: 12))
                    .frame(width: 22, height: 22)
            }
            .buttonStyle(.plain)
            .foregroundStyle(KKTheme.textSecondary)
            .help("删除")
            .accessibilityLabel("删除 \(item.resolvedTitle)")
        }
        .padding(.horizontal, KKSpace.md)
        .padding(.vertical, 10)
    }

    // MARK: - Tab 2: LeaderKey Tree

    private var leaderKeySection: some View {
        let leaderRecID = "leader_trigger"
        let leaderEntry = hotkeyManager.entries[QuickShortcutsModule.leaderHotkeyActionID]
        let leaderRegError = hotkeyManager.registrationErrors[QuickShortcutsModule.leaderHotkeyActionID]
        let leaderSysWarn = hotkeyManager.systemConflictWarnings[QuickShortcutsModule.leaderHotkeyActionID]

        return VStack(alignment: .leading, spacing: KKSpace.lg) {
            KKGroupedSection("面板触发设置") {
                HStack(spacing: KKSpace.xs) {
                    Button("导入 JSON") {
                        importLeaderKeyJSON()
                    }
                    .buttonStyle(KKSecondaryButtonStyle())

                    Button("导出 JSON") {
                        exportLeaderKeyJSON()
                    }
                    .buttonStyle(KKSecondaryButtonStyle())

                    Button("恢复默认") {
                        module.resetLeaderTreeToDefault()
                        HUDToast.shared.show("已恢复默认面板动作", style: .info)
                    }
                    .buttonStyle(KKSecondaryButtonStyle())
                }
            } content: {
                VStack(alignment: .leading, spacing: KKSpace.sm) {
                    HStack(spacing: KKSpace.md) {
                        Text("触发快捷键")
                            .font(KKFont.bodyMedium)
                            .foregroundStyle(KKTheme.textPrimary)
                        Spacer(minLength: KKSpace.sm)
                        HStack(spacing: KKSpace.sm) {
                            KKShortcutRecorder(
                                binding: leaderEntry?.binding,
                                isRecording: recordingTargetID == leaderRecID,
                                hasError: leaderRegError != nil,
                                hasWarning: leaderSysWarn != nil,
                                onStartRecording: {
                                    startRecording(targetID: leaderRecID)
                                },
                                onCancelRecording: {
                                    if recordingTargetID == leaderRecID {
                                        stopRecording()
                                    }
                                },
                                onClearShortcut: {
                                    stopRecording()
                                    conflictMessage = nil
                                    conflictIsSystemShortcut = false
                                    hotkeyManager.updateBinding(
                                        nil,
                                        forActionId: QuickShortcutsModule.leaderHotkeyActionID,
                                        settings: settings
                                    )
                                },
                                onRecordCandidate: { candidate in
                                    applyGlobalHotkeyCandidate(
                                        candidate,
                                        for: QuickShortcutsModule.leaderHotkeyActionID,
                                        currentBinding: leaderEntry?.binding
                                    )
                                }
                            )
                            .frame(width: 112, height: 26)

                            Button("预览面板") {
                                stopRecording()
                                module.showLeaderOverlay()
                            }
                            .buttonStyle(KKSecondaryButtonStyle())
                        }
                    }

                    if let err = leaderRegError {
                        HStack(spacing: KKSpace.xs) {
                            Text(err)
                                .font(KKFont.meta)
                                .foregroundStyle(KKTheme.statusDanger)
                            Spacer(minLength: KKSpace.sm)
                            Button("键盘设置") {
                                openKeyboardSettings()
                            }
                            .buttonStyle(KKSecondaryButtonStyle())
                        }
                    } else if let warn = leaderSysWarn {
                        HStack(spacing: KKSpace.xs) {
                            Text(warn)
                                .font(KKFont.meta)
                                .foregroundStyle(KKTheme.statusWarning)
                            Spacer(minLength: KKSpace.sm)
                            Button("键盘设置") {
                                openKeyboardSettings()
                            }
                            .buttonStyle(KKSecondaryButtonStyle())
                        }
                    }
                }
            }

            if !module.validationIssues.isEmpty {
                KKPlatter(padding: KKSpace.md) {
                    VStack(alignment: .leading, spacing: KKSpace.xs) {
                        HStack(spacing: KKSpace.xs) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .symbolRenderingMode(.hierarchical)
                                .foregroundStyle(KKTheme.statusWarning)
                            Text("配置冲突（\(module.validationIssues.count) 项）")
                                .font(KKFont.bodyMediumNumeric)
                                .foregroundStyle(KKTheme.textPrimary)
                        }
                        ForEach(Array(module.validationIssues.enumerated()), id: \.offset) { _, issue in
                            Text("• \(issue.message)")
                                .font(KKFont.meta)
                                .foregroundStyle(KKTheme.textSecondary)
                        }
                    }
                }
            }

            KKGroupedSection("动作列表", padding: 0) {
                Button("+ 新建分组") {
                    leaderEditorContext = LeaderEditorContext(
                        parentID: module.leaderRoot.id,
                        existing: nil,
                        initialIsGroup: true
                    )
                }
                .buttonStyle(KKSecondaryButtonStyle())
            } content: {
                if module.leaderRoot.children.isEmpty {
                    KKEmptyState(
                        icon: "list.bullet.indent",
                        title: "暂无面板动作"
                    )
                } else {
                    ForEach(Array(module.leaderRoot.children.enumerated()), id: \.element.id) { idx, child in
                        leaderTreeNodeView(child, parentID: module.leaderRoot.id, depth: 0)
                        if idx < module.leaderRoot.children.count - 1 {
                            KKHairlineDivider(leadingInset: KKSpace.md)
                        }
                    }
                }
            }
        }
    }

    private func leaderTreeNodeView(_ node: LeaderNode, parentID: UUID, depth: Int) -> AnyView {
        AnyView(
            VStack(spacing: 0) {
                HStack(spacing: KKSpace.sm) {
                    if depth > 0 {
                        Spacer()
                            .frame(width: CGFloat(depth) * 20)
                    }

                    Text(node.normalizedKey.isEmpty ? "?" : node.normalizedKey.uppercased())
                        .font(KKFont.monoMetaNumeric)
                        .foregroundStyle(KKTheme.textPrimary)
                        .frame(width: 24, height: 22)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(Color.primary.opacity(0.06))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .strokeBorder(Color.primary.opacity(0.14), lineWidth: 0.75)
                        )

                    if node.isGroup {
                        Image(systemName: "folder.fill")
                            .font(.system(size: 13))
                            .symbolRenderingMode(.hierarchical)
                            .foregroundStyle(KKTheme.accent)
                            .frame(width: 18)
                    } else {
                        actionIconView(kind: node.actionKind, value: node.value)
                            .frame(width: 18, height: 18)
                    }

                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: KKSpace.xs) {
                            Text(node.resolvedTitle)
                                .font(node.isGroup ? KKFont.bodyMedium : KKFont.body)
                                .foregroundStyle(KKTheme.textPrimary)
                                .lineLimit(1)
                                .layoutPriority(1)
                            if node.isGroup {
                                KKStateBadge("\(node.children.count) 项", tone: .neutral)
                            } else {
                                KKStateBadge(node.actionKind.displayName, tone: .neutral)
                            }
                        }
                        if !node.isGroup && !node.value.isEmpty {
                            Text(node.value)
                                .font(KKFont.monoMeta)
                                .foregroundStyle(KKTheme.textTertiary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                    }

                    Spacer(minLength: KKSpace.sm)

                    if node.isGroup {
                        HStack(spacing: KKSpace.xs) {
                            Button("+ 子动作") {
                                leaderEditorContext = LeaderEditorContext(
                                    parentID: node.id,
                                    existing: nil,
                                    initialIsGroup: false
                                )
                            }
                            .buttonStyle(KKGlassCapsuleButtonStyle(isSelected: false, horizontalPadding: 8, verticalPadding: 3))

                            Button("+ 子分组") {
                                leaderEditorContext = LeaderEditorContext(
                                    parentID: node.id,
                                    existing: nil,
                                    initialIsGroup: true
                                )
                            }
                            .buttonStyle(KKGlassCapsuleButtonStyle(isSelected: false, horizontalPadding: 8, verticalPadding: 3))
                        }
                    } else {
                        Button {
                            module.execute(leaderNode: node)
                        } label: {
                            Image(systemName: "play.fill")
                                .font(.system(size: 11))
                                .frame(width: 22, height: 22)
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(KKTheme.textSecondary)
                        .help("测试运行")
                        .accessibilityLabel("测试运行 \(node.resolvedTitle)")
                    }

                    Button {
                        leaderEditorContext = LeaderEditorContext(
                            parentID: parentID,
                            existing: node,
                            initialIsGroup: node.isGroup
                        )
                    } label: {
                        Image(systemName: "pencil")
                            .font(.system(size: 12))
                            .frame(width: 22, height: 22)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(KKTheme.textSecondary)
                    .help("编辑")
                    .accessibilityLabel("编辑 \(node.resolvedTitle)")

                    Button {
                        module.deleteLeaderNode(id: node.id)
                        HUDToast.shared.show("已删除 \(node.resolvedTitle)", style: .info)
                    } label: {
                        Image(systemName: "trash")
                            .font(.system(size: 12))
                            .frame(width: 22, height: 22)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(KKTheme.textSecondary)
                    .help("删除")
                    .accessibilityLabel("删除 \(node.resolvedTitle)")
                }
                .padding(.horizontal, KKSpace.md)
                .padding(.vertical, 8)

                if node.isGroup && !node.children.isEmpty {
                    ForEach(node.children) { child in
                        KKHairlineDivider(leadingInset: CGFloat(depth + 1) * 20 + KKSpace.md)
                        leaderTreeNodeView(child, parentID: node.id, depth: depth + 1)
                    }
                }
            }
        )
    }

    // MARK: - Helpers

    @ViewBuilder
    private func actionIconView(kind: ShortcutActionKind, value: String) -> some View {
        if kind == .application {
            let expanded = (value as NSString).expandingTildeInPath
            if FileManager.default.fileExists(atPath: expanded) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: expanded))
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
            } else {
                Image(systemName: kind.symbolName)
                    .font(.system(size: 13))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(KKTheme.textSecondary)
            }
        } else {
            Image(systemName: kind.symbolName)
                .font(.system(size: 13))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(KKTheme.textSecondary)
        }
    }

    private func startRecording(targetID: String) {
        conflictMessage = nil
        conflictIsSystemShortcut = false
        recordingTargetID = targetID
        hotkeyManager.setSuspended(true)
    }

    private func stopRecording() {
        let wasRecording = (recordingTargetID != nil)
        recordingTargetID = nil
        if wasRecording || hotkeyManager.isSuspended {
            hotkeyManager.setSuspended(false)
        }
    }

    private func openKeyboardSettings() {
        let modern = URL(string: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension")
        let legacy = URL(string: "x-apple.systempreferences:com.apple.preference.keyboard?Shortcuts")
        if let modern, NSWorkspace.shared.open(modern) {
            return
        }
        if let legacy {
            NSWorkspace.shared.open(legacy)
        }
    }

    private func importLeaderKeyJSON() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.title = "导入快捷键面板配置"
        if panel.runModal() == .OK, let url = panel.url {
            do {
                let data = try Data(contentsOf: url)
                let count = try module.importLeaderKeyJSON(data)
                HUDToast.shared.show("已导入 \(count) 个快捷动作", style: .success)
            } catch {
                HUDToast.shared.show("导入失败：\(error.localizedDescription)", style: .error)
            }
        }
    }

    private func exportLeaderKeyJSON() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "leaderkey-config.json"
        panel.title = "导出快捷键面板配置"
        if panel.runModal() == .OK, let url = panel.url {
            do {
                let data = try module.exportLeaderKeyJSON()
                try data.write(to: url, options: .atomic)
                HUDToast.shared.show("已导出配置到 \(url.lastPathComponent)", style: .success)
            } catch {
                HUDToast.shared.show("导出失败：\(error.localizedDescription)", style: .error)
            }
        }
    }
}

// MARK: - Direct Shortcut Editor Sheet

private struct DirectShortcutEditorSheet: View {
    @Environment(\.dismiss) private var dismiss

    let existing: DirectShortcutItem?
    let onSave: (DirectShortcutItem) -> Void

    @State private var name: String = ""
    @State private var actionKind: ShortcutActionKind = .application
    @State private var value: String = ""
    @State private var toggleHideIfFrontmost: Bool = true
    @State private var showOutputHUD: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: KKSpace.md) {
            KKEditorHeading(title: existing == nil ? "添加直达快捷键" : "编辑直达快捷键", symbol: "command", tint: .indigo)

            VStack(alignment: .leading, spacing: KKSpace.sm) {
                Text("动作类型")
                    .font(KKFont.metaMedium)
                    .foregroundStyle(KKTheme.textSecondary)
                KKSegmentedControl(
                    items: ShortcutActionKind.allCases,
                    selection: $actionKind,
                    title: { shortActionKindTitle($0) }
                )
            }

            VStack(alignment: .leading, spacing: KKSpace.xs) {
                Text(targetFieldTitle(actionKind))
                    .font(KKFont.metaMedium)
                    .foregroundStyle(KKTheme.textSecondary)
                HStack(spacing: KKSpace.sm) {
                    TextField(actionKind.valuePlaceholder, text: $value)
                        .textFieldStyle(.roundedBorder)
                        .font(KKFont.body)
                    if actionKind == .application {
                        Button("选择应用…") {
                            pickApplication { path, appName in
                                value = path
                                if name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                    name = appName
                                }
                            }
                        }
                        .buttonStyle(KKSecondaryButtonStyle())
                    } else if actionKind == .folder {
                        Button("选择路径…") {
                            pickFolderOrFile { path, itemName in
                                value = path
                                if name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                    name = itemName
                                }
                            }
                        }
                        .buttonStyle(KKSecondaryButtonStyle())
                    }
                }
            }

            VStack(alignment: .leading, spacing: KKSpace.xs) {
                Text("显示名称（可选，留空自动获取）")
                    .font(KKFont.metaMedium)
                    .foregroundStyle(KKTheme.textSecondary)
                TextField("例如 微信 / 下载目录 / 重启服务", text: $name)
                    .textFieldStyle(.roundedBorder)
                    .font(KKFont.body)
            }

            if actionKind == .application {
                Toggle("应用已在前台时再按自动隐藏", isOn: $toggleHideIfFrontmost)
                    .font(KKFont.meta)
            }

            if actionKind == .command {
                Toggle("执行完成后显示输出结果", isOn: $showOutputHUD)
                    .font(KKFont.meta)
            }

            HStack {
                Spacer()
                Button("取消") { dismiss() }
                    .buttonStyle(KKSecondaryButtonStyle())
                    .keyboardShortcut(.cancelAction)
                Button("保存") {
                    let saved = DirectShortcutItem(
                        id: existing?.id ?? UUID(),
                        name: name.trimmingCharacters(in: .whitespacesAndNewlines),
                        enabled: existing?.enabled ?? true,
                        binding: existing?.binding,
                        actionKind: actionKind,
                        value: value.trimmingCharacters(in: .whitespacesAndNewlines),
                        toggleHideIfFrontmost: toggleHideIfFrontmost,
                        showOutputHUD: showOutputHUD
                    )
                    onSave(saved)
                    dismiss()
                }
                .buttonStyle(KKPrimaryButtonStyle())
                .disabled(value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding(.top, KKSpace.sm)
        }
        .padding(KKSpace.lg)
        .frame(width: 540)
        .fixedSize(horizontal: false, vertical: true)
        .onAppear {
            if let existing {
                name = existing.name
                actionKind = existing.actionKind
                value = existing.value
                toggleHideIfFrontmost = existing.toggleHideIfFrontmost
                showOutputHUD = existing.showOutputHUD
            }
        }
    }
}

// MARK: - Leader Node Editor Sheet (Group or Action)

private struct LeaderNodeEditorSheet: View {
    private enum EntryKind: String, CaseIterable, Identifiable, Hashable {
        case action = "快捷动作"
        case group = "子分组"

        var id: String { rawValue }
    }

    @Environment(\.dismiss) private var dismiss

    let existing: LeaderNode?
    let initialIsGroup: Bool
    let onSave: (LeaderNode) -> Void

    @State private var isGroup: Bool = false
    @State private var keyText: String = ""
    @State private var label: String = ""
    @State private var actionKind: ShortcutActionKind = .application
    @State private var value: String = ""
    @State private var toggleHideIfFrontmost: Bool = true
    @State private var showOutputHUD: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: KKSpace.md) {
            KKEditorHeading(title: existing == nil ? (isGroup ? "新建分组" : "新建快捷动作") : "编辑条目", symbol: "square.grid.2x2", tint: .indigo)

            if existing == nil {
                KKSegmentedControl(
                    items: EntryKind.allCases,
                    selection: isGroup ? EntryKind.group : EntryKind.action,
                    onSelect: { isGroup = ($0 == .group) },
                    title: { $0.rawValue }
                )
            }

            HStack(spacing: KKSpace.md) {
                VStack(alignment: .leading, spacing: KKSpace.xs) {
                    Text("触发按键")
                        .font(KKFont.metaMedium)
                        .foregroundStyle(KKTheme.textSecondary)
                    TextField("a-z / 0-9", text: $keyText)
                        .textFieldStyle(.roundedBorder)
                        .font(KKFont.monoMeta)
                        .frame(width: 90)
                        .onChange(of: keyText) { _, newVal in
                            let norm = LeaderNode.normalizeTriggerKey(newVal)
                            if norm != newVal {
                                keyText = norm
                            }
                        }
                }

                VStack(alignment: .leading, spacing: KKSpace.xs) {
                    Text("显示名称")
                        .font(KKFont.metaMedium)
                        .foregroundStyle(KKTheme.textSecondary)
                    TextField(isGroup ? "例如 打开应用" : "例如 Microsoft Edge", text: $label)
                        .textFieldStyle(.roundedBorder)
                        .font(KKFont.body)
                }
            }

            if !isGroup {
                VStack(alignment: .leading, spacing: KKSpace.xs) {
                    Text("动作类型")
                        .font(KKFont.metaMedium)
                        .foregroundStyle(KKTheme.textSecondary)
                    KKSegmentedControl(
                        items: ShortcutActionKind.allCases,
                        selection: $actionKind,
                        title: { shortActionKindTitle($0) }
                    )
                }

                VStack(alignment: .leading, spacing: KKSpace.xs) {
                    Text(targetFieldTitle(actionKind))
                        .font(KKFont.metaMedium)
                        .foregroundStyle(KKTheme.textSecondary)
                    HStack(spacing: KKSpace.sm) {
                        TextField(actionKind.valuePlaceholder, text: $value)
                            .textFieldStyle(.roundedBorder)
                            .font(KKFont.body)
                        if actionKind == .application {
                            Button("选择应用…") {
                                pickApplication { path, appName in
                                    value = path
                                    if label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                        label = appName
                                    }
                                }
                            }
                            .buttonStyle(KKSecondaryButtonStyle())
                        } else if actionKind == .folder {
                            Button("选择路径…") {
                                pickFolderOrFile { path, itemName in
                                    value = path
                                    if label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                        label = itemName
                                    }
                                }
                            }
                            .buttonStyle(KKSecondaryButtonStyle())
                        }
                    }
                }

                if actionKind == .application {
                    Toggle("应用已在前台时再按自动隐藏", isOn: $toggleHideIfFrontmost)
                        .font(KKFont.meta)
                }

                if actionKind == .command {
                    Toggle("执行完成后显示输出结果", isOn: $showOutputHUD)
                        .font(KKFont.meta)
                }
            }

            HStack {
                Spacer()
                Button("取消") { dismiss() }
                    .buttonStyle(KKSecondaryButtonStyle())
                    .keyboardShortcut(.cancelAction)
                Button("保存") {
                    let saved = LeaderNode(
                        id: existing?.id ?? UUID(),
                        key: LeaderNode.normalizeTriggerKey(keyText),
                        label: label.trimmingCharacters(in: .whitespacesAndNewlines),
                        isGroup: isGroup,
                        actionKind: actionKind,
                        value: isGroup ? "" : value.trimmingCharacters(in: .whitespacesAndNewlines),
                        toggleHideIfFrontmost: toggleHideIfFrontmost,
                        showOutputHUD: showOutputHUD,
                        children: existing?.children ?? []
                    )
                    onSave(saved)
                    dismiss()
                }
                .buttonStyle(KKPrimaryButtonStyle())
                .disabled(
                    LeaderNode.normalizeTriggerKey(keyText).isEmpty
                        || (!isGroup && value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                )
            }
            .padding(.top, KKSpace.sm)
        }
        .padding(KKSpace.lg)
        .frame(width: 540)
        .fixedSize(horizontal: false, vertical: true)
        .onAppear {
            if let existing {
                isGroup = existing.isGroup
                keyText = existing.normalizedKey
                label = existing.label
                actionKind = existing.actionKind
                value = existing.value
                toggleHideIfFrontmost = existing.toggleHideIfFrontmost
                showOutputHUD = existing.showOutputHUD
            } else {
                isGroup = initialIsGroup
            }
        }
    }
}

// MARK: - Shared App / Path Pickers

private func shortActionKindTitle(_ kind: ShortcutActionKind) -> String {
    switch kind {
    case .application: return "应用"
    case .folder: return "文件/目录"
    case .url: return "网址"
    case .command: return "命令"
    case .shortcut: return "快捷指令"
    }
}

private func targetFieldTitle(_ kind: ShortcutActionKind) -> String {
    switch kind {
    case .application: return "应用路径"
    case .folder: return "文件或文件夹路径"
    case .url: return "网址链接"
    case .command: return "终端命令"
    case .shortcut: return "快捷指令名称"
    }
}

@MainActor
private func pickApplication(onPick: (String, String) -> Void) {
    let panel = NSOpenPanel()
    panel.directoryURL = URL(fileURLWithPath: "/Applications")
    panel.allowedContentTypes = [.application]
    panel.canChooseFiles = true
    panel.canChooseDirectories = false
    panel.title = "选择要启动或切换的应用"
    if panel.runModal() == .OK, let url = panel.url {
        let appName = url.deletingPathExtension().lastPathComponent
        onPick(url.path, appName)
    }
}

@MainActor
private func pickFolderOrFile(onPick: (String, String) -> Void) {
    let panel = NSOpenPanel()
    panel.canChooseFiles = true
    panel.canChooseDirectories = true
    panel.title = "选择文件或文件夹"
    if panel.runModal() == .OK, let url = panel.url {
        onPick(url.path, url.lastPathComponent)
    }
}

// MARK: - Native AppKit Shortcut Recorder (`sindresorhus/KeyboardShortcuts` `RecorderCocoa` Pattern)

struct KKShortcutRecorder: NSViewRepresentable {
    let binding: HotkeyBinding?
    let isRecording: Bool
    let hasError: Bool
    let hasWarning: Bool
    let onStartRecording: () -> Void
    let onCancelRecording: () -> Void
    let onClearShortcut: () -> Void
    let onRecordCandidate: (HotkeyBinding) -> Void

    func makeNSView(context: Context) -> KKShortcutRecorderControl {
        let control = KKShortcutRecorderControl(frame: NSRect(x: 0, y: 0, width: 112, height: 26))
        applyProps(to: control)
        return control
    }

    func updateNSView(_ nsView: KKShortcutRecorderControl, context: Context) {
        applyProps(to: nsView)
    }

    private func applyProps(to control: KKShortcutRecorderControl) {
        control.onStartRecording = onStartRecording
        control.onCancelRecording = onCancelRecording
        control.onClearShortcut = onClearShortcut
        control.onRecordCandidate = onRecordCandidate
        control.configure(
            binding: binding,
            isRecording: isRecording,
            hasError: hasError,
            hasWarning: hasWarning
        )
    }
}

/// AppKit `NSView` shortcut recorder absorbed from `sindresorhus/KeyboardShortcuts` (`RecorderCocoa.swift`):
/// - Live `flagsChanged` modifier symbol preview (`⌘…`, `⇧⌘…`, `⌃⌥⇧⌘…`) while modifiers are held down
/// - `performKeyEquivalent` + strong `AnyObject` `NSEvent` local monitor so menu shortcuts (`⌘Q`, `⌘W`, `⌘M`)
///   are captured cleanly without quitting/closing the app or dropping monitors on autorelease pool drain
/// - Automatic blur/cleanup on outside click, `Escape`, `Tab`, window resign-key, and view removal
@MainActor
final class KKShortcutRecorderControl: NSView {
    var onStartRecording: (() -> Void)?
    var onCancelRecording: (() -> Void)?
    var onClearShortcut: (() -> Void)?
    var onRecordCandidate: ((HotkeyBinding) -> Void)?

    private let labelField = NSTextField(labelWithString: "未设置")
    private var currentBinding: HotkeyBinding?
    private var isRecordingState: Bool = false
    private var hasErrorState: Bool = false
    private var hasWarningState: Bool = false
    private var liveModifierPreview: String = ""
    private var canBecomeKeyFlag: Bool = false

    // Strong reference required per KeyboardShortcuts `LocalEventMonitor` (prevents autorelease pool drop)
    private var localEventMonitor: AnyObject?
    private var windowDidResignKeyObserver: NSObjectProtocol?
    private var windowDidBecomeKeyObserver: NSObjectProtocol?

    override var acceptsFirstResponder: Bool { true }
    override var canBecomeKeyView: Bool { canBecomeKeyFlag }

    override var intrinsicContentSize: NSSize {
        NSSize(width: 112, height: 26)
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = KKSpace.radiusSmall
        layer?.cornerCurve = .continuous
        layer?.borderWidth = 1

        labelField.font = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)
        labelField.alignment = .center
        labelField.lineBreakMode = .byTruncatingTail
        labelField.translatesAutoresizingMaskIntoConstraints = false
        addSubview(labelField)

        NSLayoutConstraint.activate([
            labelField.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6),
            labelField.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            labelField.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])

        refreshVisualAppearance()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        if let monitor = localEventMonitor {
            NSEvent.removeMonitor(monitor)
        }
        if let obs = windowDidResignKeyObserver {
            NotificationCenter.default.removeObserver(obs)
        }
        if let obs = windowDidBecomeKeyObserver {
            NotificationCenter.default.removeObserver(obs)
        }
    }

    func configure(
        binding: HotkeyBinding?,
        isRecording: Bool,
        hasError: Bool,
        hasWarning: Bool
    ) {
        let wasRecording = isRecordingState
        currentBinding = binding
        isRecordingState = isRecording
        hasErrorState = hasError
        hasWarningState = hasWarning

        if isRecording && !wasRecording {
            liveModifierPreview = ""
            installRecordingEventMonitor()
            if let win = window, win.firstResponder !== self {
                win.makeFirstResponder(self)
            }
        } else if !isRecording && wasRecording {
            liveModifierPreview = ""
            removeRecordingEventMonitor()
            if let win = window, win.firstResponder === self {
                win.makeFirstResponder(nil)
            }
        }

        refreshVisualAppearance()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshVisualAppearance()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        removeWindowObservers()

        guard let window else {
            if isRecordingState {
                cancelRecording()
            } else {
                removeRecordingEventMonitor()
            }
            return
        }

        windowDidResignKeyObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didResignKeyNotification,
            object: window,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.isRecordingState else { return }
                self.cancelRecording()
            }
        }

        windowDidBecomeKeyObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didBecomeKeyNotification,
            object: window,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.preventInitialAutoFocus()
            }
        }

        preventInitialAutoFocus()
    }

    private func preventInitialAutoFocus() {
        canBecomeKeyFlag = false
        Task { @MainActor [weak self] in
            self?.canBecomeKeyFlag = true
        }
    }

    private func removeWindowObservers() {
        if let obs = windowDidResignKeyObserver {
            NotificationCenter.default.removeObserver(obs)
            windowDidResignKeyObserver = nil
        }
        if let obs = windowDidBecomeKeyObserver {
            NotificationCenter.default.removeObserver(obs)
            windowDidBecomeKeyObserver = nil
        }
    }

    override func mouseDown(with event: NSEvent) {
        if isRecordingState {
            cancelRecording()
        } else {
            liveModifierPreview = ""
            onStartRecording?()
            window?.makeFirstResponder(self)
        }
    }

    override func resignFirstResponder() -> Bool {
        let ok = super.resignFirstResponder()
        if ok && isRecordingState {
            Task { @MainActor [weak self] in
                guard let self, self.isRecordingState, self.window?.firstResponder !== self else { return }
                self.cancelRecording()
            }
        }
        return ok
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard isRecordingState else {
            return super.performKeyEquivalent(with: event)
        }
        _ = handleKeyEventWhileRecording(event)
        return true
    }

    override func keyDown(with event: NSEvent) {
        guard isRecordingState else {
            super.keyDown(with: event)
            return
        }
        if let passthrough = handleKeyEventWhileRecording(event) {
            super.keyDown(with: passthrough)
        }
    }

    override func flagsChanged(with event: NSEvent) {
        guard isRecordingState else {
            super.flagsChanged(with: event)
            return
        }
        updateLiveModifiers(from: event.modifierFlags)
    }

    private func installRecordingEventMonitor() {
        guard localEventMonitor == nil else { return }
        let mask: NSEvent.EventTypeMask = [.flagsChanged, .keyDown, .leftMouseUp, .rightMouseUp]
        localEventMonitor = NSEvent.addLocalMonitorForEvents(matching: mask) { [weak self] event in
            guard let self, self.isRecordingState else { return event }

            if event.type == .leftMouseUp || event.type == .rightMouseUp {
                let pt = self.convert(event.locationInWindow, from: nil)
                if !self.bounds.insetBy(dx: -3, dy: -3).contains(pt) {
                    self.cancelRecording()
                }
                return event
            }

            if event.type == .flagsChanged {
                self.updateLiveModifiers(from: event.modifierFlags)
                return event
            }

            if event.type == .keyDown {
                return self.handleKeyEventWhileRecording(event)
            }

            return event
        } as AnyObject
    }

    private func removeRecordingEventMonitor() {
        if let monitor = localEventMonitor {
            NSEvent.removeMonitor(monitor)
            localEventMonitor = nil
        }
    }

    private func updateLiveModifiers(from flags: NSEvent.ModifierFlags) {
        let mods = HotkeyManager.carbonModifiers(from: flags)
        let rendered = HotkeyManager.formatModifiers(mods)
        let nextPreview = rendered.isEmpty ? "" : "\(rendered)…"
        if liveModifierPreview != nextPreview {
            liveModifierPreview = nextPreview
            refreshVisualAppearance()
        }
    }

    /// Processes a `.keyDown` event while recording. Returns `nil` when consumed, or `event` to let Tab advance focus.
    private func handleKeyEventWhileRecording(_ event: NSEvent) -> NSEvent? {
        let code = UInt32(event.keyCode)
        let cleanFlags = event.modifierFlags
            .intersection(.deviceIndependentFlagsMask)
            .subtracting([.capsLock, .numericPad, .function])
        let carbonMods = HotkeyManager.carbonModifiers(from: cleanFlags)

        if cleanFlags.isEmpty {
            if Int(code) == kVK_Tab {
                cancelRecording()
                return event
            }
            if Int(code) == kVK_Escape {
                cancelRecording()
                return nil
            }
            if Int(code) == kVK_Delete || Int(code) == kVK_ForwardDelete {
                liveModifierPreview = ""
                removeRecordingEventMonitor()
                onClearShortcut?()
                return nil
            }
        }

        // Per KeyboardShortcuts (`RecorderCocoa.swift`): standalone Shift without ⌃/⌥/⌘ is disallowed unless F1–F20
        let hasPrimaryModifier = !cleanFlags.subtracting([.shift]).isEmpty
        guard hasPrimaryModifier || HotkeyManager.isFunctionKey(code) else {
            NSSound.beep()
            return nil
        }

        let candidate = HotkeyBinding(keyCode: code, modifiers: carbonMods)
        liveModifierPreview = ""
        removeRecordingEventMonitor()
        onRecordCandidate?(candidate)
        return nil
    }

    private func cancelRecording() {
        liveModifierPreview = ""
        removeRecordingEventMonitor()
        onCancelRecording?()
        if let win = window, win.firstResponder === self {
            win.makeFirstResponder(nil)
        }
    }

    private func refreshVisualAppearance() {
        if isRecordingState {
            labelField.stringValue = liveModifierPreview.isEmpty ? "按下组合键…" : liveModifierPreview
            labelField.textColor = KKTheme.accentNSColor
        } else if let currentBinding, currentBinding.keyCode != UInt32.max {
            labelField.stringValue = HotkeyManager.format(binding: currentBinding)
            labelField.textColor = .labelColor
        } else {
            labelField.stringValue = "未设置"
            labelField.textColor = .secondaryLabelColor
        }

        effectiveAppearance.performAsCurrentDrawingAppearance {
            if isRecordingState {
                layer?.backgroundColor = KKTheme.accentNSColor.withAlphaComponent(0.12).cgColor
                layer?.borderColor = KKTheme.accentNSColor.cgColor
            } else {
                layer?.backgroundColor = NSColor.textBackgroundColor.cgColor
                if hasErrorState {
                    layer?.borderColor = NSColor.systemRed.withAlphaComponent(0.65).cgColor
                } else if hasWarningState {
                    layer?.borderColor = NSColor.systemOrange.withAlphaComponent(0.65).cgColor
                } else {
                    layer?.borderColor = NSColor.separatorColor.cgColor
                }
            }
        }
    }
}
