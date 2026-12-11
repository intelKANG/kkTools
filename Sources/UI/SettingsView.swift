import AppKit
import Carbon
import SwiftUI
import UniformTypeIdentifiers

public struct SettingsView: View {
    public enum Tab: String, CaseIterable, Identifiable {
        case general = "模块与常规"
        case menuBar = "菜单栏"
        case hotkeys = "快捷键"
        case mcp = "MCP 与 AI"
        case permissions = "系统权限"

        public var id: String { rawValue }
    }

    @ObservedObject private var registry = ModuleRegistry.shared
    @ObservedObject private var settings = SettingsStore.shared
    @ObservedObject private var hotkeyManager = HotkeyManager.shared
    @ObservedObject private var mcpServer = MCPServer.shared
    @ObservedObject private var permissions = PermissionHelper.shared
    @ObservedObject private var launchAtLogin = LaunchAtLogin.shared
    @ObservedObject private var updater = AppUpdater.shared

    private var externalTab: Binding<Tab>?
    @State private var localTab: Tab = .general
    @State private var portText: String = ""
    @State private var isApplyingPort: Bool = false
    @State private var newExcludedBundle: String = ""
    @State private var mcpConfigMode: MCPConfigMode = .stdio
    @State private var conflictMessage: String?
    @State private var conflictIsSystemShortcut: Bool = false

    // Single shared shortcut recorder state (prevents concurrent recording & suspends Carbon hotkeys cleanly)
    @State private var recordingActionId: String?

    private enum MCPConfigMode: String, CaseIterable {
        case stdio = "Stdio (通用)"
        case http = "Streamable HTTP"
    }

    public init(initialTab: Tab = .general) {
        self.externalTab = nil
        _localTab = State(initialValue: initialTab)
    }

    public init(selectedTab: Binding<Tab>) {
        self.externalTab = selectedTab
        _localTab = State(initialValue: selectedTab.wrappedValue)
    }

    private var activeTabBinding: Binding<Tab> {
        externalTab ?? $localTab
    }

    private var activeTab: Tab {
        externalTab?.wrappedValue ?? localTab
    }

    public var body: some View {
        KKFloatingPageShell("设置与 MCP") {
            Picker("", selection: activeTabBinding) {
                ForEach(Tab.allCases) { tab in
                    Text(tab.rawValue).tag(tab)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(maxWidth: 400)
        } content: {
            switch activeTab {
            case .general:
                generalSection
            case .menuBar:
                menuBarSection
            case .hotkeys:
                hotkeysSection
            case .mcp:
                mcpSection
            case .permissions:
                permissionsSection
            }
        }
        .onAppear {
            portText = String(settings.mcpPort)
            launchAtLogin.refresh()
            permissions.refreshAll()
        }
        .onChange(of: activeTab) { _, _ in
            stopRecording()
        }
        .onDisappear {
            stopRecording()
        }
    }

    // MARK: - 1. General & Modules

    @ViewBuilder
    private var generalSection: some View {
        softwareUpdateSection

        KKGroupedSection("模块总开关", padding: KKSpace.md) {
            Text("关闭模块将立即停止后台任务与快捷键")
                .font(KKFont.meta)
                .foregroundStyle(KKTheme.textSecondary)
                .lineLimit(1)
        } content: {
            ForEach(Array(registry.modules.enumerated()), id: \.element.id) { index, mod in
                HStack(spacing: KKSpace.md) {
                    Image(systemName: mod.icon)
                        .font(.system(size: 13, weight: .medium))
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(KKTheme.textSecondary)
                        .frame(width: 18)

                    Text(mod.name)
                        .font(KKFont.body)
                        .foregroundStyle(KKTheme.textPrimary)
                        .lineLimit(1)

                    Spacer(minLength: KKSpace.sm)

                    let running = registry.runningModuleIDs.contains(mod.id)
                    KKStateBadge(
                        running ? "运行中" : "已停用",
                        tone: running ? .success : .neutral,
                        showDot: running
                    )

                    Toggle(
                        "",
                        isOn: Binding(
                            get: { registry.isModuleEnabled(mod.id) },
                            set: { enabled in
                                registry.setModuleEnabled(mod.id, enabled: enabled)
                                HUDToast.shared.show(
                                    enabled ? "已启用 \(mod.name)" : "已停用 \(mod.name)",
                                    style: .info
                                )
                            }
                        )
                    )
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
                }
                .padding(.vertical, 7)

                if index < registry.modules.count - 1 {
                    KKHairlineDivider(leadingInset: 30)
                }
            }
        }

        KKGroupedSection("常规与菜单栏", padding: KKSpace.md) {
            HStack(spacing: KKSpace.md) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("登录时自动启动")
                        .font(KKFont.body)
                        .foregroundStyle(KKTheme.textPrimary)
                    if let err = launchAtLogin.lastError {
                        Text(err)
                            .font(KKFont.meta)
                            .foregroundStyle(KKTheme.statusDanger)
                    }
                }
                Spacer(minLength: KKSpace.sm)
                KKStateBadge(
                    launchAtLogin.statusDescription,
                    tone: launchAtLogin.isEnabled ? .success : .neutral
                )
                Toggle(
                    "",
                    isOn: Binding(
                        get: { launchAtLogin.isEnabled },
                        set: { launchAtLogin.setEnabled($0) }
                    )
                )
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
            }
            .padding(.vertical, 7)

            KKHairlineDivider()

            HStack(spacing: KKSpace.md) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("菜单栏显示样式与指标")
                        .font(KKFont.bodyMedium)
                        .foregroundStyle(KKTheme.textPrimary)
                    let cfg = settings.menuBarConfig.normalized()
                    let preview = MenuBarFormatter.renderPlainText(
                        config: cfg,
                        values: .samplePreview
                    )
                    let summaryText: String = {
                        if !preview.isEmpty {
                            return preview
                        }
                        if !cfg.showAppIcon || cfg.iconStyle == "hidden" {
                            return "无可见项时自动保留 kk 入口"
                        }
                        return "仅显示应用图标"
                    }()
                    Text(summaryText)
                        .font(KKFont.metaNumeric)
                        .foregroundStyle(KKTheme.textSecondary)
                        .lineLimit(1)
                }
                Spacer(minLength: KKSpace.sm)
                Button("自定义") {
                    activeTabBinding.wrappedValue = .menuBar
                }
                .buttonStyle(KKSecondaryButtonStyle())
                .lineLimit(1)
            }
            .padding(.vertical, 7)
        }

        KKGroupedSection("用机统计与剪贴板", padding: KKSpace.md) {
            HStack(spacing: KKSpace.md) {
                Text("闲置判定阈值")
                    .font(KKFont.body)
                    .foregroundStyle(KKTheme.textPrimary)
                Spacer(minLength: KKSpace.sm)
                Picker("", selection: $settings.usageIdleThresholdSec) {
                    Text("60 s").tag(60)
                    Text("120 s").tag(120)
                    Text("180 s").tag(180)
                    Text("300 s").tag(300)
                    Text("600 s").tag(600)
                }
                .labelsHidden()
                .frame(width: 120)
            }
            .padding(.vertical, 7)

            KKHairlineDivider()

            HStack(spacing: KKSpace.md) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("每日切日时间")
                        .font(KKFont.body)
                        .foregroundStyle(KKTheme.textPrimary)
                    Text("凌晨早于此时间的活跃记录计入前一天")
                        .font(KKFont.meta)
                        .foregroundStyle(KKTheme.textSecondary)
                }
                Spacer(minLength: KKSpace.sm)
                Picker("", selection: $settings.usageDayBoundaryHour) {
                    ForEach(0..<7, id: \.self) { hour in
                        Text(String(format: "%02d:00", hour)).tag(hour)
                    }
                }
                .labelsHidden()
                .frame(width: 120)
            }
            .padding(.vertical, 7)

            KKHairlineDivider()

            HStack(spacing: KKSpace.md) {
                Text("剪贴板保留上限")
                    .font(KKFont.body)
                    .foregroundStyle(KKTheme.textPrimary)
                Spacer(minLength: KKSpace.sm)
                Picker("", selection: $settings.clipboardMaxItems) {
                    Text("200 条").tag(200)
                    Text("500 条").tag(500)
                    Text("1000 条").tag(1000)
                    Text("2000 条").tag(2000)
                }
                .labelsHidden()
                .frame(width: 120)
            }
            .padding(.vertical, 7)

            KKHairlineDivider()

            VStack(alignment: .leading, spacing: KKSpace.sm) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("剪贴板忽略应用（Bundle ID）")
                        .font(KKFont.bodyMedium)
                        .foregroundStyle(KKTheme.textPrimary)
                    Text("密码管理器复制的内容会自动跳过")
                        .font(KKFont.meta)
                        .foregroundStyle(KKTheme.textSecondary)
                }

                HStack(spacing: KKSpace.sm) {
                    TextField("例如 com.bitwarden.desktop", text: $newExcludedBundle)
                        .textFieldStyle(.roundedBorder)
                        .font(KKFont.body)
                        .frame(maxWidth: 260)
                        .onSubmit {
                            addTypedExcludedBundle()
                        }

                    Button("添加") {
                        addTypedExcludedBundle()
                    }
                    .buttonStyle(KKSecondaryButtonStyle())
                    .lineLimit(1)

                    Button("选择应用…") {
                        chooseExcludedApplication()
                    }
                    .buttonStyle(KKSecondaryButtonStyle())
                    .lineLimit(1)
                }

                if !settings.clipboardExcludedBundles.isEmpty {
                    FlowWrapView(items: settings.clipboardExcludedBundles) { bundle in
                        HStack(spacing: KKSpace.xs) {
                            Text(bundle)
                                .font(KKFont.monoMeta)
                                .foregroundStyle(KKTheme.textPrimary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Button {
                                settings.clipboardExcludedBundles.removeAll { $0 == bundle }
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.system(size: 9, weight: .semibold))
                                    .frame(width: 14, height: 14)
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(KKTheme.textSecondary)
                            .help("移除 \(bundle)")
                            .accessibilityLabel("移除忽略应用 \(bundle)")
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(
                            Capsule()
                                .fill(Color.primary.opacity(0.06))
                        )
                        .overlay(
                            Capsule()
                                .strokeBorder(KKTheme.hairlineSeparator, lineWidth: 0.75)
                        )
                    }
                }
            }
            .padding(.top, 8)
            .padding(.bottom, 4)
        }

        acknowledgmentsSection
    }

    // MARK: - 1.1 Software Update & Open-Source Acknowledgments

    @ViewBuilder
    private var softwareUpdateSection: some View {
        let mirrorMode = UpdateMirrorMode.resolved(from: settings.updateMirrorMode)

        KKGroupedSection("软件更新", padding: KKSpace.md) {
            HStack(spacing: KKSpace.xs) {
                KKStateBadge("v\(updater.currentVersion)", tone: .neutral)
                updateStatusBadge
            }
        } content: {
            // Row 1: Auto-check toggle (default ON on first launch)
            HStack(spacing: KKSpace.md) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("自动检查更新")
                        .font(KKFont.body)
                        .foregroundStyle(KKTheme.textPrimary)
                    Text("首次打开默认开启，每 12 小时静默检查新版本")
                        .font(KKFont.meta)
                        .foregroundStyle(KKTheme.textSecondary)
                }
                Spacer(minLength: KKSpace.sm)
                Toggle("", isOn: $settings.autoCheckUpdates)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
            }
            .padding(.vertical, 7)

            KKHairlineDivider()

            // Row 2: Mirror mode preference
            VStack(alignment: .leading, spacing: KKSpace.xs) {
                HStack(spacing: KKSpace.md) {
                    Text("更新源偏好")
                        .font(KKFont.body)
                        .foregroundStyle(KKTheme.textPrimary)
                    Spacer(minLength: KKSpace.sm)
                    Picker("", selection: $settings.updateMirrorMode) {
                        Text("中国大陆镜像优先").tag("china")
                        Text("GitHub 直连优先").tag("github")
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(width: 260)
                }
                Text(mirrorMode.subtitle)
                    .font(KKFont.meta)
                    .foregroundStyle(KKTheme.textSecondary)
            }
            .padding(.vertical, 7)

            KKHairlineDivider()

            // Row 3: Live state, progress & action buttons
            VStack(alignment: .leading, spacing: KKSpace.sm) {
                HStack(spacing: KKSpace.sm) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(updateDetailLine)
                            .font(KKFont.meta)
                            .foregroundStyle(updateDetailColor)
                            .lineLimit(2)
                        if settings.lastUpdateCheckTimestamp > 0 {
                            Text("上次检查：\(formatUpdateCheckTime(settings.lastUpdateCheckTimestamp))")
                                .font(KKFont.metaNumeric)
                                .foregroundStyle(KKTheme.textTertiary)
                        }
                    }

                    Spacer(minLength: KKSpace.sm)

                    switch updater.state {
                    case .available(let info, _):
                        Button("跳过") {
                            updater.skipVersion(info.version)
                        }
                        .buttonStyle(KKSecondaryButtonStyle())
                        .lineLimit(1)

                        Button("立即更新 v\(info.version)") {
                            updater.downloadAndPrepareUpdate(info)
                        }
                        .buttonStyle(KKPrimaryButtonStyle())
                        .lineLimit(1)

                    case .readyToInstall(let info, _):
                        Button("重启并安装 v\(info.version)") {
                            updater.installPreparedUpdateAndRelaunch()
                        }
                        .buttonStyle(KKPrimaryButtonStyle())
                        .lineLimit(1)

                    default:
                        Button(updater.isBusy ? "处理中…" : "检查更新") {
                            updater.checkForUpdates(manual: true)
                        }
                        .buttonStyle(KKPrimaryButtonStyle())
                        .disabled(updater.isBusy)
                        .lineLimit(1)

                        Button("GitHub 仓库") {
                            NSWorkspace.shared.open(AppUpdater.githubRepoURL)
                        }
                        .buttonStyle(KKSecondaryButtonStyle())
                        .lineLimit(1)
                    }
                }

                if case .downloading(_, let progress, let source) = updater.state {
                    VStack(alignment: .leading, spacing: 4) {
                        ProgressView(value: progress)
                            .progressViewStyle(.linear)
                        Text("正在通过 \(source) 下载更新包… \(Int(round(progress * 100)))%")
                            .font(KKFont.metaNumeric)
                            .foregroundStyle(KKTheme.textSecondary)
                    }
                } else if case .available(let info, _) = updater.state,
                          !info.releaseNotes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text(info.releaseNotes)
                        .font(KKFont.meta)
                        .foregroundStyle(KKTheme.textSecondary)
                        .lineLimit(5)
                        .padding(KKSpace.sm)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            RoundedRectangle(cornerRadius: KKSpace.radiusInner, style: .continuous)
                                .fill(KKTheme.elevatedBackground)
                        )
                }
            }
            .padding(.top, 8)
            .padding(.bottom, 4)
        }
    }

    @ViewBuilder
    private var updateStatusBadge: some View {
        switch updater.state {
        case .idle:
            EmptyView()
        case .checking:
            KKStateBadge("检查中…", tone: .neutral, showDot: true)
        case .upToDate:
            KKStateBadge("已是最新", tone: .success, showDot: true)
        case .available(let info, _):
            KKStateBadge("有新版本 v\(info.version)", tone: .accent, showDot: true)
        case .downloading(_, let progress, _):
            KKStateBadge("下载中 \(Int(round(progress * 100)))%", tone: .accent, showDot: true)
        case .verifying:
            KKStateBadge("校验签名…", tone: .accent, showDot: true)
        case .readyToInstall(let info, _):
            KKStateBadge("v\(info.version) 已就绪", tone: .success, showDot: true)
        case .installing:
            KKStateBadge("正在安装…", tone: .accent, showDot: true)
        case .failed:
            KKStateBadge("检查失败", tone: .warning, showDot: true)
        }
    }

    private var updateDetailLine: String {
        switch updater.state {
        case .idle:
            return "支持中国大陆镜像加速与 GitHub 官方源自动回退"
        case .checking(let source):
            return "正在连接 \(source)…"
        case .upToDate(_, let source):
            return "当前已是最新版本（数据源：\(source)）"
        case .available(let info, let source):
            return "发现新版本 kkTools v\(info.version)（来源：\(source)）"
        case .downloading(let info, _, let source):
            return "正在下载 kkTools v\(info.version)（节点：\(source)）"
        case .verifying(let info):
            return "正在验证 v\(info.version) 的 SHA-256 哈希与代码签名…"
        case .readyToInstall(let info, _):
            return "kkTools v\(info.version) 校验通过，点击右侧按钮立即重启并完成替换"
        case .installing(let info):
            return "正在替换安装 v\(info.version) 并准备重启…"
        case .failed(let msg):
            return msg
        }
    }

    private var updateDetailColor: Color {
        if case .failed = updater.state {
            return KKTheme.statusWarning
        }
        return KKTheme.textSecondary
    }

    private func formatUpdateCheckTime(_ timestamp: TimeInterval) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "MM-dd HH:mm"
        return formatter.string(from: Date(timeIntervalSince1970: timestamp))
    }

    @ViewBuilder
    private var acknowledgmentsSection: some View {
        KKGroupedSection("关于与开源鸣谢", padding: KKSpace.md) {
            KKStateBadge("MIT License", tone: .neutral)
        } content: {
            VStack(alignment: .leading, spacing: KKSpace.sm) {
                HStack(spacing: KKSpace.sm) {
                    Text("kkTools v\(updater.currentVersion) · 纯原生 macOS 效率工具套件")
                        .font(KKFont.bodyMedium)
                        .foregroundStyle(KKTheme.textPrimary)
                    Spacer(minLength: KKSpace.sm)
                    Button("查看 Releases") {
                        NSWorkspace.shared.open(AppUpdater.githubReleasesURL)
                    }
                    .buttonStyle(KKSecondaryButtonStyle())
                    .lineLimit(1)
                }

                Text("致谢以下优秀开源项目与社区灵感：StandLock (MIT)、Hidden Bar (MIT)、Leader Key (MIT)、Thor (MIT)、Stats (MIT)、Port Killer (MIT)、KeepingYouAwake (MIT)、KeyboardShortcuts (MIT)，以及 Picsum / Unsplash / Pexels / Bing UHD 公开壁纸接口。")
                    .font(KKFont.meta)
                    .foregroundStyle(KKTheme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 6)
        }
    }

    private func addTypedExcludedBundle() {
        let trimmed = newExcludedBundle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if !settings.clipboardExcludedBundles.contains(trimmed) {
            settings.clipboardExcludedBundles.append(trimmed)
            HUDToast.shared.show("已添加忽略应用 \(trimmed)", style: .success)
        }
        newExcludedBundle = ""
    }

    private func chooseExcludedApplication() {
        let panel = NSOpenPanel()
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowedContentTypes = [.application]
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.prompt = "添加忽略"
        panel.title = "选择不记录剪贴板历史的应用"

        if panel.runModal() == .OK {
            var addedCount = 0
            for url in panel.urls {
                if let bid = Bundle(url: url)?.bundleIdentifier,
                   !bid.isEmpty,
                   !settings.clipboardExcludedBundles.contains(bid) {
                    settings.clipboardExcludedBundles.append(bid)
                    addedCount += 1
                }
            }
            if addedCount > 0 {
                HUDToast.shared.show("已添加 \(addedCount) 个忽略应用", style: .success)
            }
        }
    }

    // MARK: - 1.5 Menu Bar Customization

    @ViewBuilder
    private var menuBarSection: some View {
        let config = settings.menuBarConfig.normalized()
        let previewSegments = MenuBarFormatter.renderSegments(config: config, values: .samplePreview)
        let isHiddenFallbackActive = (!config.showAppIcon || config.iconStyle == "hidden") && previewSegments.isEmpty

        KKGroupedSection("菜单栏实时预览", padding: KKSpace.md) {
            Button("恢复默认") {
                settings.menuBarConfig = MenuBarConfig.makeDefault()
                HUDToast.shared.show("菜单栏配置已恢复默认", style: .info)
            }
            .buttonStyle(KKSecondaryButtonStyle())
            .lineLimit(1)
        } content: {
            VStack(alignment: .leading, spacing: KKSpace.sm) {
                HStack(spacing: 0) {
                    Spacer(minLength: 0)
                    HStack(spacing: 0) {
                        menuBarPreviewIcon(config: config)
                        if previewSegments.isEmpty {
                            if !config.showAppIcon || config.iconStyle == "hidden" {
                                Text("kk")
                                    .font(KKFont.metaMediumNumeric)
                                    .foregroundStyle(KKTheme.textPrimary)
                            }
                        } else {
                            if config.showAppIcon && config.iconStyle != "hidden" {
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
                                }
                            }
                        }
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(KKTheme.windowBackground)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(KKTheme.hairlineSeparator, lineWidth: 0.75)
                )

                Text("左键打开面板，右键快速开关模块")
                    .font(KKFont.meta)
                    .foregroundStyle(KKTheme.textSecondary)

                if isHiddenFallbackActive || config.iconStyle == "hidden" {
                    Text("无可见项时自动保留 kk 入口")
                        .font(KKFont.meta)
                        .foregroundStyle(isHiddenFallbackActive ? KKTheme.accent : KKTheme.textTertiary)
                }
            }
        }

        // Slim Menu Bar Icon Hider toggle (full controls live on dedicated 菜单栏收纳 page)
        if let hider = registry.module(ofType: MenuBarHiderModule.self) {
            MenuBarHiderCompactRow(module: hider, registry: registry)
        }

        KKGroupedSection("图标与格式", padding: KKSpace.md) {
            HStack(spacing: KKSpace.md) {
                Text("应用图标样式")
                    .font(KKFont.body)
                    .foregroundStyle(KKTheme.textPrimary)
                Spacer(minLength: KKSpace.sm)
                Picker(
                    "",
                    selection: Binding(
                        get: { config.iconStyle },
                        set: { newStyle in
                            var updated = settings.menuBarConfig
                            updated.iconStyle = newStyle
                            updated.showAppIcon = (newStyle != "hidden")
                            settings.menuBarConfig = updated
                        }
                    )
                ) {
                    Text("kk 图标").tag("monogram")
                    Text("工具符号").tag("sfSymbol")
                    Text("隐藏图标").tag("hidden")
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 240)
            }
            .padding(.vertical, 7)

            KKHairlineDivider()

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
                            var updated = settings.menuBarConfig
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
                VStack(alignment: .leading, spacing: 2) {
                    Text("紧凑数字格式")
                        .font(KKFont.body)
                        .foregroundStyle(KKTheme.textPrimary)
                    Text("例如 52° / 2:15（关闭则显示 52 °C / 2 h 15 m）")
                        .font(KKFont.metaNumeric)
                        .foregroundStyle(KKTheme.textSecondary)
                }
                Spacer(minLength: KKSpace.sm)
                Toggle(
                    "",
                    isOn: Binding(
                        get: { config.compactFormat },
                        set: { val in
                            var updated = settings.menuBarConfig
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
                Text("指标前显示微型图标")
                    .font(KKFont.body)
                    .foregroundStyle(KKTheme.textPrimary)
                Spacer(minLength: KKSpace.sm)
                Toggle(
                    "",
                    isOn: Binding(
                        get: { config.showIconsInMetrics },
                        set: { val in
                            var updated = settings.menuBarConfig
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

        KKGroupedSection("显示指标与排序", padding: KKSpace.md) {
            ForEach(Array(config.items.enumerated()), id: \.element.id) { index, item in
                let displayName = MenuBarFormatter.displayName(for: item.id)
                HStack(spacing: KKSpace.md) {
                    Image(systemName: MenuBarFormatter.symbolName(for: item.id))
                        .font(.system(size: 13, weight: .medium))
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(item.enabled ? KKTheme.accent : KKTheme.textSecondary)
                        .frame(width: 18)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(displayName)
                            .font(KKFont.body)
                            .foregroundStyle(KKTheme.textPrimary)
                        Text(MenuBarFormatter.subtitle(for: item.id))
                            .font(KKFont.meta)
                            .foregroundStyle(KKTheme.textTertiary)
                    }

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

    @ViewBuilder
    private func menuBarPreviewIcon(config: MenuBarConfig) -> some View {
        if !config.showAppIcon || config.iconStyle == "hidden" {
            EmptyView()
        } else if config.iconStyle == "sfSymbol" {
            Image(systemName: "square.grid.2x2")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(KKTheme.textPrimary)
        } else {
            Text("kk")
                .font(.system(size: 9.5, weight: .bold))
                .foregroundStyle(KKTheme.textPrimary)
                .padding(.horizontal, 3.5)
                .padding(.vertical, 1)
                .overlay(
                    RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                        .strokeBorder(KKTheme.textPrimary, lineWidth: 1.2)
                )
        }
    }

    // MARK: - 2. Hotkeys

    @ViewBuilder
    private var hotkeysSection: some View {
        if let conflictMessage {
            HStack(spacing: KKSpace.sm) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(KKTheme.statusWarning)
                Text(conflictMessage)
                    .font(KKFont.body)
                    .foregroundStyle(KKTheme.textPrimary)
                Spacer(minLength: KKSpace.sm)
                if conflictIsSystemShortcut {
                    Button("键盘设置") {
                        openKeyboardShortcutsSettings()
                    }
                    .buttonStyle(KKSecondaryButtonStyle())
                    .lineLimit(1)
                }
                Button("关闭") {
                    self.conflictMessage = nil
                    self.conflictIsSystemShortcut = false
                }
                .buttonStyle(.plain)
                .font(KKFont.metaMedium)
                .foregroundStyle(KKTheme.accent)
                .lineLimit(1)
            }
            .padding(KKSpace.md)
            .background(
                RoundedRectangle(cornerRadius: KKSpace.radiusGroup, style: .continuous)
                    .fill(KKTheme.statusWarning.opacity(0.10))
            )
            .overlay(
                RoundedRectangle(cornerRadius: KKSpace.radiusGroup, style: .continuous)
                    .strokeBorder(KKTheme.statusWarning.opacity(0.32), lineWidth: 1)
            )
        }

        let entries = hotkeyManager.allActions()
        if entries.isEmpty {
            KKPlatter(padding: KKSpace.lg) {
                KKEmptyState(
                    icon: "keyboard",
                    title: "当前没有已注册的全局快捷键",
                    detail: "请先在模块与常规中启用需要快捷键的模块。"
                )
            }
        } else {
            KKGroupedSection("全局快捷键", padding: KKSpace.md) {
                Text("点击录制，按 Delete 清除")
                    .font(KKFont.meta)
                    .foregroundStyle(KKTheme.textSecondary)
                    .lineLimit(1)
            } content: {
                ForEach(Array(entries.enumerated()), id: \.element.action.id) { index, entry in
                    let actionId = entry.action.id
                    let regErr = hotkeyManager.registrationError(forActionId: actionId)
                    let sysWarn = hotkeyManager.systemConflictWarning(forActionId: actionId)

                    HStack(spacing: KKSpace.sm) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(entry.action.title)
                                .font(KKFont.body)
                                .foregroundStyle(KKTheme.textPrimary)
                                .lineLimit(1)
                            HStack(spacing: KKSpace.xs) {
                                Text(moduleDisplayName(entry.moduleId))
                                    .font(KKFont.meta)
                                    .foregroundStyle(KKTheme.textSecondary)
                                    .lineLimit(1)
                                if let regErr {
                                    Text("· \(regErr)")
                                        .font(KKFont.meta)
                                        .foregroundStyle(KKTheme.statusDanger)
                                        .lineLimit(1)
                                    Button("键盘设置") {
                                        openKeyboardShortcutsSettings()
                                    }
                                    .buttonStyle(.plain)
                                    .font(KKFont.metaMedium)
                                    .foregroundStyle(KKTheme.accent)
                                    .lineLimit(1)
                                } else if let sysWarn {
                                    Text("· \(sysWarn)")
                                        .font(KKFont.meta)
                                        .foregroundStyle(KKTheme.statusWarning)
                                        .lineLimit(1)
                                    Button("键盘设置") {
                                        openKeyboardShortcutsSettings()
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
                            isRecording: recordingActionId == actionId,
                            hasError: regErr != nil,
                            hasWarning: sysWarn != nil,
                            onStartRecording: {
                                startRecording(for: actionId)
                            },
                            onCancelRecording: {
                                if recordingActionId == actionId {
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
                                applyRecordedCandidate(candidate, for: actionId, currentBinding: entry.binding)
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

                    if index < entries.count - 1 {
                        KKHairlineDivider()
                    }
                }
            }
        }
    }

    private func openKeyboardShortcutsSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension"),
           NSWorkspace.shared.open(url) {
            return
        }
        if let fallback = URL(string: "x-apple.systempreferences:com.apple.preference.keyboard?Shortcuts") {
            NSWorkspace.shared.open(fallback)
        }
    }

    private func startRecording(for actionId: String) {
        recordingActionId = actionId
        hotkeyManager.setSuspended(true)
    }

    private func stopRecording() {
        let wasRecording = (recordingActionId != nil)
        recordingActionId = nil
        if wasRecording || hotkeyManager.isSuspended {
            hotkeyManager.setSuspended(false)
        }
    }

    private func applyRecordedCandidate(
        _ candidate: HotkeyBinding,
        for actionId: String,
        currentBinding: HotkeyBinding?
    ) {
        let formatted = HotkeyManager.format(binding: candidate)

        // 1. Check conflict against other kkTool actions
        if let conflict = hotkeyManager.conflict(for: candidate, excludingActionId: actionId) {
            NSSound.beep()
            stopRecording()
            conflictMessage = "快捷键 \(formatted) 与 \(conflict.title) 冲突，请更换其他组合键。"
            conflictIsSystemShortcut = false
            return
        }

        // 2. Check conflict against kkTool's own NSApp.mainMenu (`⌘Q`, `⌘W`, `⌘M`, `⌘C`, `⌘V`, etc.)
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

    // MARK: - 3. MCP & AI

    @ViewBuilder
    private var mcpSection: some View {
        KKGroupedSection("本地 MCP 服务", padding: KKSpace.md) {
            if mcpServer.isRunning {
                KKStateBadge("运行中 · 127.0.0.1:\(String(mcpServer.port))", tone: .success, showDot: true)
                    .monospacedDigit()
            } else {
                KKStateBadge("已停止", tone: .neutral, showDot: false)
            }
        } content: {
            HStack(spacing: KKSpace.md) {
                Text("启用本地 MCP 服务")
                    .font(KKFont.body)
                    .foregroundStyle(KKTheme.textPrimary)
                Spacer(minLength: KKSpace.sm)
                Toggle(
                    "",
                    isOn: Binding(
                        get: { settings.mcpEnabled },
                        set: { enabled in
                            settings.mcpEnabled = enabled
                            registry.syncMCPServer()
                        }
                    )
                )
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
            }
            .padding(.vertical, 7)

            KKHairlineDivider()

            HStack(spacing: KKSpace.sm) {
                Text("监听端口")
                    .font(KKFont.body)
                    .foregroundStyle(KKTheme.textPrimary)
                Spacer(minLength: KKSpace.sm)
                TextField("18220", text: $portText)
                    .textFieldStyle(.roundedBorder)
                    .font(KKFont.bodyNumeric)
                    .frame(width: 100)
                    .onSubmit {
                        applyMCPPort()
                    }
                Button(isApplyingPort ? "检测中…" : "应用") {
                    applyMCPPort()
                }
                .buttonStyle(KKSecondaryButtonStyle())
                .disabled(isApplyingPort)
                .lineLimit(1)
            }
            .padding(.vertical, 7)

            KKHairlineDivider()

            HStack(alignment: .center, spacing: KKSpace.md) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("允许 AI 执行写入与控制操作")
                        .font(KKFont.body)
                        .foregroundStyle(KKTheme.textPrimary)
                    Text("开启后允许结束进程、调节风扇转速或创建文件，关闭时仅限只读查询")
                        .font(KKFont.meta)
                        .foregroundStyle(KKTheme.textSecondary)
                }
                Spacer(minLength: KKSpace.sm)
                Toggle("", isOn: $settings.mcpAllowWriteOps)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
            }
            .padding(.vertical, 7)

            if let err = mcpServer.lastError {
                KKHairlineDivider()

                HStack(spacing: KKSpace.sm) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(KKTheme.statusDanger)
                    Text(err)
                        .font(KKFont.meta)
                        .foregroundStyle(KKTheme.statusDanger)
                        .lineLimit(2)
                    Spacer(minLength: KKSpace.sm)
                    Button("重试") {
                        retryMCPServer()
                    }
                    .buttonStyle(KKSecondaryButtonStyle())
                    .disabled(isApplyingPort)
                    .lineLimit(1)
                }
                .padding(.vertical, 7)
            }

            KKHairlineDivider()

            HStack(spacing: KKSpace.lg) {
                HStack(spacing: KKSpace.xs) {
                    Text("已处理请求")
                        .font(KKFont.meta)
                        .foregroundStyle(KKTheme.textSecondary)
                    Text("\(mcpServer.requestCount)")
                        .font(KKFont.metaMediumNumeric)
                        .foregroundStyle(KKTheme.textPrimary)
                }
                HStack(spacing: KKSpace.xs) {
                    Text("SSE 连接")
                        .font(KKFont.meta)
                        .foregroundStyle(KKTheme.textSecondary)
                    Text("\(mcpServer.activeSSEClients)")
                        .font(KKFont.metaMediumNumeric)
                        .foregroundStyle(KKTheme.textPrimary)
                }
            }
            .padding(.top, 8)
            .padding(.bottom, 2)
        }

        KKGroupedSection("模块 AI 授权", padding: KKSpace.md) {
            Text("仅对已勾选模块开放 AI 工具")
                .font(KKFont.meta)
                .foregroundStyle(KKTheme.textSecondary)
                .lineLimit(1)
        } content: {
            LazyVGrid(
                columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())],
                alignment: .leading,
                spacing: KKSpace.sm
            ) {
                ForEach(registry.modules, id: \.id) { mod in
                    Toggle(
                        mod.name,
                        isOn: Binding(
                            get: { settings.mcpAllowedModules.contains(mod.id) },
                            set: { allowed in
                                if allowed {
                                    settings.mcpAllowedModules.insert(mod.id)
                                } else {
                                    settings.mcpAllowedModules.remove(mod.id)
                                }
                                registry.syncMCPServer()
                            }
                        )
                    )
                    .toggleStyle(.checkbox)
                    .font(KKFont.body)
                }
            }
        }

        KKGroupedSection("客户端接入配置", padding: KKSpace.md) {
            Picker("", selection: $mcpConfigMode) {
                ForEach(MCPConfigMode.allCases, id: \.self) { mode in
                    Text(mode.rawValue).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 240)
        } content: {
            VStack(alignment: .leading, spacing: KKSpace.md) {
                let configJSON = mcpConfigMode == .stdio ? stdioMCPConfigJSON() : httpMCPConfigJSON()

                Text(configJSON)
                    .font(KKFont.monoMeta)
                    .foregroundStyle(KKTheme.textPrimary)
                    .textSelection(.enabled)
                    .padding(KKSpace.md)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(KKTheme.elevatedBackground)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(KKTheme.hairlineSeparator, lineWidth: 0.75)
                    )

                HStack(spacing: KKSpace.sm) {
                    Button("复制配置") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(configJSON, forType: .string)
                        HUDToast.shared.show("已复制 MCP 配置", style: .success)
                    }
                    .buttonStyle(KKPrimaryButtonStyle())
                    .lineLimit(1)

                    Text("适用于 Claude Code、Cursor、Codex 与 Antigravity")
                        .font(KKFont.meta)
                        .foregroundStyle(KKTheme.textSecondary)
                }
            }
        }
    }

    private func retryMCPServer() {
        settings.mcpEnabled = true
        mcpServer.stop()
        registry.syncMCPServer()
        let targetPort = settings.mcpPort
        isApplyingPort = true
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 160_000_000)
            isApplyingPort = false
            if mcpServer.lastError == nil && mcpServer.isRunning && mcpServer.port == targetPort {
                HUDToast.shared.show("MCP 服务已启动（端口 \(targetPort)）", style: .success)
            } else {
                let errDetail = mcpServer.lastError ?? "端口可能已被占用"
                HUDToast.shared.show("端口 \(targetPort) 启动失败，\(errDetail)", style: .error)
            }
        }
    }

    private func applyMCPPort() {
        let trimmed = portText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let parsed = Int(trimmed), parsed > 1023, parsed <= 65535 else {
            HUDToast.shared.show("请输入 1024–65535 之间的有效端口", style: .error)
            return
        }

        settings.mcpPort = parsed
        registry.syncMCPServer()

        guard settings.mcpEnabled else {
            HUDToast.shared.show("MCP 端口已保存为 \(parsed)（开启服务后生效）", style: .info)
            return
        }

        isApplyingPort = true
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 160_000_000)
            isApplyingPort = false
            if mcpServer.lastError == nil && mcpServer.isRunning && mcpServer.port == parsed {
                HUDToast.shared.show("MCP 端口已更新为 \(parsed)", style: .success)
            } else {
                let errDetail = mcpServer.lastError ?? "端口可能已被占用"
                HUDToast.shared.show("端口 \(parsed) 启动失败，\(errDetail)", style: .error)
            }
        }
    }

    private func stdioMCPConfigJSON() -> String {
        let bridgePath = Bundle.main.executableURL?
            .deletingLastPathComponent()
            .appendingPathComponent("kktool-mcp").path
            ?? "/Applications/kkTools.app/Contents/MacOS/kktool-mcp"
        return """
        {
          "mcpServers": {
            "kktool": {
              "command": "\(bridgePath)",
              "env": {
                "KKTOOL_MCP_URL": "http://127.0.0.1:\(settings.mcpPort)/mcp"
              }
            }
          }
        }
        """
    }

    private func httpMCPConfigJSON() -> String {
        """
        {
          "mcpServers": {
            "kktool": {
              "type": "http",
              "url": "http://127.0.0.1:\(settings.mcpPort)/mcp"
            }
          }
        }
        """
    }

    // MARK: - 4. System Permissions

    private var permissionsSection: some View {
        KKGroupedSection("macOS 系统权限", padding: KKSpace.md) {
            Button("刷新") {
                permissions.refreshAll()
            }
            .buttonStyle(KKSecondaryButtonStyle())
            .lineLimit(1)
        } content: {
            permissionRow(
                title: "辅助功能",
                reason: "用于窗口分屏移动缩放、剪贴板自动粘贴及前台窗口标题统计",
                granted: permissions.accessibilityGranted,
                statusText: permissions.accessibilityGranted ? "已授权" : "未授权",
                actionTitle: "申请授权"
            ) {
                permissions.requestAccessibility()
            }

            KKHairlineDivider()

            permissionRow(
                title: "屏幕录制",
                reason: "用于区域截图、OCR 文字识别、二维码扫描与屏幕取色",
                granted: permissions.screenRecordingGranted,
                statusText: permissions.screenRecordingGranted ? "已授权" : "未授权",
                actionTitle: "申请授权"
            ) {
                permissions.requestScreenRecording()
            }

            KKHairlineDivider()

            permissionRow(
                title: "访达扩展",
                reason: "用于在访达右键菜单中直接新建 Office/文本文件与打开终端",
                granted: permissions.finderExtensionEnabled,
                statusText: permissions.finderExtensionEnabled
                    ? "已启用"
                    : (permissions.finderExtensionInstalled ? "已安装未启用" : "未注册"),
                actionTitle: permissions.finderExtensionEnabled ? "扩展设置" : "启用"
            ) {
                if permissions.finderExtensionEnabled {
                    permissions.openSystemSettings(.extensions)
                } else {
                    Task {
                        let ok = await permissions.enableFinderExtension()
                        HUDToast.shared.show(
                            ok ? "访达右键扩展已启用" : "请在系统设置中手动勾选 kkTools 扩展",
                            style: ok ? .success : .warning
                        )
                        if !ok {
                            permissions.openSystemSettings(.extensions)
                        }
                    }
                }
            }

            KKHairlineDivider()

            permissionRow(
                title: "本地网络",
                reason: "用于局域网唤醒 (Wake-on-LAN) 发送魔术包及 ARP 局域网设备扫描",
                granted: true,
                statusText: "系统按需授权",
                actionTitle: "打开设置"
            ) {
                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_LocalNetwork") {
                    NSWorkspace.shared.open(url)
                }
            }

            KKHairlineDivider()

            permissionRow(
                title: "Microsoft Edge 自动化",
                reason: "仅在前台切换到 Edge 时读取当前标签页域名，自动跳过 InPrivate 隐私窗口",
                granted: permissions.edgeAutomationStatus == .granted,
                statusText: edgeStatusText(permissions.edgeAutomationStatus),
                actionTitle: "打开设置"
            ) {
                permissions.openSystemSettings(.automation)
            }
        }
    }

    private func edgeStatusText(_ status: PermissionStatus) -> String {
        switch status {
        case .granted: return "已授权"
        case .denied: return "已拒绝"
        case .notDetermined: return "首次触发时询问"
        }
    }

    private func permissionRow(
        title: String,
        reason: String,
        granted: Bool,
        statusText: String,
        actionTitle: String,
        action: @escaping () -> Void
    ) -> some View {
        HStack(alignment: .center, spacing: KKSpace.md) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(KKFont.bodyMedium)
                    .foregroundStyle(KKTheme.textPrimary)
                Text(reason)
                    .font(KKFont.meta)
                    .foregroundStyle(KKTheme.textSecondary)
            }
            Spacer(minLength: KKSpace.sm)
            KKStateBadge(statusText, tone: granted ? .success : .warning, showDot: true)
            Button(actionTitle, action: action)
                .buttonStyle(KKSecondaryButtonStyle())
                .lineLimit(1)
        }
        .padding(.vertical, 8)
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

// MARK: - Simple Flow Wrap Layout for Bundle Chips

private struct FlowWrapView<Item: Hashable, Content: View>: View {
    let items: [Item]
    let content: (Item) -> Content

    var body: some View {
        WrappingHStack(items: items, content: content)
    }
}

private struct WrappingHStack<Item: Hashable, Content: View>: View {
    let items: [Item]
    let content: (Item) -> Content

    var body: some View {
        LazyVGrid(
            columns: [GridItem(.adaptive(minimum: 150, maximum: 240), spacing: KKSpace.sm, alignment: .leading)],
            alignment: .leading,
            spacing: KKSpace.sm
        ) {
            ForEach(items, id: \.self) { item in
                content(item)
            }
        }
    }
}

// MARK: - Compact Menu Bar Hider Toggle (Full Controls Live on Dedicated 菜单栏收纳 Page)

private struct MenuBarHiderCompactRow: View {
    @ObservedObject var module: MenuBarHiderModule
    @ObservedObject var registry: ModuleRegistry

    private var isEnabled: Bool {
        registry.isModuleEnabled(module.id)
    }

    var body: some View {
        KKGroupedSection("菜单栏图标收纳", padding: KKSpace.md) {
            HStack(spacing: KKSpace.md) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("启用菜单栏收纳")
                        .font(KKFont.body)
                        .foregroundStyle(KKTheme.textPrimary)
                    Text(module.hasPositionWarning ? "分隔符位置异常，去菜单栏收纳页调整" : "去菜单栏收纳页调整")
                        .font(KKFont.meta)
                        .foregroundStyle(module.hasPositionWarning ? KKTheme.statusWarning : KKTheme.textSecondary)
                }

                Spacer(minLength: KKSpace.sm)

                KKStateBadge(
                    statusBadgeText,
                    tone: statusBadgeTone,
                    showDot: isEnabled && module.isRunning
                )

                if module.onOpenSettings != nil {
                    Button("打开") {
                        module.onOpenSettings?()
                    }
                    .buttonStyle(KKSecondaryButtonStyle())
                    .lineLimit(1)
                }

                Toggle(
                    "",
                    isOn: Binding(
                        get: { isEnabled },
                        set: { enabled in
                            registry.setModuleEnabled(module.id, enabled: enabled)
                            HUDToast.shared.show(
                                enabled ? "已启用菜单栏收纳" : "已停用菜单栏收纳",
                                style: .info
                            )
                        }
                    )
                )
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
            }
            .padding(.vertical, 4)
        }
    }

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
