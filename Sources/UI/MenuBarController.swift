import AppKit
import Carbon
import Combine
import SwiftUI

// MARK: - Menu Bar Metric Presentation & Formatting

public struct MenuBarMetricValues: Sendable {
    public var activeSeconds: Int?
    public var rxBytesPerSec: Double?
    public var txBytesPerSec: Double?
    public var cpuTempC: Double?
    public var gpuTempC: Double?
    public var extDriveTempC: Double?
    public var fanRPM: Int?
    public var caffeinateActive: Bool
    public var caffeinateRemainingSeconds: Int?
    public var standLockCountdownText: String?

    public init(
        activeSeconds: Int? = nil,
        rxBytesPerSec: Double? = nil,
        txBytesPerSec: Double? = nil,
        cpuTempC: Double? = nil,
        gpuTempC: Double? = nil,
        extDriveTempC: Double? = nil,
        fanRPM: Int? = nil,
        caffeinateActive: Bool = false,
        caffeinateRemainingSeconds: Int? = nil,
        standLockCountdownText: String? = nil
    ) {
        self.activeSeconds = activeSeconds
        self.rxBytesPerSec = rxBytesPerSec
        self.txBytesPerSec = txBytesPerSec
        self.cpuTempC = cpuTempC
        self.gpuTempC = gpuTempC
        self.extDriveTempC = extDriveTempC
        self.fanRPM = fanRPM
        self.caffeinateActive = caffeinateActive
        self.caffeinateRemainingSeconds = caffeinateRemainingSeconds
        self.standLockCountdownText = standLockCountdownText
    }

    public static let samplePreview = MenuBarMetricValues(
        activeSeconds: 2 * 3600 + 15 * 60,
        rxBytesPerSec: 1.2 * 1_048_576,
        txBytesPerSec: 0.3 * 1_048_576,
        cpuTempC: 52,
        gpuTempC: 46,
        extDriveTempC: 38,
        fanRPM: 1200,
        caffeinateActive: true,
        caffeinateRemainingSeconds: 45 * 60,
        standLockCountdownText: "32m"
    )
}

public struct MenuBarRenderedSegment: Equatable, Sendable {
    public let id: String
    public let symbolName: String
    public let text: String
}

public enum MenuBarFormatter {
    public static func displayName(for metricID: String) -> String {
        switch metricID {
        case MenuBarMetricID.activeTime: return "今日活跃时长"
        case MenuBarMetricID.netSpeed: return "实时网速"
        case MenuBarMetricID.cpuTemp: return "CPU 温度"
        case MenuBarMetricID.gpuTemp: return "GPU 温度"
        case MenuBarMetricID.extDriveTemp: return "外置硬盘温度"
        case MenuBarMetricID.fanRPM: return "风扇转速"
        case MenuBarMetricID.caffeinate: return "防休眠状态"
        case MenuBarMetricID.standlock: return "久坐倒计时"
        default: return metricID
        }
    }

    public static func subtitle(for metricID: String) -> String {
        switch metricID {
        case MenuBarMetricID.activeTime: return "例如 2h 15m 或 2:15"
        case MenuBarMetricID.netSpeed: return "例如 ↓1.2M ↑0.3M"
        case MenuBarMetricID.cpuTemp: return "例如 52 °C 或 52°"
        case MenuBarMetricID.gpuTemp: return "例如 46 °C 或 46°"
        case MenuBarMetricID.extDriveTemp: return "无外置硬盘时自动隐藏"
        case MenuBarMetricID.fanRPM: return "无风扇机型自动隐藏"
        case MenuBarMetricID.caffeinate: return "仅在防休眠开启时显示"
        case MenuBarMetricID.standlock: return "例如 32m 或 休息 1:45"
        default: return ""
        }
    }

    public static func symbolName(for metricID: String) -> String {
        switch metricID {
        case MenuBarMetricID.activeTime: return "clock"
        case MenuBarMetricID.netSpeed: return "arrow.up.arrow.down"
        case MenuBarMetricID.cpuTemp: return "cpu"
        case MenuBarMetricID.gpuTemp: return "sparkles"
        case MenuBarMetricID.extDriveTemp: return "externaldrive"
        case MenuBarMetricID.fanRPM: return "fan"
        case MenuBarMetricID.caffeinate: return "cup.and.saucer.fill"
        case MenuBarMetricID.standlock: return "figure.stand"
        default: return "circle"
        }
    }

    public static func renderSegments(
        config rawConfig: MenuBarConfig,
        values: MenuBarMetricValues
    ) -> [MenuBarRenderedSegment] {
        let config = rawConfig.normalized()
        let compact = config.compactFormat
        let enabledTempCount = [
            MenuBarMetricID.cpuTemp,
            MenuBarMetricID.gpuTemp,
            MenuBarMetricID.extDriveTemp
        ].filter { config.isEnabled($0) }.count
        let needTempLabel = enabledTempCount > 1 && !config.showIconsInMetrics

        var segments: [MenuBarRenderedSegment] = []

        for item in config.items where item.enabled {
            let symbol = symbolName(for: item.id)
            switch item.id {
            case MenuBarMetricID.activeTime:
                guard let seconds = values.activeSeconds else { continue }
                let text = formatDuration(seconds, compact: compact)
                segments.append(MenuBarRenderedSegment(id: item.id, symbolName: symbol, text: text))

            case MenuBarMetricID.netSpeed:
                guard let rx = values.rxBytesPerSec, let tx = values.txBytesPerSec else { continue }
                let text = formatNetSpeed(rx: rx, tx: tx, compact: compact)
                segments.append(MenuBarRenderedSegment(id: item.id, symbolName: symbol, text: text))

            case MenuBarMetricID.cpuTemp:
                guard let temp = values.cpuTempC else { continue }
                let raw = formatTemp(temp, compact: compact)
                let text = needTempLabel ? (compact ? "C\(raw)" : "CPU \(raw)") : raw
                segments.append(MenuBarRenderedSegment(id: item.id, symbolName: symbol, text: text))

            case MenuBarMetricID.gpuTemp:
                guard let temp = values.gpuTempC else { continue }
                let raw = formatTemp(temp, compact: compact)
                let text = needTempLabel ? (compact ? "G\(raw)" : "GPU \(raw)") : raw
                segments.append(MenuBarRenderedSegment(id: item.id, symbolName: symbol, text: text))

            case MenuBarMetricID.extDriveTemp:
                guard let temp = values.extDriveTempC else { continue }
                let raw = formatTemp(temp, compact: compact)
                let text = needTempLabel ? (compact ? "D\(raw)" : "盘 \(raw)") : raw
                segments.append(MenuBarRenderedSegment(id: item.id, symbolName: symbol, text: text))

            case MenuBarMetricID.fanRPM:
                guard let rpm = values.fanRPM else { continue }
                let text = formatRPM(rpm, compact: compact)
                segments.append(MenuBarRenderedSegment(id: item.id, symbolName: symbol, text: text))

            case MenuBarMetricID.caffeinate:
                guard values.caffeinateActive else { continue }
                let text: String
                if let rem = values.caffeinateRemainingSeconds {
                    text = compact ? KKFormat.countdown(rem) : "防休眠 \(KKFormat.countdown(rem))"
                } else {
                    text = compact ? "常亮" : "防休眠"
                }
                segments.append(MenuBarRenderedSegment(id: item.id, symbolName: symbol, text: text))

            case MenuBarMetricID.standlock:
                guard let countdown = values.standLockCountdownText, !countdown.isEmpty else { continue }
                segments.append(MenuBarRenderedSegment(id: item.id, symbolName: symbol, text: countdown))

            default:
                continue
            }
        }

        return segments
    }

    public static func renderPlainText(config: MenuBarConfig, values: MenuBarMetricValues) -> String {
        renderSegments(config: config, values: values)
            .map(\.text)
            .joined(separator: config.normalized().separator)
    }

    private static func formatDuration(_ seconds: Int, compact: Bool) -> String {
        let clamped = max(0, seconds)
        let hours = clamped / 3600
        let minutes = (clamped % 3600) / 60
        if compact {
            if hours > 0 {
                return String(format: "%d:%02d", hours, minutes)
            }
            return "\(minutes)m"
        }
        return KKFormat.durationCompact(clamped)
    }

    private static func formatTemp(_ celsius: Double, compact: Bool) -> String {
        let rounded = Int(celsius.rounded())
        return compact ? "\(rounded)°" : "\(rounded) °C"
    }

    private static func formatRPM(_ rpm: Int, compact: Bool) -> String {
        let clamped = max(0, rpm)
        if compact {
            if clamped >= 1000 {
                return String(format: "%.1fk", Double(clamped) / 1000.0)
            }
            return "\(clamped)"
        }
        return "\(clamped) RPM"
    }

    private static func formatNetSpeed(rx: Double, tx: Double, compact: Bool) -> String {
        let down = shortRate(rx)
        let up = shortRate(tx)
        if compact {
            if tx < 10_240 && rx >= 10_240 {
                return "↓\(down)"
            }
            if rx < 10_240 && tx >= 10_240 {
                return "↑\(up)"
            }
            return "↓\(down)↑\(up)"
        }
        return "↓\(down) ↑\(up)"
    }

    private static func shortRate(_ bytesPerSec: Double) -> String {
        let value = max(0, bytesPerSec)
        if value >= 1_073_741_824 {
            return String(format: "%.1fG", value / 1_073_741_824)
        }
        if value >= 1_048_576 {
            return String(format: "%.1fM", value / 1_048_576)
        }
        if value >= 1_024 {
            return String(format: "%.0fK", value / 1_024)
        }
        return "0K"
    }
}

// MARK: - Frameless Floating Menu Bar Panel (Zero Top Clipping / Zero Corner Bleed / 0% Idle GPU)

private final class MenuBarFloatingPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

@MainActor
public final class MenuBarController: NSObject, NSWindowDelegate {
    private let statusItem: NSStatusItem
    private var panel: MenuBarFloatingPanel?
    private var hostingController: KKGlassHostingController<MenuBarPanelContentView>?
    private var currentVisibleFrame: NSRect = NSRect(x: 0, y: 0, width: 1440, height: 875)
    private var currentPanelWidth: CGFloat = 336
    private var globalClickMonitor: Any?
    private var localKeyMonitor: Any?
    private var isClosingPanel = false

    private var updateTimer: Timer?
    private var cancellables: Set<AnyCancellable> = []
    private var cachedMonogramIcon: NSImage?

    private let onOpenDashboard: (DashboardSection?) -> Void
    private let onOpenMenuBarSettings: () -> Void
    private let onToggleClipboardPanel: () -> Void
    private let onQuit: () -> Void

    public var isPanelVisible: Bool {
        panel?.isVisible ?? false
    }

    public var panelFrame: NSRect? {
        panel?.frame
    }

    public init(
        onOpenDashboard: @escaping (DashboardSection?) -> Void,
        onOpenMenuBarSettings: (() -> Void)? = nil,
        onToggleClipboardPanel: @escaping () -> Void,
        onQuit: @escaping () -> Void
    ) {
        self.onOpenDashboard = onOpenDashboard
        self.onOpenMenuBarSettings = onOpenMenuBarSettings ?? { onOpenDashboard(.settings) }
        self.onToggleClipboardPanel = onToggleClipboardPanel
        self.onQuit = onQuit
        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        self.statusItem.autosaveName = "com.kang.kktool.menubar.main"
        super.init()

        configureStatusButton()
        observeSettingsAndState()
        refreshStatusItemTitle()
        startStatusTimer()
    }

    deinit {
        updateTimer?.invalidate()
        if let monitor = globalClickMonitor {
            NSEvent.removeMonitor(monitor)
        }
        if let monitor = localKeyMonitor {
            NSEvent.removeMonitor(monitor)
        }
    }

    // MARK: - Status Item Setup & Live Rendering

    private func configureStatusButton() {
        guard let button = statusItem.button else { return }
        button.target = self
        button.action = #selector(handleStatusButtonClick(_:))
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        applyStatusIcon(config: SettingsStore.shared.menuBarConfig)
    }

    private func observeSettingsAndState() {
        syncThermalMenuBarRequirements(config: SettingsStore.shared.menuBarConfig)

        SettingsStore.shared.$menuBarConfig
            .receive(on: RunLoop.main)
            .sink { [weak self] config in
                self?.syncThermalMenuBarRequirements(config: config)
                self?.refreshStatusItemTitle()
            }
            .store(in: &cancellables)

        ModuleRegistry.shared.$runningModuleIDs
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.syncThermalMenuBarRequirements(config: SettingsStore.shared.menuBarConfig)
                self?.refreshStatusItemTitle()
            }
            .store(in: &cancellables)

        if let caff = ModuleRegistry.shared.module(ofType: CaffeinateModule.self) {
            caff.$isActive
                .receive(on: RunLoop.main)
                .sink { [weak self] _ in
                    self?.refreshStatusItemTitle()
                }
                .store(in: &cancellables)
        }

        if let standLock = ModuleRegistry.shared.module(ofType: StandLockModule.self) {
            Publishers.MergeMany([
                standLock.$secondsUntilNextBreak.map { _ in () }.eraseToAnyPublisher(),
                standLock.$breakRemainingSeconds.map { _ in () }.eraseToAnyPublisher(),
                standLock.$isBreakActive.map { _ in () }.eraseToAnyPublisher(),
                standLock.$isPaused.map { _ in () }.eraseToAnyPublisher(),
                standLock.$isDeferredByCall.map { _ in () }.eraseToAnyPublisher(),
                standLock.$isOutsideScheduleWindow.map { _ in () }.eraseToAnyPublisher()
            ])
            .map { [weak standLock] _ in standLock?.menuBarCountdownText ?? "" }
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.refreshStatusItemTitle()
            }
            .store(in: &cancellables)
        }
    }

    private func syncThermalMenuBarRequirements(config: MenuBarConfig) {
        let normalized = config.normalized()
        if let thermal = ModuleRegistry.shared.module(ofType: ThermalFanModule.self) {
            thermal.setMenuBarNeedsThermal(
                smc: normalized.needsThermalMetrics,
                externalDrives: normalized.needsExternalDriveMetric
            )
        }
    }

    private func startStatusTimer() {
        updateTimer?.invalidate()
        let timer = Timer(timeInterval: 3.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refreshStatusItemTitle()
            }
        }
        timer.tolerance = 0.6
        RunLoop.main.add(timer, forMode: .common)
        updateTimer = timer
    }

    private func makeMonogramIcon() -> NSImage {
        if let cached = cachedMonogramIcon {
            return cached
        }
        let size = NSSize(width: 18, height: 16)
        let image = NSImage(size: size, flipped: false) { rect in
            let inset = rect.insetBy(dx: 0.75, dy: 0.75)
            let path = NSBezierPath(roundedRect: inset, xRadius: 3.5, yRadius: 3.5)
            path.lineWidth = 1.25
            NSColor.labelColor.setStroke()
            path.stroke()

            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 9.5, weight: .bold),
                .foregroundColor: NSColor.labelColor
            ]
            let str = NSAttributedString(string: "kk", attributes: attrs)
            let strSize = str.size()
            let origin = NSPoint(
                x: (rect.width - strSize.width) / 2.0,
                y: (rect.height - strSize.height) / 2.0 + 0.25
            )
            str.draw(at: origin)
            return true
        }
        image.isTemplate = true
        cachedMonogramIcon = image
        return image
    }

    private func applyStatusIcon(config: MenuBarConfig) {
        guard let button = statusItem.button else { return }
        let normalized = config.normalized()
        if !normalized.showAppIcon || normalized.iconStyle == "hidden" {
            button.image = nil
            button.imagePosition = .noImage
            return
        }

        if normalized.iconStyle == "sfSymbol",
           let symbol = NSImage(systemSymbolName: "square.grid.2x2", accessibilityDescription: "kkTools") {
            symbol.isTemplate = true
            button.image = symbol
            button.imagePosition = .imageLeading
            return
        }

        button.image = makeMonogramIcon()
        button.imagePosition = .imageLeading
    }

    public func refreshStatusItemTitle() {
        guard let button = statusItem.button else { return }
        let config = SettingsStore.shared.menuBarConfig.normalized()
        applyStatusIcon(config: config)

        let values = collectLiveMetricValues(for: config)
        let segments = MenuBarFormatter.renderSegments(config: config, values: values)

        let font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        let textAttrs: [NSAttributedString.Key: Any] = [.font: font]

        if segments.isEmpty {
            if button.image == nil {
                // Keep a compact clickable label if user hid both icon and all visible metrics
                button.attributedTitle = NSAttributedString(string: "kk", attributes: textAttrs)
            } else {
                button.title = ""
                button.attributedTitle = NSAttributedString(string: "")
            }
            return
        }

        let composed = NSMutableAttributedString()
        if button.image != nil {
            composed.append(NSAttributedString(string: " ", attributes: textAttrs))
        }

        let symbolConfig = NSImage.SymbolConfiguration(pointSize: 11, weight: .medium)
        for (idx, seg) in segments.enumerated() {
            if idx > 0 {
                composed.append(NSAttributedString(string: config.separator, attributes: textAttrs))
            }
            if config.showIconsInMetrics,
               let rawSymbol = NSImage(systemSymbolName: seg.symbolName, accessibilityDescription: nil)?
                .withSymbolConfiguration(symbolConfig) {
                rawSymbol.isTemplate = true
                let attachment = NSTextAttachment()
                attachment.image = rawSymbol
                let yOffset = (font.capHeight - rawSymbol.size.height) / 2.0 - 0.5
                attachment.bounds = NSRect(
                    x: 0,
                    y: yOffset,
                    width: rawSymbol.size.width,
                    height: rawSymbol.size.height
                )
                composed.append(NSAttributedString(attachment: attachment))
                composed.append(NSAttributedString(string: " ", attributes: textAttrs))
            }
            composed.append(NSAttributedString(string: seg.text, attributes: textAttrs))
        }

        button.attributedTitle = composed
    }

    private func collectLiveMetricValues(for config: MenuBarConfig) -> MenuBarMetricValues {
        let registry = ModuleRegistry.shared
        var values = MenuBarMetricValues()

        if config.isEnabled(MenuBarMetricID.activeTime),
           let usage = registry.module(ofType: UsageTrackerModule.self),
           usage.isRunning {
            values.activeSeconds = Int(usage.todayActiveSeconds)
        }

        if config.isEnabled(MenuBarMetricID.netSpeed),
           let net = registry.module(ofType: NetPortsModule.self),
           net.isRunning {
            values.rxBytesPerSec = net.rxBytesPerSec
            values.txBytesPerSec = net.txBytesPerSec
        }

        // Only access thermal/external drive metrics if user enabled at least one thermal metric
        if config.needsThermalMetrics,
           let thermal = registry.module(ofType: ThermalFanModule.self),
           thermal.isRunning {
            if config.isEnabled(MenuBarMetricID.cpuTemp) {
                values.cpuTempC = thermal.cpuAvgTemp
            }
            if config.isEnabled(MenuBarMetricID.gpuTemp) {
                values.gpuTempC = thermal.gpuTemp
            }
            if config.isEnabled(MenuBarMetricID.extDriveTemp) {
                values.extDriveTempC = thermal.maxExternalDriveTemp ?? thermal.externalDrives.compactMap(\.temperatureC).first
            }
            if config.isEnabled(MenuBarMetricID.fanRPM),
               thermal.hasFans,
               let fan = thermal.fans.first {
                values.fanRPM = fan.actualRPM
            }
        }

        if config.isEnabled(MenuBarMetricID.caffeinate),
           let caff = registry.module(ofType: CaffeinateModule.self),
           caff.isRunning {
            values.caffeinateActive = caff.isActive
            values.caffeinateRemainingSeconds = caff.remainingSeconds
        }

        if config.isEnabled(MenuBarMetricID.standlock),
           let standLock = registry.module(ofType: StandLockModule.self),
           standLock.isRunning {
            values.standLockCountdownText = standLock.menuBarCountdownText
        }

        return values
    }

    // MARK: - Left & Right Click Dispatch

    @objc private func handleStatusButtonClick(_ sender: AnyObject?) {
        let event = NSApp.currentEvent
        let isRightClick = event?.type == .rightMouseUp
            || (event?.type == .leftMouseUp && event?.modifierFlags.contains(.control) == true)

        if isRightClick {
            closePanel()
            showRightClickMenu()
            return
        }

        togglePanel()
    }

    // MARK: - Right-Click Native NSMenu (All 11 Modules + Quick Settings)

    public func buildRightClickMenu() -> NSMenu {
        let menu = NSMenu(title: "kkTools")
        menu.autoenablesItems = false

        let header = NSMenuItem(title: "kkTools 模块开关", action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)

        let registry = ModuleRegistry.shared
        for mod in registry.modules {
            let item = NSMenuItem(
                title: mod.name,
                action: #selector(handleToggleModuleMenuItem(_:)),
                keyEquivalent: ""
            )
            item.target = self
            item.representedObject = mod.id
            item.state = registry.isModuleEnabled(mod.id) ? .on : .off
            item.isEnabled = true
            menu.addItem(item)
        }

        menu.addItem(.separator())

        let customizeItem = NSMenuItem(
            title: "自定义菜单栏显示…",
            action: #selector(handleOpenMenuBarSettingsMenuItem(_:)),
            keyEquivalent: ""
        )
        customizeItem.target = self
        menu.addItem(customizeItem)

        let dashboardItem = NSMenuItem(
            title: "打开主面板",
            action: #selector(handleOpenDashboardMenuItem(_:)),
            keyEquivalent: ""
        )
        dashboardItem.target = self
        menu.addItem(dashboardItem)

        let mcpItem = NSMenuItem(
            title: "MCP 服务",
            action: #selector(handleToggleMCPMenuItem(_:)),
            keyEquivalent: ""
        )
        mcpItem.target = self
        mcpItem.state = SettingsStore.shared.mcpEnabled ? .on : .off
        menu.addItem(mcpItem)

        let updateTitle: String
        if let avail = AppUpdater.shared.availableRelease {
            updateTitle = "发现新版本 v\(avail.version)…"
        } else {
            updateTitle = "检查更新…"
        }
        let updateItem = NSMenuItem(
            title: updateTitle,
            action: #selector(handleCheckUpdatesMenuItem(_:)),
            keyEquivalent: ""
        )
        updateItem.target = self
        menu.addItem(updateItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(
            title: "退出 kkTools",
            action: #selector(handleQuitMenuItem(_:)),
            keyEquivalent: "q"
        )
        quitItem.target = self
        menu.addItem(quitItem)

        return menu
    }

    private func showRightClickMenu() {
        guard let button = statusItem.button else { return }
        let menu = buildRightClickMenu()
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.height + 4), in: button)
    }

    @objc private func handleToggleModuleMenuItem(_ sender: NSMenuItem) {
        guard let moduleID = sender.representedObject as? String else { return }
        let registry = ModuleRegistry.shared
        let nextEnabled = !registry.isModuleEnabled(moduleID)
        registry.setModuleEnabled(moduleID, enabled: nextEnabled)
        refreshStatusItemTitle()
        if let mod = registry.module(id: moduleID) {
            HUDToast.shared.show(
                nextEnabled ? "已启用 \(mod.name)" : "已停用 \(mod.name)",
                style: .info
            )
        }
    }

    @objc private func handleOpenMenuBarSettingsMenuItem(_ sender: NSMenuItem) {
        DispatchQueue.main.async { [weak self] in
            self?.onOpenMenuBarSettings()
        }
    }

    @objc private func handleOpenDashboardMenuItem(_ sender: NSMenuItem) {
        DispatchQueue.main.async { [weak self] in
            self?.onOpenDashboard(nil)
        }
    }

    @objc private func handleCheckUpdatesMenuItem(_ sender: NSMenuItem) {
        DispatchQueue.main.async { [weak self] in
            self?.onOpenDashboard(.settings)
            AppUpdater.shared.checkForUpdates(manual: true)
        }
    }

    @objc private func handleToggleMCPMenuItem(_ sender: NSMenuItem) {
        let nextEnabled = !SettingsStore.shared.mcpEnabled
        SettingsStore.shared.mcpEnabled = nextEnabled
        ModuleRegistry.shared.syncMCPServer()
        HUDToast.shared.show(
            nextEnabled ? "MCP 服务已开启" : "MCP 服务已关闭",
            style: .info
        )
    }

    @objc private func handleQuitMenuItem(_ sender: NSMenuItem) {
        onQuit()
    }

    // MARK: - Left-Click Floating NSPanel Lifecycle

    public func togglePanel() {
        if isPanelVisible {
            closePanel()
        } else {
            openPanel()
        }
    }

    public func openPanel() {
        guard let button = statusItem.button else { return }

        if panel != nil {
            closePanel()
        }
        isClosingPanel = false

        // Refresh today's usage & thermal telemetry lazily on panel open
        ModuleRegistry.shared.module(ofType: UsageTrackerModule.self)?.refreshTodayPublishedStats()
        if let thermal = ModuleRegistry.shared.module(ofType: ThermalFanModule.self), thermal.isRunning {
            thermal.refreshNow()
        }

        let cornerRadius: CGFloat = KKSpace.radiusFloatingPanel
        let panelWidth: CGFloat = 336
        let rootView = MenuBarPanelContentView(
            panelWidth: panelWidth,
            onRequestClose: { [weak self] in
                self?.closePanel()
            },
            onRequestActionAfterClose: { [weak self] action in
                self?.closePanel()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.14) {
                    action()
                }
            },
            onOpenDashboard: { [weak self] section in
                self?.closePanel()
                DispatchQueue.main.async {
                    self?.onOpenDashboard(section)
                }
            },
            onToggleClipboardPanel: { [weak self] in
                self?.closePanel()
                DispatchQueue.main.async {
                    self?.onToggleClipboardPanel()
                }
            },
            onQuit: { [weak self] in
                self?.closePanel()
                DispatchQueue.main.async {
                    self?.onQuit()
                }
            },
            onPreferredHeightChange: { [weak self] newHeight in
                self?.updatePanelHeight(newHeight)
            }
        )

        let controller = KKGlassHostingController(
            rootView: rootView,
            cornerRadius: cornerRadius,
            style: .regular,
            isInteractive: false,
            fallbackMaterial: .popover
        )
        _ = controller.view

        // Synchronously measure exact intrinsic SwiftUI height BEFORE creating/positioning the panel
        let buttonScreenFrame = resolvedStatusButtonScreenFrame(button)
        let targetScreen = resolvedScreen(for: buttonScreenFrame)
        let visibleFrame = targetScreen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 875)
        currentVisibleFrame = visibleFrame
        currentPanelWidth = panelWidth

        let maxHeight = max(240, visibleFrame.height - 24)
        let measuredHeight = ceil(controller.fittingSize.height)
        let panelHeight = min(max(measuredHeight, 120), maxHeight)

        let frame = computeAnchoredPanelFrame(
            size: NSSize(width: panelWidth, height: panelHeight),
            buttonScreenFrame: buttonScreenFrame,
            visibleFrame: visibleFrame
        )

        let newPanel = MenuBarFloatingPanel(
            contentRect: frame,
            styleMask: [.nonactivatingPanel, .borderless],
            backing: .buffered,
            defer: false
        )
        newPanel.level = .popUpMenu
        newPanel.isReleasedWhenClosed = false
        newPanel.backgroundColor = .clear
        newPanel.isOpaque = false
        newPanel.hasShadow = true
        newPanel.hidesOnDeactivate = false
        newPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        newPanel.contentViewController = controller
        newPanel.setFrame(frame, display: true)
        newPanel.delegate = self

        panel = newPanel
        hostingController = controller

        NSApp.activate(ignoringOtherApps: true)
        newPanel.makeKeyAndOrderFront(nil)
        newPanel.invalidateShadow()
        installDismissMonitors()
    }

    private func updatePanelHeight(_ preferredHeight: CGFloat) {
        guard let activePanel = panel, !isClosingPanel, preferredHeight > 1 else { return }
        let maxHeight = max(240, currentVisibleFrame.height - 24)
        let clampedHeight = min(max(ceil(preferredHeight), 120), maxHeight)
        guard abs(activePanel.frame.height - clampedHeight) >= 1.5 else { return }
        let topY = activePanel.frame.maxY
        let edgeMargin: CGFloat = 8.0
        let newY = max(currentVisibleFrame.minY + edgeMargin, round(topY - clampedHeight))
        let updatedFrame = NSRect(
            x: activePanel.frame.origin.x,
            y: newY,
            width: currentPanelWidth,
            height: clampedHeight
        )
        activePanel.setFrame(updatedFrame, display: true)
        activePanel.invalidateShadow()
    }

    /// Safely hides immediately and defers view/panel teardown to the next run-loop tick
    /// to prevent `objc_release` over-release crashes inside SwiftUI button action autorelease pools.
    public func closePanel() {
        removeDismissMonitors()
        guard let existingPanel = panel, !isClosingPanel else { return }
        isClosingPanel = true

        existingPanel.delegate = nil
        existingPanel.orderOut(nil)

        let retainedHosting = hostingController
        panel = nil
        hostingController = nil

        DispatchQueue.main.async { [weak self] in
            existingPanel.contentViewController = nil
            existingPanel.contentView = nil
            _ = retainedHosting
            self?.isClosingPanel = false
        }
    }

    public func windowDidResignKey(_ notification: Notification) {
        closePanel()
    }

    private func installDismissMonitors() {
        removeDismissMonitors()

        globalClickMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown]
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, let activePanel = self.panel, activePanel.isVisible else { return }
                let mouseLoc = NSEvent.mouseLocation
                if activePanel.frame.contains(mouseLoc) {
                    return
                }
                if let buttonFrame = self.statusItem.button?.window?.frame,
                   buttonFrame.contains(mouseLoc) {
                    return
                }
                self.closePanel()
            }
        }

        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if Int(event.keyCode) == kVK_Escape {
                self?.closePanel()
                return nil
            }
            return event
        }
    }

    private func removeDismissMonitors() {
        if let monitor = globalClickMonitor {
            NSEvent.removeMonitor(monitor)
            globalClickMonitor = nil
        }
        if let monitor = localKeyMonitor {
            NSEvent.removeMonitor(monitor)
            localKeyMonitor = nil
        }
    }

    private func resolvedStatusButtonScreenFrame(_ button: NSStatusBarButton) -> NSRect {
        if let window = button.window {
            let buttonInWindow = button.convert(button.bounds, to: nil)
            let screenRect = window.convertToScreen(buttonInWindow)
            if screenRect.width > 0 && screenRect.height > 0 {
                return screenRect
            }
            return window.frame
        }
        let mouse = NSEvent.mouseLocation
        let fallbackScreen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        let vis = fallbackScreen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 875)
        return NSRect(x: vis.maxX - 180, y: vis.maxY, width: 44, height: 24)
    }

    private func resolvedScreen(for rect: NSRect) -> NSScreen? {
        if let exact = statusItem.button?.window?.screen {
            return exact
        }
        let center = NSPoint(x: rect.midX, y: rect.midY)
        if let match = NSScreen.screens.first(where: { $0.frame.contains(center) }) {
            return match
        }
        return NSScreen.screens.first(where: { $0.frame.intersects(rect) }) ?? NSScreen.main
    }

    private func computeAnchoredPanelFrame(
        size: NSSize,
        buttonScreenFrame: NSRect,
        visibleFrame: NSRect
    ) -> NSRect {
        // Strictly anchor top edge 6pt BELOW both the status item and the menu bar boundary
        let gap: CGFloat = 6.0
        let edgeMargin: CGFloat = 8.0
        let topLimit = min(buttonScreenFrame.minY, visibleFrame.maxY) - gap
        let rawY = topLimit - size.height
        let clampedY = max(visibleFrame.minY + edgeMargin, min(rawY, visibleFrame.maxY - size.height - gap))

        let rawX = buttonScreenFrame.midX - size.width / 2.0
        let clampedX = max(visibleFrame.minX + edgeMargin, min(rawX, visibleFrame.maxX - size.width - edgeMargin))

        return NSRect(
            x: round(clampedX),
            y: round(clampedY),
            width: size.width,
            height: size.height
        )
    }
}

// MARK: - Floating Menu Bar Panel SwiftUI Content

private struct MenuBarQuickActionSpec: Identifiable {
    let id: String
    let title: String
    let icon: String
    let action: () -> Void
}

private struct MenuBarPanelContentView: View {
    @ObservedObject private var registry = ModuleRegistry.shared
    @ObservedObject private var mcpServer = MCPServer.shared

    let panelWidth: CGFloat
    let onRequestClose: () -> Void
    let onRequestActionAfterClose: (@escaping () -> Void) -> Void
    let onOpenDashboard: (DashboardSection?) -> Void
    let onToggleClipboardPanel: () -> Void
    let onQuit: () -> Void
    let onPreferredHeightChange: (CGFloat) -> Void

    private var hiderModule: MenuBarHiderModule? {
        guard let mod = registry.module(ofType: MenuBarHiderModule.self),
              registry.isModuleEnabled(mod.id) else { return nil }
        return mod
    }

    private var usageModule: UsageTrackerModule? {
        guard let mod = registry.module(ofType: UsageTrackerModule.self),
              registry.isModuleEnabled(mod.id) else { return nil }
        return mod
    }

    private var caffeinateModule: CaffeinateModule? {
        guard let mod = registry.module(ofType: CaffeinateModule.self),
              registry.isModuleEnabled(mod.id) else { return nil }
        return mod
    }

    private var captureModule: CaptureModule? {
        guard let mod = registry.module(ofType: CaptureModule.self),
              registry.isModuleEnabled(mod.id) else { return nil }
        return mod
    }

    private var clipboardModule: ClipboardModule? {
        guard let mod = registry.module(ofType: ClipboardModule.self),
              registry.isModuleEnabled(mod.id) else { return nil }
        return mod
    }

    private var wolModule: WakeOnLANModule? {
        guard let mod = registry.module(ofType: WakeOnLANModule.self),
              registry.isModuleEnabled(mod.id) else { return nil }
        return mod
    }

    private var thermalModule: ThermalFanModule? {
        guard let mod = registry.module(ofType: ThermalFanModule.self),
              registry.isModuleEnabled(mod.id),
              mod.isRunning else { return nil }
        return mod
    }

    private var standLockModule: StandLockModule? {
        guard let mod = registry.module(ofType: StandLockModule.self),
              registry.isModuleEnabled(mod.id) else { return nil }
        return mod
    }

    private var wallpaperModule: WallpaperModule? {
        guard let mod = registry.module(ofType: WallpaperModule.self),
              registry.isModuleEnabled(mod.id) else { return nil }
        return mod
    }

    private var quickShortcutsModule: QuickShortcutsModule? {
        guard let mod = registry.module(ofType: QuickShortcutsModule.self),
              registry.isModuleEnabled(mod.id) else { return nil }
        return mod
    }

    private var enabledQuickActions: [MenuBarQuickActionSpec] {
        var list: [MenuBarQuickActionSpec] = []
        if let cap = captureModule {
            list.append(MenuBarQuickActionSpec(id: "capture.region", title: "截图", icon: "viewfinder") {
                onRequestActionAfterClose { cap.startRegionCapture() }
            })
            list.append(MenuBarQuickActionSpec(id: "capture.ocr", title: "OCR", icon: "text.viewfinder") {
                onRequestActionAfterClose { cap.startOCRCapture() }
            })
            list.append(MenuBarQuickActionSpec(id: "capture.qr", title: "扫码", icon: "qrcode.viewfinder") {
                onRequestActionAfterClose { cap.startQRCapture() }
            })
            list.append(MenuBarQuickActionSpec(id: "capture.color", title: "取色", icon: "eyedropper") {
                onRequestActionAfterClose { cap.startColorPicker() }
            })
        }
        if clipboardModule != nil {
            list.append(MenuBarQuickActionSpec(id: "clipboard", title: "剪贴板", icon: "doc.on.clipboard") {
                onToggleClipboardPanel()
            })
        }
        if let wol = wolModule {
            list.append(MenuBarQuickActionSpec(id: "wol", title: "唤醒", icon: "power") {
                if !wol.devices.isEmpty {
                    _ = wol.wakeDefaultDevice()
                    onRequestClose()
                } else {
                    onOpenDashboard(.wol)
                }
            })
        }
        if let wp = wallpaperModule {
            list.append(MenuBarQuickActionSpec(id: "wallpaper", title: "换壁纸", icon: "photo.on.rectangle.angled") {
                wp.applyRandomWallpaper()
                onRequestClose()
            })
        }
        if let qs = quickShortcutsModule {
            list.append(MenuBarQuickActionSpec(id: "quick_shortcuts", title: "先导键", icon: "command.square") {
                onRequestActionAfterClose { qs.showLeaderOverlay() }
            })
        }
        return list
    }

    private func quickActionColumns(for count: Int) -> [GridItem] {
        let colCount: Int
        switch count {
        case 7...:
            colCount = 4
        case 5...6:
            colCount = 3
        case 4:
            colCount = 4
        default:
            colCount = max(1, count)
        }
        return Array(repeating: GridItem(.flexible(), spacing: 6), count: colCount)
    }

    var body: some View {
        let actions = enabledQuickActions

        VStack(alignment: .leading, spacing: KKSpace.platterSpacing) {
            // Header
            HStack(spacing: KKSpace.sm) {
                Text("kkTools")
                    .font(KKFont.section)
                    .foregroundStyle(KKTheme.textPrimary)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)

                if mcpServer.lastError != nil {
                    KKStateBadge("MCP 异常", tone: .danger, showDot: true)
                } else if mcpServer.isRunning {
                    HStack(spacing: 4) {
                        KKStatusDot(.online, size: 6)
                        Text(verbatim: "MCP :\(mcpServer.port)")
                            .font(KKFont.metaNumeric)
                            .foregroundStyle(KKTheme.textSecondary)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                    }
                    .fixedSize(horizontal: true, vertical: false)
                }

                Spacer(minLength: KKSpace.xs)

                KKGlassControlGroup(spacing: 6) {
                    HStack(spacing: 6) {
                        if let hider = hiderModule {
                            MenuBarHiderQuickPill(module: hider)
                        }
                        Button {
                            onOpenDashboard(.settings)
                        } label: {
                            Image(systemName: "gearshape")
                                .font(.system(size: 11.5, weight: .medium))
                                .frame(width: 14, height: 14)
                        }
                        .buttonStyle(KKGlassCapsuleButtonStyle(isSelected: false, horizontalPadding: 7, verticalPadding: 4))
                        .fixedSize(horizontal: true, vertical: false)
                        .help("打开设置与 MCP")
                        .accessibilityLabel("打开设置")
                    }
                    .fixedSize(horizontal: true, vertical: false)
                }
                .fixedSize(horizontal: true, vertical: false)
            }
            .padding(.horizontal, 2)

            // Today's Usage Summary Platter
            if let usage = usageModule {
                KKGlassPlatter(cornerRadius: KKSpace.radiusGroup, padding: 10) {
                    MenuBarUsageSection(module: usage) {
                        onOpenDashboard(.usage)
                    }
                }
            }

            // Caffeinate Quick Control Platter (collapsed inline when inactive)
            if let caff = caffeinateModule {
                KKGlassPlatter(cornerRadius: KKSpace.radiusGroup, padding: 10) {
                    MenuBarCaffeinateSection(module: caff)
                }
            }

            // StandLock Quick Control Platter (single-line compact)
            if let standLock = standLockModule {
                KKGlassPlatter(cornerRadius: KKSpace.radiusGroup, padding: 10) {
                    MenuBarStandLockSection(
                        module: standLock,
                        onOpenStandLock: { onOpenDashboard(.standlock) },
                        onStartBreakNow: {
                            onRequestActionAfterClose { standLock.startBreakNow() }
                        }
                    )
                }
            }

            // Quick Actions Grid Platter (adaptive columns — zero orphan gap)
            if !actions.isEmpty {
                KKGlassPlatter(cornerRadius: KKSpace.radiusGroup, padding: 10) {
                    VStack(alignment: .leading, spacing: KKSpace.sm) {
                        Text("快捷操作")
                            .font(KKFont.metaMedium)
                            .foregroundStyle(KKTheme.textSecondary)
                            .lineLimit(1)

                        LazyVGrid(
                            columns: quickActionColumns(for: actions.count),
                            spacing: 6
                        ) {
                            ForEach(actions) { spec in
                                MenuBarQuickActionTile(
                                    title: spec.title,
                                    icon: spec.icon,
                                    action: spec.action
                                )
                            }
                        }
                    }
                }
            } else if usageModule == nil && caffeinateModule == nil && standLockModule == nil && thermalModule == nil {
                KKGlassPlatter(cornerRadius: KKSpace.radiusGroup, padding: 10) {
                    HStack(spacing: KKSpace.sm) {
                        Text("所有快捷模块已停用")
                            .font(KKFont.meta)
                            .foregroundStyle(KKTheme.textSecondary)
                            .lineLimit(1)
                        Spacer()
                        Button("模块开关…") {
                            onOpenDashboard(.settings)
                        }
                        .buttonStyle(KKSecondaryButtonStyle())
                        .controlSize(.small)
                    }
                }
            }

            // Thermal Quick Glance + 5-Mode Switcher Platter
            if let thermal = thermalModule {
                KKGlassPlatter(cornerRadius: KKSpace.radiusGroup, padding: 10) {
                    MenuBarThermalSection(module: thermal) {
                        onOpenDashboard(.thermal)
                    }
                }
            }

            // Clean Symmetric Footer
            KKGlassControlGroup(spacing: KKSpace.sm) {
                HStack(spacing: KKSpace.sm) {
                    Button {
                        onOpenDashboard(nil)
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "macwindow")
                                .font(.system(size: 11, weight: .medium))
                            Text("打开主面板")
                                .lineLimit(1)
                        }
                    }
                    .buttonStyle(KKSecondaryButtonStyle())
                    .controlSize(.small)

                    Spacer()

                    Button {
                        onQuit()
                    } label: {
                        Text("退出")
                            .lineLimit(1)
                    }
                    .buttonStyle(KKSecondaryButtonStyle())
                    .controlSize(.small)
                }
            }
            .padding(.horizontal, 2)
        }
        .padding(KKSpace.md)
        .frame(width: panelWidth)
        .fixedSize(horizontal: false, vertical: true)
        .background(
            GeometryReader { geo in
                Color.clear
                    .onChange(of: geo.size.height) { _, newHeight in
                        onPreferredHeightChange(newHeight)
                    }
            }
        )
    }
}

private struct MenuBarQuickActionTile: View {
    let title: String
    let icon: String
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Text(title)
        }
        .buttonStyle(MenuBarTileButtonStyle(icon: icon, title: title, isHovered: isHovered))
        .onHover { hovering in
            isHovered = hovering
        }
    }
}

private struct MenuBarTileButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    let icon: String
    let title: String
    let isHovered: Bool

    private var tileRadius: CGFloat {
        KKSpace.concentricRadius(outer: KKSpace.radiusGroup, inset: 4)
    }

    func makeBody(configuration: Configuration) -> some View {
        let activeHighlight = configuration.isPressed || isHovered
        let shape = RoundedRectangle(cornerRadius: tileRadius, style: .continuous)
        let baseFill: Color = reduceTransparency
            ? KKTheme.surfaceBackground
            : KKTheme.glassPlatterFill

        return VStack(spacing: 4) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .regular))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(activeHighlight ? KKTheme.accent : KKTheme.textPrimary)
            Text(title)
                .font(KKFont.metaMedium)
                .foregroundStyle(activeHighlight ? KKTheme.textPrimary : KKTheme.textSecondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 7)
        .padding(.horizontal, 2)
        .background(
            shape.fill(
                configuration.isPressed
                    ? KKTheme.accent.opacity(0.20)
                    : (isHovered ? KKTheme.glassPlatterHover : baseFill)
            )
        )
        .overlay(
            shape.strokeBorder(
                activeHighlight ? KKTheme.accent.opacity(0.40) : KKTheme.glassPlatterBorder,
                lineWidth: 0.75
            )
        )
        .contentShape(shape)
    }
}

private struct MenuBarUsageSection: View {
    @ObservedObject var module: UsageTrackerModule
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("今日净活跃")
                        .font(KKFont.meta)
                        .foregroundStyle(KKTheme.textSecondary)
                        .lineLimit(1)
                    Text(KKFormat.durationZH(Int(module.todayActiveSeconds)))
                        .font(KKFont.titleNumeric)
                        .foregroundStyle(KKTheme.textPrimary)
                        .lineLimit(1)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text("媒体观看")
                        .font(KKFont.meta)
                        .foregroundStyle(KKTheme.textSecondary)
                        .lineLimit(1)
                    Text(KKFormat.durationZH(Int(module.todayMediaSeconds)))
                        .font(KKFont.bodyMediumNumeric)
                        .foregroundStyle(KKTheme.textSecondary)
                        .lineLimit(1)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

@MainActor
private enum CaffeinatePresetSelectionMemory {
    static var lastChosenPreset: CaffeinateDuration?
}

private struct MenuBarCaffeinateSection: View {
    @ObservedObject var module: CaffeinateModule
    @State private var chosenPreset: CaffeinateDuration? = CaffeinatePresetSelectionMemory.lastChosenPreset
    @State private var isExpanded: Bool = false

    private var showsPresets: Bool {
        module.isActive || isExpanded
    }

    var body: some View {
        VStack(alignment: .leading, spacing: KKSpace.sm) {
            HStack(spacing: KKSpace.xs) {
                Button {
                    isExpanded.toggle()
                } label: {
                    HStack(spacing: KKSpace.xs) {
                        Image(systemName: module.isActive ? "cup.and.saucer.fill" : "cup.and.saucer")
                            .font(.system(size: 12, weight: .medium))
                            .symbolRenderingMode(.hierarchical)
                            .foregroundStyle(module.isActive ? KKTheme.accent : KKTheme.textSecondary)
                        Text("防休眠")
                            .font(KKFont.bodyMedium)
                            .foregroundStyle(KKTheme.textPrimary)
                            .lineLimit(1)
                        if module.isActive {
                            KKStateBadge(
                                module.remainingSeconds.map { KKFormat.countdown($0) } ?? "常亮",
                                tone: .accent,
                                showDot: true
                            )
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                Spacer(minLength: KKSpace.xs)

                if !showsPresets {
                    Button {
                        isExpanded = true
                    } label: {
                        HStack(spacing: 3) {
                            Text("定时")
                                .lineLimit(1)
                            Image(systemName: "chevron.down")
                                .font(.system(size: 9, weight: .semibold))
                        }
                    }
                    .buttonStyle(KKGlassCapsuleButtonStyle(isSelected: false, horizontalPadding: 8, verticalPadding: 3))
                    .help("展开时长选项")
                }

                Toggle(
                    "",
                    isOn: Binding(
                        get: { module.isActive },
                        set: { enabled in
                            if enabled {
                                CaffeinatePresetSelectionMemory.lastChosenPreset = .hour1
                                chosenPreset = .hour1
                                isExpanded = true
                                module.activate(preset: .hour1, preventDisplaySleep: true)
                            } else {
                                CaffeinatePresetSelectionMemory.lastChosenPreset = nil
                                chosenPreset = nil
                                isExpanded = false
                                module.deactivate()
                            }
                        }
                    )
                )
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
            }

            if showsPresets {
                KKGlassControlGroup(spacing: KKSpace.xs) {
                    HStack(spacing: KKSpace.xs) {
                        presetButton("30 分钟", preset: .minutes30)
                        presetButton("1 小时", preset: .hour1)
                        presetButton("永久", preset: .indefinite)
                    }
                }
            }
        }
    }

    private func isPresetActive(_ preset: CaffeinateDuration) -> Bool {
        guard module.isActive else { return false }
        if module.remainingSeconds == nil {
            return preset == .indefinite
        }
        if let chosenPreset, chosenPreset != .indefinite {
            return chosenPreset == preset
        }
        let rem = module.remainingSeconds ?? 0
        return rem <= 1800 ? (preset == .minutes30) : (preset == .hour1)
    }

    private func presetButton(_ title: String, preset: CaffeinateDuration) -> some View {
        Button(title) {
            CaffeinatePresetSelectionMemory.lastChosenPreset = preset
            chosenPreset = preset
            isExpanded = true
            module.activate(preset: preset, preventDisplaySleep: true)
            HUDToast.shared.show("防休眠已开启（\(title)）", style: .info)
        }
        .buttonStyle(KKEqualWidthSecondaryButtonStyle(isHighlighted: isPresetActive(preset), verticalPadding: 4))
    }
}

private struct MenuBarStandLockSection: View {
    @ObservedObject var module: StandLockModule
    let onOpenStandLock: () -> Void
    let onStartBreakNow: () -> Void

    private var badgeTone: KKStateBadge.Tone {
        if module.isBreakActive { return .accent }
        if module.isDeferredByCall { return .warning }
        return .neutral
    }

    var body: some View {
        HStack(spacing: KKSpace.xs) {
            Button(action: onOpenStandLock) {
                HStack(spacing: KKSpace.xs) {
                    Image(systemName: "figure.stand")
                        .font(.system(size: 12, weight: .medium))
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(module.isBreakActive ? KKTheme.accent : KKTheme.textSecondary)
                    Text("久坐提醒")
                        .font(KKFont.bodyMedium)
                        .foregroundStyle(KKTheme.textPrimary)
                        .lineLimit(1)
                    KKStateBadge(
                        module.menuBarCountdownText,
                        tone: badgeTone,
                        showDot: module.isBreakActive || module.isDeferredByCall
                    )
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Spacer(minLength: 4)

            KKGlassControlGroup(spacing: 4) {
                HStack(spacing: 4) {
                    if module.isBreakActive {
                        Button {
                            module.endBreakEarly(skipped: true)
                        } label: {
                            Text("跳过")
                                .lineLimit(1)
                        }
                        .buttonStyle(KKSecondaryButtonStyle())
                        .controlSize(.small)
                    } else {
                        Button {
                            onStartBreakNow()
                        } label: {
                            Text("休息")
                                .lineLimit(1)
                        }
                        .buttonStyle(KKSecondaryButtonStyle())
                        .controlSize(.small)

                        Button {
                            module.snooze(minutes: 5)
                            HUDToast.shared.show("久坐提醒已推迟 5 分钟", style: .info)
                        } label: {
                            Text("推迟")
                                .lineLimit(1)
                        }
                        .buttonStyle(KKSecondaryButtonStyle())
                        .controlSize(.small)
                    }
                }
            }
        }
    }
}

private struct MenuBarThermalSection: View {
    @ObservedObject var module: ThermalFanModule
    let onTap: () -> Void

    @State private var draftRPM: Double = 1200
    @State private var isDraggingSlider: Bool = false
    @State private var showSavedCheck: Bool = false

    private var fanMinRPM: Double {
        Double(max(800, module.fans.first?.minRPM ?? 1000))
    }

    private var fanMaxRPM: Double {
        let low = fanMinRPM
        return Double(max(Int(low) + 500, module.fans.first?.maxRPM ?? 4900))
    }

    private var liveDisplayedRPM: Int {
        guard let fan = module.fans.first else { return 0 }
        if module.activeMode == .constant && fan.targetRPM > 0 {
            return fan.targetRPM
        }
        return fan.actualRPM
    }

    private func snappedRPM(_ value: Double) -> Double {
        let rounded = (value / 100.0).rounded() * 100.0
        return min(max(rounded, fanMinRPM), fanMaxRPM)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: KKSpace.sm) {
            Button(action: onTap) {
                HStack(spacing: 4) {
                    Text("温控")
                        .font(KKFont.metaMedium)
                        .foregroundStyle(KKTheme.textSecondary)
                        .lineLimit(1)

                    if module.hasFans {
                        Text("· \(module.safetyOverrideActive ? "高温强冷" : module.activeMode.displayName)")
                            .font(KKFont.metaMedium)
                            .foregroundStyle(
                                module.safetyOverrideActive
                                    ? KKTheme.statusDanger
                                    : (module.activeMode == .auto ? KKTheme.textSecondary : KKTheme.accent)
                            )
                            .lineLimit(1)
                    }

                    Spacer(minLength: 4)

                    if let smooth = module.curveSmoothedTempC ?? module.compositeTemp ?? module.cpuAvgTemp {
                        Text("控温 \(KKFormat.temperature(smooth))")
                            .font(KKFont.metaMediumNumeric)
                            .foregroundStyle(KKTheme.textPrimary)
                            .lineLimit(1)
                    } else {
                        Text("CPU -- °C")
                            .font(KKFont.metaNumeric)
                            .foregroundStyle(KKTheme.textTertiary)
                            .lineLimit(1)
                    }

                    if let ext = module.externalDrives.compactMap(\.temperatureC).first {
                        Text("· 盘 \(KKFormat.temperature(ext))")
                            .font(KKFont.metaNumeric)
                            .foregroundStyle(KKTheme.textSecondary)
                            .lineLimit(1)
                    } else if let rawCPU = module.cpuAvgTemp {
                        Text("· CPU \(KKFormat.temperature(rawCPU))")
                            .font(KKFont.metaNumeric)
                            .foregroundStyle(KKTheme.textSecondary)
                            .lineLimit(1)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            // 5-mode quick switcher + smooth tick-free release-to-apply speed slider
            if module.hasFans {
                KKGlassControlGroup(spacing: 4) {
                    HStack(spacing: 4) {
                        fanQuickPill(
                            "省心",
                            isActive: module.activeMode == .smartSilent
                        ) {
                            module.activateSmartSilentMode()
                        }

                        fanQuickPill(
                            "自动",
                            isActive: module.activeMode == .auto
                        ) {
                            module.setFanAuto()
                        }

                        fanQuickPill(
                            "静音",
                            isActive: module.activeMode == .constant && module.activePreset == .quiet
                        ) {
                            module.applyPreset(.quiet)
                        }

                        fanQuickPill(
                            "均衡",
                            isActive: module.activeMode == .constant && module.activePreset == .balanced
                        ) {
                            module.applyPreset(.balanced)
                        }

                        fanQuickPill(
                            "曲线",
                            isActive: module.activeMode == .sensorCurve
                        ) {
                            module.activateCurveMode()
                        }
                    }
                }

                // Tick-free smooth slider: snaps to 100 RPM in Binding.set & onEditingChanged, commits ONLY on mouse-up
                HStack(spacing: KKSpace.xs) {
                    Image(systemName: "fan")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(
                            isDraggingSlider || module.activeMode == .constant
                                ? KKTheme.accent
                                : KKTheme.textTertiary
                        )
                        .frame(width: 14)

                    Slider(
                        value: Binding(
                            get: {
                                if isDraggingSlider {
                                    return min(max(draftRPM, fanMinRPM), fanMaxRPM)
                                }
                                return min(max(Double(liveDisplayedRPM), fanMinRPM), fanMaxRPM)
                            },
                            set: { newVal in
                                draftRPM = snappedRPM(newVal)
                            }
                        ),
                        in: fanMinRPM...fanMaxRPM,
                        onEditingChanged: { editing in
                            if editing {
                                if !isDraggingSlider {
                                    draftRPM = snappedRPM(Double(liveDisplayedRPM))
                                }
                                isDraggingSlider = true
                                showSavedCheck = false
                            } else if isDraggingSlider {
                                isDraggingSlider = false
                                let snapped = snappedRPM(draftRPM)
                                let clamped = Int(snapped.rounded())
                                draftRPM = Double(clamped)
                                module.setFanManual(rpm: clamped)
                                showSavedCheck = true
                                Task { @MainActor in
                                    try? await Task.sleep(nanoseconds: 1_400_000_000)
                                    showSavedCheck = false
                                }
                            }
                        }
                    )
                    .controlSize(.small)
                    .disabled(module.isApplyingFanChange)
                    .help("拖动预览目标转速，松手后立即应用")

                    Group {
                        if isDraggingSlider {
                            Text(verbatim: "松手 \(Int(draftRPM.rounded()))")
                                .font(KKFont.metaMediumNumeric)
                                .foregroundStyle(KKTheme.accent)
                        } else if showSavedCheck {
                            HStack(spacing: 2) {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 9, weight: .bold))
                                Text(verbatim: "\(Int(draftRPM.rounded())) RPM")
                                    .font(KKFont.metaMediumNumeric)
                            }
                            .foregroundStyle(KKTheme.accent)
                        } else if let fan = module.fans.first {
                            Text(KKFormat.rpm(fan.actualRPM))
                                .font(KKFont.metaNumeric)
                                .foregroundStyle(KKTheme.textSecondary)
                        }
                    }
                    .lineLimit(1)
                    .frame(width: 82, alignment: .trailing)
                }
                .frame(height: 20)
            }
        }
        .onAppear {
            draftRPM = snappedRPM(Double(liveDisplayedRPM))
        }
    }

    private func fanQuickPill(
        _ title: String,
        isActive: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(title, action: action)
            .buttonStyle(KKEqualWidthSecondaryButtonStyle(isHighlighted: isActive, verticalPadding: 4))
            .disabled(module.isApplyingFanChange)
    }
}

private struct MenuBarHiderQuickPill: View {
    @ObservedObject var module: MenuBarHiderModule

    var body: some View {
        Button {
            module.toggleCollapse(showFeedback: true)
        } label: {
            HStack(spacing: 4) {
                Image(systemName: module.isCollapsed ? "chevron.left" : "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                Text(module.isCollapsed ? "展开" : "收纳")
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
            .fixedSize(horizontal: true, vertical: false)
        }
        .buttonStyle(
            KKGlassCapsuleButtonStyle(
                isSelected: module.isCollapsed,
                horizontalPadding: 9,
                verticalPadding: 4
            )
        )
        .fixedSize(horizontal: true, vertical: false)
        .help(module.isCollapsed ? "展开隐藏的菜单栏图标" : "收起分隔符左侧的菜单栏图标")
        .accessibilityLabel(module.isCollapsed ? "展开菜单栏图标" : "收纳菜单栏图标")
    }
}
