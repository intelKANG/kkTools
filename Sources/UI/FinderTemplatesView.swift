import AppKit
import SwiftUI

public struct FinderTemplatesView: View {
    @ObservedObject private var module: FinderActionsModule
    @ObservedObject private var permissions = PermissionHelper.shared
    @ObservedObject private var hotkeyManager = HotkeyManager.shared

    @State private var isEnablingExtension = false
    @State private var showingBlankTemplateSheet = false

    public init(module: FinderActionsModule) {
        self.module = module
    }

    public var body: some View {
        KKFloatingPageShell("访达右键模板") {
            Button("模板目录") {
                module.openTemplatesFolder()
            }
            .buttonStyle(KKSecondaryButtonStyle())

            Button("导入文件") {
                importTemplateFile()
            }
            .buttonStyle(KKSecondaryButtonStyle())

            Button("新建模板") {
                showingBlankTemplateSheet = true
            }
            .buttonStyle(KKPrimaryButtonStyle())

            KKHelpPopoverButton(
                title: "访达右键菜单",
                tips: [
                    "在文件夹空白处右键可新建文件、打开终端、复制路径或切换隐藏文件。",
                    "选中文件夹或文件右键可直接用终端或编辑器打开，并复制路径或文件名。",
                    "将任意文件放入模板目录即可出现在访达新建菜单中。"
                ],
                helpText: "查看使用说明",
                width: 310
            )
        } content: {
            KKModuleDisabledBanner(moduleId: module.id, moduleName: module.name)
            extensionStatusCard
            menuCustomizationCard
            templatesCard
            integrationInfoCard
        }
        .onAppear {
            module.refreshTemplates()
            module.refreshFinderConnectionStatus()
            permissions.refreshAll()
        }
        .sheet(isPresented: $showingBlankTemplateSheet) {
            NewBlankTemplateSheet { filename, initialContent in
                let created = try module.createBlankTemplate(
                    filename: filename,
                    initialContent: initialContent
                )
                HUDToast.shared.show("已新建模板 \(created.name)", style: .success)
            }
        }
    }

    // MARK: - FinderSync Status

    private var extensionStatusCard: some View {
        let liveConnected = module.finderLiveConnected
        let badgeTitle: String
        let badgeTone: KKStateBadge.Tone
        if liveConnected {
            badgeTitle = "已连接"
            badgeTone = .success
        } else if permissions.finderExtensionEnabled {
            badgeTitle = "待连接访达"
            badgeTone = .warning
        } else if permissions.finderExtensionInstalled {
            badgeTitle = "未启用"
            badgeTone = .warning
        } else {
            badgeTitle = "未注册"
            badgeTone = .danger
        }

        return KKPlatter(padding: KKSpace.md) {
            HStack(alignment: .center, spacing: KKSpace.md) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: KKSpace.sm) {
                        Text("访达扩展")
                            .font(KKFont.section)
                            .foregroundStyle(KKTheme.textPrimary)
                        KKStateBadge(badgeTitle, tone: badgeTone, showDot: true)
                    }
                    if !liveConnected {
                        Text("需在系统设置中启用并连接访达扩展")
                            .font(KKFont.meta)
                            .foregroundStyle(KKTheme.textSecondary)
                    }
                }

                Spacer(minLength: KKSpace.sm)

                KKGlassControlGroup(spacing: KKSpace.xs) {
                    HStack(spacing: KKSpace.xs) {
                        if !liveConnected {
                            Button(isEnablingExtension ? "连接中…" : (permissions.finderExtensionEnabled ? "重连扩展" : "启用扩展")) {
                                isEnablingExtension = true
                                Task {
                                    _ = await permissions.enableFinderExtension()
                                    let connected = await module.reconnectFinderExtension()
                                    permissions.refreshAll()
                                    isEnablingExtension = false
                                    HUDToast.shared.show(
                                        connected ? "访达扩展已连接" : "请在系统设置 → 扩展中勾选 kkTools 访达扩展",
                                        style: connected ? .success : .warning
                                    )
                                    if !connected {
                                        permissions.openSystemSettings(.extensions)
                                    }
                                }
                            }
                            .buttonStyle(KKPrimaryButtonStyle())
                            .disabled(isEnablingExtension)
                        }

                        Button("扩展设置") {
                            permissions.openSystemSettings(.extensions)
                        }
                        .buttonStyle(KKSecondaryButtonStyle())

                        Button("刷新") {
                            permissions.refreshAll()
                            module.refreshFinderConnectionStatus()
                        }
                        .buttonStyle(KKSecondaryButtonStyle())
                    }
                }
            }
        }
    }

    // MARK: - Right-Click Menu Customization

    private var menuCustomizationCard: some View {
        KKGroupedSection("右键菜单") {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: KKSpace.md) {
                    Text("快捷动作展示层级")
                        .font(KKFont.bodyMedium)
                        .foregroundStyle(KKTheme.textPrimary)
                    Spacer()
                    Picker("", selection: $module.menuPreferences.quickActionsInSubmenu) {
                        Text("顶层直出").tag(false)
                        Text("收进子菜单").tag(true)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 196)
                }
                .padding(.bottom, KKSpace.sm + 2)

                KKHairlineDivider()

                // Borderless 2-column grouped toggle grid (zero nested boxes)
                LazyVGrid(
                    columns: [
                        GridItem(.flexible(), spacing: KKSpace.xl),
                        GridItem(.flexible(), spacing: KKSpace.xl)
                    ],
                    alignment: .leading,
                    spacing: 0
                ) {
                    actionToggleRow(
                        icon: "terminal",
                        title: "在此处打开终端",
                        isOn: $module.menuPreferences.showOpenTerminal
                    )
                    actionToggleRow(
                        icon: "chevron.left.forwardslash.chevron.right",
                        title: "用编辑器打开",
                        isOn: $module.menuPreferences.showOpenEditor
                    )
                    actionToggleRow(
                        icon: "doc.on.clipboard",
                        title: "复制完整路径",
                        isOn: $module.menuPreferences.showCopyPath
                    )
                    actionToggleRow(
                        icon: "textformat.abc",
                        title: "复制文件名",
                        isOn: $module.menuPreferences.showCopyName
                    )
                    actionToggleRow(
                        icon: "eye",
                        title: "切换显示隐藏文件",
                        isOn: $module.menuPreferences.showToggleHidden
                    )
                    actionToggleRow(
                        icon: "externaldrive",
                        title: "外接磁盘 (/Volumes)",
                        isOn: $module.menuPreferences.showOnExternalVolumes
                    )
                }
                .padding(.vertical, KKSpace.xs)

                KKHairlineDivider()

                HStack(spacing: KKSpace.md) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("中文默认文件名")
                            .font(KKFont.body)
                            .foregroundStyle(KKTheme.textPrimary)
                        Text("关闭后使用 Untitled 命名")
                            .font(KKFont.meta)
                            .foregroundStyle(KKTheme.textSecondary)
                    }
                    Spacer()
                    Toggle("", isOn: $module.menuPreferences.useLocalizedDefaultFilename)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                }
                .padding(.top, KKSpace.sm + 2)
            }
        }
    }

    private func actionToggleRow(icon: String, title: String, isOn: Binding<Bool>) -> some View {
        HStack(spacing: KKSpace.sm) {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .medium))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(KKTheme.textSecondary)
                .frame(width: 16)
            Text(title)
                .font(KKFont.body)
                .foregroundStyle(KKTheme.textPrimary)
                .lineLimit(1)
            Spacer(minLength: 4)
            Toggle("", isOn: isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
                .accessibilityLabel(title)
        }
        .padding(.vertical, 7)
    }

    // MARK: - Templates List

    private var templatesCard: some View {
        KKGroupedSection("文件模板", padding: 0) {
            HStack(spacing: KKSpace.sm) {
                Text(verbatim: "\(module.templates.count) 项")
                    .font(KKFont.metaNumeric)
                    .foregroundStyle(KKTheme.textSecondary)
                Text(module.templatesDirectoryURL.path)
                    .font(KKFont.monoMeta)
                    .foregroundStyle(KKTheme.textTertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: 280, alignment: .trailing)
            }
        } content: {
            if module.templates.isEmpty {
                KKEmptyState(
                    icon: "doc.badge.plus",
                    title: "暂无文件模板",
                    actionTitle: "恢复内置模板"
                ) {
                    module.ensureDefaultTemplates()
                    module.refreshTemplates()
                }
            } else {
                ForEach(Array(module.templates.enumerated()), id: \.element.id) { idx, tpl in
                    HStack(spacing: KKSpace.md) {
                        Image(systemName: iconForExtension(tpl.fileExtension))
                            .font(.system(size: 13, weight: .medium))
                            .symbolRenderingMode(.hierarchical)
                            .foregroundStyle(KKTheme.textSecondary)
                            .frame(width: 18)

                        Text(tpl.name)
                            .font(KKFont.body)
                            .foregroundStyle(KKTheme.textPrimary)
                            .lineLimit(1)
                            .truncationMode(.middle)

                        if tpl.isBuiltIn {
                            KKStateBadge("内置", tone: .neutral)
                        }

                        Spacer(minLength: KKSpace.sm)

                        Text(KKFormat.bytes(tpl.sizeBytes))
                            .font(KKFont.metaNumeric)
                            .foregroundStyle(KKTheme.textTertiary)
                            .frame(width: 72, alignment: .trailing)

                        Button("在访达显示") {
                            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: tpl.path)])
                        }
                        .buttonStyle(KKSecondaryButtonStyle())

                        if !tpl.isBuiltIn {
                            Button {
                                do {
                                    try module.deleteTemplate(named: tpl.name)
                                    HUDToast.shared.show("已删除模板 \(tpl.name)", style: .info)
                                } catch {
                                    HUDToast.shared.show(error.localizedDescription, style: .error)
                                }
                            } label: {
                                Image(systemName: "trash")
                                    .font(.system(size: 12))
                                    .frame(width: 24, height: 24)
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(KKTheme.textSecondary)
                            .help("删除自定义模板")
                            .accessibilityLabel("删除自定义模板 \(tpl.name)")
                        }
                    }
                    .padding(.horizontal, KKSpace.md)
                    .padding(.vertical, 8)

                    if idx < module.templates.count - 1 {
                        KKHairlineDivider(leadingInset: 42)
                    }
                }
            }
        }
    }

    // MARK: - Preferred Terminal / Editor & Fallback Hotkey

    private var integrationInfoCard: some View {
        let isCleared = hotkeyManager.isExplicitlyCleared(actionId: "finder.newFile")
        let shortcutStr: String? = isCleared
            ? nil
            : (hotkeyManager.binding(forActionId: "finder.newFile")
                .map { HotkeyManager.format(binding: $0) } ?? "⌃⌥⇧N")
        let terminals = module.installedTerminals()
        let editors = module.installedEditors()

        return KKGroupedSection("默认应用与快捷键") {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text("默认终端")
                        .font(KKFont.body)
                        .foregroundStyle(KKTheme.textPrimary)
                    Spacer()
                    Picker("", selection: $module.menuPreferences.preferredTerminalBundleID) {
                        Text("自动选择（\(module.detectedTerminalName())）").tag("auto")
                        ForEach(terminals) { app in
                            Text(app.name).tag(app.bundleID)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 210)
                }
                .padding(.vertical, 7)

                KKHairlineDivider()

                HStack {
                    Text("默认编辑器")
                        .font(KKFont.body)
                        .foregroundStyle(KKTheme.textPrimary)
                    Spacer()
                    Picker("", selection: $module.menuPreferences.preferredEditorBundleID) {
                        Text("自动选择（\(module.detectedEditorName())）").tag("auto")
                        ForEach(editors) { app in
                            Text(app.name).tag(app.bundleID)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 210)
                }
                .padding(.vertical, 7)

                KKHairlineDivider()

                HStack(spacing: KKSpace.sm) {
                    Text("快速新建快捷键")
                        .font(KKFont.body)
                        .foregroundStyle(KKTheme.textPrimary)
                    Spacer()
                    if let shortcutStr {
                        KKKeycap(shortcutStr)
                    } else {
                        KKStateBadge("未设置", tone: .neutral)
                    }
                    Button("测试") {
                        module.showQuickNewFilePicker()
                    }
                    .buttonStyle(KKSecondaryButtonStyle())
                }
                .padding(.vertical, 7)
            }
        }
    }

    private func iconForExtension(_ ext: String) -> String {
        switch ext {
        case "docx", "doc": return "doc.richtext"
        case "xlsx", "xls", "csv": return "tablecells"
        case "pptx", "ppt": return "rectangle.on.rectangle"
        case "md": return "text.document"
        case "py", "sh", "js", "ts", "swift", "sql", "json": return "chevron.left.forwardslash.chevron.right"
        default: return "doc.text"
        }
    }

    private func importTemplateFile() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.prompt = "导入模板"
        panel.title = "选择要添加为访达新建模板的文件"
        if panel.runModal() == .OK {
            var count = 0
            for url in panel.urls {
                do {
                    try module.addCustomTemplate(from: url)
                    count += 1
                } catch {
                    HUDToast.shared.show("导入失败：\(error.localizedDescription)", style: .error)
                }
            }
            if count > 0 {
                HUDToast.shared.show("已添加 \(count) 个模板文件", style: .success)
            }
        }
    }
}

// MARK: - New Blank Custom Template Sheet

private struct NewBlankTemplateSheet: View {
    @Environment(\.dismiss) private var dismiss

    let onSave: (String, String) throws -> Void

    @State private var filename: String = "未命名脚本.py"
    @State private var content: String = "#!/usr/bin/env python3\n# -*- coding: utf-8 -*-\n\n"
    @State private var errorMessage: String?

    private struct TemplateQuickStarter: Identifiable {
        var id: String { label }
        let label: String
        let sampleFilename: String
        let starterContent: String
    }

    private let starters: [TemplateQuickStarter] = [
        TemplateQuickStarter(label: "Python", sampleFilename: "script.py", starterContent: "#!/usr/bin/env python3\n# -*- coding: utf-8 -*-\n\n"),
        TemplateQuickStarter(label: "Shell", sampleFilename: "run.sh", starterContent: "#!/usr/bin/env bash\nset -euo pipefail\n\n"),
        TemplateQuickStarter(label: "JSON", sampleFilename: "config.json", starterContent: "{\n  \n}\n"),
        TemplateQuickStarter(label: "SQL", sampleFilename: "query.sql", starterContent: "-- SQL Query\nSELECT 1;\n"),
        TemplateQuickStarter(label: "纯文本", sampleFilename: "笔记.txt", starterContent: "")
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: KKSpace.lg) {
            Text("新建模板")
                .font(KKFont.title)

            VStack(alignment: .leading, spacing: KKSpace.md) {
                VStack(alignment: .leading, spacing: KKSpace.xs) {
                    Text("快捷预设")
                        .font(KKFont.metaMedium)
                        .foregroundStyle(KKTheme.textSecondary)
                    KKGlassControlGroup(spacing: KKSpace.xs) {
                        HStack(spacing: KKSpace.xs) {
                            ForEach(starters) { starter in
                                Button(starter.label) {
                                    filename = starter.sampleFilename
                                    content = starter.starterContent
                                    errorMessage = nil
                                }
                                .buttonStyle(
                                    KKGlassCapsuleButtonStyle(
                                        isSelected: filename == starter.sampleFilename,
                                        horizontalPadding: 10,
                                        verticalPadding: 4
                                    )
                                )
                            }
                        }
                    }
                }

                VStack(alignment: .leading, spacing: KKSpace.xs) {
                    Text("文件名（含扩展名）")
                        .font(KKFont.metaMedium)
                        .foregroundStyle(KKTheme.textSecondary)
                    TextField("例如 script.py 或 config.json", text: $filename)
                        .textFieldStyle(.roundedBorder)
                        .font(KKFont.monoBody)
                }

                VStack(alignment: .leading, spacing: KKSpace.xs) {
                    Text("初始内容（可选）")
                        .font(KKFont.metaMedium)
                        .foregroundStyle(KKTheme.textSecondary)
                    TextEditor(text: $content)
                        .font(KKFont.monoBody)
                        .frame(height: 130)
                        .padding(4)
                        .background(
                            RoundedRectangle(cornerRadius: KKSpace.radiusInner, style: .continuous)
                                .fill(KKTheme.elevatedBackground)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: KKSpace.radiusInner, style: .continuous)
                                .strokeBorder(KKTheme.hairlineSeparator, lineWidth: 1)
                        )
                }
            }

            if let errorMessage {
                Text(errorMessage)
                    .font(KKFont.meta)
                    .foregroundStyle(KKTheme.statusDanger)
            }

            HStack {
                Spacer()
                Button("取消") { dismiss() }
                    .buttonStyle(KKSecondaryButtonStyle())
                Button("创建") {
                    do {
                        try onSave(filename, content)
                        dismiss()
                    } catch {
                        errorMessage = error.localizedDescription
                    }
                }
                .buttonStyle(KKPrimaryButtonStyle())
                .disabled(filename.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(KKSpace.xl)
        .frame(width: 460)
        .fixedSize(horizontal: false, vertical: true)
    }
}
