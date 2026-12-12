import AppKit
import Carbon
import Combine
import Darwin
import IOKit.ps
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
    public var cpuUsagePercent: Double?
    public var memoryUsagePercent: Double?
    public var batteryPercent: Int?
    public var batteryCharging: Bool
    public var ssdTempC: Double?
    public var systemPowerWatts: Double?
    public var todayRxBytes: Int64?
    public var todayTxBytes: Int64?
    public var listeningPortCount: Int?
    public var standLockIsPomodoro: Bool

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
        standLockCountdownText: String? = nil,
        cpuUsagePercent: Double? = nil,
        memoryUsagePercent: Double? = nil,
        batteryPercent: Int? = nil,
        batteryCharging: Bool = false,
        ssdTempC: Double? = nil,
        systemPowerWatts: Double? = nil,
        todayRxBytes: Int64? = nil,
        todayTxBytes: Int64? = nil,
        listeningPortCount: Int? = nil,
        standLockIsPomodoro: Bool = false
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
        self.cpuUsagePercent = cpuUsagePercent
        self.memoryUsagePercent = memoryUsagePercent
        self.batteryPercent = batteryPercent
        self.batteryCharging = batteryCharging
        self.ssdTempC = ssdTempC
        self.systemPowerWatts = systemPowerWatts
        self.todayRxBytes = todayRxBytes
        self.todayTxBytes = todayTxBytes
        self.listeningPortCount = listeningPortCount
        self.standLockIsPomodoro = standLockIsPomodoro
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
        standLockCountdownText: "32m",
        cpuUsagePercent: 24,
        memoryUsagePercent: 62,
        batteryPercent: 86,
        batteryCharging: false,
        ssdTempC: 41,
        systemPowerWatts: 18.4,
        todayRxBytes: 1_500_000_000,
        todayTxBytes: 320_000_000,
        listeningPortCount: 7,
        standLockIsPomodoro: false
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
        case MenuBarMetricID.todayTraffic: return "今日累计流量"
        case MenuBarMetricID.cpuUsage: return "CPU 占用率"
        case MenuBarMetricID.memoryUsage: return "内存占用"
        case MenuBarMetricID.cpuTemp: return "CPU 温度"
        case MenuBarMetricID.gpuTemp: return "GPU 温度"
        case MenuBarMetricID.ssdTemp: return "内置 SSD 温度"
        case MenuBarMetricID.extDriveTemp: return "外置硬盘温度"
        case MenuBarMetricID.fanRPM: return "风扇转速"
        case MenuBarMetricID.systemPower: return "整机功耗"
        case MenuBarMetricID.battery: return "电池电量"
        case MenuBarMetricID.listeningPorts: return "监听端口数"
        case MenuBarMetricID.caffeinate: return "防休眠状态"
        case MenuBarMetricID.standlock: return "久坐 / 番茄倒计时"
        default: return metricID
        }
    }

    public static func subtitle(for metricID: String) -> String {
        switch metricID {
        case MenuBarMetricID.activeTime: return "例如 2h 15m 或 2:15"
        case MenuBarMetricID.netSpeed: return "例如 ↓1.2M ↑0.3M"
        case MenuBarMetricID.todayTraffic: return "今日上传与下载总量，例如 1.70 GB"
        case MenuBarMetricID.cpuUsage: return "例如 CPU 24% 或 C24%"
        case MenuBarMetricID.memoryUsage: return "例如 内存 62% 或 M62%"
        case MenuBarMetricID.cpuTemp: return "例如 52 °C 或 52°"
        case MenuBarMetricID.gpuTemp: return "例如 46 °C 或 46°"
        case MenuBarMetricID.ssdTemp: return "内置固态硬盘温度，例如 41 °C"
        case MenuBarMetricID.extDriveTemp: return "无外置硬盘时自动隐藏"
        case MenuBarMetricID.fanRPM: return "无风扇机型自动隐藏"
        case MenuBarMetricID.systemPower: return "例如 18.4 W 或 18W"
        case MenuBarMetricID.battery: return "台式 Mac 无电池时自动隐藏"
        case MenuBarMetricID.listeningPorts: return "本机监听的 TCP 端口数，例如 7 端口"
        case MenuBarMetricID.caffeinate: return "仅在防休眠开启时显示"
        case MenuBarMetricID.standlock: return "例如 32m 或 专注 24:30"
        default: return ""
        }
    }

    public static func symbolName(for metricID: String) -> String {
        switch metricID {
        case MenuBarMetricID.activeTime: return "clock"
        case MenuBarMetricID.netSpeed: return "arrow.up.arrow.down"
        case MenuBarMetricID.todayTraffic: return "arrow.up.arrow.down.circle"
        case MenuBarMetricID.cpuUsage: return "gauge.with.needle"
        case MenuBarMetricID.memoryUsage: return "memorychip"
        case MenuBarMetricID.cpuTemp: return "cpu"
        case MenuBarMetricID.gpuTemp: return "sparkles"
        case MenuBarMetricID.ssdTemp: return "internaldrive"
        case MenuBarMetricID.extDriveTemp: return "externaldrive"
        case MenuBarMetricID.fanRPM: return "fan"
        case MenuBarMetricID.systemPower: return "bolt.fill"
        case MenuBarMetricID.battery: return "battery.75"
        case MenuBarMetricID.listeningPorts: return "network"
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
            MenuBarMetricID.ssdTemp,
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

            case MenuBarMetricID.todayTraffic:
                guard let rx = values.todayRxBytes, let tx = values.todayTxBytes else { continue }
                let total = max(0, rx) + max(0, tx)
                let text = formatTraffic(total, compact: compact)
                segments.append(MenuBarRenderedSegment(id: item.id, symbolName: symbol, text: text))

            case MenuBarMetricID.cpuUsage:
                guard let pct = values.cpuUsagePercent else { continue }
                let clamped = Int(min(max(pct, 0), 100).rounded())
                let text = config.showIconsInMetrics ? "\(clamped)%" : (compact ? "C\(clamped)%" : "CPU \(clamped)%")
                segments.append(MenuBarRenderedSegment(id: item.id, symbolName: symbol, text: text))

            case MenuBarMetricID.memoryUsage:
                guard let pct = values.memoryUsagePercent else { continue }
                let clamped = Int(min(max(pct, 0), 100).rounded())
                let text = config.showIconsInMetrics ? "\(clamped)%" : (compact ? "M\(clamped)%" : "内存 \(clamped)%")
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

            case MenuBarMetricID.ssdTemp:
                guard let temp = values.ssdTempC else { continue }
                let raw = formatTemp(temp, compact: compact)
                let text = needTempLabel ? (compact ? "S\(raw)" : "SSD \(raw)") : raw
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

            case MenuBarMetricID.systemPower:
                guard let watts = values.systemPowerWatts else { continue }
                let text = formatPower(watts, compact: compact)
                segments.append(MenuBarRenderedSegment(id: item.id, symbolName: symbol, text: text))

            case MenuBarMetricID.battery:
                guard let pct = values.batteryPercent else { continue }
                let clamped = min(max(pct, 0), 100)
                let batterySymbol: String
                if values.batteryCharging {
                    batterySymbol = "battery.100.bolt"
                } else if clamped >= 85 {
                    batterySymbol = "battery.100"
                } else if clamped >= 60 {
                    batterySymbol = "battery.75"
                } else if clamped >= 35 {
                    batterySymbol = "battery.50"
                } else if clamped >= 10 {
                    batterySymbol = "battery.25"
                } else {
                    batterySymbol = "battery.0"
                }
                let prefix = values.batteryCharging ? "⚡" : ""
                let text = "\(prefix)\(clamped)%"
                segments.append(MenuBarRenderedSegment(id: item.id, symbolName: batterySymbol, text: text))

            case MenuBarMetricID.listeningPorts:
                guard let count = values.listeningPortCount else { continue }
                let clamped = max(0, count)
                let text = compact ? "P\(clamped)" : "\(clamped) 端口"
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
                let resolvedSymbol = values.standLockIsPomodoro ? "timer" : symbol
                segments.append(MenuBarRenderedSegment(id: item.id, symbolName: resolvedSymbol, text: countdown))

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

    private static func formatPower(_ watts: Double, compact: Bool) -> String {
        let clamped = max(0, watts)
        if compact {
            return "\(Int(clamped.rounded()))W"
        }
        return String(format: "%.1f W", clamped)
    }

    private static func formatTraffic(_ bytes: Int64, compact: Bool) -> String {
        let value = Double(max(0, bytes))
        if compact {
            if value >= 1_073_741_824 {
                return String(format: "%.1fG", value / 1_073_741_824)
            }
            if value >= 1_048_576 {
                return String(format: "%.0fM", value / 1_048_576)
            }
            if value >= 1_024 {
                return String(format: "%.0fK", value / 1_024)
            }
            return "0K"
        }
        return KKFormat.bytes(bytes)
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
    private var currentPanelWidth: CGFloat = 352
    private struct StatusItemRenderState: Equatable {
        let showAppIcon: Bool
        let iconStyle: String
        let customSymbolName: String
        let customMonogramText: String
        let showIconsInMetrics: Bool
        let separator: String
        let segments: [MenuBarRenderedSegment]
    }

    private var globalClickMonitor: Any?
    private var localKeyMonitor: Any?
    private var panelGeneration: UInt64 = 0
    private var lastPanelCloseTime: TimeInterval = 0

    private var updateTimer: Timer?
    private var cancellables: Set<AnyCancellable> = []
    private var cachedMonogramIcons: [String: NSImage] = [:]
    private var lastStatusItemRenderState: StatusItemRenderState?
    private var previousCPUTicks: (user: UInt32, system: UInt32, idle: UInt32, nice: UInt32)?

    private let batteryQueue = DispatchQueue(label: "com.kang.kktool.menubar.battery", qos: .utility)
    private var cachedBatteryStatus: (percent: Int, isCharging: Bool)?
    private var isSamplingBattery = false
    private var lastBatterySampleTime: Date = .distantPast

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
        syncStatusTimer(for: SettingsStore.shared.menuBarConfig)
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
                self?.syncStatusTimer(for: config)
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
                standLock.$isOutsideScheduleWindow.map { _ in () }.eraseToAnyPublisher(),
                standLock.$pomodoroRemainingSeconds.map { _ in () }.eraseToAnyPublisher(),
                standLock.$pomodoroRunState.map { _ in () }.eraseToAnyPublisher(),
                standLock.$pomodoroPhase.map { _ in () }.eraseToAnyPublisher(),
                standLock.$config.map { _ in () }.eraseToAnyPublisher()
            ])
            .map { [weak standLock] _ in
                let text = standLock?.menuBarCountdownText ?? ""
                let mode = standLock?.isPomodoroMode == true ? "P" : "S"
                return "\(mode):\(text)"
            }
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                guard SettingsStore.shared.menuBarConfig.isEnabled(MenuBarMetricID.standlock) else { return }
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

    private func syncStatusTimer(for config: MenuBarConfig) {
        let hasEnabledMetrics = config.normalized().items.contains { $0.enabled }
        if hasEnabledMetrics {
            if updateTimer == nil {
                startStatusTimer()
            }
        } else {
            stopStatusTimer()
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

    private func stopStatusTimer() {
        updateTimer?.invalidate()
        updateTimer = nil
    }

    private func makeMonogramIcon(text rawText: String = MenuBarConfig.defaultMonogramText) -> NSImage {
        let text = MenuBarConfig.sanitizeMonogramText(rawText)
        if let cached = cachedMonogramIcons[text] {
            return cached
        }

        let baseFontSize: CGFloat = 9.5
        let baseStr = NSAttributedString(
            string: text,
            attributes: [
                .font: NSFont.systemFont(ofSize: baseFontSize, weight: .bold),
                .foregroundColor: NSColor.labelColor
            ]
        )
        let baseWidth = baseStr.size().width
        let targetWidth = min(32.0, max(18.0, ceil(baseWidth) + 7.0))
        let maxInnerWidth = targetWidth - 4.0

        let resolvedFontSize: CGFloat
        if baseWidth > maxInnerWidth && baseWidth > 0 {
            resolvedFontSize = max(7.0, floor((baseFontSize * (maxInnerWidth / baseWidth)) * 2.0) / 2.0)
        } else {
            resolvedFontSize = baseFontSize
        }

        let size = NSSize(width: targetWidth, height: 16)
        let image = NSImage(size: size, flipped: false) { rect in
            let inset = rect.insetBy(dx: 0.75, dy: 0.75)
            let path = NSBezierPath(roundedRect: inset, xRadius: 3.5, yRadius: 3.5)
            path.lineWidth = 1.25
            NSColor.labelColor.setStroke()
            path.stroke()

            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: resolvedFontSize, weight: .bold),
                .foregroundColor: NSColor.labelColor
            ]
            let str = NSAttributedString(string: text, attributes: attrs)
            let strSize = str.size()
            let origin = NSPoint(
                x: (rect.width - strSize.width) / 2.0,
                y: (rect.height - strSize.height) / 2.0 + 0.25
            )
            str.draw(at: origin)
            return true
        }
        image.isTemplate = true
        cachedMonogramIcons[text] = image
        return image
    }

    private func applyStatusIcon(config: MenuBarConfig) {
        guard let button = statusItem.button else { return }
        let normalized = config.normalized()
        if !normalized.showAppIcon || normalized.iconStyle == "hidden" || normalized.iconStyle == "customText" {
            button.image = nil
            button.imagePosition = .noImage
            return
        }

        if normalized.iconStyle == "sfSymbol" {
            let symbol = NSImage(systemSymbolName: normalized.customSymbolName, accessibilityDescription: "kkTools")
                ?? NSImage(systemSymbolName: MenuBarConfig.defaultSymbolName, accessibilityDescription: "kkTools")
            if let symbol {
                symbol.isTemplate = true
                button.image = symbol
                button.imagePosition = .imageLeading
                return
            }
        }

        button.image = makeMonogramIcon(text: normalized.customMonogramText)
        button.imagePosition = .imageLeading
    }

    public func refreshStatusItemTitle() {
        guard let button = statusItem.button else { return }
        let config = SettingsStore.shared.menuBarConfig.normalized()

        let values = collectLiveMetricValues(for: config)
        let segments = MenuBarFormatter.renderSegments(config: config, values: values)

        let renderState = StatusItemRenderState(
            showAppIcon: config.showAppIcon,
            iconStyle: config.iconStyle,
            customSymbolName: config.customSymbolName,
            customMonogramText: config.customMonogramText,
            showIconsInMetrics: config.showIconsInMetrics,
            separator: config.separator,
            segments: segments
        )
        guard renderState != lastStatusItemRenderState else { return }
        lastStatusItemRenderState = renderState

        applyStatusIcon(config: config)

        let font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        let textAttrs: [NSAttributedString.Key: Any] = [.font: font]

        if segments.isEmpty {
            if config.iconStyle == "customText" {
                button.attributedTitle = NSAttributedString(string: config.customMonogramText, attributes: textAttrs)
            } else if button.image == nil {
                // Keep a compact clickable label if user hid both icon and all visible metrics
                button.attributedTitle = NSAttributedString(string: MenuBarConfig.defaultMonogramText, attributes: textAttrs)
            } else {
                button.title = ""
                button.attributedTitle = NSAttributedString(string: "")
            }
            return
        }

        let composed = NSMutableAttributedString()
        if config.iconStyle == "customText" {
            composed.append(NSAttributedString(string: "\(config.customMonogramText) ", attributes: textAttrs))
        } else if button.image != nil {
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

        let needsNetSpeed = config.isEnabled(MenuBarMetricID.netSpeed)
        let needsTodayTraffic = config.isEnabled(MenuBarMetricID.todayTraffic)
        let needsListeningPorts = config.isEnabled(MenuBarMetricID.listeningPorts)
        if (needsNetSpeed || needsTodayTraffic || needsListeningPorts),
           let net = registry.module(ofType: NetPortsModule.self),
           net.isRunning {
            if needsNetSpeed {
                values.rxBytesPerSec = net.rxBytesPerSec
                values.txBytesPerSec = net.txBytesPerSec
            }
            if needsTodayTraffic {
                values.todayRxBytes = net.todayRxBytes
                values.todayTxBytes = net.todayTxBytes
            }
            if needsListeningPorts {
                values.listeningPortCount = net.listeningPorts.count
            }
        }

        if config.isEnabled(MenuBarMetricID.cpuUsage) {
            values.cpuUsagePercent = sampleCPUUsagePercent()
        } else {
            previousCPUTicks = nil
        }

        if config.isEnabled(MenuBarMetricID.memoryUsage) {
            values.memoryUsagePercent = sampleMemoryUsagePercent()
        }

        if config.isEnabled(MenuBarMetricID.battery) {
            triggerBackgroundBatterySampleIfNeeded()
            if let battery = cachedBatteryStatus {
                values.batteryPercent = battery.percent
                values.batteryCharging = battery.isCharging
            }
        } else {
            cachedBatteryStatus = nil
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
            if config.isEnabled(MenuBarMetricID.ssdTemp) {
                values.ssdTempC = thermal.ssdTemp
            }
            if config.isEnabled(MenuBarMetricID.extDriveTemp) {
                values.extDriveTempC = thermal.maxExternalDriveTemp ?? thermal.externalDrives.compactMap(\.temperatureC).first
            }
            if config.isEnabled(MenuBarMetricID.fanRPM),
               thermal.hasFans,
               let fan = thermal.fans.first {
                values.fanRPM = fan.actualRPM
            }
            if config.isEnabled(MenuBarMetricID.systemPower) {
                values.systemPowerWatts = thermal.systemPowerWatts ?? thermal.dcInPowerWatts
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
            values.standLockIsPomodoro = standLock.isPomodoroMode
        }

        return values
    }

    // MARK: - On-Demand Lightweight System Samplers

    private func sampleCPUUsagePercent() -> Double? {
        var loadInfo = host_cpu_load_info_data_t()
        var count = mach_msg_type_number_t(
            MemoryLayout<host_cpu_load_info_data_t>.stride / MemoryLayout<integer_t>.stride
        )
        let kr = withUnsafeMutablePointer(to: &loadInfo) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPtr in
                host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, intPtr, &count)
            }
        }
        guard kr == KERN_SUCCESS else { return nil }

        let current = (
            user: loadInfo.cpu_ticks.0,
            system: loadInfo.cpu_ticks.1,
            idle: loadInfo.cpu_ticks.2,
            nice: loadInfo.cpu_ticks.3
        )
        defer { previousCPUTicks = current }

        guard let prev = previousCPUTicks else {
            let total = Double(current.user) + Double(current.system) + Double(current.idle) + Double(current.nice)
            guard total > 0 else { return nil }
            return min(max(((Double(current.user) + Double(current.system) + Double(current.nice)) / total) * 100.0, 0), 100)
        }

        let dUser = Double(current.user &- prev.user)
        let dSystem = Double(current.system &- prev.system)
        let dIdle = Double(current.idle &- prev.idle)
        let dNice = Double(current.nice &- prev.nice)
        let total = dUser + dSystem + dIdle + dNice
        guard total > 0 else { return 0 }
        return min(max(((dUser + dSystem + dNice) / total) * 100.0, 0), 100)
    }

    private func sampleMemoryUsagePercent() -> Double? {
        var vmStats = vm_statistics64_data_t()
        var count = mach_msg_type_number_t(
            MemoryLayout<vm_statistics64_data_t>.stride / MemoryLayout<integer_t>.stride
        )
        let kr = withUnsafeMutablePointer(to: &vmStats) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPtr in
                host_statistics64(mach_host_self(), HOST_VM_INFO64, intPtr, &count)
            }
        }
        guard kr == KERN_SUCCESS else { return nil }

        var pageSize: vm_size_t = 0
        host_page_size(mach_host_self(), &pageSize)
        let physical = Double(ProcessInfo.processInfo.physicalMemory)
        guard physical > 0, pageSize > 0 else { return nil }

        let usedPages = UInt64(vmStats.active_count)
            + UInt64(vmStats.wire_count)
            + UInt64(vmStats.compressor_page_count)
        let usedBytes = Double(usedPages) * Double(pageSize)
        return min(max((usedBytes / physical) * 100.0, 0), 100)
    }

    private func triggerBackgroundBatterySampleIfNeeded() {
        let now = Date()
        guard !isSamplingBattery, now.timeIntervalSince(lastBatterySampleTime) >= 2.5 else { return }
        isSamplingBattery = true
        lastBatterySampleTime = now
        batteryQueue.async { [weak self] in
            let result = Self.readBatteryStatusFromIOKit()
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.isSamplingBattery = false
                let changed = self.cachedBatteryStatus?.percent != result?.percent
                    || self.cachedBatteryStatus?.isCharging != result?.isCharging
                self.cachedBatteryStatus = result
                if changed && SettingsStore.shared.menuBarConfig.isEnabled(MenuBarMetricID.battery) {
                    self.refreshStatusItemTitle()
                }
            }
        }
    }

    nonisolated private static func readBatteryStatusFromIOKit() -> (percent: Int, isCharging: Bool)? {
        guard let infoRef = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let listRef = IOPSCopyPowerSourcesList(infoRef)?.takeRetainedValue() as? [CFTypeRef],
              !listRef.isEmpty else {
            return nil
        }

        for source in listRef {
            guard let desc = IOPSGetPowerSourceDescription(infoRef, source)?.takeUnretainedValue() as? [String: Any] else {
                continue
            }
            if let type = desc[kIOPSTypeKey as String] as? String,
               type != (kIOPSInternalBatteryType as String) {
                continue
            }
            guard let currentCap = desc[kIOPSCurrentCapacityKey as String] as? Int,
                  let maxCap = desc[kIOPSMaxCapacityKey as String] as? Int,
                  maxCap > 0 else {
                continue
            }
            let percent = min(max(Int((Double(currentCap) / Double(maxCap) * 100.0).rounded()), 0), 100)
            let isCharging = (desc[kIOPSIsChargingKey as String] as? Bool) ?? false
            return (percent, isCharging)
        }
        return nil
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

        if !isPanelVisible && (ProcessInfo.processInfo.systemUptime - lastPanelCloseTime) < 0.15 {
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
            let isFanlessThermal = (mod.id == KKModuleID.thermal && !ThermalFanModule.deviceSupportsFanControl)
            let item = NSMenuItem(
                title: isFanlessThermal ? "温控与风扇（无风扇设备）" : mod.name,
                action: isFanlessThermal ? nil : #selector(handleToggleModuleMenuItem(_:)),
                keyEquivalent: ""
            )
            item.target = isFanlessThermal ? nil : self
            item.representedObject = mod.id
            item.state = isFanlessThermal ? .off : (registry.isModuleEnabled(mod.id) ? .on : .off)
            item.isEnabled = !isFanlessThermal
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
        if moduleID == KKModuleID.thermal && !ThermalFanModule.deviceSupportsFanControl {
            ModuleRegistry.shared.setModuleEnabled(moduleID, enabled: true)
            refreshStatusItemTitle()
            return
        }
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
        panelGeneration &+= 1
        let activeGeneration = panelGeneration

        // Refresh today's usage & thermal telemetry lazily on panel open
        ModuleRegistry.shared.module(ofType: UsageTrackerModule.self)?.refreshTodayPublishedStats()
        if let thermal = ModuleRegistry.shared.module(ofType: ThermalFanModule.self), thermal.isRunning {
            thermal.refreshNow()
        }

        let cornerRadius: CGFloat = KKSpace.radiusFloatingPanel
        let panelWidth: CGFloat = 352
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
                self?.updatePanelHeight(newHeight, generation: activeGeneration)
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

    private func updatePanelHeight(_ preferredHeight: CGFloat, generation: UInt64) {
        guard let activePanel = panel, panelGeneration == generation, preferredHeight > 1 else { return }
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
        guard let existingPanel = panel else { return }
        panelGeneration &+= 1
        lastPanelCloseTime = ProcessInfo.processInfo.systemUptime

        existingPanel.delegate = nil
        existingPanel.orderOut(nil)

        let retainedHosting = hostingController
        panel = nil
        hostingController = nil

        DispatchQueue.main.async {
            existingPanel.contentViewController = nil
            existingPanel.contentView = nil
            _ = retainedHosting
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
            list.append(MenuBarQuickActionSpec(id: "wol", title: "局域网唤醒", icon: "power") {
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
            list.append(MenuBarQuickActionSpec(id: "quick_shortcuts", title: "快捷键面板", icon: "command.square") {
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
                    Button {
                        onOpenDashboard(.aiMCP)
                    } label: {
                        KKStateBadge("MCP 异常", tone: .danger, showDot: true)
                    }
                    .buttonStyle(.plain)
                    .help("打开 AI 与 MCP")
                } else if mcpServer.isRunning {
                    Button {
                        onOpenDashboard(.aiMCP)
                    } label: {
                        HStack(spacing: 4) {
                            KKStatusDot(.online, size: 6)
                            Text(verbatim: "MCP :\(mcpServer.port)")
                                .font(KKFont.metaNumeric)
                                .foregroundStyle(KKTheme.textSecondary)
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
                        }
                        .contentShape(Rectangle())
                        .fixedSize(horizontal: true, vertical: false)
                    }
                    .buttonStyle(.plain)
                    .help("打开 AI 与 MCP")
                }

                Spacer(minLength: KKSpace.xs)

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
                    .buttonStyle(KKIconGlassButtonStyle())
                    .controlSize(.small)
                    .fixedSize(horizontal: true, vertical: false)
                    .help("打开设置")
                    .accessibilityLabel("打开设置")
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

            // Quick Actions Grid (Peer Control-Center Tiles — Zero Box-in-Box)
            if !actions.isEmpty {
                LazyVGrid(
                    columns: quickActionColumns(for: actions.count),
                    spacing: 7
                ) {
                    ForEach(actions) { spec in
                        MenuBarQuickActionTile(
                            title: spec.title,
                            icon: spec.icon,
                            action: spec.action
                        )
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
                        Button("管理模块…") {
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

                MenuBarQuietQuitButton(action: onQuit)
            }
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
        KKSpace.radiusGroup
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
                .foregroundStyle(KKTheme.textPrimary.opacity(activeHighlight ? 1.0 : 0.88))
            Text(title)
                .font(KKFont.metaMedium)
                .foregroundStyle(activeHighlight ? KKTheme.textPrimary : KKTheme.textSecondary)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 9)
        .padding(.horizontal, 2)
        .background(
            shape.fill(
                configuration.isPressed
                    ? Color.primary.opacity(0.15)
                    : (isHovered ? KKTheme.glassPlatterHover : baseFill)
            )
        )
        .overlay(
            shape.strokeBorder(
                activeHighlight ? Color.primary.opacity(0.18) : KKTheme.glassPlatterBorder,
                lineWidth: 0.75
            )
        )
        .contentShape(shape)
        .scaleEffect(configuration.isPressed ? 0.98 : 1.0)
        .animation(.easeOut(duration: 0.10), value: configuration.isPressed)
    }
}

private struct MenuBarQuietQuitButton: View {
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Text("退出")
                .font(KKFont.metaMedium)
                .foregroundStyle(isHovered ? KKTheme.textPrimary : KKTheme.textSecondary)
                .lineLimit(1)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(isHovered ? Color.primary.opacity(0.08) : Color.clear)
                )
                .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.12)) {
                isHovered = hovering
            }
        }
    }
}

private struct MenuBarUsageSection: View {
    @ObservedObject var module: UsageTrackerModule
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("今日活跃")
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
    @State private var chosenPreset: CaffeinateDuration = CaffeinatePresetSelectionMemory.lastChosenPreset ?? .hour1

    private enum QuickDurationOption: String, CaseIterable, Identifiable, Hashable {
        case minutes30 = "30 分钟"
        case hour1 = "1 小时"
        case indefinite = "永久"

        var id: String { rawValue }

        var preset: CaffeinateDuration {
            switch self {
            case .minutes30: return .minutes30
            case .hour1: return .hour1
            case .indefinite: return .indefinite
            }
        }
    }

    private var activeDurationOption: QuickDurationOption {
        if module.remainingSeconds == nil {
            return .indefinite
        }
        switch chosenPreset {
        case .minutes30: return .minutes30
        case .hour1: return .hour1
        case .indefinite:
            let rem = module.remainingSeconds ?? 0
            return rem <= 1800 ? .minutes30 : .hour1
        default:
            let rem = module.remainingSeconds ?? 0
            return rem <= 1800 ? .minutes30 : .hour1
        }
    }

    private func setCaffeinateEnabled(_ enabled: Bool) {
        if enabled {
            let preset = CaffeinatePresetSelectionMemory.lastChosenPreset ?? .hour1
            chosenPreset = preset
            CaffeinatePresetSelectionMemory.lastChosenPreset = preset
            module.activate(preset: preset, preventDisplaySleep: true)
        } else {
            module.deactivate()
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: KKSpace.sm) {
            HStack(spacing: KKSpace.xs) {
                Button {
                    setCaffeinateEnabled(!module.isActive)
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

                Toggle(
                    "",
                    isOn: Binding(
                        get: { module.isActive },
                        set: { setCaffeinateEnabled($0) }
                    )
                )
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
            }

            if module.isActive {
                KKSegmentedControl(
                    items: QuickDurationOption.allCases,
                    selection: activeDurationOption,
                    equalWidth: true,
                    onSelect: { option in
                        let preset = option.preset
                        CaffeinatePresetSelectionMemory.lastChosenPreset = preset
                        chosenPreset = preset
                        module.activate(preset: preset, preventDisplaySleep: true)
                        HUDToast.shared.show("防休眠已设为 \(option.rawValue)", style: .info)
                    },
                    title: { $0.rawValue }
                )
                .controlSize(.small)
            }
        }
    }
}

private struct MenuBarStandLockSection: View {
    @ObservedObject var module: StandLockModule
    let onOpenStandLock: () -> Void
    let onStartBreakNow: () -> Void

    private var badgeTone: KKStateBadge.Tone {
        if module.isPomodoroMode {
            switch module.pomodoroRunState {
            case .running:
                return .accent
            case .awaitingNextPhase:
                return .warning
            case .idle, .paused:
                return .neutral
            }
        }
        if module.isBreakActive { return .accent }
        if module.isDeferredByCall { return .warning }
        return .neutral
    }

    private var showBadgeDot: Bool {
        if module.isPomodoroMode {
            return module.pomodoroRunState == .running || module.pomodoroRunState == .awaitingNextPhase
        }
        return module.isBreakActive || module.isDeferredByCall
    }

    var body: some View {
        VStack(alignment: .leading, spacing: KKSpace.sm) {
            HStack(spacing: KKSpace.xs) {
                KKSegmentedControl(
                    items: StandLockWorkMode.allCases,
                    selection: module.config.workMode,
                    onSelect: { mode in
                        module.switchWorkMode(to: mode)
                    },
                    title: { $0.title }
                )
                .controlSize(.small)

                Spacer(minLength: 4)

                Button(action: onOpenStandLock) {
                    HStack(spacing: 3) {
                        KKStateBadge(
                            module.menuBarCountdownText,
                            tone: badgeTone,
                            showDot: showBadgeDot
                        )
                        Image(systemName: "chevron.right")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(KKTheme.textTertiary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("打开久坐与番茄详情")
                .accessibilityLabel("打开久坐与番茄详情")
            }

            HStack(spacing: KKSpace.xs) {
                if module.isPomodoroMode {
                    Button {
                        module.togglePomodoroPlayPause()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: module.pomodoroRunState == .running ? "pause.fill" : "play.fill")
                                .font(.system(size: 9.5, weight: .semibold))
                            Text(module.pomodoroRunState == .running ? "暂停" : "开始")
                                .lineLimit(1)
                        }
                    }
                    .buttonStyle(
                        KKEqualWidthSecondaryButtonStyle(
                            isHighlighted: module.pomodoroRunState == .running,
                            verticalPadding: 5
                        )
                    )

                    Button {
                        module.skipPomodoroPhase()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "forward.end.fill")
                                .font(.system(size: 9.5, weight: .medium))
                            Text("跳过")
                                .lineLimit(1)
                        }
                    }
                    .buttonStyle(KKEqualWidthSecondaryButtonStyle(isHighlighted: false, verticalPadding: 5))

                    Button {
                        module.resetPomodoroCycle()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "arrow.counterclockwise")
                                .font(.system(size: 9.5, weight: .medium))
                            Text("重置")
                                .lineLimit(1)
                        }
                    }
                    .buttonStyle(KKEqualWidthSecondaryButtonStyle(isHighlighted: false, verticalPadding: 5))
                } else if module.isBreakActive {
                    Button {
                        module.endBreakEarly(skipped: true)
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "forward.end.fill")
                                .font(.system(size: 10, weight: .medium))
                            Text("跳过本次休息")
                                .lineLimit(1)
                        }
                    }
                    .buttonStyle(KKEqualWidthSecondaryButtonStyle(isHighlighted: false, verticalPadding: 5))
                } else {
                    Button {
                        onStartBreakNow()
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "figure.stand")
                                .font(.system(size: 10.5, weight: .medium))
                            Text("立即休息")
                                .lineLimit(1)
                        }
                    }
                    .buttonStyle(KKEqualWidthSecondaryButtonStyle(isHighlighted: false, verticalPadding: 5))

                    Button {
                        module.togglePause()
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: module.isPaused ? "play.fill" : "pause.fill")
                                .font(.system(size: 9.5, weight: .semibold))
                            Text(module.isPaused ? "恢复计时" : "暂停计时")
                                .lineLimit(1)
                        }
                    }
                    .buttonStyle(
                        KKEqualWidthSecondaryButtonStyle(
                            isHighlighted: module.isPaused,
                            verticalPadding: 5
                        )
                    )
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

    private enum QuickFanMode: String, CaseIterable, Identifiable, Hashable {
        case smart = "智能"
        case auto = "自动"
        case quiet = "静音"
        case balanced = "均衡"
        case curve = "曲线"

        var id: String { rawValue }
    }

    private var activeQuickFanMode: QuickFanMode? {
        switch module.activeMode {
        case .smartSilent:
            return .smart
        case .auto:
            return .auto
        case .sensorCurve:
            return .curve
        case .constant:
            if module.activePreset == .quiet { return .quiet }
            if module.activePreset == .balanced { return .balanced }
            return nil
        case .scheduled:
            return nil
        }
    }

    private func selectQuickFanMode(_ mode: QuickFanMode) {
        switch mode {
        case .smart:
            module.activateSmartSilentMode()
        case .auto:
            module.setFanAuto()
        case .quiet:
            module.applyPreset(.quiet)
        case .balanced:
            module.applyPreset(.balanced)
        case .curve:
            module.activateCurveMode()
        }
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
                        let modeLabel = module.safetyOverrideActive
                            ? "高温强冷"
                            : (module.activeMode == .smartSilent ? "智能静音" : module.activeMode.displayName)
                        Text("· \(modeLabel)")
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
                        Text("温度 \(KKFormat.temperature(smooth))")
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
                KKSegmentedControl(
                    items: QuickFanMode.allCases,
                    selection: activeQuickFanMode,
                    equalWidth: true,
                    onSelect: { mode in
                        selectQuickFanMode(mode)
                    },
                    title: { $0.rawValue }
                )
                .controlSize(.small)
                .disabled(module.isApplyingFanChange)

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
                    .foregroundStyle(module.isCollapsed ? KKTheme.accent : KKTheme.textSecondary)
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
