import Cocoa
import FinderSync

public enum FinderMenuContext: Equatable {
    case containerEmpty
    case selectedFiles
    case selectedFolders
    case sidebar
}

@objc(FinderSync)
public final class FinderSync: FIFinderSync {
    private static let hostBundleIdentifier = "com.kang.kktool"
    private static let extensionBundleIdentifier = "com.kang.kktool.findersync"
    private static let finderActionNotification = Notification.Name("com.kang.kktool.finderAction")
    private static let finderPrefsChangedNotification = Notification.Name("com.kang.kktool.finderPrefsChanged")

    public static let builtInTemplates: [(title: String, template: String, symbol: String)] = [
        ("Word 文档 (.docx)", "Document.docx", "doc.richtext"),
        ("Excel 表格 (.xlsx)", "Spreadsheet.xlsx", "tablecells"),
        ("PowerPoint 演示 (.pptx)", "Presentation.pptx", "rectangle.on.rectangle"),
        ("文本文档 (.txt)", "Text.txt", "doc.text"),
        ("Markdown (.md)", "Note.md", "doc.plaintext")
    ]

    private static let editorDescriptors: [(bundleID: String, appPath: String, name: String)] = [
        ("com.google.antigravity", "/Applications/Antigravity.app", "Antigravity"),
        ("com.todesktop.230313mzl4w4u92", "/Applications/Cursor.app", "Cursor"),
        ("com.microsoft.VSCode", "/Applications/Visual Studio Code.app", "Visual Studio Code"),
        ("com.exafunction.windsurf", "/Applications/Windsurf.app", "Windsurf"),
        ("ai.opencode.desktop", "/Applications/OpenCode.app", "OpenCode"),
        ("dev.zed.Zed", "/Applications/Zed.app", "Zed"),
        ("com.sublimetext.4", "/Applications/Sublime Text.app", "Sublime Text"),
        ("com.jetbrains.intellij", "/Applications/IntelliJ IDEA.app", "IntelliJ IDEA"),
        ("com.jetbrains.pycharm", "/Applications/PyCharm.app", "PyCharm"),
        ("com.jetbrains.WebStorm", "/Applications/WebStorm.app", "WebStorm"),
        ("com.apple.dt.Xcode", "/Applications/Xcode.app", "Xcode")
    ]

    private static let knownPackageExtensions: Set<String> = [
        "app", "appex", "bundle", "framework", "plugin",
        "xcodeproj", "xcworkspace", "playground", "rtfd",
        "kext", "saver", "prefpane", "qlgenerator", "mdimporter",
        "photoslibrary", "fcpbundle", "logicx", "band"
    ]

    /// Snapshot captured when Finder requests the contextual menu, because
    /// `targetedURL()` / `selectedItemURLs()` can become nil by the time the
    /// menu item's `@objc` action fires (especially on Desktop).
    private var lastTargetedURL: URL?
    private var lastSelectedURLs: [URL] = []
    private var lastMenuKind: FIMenuKind?

    /// Deterministic integer tag -> template identifier map populated in `menu(for:)`.
    /// macOS `FinderSync.framework` (`MenuItemFromDict`) strips `representedObject` to `nil`
    /// across XPC, whereas `NSMenuItem.tag` is preserved via `setTag:`.
    private var templateByTag: [Int: String] = [:]

    /// Deterministic integer tag -> editor bundle identifier map for `用编辑器打开 ▸`.
    private var editorBundleByTag: [Int: String] = [:]

    /// Short-TTL cache for installed editors so right-clicking in Finder avoids 11 LaunchServices lookups per click.
    private var cachedInstalledEditors: [(bundleID: String, name: String, appURL: URL)]?
    private var cachedInstalledEditorsTimestamp: TimeInterval = 0
    private static let installedEditorsCacheTTL: TimeInterval = 60.0

    /// True when the contextual menu was invoked inside another app's Open/Save dialog,
    /// where the dialog's appearance can differ from the system appearance.
    private var inOpenOrSaveDialog: Bool = false

    // MARK: - Optional Unit-Testing Seams

    /// Optional override for `~/.kktool/finder_config.json` path in unit tests.
    public var configURLOverride: URL?
    /// Optional override for `~/.kktool/finder_menu_prefs.json` path in unit tests.
    public var menuPrefsURLOverride: URL?
    /// Optional override for targeted directory URL in unit tests.
    public var targetedURLOverride: URL?
    /// Optional override for selected item URLs in unit tests (takes precedence over live Finder selection).
    public var selectedURLsOverride: [URL]?
    /// Optional intercept sink for unit tests; when non-nil, captures dispatched actions without XPC/URL side effects.
    public var actionSink: ((_ action: String, _ params: [String: String]) -> Void)?
    /// Optional override for host-running detection in unit tests.
    public var isHostRunningOverride: (() -> Bool)?
    /// Optional intercept for `DistributedNotificationCenter` posting in unit tests.
    public var distributedPostOverride: ((_ jsonPayload: String) -> Void)?
    /// Optional intercept for `kktool://` fallback URL opening in unit tests.
    public var urlOpenOverride: ((_ url: URL) -> Void)?
    /// Most recent action payload dispatched by `FinderSync`.
    public private(set) var lastDispatchedPayload: [String: String]?

    public override init() {
        super.init()
        refreshMonitoredDirectories()

        let wsCenter = NSWorkspace.shared.notificationCenter
        wsCenter.addObserver(
            self,
            selector: #selector(handleWorkspaceOrPrefsChange(_:)),
            name: NSWorkspace.didMountNotification,
            object: nil
        )
        wsCenter.addObserver(
            self,
            selector: #selector(handleWorkspaceOrPrefsChange(_:)),
            name: NSWorkspace.didUnmountNotification,
            object: nil
        )
        DistributedNotificationCenter.default().addObserver(
            self,
            selector: #selector(handleWorkspaceOrPrefsChange(_:)),
            name: Self.finderPrefsChangedNotification,
            object: nil,
            suspensionBehavior: .deliverImmediately
        )
    }

    deinit {
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        DistributedNotificationCenter.default().removeObserver(self)
    }

    @objc private func handleWorkspaceOrPrefsChange(_ notification: Notification?) {
        cachedInstalledEditors = nil
        refreshMonitoredDirectories()
    }

    private func refreshMonitoredDirectories() {
        let prefs = loadMenuPrefs()
        FIFinderSyncController.default().directoryURLs = Self.monitoredDirectoryURLs(
            includeExternalVolumes: prefs.showOnExternalVolumes
        )
    }

    /// Monitors `/` (the entire startup disk — automatically covering `~`, `~/Desktop`,
    /// `~/Documents`, `~/Downloads`, and iCloud Drive) plus mounted external volumes.
    /// Avoids inserting `"/Volumes"` or nested user folders so Finder never clutters its sidebar.
    public static func monitoredDirectoryURLs(includeExternalVolumes: Bool = true) -> Set<URL> {
        var urls: Set<URL> = [
            URL(fileURLWithPath: "/", isDirectory: true)
        ]

        if includeExternalVolumes,
           let volumeURLs = FileManager.default.mountedVolumeURLs(
               includingResourceValuesForKeys: nil,
               options: [.skipHiddenVolumes]
           ) {
            for vol in volumeURLs {
                urls.insert(vol)
            }
        }

        return urls
    }

    /// Classifies the Finder contextual menu invocation into empty-space container, selected files/mixed,
    /// selected plain folders, or sidebar item.
    public func classifyMenuContext(for menuKind: FIMenuKind, selectedURLs: [URL]) -> FinderMenuContext {
        switch menuKind {
        case .contextualMenuForContainer, .toolbarItemMenu:
            return .containerEmpty
        case .contextualMenuForSidebar:
            return .sidebar
        case .contextualMenuForItems:
            let allPlainFolders = !selectedURLs.isEmpty && selectedURLs.allSatisfy { isDirectoryURL($0) }
            return allPlainFolders ? .selectedFolders : .selectedFiles
        @unknown default:
            return .containerEmpty
        }
    }

    public override func menu(for menuKind: FIMenuKind) -> NSMenu {
        let controller = FIFinderSyncController.default()
        lastMenuKind = menuKind
        lastTargetedURL = targetedURLOverride ?? controller.targetedURL()
        let selectedURLs: [URL]
        if let override = selectedURLsOverride {
            selectedURLs = override
        } else if targetedURLOverride != nil {
            selectedURLs = []
        } else {
            selectedURLs = controller.selectedItemURLs() ?? []
        }
        lastSelectedURLs = selectedURLs
        templateByTag.removeAll()
        editorBundleByTag.removeAll()
        inOpenOrSaveDialog = (targetedURLOverride == nil && selectedURLsOverride == nil) && Self.detectOpenOrSaveDialog()

        let menu = NSMenu(title: "kkTools")
        let config = loadFinderConfig()
        guard config.enabled else {
            return menu
        }
        let prefs = loadMenuPrefs()

        switch menuKind {
        case .contextualMenuForContainer, .toolbarItemMenu, .contextualMenuForItems, .contextualMenuForSidebar:
            let context = classifyMenuContext(for: menuKind, selectedURLs: selectedURLs)

            // 1. Primary Submenu: `kkTool 新建文件 ▸` — ONLY on empty space (container / toolbar)
            if context == .containerEmpty {
                menu.addItem(buildNewFileSubmenuItem(config: config))
            }

            // 2. Context-Aware Quick Actions (Top-level or inside `kkTool 快捷动作 ▸` submenu)
            let quickItems = buildQuickActionItems(
                prefs: prefs,
                context: context,
                selectedCount: selectedURLs.count
            )
            if !quickItems.isEmpty {
                if prefs.quickActionsInSubmenu {
                    let actionsRoot = NSMenuItem(title: "kkTools 快捷动作", action: nil, keyEquivalent: "")
                    actionsRoot.image = symbolImage("bolt.fill", tint: Self.kkBrandBlue)
                    let actionsSub = NSMenu(title: "kkTools 快捷动作")
                    for item in quickItems {
                        actionsSub.addItem(item)
                    }
                    actionsRoot.submenu = actionsSub
                    menu.addItem(actionsRoot)
                } else {
                    for item in quickItems {
                        menu.addItem(item)
                    }
                }
            }

        @unknown default:
            break
        }

        return menu
    }

    private func buildNewFileSubmenuItem(config: LoadedFinderConfig) -> NSMenuItem {
        let newFileItem = NSMenuItem(title: "kkTools 新建文件", action: nil, keyEquivalent: "")
        newFileItem.image = symbolImage("doc.badge.plus", tint: Self.kkBrandBlue)
        let subMenu = NSMenu(title: "kkTools 新建文件")

        var nextTag = 1
        func makeTemplateMenuItem(title: String, template: String, symbol: String, tint: NSColor?) -> NSMenuItem {
            let tag = nextTag
            nextTag += 1
            templateByTag[tag] = template
            let item = NSMenuItem(title: title, action: #selector(handleNewFile(_:)), keyEquivalent: "")
            item.target = self
            item.tag = tag
            item.representedObject = template
            item.image = symbolImage(symbol, tint: tint)
            return item
        }

        for tpl in config.builtIns {
            let ext = URL(fileURLWithPath: tpl.template).pathExtension.lowercased()
            subMenu.addItem(makeTemplateMenuItem(
                title: tpl.title,
                template: tpl.template,
                symbol: tpl.symbol,
                tint: Self.tintForExtension(ext)
            ))
        }

        if !config.extras.isEmpty {
            if !subMenu.items.isEmpty {
                subMenu.addItem(.separator())
            }
            for name in config.extras {
                let ext = URL(fileURLWithPath: name).pathExtension.lowercased()
                subMenu.addItem(makeTemplateMenuItem(
                    title: name,
                    template: name,
                    symbol: symbolForExtension(ext),
                    tint: Self.tintForExtension(ext)
                ))
            }
        }

        if !subMenu.items.isEmpty {
            subMenu.addItem(.separator())
        }
        subMenu.addItem(makeTemplateMenuItem(
            title: "新建文件夹",
            template: "folder",
            symbol: "folder.badge.plus",
            tint: Self.folderSkyBlue
        ))

        subMenu.addItem(.separator())
        let manageItem = NSMenuItem(
            title: "管理新建模板…",
            action: #selector(handleManageTemplates(_:)),
            keyEquivalent: ""
        )
        manageItem.target = self
        manageItem.image = symbolImage("gearshape")
        subMenu.addItem(manageItem)

        newFileItem.submenu = subMenu
        return newFileItem
    }

    private func buildQuickActionItems(
        prefs: LoadedMenuPrefs,
        context: FinderMenuContext,
        selectedCount: Int
    ) -> [NSMenuItem] {
        var items: [NSMenuItem] = []

        let allowTerminal: Bool
        let allowEditor: Bool
        let allowCopyPath: Bool
        let copyPathTitle: String
        let allowCopyName: Bool
        let copyNameTitle: String
        let allowToggleHidden: Bool

        switch context {
        case .containerEmpty:
            allowTerminal = true
            allowEditor = false
            allowCopyPath = true
            copyPathTitle = "复制当前路径"
            allowCopyName = false
            copyNameTitle = "复制文件名"
            allowToggleHidden = true
        case .selectedFiles:
            allowTerminal = false
            allowEditor = true
            allowCopyPath = true
            copyPathTitle = "复制完整路径"
            allowCopyName = true
            copyNameTitle = "复制文件名"
            allowToggleHidden = false
        case .selectedFolders:
            allowTerminal = true
            allowEditor = true
            allowCopyPath = true
            copyPathTitle = "复制完整路径"
            allowCopyName = true
            copyNameTitle = selectedCount > 1 ? "复制文件名" : "复制文件夹名"
            allowToggleHidden = false
        case .sidebar:
            allowTerminal = true
            allowEditor = true
            allowCopyPath = true
            copyPathTitle = "复制完整路径"
            allowCopyName = false
            copyNameTitle = "复制文件名"
            allowToggleHidden = false
        }

        if allowTerminal && prefs.showOpenTerminal {
            let terminalItem = NSMenuItem(title: "在此处打开终端", action: #selector(handleOpenTerminal(_:)), keyEquivalent: "")
            terminalItem.target = self
            terminalItem.image = symbolImage("terminal")
            items.append(terminalItem)
        }

        if allowEditor && prefs.showOpenEditor {
            let installed = installedEditors()
            if installed.count > 1 {
                let editorRoot = NSMenuItem(title: "用编辑器打开", action: nil, keyEquivalent: "")
                editorRoot.image = symbolImage("chevron.left.forwardslash.chevron.right")
                let editorSub = NSMenu(title: "用编辑器打开")
                var editorTag = 100
                for ed in installed {
                    editorTag += 1
                    editorBundleByTag[editorTag] = ed.bundleID
                    let item = NSMenuItem(title: ed.name, action: #selector(handleOpenEditorWithBundle(_:)), keyEquivalent: "")
                    item.target = self
                    item.tag = editorTag
                    item.representedObject = ed.bundleID
                    if !inOpenOrSaveDialog {
                        item.image = Self.flatten(
                            NSWorkspace.shared.icon(forFile: ed.appURL.path),
                            size: NSSize(width: 16, height: 16)
                        )
                    }
                    editorSub.addItem(item)
                }
                editorRoot.submenu = editorSub
                items.append(editorRoot)
            } else {
                let title = installed.first.map { "用 \($0.name) 打开" } ?? "用编辑器打开"
                let editorItem = NSMenuItem(title: title, action: #selector(handleOpenEditor(_:)), keyEquivalent: "")
                editorItem.target = self
                if let appURL = installed.first?.appURL, !inOpenOrSaveDialog {
                    editorItem.image = Self.flatten(
                        NSWorkspace.shared.icon(forFile: appURL.path),
                        size: NSSize(width: 16, height: 16)
                    )
                } else {
                    editorItem.image = symbolImage("chevron.left.forwardslash.chevron.right")
                }
                items.append(editorItem)
            }
        }

        if allowCopyPath && prefs.showCopyPath {
            let copyPathItem = NSMenuItem(title: copyPathTitle, action: #selector(handleCopyPath(_:)), keyEquivalent: "")
            copyPathItem.target = self
            copyPathItem.image = symbolImage("doc.on.clipboard")
            items.append(copyPathItem)
        }

        if allowCopyName && prefs.showCopyName {
            let copyNameItem = NSMenuItem(title: copyNameTitle, action: #selector(handleCopyName(_:)), keyEquivalent: "")
            copyNameItem.target = self
            copyNameItem.image = symbolImage("textformat.abc")
            items.append(copyNameItem)
        }

        if allowToggleHidden && prefs.showToggleHidden {
            let toggleHiddenItem = NSMenuItem(title: "切换显示隐藏文件", action: #selector(handleToggleHiddenFiles(_:)), keyEquivalent: "")
            toggleHiddenItem.target = self
            toggleHiddenItem.image = symbolImage("eye")
            items.append(toggleHiddenItem)
        }

        return items
    }

    private func installedEditors() -> [(bundleID: String, name: String, appURL: URL)] {
        let now = ProcessInfo.processInfo.systemUptime
        if let cached = cachedInstalledEditors,
           (now - cachedInstalledEditorsTimestamp) < Self.installedEditorsCacheTTL {
            return cached
        }
        var result: [(bundleID: String, name: String, appURL: URL)] = []
        for desc in Self.editorDescriptors {
            if let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: desc.bundleID) {
                result.append((desc.bundleID, desc.name, appURL))
            } else if FileManager.default.fileExists(atPath: desc.appPath) {
                result.append((desc.bundleID, desc.name, URL(fileURLWithPath: desc.appPath)))
            }
        }
        cachedInstalledEditors = result
        cachedInstalledEditorsTimestamp = now
        return result
    }

    // MARK: - Actions

    /// Resolves template identifier via XPC-preserved `sender.tag`, keeping `representedObject` only as a unit-test fallback.
    public func resolveTemplate(for sender: NSMenuItem) -> String? {
        templateByTag[sender.tag] ?? (sender.representedObject as? String)
    }

    @objc public func handleNewFile(_ sender: NSMenuItem) {
        guard let template = resolveTemplate(for: sender) else { return }
        guard let dirURL = resolveContainerDirectory() else { return }
        var params: [String: String] = [
            "template": template,
            "dir": dirURL.path
        ]
        // Pass localized Chinese default stem (`未命名`) in real Finder right-click when enabled,
        // while keeping unit-test `actionSink` / programmatic calls clean.
        if actionSink == nil && template.lowercased() != "folder" {
            let prefs = loadMenuPrefs()
            if prefs.useLocalizedDefaultFilename {
                params["filename"] = "未命名"
            }
        }
        dispatchAction("newfile", params: params)
    }

    @objc public func handleOpenTerminal(_ sender: NSMenuItem) {
        guard let dirURL = resolveDirectoryForTerminal() else { return }
        dispatchAction("terminal", params: [
            "dir": dirURL.path
        ])
    }

    @objc public func handleOpenEditor(_ sender: NSMenuItem) {
        let targets = resolveTargetsForEditor()
        guard !targets.isEmpty else { return }
        for targetURL in targets {
            dispatchAction("editor", params: [
                "dir": targetURL.path
            ])
        }
    }

    @objc public func handleOpenEditorWithBundle(_ sender: NSMenuItem) {
        let targets = resolveTargetsForEditor()
        guard !targets.isEmpty else { return }
        let bundleID = editorBundleByTag[sender.tag] ?? (sender.representedObject as? String)
        for targetURL in targets {
            var params: [String: String] = ["dir": targetURL.path]
            if let bundleID {
                params["app"] = bundleID
            }
            dispatchAction("editor", params: params)
        }
    }

    @objc public func handleCopyPath(_ sender: NSMenuItem) {
        let paths = resolvePathsToCopy()
        guard !paths.isEmpty else { return }
        let joined = paths.joined(separator: "\n")
        // Instant zero-latency clipboard write directly inside FinderSync (works even if host app is closed)
        if actionSink == nil {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(joined, forType: .string)
            if isHostApplicationRunning() {
                dispatchAction("copypath", params: ["path": joined])
            }
            return
        }
        dispatchAction("copypath", params: ["path": joined])
    }

    @objc public func handleCopyName(_ sender: NSMenuItem) {
        let urls = resolveURLsForCopy()
        guard !urls.isEmpty else { return }
        let names = urls.map { url -> String in
            if url.path == "/" {
                return (try? url.resourceValues(forKeys: [.volumeNameKey]).volumeName) ?? "/"
            }
            return url.lastPathComponent
        }
        let joined = names.joined(separator: "\n")
        if actionSink == nil {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(joined, forType: .string)
            if isHostApplicationRunning() {
                dispatchAction("copyname", params: ["name": joined])
            }
            return
        }
        dispatchAction("copyname", params: ["name": joined])
    }

    @objc public func handleToggleHiddenFiles(_ sender: NSMenuItem) {
        dispatchAction("togglehidden", params: [:])
    }

    @objc public func handleManageTemplates(_ sender: NSMenuItem) {
        dispatchAction("manage", params: [:])
    }

    // MARK: - Sandbox-Safe Dual-Channel IPC

    private func isHostApplicationRunning() -> Bool {
        if let override = isHostRunningOverride {
            return override()
        }
        let runningMatches = NSRunningApplication.runningApplications(
            withBundleIdentifier: Self.hostBundleIdentifier
        )
        return runningMatches.contains(where: { !$0.isTerminated })
    }

    /// Dispatches actions to the host `kkTool.app`:
    /// 1. Posts a sandbox-safe `DistributedNotificationCenter` notification with JSON in `object`
    ///    (and `userInfo: nil`, because macOS App Sandbox drops `userInfo` dictionaries on `distnoted`).
    ///    This works instantaneously without stealing Finder focus or switching Spaces.
    /// 2. ONLY when the host app (`com.kang.kktool`) is NOT running, opens `kktool://finder?...`
    ///    as a cold-launch fallback (with `activates = false`) carrying the same request `id`.
    private func dispatchAction(_ action: String, params: [String: String]) {
        let requestID = UUID().uuidString
        var payload = params
        payload["action"] = action
        payload["id"] = requestID
        lastDispatchedPayload = payload

        if let sink = actionSink {
            sink(action, payload)
            return
        }

        // Channel 1: Instantaneous sandbox-safe DistributedNotificationCenter (JSON in `object`, nil `userInfo`)
        if let jsonData = try? JSONSerialization.data(withJSONObject: payload, options: []),
           let jsonString = String(data: jsonData, encoding: .utf8) {
            if let postOverride = distributedPostOverride {
                postOverride(jsonString)
            } else {
                DistributedNotificationCenter.default().postNotificationName(
                    Self.finderActionNotification,
                    object: jsonString,
                    userInfo: nil,
                    deliverImmediately: true
                )
            }
        }

        // Channel 2: Custom URL scheme launch fallback ONLY when `kkTool` is NOT running
        let allowURLFallback = (isHostRunningOverride != nil)
            || (Bundle.main.bundleIdentifier == Self.extensionBundleIdentifier)
        if allowURLFallback && !isHostApplicationRunning() {
            openViaURLScheme(payload)
        }
    }

    private func openViaURLScheme(_ payload: [String: String]) {
        var components = URLComponents()
        components.scheme = "kktool"
        components.host = "finder"
        components.queryItems = payload
            .sorted { $0.key < $1.key }
            .map { URLQueryItem(name: $0.key, value: $0.value) }
        guard let url = components.url else { return }
        if let openOverride = urlOpenOverride {
            openOverride(url)
            return
        }
        let cfg = NSWorkspace.OpenConfiguration()
        cfg.activates = false
        NSWorkspace.shared.open(url, configuration: cfg, completionHandler: nil)
    }

    // MARK: - Target Directory Resolution

    private var isContainerMenuContext: Bool {
        lastMenuKind == .contextualMenuForContainer || lastMenuKind == .toolbarItemMenu
    }

    private func effectiveTargetedURL() -> URL? {
        targetedURLOverride ?? FIFinderSyncController.default().targetedURL() ?? lastTargetedURL
    }

    private func effectiveSelectedURLs() -> [URL] {
        if let override = selectedURLsOverride {
            return override
        }
        if targetedURLOverride != nil {
            return []
        }
        if let live = FIFinderSyncController.default().selectedItemURLs(), !live.isEmpty {
            return live
        }
        return lastSelectedURLs
    }

    /// Returns `true` ONLY for plain directories (never `.app`, `.xcodeproj`, `.bundle`, `.rtfd`, or other file packages).
    public func isDirectoryURL(_ url: URL) -> Bool {
        Self.isPlainDirectoryURL(url)
    }

    public static func isPlainDirectoryURL(_ url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        if !ext.isEmpty && knownPackageExtensions.contains(ext) {
            return false
        }

        if NSWorkspace.shared.isFilePackage(atPath: url.path) {
            return false
        }

        if let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey]),
           let isDir = values.isDirectory {
            return isDir && (values.isPackage != true)
        }

        var isDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) {
            return isDir.boolValue && !NSWorkspace.shared.isFilePackage(atPath: url.path)
        }

        return url.hasDirectoryPath
    }

    private func resolveContainerDirectory() -> URL? {
        if let target = effectiveTargetedURL() {
            return isDirectoryURL(target) ? target : target.deletingLastPathComponent()
        }
        if let first = effectiveSelectedURLs().first {
            return isDirectoryURL(first) ? first : first.deletingLastPathComponent()
        }
        // Desktop background fallback when Finder leaves targetedURL nil
        if let realHome = Self.realUserHomeDirectory() {
            return realHome.appendingPathComponent("Desktop", isDirectory: true)
        }
        return nil
    }

    private func resolveDirectoryForTerminal() -> URL? {
        if !isContainerMenuContext {
            let selected = effectiveSelectedURLs()
            if let first = selected.first, isDirectoryURL(first) {
                return first
            }
        }
        return resolveContainerDirectory()
    }

    private func resolveTargetsForEditor() -> [URL] {
        if !isContainerMenuContext {
            let selected = effectiveSelectedURLs()
            if !selected.isEmpty {
                return selected
            }
        }
        if let container = resolveContainerDirectory() {
            return [container]
        }
        return []
    }

    private func resolveURLsForCopy() -> [URL] {
        if !isContainerMenuContext {
            let selected = effectiveSelectedURLs()
            if !selected.isEmpty {
                return selected
            }
        }
        if let target = effectiveTargetedURL() {
            return [target]
        }
        if let fallback = resolveContainerDirectory() {
            return [fallback]
        }
        return []
    }

    private func resolvePathsToCopy() -> [String] {
        resolveURLsForCopy().map(\.path)
    }

    // MARK: - Authoritative `finder_config.json` & `finder_menu_prefs.json` Readers

    private struct LoadedFinderConfig {
        let enabled: Bool
        let builtIns: [(title: String, template: String, symbol: String)]
        let extras: [String]
    }

    private struct LoadedMenuPrefs {
        var quickActionsInSubmenu: Bool = false
        var showOpenTerminal: Bool = true
        var showOpenEditor: Bool = true
        var showCopyPath: Bool = true
        var showCopyName: Bool = true
        var showToggleHidden: Bool = true
        var showOnExternalVolumes: Bool = true
        var useLocalizedDefaultFilename: Bool = true
    }

    private func loadMenuPrefs() -> LoadedMenuPrefs {
        var prefs = LoadedMenuPrefs()
        let resolvedURL: URL? = menuPrefsURLOverride ?? Self.realUserHomeDirectory()?.appendingPathComponent(".kktool/finder_menu_prefs.json")
        guard let url = resolvedURL,
              let data = try? Data(contentsOf: url),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return prefs
        }
        if let v = json["quickActionsInSubmenu"] as? Bool { prefs.quickActionsInSubmenu = v }
        if let v = json["showOpenTerminal"] as? Bool { prefs.showOpenTerminal = v }
        if let v = json["showOpenEditor"] as? Bool { prefs.showOpenEditor = v }
        if let v = json["showCopyPath"] as? Bool { prefs.showCopyPath = v }
        if let v = json["showCopyName"] as? Bool { prefs.showCopyName = v }
        if let v = json["showToggleHidden"] as? Bool { prefs.showToggleHidden = v }
        if let v = json["showOnExternalVolumes"] as? Bool { prefs.showOnExternalVolumes = v }
        if let v = json["useLocalizedDefaultFilename"] as? Bool { prefs.useLocalizedDefaultFilename = v }
        return prefs
    }

    private func loadFinderConfig() -> LoadedFinderConfig {
        let builtInSet = Set(Self.builtInTemplates.map(\.template))

        let resolvedConfigURL: URL? = configURLOverride ?? Self.realUserHomeDirectory()?.appendingPathComponent(".kktool/finder_config.json")

        // 1. Authoritative `~/.kktool/finder_config.json` written by host `kkTool`
        if let configURL = resolvedConfigURL,
           let data = try? Data(contentsOf: configURL),
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let enabled = json["enabled"] as? Bool, !enabled {
                return LoadedFinderConfig(enabled: false, builtIns: [], extras: [])
            }
            if let rawList = (json["templateNames"] as? [String]) ?? (json["templates"] as? [String]) {
                let cleanList = rawList.filter { !$0.hasPrefix(".") && !$0.isEmpty }
                let cleanSet = Set(cleanList)
                let presentBuiltIns = Self.builtInTemplates.filter { cleanSet.contains($0.template) }
                let extras = cleanList.filter { !builtInSet.contains($0) }.sorted()
                // If `templateNames` only listed custom extras without built-in filenames, keep built-ins unless explicitly empty
                let effectiveBuiltIns: [(title: String, template: String, symbol: String)]
                if !presentBuiltIns.isEmpty || cleanList.isEmpty {
                    effectiveBuiltIns = presentBuiltIns
                } else {
                    effectiveBuiltIns = Self.builtInTemplates
                }
                return LoadedFinderConfig(enabled: true, builtIns: effectiveBuiltIns, extras: extras)
            }
            return LoadedFinderConfig(enabled: true, builtIns: Self.builtInTemplates, extras: [])
        }

        // 2. First-run fallback ONLY when `finder_config.json` does not exist yet
        guard configURLOverride == nil, let realHome = Self.realUserHomeDirectory() else {
            return LoadedFinderConfig(enabled: true, builtIns: Self.builtInTemplates, extras: [])
        }
        let templatesDir = realHome.appendingPathComponent(".kktool/templates")
        if let files = try? FileManager.default.contentsOfDirectory(atPath: templatesDir.path) {
            let cleanFiles = files.filter { !$0.hasPrefix(".") }
            let cleanSet = Set(cleanFiles)
            let builtIns = cleanFiles.isEmpty
                ? Self.builtInTemplates
                : Self.builtInTemplates.filter { cleanSet.contains($0.template) }
            let extras = cleanFiles.filter { !builtInSet.contains($0) }.sorted()
            return LoadedFinderConfig(
                enabled: true,
                builtIns: builtIns.isEmpty ? Self.builtInTemplates : builtIns,
                extras: extras
            )
        }
        return LoadedFinderConfig(enabled: true, builtIns: Self.builtInTemplates, extras: [])
    }

    /// Resolves the REAL user home directory (`/Users/<name>`) rather than the
    /// App Sandbox container (`~/Library/Containers/...`).
    private static func realUserHomeDirectory() -> URL? {
        if let pw = getpwuid(getuid()), let dir = pw.pointee.pw_dir {
            return URL(fileURLWithPath: String(cString: dir), isDirectory: true)
        }
        if let home = NSHomeDirectoryForUser(NSUserName()), !home.isEmpty {
            return URL(fileURLWithPath: home, isDirectory: true)
        }
        return nil
    }

    // MARK: - Appearance-Baked 16×16 @2x Menu Icons (Absorbed from nikgrbn/finder-menu)

    private static let kkBrandBlue = NSColor(srgbRed: 0.145, green: 0.388, blue: 0.922, alpha: 1.0) // #2563EB
    private static let wordBlue = NSColor(srgbRed: 0.169, green: 0.341, blue: 0.604, alpha: 1.0)    // #2B579A
    private static let excelGreen = NSColor(srgbRed: 0.129, green: 0.451, blue: 0.275, alpha: 1.0)  // #217346
    private static let pptOrange = NSColor(srgbRed: 0.824, green: 0.278, blue: 0.149, alpha: 1.0)   // #D24726
    private static let mdPurple = NSColor(srgbRed: 0.486, green: 0.227, blue: 0.929, alpha: 1.0)    // #7C3AED
    private static let folderSkyBlue = NSColor(srgbRed: 0.055, green: 0.647, blue: 0.914, alpha: 1.0) // #0EA5E9

    private static func tintForExtension(_ ext: String) -> NSColor? {
        switch ext {
        case "docx", "doc": return wordBlue
        case "xlsx", "xls", "csv": return excelGreen
        case "pptx", "ppt": return pptOrange
        case "md", "markdown": return mdPurple
        default: return nil
        }
    }

    private func symbolForExtension(_ ext: String) -> String {
        switch ext {
        case "json", "yaml", "yml", "toml", "xml", "plist":
            return "curlybraces"
        case "py", "sh", "zsh", "bash", "js", "ts", "swift", "sql", "rb", "go", "rs", "c", "cpp", "h":
            return "chevron.left.forwardslash.chevron.right"
        case "csv", "tsv":
            return "tablecells"
        case "html", "css":
            return "globe"
        default:
            return "doc"
        }
    }

    /// Detects whether the contextual menu is opening inside another app's Open/Save panel
    /// (whose appearance may differ from the system appearance).
    private static func detectOpenOrSaveDialog() -> Bool {
        guard let pointer = CGEvent(source: nil)?.location,
              let windows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]] else {
            return false
        }
        let clicked = windows.first { window in
            guard let layer = window[kCGWindowLayer as String] as? Int,
                  layer <= NSWindow.Level.modalPanel.rawValue,
                  (window[kCGWindowAlpha as String] as? Double ?? 1) > 0,
                  let bounds = window[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: bounds as CFDictionary) else {
                return false
            }
            return rect.contains(pointer)
        }
        guard let pid = clicked?[kCGWindowOwnerPID as String] as? pid_t else { return false }
        return NSRunningApplication(processIdentifier: pid)?.bundleIdentifier != "com.apple.finder"
    }

    /// Bakes an SF Symbol into a crisp `16×16 pt` (`32×32 px` `@2x`) non-template bitmap.
    /// Finder strips `NSImage.isTemplate` across XPC, so pre-baking the resolved appearance
    /// or semantic color guarantees razor-sharp icons in both Light and Dark Mode.
    private func symbolImage(_ name: String, tint: NSColor? = nil) -> NSImage? {
        guard !inOpenOrSaveDialog else { return nil }
        guard let base = NSImage(systemSymbolName: name, accessibilityDescription: nil) else { return nil }
        let resolvedTint: NSColor
        if let tint {
            resolvedTint = tint
        } else {
            var labelColor = NSColor.black
            NSApplication.shared.effectiveAppearance.performAsCurrentDrawingAppearance {
                labelColor = NSColor.labelColor.usingColorSpace(.sRGB) ?? .black
            }
            resolvedTint = labelColor
        }
        let targetSize = NSSize(width: 16, height: 16)
        return Self.flatten(base, size: targetSize, tint: resolvedTint)
    }

    /// Renders any `NSImage` (SF Symbol or 1024px app icon) once into a single `32×32 px` `@2x`
    /// bitmap so Finder XPC menu serialization stays instantaneous and crisp.
    private static func flatten(_ image: NSImage, size: NSSize, tint: NSColor? = nil) -> NSImage? {
        let scale: CGFloat = 2.0
        let pixelsWide = max(1, Int(ceil(size.width * scale)))
        let pixelsHigh = max(1, Int(ceil(size.height * scale)))
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pixelsWide,
            pixelsHigh: pixelsHigh,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {
            return nil
        }
        rep.size = size

        NSGraphicsContext.saveGraphicsState()
        guard let ctx = NSGraphicsContext(bitmapImageRep: rep) else {
            NSGraphicsContext.restoreGraphicsState()
            return nil
        }
        NSGraphicsContext.current = ctx
        ctx.imageInterpolation = .high

        // Aspect-fit inside `size` so non-square SF Symbols never stretch
        let srcSize = image.size
        let drawRect: NSRect
        if srcSize.width > 0 && srcSize.height > 0 {
            let ratio = min(size.width / srcSize.width, size.height / srcSize.height)
            let w = srcSize.width * ratio
            let h = srcSize.height * ratio
            drawRect = NSRect(x: (size.width - w) * 0.5, y: (size.height - h) * 0.5, width: w, height: h)
        } else {
            drawRect = NSRect(origin: .zero, size: size)
        }

        image.draw(in: drawRect, from: .zero, operation: .sourceOver, fraction: 1.0)
        if let tint {
            tint.set()
            NSRect(origin: .zero, size: size).fill(using: .sourceAtop)
        }
        NSGraphicsContext.restoreGraphicsState()

        let flat = NSImage(size: size)
        flat.addRepresentation(rep)
        flat.isTemplate = false
        return flat
    }
}
