import AppKit
import SwiftUI

// MARK: - Sidebar Navigation Sections

public enum DashboardSection: String, CaseIterable, Identifiable, Hashable {
    case usage
    case clipboard
    case capture
    case finder
    case standlock
    case wallpaper
    case quickShortcuts = "quick_shortcuts"
    case menubarHider = "menubar_hider"
    case wol
    case netports
    case thermal
    case windowsnap
    case aiMCP = "ai_mcp"
    case settings

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .usage: return "用机时长"
        case .clipboard: return "剪贴板与片段"
        case .capture: return "截图与识别"
        case .finder: return "访达右键模板"
        case .standlock: return "久坐与番茄"
        case .wallpaper: return "精选壁纸"
        case .quickShortcuts: return "快捷键与触发"
        case .menubarHider: return "菜单栏设置"
        case .wol: return "局域网唤醒"
        case .netports: return "流量与端口"
        case .thermal: return "温控与风扇"
        case .windowsnap: return "窗口分屏"
        case .aiMCP: return "AI 与 MCP"
        case .settings: return "设置"
        }
    }

    public var icon: String {
        switch self {
        case .usage: return "chart.bar.xaxis"
        case .clipboard: return "doc.on.clipboard"
        case .capture: return "viewfinder"
        case .finder: return "folder.badge.plus"
        case .standlock: return "figure.walk"
        case .wallpaper: return "photo.on.rectangle.angled"
        case .quickShortcuts: return "command.square"
        case .menubarHider: return "menubar.rectangle"
        case .wol: return "power"
        case .netports: return "network"
        case .thermal: return "thermometer.medium"
        case .windowsnap: return "rectangle.split.2x1"
        case .aiMCP: return "sparkles"
        case .settings: return "gearshape"
        }
    }
}

// MARK: - Tool discovery

extension DashboardSection {
    static let groups: [(title: String, items: [DashboardSection])] = [
        ("日常", [.usage, .standlock, .clipboard, .capture]),
        ("工作空间", [.finder, .quickShortcuts, .windowsnap, .wallpaper, .menubarHider]),
        ("系统", [.netports, .thermal, .wol, .aiMCP, .settings])
    ]

    var tint: Color {
        switch self {
        case .usage, .finder, .windowsnap: return .blue
        case .standlock, .thermal: return .orange
        case .clipboard, .quickShortcuts: return .indigo
        case .capture, .netports: return .teal
        case .wallpaper, .wol: return .green
        case .aiMCP: return .purple
        case .menubarHider, .settings: return .secondary
        }
    }

    private var keywords: String {
        switch self {
        case .usage: return "统计 屏幕时间 应用 域名 usage screen time"
        case .clipboard: return "粘贴 复制 历史 收藏 剪切板 clipboard snippets"
        case .capture: return "二维码 扫码 钉图 取色 截屏 文字 ocr capture qr"
        case .finder: return "新建文件 菜单 终端 finder templates"
        case .standlock: return "专注 提醒 休息 护眼 番茄钟 pomodoro break"
        case .wallpaper: return "背景 桌面 图片 wallpaper"
        case .quickShortcuts: return "直达 全局 键盘 快捷指令 hotkey leader shortcuts"
        case .menubarHider: return "图标 收纳 隐藏 menu bar"
        case .wol: return "开机 远程 唤醒 wake lan wol"
        case .netports: return "网络 网速 进程 监听 network ports"
        case .thermal: return "温度 散热 转速 thermal fan"
        case .windowsnap: return "布局 最大化 缩放 平铺 window snap"
        case .aiMCP: return "服务 授权 模型 ai mcp"
        case .settings: return "权限 模块 防休眠 启动 更新 通用 偏好 settings"
        }
    }

    static func matchingGroups(_ query: String, hasFan: Bool) -> [(title: String, items: [DashboardSection])] {
        let terms = query.split(whereSeparator: { $0.isWhitespace })
        return groups.compactMap { group in
            let items = group.items.filter { page in
                guard hasFan || page != .thermal else { return false }
                let text = [page.title, page.rawValue, page.keywords, group.title].joined(separator: " ")
                return terms.allSatisfy { text.localizedStandardContains(String($0)) }
            }
            return items.isEmpty ? nil : (group.title, items)
        }
    }
}

private struct DashboardTitleKey: EnvironmentKey {
    static let defaultValue = ""
}

extension EnvironmentValues {
    var dashboardTitle: String {
        get { self[DashboardTitleKey.self] }
        set { self[DashboardTitleKey.self] = newValue }
    }
}

// MARK: - Lazy Dashboard Window Controller (Destroyed on Close -> 0% Idle GPU)

@MainActor
public final class DashboardWindowController: NSObject, NSWindowDelegate {
    private static let defaultWindowSize = NSSize(width: 1080, height: 736)
    private static let minWindowSize = NSSize(width: 940, height: 640)

    private var window: NSWindow?
    private let state = DashboardNavigationState()

    public var isOpen: Bool {
        window?.isVisible ?? false
    }

    public func open(
        section: DashboardSection? = nil,
        settingsTab: SettingsView.Tab? = nil,
        quickShortcutsTab: QuickShortcutsView.ModeTab? = nil
    ) {
        if let section {
            state.selectedSection = section
        }
        if let settingsTab {
            state.settingsTab = settingsTab
        }
        if let quickShortcutsTab {
            state.quickShortcutsTab = quickShortcutsTab
        }

        if let existing = window {
            NSApp.setActivationPolicy(.regular)
            NSApp.activate(ignoringOtherApps: true)
            existing.makeKeyAndOrderFront(nil)
            return
        }

        let newWindow = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1080, height: 736),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        newWindow.title = "kkTools"
        newWindow.titleVisibility = .hidden
        newWindow.titlebarAppearsTransparent = false
        newWindow.toolbarStyle = .unified
        newWindow.isReleasedWhenClosed = false
        newWindow.delegate = self

        let rootView = DashboardRootView(
            navState: state,
            onHideForScreenCapture: { [weak self] action in
                self?.hideTemporarilyForCapture(then: action)
            }
        )
        let hostingController = NSHostingController(rootView: rootView)
        hostingController.sizingOptions = []
        newWindow.contentViewController = hostingController

        let minWindowSize = Self.minWindowSize
        newWindow.contentMinSize = minWindowSize
        newWindow.minSize = minWindowSize
        newWindow.setContentSize(Self.defaultWindowSize)
        newWindow.center()

        window = newWindow
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        newWindow.makeKeyAndOrderFront(nil)
        newWindow.makeFirstResponder(nil)
        // Re-assert minimum size after NavigationSplitView's first SwiftUI layout pass
        DispatchQueue.main.async { [weak newWindow] in
            guard let newWindow else { return }
            newWindow.contentMinSize = Self.minWindowSize
            newWindow.minSize = Self.minWindowSize
        }
    }

    func focusToolSearch() {
        open()
        state.searchRequested = true
    }

    public func close() {
        window?.close()
    }

    /// Closes DashboardWindow cleanly before screen capture / OCR / QR / Color Picker
    /// so the 920×640 Dashboard window never occludes the desktop target underneath
    /// and the 0% idle GPU contract holds after capture completes.
    private func hideTemporarilyForCapture(then action: @escaping () -> Void) {
        window?.close()
        NSApp.setActivationPolicy(.accessory)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
            action()
        }
    }

    public func windowWillResize(_ sender: NSWindow, to frameSize: NSSize) -> NSSize {
        NSSize(
            width: max(frameSize.width, Self.minWindowSize.width),
            height: max(frameSize.height, Self.minWindowSize.height)
        )
    }

    public func windowDidResize(_ notification: Notification) {
        guard let win = notification.object as? NSWindow else { return }
        if win.minSize.width < Self.minWindowSize.width || win.minSize.height < Self.minWindowSize.height {
            win.contentMinSize = Self.minWindowSize
            win.minSize = Self.minWindowSize
        }
        let f = win.frame
        if f.width < Self.minWindowSize.width - 0.5 || f.height < Self.minWindowSize.height - 0.5 {
            var clamped = f
            let newH = max(f.height, Self.minWindowSize.height)
            clamped.origin.y -= (newH - f.height)
            clamped.size = NSSize(
                width: max(f.width, Self.minWindowSize.width),
                height: newH
            )
            win.setFrame(clamped, display: true)
        }
    }

    public func windowWillClose(_ notification: Notification) {
        guard let current = window else { return }
        current.delegate = nil
        window = nil
        // Defer teardown past the current run-loop autorelease pool drain
        DispatchQueue.main.async {
            current.contentViewController = nil
            current.contentView = nil
            // Return to accessory mode so Dock stays clutter-free & GPU drops to 0%
            NSApp.setActivationPolicy(.accessory)
        }
    }
}

@MainActor
private final class DashboardNavigationState: ObservableObject {
    @Published var searchRequested = false
    @Published var selectedSection: DashboardSection = .usage
    @Published var settingsTab: SettingsView.Tab = .general
    @Published var quickShortcutsTab: QuickShortcutsView.ModeTab = .globalHotkeys
}

// MARK: - Dashboard Root Split View

private struct DashboardRootView: View {
    @ObservedObject var navState: DashboardNavigationState
    @ObservedObject private var registry = ModuleRegistry.shared
    let onHideForScreenCapture: (@escaping () -> Void) -> Void

    @State private var query = ""
    @FocusState private var searching: Bool
    @State private var visibility: NavigationSplitViewVisibility = .all

    private var matches: [(title: String, items: [DashboardSection])] {
        DashboardSection.matchingGroups(query, hasFan: ThermalFanModule.deviceSupportsFanControl)
    }

    private func select(_ section: DashboardSection) {
        // Do not rebuild the rows during an AppKit selection callback.
        navState.selectedSection = section
        if searching || !query.isEmpty {
            DispatchQueue.main.async {
                searching = false
                query = ""
            }
        }
    }

    var body: some View {
        NavigationSplitView(columnVisibility: $visibility) {
            VStack(spacing: 0) {
                HStack(spacing: 7) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("搜索工具", text: $query)
                        .textFieldStyle(.plain)
                        .focused($searching)
                        .accessibilityLabel("搜索工具")
                        .onSubmit {
                            guard !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
                            if let first = matches.first?.items.first { select(first) }
                        }
                        .onExitCommand {
                            query = ""
                            searching = false
                        }
                    if query.isEmpty {
                        Button("⌘K") { searching = true }
                            .buttonStyle(.plain)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .accessibilityLabel("聚焦搜索工具")
                    } else {
                        Button {
                            query = ""
                            searching = true
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                        .accessibilityLabel("清除工具搜索")
                    }
                }
                .padding(.horizontal, 10)
                .frame(height: 30)
                .background(.primary.opacity(0.06), in: Capsule())
                .overlay(Capsule().strokeBorder(searching ? Color.accentColor : .clear, lineWidth: 2))
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .onAppear {
                    if navState.searchRequested {
                        searching = true
                        navState.searchRequested = false
                    }
                }

                List(selection: Binding<DashboardSection?>(
                    get: { query.isEmpty ? navState.selectedSection : nil },
                    set: { if let page = $0 { select(page) } }
                )) {
                    ForEach(matches, id: \.title) { group in
                        Section(group.title) {
                            ForEach(group.items) { section in sidebarRow(section) }
                        }
                    }
                }
                .id(query.isEmpty)
                .listStyle(.sidebar)
                .environment(\.defaultMinListRowHeight, 29)
                .overlay {
                    if matches.isEmpty {
                        ContentUnavailableView("没有匹配的工具", systemImage: "magnifyingglass")
                    }
                }
            }
            .navigationSplitViewColumnWidth(min: 195, ideal: 218, max: 260)
        } detail: {
            detailContent(for: navState.selectedSection)
                .environment(\.dashboardTitle, navState.selectedSection.title)
                .background(KKTheme.windowBackground)
        }
        .navigationSplitViewStyle(.balanced)
        .frame(minWidth: 940, minHeight: 640)
        .onChange(of: navState.searchRequested, initial: true) { _, requested in
            if requested {
                visibility = .all
                DispatchQueue.main.async {
                    searching = true
                    navState.searchRequested = false
                }
            }
        }
        .onChange(of: navState.selectedSection) { _, _ in
            if !query.isEmpty {
                DispatchQueue.main.async { query = "" }
            }
        }
    }

    private func sidebarRow(_ section: DashboardSection) -> some View {
        let off = section != .settings && section != .aiMCP && section != .menubarHider
            && !registry.isModuleEnabled(section.rawValue)
        return Label {
            HStack {
                Text(section.title).lineLimit(1)
                if off {
                    Spacer(minLength: 2)
                    Image(systemName: "pause.circle")
                        .font(.caption)
                        .help("模块已停用")
                        .accessibilityLabel("已停用")
                }
            }
        } icon: {
            Image(systemName: section.icon)
                .symbolRenderingMode(.hierarchical)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(off ? Color.secondary : section.tint)
        }
        .opacity(off ? 0.72 : 1)
        .tag(section)
    }

    @ViewBuilder
    private func detailContent(for section: DashboardSection) -> some View {
        switch section {
        case .usage:
            if let mod = registry.module(ofType: UsageTrackerModule.self) {
                UsageView(module: mod)
            } else {
                unavailableView("用机时长")
            }

        case .clipboard:
            if let mod = registry.module(ofType: ClipboardModule.self) {
                ClipboardView(module: mod)
            } else {
                unavailableView("剪贴板与片段")
            }

        case .capture:
            if let mod = registry.module(ofType: CaptureModule.self) {
                CaptureView(
                    module: mod,
                    onHideForCapture: onHideForScreenCapture,
                    onOpenHotkeys: {
                        navState.quickShortcutsTab = .globalHotkeys
                        navState.selectedSection = .quickShortcuts
                    }
                )
            } else {
                unavailableView("截图与识别")
            }

        case .finder:
            if let mod = registry.module(ofType: FinderActionsModule.self) {
                FinderTemplatesView(module: mod)
            } else {
                unavailableView("访达右键模板")
            }

        case .standlock:
            if let mod = registry.module(ofType: StandLockModule.self) {
                StandLockView(module: mod)
            } else {
                unavailableView("久坐与番茄")
            }

        case .wallpaper:
            if let mod = registry.module(ofType: WallpaperModule.self) {
                WallpaperView(module: mod)
            } else {
                unavailableView("精选壁纸")
            }

        case .quickShortcuts:
            if let mod = registry.module(ofType: QuickShortcutsModule.self) {
                QuickShortcutsView(module: mod, selectedTab: $navState.quickShortcutsTab)
            } else {
                unavailableView("快捷键与触发")
            }

        case .menubarHider:
            if let mod = registry.module(ofType: MenuBarHiderModule.self) {
                MenuBarSettingsView(
                    module: mod,
                    onOpenHotkeys: {
                        navState.quickShortcutsTab = .globalHotkeys
                        navState.selectedSection = .quickShortcuts
                    }
                )
            } else {
                unavailableView("菜单栏设置")
            }

        case .wol:
            if let mod = registry.module(ofType: WakeOnLANModule.self) {
                WolView(module: mod)
            } else {
                unavailableView("局域网唤醒")
            }

        case .netports:
            if let mod = registry.module(ofType: NetPortsModule.self) {
                NetPortsView(module: mod)
            } else {
                unavailableView("流量与端口")
            }

        case .thermal:
            if !ThermalFanModule.deviceSupportsFanControl {
                fanlessThermalFallbackView
            } else if let mod = registry.module(ofType: ThermalFanModule.self) {
                ThermalView(module: mod)
            } else {
                unavailableView("温控与风扇")
            }

        case .windowsnap:
            if let mod = registry.module(ofType: WindowSnapModule.self) {
                WindowSnapDashboardView(
                    module: mod,
                    onOpenHotkeys: {
                        navState.quickShortcutsTab = .globalHotkeys
                        navState.selectedSection = .quickShortcuts
                    }
                )
            } else {
                unavailableView("窗口分屏")
            }

        case .aiMCP:
            AIMCPView()

        case .settings:
            SettingsView(
                selectedTab: $navState.settingsTab,
                onOpenMenuBarSettings: {
                    navState.selectedSection = .menubarHider
                }
            )
        }
    }

    private func unavailableView(_ name: String) -> some View {
        KKEmptyState(
            icon: "exclamationmark.circle",
            title: "\(name)未加载"
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var fanlessThermalFallbackView: some View {
        let model = ThermalFanModule.currentHardwareModel()
        let detail = model.isEmpty
            ? "已识别当前设备无内置风扇，自动不开启温控与风扇功能。"
            : "已识别当前设备（\(model)）无内置风扇，自动不开启温控与风扇功能。"
        return KKEmptyState(
            icon: "fan.slash",
            title: "当前设备无内置风扇",
            detail: detail,
            actionTitle: "返回用机时长",
            action: {
                navState.selectedSection = .usage
            }
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Window Snap Dashboard View

private struct WindowSnapDashboardView: View {
    @ObservedObject var module: WindowSnapModule
    let onOpenHotkeys: () -> Void
    @ObservedObject private var hotkeyManager = HotkeyManager.shared
    @ObservedObject private var permissions = PermissionHelper.shared

    var body: some View {
        KKFloatingPageShell("窗口分屏") {
            if permissions.accessibilityGranted {
                KKStateBadge("辅助功能已授权", tone: .success, showDot: true)
            }

            Button("自定义快捷键") {
                onOpenHotkeys()
            }
            .buttonStyle(KKSecondaryButtonStyle())
            .lineLimit(1)
        } content: {
            KKModuleDisabledBanner(moduleId: module.id, moduleName: module.name)

            if !permissions.accessibilityGranted {
                KKPlatter(padding: KKSpace.md) {
                    HStack(spacing: KKSpace.md) {
                        Image(systemName: "exclamationmark.shield")
                            .font(.system(size: 15, weight: .medium))
                            .symbolRenderingMode(.hierarchical)
                            .foregroundStyle(KKTheme.statusWarning)
                        Text("移动与缩放其他应用窗口需要 macOS 辅助功能权限。")
                            .font(KKFont.body)
                            .foregroundStyle(KKTheme.textPrimary)
                        Spacer(minLength: KKSpace.sm)
                        Button("前往授权") {
                            permissions.requestAccessibility()
                        }
                        .buttonStyle(KKPrimaryButtonStyle())
                    }
                }
            }

            KKGroupedSection("分屏布局", padding: KKSpace.md) {
                if let status = module.lastActionStatus {
                    Text(status)
                        .font(KKFont.meta)
                        .foregroundStyle(KKTheme.textSecondary)
                        .lineLimit(1)
                } else if let extName = AppFocusTracker.shared.lastExternalApp?.localizedName {
                    Text("当前目标：\(extName)")
                        .font(KKFont.meta)
                        .foregroundStyle(KKTheme.textTertiary)
                        .lineLimit(1)
                } else {
                    Text("切到目标窗口后可按快捷键分屏")
                        .font(KKFont.meta)
                        .foregroundStyle(KKTheme.textTertiary)
                        .lineLimit(1)
                }
            } content: {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 10) {
                    ForEach(WindowSnapAction.allCases) { action in
                        layoutButton(action)
                    }
                }
            }
        }
        .onAppear {
            permissions.refreshAll()
        }
    }

    private func layoutButton(_ action: WindowSnapAction) -> some View {
        let keyText = hotkeyManager.isExplicitlyCleared(actionId: action.hotkeyActionId) ? nil :
            hotkeyManager.binding(forActionId: action.hotkeyActionId).map { HotkeyManager.format(binding: $0) }
                ?? HotkeyManager.format(keyCode: action.defaultKeyCode, modifiers: action.defaultModifiers)

        return Button {
            module.snapTargetWindow(action)
        } label: {
            VStack(spacing: 8) {
                layoutPreview(action)
                    .frame(width: 60, height: 38)
                    .accessibilityHidden(true)
                Text(action.title)
                    .font(KKFont.bodyMedium)
                    .lineLimit(1)
                Group {
                    if let keyText {
                        KKKeycap(keyText)
                    } else {
                        Text("未设置").font(KKFont.meta).foregroundStyle(.secondary)
                    }
                }
                .frame(height: 20)
            }
        }
        .buttonStyle(ToolActionStyle(tint: KKTheme.accent))
        .help("应用布局 · " + action.title)
        .accessibilityLabel(action.title)
        .accessibilityValue(keyText ?? "未设置快捷键")
    }

    @ViewBuilder
    private func layoutPreview(_ action: WindowSnapAction) -> some View {
        if action == .restore || action == .nextScreen {
            Image(systemName: action == .restore ? "arrow.uturn.backward.square" : "display.2")
                .font(.system(size: 27, weight: .medium))
                .foregroundStyle(KKTheme.accent)
        } else {
            let region: (CGFloat, CGFloat, Alignment) = switch action {
            case .leftHalf: (0.5, 1, .leading)
            case .rightHalf: (0.5, 1, .trailing)
            case .topHalf: (1, 0.5, .top)
            case .bottomHalf: (1, 0.5, .bottom)
            case .center75: (0.75, 0.75, .center)
            case .almostMaximize: (0.90, 0.90, .center)
            default: (1, 1, .center)
            }
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(.secondary.opacity(0.55), lineWidth: 1.5)
                .overlay(alignment: region.2) {
                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                        .fill(KKTheme.accent.gradient)
                        .frame(width: 52 * region.0, height: 30 * region.1)
                        .padding(4)
                }
        }
    }
}
