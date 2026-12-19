import AppKit
import SwiftUI
import UniformTypeIdentifiers

public struct SettingsView: View {
    public enum Tab: String, CaseIterable, Identifiable, Hashable {
        case general = "模块与常规"
        case permissions = "系统权限"

        public var id: String { rawValue }
    }

    private enum UpdateMirrorOption: String, CaseIterable, Identifiable, Hashable {
        case china = "china"
        case github = "github"

        var id: String { rawValue }

        var title: String {
            switch self {
            case .china: return "国内镜像优先"
            case .github: return "GitHub 直连"
            }
        }
    }

    @ObservedObject private var registry = ModuleRegistry.shared
    @ObservedObject private var settings = SettingsStore.shared
    @ObservedObject private var permissions = PermissionHelper.shared
    @ObservedObject private var launchAtLogin = LaunchAtLogin.shared
    @ObservedObject private var updater = AppUpdater.shared

    private var externalTab: Binding<Tab>?
    private let onOpenMenuBarSettings: (() -> Void)?
    @State private var localTab: Tab = .general
    @State private var newExcludedBundle: String = ""

    public init(initialTab: Tab = .general, onOpenMenuBarSettings: (() -> Void)? = nil) {
        self.externalTab = nil
        self.onOpenMenuBarSettings = onOpenMenuBarSettings
        _localTab = State(initialValue: initialTab)
    }

    public init(selectedTab: Binding<Tab>, onOpenMenuBarSettings: (() -> Void)? = nil) {
        self.externalTab = selectedTab
        self.onOpenMenuBarSettings = onOpenMenuBarSettings
        _localTab = State(initialValue: selectedTab.wrappedValue)
    }

    private var activeTabBinding: Binding<Tab> {
        externalTab ?? $localTab
    }

    private var activeTab: Tab {
        externalTab?.wrappedValue ?? localTab
    }

    public var body: some View {
        KKFloatingPageShell(scrollable: true) {
            KKSegmentedControl(
                items: Tab.allCases,
                selection: activeTabBinding,
                title: { $0.rawValue }
            )
        } content: {
            switch activeTab {
            case .general:
                generalSection
            case .permissions:
                permissionsSection
            }
        }
        .onAppear {
            launchAtLogin.refresh()
            permissions.refreshAll()
        }
    }

    // MARK: - 1. General & Modules

    @ViewBuilder
    private var generalSection: some View {
        softwareUpdateSection

        KKGroupedSection("模块总开关", padding: KKSpace.md) {
            ForEach(Array(registry.modules.enumerated()), id: \.element.id) { index, mod in
                let isFanlessThermal = (mod.id == KKModuleID.thermal && !ThermalFanModule.deviceSupportsFanControl)
                HStack(spacing: KKSpace.md) {
                    let section = DashboardSection(rawValue: mod.id)
                    let tint = section?.tint ?? Color.orange
                    Image(systemName: section?.icon ?? mod.icon)
                        .font(.system(size: 14, weight: .medium))
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(isFanlessThermal ? KKTheme.textTertiary : tint)
                        .frame(width: 28, height: 28)
                        .background(tint.opacity(0.10), in: RoundedRectangle(cornerRadius: 8))
                        .accessibilityHidden(true)

                    Text(mod.name)
                        .font(KKFont.body)
                        .foregroundStyle(isFanlessThermal ? KKTheme.textSecondary : KKTheme.textPrimary)
                        .lineLimit(1)

                    Spacer(minLength: KKSpace.sm)

                    if isFanlessThermal {
                        KKStateBadge("无风扇设备", tone: .neutral, showDot: false)
                    }

                    Toggle(
                        "",
                        isOn: Binding(
                            get: { isFanlessThermal ? false : registry.isModuleEnabled(mod.id) },
                            set: { enabled in
                                guard !isFanlessThermal else { return }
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
                    .disabled(isFanlessThermal)
                    .accessibilityLabel(mod.name)
                }
                .padding(.vertical, 7)

                if index < registry.modules.count - 1 {
                    KKHairlineDivider(leadingInset: 40)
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
                if launchAtLogin.statusDescription.contains("需") {
                    KKStateBadge(launchAtLogin.statusDescription, tone: .warning)
                }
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
                    onOpenMenuBarSettings?()
                }
                .buttonStyle(KKSecondaryButtonStyle())
                .lineLimit(1)
            }
            .padding(.vertical, 7)
        }

        KKGroupedSection("用机统计与剪贴板", padding: KKSpace.md) {
            HStack(spacing: KKSpace.md) {
                Text("闲置判定时间")
                    .font(KKFont.body)
                    .foregroundStyle(KKTheme.textPrimary)
                Spacer(minLength: KKSpace.sm)
                Picker("", selection: $settings.usageIdleThresholdSec) {
                    Text("1 分钟").tag(60)
                    Text("2 分钟").tag(120)
                    Text("3 分钟").tag(180)
                    Text("5 分钟").tag(300)
                    Text("10 分钟").tag(600)
                }
                .labelsHidden()
                .frame(width: 120)
            }
            .padding(.vertical, 7)

            KKHairlineDivider()

            HStack(spacing: KKSpace.md) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("每日重置时间")
                        .font(KKFont.body)
                        .foregroundStyle(KKTheme.textPrimary)
                    Text("凌晨早于此时间的记录计入前一天")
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
                Text("剪贴板历史上限")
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
                Text("剪贴板忽略应用")
                    .font(KKFont.bodyMedium)
                    .foregroundStyle(KKTheme.textPrimary)

                HStack(spacing: KKSpace.sm) {
                    TextField("输入应用 Bundle ID，例如 com.bitwarden.desktop", text: $newExcludedBundle)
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
        KKGroupedSection("软件更新", padding: KKSpace.md) {
            HStack(spacing: KKSpace.xs) {
                KKStateBadge("v\(updater.currentVersion)", tone: .neutral)
                updateStatusBadge
            }
        } content: {
            // Row 1: Auto-update master toggle (default ON)
            HStack(spacing: KKSpace.md) {
                Text("自动更新")
                    .font(KKFont.body)
                    .foregroundStyle(KKTheme.textPrimary)
                Spacer(minLength: KKSpace.sm)
                Toggle("", isOn: $settings.autoCheckUpdates)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .onChange(of: settings.autoCheckUpdates) { _, enabled in
                        updater.handleAutoUpdateToggleChanged(enabled: enabled)
                    }
            }
            .padding(.vertical, 7)

            KKHairlineDivider()

            // Row 2: Mirror mode preference
            HStack(spacing: KKSpace.md) {
                Text("更新线路")
                    .font(KKFont.body)
                    .foregroundStyle(KKTheme.textPrimary)
                Spacer(minLength: KKSpace.sm)
                KKSegmentedControl(
                    items: UpdateMirrorOption.allCases,
                    selection: UpdateMirrorOption(rawValue: settings.updateMirrorMode) ?? .china,
                    onSelect: { settings.updateMirrorMode = $0.rawValue },
                    title: { $0.title }
                )
            }
            .padding(.vertical, 7)

            KKHairlineDivider()

            // Row 3: Live state, progress & action buttons (fixed 2-line height to prevent vertical jumps)
            VStack(alignment: .leading, spacing: KKSpace.sm) {
                HStack(spacing: KKSpace.sm) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(updatePrimaryStatusLine)
                            .font(KKFont.meta)
                            .foregroundStyle(updateDetailColor)
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .help(updatePrimaryStatusLine)
                        Text(
                            settings.lastUpdateCheckTimestamp > 0
                                ? "上次检查：\(formatUpdateCheckTime(settings.lastUpdateCheckTimestamp))"
                                : "尚未检查过更新"
                        )
                        .font(KKFont.metaNumeric)
                        .foregroundStyle(KKTheme.textTertiary)
                        .lineLimit(1)
                    }
                    .frame(minHeight: 32, alignment: .leading)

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

    private var updatePrimaryStatusLine: String {
        switch updater.state {
        case .idle:
            return "当前版本 v\(updater.currentVersion)"
        case .checking(let source):
            return "正在连接 \(source)…"
        case .upToDate(_, let source):
            return "已是最新版本（\(source)）"
        case .available(let info, let source):
            return "发现新版本 kkTools v\(info.version)（来源：\(source)）"
        case .downloading(let info, _, let source):
            return "正在下载 kkTools v\(info.version)（\(source)）"
        case .verifying(let info):
            return "正在校验 v\(info.version) 安装包签名…"
        case .readyToInstall(let info, _):
            return "v\(info.version) 已下载就绪，可重启安装或退出时自动更新"
        case .installing(let info):
            return "正在安装 v\(info.version) 并准备重启…"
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

    private static let updateCheckTimeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "MM-dd HH:mm"
        return formatter
    }()

    private func formatUpdateCheckTime(_ timestamp: TimeInterval) -> String {
        Self.updateCheckTimeFormatter.string(from: Date(timeIntervalSince1970: timestamp))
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
                    Button("版本记录") {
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

    // MARK: - 2. System Permissions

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
                reason: "用于在访达右键菜单中新建常用文件与打开终端",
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
                reason: "用于局域网唤醒设备与扫描局域网主机",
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
                reason: "仅在使用 Edge 时统计当前网站域名，自动跳过隐私窗口",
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
