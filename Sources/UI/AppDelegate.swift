import AppKit
import Darwin
import Foundation

@objc private protocol KKStandardEditActions: AnyObject {
    func undo(_ sender: Any?)
    func redo(_ sender: Any?)
}

@MainActor
public final class AppDelegate: NSObject, NSApplicationDelegate {
    private var menuBarController: MenuBarController?
    private var dashboardController: DashboardWindowController?
    private var clipboardPanelController: ClipboardPanelController?

    private var clipboardToggleObserver: NSObjectProtocol?
    private var clipboardHideObserver: NSObjectProtocol?
    private var sigtermSource: DispatchSourceSignal?
    private var sigintSource: DispatchSourceSignal?

    public func applicationDidFinishLaunching(_ notification: Notification) {
        // Default to menu bar accessory app (no Dock clutter while idle)
        NSApp.setActivationPolicy(.accessory)

        // Track last active external app for Clipboard auto-paste, Capture focus restore & WindowSnap test
        AppFocusTracker.shared.startTracking()

        // Install standard native App / Edit / Window menus so ⌘V/⌘C/⌘X/⌘A/⌘Z/⌘W/⌘Q/⌘, work everywhere
        NSApp.mainMenu = buildMainMenu()

        // Install clean POSIX signal handlers so SIGTERM/SIGINT run applicationWillTerminate -> stopAll()
        installSignalHandlers()

        // Initialize HUD toast listener early so module startup notifications work
        _ = HUDToast.shared

        // Register all 13 core utility modules
        let registry = ModuleRegistry.shared
        let usageModule = UsageTrackerModule()
        let wolModule = WakeOnLANModule()
        let caffeinateModule = CaffeinateModule()
        let netPortsModule = NetPortsModule()
        let windowSnapModule = WindowSnapModule()
        let clipboardModule = ClipboardModule()
        let captureModule = CaptureModule()
        let thermalModule = ThermalFanModule()
        let finderModule = FinderActionsModule()
        let standLockModule = StandLockModule()
        let wallpaperModule = WallpaperModule()
        let menuBarHiderModule = MenuBarHiderModule()
        let quickShortcutsModule = QuickShortcutsModule()

        registry.register(usageModule)
        registry.register(wolModule)
        registry.register(caffeinateModule)
        registry.register(netPortsModule)
        registry.register(windowSnapModule)
        registry.register(clipboardModule)
        registry.register(captureModule)
        registry.register(thermalModule)
        registry.register(finderModule)
        registry.register(standLockModule)
        registry.register(wallpaperModule)
        registry.register(menuBarHiderModule)
        registry.register(quickShortcutsModule)

        // Wire floating Clipboard Spotlight panel
        let clipPanel = ClipboardPanelController(module: clipboardModule)
        clipboardPanelController = clipPanel

        clipboardModule.onTogglePanel = { [weak clipPanel] in
            clipPanel?.toggle()
        }
        clipboardModule.onHidePanel = { [weak clipPanel] in
            clipPanel?.hide()
        }

        clipboardToggleObserver = NotificationCenter.default.addObserver(
            forName: .kkClipboardTogglePanel,
            object: nil,
            queue: .main
        ) { [weak clipPanel] _ in
            Task { @MainActor in
                clipPanel?.toggle()
            }
        }
        clipboardHideObserver = NotificationCenter.default.addObserver(
            forName: .kkClipboardHidePanel,
            object: nil,
            queue: .main
        ) { [weak clipPanel] _ in
            Task { @MainActor in
                clipPanel?.hide()
            }
        }

        // Start all enabled modules + global hotkeys + local MCP server
        registry.startAllEnabled()

        // Start automatic update checks if enabled (defaults to ON on first launch)
        AppUpdater.shared.startAutomaticChecksIfEnabled()

        // Create Dashboard controller (lazy: allocates zero windows until opened)
        let dashboard = DashboardWindowController()
        dashboardController = dashboard

        menuBarHiderModule.onOpenSettings = { [weak dashboard] in
            dashboard?.open(section: .menubarHider)
        }

        // Create compact Menu Bar status item & floating panel controller
        let menuBar = MenuBarController(
            onOpenDashboard: { [weak dashboard] section in
                dashboard?.open(section: section)
            },
            onOpenMenuBarSettings: { [weak dashboard] in
                dashboard?.open(section: .settings, settingsTab: .menuBar)
            },
            onToggleClipboardPanel: { [weak clipPanel] in
                clipPanel?.toggle()
            },
            onQuit: {
                NSApp.terminate(nil)
            }
        )
        menuBarController = menuBar

        // Optional CLI launch flags for testing or direct panel/dashboard opening
        let args = CommandLine.arguments
        if args.contains("--open-dashboard") {
            let requestedSection = parseRequestedSection(from: args)
            let requestedSettingsTab = parseRequestedSettingsTab(from: args)
            DispatchQueue.main.async {
                dashboard.open(section: requestedSection, settingsTab: requestedSettingsTab)
            }
        }
        if args.contains("--open-clipboard") {
            DispatchQueue.main.async {
                clipPanel.show()
            }
        }
        if args.contains("--open-menubar") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                menuBar.openPanel()
            }
        }
    }

    public func applicationWillTerminate(_ notification: Notification) {
        if let observer = clipboardToggleObserver {
            NotificationCenter.default.removeObserver(observer)
            clipboardToggleObserver = nil
        }
        if let observer = clipboardHideObserver {
            NotificationCenter.default.removeObserver(observer)
            clipboardHideObserver = nil
        }
        clipboardPanelController?.hide()
        dashboardController?.close()
        ModuleRegistry.shared.stopAll()
    }

    public func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            dashboardController?.open()
        }
        return true
    }

    public func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            handleIncomingURL(url)
        }
    }

    private func handleIncomingURL(_ url: URL) {
        let scheme = url.scheme?.lowercased() ?? ""
        guard scheme == "kktool" || scheme == "kktools" else { return }
        let host = url.host?.lowercased() ?? ""

        if host == "open" || host == "dashboard" {
            let comps = URLComponents(url: url, resolvingAgainstBaseURL: false)
            let tabName = comps?.queryItems?.first(where: { $0.name == "tab" })?.value
            let subtabName = comps?.queryItems?.first(where: { $0.name == "subtab" })?.value
            let section = tabName.flatMap { DashboardSection(rawValue: $0.lowercased()) }
            let settingsTab = parseSettingsTab(subtabName)
            dashboardController?.open(section: section, settingsTab: settingsTab)
            return
        }

        if host == "clipboard" {
            clipboardPanelController?.toggle()
            return
        }

        if host == "menubar" {
            menuBarController?.togglePanel()
            return
        }

        if host == "update" || host == "updates" {
            dashboardController?.open(section: .settings, settingsTab: .general)
            AppUpdater.shared.checkForUpdates(manual: true)
            return
        }

        _ = ModuleRegistry.shared.handleURL(url)
    }

    // MARK: - Standard Native Main Menu & Signal Shutdown

    private func buildMainMenu() -> NSMenu {
        let mainMenu = NSMenu()

        // 1. Application Menu (kkTools)
        let appMenuItem = NSMenuItem(title: "kkTools", action: nil, keyEquivalent: "")
        let appMenu = NSMenu(title: "kkTools")

        let aboutItem = NSMenuItem(
            title: "关于 kkTools",
            action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)),
            keyEquivalent: ""
        )
        appMenu.addItem(aboutItem)

        let checkUpdateItem = NSMenuItem(
            title: "检查更新…",
            action: #selector(handleCheckForUpdatesMenuItem(_:)),
            keyEquivalent: ""
        )
        checkUpdateItem.target = self
        appMenu.addItem(checkUpdateItem)

        let settingsItem = NSMenuItem(
            title: "设置…",
            action: #selector(handleOpenSettingsMenuItem(_:)),
            keyEquivalent: ","
        )
        settingsItem.target = self
        appMenu.addItem(settingsItem)

        appMenu.addItem(.separator())

        let hideItem = NSMenuItem(
            title: "隐藏 kkTools",
            action: #selector(NSApplication.hide(_:)),
            keyEquivalent: "h"
        )
        appMenu.addItem(hideItem)

        let hideOthersItem = NSMenuItem(
            title: "隐藏其他",
            action: #selector(NSApplication.hideOtherApplications(_:)),
            keyEquivalent: "h"
        )
        hideOthersItem.keyEquivalentModifierMask = [.command, .option]
        appMenu.addItem(hideOthersItem)

        let showAllItem = NSMenuItem(
            title: "全部显示",
            action: #selector(NSApplication.unhideAllApplications(_:)),
            keyEquivalent: ""
        )
        appMenu.addItem(showAllItem)

        appMenu.addItem(.separator())

        let quitItem = NSMenuItem(
            title: "退出 kkTools",
            action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q"
        )
        appMenu.addItem(quitItem)

        appMenuItem.submenu = appMenu
        mainMenu.addItem(appMenuItem)

        // 2. Edit Menu (编辑 — enables responder-chain ⌘Z/⇧⌘Z/⌘X/⌘C/⌘V/⌘A in all TextFields & Sheets)
        let editMenuItem = NSMenuItem(title: "编辑", action: nil, keyEquivalent: "")
        let editMenu = NSMenu(title: "编辑")

        let undoItem = NSMenuItem(
            title: "撤销",
            action: #selector(KKStandardEditActions.undo(_:)),
            keyEquivalent: "z"
        )
        editMenu.addItem(undoItem)

        let redoItem = NSMenuItem(
            title: "重做",
            action: #selector(KKStandardEditActions.redo(_:)),
            keyEquivalent: "z"
        )
        redoItem.keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(redoItem)

        editMenu.addItem(.separator())

        editMenu.addItem(NSMenuItem(title: "剪切", action: #selector(NSText.cut(_:)), keyEquivalent: "x"))
        editMenu.addItem(NSMenuItem(title: "复制", action: #selector(NSText.copy(_:)), keyEquivalent: "c"))
        editMenu.addItem(NSMenuItem(title: "粘贴", action: #selector(NSText.paste(_:)), keyEquivalent: "v"))
        editMenu.addItem(NSMenuItem(title: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a"))

        editMenuItem.submenu = editMenu
        mainMenu.addItem(editMenuItem)

        // 3. Window Menu (窗口 — enables ⌘W / ⌘M)
        let windowMenuItem = NSMenuItem(title: "窗口", action: nil, keyEquivalent: "")
        let windowMenu = NSMenu(title: "窗口")

        let openMainItem = NSMenuItem(
            title: "打开主面板",
            action: #selector(handleOpenMainWindowMenuItem(_:)),
            keyEquivalent: "0"
        )
        openMainItem.target = self
        windowMenu.addItem(openMainItem)

        windowMenu.addItem(.separator())

        windowMenu.addItem(NSMenuItem(
            title: "关闭窗口",
            action: #selector(NSWindow.performClose(_:)),
            keyEquivalent: "w"
        ))
        windowMenu.addItem(NSMenuItem(
            title: "最小化",
            action: #selector(NSWindow.performMiniaturize(_:)),
            keyEquivalent: "m"
        ))

        windowMenuItem.submenu = windowMenu
        mainMenu.addItem(windowMenuItem)
        NSApp.windowsMenu = windowMenu

        return mainMenu
    }

    @objc private func handleOpenSettingsMenuItem(_ sender: Any?) {
        dashboardController?.open(section: .settings)
    }

    @objc private func handleCheckForUpdatesMenuItem(_ sender: Any?) {
        dashboardController?.open(section: .settings, settingsTab: .general)
        AppUpdater.shared.checkForUpdates(manual: true)
    }

    @objc private func handleOpenMainWindowMenuItem(_ sender: Any?) {
        dashboardController?.open()
    }

    private func installSignalHandlers() {
        Darwin.signal(SIGTERM, SIG_IGN)
        Darwin.signal(SIGINT, SIG_IGN)

        let termSource = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        termSource.setEventHandler {
            NSApp.terminate(nil)
        }
        termSource.resume()
        sigtermSource = termSource

        let intSource = DispatchSource.makeSignalSource(signal: SIGINT, queue: .main)
        intSource.setEventHandler {
            NSApp.terminate(nil)
        }
        intSource.resume()
        sigintSource = intSource
    }

    private func parseRequestedSection(from args: [String]) -> DashboardSection? {
        guard let idx = args.firstIndex(of: "--tab"), args.indices.contains(idx + 1) else {
            return nil
        }
        return DashboardSection(rawValue: args[idx + 1].lowercased())
    }

    private func parseRequestedSettingsTab(from args: [String]) -> SettingsView.Tab? {
        guard let idx = args.firstIndex(of: "--subtab"), args.indices.contains(idx + 1) else {
            return nil
        }
        return parseSettingsTab(args[idx + 1])
    }

    private func parseSettingsTab(_ raw: String?) -> SettingsView.Tab? {
        guard let key = raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !key.isEmpty else {
            return nil
        }
        switch key {
        case "menubar": return .menuBar
        case "hotkeys": return .hotkeys
        case "mcp": return .mcp
        case "permissions": return .permissions
        case "general": return .general
        default: return nil
        }
    }
}
