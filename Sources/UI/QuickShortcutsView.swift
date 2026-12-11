import AppKit
import SwiftUI
import UniformTypeIdentifiers

public struct QuickShortcutsView: View {
    public enum ModeTab: String, CaseIterable, Identifiable {
        case direct = "单键直达"
        case leader = "先导键"

        public var id: String { rawValue }
    }

    @ObservedObject private var module: QuickShortcutsModule
    @ObservedObject private var hotkeyManager = HotkeyManager.shared
    @ObservedObject private var settings = SettingsStore.shared

    @State private var selectedTab: ModeTab = .direct
    @State private var recordingTargetID: String?
    @State private var conflictMessage: String?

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

    public init(module: QuickShortcutsModule) {
        self.module = module
    }

    public var body: some View {
        KKFloatingPageShell("快捷触发", scrollable: false) {
            if selectedTab == .direct {
                Button("添加快捷键") {
                    stopRecording()
                    editingDirectItem = nil
                    showingDirectEditor = true
                }
                .buttonStyle(KKPrimaryButtonStyle())
            } else {
                Button("添加动作") {
                    stopRecording()
                    leaderEditorContext = LeaderEditorContext(
                        parentID: module.leaderRoot.id,
                        existing: nil,
                        initialIsGroup: false
                    )
                }
                .buttonStyle(KKPrimaryButtonStyle())
            }

            KKHelpPopoverButton(
                title: "快捷触发",
                tips: [
                    "单键直达可为应用、目录、网址、Shell 命令或快捷指令绑定独立全局快捷键，应用类动作支持再按自动隐藏。",
                    "先导键只占用一个全局快捷键，唤醒后按字母连招触发，兼容中文输入法。",
                    "在先导键浮层中按住 ⌥ 可连续触发，按住 ⌃ 可批量运行整组动作。"
                ],
                helpText: "查看使用说明",
                width: 310
            )
        } content: {
            ScrollView {
                VStack(alignment: .leading, spacing: KKSpace.lg) {
                    KKModuleDisabledBanner(moduleId: module.id, moduleName: module.name)

                    if let conflict = conflictMessage {
                        conflictBanner(conflict)
                    }

                    if selectedTab == .direct {
                        directShortcutsSection
                    } else {
                        leaderKeySection
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, KKSpace.workspacePadding)
                .padding(.top, KKSpace.xs)
                .padding(.bottom, KKSpace.lg)
            }
            .kkFloatingTopBar {
                modeSwitcherBar
            }
        }
        .onChange(of: selectedTab) { _, _ in
            stopRecording()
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

    // MARK: - Floating Mode Switcher

    private var modeSwitcherBar: some View {
        HStack(spacing: KKSpace.sm) {
            KKGlassControlGroup(spacing: KKSpace.xs) {
                HStack(spacing: KKSpace.xs) {
                    ForEach(ModeTab.allCases) { tab in
                        let isSelected = selectedTab == tab
                        Button {
                            selectedTab = tab
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: tab == .direct ? "command.square" : "list.bullet.indent")
                                    .font(.system(size: 11, weight: .medium))
                                Text(tab.rawValue)
                                    .lineLimit(1)
                            }
                        }
                        .buttonStyle(
                            KKGlassCapsuleButtonStyle(
                                isSelected: isSelected,
                                horizontalPadding: 13,
                                verticalPadding: 5
                            )
                        )
                    }
                }
            }

            Spacer(minLength: 0)
        }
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
            Button("键盘设置") {
                openKeyboardSettings()
            }
            .buttonStyle(KKSecondaryButtonStyle())

            Button("关闭") {
                conflictMessage = nil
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

    // MARK: - Tab 1: Direct Shortcuts

    private var directShortcutsSection: some View {
        Group {
            if module.directShortcuts.isEmpty {
                KKGroupedSection {
                    KKEmptyState(
                        icon: "command.square",
                        title: "尚未添加直达快捷键",
                        detail: "添加常用应用或命令并录制全局快捷键即可一键直达",
                        actionTitle: "添加快捷键"
                    ) {
                        editingDirectItem = nil
                        showingDirectEditor = true
                    }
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
                    stopRecording()
                },
                onClearShortcut: {
                    stopRecording()
                    _ = module.setDirectShortcutBinding(id: item.id, binding: nil)
                },
                onRecordCandidate: { candidate in
                    if let err = module.setDirectShortcutBinding(id: item.id, binding: candidate) {
                        conflictMessage = err
                    } else {
                        conflictMessage = nil
                    }
                    stopRecording()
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
            KKGroupedSection("先导键设置") {
                KKGlassControlGroup(spacing: KKSpace.xs) {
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
                            HUDToast.shared.show("已恢复默认先导键菜单", style: .info)
                        }
                        .buttonStyle(KKSecondaryButtonStyle())
                    }
                }
            } content: {
                VStack(alignment: .leading, spacing: KKSpace.sm) {
                    HStack(spacing: KKSpace.md) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("唤醒快捷键")
                                .font(KKFont.bodyMedium)
                                .foregroundStyle(KKTheme.textPrimary)
                            Text("⌥ 连续触发 · ⌃ 整组批量运行")
                                .font(KKFont.meta)
                                .foregroundStyle(KKTheme.textSecondary)
                        }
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
                                    stopRecording()
                                },
                                onClearShortcut: {
                                    stopRecording()
                                    hotkeyManager.updateBinding(
                                        nil,
                                        forActionId: QuickShortcutsModule.leaderHotkeyActionID,
                                        settings: settings
                                    )
                                },
                                onRecordCandidate: { candidate in
                                    if let conflict = hotkeyManager.entries.values.first(where: {
                                        $0.action.id != QuickShortcutsModule.leaderHotkeyActionID && $0.binding == candidate
                                    }) {
                                        conflictMessage = "与 \(conflict.action.title) 冲突"
                                    } else {
                                        conflictMessage = nil
                                        hotkeyManager.updateBinding(
                                            candidate,
                                            forActionId: QuickShortcutsModule.leaderHotkeyActionID,
                                            settings: settings
                                        )
                                    }
                                    stopRecording()
                                }
                            )
                            .frame(width: 112, height: 26)

                            Button("预览浮层") {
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
                            Text("配置校验提示（\(module.validationIssues.count) 项）")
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

            KKGroupedSection("触发树", padding: 0) {
                Button("+ 新建分组") {
                    leaderEditorContext = LeaderEditorContext(
                        parentID: module.leaderRoot.id,
                        existing: nil,
                        initialIsGroup: true
                    )
                }
                .buttonStyle(KKGlassCapsuleButtonStyle(isSelected: false, horizontalPadding: 10, verticalPadding: 4))
            } content: {
                if module.leaderRoot.children.isEmpty {
                    KKEmptyState(
                        icon: "list.bullet.indent",
                        title: "暂无先导键动作",
                        detail: "添加根级动作或分组即可开始使用连招菜单",
                        actionTitle: "添加动作"
                    ) {
                        leaderEditorContext = LeaderEditorContext(
                            parentID: module.leaderRoot.id,
                            existing: nil,
                            initialIsGroup: false
                        )
                    }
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
                        KKGlassControlGroup(spacing: KKSpace.xs) {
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
        recordingTargetID = targetID
        hotkeyManager.setSuspended(true)
    }

    private func stopRecording() {
        if recordingTargetID != nil {
            recordingTargetID = nil
        }
        hotkeyManager.setSuspended(false)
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
        panel.title = "导入先导键配置文件"
        if panel.runModal() == .OK, let url = panel.url {
            do {
                let data = try Data(contentsOf: url)
                let count = try module.importLeaderKeyJSON(data)
                HUDToast.shared.show("已导入 \(count) 个先导键快捷动作", style: .success)
            } catch {
                HUDToast.shared.show("导入失败：\(error.localizedDescription)", style: .error)
            }
        }
    }

    private func exportLeaderKeyJSON() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "leaderkey-config.json"
        panel.title = "导出先导键 JSON 配置"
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
            Text(existing == nil ? "添加单键直达快捷键" : "编辑单键直达快捷键")
                .font(KKFont.section)

            VStack(alignment: .leading, spacing: KKSpace.sm) {
                Text("动作类型")
                    .font(KKFont.metaMedium)
                    .foregroundStyle(KKTheme.textSecondary)
                Picker("", selection: $actionKind) {
                    ForEach(ShortcutActionKind.allCases) { kind in
                        Text(shortActionKindTitle(kind)).tag(kind)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }

            VStack(alignment: .leading, spacing: KKSpace.xs) {
                Text("目标路径 / 地址 / 命令")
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
                Text("显示名称（可选，留空自动推断）")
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
            Text(existing == nil ? (isGroup ? "新建先导键分组" : "新建先导键动作") : "编辑先导键条目")
                .font(KKFont.section)

            if existing == nil {
                Picker("", selection: $isGroup) {
                    Text("快捷动作").tag(false)
                    Text("子分组").tag(true)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 220)
            }

            HStack(spacing: KKSpace.md) {
                VStack(alignment: .leading, spacing: KKSpace.xs) {
                    Text("触发单键")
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
                    Picker("", selection: $actionKind) {
                        ForEach(ShortcutActionKind.allCases) { kind in
                            Text(shortActionKindTitle(kind)).tag(kind)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }

                VStack(alignment: .leading, spacing: KKSpace.xs) {
                    Text("目标路径 / 地址 / 命令")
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
    case .url: return "网址/URL"
    case .command: return "Shell"
    case .shortcut: return "快捷指令"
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
