import AppKit
import ApplicationServices
import Combine
import Foundation

// MARK: - Models

public struct MenuBarHiderConfig: Codable, Equatable, Sendable {
    /// Enables a second separator (`⋮`) to the left of the primary separator (`|`)
    /// for icons that stay hidden even during normal expand (revealed via Option-click or "显示全部").
    public var useAlwaysHiddenSection: Bool = false
    /// Auto-collapse delay in seconds after expanding (`0` = disabled).
    public var autoCollapseSeconds: Int = 0
    /// Automatically collapse icons shortly after kkTools launches.
    public var collapseOnLaunch: Bool = false

    public static let validAutoCollapseOptions: [Int] = [0, 5, 10, 15, 30, 60]

    public init(
        useAlwaysHiddenSection: Bool = false,
        autoCollapseSeconds: Int = 0,
        collapseOnLaunch: Bool = false
    ) {
        self.useAlwaysHiddenSection = useAlwaysHiddenSection
        self.autoCollapseSeconds = Self.validAutoCollapseOptions.contains(autoCollapseSeconds) ? autoCollapseSeconds : 0
        self.collapseOnLaunch = collapseOnLaunch
    }

    public func normalized() -> MenuBarHiderConfig {
        MenuBarHiderConfig(
            useAlwaysHiddenSection: useAlwaysHiddenSection,
            autoCollapseSeconds: Self.validAutoCollapseOptions.contains(autoCollapseSeconds) ? autoCollapseSeconds : 0,
            collapseOnLaunch: collapseOnLaunch
        )
    }

    public static func autoCollapseLabel(for seconds: Int) -> String {
        seconds <= 0 ? "关闭" : "\(seconds) 秒"
    }
}

// MARK: - MenuBarHiderModule (Hidden Bar Mode — Pure Native AppKit NSStatusItem)

@MainActor
public final class MenuBarHiderModule: NSObject, ObservableObject, @preconcurrency KKModule {
    public let id: String = KKModuleID.menubarHider
    public let name: String = "菜单栏收纳"
    public let icon: String = "chevron.right.2"

    public static let toggleAutosaveName = "com.kang.kktool.hiddenbar.toggle"
    public static let separatorAutosaveName = "com.kang.kktool.hiddenbar.separator"
    public static let alwaysHiddenAutosaveName = "com.kang.kktool.hiddenbar.alwaysHidden"

    nonisolated public static let collapsedSeparatorLength: CGFloat = 10_000
    nonisolated public static let expandedSeparatorLength: CGFloat = 16
    nonisolated public static let toggleItemLength: CGFloat = 22
    /// Empirical safe gap on macOS 26/27 (Tahoe): 16pt native status item padding + ~36pt menu-bar right margin
    /// so the spacer is accepted by WindowServer instead of skipped as oversized.
    nonisolated public static let adaptiveFitMargin: CGFloat = 52

    @Published public private(set) var isRunning: Bool = false
    @Published public private(set) var isCollapsed: Bool = false
    @Published public private(set) var isShowingAlwaysHidden: Bool = false
    @Published public private(set) var hasPositionWarning: Bool = false
    @Published public var config: MenuBarHiderConfig {
        didSet {
            let normalized = config.normalized()
            if normalized != config {
                config = normalized
                return
            }
            saveConfig()
            if isRunning {
                syncAlwaysHiddenItemPresence()
                applyStatusItemAppearance()
                scheduleAutoCollapseIfNeeded()
            }
        }
    }

    /// Optional callback invoked when user chooses "打开菜单栏收纳设置…" from the arrow's right-click menu.
    public var onOpenSettings: (() -> Void)?

    /// Testing seam: when true, skips installing real `NSStatusBar` items (or uses deterministic geometry overrides).
    public var bypassSystemStatusBarForTesting: Bool = false
    /// Optional geometry override for deterministic unit testing `(alwaysHiddenX, separatorX, toggleX)`.
    public var itemPositionsOverrideForTesting: (alwaysHiddenX: CGFloat?, separatorX: CGFloat?, toggleX: CGFloat?)?

    private let configFileURL: URL
    private let userDefaults: UserDefaults

    private var toggleItem: NSStatusItem?
    private var separatorItem: NSStatusItem?
    private var overflowSpacerItem: NSStatusItem?
    private var alwaysHiddenItem: NSStatusItem?

    private var autoCollapseTimer: Timer?
    private var launchCollapseWorkItem: DispatchWorkItem?
    private var deferredInstallWorkItem: DispatchWorkItem?
    private var adaptiveVerifyWorkItem: DispatchWorkItem?
    private var appActivateObserver: NSObjectProtocol?
    private var screenParamsObserver: NSObjectProtocol?
    private var savedPrimaryAnchorMaxX: CGFloat?
    private var savedPrimaryOffsetFromToggle: CGFloat?
    private var savedAlwaysAnchorMaxX: CGFloat?
    private var savedAlwaysOffsetFromToggle: CGFloat?
    private var activeAdaptiveCollapseLength: CGFloat?
    private var lastMeasuredAppMenuRightX: CGFloat?
    private var lastAdaptiveAccepted: Bool?
    private var adaptiveGeneration: UInt64 = 0
    private struct OverflowScreenCacheKey: Hashable {
        let screenID: UInt32
        let screenWidth: Int
    }

    private let axProbeQueue = DispatchQueue(label: "com.kang.kktool.menubarhider.ax", qos: .userInitiated)
    private var overflowAutosaveSeq: Int = 0
    private var overflowAutosaveNameInUse: String?
    private var cachedOverflowPreferredPositions: [OverflowScreenCacheKey: (offset: CGFloat, pos: Double)] = [:]
    private var isBootstrapping: Bool = true

    public convenience override init() {
        let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".kktool", isDirectory: true)
        self.init(storageDirectory: dir, userDefaults: .standard)
    }

    public init(storageDirectory: URL?, userDefaults: UserDefaults = .standard) {
        let dir = storageDirectory ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".kktool", isDirectory: true)
        self.configFileURL = dir.appendingPathComponent("menubar_hider_config.json")
        self.userDefaults = userDefaults
        self.config = Self.loadConfig(from: dir.appendingPathComponent("menubar_hider_config.json"))
        super.init()
        self.isBootstrapping = false
    }

    deinit {
        autoCollapseTimer?.invalidate()
        autoCollapseTimer = nil
        launchCollapseWorkItem?.cancel()
        launchCollapseWorkItem = nil
        deferredInstallWorkItem?.cancel()
        deferredInstallWorkItem = nil
        adaptiveVerifyWorkItem?.cancel()
        adaptiveVerifyWorkItem = nil
        if let obs = appActivateObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(obs)
            appActivateObserver = nil
        }
        if let obs = screenParamsObserver {
            NotificationCenter.default.removeObserver(obs)
            screenParamsObserver = nil
        }
    }

    // MARK: - Pure Static Position Validation Helpers (Unit-Testable)

    /// Returns true when the primary separator sits strictly to the left of the toggle arrow,
    /// guaranteeing expanding the separator to 10,000pt will never push the toggle arrow off-screen.
    public nonisolated static func isValidSeparatorOrder(separatorX: CGFloat, toggleX: CGFloat) -> Bool {
        separatorX < toggleX - 1.0
    }

    /// Returns true when the always-hidden separator sits strictly to the left of the primary separator.
    public nonisolated static func isValidAlwaysHiddenOrder(alwaysHiddenX: CGFloat, separatorX: CGFloat) -> Bool {
        alwaysHiddenX < separatorX - 1.0
    }

    /// Returns true only when a status item's window frame is actually visible inside a display's bounds.
    /// When a crowded macOS menu bar parks overflowed status items just past the leftmost screen edge
    /// (e.g. `maxX == leftmostScreen.minX`), their `origin.x` values differ purely by button width and
    /// must NOT be mistaken for user-reordered items.
    public nonisolated static func isStatusItemFrameOnScreen(_ frame: NSRect, screenFrames: [NSRect]) -> Bool {
        guard frame.width > 0, frame.height > 0 else { return false }
        return screenFrames.contains { screenFrame in
            // Require strictly positive horizontal overlap (> 1pt) so frames parked flush against minX return false.
            let overlapX = min(frame.maxX, screenFrame.maxX) - max(frame.minX, screenFrame.minX)
            let overlapY = min(frame.maxY, screenFrame.maxY) - max(frame.minY, screenFrame.minY)
            return overlapX > 1.0 && overlapY > 1.0
        }
    }

    /// Empirical maximum length macOS 26/27 WindowServer accepts on a single `NSStatusItem`:
    /// `window.width` (= `length + 16`) is hard-capped at `screen.width / 2`.
    public nonisolated static func singleSpacerMaxLength(forScreenWidth screenWidth: CGFloat) -> CGFloat {
        max(expandedSeparatorLength, floor(screenWidth / 2.0) - 16.0)
    }

    /// Computes the exact macOS 26/27 adaptive spacer length that fills the gap between the frontmost
    /// app's menu bar right edge and the separator's anchored right edge without exceeding available width
    /// (on macOS 26+, an oversized `10_000pt` status item is skipped by WindowServer instead of pushing icons off-screen).
    public nonisolated static func computeAdaptiveCollapsedLength(
        anchorMaxX: CGFloat,
        appMenuRightEdge: CGFloat,
        screenMinX: CGFloat = 0,
        paddingMargin: CGFloat = adaptiveFitMargin
    ) -> CGFloat {
        let clampedMenuRight = max(screenMinX + 120, appMenuRightEdge)
        let available = anchorMaxX - clampedMenuRight - paddingMargin
        return max(expandedSeparatorLength, floor(available))
    }

    /// Splits a required collapse span across at most 2 adjacent `NSStatusItem` spacers so macOS 26/27's
    /// 50%-of-screen-width single-item cap never leaves leftover icons when `|` is placed in the right half.
    public nonisolated static func computeDualSpacerPlan(
        anchorMaxX: CGFloat,
        appMenuRightEdge: CGFloat,
        screenFrame: NSRect,
        paddingMargin: CGFloat = adaptiveFitMargin
    ) -> (primary: CGFloat, overflow: CGFloat?) {
        let totalDesired = computeAdaptiveCollapsedLength(
            anchorMaxX: anchorMaxX,
            appMenuRightEdge: appMenuRightEdge,
            screenMinX: screenFrame.minX,
            paddingMargin: paddingMargin
        )
        let cap = singleSpacerMaxLength(forScreenWidth: screenFrame.width)
        if totalDesired <= cap {
            return (primary: totalDesired, overflow: nil)
        }
        // Account for the 16pt native status item padding of the second adjacent spacer.
        let remaining = floor(totalDesired - cap - 16.0)
        if remaining >= expandedSeparatorLength {
            return (primary: cap, overflow: min(cap, remaining))
        }
        return (primary: cap, overflow: nil)
    }

    /// Returns true when WindowServer accepted the spacer's requested width and kept its right edge flush with `expectedMaxX`.
    public nonisolated static func isSpacerAccepted(
        frame: NSRect,
        expectedMaxX: CGFloat,
        screenFrame: NSRect,
        tolerance: CGFloat = 3.5
    ) -> Bool {
        abs(frame.maxX - expectedMaxX) <= tolerance
            && isStatusItemFrameOnScreen(frame, screenFrames: [screenFrame])
    }

    /// True on macOS 26+ (Tahoe / Darwin 27+) where WindowServer skips single oversized `10_000pt` status items
    /// and requires adaptive exact-fit spacer sizing.
    public nonisolated static var usesAdaptiveExactFitSpacer: Bool {
        ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 26
    }

    /// Computes target separator lengths for the given hider state.
    public nonisolated static func targetSeparatorLengths(
        isCollapsed: Bool,
        useAlwaysHiddenSection: Bool,
        isShowingAlwaysHidden: Bool,
        separatorOrderValid: Bool,
        alwaysHiddenOrderValid: Bool
    ) -> (primary: CGFloat, alwaysHidden: CGFloat?) {
        let effectiveCollapsed = isCollapsed && separatorOrderValid
        let primaryLength: CGFloat = effectiveCollapsed ? collapsedSeparatorLength : expandedSeparatorLength
        guard useAlwaysHiddenSection else {
            return (primaryLength, nil)
        }
        let alwaysLength: CGFloat
        if isShowingAlwaysHidden || !alwaysHiddenOrderValid {
            alwaysLength = expandedSeparatorLength
        } else {
            alwaysLength = collapsedSeparatorLength
        }
        return (primaryLength, alwaysLength)
    }

    // MARK: - KKModule Lifecycle

    public func start() {
        guard !isRunning else { return }
        isRunning = true
        isCollapsed = false
        isShowingAlwaysHidden = false
        hasPositionWarning = false

        // Defer status item creation to next main-loop tick so `MenuBarController`'s main kkTools status item
        // is already created first, placing `| ‹` strictly to the LEFT of `kkTools` on first launch.
        deferredInstallWorkItem?.cancel()
        if bypassSystemStatusBarForTesting {
            if config.collapseOnLaunch {
                collapse(showFeedback: false)
            }
            return
        }

        installSystemObservers()

        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.isRunning else { return }
                self.installStatusItemsIfNeeded()
                self.applyStatusItemAppearance()
                if self.config.collapseOnLaunch {
                    self.scheduleLaunchCollapse()
                }
            }
        }
        deferredInstallWorkItem = work
        DispatchQueue.main.async(execute: work)
    }

    public func stop() {
        deferredInstallWorkItem?.cancel()
        deferredInstallWorkItem = nil
        launchCollapseWorkItem?.cancel()
        launchCollapseWorkItem = nil
        adaptiveVerifyWorkItem?.cancel()
        adaptiveVerifyWorkItem = nil
        cancelAutoCollapseTimer()
        removeSystemObservers()

        adaptiveGeneration &+= 1
        removeAllStatusItems()
        savedPrimaryAnchorMaxX = nil
        savedPrimaryOffsetFromToggle = nil
        savedAlwaysAnchorMaxX = nil
        savedAlwaysOffsetFromToggle = nil
        activeAdaptiveCollapseLength = nil
        cachedOverflowPreferredPositions.removeAll()
        isRunning = false
        isCollapsed = false
        isShowingAlwaysHidden = false
        hasPositionWarning = false
    }

    private func installSystemObservers() {
        removeSystemObservers()
        appActivateObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refreshAdaptiveCollapseIfNeeded()
            }
        }
        screenParamsObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refreshAdaptiveCollapseIfNeeded()
            }
        }
    }

    private func removeSystemObservers() {
        if let obs = appActivateObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(obs)
            appActivateObserver = nil
        }
        if let obs = screenParamsObserver {
            NotificationCenter.default.removeObserver(obs)
            screenParamsObserver = nil
        }
    }

    /// Re-fits the collapsed spacer when the frontmost app or display geometry changes on macOS 26+.
    private func refreshAdaptiveCollapseIfNeeded() {
        guard isRunning, !bypassSystemStatusBarForTesting, Self.usesAdaptiveExactFitSpacer else { return }
        guard isCollapsed || (config.useAlwaysHiddenSection && !isShowingAlwaysHidden) else { return }
        // Give the newly activated app ~80ms to render its menu bar items before reading AXMenuBar width.
        adaptiveVerifyWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.isRunning else { return }
                self.activeAdaptiveCollapseLength = nil
                self.applyStatusItemAppearance()
            }
        }
        adaptiveVerifyWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08, execute: work)
    }

    // MARK: - Hotkeys, MCP Tools & URL Routing

    public var hotkeyActions: [KKHotkeyAction] {
        [
            KKHotkeyAction(
                id: "menubar_hider.toggle",
                title: "收起/展开菜单栏图标",
                defaultKeyCode: nil,
                defaultModifiers: nil,
                handler: { [weak self] in
                    Task { @MainActor in
                        self?.toggleCollapse(showFeedback: false)
                    }
                }
            )
        ]
    }

    public var mcpTools: [KKMCPTool] {
        [
            KKMCPTool(
                name: "menubar_hider_status",
                description: "Get the current state and settings of the kkTools menu bar icon hider (Hidden Bar mode).",
                inputSchema: [
                    "type": "object",
                    "properties": [:] as [String: Any]
                ],
                isWriteOperation: false,
                handler: { [weak self] _ in
                    await MainActor.run {
                        guard let self else { return ["running": false] as [String: Any] }
                        return self.statusDictionary()
                    }
                }
            ),
            KKMCPTool(
                name: "menubar_hider_toggle",
                description: "Collapse or expand hidden menu bar icons (Hidden Bar mode). Optionally pass `collapsed` (boolean) or `show_all` (boolean).",
                inputSchema: [
                    "type": "object",
                    "properties": [
                        "collapsed": [
                            "type": "boolean",
                            "description": "Set true to collapse icons left of the separator, false to expand. Omit to toggle."
                        ],
                        "show_all": [
                            "type": "boolean",
                            "description": "When true, expands both the regular hidden section and the always-hidden section."
                        ]
                    ]
                ],
                isWriteOperation: true,
                handler: { [weak self] args in
                    await MainActor.run {
                        guard let self else { return ["ok": false] as [String: Any] }
                        guard self.isRunning else {
                            return ["ok": false, "error": "菜单栏收纳模块未启用"] as [String: Any]
                        }
                        if let showAll = args["show_all"] as? Bool, showAll {
                            self.expandAllIncludingAlwaysHidden(showFeedback: false)
                        } else if let target = args["collapsed"] as? Bool {
                            if target {
                                self.collapse(showFeedback: false)
                            } else {
                                self.expand(showFeedback: false)
                            }
                        } else {
                            self.toggleCollapse(showFeedback: false)
                        }
                        var result = self.statusDictionary()
                        result["ok"] = true
                        return result
                    }
                }
            )
        ]
    }

    public func handleURL(_ url: URL) -> Bool {
        let host = url.host?.lowercased() ?? ""
        guard host == "menubar-hider" || host == "menubar_hider" || host == "hiddenbar" else {
            return false
        }
        guard isRunning else { return true }
        let action = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/")).lowercased()
        switch action {
        case "", "toggle":
            toggleCollapse(showFeedback: false)
        case "collapse", "hide":
            collapse(showFeedback: false)
        case "expand", "show":
            expand(showFeedback: false)
        case "expand-all", "all":
            expandAllIncludingAlwaysHidden(showFeedback: false)
        case "reset":
            resetPositions()
        default:
            toggleCollapse(showFeedback: false)
        }
        return true
    }

    public func statusDictionary() -> [String: Any] {
        let sepFrame = separatorItem?.button?.window?.frame
        let overflowFrame = overflowSpacerItem?.button?.window?.frame
        let togFrame = toggleItem?.button?.window?.frame
        let activeScreen = activeScreenFrame()
        return [
            "running": isRunning,
            "collapsed": isCollapsed,
            "showing_always_hidden": isShowingAlwaysHidden,
            "always_hidden_enabled": config.useAlwaysHiddenSection,
            "auto_collapse_seconds": config.autoCollapseSeconds,
            "collapse_on_launch": config.collapseOnLaunch,
            "position_warning": hasPositionWarning,
            "anchor_max_x": savedPrimaryAnchorMaxX.map { Double($0) } ?? -1,
            "offset_from_toggle": savedPrimaryOffsetFromToggle.map { Double($0) } ?? -1,
            "app_menu_right_x": lastMeasuredAppMenuRightX.map { Double($0) } ?? -1,
            "active_screen": activeScreen.map { "\(Int($0.minX))..\(Int($0.maxX)) (w=\(Int($0.width)))" } ?? "nil",
            "single_cap": activeScreen.map { Double(Self.singleSpacerMaxLength(forScreenWidth: $0.width)) } ?? -1,
            "spacer_length": Double(separatorItem?.length ?? 0),
            "spacer_frame": sepFrame.map { "\(Int($0.minX))..\(Int($0.maxX)) (w=\(Int($0.width)))" } ?? "nil",
            "overflow_spacer_length": Double(overflowSpacerItem?.length ?? 0),
            "overflow_spacer_frame": overflowFrame.map { "\(Int($0.minX))..\(Int($0.maxX)) (w=\(Int($0.width)))" } ?? "nil",
            "toggle_frame": togFrame.map { "\(Int($0.minX))..\(Int($0.maxX)) (w=\(Int($0.width)))" } ?? "nil",
            "adaptive_accepted": lastAdaptiveAccepted ?? false
        ]
    }

    // MARK: - Public Actions

    public func toggleCollapse(showFeedback: Bool = false) {
        guard isRunning else { return }
        if isCollapsed {
            expand(showFeedback: showFeedback)
        } else {
            collapse(showFeedback: showFeedback)
        }
    }

    @discardableResult
    public func collapse(showFeedback: Bool = false) -> Bool {
        guard isRunning else { return false }
        if !bypassSystemStatusBarForTesting {
            installStatusItemsIfNeeded()
        }

        let positions = currentItemPositions()
        if let sepX = positions.separatorX, let toggleX = positions.toggleX {
            if !Self.isValidSeparatorOrder(separatorX: sepX, toggleX: toggleX) {
                hasPositionWarning = true
                isCollapsed = false
                isShowingAlwaysHidden = false
                applyStatusItemAppearance()
                if showFeedback {
                    postHUD("请按住 ⌘ 将分隔符「|」拖到折叠箭头左侧", style: .warning)
                }
                return false
            }
        }

        hasPositionWarning = false
        // Snapshot the separator's screen-independent distance from toggleItem ONLY while unexpanded
        // (`sep.length == 16`) so dual-monitor switches or repeated collapse() calls never corrupt the anchor.
        if !bypassSystemStatusBarForTesting,
           let sep = separatorItem,
           abs(sep.length - Self.expandedSeparatorLength) <= 1.0,
           let sepFrame = sep.button?.window?.frame,
           let togFrame = toggleItem?.button?.window?.frame,
           let screen = activeScreenFrame(),
           Self.isStatusItemFrameOnScreen(sepFrame, screenFrames: [screen]),
           Self.isStatusItemFrameOnScreen(togFrame, screenFrames: [screen]) {
            let offset = max(0, togFrame.minX - sepFrame.maxX)
            let screenKey = overflowCacheKey(for: screen)
            if let prev = cachedOverflowPreferredPositions[screenKey], abs(prev.offset - offset) > 6.0 {
                cachedOverflowPreferredPositions.removeValue(forKey: screenKey)
            }
            savedPrimaryOffsetFromToggle = offset
            savedPrimaryAnchorMaxX = sepFrame.maxX
        }
        activeAdaptiveCollapseLength = nil
        isCollapsed = true
        isShowingAlwaysHidden = false
        cancelAutoCollapseTimer()
        applyStatusItemAppearance()
        return true
    }

    public func expand(showFeedback: Bool = false) {
        guard isRunning else { return }
        if !bypassSystemStatusBarForTesting {
            installStatusItemsIfNeeded()
        }
        adaptiveGeneration &+= 1
        isCollapsed = false
        isShowingAlwaysHidden = false
        adaptiveVerifyWorkItem?.cancel()
        activeAdaptiveCollapseLength = nil
        removeOverflowSpacerItem()
        applyStatusItemAppearance()
        scheduleAutoCollapseIfNeeded()
        if showFeedback {
            postHUD("已展开隐藏的菜单栏图标", style: .info)
        }
    }

    public func expandAllIncludingAlwaysHidden(showFeedback: Bool = false) {
        guard isRunning else { return }
        if !bypassSystemStatusBarForTesting {
            installStatusItemsIfNeeded()
        }
        adaptiveGeneration &+= 1
        isCollapsed = false
        isShowingAlwaysHidden = config.useAlwaysHiddenSection
        adaptiveVerifyWorkItem?.cancel()
        activeAdaptiveCollapseLength = nil
        removeOverflowSpacerItem()
        applyStatusItemAppearance()
        scheduleAutoCollapseIfNeeded()
        if showFeedback && config.useAlwaysHiddenSection {
            postHUD("已展开全部区域（含始终隐藏区）", style: .info)
        }
    }

    /// Clears macOS saved `NSStatusItem` positions for kkTools hider items and recreates them in canonical order.
    public func resetPositions() {
        let keys = [
            "NSStatusItem Preferred Position \(Self.toggleAutosaveName)",
            "NSStatusItem Preferred Position \(Self.separatorAutosaveName)",
            "NSStatusItem Preferred Position \(Self.alwaysHiddenAutosaveName)"
        ]
        for key in keys {
            userDefaults.removeObject(forKey: key)
        }
        if let activeOverflow = overflowAutosaveNameInUse {
            userDefaults.removeObject(forKey: "NSStatusItem Preferred Position \(activeOverflow)")
            userDefaults.removeObject(forKey: "NSStatusItem Visible \(activeOverflow)")
        }

        adaptiveGeneration &+= 1
        cancelAutoCollapseTimer()
        savedPrimaryAnchorMaxX = nil
        savedPrimaryOffsetFromToggle = nil
        savedAlwaysAnchorMaxX = nil
        savedAlwaysOffsetFromToggle = nil
        cachedOverflowPreferredPositions.removeAll()
        isCollapsed = false
        isShowingAlwaysHidden = false
        hasPositionWarning = false

        guard isRunning, !bypassSystemStatusBarForTesting else { return }
        removeAllStatusItems()
        installStatusItemsIfNeeded()
        applyStatusItemAppearance()
        postHUD("已重置菜单栏分隔符位置", style: .success)
    }

    /// Evaluates current separator lengths (useful for unit tests & diagnostics).
    public func currentComputedLengths() -> (primary: CGFloat, alwaysHidden: CGFloat?) {
        let positions = currentItemPositions()
        let sepValid: Bool
        if let sepX = positions.separatorX, let toggleX = positions.toggleX {
            sepValid = Self.isValidSeparatorOrder(separatorX: sepX, toggleX: toggleX)
        } else {
            sepValid = true
        }
        let alwaysValid: Bool
        if let alwaysX = positions.alwaysHiddenX, let sepX = positions.separatorX {
            alwaysValid = Self.isValidAlwaysHiddenOrder(alwaysHiddenX: alwaysX, separatorX: sepX)
        } else {
            alwaysValid = true
        }
        return Self.targetSeparatorLengths(
            isCollapsed: isCollapsed,
            useAlwaysHiddenSection: config.useAlwaysHiddenSection,
            isShowingAlwaysHidden: isShowingAlwaysHidden,
            separatorOrderValid: sepValid,
            alwaysHiddenOrderValid: alwaysValid
        )
    }

    // MARK: - NSStatusItem Management

    private func installStatusItemsIfNeeded() {
        guard !bypassSystemStatusBarForTesting else { return }

        // Creation order matters on macOS when no saved position exists:
        // each newly created NSStatusItem spawns to the LEFT of the previous one.
        // Order: kkTools main (already created) <- toggleItem <- separatorItem <- alwaysHiddenItem.
        if toggleItem == nil {
            let item = NSStatusBar.system.statusItem(withLength: Self.toggleItemLength)
            item.autosaveName = Self.toggleAutosaveName
            if let button = item.button {
                button.target = self
                button.action = #selector(handleToggleClick(_:))
                button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            }
            toggleItem = item
        }

        if separatorItem == nil {
            let item = NSStatusBar.system.statusItem(withLength: Self.expandedSeparatorLength)
            item.autosaveName = Self.separatorAutosaveName
            if let button = item.button {
                button.toolTip = "kkTools 菜单栏收纳：按住 ⌘ 将图标拖到此处左侧即可隐藏"
            }
            separatorItem = item
        }

        syncAlwaysHiddenItemPresence()
    }

    private func syncAlwaysHiddenItemPresence() {
        guard !bypassSystemStatusBarForTesting else { return }
        if config.useAlwaysHiddenSection {
            if alwaysHiddenItem == nil {
                let item = NSStatusBar.system.statusItem(withLength: Self.expandedSeparatorLength)
                item.autosaveName = Self.alwaysHiddenAutosaveName
                if let button = item.button {
                    button.toolTip = "kkTools 始终隐藏区：按住 ⌘ 拖到此处左侧的图标平时不会展开，⌥ + 点击箭头可管理"
                }
                alwaysHiddenItem = item
            }
        } else if let existing = alwaysHiddenItem {
            NSStatusBar.system.removeStatusItem(existing)
            alwaysHiddenItem = nil
            isShowingAlwaysHidden = false
        }
    }

    private func removeOverflowSpacerItem() {
        if let item = overflowSpacerItem {
            NSStatusBar.system.removeStatusItem(item)
            overflowSpacerItem = nil
        }
        if let name = overflowAutosaveNameInUse {
            userDefaults.removeObject(forKey: "NSStatusItem Preferred Position \(name)")
            userDefaults.removeObject(forKey: "NSStatusItem Visible \(name)")
            overflowAutosaveNameInUse = nil
        }
    }

    private func removeAllStatusItems() {
        removeOverflowSpacerItem()
        if let item = alwaysHiddenItem {
            NSStatusBar.system.removeStatusItem(item)
            alwaysHiddenItem = nil
        }
        if let item = separatorItem {
            NSStatusBar.system.removeStatusItem(item)
            separatorItem = nil
        }
        if let item = toggleItem {
            NSStatusBar.system.removeStatusItem(item)
            toggleItem = nil
        }
    }

    private func applyStatusItemAppearance() {
        guard !bypassSystemStatusBarForTesting else { return }

        let lengths = currentComputedLengths()

        // 1. Toggle button chevron (`<` when collapsed = expand leftward, `>` when expanded = collapse rightward)
        if let button = toggleItem?.button {
            let symbolName = isCollapsed ? "chevron.left" : "chevron.right"
            let cfg = NSImage.SymbolConfiguration(pointSize: 11.5, weight: .semibold)
            let img = NSImage(systemSymbolName: symbolName, accessibilityDescription: "菜单栏收纳")?.withSymbolConfiguration(cfg)
            img?.isTemplate = true
            button.image = img
            button.title = ""
            if isCollapsed {
                button.toolTip = "点击展开隐藏的菜单栏图标（右键更多选项）"
            } else if isShowingAlwaysHidden {
                button.toolTip = "已展开全部区域；点击收起菜单栏图标"
            } else if config.useAlwaysHiddenSection {
                button.toolTip = "点击收起左侧菜单栏图标（⌥ + 点击显示始终隐藏区）"
            } else {
                button.toolTip = "点击收起左侧菜单栏图标（按住 ⌘ 拖动图标到「|」左侧）"
            }
        }

        // 2. Primary separator (`|` when expanded; adaptive dual-spacer on macOS 26+ or 10_000pt on macOS 14/15)
        if let sep = separatorItem {
            let shouldCollapsePrimary = lengths.primary >= Self.collapsedSeparatorLength
            if shouldCollapsePrimary {
                adaptiveGeneration &+= 1
                let gen = adaptiveGeneration
                removeOverflowSpacerItem()
                Self.configureInvisibleSpacerAppearance(sep)

                if Self.usesAdaptiveExactFitSpacer,
                   let context = liveAnchorContext(offsetFromToggle: savedPrimaryOffsetFromToggle, fallbackItem: sep) {
                    savedPrimaryAnchorMaxX = context.anchorMaxX
                    let frontPID = NSWorkspace.shared.frontmostApplication?.processIdentifier
                    axProbeQueue.async { [weak self] in
                        let appRight = Self.measureFrontmostAppMenuRightEdge(
                            frontPID: frontPID,
                            defaultScreenMinX: context.screen.minX
                        )
                        Task { @MainActor [weak self] in
                            guard let self, let sep = self.separatorItem,
                                  self.isRunning, self.isCollapsed, self.adaptiveGeneration == gen else {
                                return
                            }
                            self.lastMeasuredAppMenuRightX = appRight
                            let plan = Self.computeDualSpacerPlan(
                                anchorMaxX: context.anchorMaxX,
                                appMenuRightEdge: appRight,
                                screenFrame: context.screen
                            )
                            sep.length = plan.primary
                            self.schedulePrimaryAdaptiveFit(
                                generation: gen,
                                item: sep,
                                anchorMaxX: context.anchorMaxX,
                                screenFrame: context.screen,
                                appMenuRightEdge: appRight,
                                low: Self.expandedSeparatorLength,
                                high: plan.primary,
                                bestAccepted: nil,
                                currentAttempt: plan.primary,
                                remainingSteps: 8,
                                allowOverflowFollowUp: true
                            )
                        }
                    }
                } else {
                    sep.length = Self.collapsedSeparatorLength
                }
            } else {
                removeOverflowSpacerItem()
                sep.length = Self.expandedSeparatorLength
                if let button = sep.button {
                    button.isHidden = false
                    button.alphaValue = 1
                    button.window?.alphaValue = 1
                    button.window?.ignoresMouseEvents = false
                    button.image = Self.makeDividerImage(dashed: false)
                    button.title = ""
                    button.isEnabled = true
                }
            }
        }

        // 3. Optional Always-Hidden separator (`⋮` when showing all, collapsed spacer otherwise)
        if let always = alwaysHiddenItem, let alwaysLen = lengths.alwaysHidden {
            let shouldCollapseAlways = alwaysLen >= Self.collapsedSeparatorLength
            if shouldCollapseAlways {
                if !isCollapsed,
                   abs(always.length - Self.expandedSeparatorLength) <= 1.0,
                   let frame = always.button?.window?.frame,
                   let togFrame = toggleItem?.button?.window?.frame,
                   let screen = activeScreenFrame(),
                   Self.isStatusItemFrameOnScreen(frame, screenFrames: [screen]),
                   Self.isStatusItemFrameOnScreen(togFrame, screenFrames: [screen]) {
                    savedAlwaysOffsetFromToggle = max(0, togFrame.minX - frame.maxX)
                    savedAlwaysAnchorMaxX = frame.maxX
                }
                Self.configureInvisibleSpacerAppearance(always)
                if !isCollapsed,
                   Self.usesAdaptiveExactFitSpacer,
                   let context = liveAnchorContext(offsetFromToggle: savedAlwaysOffsetFromToggle, fallbackItem: always) {
                    savedAlwaysAnchorMaxX = context.anchorMaxX
                    adaptiveGeneration &+= 1
                    let gen = adaptiveGeneration
                    let frontPID = NSWorkspace.shared.frontmostApplication?.processIdentifier
                    axProbeQueue.async { [weak self] in
                        let appRight = Self.measureFrontmostAppMenuRightEdge(
                            frontPID: frontPID,
                            defaultScreenMinX: context.screen.minX
                        )
                        Task { @MainActor [weak self] in
                            guard let self, let always = self.alwaysHiddenItem,
                                  self.isRunning, !self.isCollapsed, self.adaptiveGeneration == gen else {
                                return
                            }
                            self.lastMeasuredAppMenuRightX = appRight
                            let plan = Self.computeDualSpacerPlan(
                                anchorMaxX: context.anchorMaxX,
                                appMenuRightEdge: appRight,
                                screenFrame: context.screen
                            )
                            always.length = plan.primary
                            self.schedulePrimaryAdaptiveFit(
                                generation: gen,
                                item: always,
                                anchorMaxX: context.anchorMaxX,
                                screenFrame: context.screen,
                                appMenuRightEdge: appRight,
                                low: Self.expandedSeparatorLength,
                                high: plan.primary,
                                bestAccepted: nil,
                                currentAttempt: plan.primary,
                                remainingSteps: 8,
                                allowOverflowFollowUp: false
                            )
                        }
                    }
                } else {
                    always.length = isCollapsed ? Self.expandedSeparatorLength : Self.collapsedSeparatorLength
                }
            } else {
                always.length = Self.expandedSeparatorLength
                if let button = always.button {
                    button.isHidden = false
                    button.alphaValue = 1
                    button.window?.alphaValue = 1
                    button.window?.ignoresMouseEvents = false
                    button.image = Self.makeDividerImage(dashed: true)
                    button.title = ""
                    button.isEnabled = true
                }
            }
        }
    }

    private static func configureInvisibleSpacerAppearance(_ item: NSStatusItem) {
        if let button = item.button {
            button.image = nil
            button.title = ""
            button.isEnabled = false
            button.isHidden = true
            button.alphaValue = 0
            button.window?.alphaValue = 0
            button.window?.ignoresMouseEvents = true
        }
    }

    /// Returns the display frame currently hosting the active menu bar (anchored via `toggleItem` which never expands).
    private func activeScreenFrame() -> NSRect? {
        let screens = NSScreen.screens.map(\.frame)
        if let togFrame = toggleItem?.button?.window?.frame,
           let matched = screens.first(where: { Self.isStatusItemFrameOnScreen(togFrame, screenFrames: [$0]) }) {
            return matched
        }
        return NSScreen.main?.frame ?? screens.first
    }

    /// Computes the live on-screen display and right-edge anchor for a separator on whichever display currently owns the menu bar.
    private func liveAnchorContext(offsetFromToggle: CGFloat?, fallbackItem: NSStatusItem?) -> (screen: NSRect, anchorMaxX: CGFloat)? {
        guard let screen = activeScreenFrame() else { return nil }
        if let togFrame = toggleItem?.button?.window?.frame,
           Self.isStatusItemFrameOnScreen(togFrame, screenFrames: [screen]),
           let offset = offsetFromToggle {
            let computed = togFrame.minX - max(0, offset)
            if computed > screen.minX + 40 && computed <= screen.maxX {
                return (screen, computed)
            }
        }
        if let item = fallbackItem,
           abs(item.length - Self.expandedSeparatorLength) <= 1.0,
           let frame = item.button?.window?.frame,
           Self.isStatusItemFrameOnScreen(frame, screenFrames: [screen]) {
            return (screen, frame.maxX)
        }
        return nil
    }

    /// Stage 1 (Primary Spacer): Binary-searches the maximum width macOS 26/27 accepts on `separatorItem`
    /// (up to `screen.width / 2 - 16`). If `separatorItem` saturates the 50% cap and icons still fit between
    /// the frontmost app menu and `separatorItem.minX`, automatically chains Stage 2 (`overflowSpacerItem`).
    private func schedulePrimaryAdaptiveFit(
        generation: UInt64,
        item: NSStatusItem,
        anchorMaxX: CGFloat,
        screenFrame: NSRect,
        appMenuRightEdge: CGFloat,
        low: CGFloat,
        high: CGFloat,
        bestAccepted: CGFloat?,
        currentAttempt: CGFloat,
        remainingSteps: Int,
        allowOverflowFollowUp: Bool
    ) {
        adaptiveVerifyWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self, weak item] in
            Task { @MainActor [weak self, weak item] in
                guard let self, let item, self.isRunning, self.adaptiveGeneration == generation,
                      (self.isCollapsed || (self.config.useAlwaysHiddenSection && !self.isShowingAlwaysHidden)) else {
                    return
                }
                guard let frame = item.button?.window?.frame else { return }
                let accepted = Self.isSpacerAccepted(frame: frame, expectedMaxX: anchorMaxX, screenFrame: screenFrame)
                self.lastAdaptiveAccepted = accepted

                let finishPrimary: (CGFloat, Bool) -> Void = { finalLen, didAccept in
                    self.activeAdaptiveCollapseLength = finalLen
                    if abs(item.length - finalLen) > 0.5 {
                        item.length = finalLen
                    }
                    self.lastAdaptiveAccepted = didAccept
                    guard allowOverflowFollowUp, didAccept, self.isCollapsed else { return }
                    let cap = Self.singleSpacerMaxLength(forScreenWidth: screenFrame.width)
                    let primaryMinX = anchorMaxX - (finalLen + 16.0)
                    let remainingGap = primaryMinX - max(screenFrame.minX + 120, appMenuRightEdge) - 28.0
                    // Chain Stage 2 overflow spacer whenever Stage 1 saturated the 50% single-item cap and meaningful space remains.
                    if finalLen >= cap - 24.0 && remainingGap >= 24.0 {
                        self.beginOverflowSpacerPlacement(
                            generation: generation,
                            primaryItem: item,
                            anchorMaxX: anchorMaxX,
                            screenFrame: screenFrame,
                            appMenuRightEdge: appMenuRightEdge
                        )
                    }
                }

                // Fast path: initial attempt accepted!
                if accepted && bestAccepted == nil && currentAttempt >= high - 1.0 {
                    finishPrimary(currentAttempt, true)
                    return
                }

                let newLow = accepted ? currentAttempt : low
                let newHigh = accepted ? high : currentAttempt
                let newBest = accepted ? max(bestAccepted ?? Self.expandedSeparatorLength, currentAttempt) : bestAccepted

                if remainingSteps <= 1 || (newHigh - newLow) <= 12.0 {
                    finishPrimary(newBest ?? Self.expandedSeparatorLength, newBest != nil)
                    return
                }

                let nextMid = floor((newLow + newHigh) / 2.0)
                item.length = nextMid
                self.schedulePrimaryAdaptiveFit(
                    generation: generation,
                    item: item,
                    anchorMaxX: anchorMaxX,
                    screenFrame: screenFrame,
                    appMenuRightEdge: appMenuRightEdge,
                    low: newLow,
                    high: newHigh,
                    bestAccepted: newBest,
                    currentAttempt: nextMid,
                    remainingSteps: remainingSteps - 1,
                    allowOverflowFollowUp: allowOverflowFollowUp
                )
            }
        }
        adaptiveVerifyWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.06, execute: work)
    }

    /// Stage 2A (Overflow Spacer Placement): Dynamically spawns an invisible second `NSStatusItem` immediately to the
    /// left of `separatorItem` (`abs(primaryFrame.minX - overflowFrame.maxX) <= 4pt`) by probing `Preferred Position`
    /// monotonically and caching the result for zero-search subsequent collapses.
    private func beginOverflowSpacerPlacement(
        generation: UInt64,
        primaryItem: NSStatusItem,
        anchorMaxX: CGFloat,
        screenFrame: NSRect,
        appMenuRightEdge: CGFloat
    ) {
        guard isRunning, isCollapsed, adaptiveGeneration == generation else { return }

        let screenKey = overflowCacheKey(for: screenFrame)
        let initialGuess: Double
        if let cached = cachedOverflowPreferredPositions[screenKey] {
            initialGuess = cached.pos
        } else {
            let savedSepPref = userDefaults.double(forKey: "NSStatusItem Preferred Position \(Self.separatorAutosaveName)")
            if savedSepPref > 0 {
                initialGuess = savedSepPref + 0.5
            } else {
                initialGuess = max(5.0, Double(screenFrame.maxX - anchorMaxX))
            }
        }

        probeOverflowPreferredPosition(
            generation: generation,
            primaryItem: primaryItem,
            anchorMaxX: anchorMaxX,
            screenFrame: screenFrame,
            appMenuRightEdge: appMenuRightEdge,
            candidatePos: initialGuess,
            lowPos: 1.0,
            highPos: 2400.0,
            remainingSteps: 11
        )
    }

    private func probeOverflowPreferredPosition(
        generation: UInt64,
        primaryItem: NSStatusItem,
        anchorMaxX: CGFloat,
        screenFrame: NSRect,
        appMenuRightEdge: CGFloat,
        candidatePos: Double,
        lowPos: Double,
        highPos: Double,
        remainingSteps: Int
    ) {
        guard isRunning, isCollapsed, adaptiveGeneration == generation else { return }

        removeOverflowSpacerItem()
        overflowAutosaveSeq &+= 1
        let name = "com.kang.kktool.hiddenbar.overflow.\(overflowAutosaveSeq)"
        overflowAutosaveNameInUse = name
        userDefaults.set(candidatePos, forKey: "NSStatusItem Preferred Position \(name)")

        let item = NSStatusBar.system.statusItem(withLength: Self.expandedSeparatorLength)
        item.autosaveName = name
        Self.configureInvisibleSpacerAppearance(item)
        overflowSpacerItem = item

        scheduleOverflowPositionCheck(
            generation: generation,
            primaryItem: primaryItem,
            overflowItem: item,
            anchorMaxX: anchorMaxX,
            screenFrame: screenFrame,
            appMenuRightEdge: appMenuRightEdge,
            candidatePos: candidatePos,
            lowPos: lowPos,
            highPos: highPos,
            remainingSteps: remainingSteps,
            delay: 0.18,
            allowSettleRetry: true
        )
    }

    private func scheduleOverflowPositionCheck(
        generation: UInt64,
        primaryItem: NSStatusItem,
        overflowItem: NSStatusItem,
        anchorMaxX: CGFloat,
        screenFrame: NSRect,
        appMenuRightEdge: CGFloat,
        candidatePos: Double,
        lowPos: Double,
        highPos: Double,
        remainingSteps: Int,
        delay: TimeInterval,
        allowSettleRetry: Bool
    ) {
        adaptiveVerifyWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self, weak primaryItem, weak overflowItem] in
            Task { @MainActor [weak self, weak primaryItem, weak overflowItem] in
                guard let self, let primaryItem, let overflowItem,
                      self.isRunning, self.isCollapsed, self.adaptiveGeneration == generation else {
                    return
                }
                guard let f1 = primaryItem.button?.window?.frame,
                      let f2 = overflowItem.button?.window?.frame else {
                    self.removeOverflowSpacerItem()
                    return
                }

                // Newly created NSStatusItems report `(0, 0, 32, 24)` until WindowServer slides them into the menu bar
                // (`minY >= screenFrame.maxY - 80`). Wait one extra beat before deciding whether `f2` overflowed off-screen.
                let settledInMenuBarBand = f2.minY >= screenFrame.maxY - 80.0
                if !settledInMenuBarBand && allowSettleRetry {
                    self.scheduleOverflowPositionCheck(
                        generation: generation,
                        primaryItem: primaryItem,
                        overflowItem: overflowItem,
                        anchorMaxX: anchorMaxX,
                        screenFrame: screenFrame,
                        appMenuRightEdge: appMenuRightEdge,
                        candidatePos: candidatePos,
                        lowPos: lowPos,
                        highPos: highPos,
                        remainingSteps: remainingSteps,
                        delay: 0.14,
                        allowSettleRetry: false
                    )
                    return
                }

                let f2OnScreen = settledInMenuBarBand && Self.isStatusItemFrameOnScreen(f2, screenFrames: [screenFrame])
                let gap = f1.minX - f2.maxX

                // Adjacent immediately to the left of primaryItem (`gap ≈ 0`)!
                if f2OnScreen && abs(gap) <= 4.0 && abs(f1.maxX - anchorMaxX) <= 4.0 {
                    let screenKey = self.overflowCacheKey(for: screenFrame)
                    self.cachedOverflowPreferredPositions[screenKey] = (
                        offset: self.savedPrimaryOffsetFromToggle ?? 0,
                        pos: candidatePos
                    )
                    let cap = Self.singleSpacerMaxLength(forScreenWidth: screenFrame.width)
                    let desiredOverflow = min(
                        cap,
                        Self.computeAdaptiveCollapsedLength(
                            anchorMaxX: f1.minX,
                            appMenuRightEdge: appMenuRightEdge,
                            screenMinX: screenFrame.minX,
                            paddingMargin: Self.adaptiveFitMargin
                        )
                    )
                    if desiredOverflow > Self.expandedSeparatorLength + 4.0 {
                        overflowItem.length = desiredOverflow
                        self.scheduleOverflowAdaptiveFit(
                            generation: generation,
                            primaryItem: primaryItem,
                            overflowItem: overflowItem,
                            expectedOverflowMaxX: f1.minX,
                            expectedPrimaryMaxX: anchorMaxX,
                            screenFrame: screenFrame,
                            low: Self.expandedSeparatorLength,
                            high: desiredOverflow,
                            bestAccepted: nil,
                            currentAttempt: desiredOverflow,
                            remainingSteps: 8
                        )
                    } else {
                        self.removeOverflowSpacerItem()
                    }
                    return
                }

                if remainingSteps <= 1 || (highPos - lowPos) <= 0.4 {
                    self.removeOverflowSpacerItem()
                    return
                }

                // Monotonic order: smaller Preferred Position -> further RIGHT; larger -> further LEFT.
                var nextLow = lowPos
                var nextHigh = highPos
                if f2OnScreen && f2.minX >= f1.maxX - 4.0 {
                    nextLow = max(lowPos, candidatePos)
                } else {
                    nextHigh = min(highPos, candidatePos)
                }
                let nextCandidate = (nextLow + nextHigh) / 2.0
                self.probeOverflowPreferredPosition(
                    generation: generation,
                    primaryItem: primaryItem,
                    anchorMaxX: anchorMaxX,
                    screenFrame: screenFrame,
                    appMenuRightEdge: appMenuRightEdge,
                    candidatePos: nextCandidate,
                    lowPos: nextLow,
                    highPos: nextHigh,
                    remainingSteps: remainingSteps - 1
                )
            }
        }
        adaptiveVerifyWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    /// Stage 2B (Overflow Spacer Width Fit): Binary-searches the exact maximum width for `overflowSpacerItem`
    /// that fills `[appMenuRightEdge .. primaryItem.minX]` right up to the frontmost app's menu bar.
    private func scheduleOverflowAdaptiveFit(
        generation: UInt64,
        primaryItem: NSStatusItem,
        overflowItem: NSStatusItem,
        expectedOverflowMaxX: CGFloat,
        expectedPrimaryMaxX: CGFloat,
        screenFrame: NSRect,
        low: CGFloat,
        high: CGFloat,
        bestAccepted: CGFloat?,
        currentAttempt: CGFloat,
        remainingSteps: Int
    ) {
        adaptiveVerifyWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self, weak primaryItem, weak overflowItem] in
            Task { @MainActor [weak self, weak primaryItem, weak overflowItem] in
                guard let self, let primaryItem, let overflowItem,
                      self.isRunning, self.isCollapsed, self.adaptiveGeneration == generation else {
                    return
                }
                guard let f1 = primaryItem.button?.window?.frame,
                      let f2 = overflowItem.button?.window?.frame else {
                    return
                }
                let accepted = Self.isSpacerAccepted(frame: f2, expectedMaxX: expectedOverflowMaxX, screenFrame: screenFrame)
                    && Self.isSpacerAccepted(frame: f1, expectedMaxX: expectedPrimaryMaxX, screenFrame: screenFrame)
                self.lastAdaptiveAccepted = accepted

                if accepted && bestAccepted == nil && currentAttempt >= high - 1.0 {
                    return
                }

                let newLow = accepted ? currentAttempt : low
                let newHigh = accepted ? high : currentAttempt
                let newBest = accepted ? max(bestAccepted ?? Self.expandedSeparatorLength, currentAttempt) : bestAccepted

                if remainingSteps <= 1 || (newHigh - newLow) <= 12.0 {
                    if let best = newBest, best > Self.expandedSeparatorLength + 4.0 {
                        if abs(overflowItem.length - best) > 0.5 {
                            overflowItem.length = best
                        }
                        self.lastAdaptiveAccepted = true
                    } else {
                        self.removeOverflowSpacerItem()
                    }
                    return
                }

                let nextMid = floor((newLow + newHigh) / 2.0)
                overflowItem.length = nextMid
                self.scheduleOverflowAdaptiveFit(
                    generation: generation,
                    primaryItem: primaryItem,
                    overflowItem: overflowItem,
                    expectedOverflowMaxX: expectedOverflowMaxX,
                    expectedPrimaryMaxX: expectedPrimaryMaxX,
                    screenFrame: screenFrame,
                    low: newLow,
                    high: newHigh,
                    bestAccepted: newBest,
                    currentAttempt: nextMid,
                    remainingSteps: remainingSteps - 1
                )
            }
        }
        adaptiveVerifyWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.06, execute: work)
    }

    private func overflowCacheKey(for screenFrame: NSRect) -> OverflowScreenCacheKey {
        let matched = NSScreen.screens.first { screen in
            abs(screen.frame.origin.x - screenFrame.origin.x) <= 2.0
                && abs(screen.frame.origin.y - screenFrame.origin.y) <= 2.0
                && abs(screen.frame.width - screenFrame.width) <= 2.0
        }
        let screenID = (matched?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
        return OverflowScreenCacheKey(screenID: screenID, screenWidth: Int(round(screenFrame.width)))
    }

    /// Reads the rightmost X coordinate of the frontmost application's menu bar via Accessibility (`kAXMenuBarAttribute`).
    /// Runs off `@MainActor` with a 0.5s AX messaging timeout and safe CoreFoundation type checks.
    private nonisolated static func measureFrontmostAppMenuRightEdge(
        frontPID: pid_t?,
        defaultScreenMinX: CGFloat
    ) -> CGFloat {
        guard let pid = frontPID else {
            return defaultScreenMinX + 360
        }
        let appEl = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(appEl, 0.5)
        var mbRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(appEl, kAXMenuBarAttribute as CFString, &mbRef) == .success,
              let mb = mbRef,
              CFGetTypeID(mb) == AXUIElementGetTypeID() else {
            return defaultScreenMinX + 360
        }
        let menuBarEl = unsafeBitCast(mb, to: AXUIElement.self)
        AXUIElementSetMessagingTimeout(menuBarEl, 0.5)

        var childrenRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(menuBarEl, kAXChildrenAttribute as CFString, &childrenRef) == .success,
              let children = childrenRef as? [AXUIElement],
              !children.isEmpty else {
            return defaultScreenMinX + 360
        }
        var maxX = defaultScreenMinX + 120
        for child in children {
            AXUIElementSetMessagingTimeout(child, 0.5)
            var posRef: CFTypeRef?
            var sizeRef: CFTypeRef?
            if AXUIElementCopyAttributeValue(child, kAXPositionAttribute as CFString, &posRef) == .success,
               AXUIElementCopyAttributeValue(child, kAXSizeAttribute as CFString, &sizeRef) == .success,
               let pv = posRef,
               let sv = sizeRef,
               CFGetTypeID(pv) == AXValueGetTypeID(),
               CFGetTypeID(sv) == AXValueGetTypeID() {
                let posVal = unsafeBitCast(pv, to: AXValue.self)
                let sizeVal = unsafeBitCast(sv, to: AXValue.self)
                var pt = CGPoint.zero
                var sz = CGSize.zero
                if AXValueGetValue(posVal, .cgPoint, &pt),
                   AXValueGetValue(sizeVal, .cgSize, &sz) {
                    maxX = max(maxX, pt.x + sz.width)
                }
            }
        }
        return maxX
    }

    private func currentItemPositions() -> (alwaysHiddenX: CGFloat?, separatorX: CGFloat?, toggleX: CGFloat?) {
        if let override = itemPositionsOverrideForTesting {
            return override
        }
        let screenFrames = NSScreen.screens.map(\.frame)
        func visibleOriginX(of item: NSStatusItem?) -> CGFloat? {
            guard let frame = item?.button?.window?.frame,
                  Self.isStatusItemFrameOnScreen(frame, screenFrames: screenFrames) else {
                return nil
            }
            return frame.origin.x
        }
        return (
            visibleOriginX(of: alwaysHiddenItem),
            visibleOriginX(of: separatorItem),
            visibleOriginX(of: toggleItem)
        )
    }

    private static func makeDividerImage(dashed: Bool) -> NSImage {
        let size = NSSize(width: 10, height: 16)
        let image = NSImage(size: size, flipped: false) { rect in
            NSColor.labelColor.withAlphaComponent(dashed ? 0.55 : 0.72).setFill()
            if dashed {
                // Three crisp vertical dots (`⋮`) for the Always-Hidden separator
                let dotSize: CGFloat = 2.2
                let x = (rect.width - dotSize) / 2
                for y in [3.0, 6.9, 10.8] {
                    let dotRect = NSRect(x: x, y: y, width: dotSize, height: dotSize)
                    NSBezierPath(ovalIn: dotRect).fill()
                }
            } else {
                // Crisp 1.4pt rounded vertical bar (`|`) for the primary separator
                let barWidth: CGFloat = 1.4
                let barHeight: CGFloat = 11.5
                let barRect = NSRect(
                    x: (rect.width - barWidth) / 2,
                    y: (rect.height - barHeight) / 2,
                    width: barWidth,
                    height: barHeight
                )
                NSBezierPath(roundedRect: barRect, xRadius: 0.7, yRadius: 0.7).fill()
            }
            return true
        }
        image.isTemplate = true
        return image
    }

    // MARK: - Toggle Button Click & Context Menu

    @objc private func handleToggleClick(_ sender: NSStatusBarButton) {
        let event = NSApp.currentEvent
        let isRightClick = event?.type == .rightMouseUp
            || (event?.modifierFlags.contains(.control) == true)
        if isRightClick {
            showToggleContextMenu()
            return
        }

        let isOptionClick = event?.modifierFlags.contains(.option) == true
        if isOptionClick && config.useAlwaysHiddenSection {
            if isShowingAlwaysHidden {
                collapse(showFeedback: false)
            } else {
                expandAllIncludingAlwaysHidden(showFeedback: true)
            }
            return
        }

        toggleCollapse(showFeedback: true)
    }

    private func showToggleContextMenu() {
        guard let toggleItem else { return }
        let menu = NSMenu(title: "菜单栏收纳")

        let primaryItem = NSMenuItem(
            title: isCollapsed ? "展开隐藏图标" : "收起左侧图标",
            action: #selector(menuToggleCollapse(_:)),
            keyEquivalent: ""
        )
        primaryItem.target = self
        menu.addItem(primaryItem)

        if config.useAlwaysHiddenSection {
            let allItem = NSMenuItem(
                title: isShowingAlwaysHidden ? "隐藏始终隐藏区" : "显示全部（含始终隐藏区）",
                action: #selector(menuToggleShowAll(_:)),
                keyEquivalent: ""
            )
            allItem.target = self
            menu.addItem(allItem)
        }

        menu.addItem(.separator())

        // Auto-collapse submenu
        let autoRoot = NSMenuItem(title: "展开后自动收起", action: nil, keyEquivalent: "")
        let autoSub = NSMenu(title: "展开后自动收起")
        for sec in MenuBarHiderConfig.validAutoCollapseOptions {
            let opt = NSMenuItem(
                title: MenuBarHiderConfig.autoCollapseLabel(for: sec),
                action: #selector(menuSelectAutoCollapse(_:)),
                keyEquivalent: ""
            )
            opt.target = self
            opt.tag = sec
            opt.state = (config.autoCollapseSeconds == sec) ? .on : .off
            autoSub.addItem(opt)
        }
        autoRoot.submenu = autoSub
        menu.addItem(autoRoot)

        let alwaysToggle = NSMenuItem(
            title: "启用始终隐藏区",
            action: #selector(menuToggleAlwaysHidden(_:)),
            keyEquivalent: ""
        )
        alwaysToggle.target = self
        alwaysToggle.state = config.useAlwaysHiddenSection ? .on : .off
        menu.addItem(alwaysToggle)

        menu.addItem(.separator())

        let resetItem = NSMenuItem(
            title: "重置分隔符位置",
            action: #selector(menuResetPositions(_:)),
            keyEquivalent: ""
        )
        resetItem.target = self
        menu.addItem(resetItem)

        let settingsItem = NSMenuItem(
            title: "菜单栏收纳设置…",
            action: #selector(menuOpenSettings(_:)),
            keyEquivalent: ""
        )
        settingsItem.target = self
        menu.addItem(settingsItem)

        toggleItem.menu = menu
        toggleItem.button?.performClick(nil)
        toggleItem.menu = nil
    }

    @objc private func menuToggleCollapse(_ sender: NSMenuItem) {
        toggleCollapse(showFeedback: true)
    }

    @objc private func menuToggleShowAll(_ sender: NSMenuItem) {
        if isShowingAlwaysHidden {
            expand(showFeedback: false)
        } else {
            expandAllIncludingAlwaysHidden(showFeedback: true)
        }
    }

    @objc private func menuSelectAutoCollapse(_ sender: NSMenuItem) {
        var updated = config
        updated.autoCollapseSeconds = sender.tag
        config = updated
    }

    @objc private func menuToggleAlwaysHidden(_ sender: NSMenuItem) {
        var updated = config
        updated.useAlwaysHiddenSection.toggle()
        config = updated
    }

    @objc private func menuResetPositions(_ sender: NSMenuItem) {
        resetPositions()
    }

    @objc private func menuOpenSettings(_ sender: NSMenuItem) {
        onOpenSettings?()
    }

    // MARK: - Auto-Collapse & Launch Timers

    private func scheduleLaunchCollapse() {
        launchCollapseWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.isRunning, self.config.collapseOnLaunch else { return }
                _ = self.collapse(showFeedback: false)
            }
        }
        launchCollapseWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2, execute: work)
    }

    private func scheduleAutoCollapseIfNeeded() {
        cancelAutoCollapseTimer()
        let delay = config.autoCollapseSeconds
        guard isRunning, !isCollapsed, delay > 0 else { return }
        autoCollapseTimer = Timer.scheduledTimer(withTimeInterval: TimeInterval(delay), repeats: false) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.isRunning, !self.isCollapsed else { return }
                // Avoid collapsing while user is actively Command-dragging status bar icons
                if NSEvent.modifierFlags.contains(.command) {
                    self.scheduleAutoCollapseRetry()
                    return
                }
                _ = self.collapse(showFeedback: false)
            }
        }
    }

    private func scheduleAutoCollapseRetry() {
        cancelAutoCollapseTimer()
        guard isRunning, !isCollapsed, config.autoCollapseSeconds > 0 else { return }
        autoCollapseTimer = Timer.scheduledTimer(withTimeInterval: 5.0, repeats: false) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.isRunning, !self.isCollapsed else { return }
                if NSEvent.modifierFlags.contains(.command) {
                    self.scheduleAutoCollapseRetry()
                    return
                }
                _ = self.collapse(showFeedback: false)
            }
        }
    }

    private func cancelAutoCollapseTimer() {
        autoCollapseTimer?.invalidate()
        autoCollapseTimer = nil
    }

    // MARK: - Persistence & HUD

    private static func loadConfig(from url: URL) -> MenuBarHiderConfig {
        guard let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode(MenuBarHiderConfig.self, from: data) else {
            return MenuBarHiderConfig()
        }
        return decoded.normalized()
    }

    private func saveConfig() {
        guard !isBootstrapping else { return }
        let dir = configFileURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(config) {
            try? data.write(to: configFileURL, options: .atomic)
        }
    }

    private func postHUD(_ message: String, style: String = "info") {
        NotificationCenter.default.post(
            name: .kkShowHUD,
            object: nil,
            userInfo: ["message": message, "style": style]
        )
    }

    private enum HUDLevel: String {
        case info
        case success
        case warning
    }

    private func postHUD(_ message: String, style: HUDLevel) {
        postHUD(message, style: style.rawValue)
    }
}
