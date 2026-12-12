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
        case .usage: return "clock.badge.checkmark"
        case .clipboard: return "doc.on.clipboard"
        case .capture: return "viewfinder"
        case .finder: return "folder.badge.plus"
        case .standlock: return "figure.stand"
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

// MARK: - Lazy Dashboard Window Controller (Destroyed on Close -> 0% Idle GPU)

@MainActor
public final class DashboardWindowController: NSObject, NSWindowDelegate {
    private static let defaultWindowSize = NSSize(width: 1020, height: 680)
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
            contentRect: NSRect(x: 0, y: 0, width: 1020, height: 680),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        newWindow.title = "kkTools"
        newWindow.titleVisibility = .hidden
        newWindow.titlebarAppearsTransparent = true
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
        // Re-assert minimum size after NavigationSplitView's first SwiftUI layout pass
        DispatchQueue.main.async { [weak newWindow] in
            guard let newWindow else { return }
            newWindow.contentMinSize = Self.minWindowSize
            newWindow.minSize = Self.minWindowSize
        }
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
    @Published var selectedSection: DashboardSection = .usage
    @Published var settingsTab: SettingsView.Tab = .general
    @Published var quickShortcutsTab: QuickShortcutsView.ModeTab = .globalHotkeys
}

// MARK: - Dashboard Root Split View

private struct DashboardRootView: View {
    @ObservedObject var navState: DashboardNavigationState
    @ObservedObject private var registry = ModuleRegistry.shared
    let onHideForScreenCapture: (@escaping () -> Void) -> Void

    var body: some View {
        NavigationSplitView {
            List(selection: Binding<DashboardSection?>(
                get: { navState.selectedSection },
                set: { if let v = $0 { navState.selectedSection = v } }
            )) {
                Section("总览与统计") {
                    sidebarRow(.usage)
                }

                Section("效率工具") {
                    sidebarRow(.clipboard)
                    sidebarRow(.capture)
                    sidebarRow(.finder)
                    sidebarRow(.standlock)
                    sidebarRow(.wallpaper)
                    sidebarRow(.quickShortcuts)
                    sidebarRow(.menubarHider)
                }

                Section("系统与网络") {
                    sidebarRow(.wol)
                    sidebarRow(.netports)
                    if ThermalFanModule.deviceSupportsFanControl {
                        sidebarRow(.thermal)
                    }
                    sidebarRow(.windowsnap)
                }

                Section("系统配置") {
                    sidebarRow(.aiMCP)
                    sidebarRow(.settings)
                }
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 185, ideal: 204, max: 230)
        } detail: {
            detailContent(for: navState.selectedSection)
                .background(KKTheme.windowBackground)
        }
        .navigationSplitViewStyle(.balanced)
        .frame(minWidth: 940, minHeight: 640)
    }

    private func sidebarRow(_ section: DashboardSection) -> some View {
        let isModuleOff: Bool = {
            guard section != .settings && section != .aiMCP && section != .menubarHider else {
                return false
            }
            return !registry.isModuleEnabled(section.rawValue)
        }()

        return HStack(spacing: KKSpace.xs) {
            Label {
                Text(section.title)
                    .font(KKFont.body)
                    .foregroundStyle(isModuleOff ? KKTheme.textSecondary : KKTheme.textPrimary)
                    .lineLimit(1)
            } icon: {
                Image(systemName: section.icon)
                    .font(.system(size: 13, weight: .regular))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(isModuleOff ? KKTheme.textTertiary : KKTheme.textSecondary)
            }
            if isModuleOff {
                Spacer(minLength: 2)
                Text("停用")
                    .font(KKFont.metaMedium)
                    .foregroundStyle(KKTheme.textTertiary)
            }
        }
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
                ForEach(Array(WindowSnapAction.allCases.enumerated()), id: \.element.id) { idx, action in
                    let isCleared = hotkeyManager.isExplicitlyCleared(actionId: action.hotkeyActionId)
                    let keyText: String? = isCleared
                        ? nil
                        : (hotkeyManager.binding(forActionId: action.hotkeyActionId)
                            .map { HotkeyManager.format(binding: $0) }
                            ?? HotkeyManager.format(
                                keyCode: action.defaultKeyCode,
                                modifiers: action.defaultModifiers
                            ))

                    HStack(spacing: KKSpace.md) {
                        Image(systemName: symbolName(for: action))
                            .font(.system(size: 14, weight: .medium))
                            .symbolRenderingMode(.hierarchical)
                            .foregroundStyle(KKTheme.textSecondary)
                            .frame(width: 20)

                        Text(action.title)
                            .font(KKFont.body)
                            .foregroundStyle(KKTheme.textPrimary)
                            .lineLimit(1)

                        Spacer(minLength: KKSpace.sm)

                        if let keyText {
                            KKKeycap(keyText)
                        } else {
                            KKStateBadge("未设置", tone: .neutral)
                        }

                        Button("应用布局") {
                            module.snapTargetWindow(action)
                        }
                        .buttonStyle(KKSecondaryButtonStyle())
                    }
                    .padding(.vertical, 7)

                    if idx < WindowSnapAction.allCases.count - 1 {
                        KKHairlineDivider(leadingInset: 32)
                    }
                }
            }
        }
        .onAppear {
            permissions.refreshAll()
        }
    }

    private func symbolName(for action: WindowSnapAction) -> String {
        switch action {
        case .leftHalf: return "rectangle.lefthalf.inset.filled"
        case .rightHalf: return "rectangle.righthalf.inset.filled"
        case .topHalf: return "rectangle.tophalf.inset.filled"
        case .bottomHalf: return "rectangle.bottomhalf.inset.filled"
        case .center75: return "rectangle.center.inset.filled"
        case .almostMaximize: return "rectangle.inset.filled"
        case .maximize: return "arrow.up.left.and.arrow.down.right.rectangle"
        case .restore: return "arrow.uturn.backward.square"
        case .nextScreen: return "display.2"
        }
    }
}
