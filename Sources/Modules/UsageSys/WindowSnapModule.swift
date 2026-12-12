import Foundation
import AppKit
import ApplicationServices
import CoreGraphics
import Carbon
import Combine

@_silgen_name("_AXUIElementGetWindow")
private func _AXUIElementGetWindow(_ element: AXUIElement, _ wid: UnsafeMutablePointer<CGWindowID>) -> AXError

// MARK: - WindowSnapAction

public enum WindowSnapAction: String, CaseIterable, Identifiable, Sendable {
    case leftHalf
    case rightHalf
    case topHalf
    case bottomHalf
    case center75
    case almostMaximize
    case maximize
    case restore
    case nextScreen

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .leftHalf: return "左半屏"
        case .rightHalf: return "右半屏"
        case .topHalf: return "上半屏"
        case .bottomHalf: return "下半屏"
        case .center75: return "居中 75%"
        case .almostMaximize: return "几乎铺满 90%"
        case .maximize: return "最大化"
        case .restore: return "还原窗口原尺寸"
        case .nextScreen: return "移至下一屏幕"
        }
    }

    public var hotkeyActionId: String {
        "windowsnap.\(rawValue)"
    }

    public var defaultKeyCode: UInt32 {
        switch self {
        case .leftHalf: return KKKeyCode.leftArrow
        case .rightHalf: return KKKeyCode.rightArrow
        case .topHalf: return KKKeyCode.upArrow
        case .bottomHalf: return KKKeyCode.downArrow
        case .center75: return KKKeyCode.c
        case .almostMaximize: return KKKeyCode.returnKey
        case .maximize: return KKKeyCode.returnKey
        case .restore: return UInt32(kVK_Delete)
        case .nextScreen: return KKKeyCode.n
        }
    }

    public var defaultModifiers: UInt32 {
        switch self {
        case .almostMaximize:
            return KKModifiers.control | KKModifiers.option | KKModifiers.shift
        default:
            return KKModifiers.control | KKModifiers.option
        }
    }
}

// MARK: - Rectangle EnhancedUI Policy (`rxhanson/Rectangle` Absorption)

/// Absorbed from `rxhanson/Rectangle` (`AccessibilityElement.swift` `EnhancedUI`):
/// Chromium browsers (Edge, Chrome, Arc, Brave) and Electron apps (Antigravity, Cursor, VS Code)
/// fail or mis-size `AXPosition` / `AXSize` writes when `"AXEnhancedUserInterface"` is `true`
/// on the application's `AXUIElement`.
public enum WindowSnapEnhancedUIPolicy: Int, Sendable {
    /// Temporarily disable `AXEnhancedUserInterface` before resizing/moving and restore it afterward.
    case disableEnable = 1
    /// Disable `AXEnhancedUserInterface` before resizing/moving without re-enabling.
    case disableOnly = 2
    /// Restore `AXEnhancedUserInterface` for assistive technology or non-Chromium apps.
    case automatic = 4

    public static let chromiumBrowserBundlePrefixes: [String] = [
        "com.google.Chrome",
        "org.chromium.Chromium",
        "com.microsoft.edgemac",
        "com.brave.Browser",
        "com.vivaldi.Vivaldi",
        "com.operasoftware.Opera",
        "company.thebrowser.Browser",
        "company.thebrowser.dia",
        "ai.perplexity.comet",
        "com.openai.atlas"
    ]

    public static let electronAppBundlePrefixes: [String] = [
        "com.google.antigravity",
        "com.microsoft.VSCode",
        "com.todesktop.",
        "com.tinyspeck.slackmacgap",
        "md.obsidian",
        "notion.id",
        "com.hnc.Discord",
        "com.electron."
    ]

    public static func isKnownChromiumBrowser(bundleIdentifier: String?) -> Bool {
        guard let bundleIdentifier, !bundleIdentifier.isEmpty else { return false }
        return chromiumBrowserBundlePrefixes.contains {
            bundleIdentifier == $0 || bundleIdentifier.hasPrefix("\($0).")
        }
    }

    public static func isKnownElectronApp(bundleIdentifier: String?) -> Bool {
        guard let bundleIdentifier, !bundleIdentifier.isEmpty else { return false }
        return electronAppBundlePrefixes.contains {
            bundleIdentifier == $0 || bundleIdentifier.hasPrefix($0)
        }
    }

    public func shouldRestoreEnhancedUI(
        bundleIdentifier: String?,
        builtInAssistiveTechnologyEnabled: Bool
    ) -> Bool {
        switch self {
        case .disableEnable:
            return true
        case .disableOnly:
            return false
        case .automatic:
            return builtInAssistiveTechnologyEnabled
                || !Self.isKnownChromiumBrowser(bundleIdentifier: bundleIdentifier)
        }
    }

    public func performWindowAdjustment<T>(
        bundleIdentifier: String?,
        builtInAssistiveTechnologyEnabled: Bool,
        readEnhancedUI: () -> Bool?,
        writeEnhancedUI: (Bool) -> Void,
        adjustment: () throws -> T
    ) rethrows -> T {
        let enhancedUIWasEnabled = (readEnhancedUI() == true)
        if enhancedUIWasEnabled {
            writeEnhancedUI(false)
        }
        let shouldRestore = enhancedUIWasEnabled && shouldRestoreEnhancedUI(
            bundleIdentifier: bundleIdentifier,
            builtInAssistiveTechnologyEnabled: builtInAssistiveTechnologyEnabled
        )
        defer {
            if shouldRestore {
                writeEnhancedUI(true)
            }
        }
        return try adjustment()
    }
}

// MARK: - WindowSnapModule

/// Lightweight Accessibility-based window manager powered by `rxhanson/Rectangle` techniques:
/// - `AXEnhancedUserInterface` temporary disable/restore fix for Chromium (Edge/Chrome/Arc) & Electron (Antigravity/VS Code/Cursor)
/// - `size -> position -> size` cross-display placement + `WindowFrameBounds` best-effort screen clamping
/// - In-memory `WindowHistory` pre-snap frame reconciliation (`restore`, `⌃⌥⌫`) + `almostMaximize` (90%)
public final class WindowSnapModule: ObservableObject, KKModule {
    public let id: String = KKModuleID.windowsnap
    public let name: String = "窗口分屏"
    public let icon: String = "rectangle.split.2x1"

    @Published public private(set) var isRunning: Bool = false
    @Published public private(set) var lastActionStatus: String?

    /// Policy for restoring `AXEnhancedUserInterface` after `size -> position -> size` updates.
    public var enhancedUIPolicy: WindowSnapEnhancedUIPolicy = .disableEnable

    // Rectangle-style in-memory WindowHistory keyed strictly by CGWindowID (bounded LRU)
    private var restoreRects: [CGWindowID: CGRect] = [:]
    private var lastSnappedRects: [CGWindowID: CGRect] = [:]
    private var historyWindowOrder: [CGWindowID] = []
    private static let maxHistoryEntries = 100

    private static let axEnhancedUserInterfaceAttribute = "AXEnhancedUserInterface" as CFString
    private static let axManualAccessibilityAttribute = "AXManualAccessibility" as CFString
    private static let axMessagingTimeoutSeconds: Float = 0.8

    public init() {}

    // MARK: - KKModule Lifecycle

    public func start() {
        publishOnMain {
            self.isRunning = true
        }
    }

    public func stop() {
        publishOnMain {
            self.isRunning = false
            self.restoreRects.removeAll()
            self.lastSnappedRects.removeAll()
            self.historyWindowOrder.removeAll()
        }
    }

    // MARK: - Hotkeys & MCP

    public var hotkeyActions: [KKHotkeyAction] {
        WindowSnapAction.allCases.map { action in
            KKHotkeyAction(
                id: action.hotkeyActionId,
                title: "窗口：\(action.title)",
                defaultKeyCode: action.defaultKeyCode,
                defaultModifiers: action.defaultModifiers,
                handler: { [weak self] in
                    self?.snapTargetWindow(action)
                }
            )
        }
    }

    public var mcpTools: [KKMCPTool] {
        [
            KKMCPTool(
                name: "window_snap",
                description: "调整当前最前台外部应用聚焦窗口的布局位置与大小（支持 Edge/Chrome/Electron 应用分屏与原尺寸还原，需要辅助功能权限）。",
                inputSchema: [
                    "type": "object",
                    "properties": [
                        "action": [
                            "type": "string",
                            "enum": WindowSnapAction.allCases.map { $0.rawValue },
                            "description": "分屏动作：leftHalf, rightHalf, topHalf, bottomHalf, center75, almostMaximize, maximize, restore, nextScreen"
                        ]
                    ],
                    "required": ["action"]
                ],
                isWriteOperation: true,
                handler: { [weak self] args in
                    guard let self else { throw KKError("WindowSnapModule unavailable") }
                    guard let rawAction = args["action"] as? String,
                          let action = WindowSnapAction(rawValue: rawAction) else {
                        let valid = WindowSnapAction.allCases.map(\.rawValue).joined(separator: ", ")
                        throw KKError("无效的 action 参数，可选值：\(valid)", code: -32602)
                    }
                    let resultRect = try await MainActor.run {
                        try self.snapTargetWindowThrowing(action)
                    }
                    return [
                        "status": action == .restore ? "restored" : "snapped",
                        "action": action.rawValue,
                        "frame": [
                            "x": Int(resultRect.origin.x.rounded()),
                            "y": Int(resultRect.origin.y.rounded()),
                            "width": Int(resultRect.size.width.rounded()),
                            "height": Int(resultRect.size.height.rounded())
                        ]
                    ] as [String: Any]
                }
            )
        ]
    }

    // MARK: - Window Snapping Execution

    /// Snaps the active external window: if `kkTool` itself is currently frontmost (e.g. clicking "测试目标窗口"
    /// inside `DashboardWindow`), targets `AppFocusTracker.shared.lastExternalApp` instead of `DashboardWindow`,
    /// and displays a `HUDToast` when Accessibility permission is missing or an error occurs.
    public func snapTargetWindow(_ action: WindowSnapAction) {
        let work = { @MainActor in
            let kkToolWasFrontmost = Self.isKKToolApp(NSWorkspace.shared.frontmostApplication)
            do {
                let outcome = try self.performSnapOnMain(action)
                if kkToolWasFrontmost {
                    NotificationCenter.default.post(
                        name: .kkShowHUD,
                        object: nil,
                        userInfo: [
                            "title": "已将「\(outcome.appName)」设为\(action.title)",
                            "icon": "rectangle.split.2x1",
                            "style": "success"
                        ]
                    )
                }
            } catch {
                self.lastActionStatus = error.localizedDescription
                self.postSnapErrorHUD(error: error)
            }
        }
        if Thread.isMainThread {
            MainActor.assumeIsolated {
                work()
            }
        } else {
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    work()
                }
            }
        }
    }

    @MainActor
    @discardableResult
    public func snapTargetWindowThrowing(_ action: WindowSnapAction) throws -> CGRect {
        try performSnapOnMain(action).rect
    }

    /// Returns the cached pre-snap restore rect for a specific `CGWindowID` (exposed for testing/inspection).
    public func cachedRestoreRect(forWindowID windowID: CGWindowID) -> CGRect? {
        restoreRects[windowID]
    }

    /// Pure `Rectangle`-style restore history reconciliation (`WindowManager.reconcileHistory`):
    /// Preserves the original pre-snap rect across chained snaps (`leftHalf -> rightHalf -> maximize`),
    /// while updating the restore rect whenever the user manually dragged/resized the window externally.
    public static func reconcileRestoreHistory(
        windowID: CGWindowID,
        currentRect: CGRect,
        restoreRects: inout [CGWindowID: CGRect],
        lastSnappedRects: inout [CGWindowID: CGRect]
    ) {
        let lastSnapped = lastSnappedRects[windowID]
        let movedExternally: Bool
        if let lastSnapped {
            movedExternally = !rectsApproximatelyEqual(currentRect, lastSnapped, tolerance: 3.0)
        } else {
            movedExternally = true
        }
        if movedExternally {
            lastSnappedRects.removeValue(forKey: windowID)
        }
        if restoreRects[windowID] == nil || movedExternally {
            restoreRects[windowID] = currentRect
        }
    }

    public static func rectsApproximatelyEqual(_ lhs: CGRect, _ rhs: CGRect, tolerance: CGFloat = 2.0) -> Bool {
        abs(lhs.origin.x - rhs.origin.x) <= tolerance
            && abs(lhs.origin.y - rhs.origin.y) <= tolerance
            && abs(lhs.size.width - rhs.size.width) <= tolerance
            && abs(lhs.size.height - rhs.size.height) <= tolerance
    }

    /// Rectangle's derived window ID fallback (`#640`) when WindowServer omits real `CGWindowID`s.
    public static func deriveWindowID(fromElementHash hash: CFHashCode) -> CGWindowID {
        CGWindowID(0x8000_0000) | (CGWindowID(truncatingIfNeeded: hash) & 0x7FFF_FFFF)
    }

    /// Rectangle's `WindowFrameBounds.constrained`: keeps windows that enforce a large `minimumSize`
    /// completely inside the destination screen's `visibleFrame`.
    public static func constrainFrameToVisibleScreen(_ frame: CGRect, visibleFrame: CGRect) -> CGRect {
        guard !frame.isNull, !frame.isInfinite, !visibleFrame.isNull, !visibleFrame.isInfinite else {
            return frame
        }
        var result = frame
        if result.width <= visibleFrame.width {
            if result.minX < visibleFrame.minX {
                result.origin.x = visibleFrame.minX
            } else if result.maxX > visibleFrame.maxX {
                result.origin.x = visibleFrame.maxX - result.width
            }
        } else {
            result.origin.x = visibleFrame.minX
        }

        if result.height <= visibleFrame.height {
            if result.maxY > visibleFrame.maxY {
                result.origin.y = visibleFrame.maxY - result.height
            }
            if result.minY < visibleFrame.minY {
                result.origin.y = visibleFrame.minY
            }
        } else {
            result.origin.y = visibleFrame.minY
        }
        return result
    }

    @MainActor
    private func performSnapOnMain(_ action: WindowSnapAction) throws -> (rect: CGRect, appName: String) {
        guard AXIsProcessTrusted() else {
            throw KKError("需要辅助功能权限才能调整窗口位置，请在系统设置中授权 kkTools")
        }

        guard let targetApp = resolveTargetExternalApp() else {
            throw KKError("未找到可调整的外部应用窗口，请先打开目标窗口")
        }

        let pid = targetApp.processIdentifier
        let bundleId = targetApp.bundleIdentifier
        let appName = targetApp.localizedName ?? bundleId ?? "外部应用"
        let appElement = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(appElement, Self.axMessagingTimeoutSeconds)

        let windowElement = try focusedOrMainWindow(of: appElement, bundleIdentifier: bundleId)
        AXUIElementSetMessagingTimeout(windowElement, Self.axMessagingTimeoutSeconds)

        if isWindowFullScreen(windowElement) {
            throw KKError("当前窗口处于 macOS 原生全屏空间，无法直接分屏")
        }

        guard let currentRect = readWindowRect(windowElement) else {
            throw KKError("无法读取当前窗口的位置与尺寸")
        }
        let windowID = resolveWindowID(for: windowElement, pid: pid, currentRect: currentRect)

        let screens = Self.quartzScreenGeometries()
        guard !screens.isEmpty else {
            throw KKError("未检测到可用显示器")
        }

        if action == .restore {
            guard let savedRect = restoreRects[windowID] else {
                throw KKError("当前窗口尚无已记录的分屏前原始尺寸")
            }
            let destIdx = Self.bestScreenIndex(for: savedRect, screens: screens)
            let clampedRestore = Self.constrainFrameToVisibleScreen(savedRect, visibleFrame: screens[destIdx].visibleFrame)
            let achieved = try applyWindowRectWithEnhancedUIFix(
                clampedRestore,
                from: currentRect,
                to: windowElement,
                appElement: appElement,
                bundleIdentifier: bundleId,
                destinationVisibleFrame: screens[destIdx].visibleFrame
            )
            lastSnappedRects.removeValue(forKey: windowID)
            self.lastActionStatus = "已还原：\(appName) 原始尺寸"
            return (achieved, appName)
        }

        // Record pre-snap frame before applying layout (preserves original rect across sequential snaps)
        Self.reconcileRestoreHistory(
            windowID: windowID,
            currentRect: currentRect,
            restoreRects: &restoreRects,
            lastSnappedRects: &lastSnappedRects
        )
        touchAndPruneWindowHistory(windowID: windowID)

        guard let target = Self.targetRect(
            for: action,
            currentWindowRect: currentRect,
            screens: screens,
            restoreRect: restoreRects[windowID]
        ) else {
            throw KKError("无法计算目标窗口区域")
        }

        let destIdx = Self.bestScreenIndex(for: target, screens: screens)
        let achieved = try applyWindowRectWithEnhancedUIFix(
            target,
            from: currentRect,
            to: windowElement,
            appElement: appElement,
            bundleIdentifier: bundleId,
            destinationVisibleFrame: screens[destIdx].visibleFrame
        )
        lastSnappedRects[windowID] = achieved
        touchAndPruneWindowHistory(windowID: windowID)
        self.lastActionStatus = "已执行：\(action.title)（\(appName)）"
        return (achieved, appName)
    }

    @MainActor
    private func touchAndPruneWindowHistory(windowID: CGWindowID) {
        if let idx = historyWindowOrder.firstIndex(of: windowID) {
            historyWindowOrder.remove(at: idx)
        }
        historyWindowOrder.append(windowID)
        while historyWindowOrder.count > Self.maxHistoryEntries {
            let evicted = historyWindowOrder.removeFirst()
            restoreRects.removeValue(forKey: evicted)
            lastSnappedRects.removeValue(forKey: evicted)
        }
    }

    @MainActor
    private func resolveTargetExternalApp() -> NSRunningApplication? {
        if let frontApp = NSWorkspace.shared.frontmostApplication,
           !frontApp.isTerminated,
           !Self.isKKToolApp(frontApp),
           !Self.isIgnoredSystemApp(frontApp) {
            return frontApp
        }

        if let tracked = AppFocusTracker.shared.lastExternalApp,
           !tracked.isTerminated,
           !Self.isKKToolApp(tracked),
           !Self.isIgnoredSystemApp(tracked) {
            return tracked
        }

        // Fallback: find topmost visible standard window owned by an external regular app
        let ownPID = ProcessInfo.processInfo.processIdentifier
        if let windowList = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] {
            for info in windowList {
                let layer = (info[kCGWindowLayer as String] as? Int) ?? -1
                guard layer == 0,
                      let ownerPID = (info[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value,
                      ownerPID > 0,
                      ownerPID != ownPID,
                      let candidate = NSRunningApplication(processIdentifier: ownerPID),
                      !candidate.isTerminated,
                      candidate.activationPolicy == .regular,
                      !Self.isKKToolApp(candidate),
                      !Self.isIgnoredSystemApp(candidate) else {
                    continue
                }
                return candidate
            }
        }
        return nil
    }

    private static func isKKToolApp(_ app: NSRunningApplication?) -> Bool {
        guard let app else { return false }
        if app.processIdentifier == ProcessInfo.processInfo.processIdentifier {
            return true
        }
        let ownBundle = Bundle.main.bundleIdentifier ?? "com.kang.kktool"
        if let bid = app.bundleIdentifier, (bid == ownBundle || bid == "com.kang.kktool" || bid == "com.kang.kktool.findersync") {
            return true
        }
        return false
    }

    private static func isIgnoredSystemApp(_ app: NSRunningApplication) -> Bool {
        if let bid = app.bundleIdentifier,
           (bid == "com.apple.loginwindow" || bid == "com.apple.ScreenSaver.Engine") {
            return true
        }
        return false
    }

    private func postSnapErrorHUD(error: Error) {
        let userInfo: [String: Any]
        if !AXIsProcessTrusted() {
            userInfo = [
                "title": "需要辅助功能权限才能分屏",
                "subtitle": "请在系统设置 → 辅助功能中授权 kkTools",
                "icon": "hand.raised.fill",
                "style": "warning"
            ]
        } else {
            userInfo = [
                "title": error.localizedDescription,
                "icon": "exclamationmark.triangle.fill",
                "style": "warning"
            ]
        }
        publishOnMain {
            NotificationCenter.default.post(name: .kkShowHUD, object: nil, userInfo: userInfo)
        }
    }

    // MARK: - Pure Coordinate & Geometry Helpers

    /// Convert a Cocoa bottom-left `NSRect` into Quartz top-left `CGRect` using primary screen's height.
    public static func cocoaToQuartz(_ rect: NSRect, primaryScreenHeight: CGFloat) -> CGRect {
        let qy = primaryScreenHeight - (rect.origin.y + rect.size.height)
        return CGRect(x: rect.origin.x, y: qy, width: rect.size.width, height: rect.size.height)
    }

    /// Snapshot all active `NSScreen` frames & visibleFrames converted into Quartz top-left coordinates.
    public static func quartzScreenGeometries() -> [(frame: CGRect, visibleFrame: CGRect)] {
        let allScreens = NSScreen.screens
        guard let primary = allScreens.first else { return [] }
        let primaryHeight = primary.frame.height
        return allScreens.map { screen in
            (
                frame: cocoaToQuartz(screen.frame, primaryScreenHeight: primaryHeight),
                visibleFrame: cocoaToQuartz(screen.visibleFrame, primaryScreenHeight: primaryHeight)
            )
        }
    }

    /// Select the target screen index by **largest intersection area** (`currentWindowRect.intersection(s.frame)`),
    /// falling back to closest center distance so multi-monitor step dead-zones never teleport windows.
    public static func bestScreenIndex(
        for currentWindowRect: CGRect,
        screens: [(frame: CGRect, visibleFrame: CGRect)]
    ) -> Int {
        guard !screens.isEmpty else { return 0 }

        var bestIndex: Int?
        var bestArea: CGFloat = 0
        for (idx, screen) in screens.enumerated() {
            let inter = currentWindowRect.intersection(screen.frame)
            if !inter.isNull && !inter.isEmpty {
                let area = inter.width * inter.height
                if area > bestArea {
                    bestArea = area
                    bestIndex = idx
                }
            }
        }
        if let matched = bestIndex {
            return matched
        }

        let center = CGPoint(x: currentWindowRect.midX, y: currentWindowRect.midY)
        var closestIdx = 0
        var minDistSq = CGFloat.greatestFiniteMagnitude
        for (idx, screen) in screens.enumerated() {
            let dx = center.x - screen.frame.midX
            let dy = center.y - screen.frame.midY
            let distSq = dx * dx + dy * dy
            if distSq < minDistSq {
                minDistSq = distSq
                closestIdx = idx
            }
        }
        return closestIdx
    }

    /// Pure geometry calculator for every `WindowSnapAction` in Quartz top-left coordinates.
    public static func targetRect(
        for action: WindowSnapAction,
        currentWindowRect: CGRect,
        screens: [(frame: CGRect, visibleFrame: CGRect)],
        restoreRect: CGRect? = nil
    ) -> CGRect? {
        guard !screens.isEmpty else { return nil }

        let currentIndex = bestScreenIndex(for: currentWindowRect, screens: screens)
        let visible = screens[currentIndex].visibleFrame

        switch action {
        case .leftHalf:
            let w = floor(visible.width / 2.0)
            return CGRect(x: visible.minX, y: visible.minY, width: w, height: visible.height)

        case .rightHalf:
            let w = floor(visible.width / 2.0)
            return CGRect(x: visible.minX + w, y: visible.minY, width: visible.width - w, height: visible.height)

        case .topHalf:
            let h = floor(visible.height / 2.0)
            return CGRect(x: visible.minX, y: visible.minY, width: visible.width, height: h)

        case .bottomHalf:
            let h = floor(visible.height / 2.0)
            return CGRect(x: visible.minX, y: visible.minY + h, width: visible.width, height: visible.height - h)

        case .center75:
            let w = floor(visible.width * 0.75)
            let h = floor(visible.height * 0.75)
            let x = visible.minX + floor((visible.width - w) / 2.0)
            let y = visible.minY + floor((visible.height - h) / 2.0)
            return CGRect(x: x, y: y, width: w, height: h)

        case .almostMaximize:
            // Absorbed from Rectangle's `AlmostMaximizeCalculation.swift` (90% centered)
            let w = round(visible.width * 0.90)
            let h = round(visible.height * 0.90)
            let x = visible.minX + round((visible.width - w) / 2.0)
            let y = visible.minY + round((visible.height - h) / 2.0)
            return CGRect(x: x, y: y, width: w, height: h)

        case .maximize:
            return visible

        case .restore:
            guard let restoreRect else { return nil }
            let destIdx = bestScreenIndex(for: restoreRect, screens: screens)
            return constrainFrameToVisibleScreen(restoreRect, visibleFrame: screens[destIdx].visibleFrame)

        case .nextScreen:
            guard screens.count > 1 else { return visible }
            let nextIndex = (currentIndex + 1) % screens.count
            let nextVisible = screens[nextIndex].visibleFrame
            let targetW = min(currentWindowRect.width, nextVisible.width)
            let targetH = min(currentWindowRect.height, nextVisible.height)
            let x = nextVisible.minX + floor((nextVisible.width - targetW) / 2.0)
            let y = nextVisible.minY + floor((nextVisible.height - targetH) / 2.0)
            return CGRect(x: x, y: y, width: targetW, height: targetH)
        }
    }

    // MARK: - AXUIElement & Rectangle Workaround Helpers

    private func resolveWindowID(for windowElement: AXUIElement, pid: pid_t, currentRect: CGRect) -> CGWindowID {
        var wid: CGWindowID = 0
        if _AXUIElementGetWindow(windowElement, &wid) == .success, wid != 0 {
            return wid
        }
        if let windowList = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] {
            for info in windowList {
                guard let ownerPID = (info[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value,
                      ownerPID == pid,
                      let winNum = (info[kCGWindowNumber as String] as? NSNumber)?.uint32Value,
                      winNum != 0 else {
                    continue
                }
                if let boundsDict = info[kCGWindowBounds as String] as? NSDictionary,
                   let bounds = CGRect(dictionaryRepresentation: boundsDict),
                   Self.rectsApproximatelyEqual(bounds, currentRect, tolerance: 4.0) {
                    return winNum
                }
            }
        }
        return Self.deriveWindowID(fromElementHash: CFHash(windowElement))
    }

    private func focusedOrMainWindow(of appElement: AXUIElement, bundleIdentifier: String?) throws -> AXUIElement {
        if let found = findUsableWindow(of: appElement) {
            return found
        }

        // Electron apps (VS Code, Cursor, Antigravity, Obsidian) sometimes lazily initialize their AX window tree
        // until `AXManualAccessibility` is hinted on the application element.
        if WindowSnapEnhancedUIPolicy.isKnownElectronApp(bundleIdentifier: bundleIdentifier) {
            _ = AXUIElementSetAttributeValue(appElement, Self.axManualAccessibilityAttribute, kCFBooleanTrue)
            if let foundAfterHint = findUsableWindow(of: appElement) {
                return foundAfterHint
            }
        }

        throw KKError("当前应用没有可调整的聚焦窗口")
    }

    private func findUsableWindow(of appElement: AXUIElement) -> AXUIElement? {
        AXUIElementSetMessagingTimeout(appElement, Self.axMessagingTimeoutSeconds)
        for attr in [kAXFocusedWindowAttribute, kAXMainWindowAttribute] {
            var value: CFTypeRef?
            let err = AXUIElementCopyAttributeValue(appElement, attr as CFString, &value)
            if err == .success, let ref = value, CFGetTypeID(ref) == AXUIElementGetTypeID() {
                let win = unsafeBitCast(ref, to: AXUIElement.self)
                AXUIElementSetMessagingTimeout(win, Self.axMessagingTimeoutSeconds)
                if !isWindowMinimized(win) && !isSheetOrSystemDialog(win) {
                    return win
                }
            }
        }

        // Fallback when target app is currently inactive behind kkTool's DashboardWindow
        var windowsRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(appElement, kAXWindowsAttribute as CFString, &windowsRef) == .success,
           let windows = windowsRef as? [AXUIElement] {
            for win in windows {
                AXUIElementSetMessagingTimeout(win, Self.axMessagingTimeoutSeconds)
            }
            for win in windows {
                if !isWindowMinimized(win) && !isSheetOrSystemDialog(win) && isStandardWindow(win) {
                    return win
                }
            }
            if let firstUnminimized = windows.first(where: { !isWindowMinimized($0) && !isSheetOrSystemDialog($0) }) {
                return firstUnminimized
            }
        }
        return nil
    }

    private func isWindowMinimized(_ window: AXUIElement) -> Bool {
        var minRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(window, kAXMinimizedAttribute as CFString, &minRef) == .success,
           let minimized = minRef as? Bool {
            return minimized
        }
        return false
    }

    private func isSheetOrSystemDialog(_ window: AXUIElement) -> Bool {
        var roleRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(window, kAXRoleAttribute as CFString, &roleRef) == .success,
           let role = roleRef as? String,
           role == (kAXSheetRole as String) {
            return true
        }
        var subroleRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(window, kAXSubroleAttribute as CFString, &subroleRef) == .success,
           let subrole = subroleRef as? String,
           subrole == (kAXSystemDialogSubrole as String) {
            return true
        }
        return false
    }

    private func isWindowFullScreen(_ window: AXUIElement) -> Bool {
        AXUIElementSetMessagingTimeout(window, Self.axMessagingTimeoutSeconds)
        var fsButtonRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(window, kAXFullScreenButtonAttribute as CFString, &fsButtonRef) == .success,
           let ref = fsButtonRef,
           CFGetTypeID(ref) == AXUIElementGetTypeID() {
            let button = unsafeBitCast(ref, to: AXUIElement.self)
            AXUIElementSetMessagingTimeout(button, Self.axMessagingTimeoutSeconds)
            var subroleRef: CFTypeRef?
            if AXUIElementCopyAttributeValue(button, kAXSubroleAttribute as CFString, &subroleRef) == .success,
               let subrole = subroleRef as? String {
                return subrole == (kAXZoomButtonSubrole as String)
            }
        }
        return false
    }

    private func isStandardWindow(_ window: AXUIElement) -> Bool {
        var subroleRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(window, kAXSubroleAttribute as CFString, &subroleRef) == .success,
           let subrole = subroleRef as? String {
            return subrole == (kAXStandardWindowSubrole as String)
        }
        return true
    }

    private func isWindowResizable(_ window: AXUIElement) -> Bool {
        var settable = DarwinBoolean(false)
        if AXUIElementIsAttributeSettable(window, kAXSizeAttribute as CFString, &settable) == .success {
            return settable.boolValue
        }
        return true
    }

    private func readEnhancedUserInterface(of appElement: AXUIElement) -> Bool? {
        var valRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(appElement, Self.axEnhancedUserInterfaceAttribute, &valRef) == .success,
              let enabled = valRef as? Bool else {
            return nil
        }
        return enabled
    }

    private func writeEnhancedUserInterface(_ enabled: Bool, to appElement: AXUIElement) {
        let cfBool: CFBoolean = enabled ? kCFBooleanTrue : kCFBooleanFalse
        _ = AXUIElementSetAttributeValue(appElement, Self.axEnhancedUserInterfaceAttribute, cfBool)
    }

    private func readWindowRect(_ window: AXUIElement) -> CGRect? {
        var posRef: CFTypeRef?
        var sizeRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(window, kAXPositionAttribute as CFString, &posRef) == .success,
              AXUIElementCopyAttributeValue(window, kAXSizeAttribute as CFString, &sizeRef) == .success,
              let pRef = posRef, CFGetTypeID(pRef) == AXValueGetTypeID(),
              let sRef = sizeRef, CFGetTypeID(sRef) == AXValueGetTypeID() else {
            return nil
        }

        let posAX = unsafeBitCast(pRef, to: AXValue.self)
        let sizeAX = unsafeBitCast(sRef, to: AXValue.self)
        var point = CGPoint.zero
        var size = CGSize.zero
        guard AXValueGetType(posAX) == .cgPoint,
              AXValueGetType(sizeAX) == .cgSize,
              AXValueGetValue(posAX, .cgPoint, &point),
              AXValueGetValue(sizeAX, .cgSize, &size) else {
            return nil
        }
        return CGRect(origin: point, size: size)
    }

    /// Absorbed from `rxhanson/Rectangle` (`AccessibilityElement.setFrame` + `EnhancedUI` + `BestEffortWindowMover`):
    /// 1. Reads `AXEnhancedUserInterface` on `appElement`; if `true`, temporarily sets it to `false` so
    ///    Chromium (Edge, Chrome, Arc) & Electron (Antigravity, Cursor, VS Code) never reject or mis-size AX writes.
    /// 2. Applies `size -> position -> size` (releasing current-display/Dock clamping on cross-monitor moves,
    ///    including 2560×1410 landscape -> 1030×1920 vertical displays).
    /// 3. Reads back the achieved frame and runs `constrainFrameToVisibleScreen` if `minimumSize` pushed an edge off-screen.
    /// 4. Restores `AXEnhancedUserInterface` per `enhancedUIPolicy`.
    private func applyWindowRectWithEnhancedUIFix(
        _ rect: CGRect,
        from currentRect: CGRect,
        to window: AXUIElement,
        appElement: AXUIElement,
        bundleIdentifier: String?,
        destinationVisibleFrame: CGRect
    ) throws -> CGRect {
        let assistiveEnabled = NSWorkspace.shared.isVoiceOverEnabled || NSWorkspace.shared.isSwitchControlEnabled
        return try enhancedUIPolicy.performWindowAdjustment(
            bundleIdentifier: bundleIdentifier,
            builtInAssistiveTechnologyEnabled: assistiveEnabled,
            readEnhancedUI: { self.readEnhancedUserInterface(of: appElement) },
            writeEnhancedUI: { self.writeEnhancedUserInterface($0, to: appElement) },
            adjustment: {
                var pos = rect.origin
                var size = rect.size

                guard let posVal = AXValueCreate(.cgPoint, &pos),
                      let sizeVal = AXValueCreate(.cgSize, &size) else {
                    throw KKError("构造窗口几何参数失败")
                }

                let resizable = isWindowResizable(window)
                if resizable {
                    // Rectangle's canonical `size -> position -> size` sequence (+ final position verify):
                    // 1) `size` shrinks width if needed before moving across displays or toward Dock edges
                    // 2) `position` moves window onto the target display/origin
                    // 3) `size` expands height/width to the full target display bounds (e.g. 1920pt vertical monitor)
                    let sizeErr1 = AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, sizeVal)
                    let posErr1 = AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, posVal)
                    let sizeErr2 = AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, sizeVal)

                    if posErr1 != .success && sizeErr1 != .success && sizeErr2 != .success {
                        throw KKError("目标窗口不支持调整位置或大小")
                    }

                    // Cross-display / minimum-size settlement (`BestEffortWindowMover` from Rectangle)
                    if let afterFirstPass = readWindowRect(window) {
                        if !Self.rectsApproximatelyEqual(afterFirstPass, rect, tolerance: 2.0) {
                            _ = AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, posVal)
                            _ = AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, sizeVal)
                        }
                        if let settled = readWindowRect(window) {
                            let constrained = Self.constrainFrameToVisibleScreen(settled, visibleFrame: destinationVisibleFrame)
                            if !Self.rectsApproximatelyEqual(settled, constrained, tolerance: 1.0) {
                                var clampedOrigin = constrained.origin
                                if let clampedPosVal = AXValueCreate(.cgPoint, &clampedOrigin) {
                                    _ = AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, clampedPosVal)
                                }
                                return readWindowRect(window) ?? constrained
                            }
                            return settled
                        }
                    }
                    return rect
                } else {
                    // Fixed-size window (`FixedSizeWindowMover` from Rectangle): center/clamp position without failing on size
                    let centeredX = rect.minX + floor((rect.width - currentRect.width) / 2.0)
                    let centeredY = rect.minY + floor((rect.height - currentRect.height) / 2.0)
                    let fixedTarget = Self.constrainFrameToVisibleScreen(
                        CGRect(origin: CGPoint(x: centeredX, y: centeredY), size: currentRect.size),
                        visibleFrame: destinationVisibleFrame
                    )
                    var fixedOrigin = fixedTarget.origin
                    guard let fixedPosVal = AXValueCreate(.cgPoint, &fixedOrigin) else {
                        throw KKError("构造窗口位置参数失败")
                    }
                    let posErr = AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, fixedPosVal)
                    if posErr != .success {
                        throw KKError("目标窗口不支持移动位置")
                    }
                    return readWindowRect(window) ?? fixedTarget
                }
            }
        )
    }

    private func publishOnMain(_ block: @escaping () -> Void) {
        if Thread.isMainThread {
            block()
        } else {
            DispatchQueue.main.async(execute: block)
        }
    }
}
