import Foundation
import AppKit
import IOKit.pwr_mgt
import IOKit.ps
import Combine

// MARK: - CaffeinateDuration

public enum CaffeinateDuration: Hashable, Sendable {
    case minutes30
    case hour1
    case hours2
    case indefinite
    case custom(minutes: Int)

    public var minutes: Int? {
        switch self {
        case .minutes30: return 30
        case .hour1: return 60
        case .hours2: return 120
        case .indefinite: return nil
        case .custom(let m): return max(1, m)
        }
    }

    public var displayTitle: String {
        switch self {
        case .minutes30: return "30 分钟"
        case .hour1: return "1 小时"
        case .hours2: return "2 小时"
        case .indefinite: return "永久"
        case .custom(let m): return "\(m) 分钟"
        }
    }
}

// MARK: - Battery Power Snapshot (`newmarcel/KeepingYouAwake` `KYABatteryMonitor` Absorption)

public struct BatteryPowerSnapshot: Equatable, Sendable {
    public let hasInternalBattery: Bool
    public let isOnBatteryPower: Bool
    public let isCharging: Bool
    public let capacityPercent: Int?

    public init(
        hasInternalBattery: Bool,
        isOnBatteryPower: Bool,
        isCharging: Bool,
        capacityPercent: Int?
    ) {
        self.hasInternalBattery = hasInternalBattery
        self.isOnBatteryPower = isOnBatteryPower
        self.isCharging = isCharging
        self.capacityPercent = capacityPercent
    }
}

// MARK: - CaffeinateModule

/// Keep-Awake module powered by IOKit `IOPMAssertion` paired with `newmarcel/KeepingYouAwake` techniques:
/// - Crash-proof `/usr/bin/caffeinate -di -w <getpid()>` subprocess watchdog (kernel `EVFILT_PROC` auto-releases
///   sleep assertions immediately even on `SIGKILL` / force-quit, zero leaked stuck-awake state)
/// - `IOPSCopyPowerSourcesInfo` + `IOPSNotificationCreateRunLoopSource` low-battery auto-protection (`< 20%`
///   while running on battery power automatically deactivates Caffeinate with a clear HUD notice)
public final class CaffeinateModule: ObservableObject, KKModule {
    public let id: String = KKModuleID.caffeinate
    public let name: String = "防休眠"
    public let icon: String = "cup.and.saucer.fill"

    @Published public private(set) var isRunning: Bool = false
    @Published public private(set) var isActive: Bool = false
    @Published public private(set) var preventDisplaySleep: Bool = true
    @Published public private(set) var remainingSeconds: Int?
    @Published public private(set) var expiresAt: Date?
    @Published public private(set) var activeLabel: String = "未开启"

    /// Low-battery auto-deactivation threshold (default `< 20%` on unplugged battery power, per `KeepingYouAwake`).
    public var lowBatteryAutoProtectionEnabled: Bool {
        get {
            stateLock.lock()
            defer { stateLock.unlock() }
            return _lowBatteryAutoProtectionEnabled
        }
        set {
            stateLock.lock()
            _lowBatteryAutoProtectionEnabled = newValue
            stateLock.unlock()
        }
    }

    public var lowBatteryThresholdPercent: Int {
        get {
            stateLock.lock()
            defer { stateLock.unlock() }
            return _lowBatteryThresholdPercent
        }
        set {
            stateLock.lock()
            _lowBatteryThresholdPercent = newValue
            stateLock.unlock()
        }
    }

    private final class WeakPowerSourceBox {
        private let lock = NSLock()
        private weak var target: CaffeinateModule?

        init(_ target: CaffeinateModule) {
            self.target = target
        }

        func get() -> CaffeinateModule? {
            lock.lock()
            defer { lock.unlock() }
            return target
        }

        func clear() {
            lock.lock()
            target = nil
            lock.unlock()
        }
    }

    private let stateLock = NSLock()
    private var _lowBatteryAutoProtectionEnabled: Bool = true
    private var _lowBatteryThresholdPercent: Int = 20
    private var assertionID: IOPMAssertionID = 0
    private var hasAssertion: Bool = false
    private var caffeinateProcess: Process?
    private var lockedPreventDisplaySleep: Bool = true
    private var lockedRemainingSeconds: Int?
    private var lockedExpiresAt: Date?
    private var countdownTimer: DispatchSourceTimer?
    private var batteryWatchdogTimer: DispatchSourceTimer?
    private var powerSourceRunLoopSource: CFRunLoopSource?
    private var powerSourceCallbackBox: WeakPowerSourceBox?
    private var powerSourceContextPtr: UnsafeMutableRawPointer?
    private var appTerminateObserver: NSObjectProtocol?
    private let timerQueue = DispatchQueue(label: "com.kang.kktool.caffeinate", qos: .utility)

    public init() {
        appTerminateObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            self?.deactivate()
        }
    }

    deinit {
        if let obs = appTerminateObserver {
            NotificationCenter.default.removeObserver(obs)
        }
        stateLock.lock()
        releaseAssertionLocked()
        cancelTimersLocked()
        let source = powerSourceRunLoopSource
        let box = powerSourceCallbackBox
        let boxPtr = powerSourceContextPtr
        powerSourceRunLoopSource = nil
        powerSourceCallbackBox = nil
        powerSourceContextPtr = nil
        stateLock.unlock()

        box?.clear()
        if let source {
            let cleanup = {
                CFRunLoopSourceInvalidate(source)
                CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
                if let boxPtr {
                    Unmanaged<WeakPowerSourceBox>.fromOpaque(boxPtr).release()
                }
            }
            if Thread.isMainThread {
                cleanup()
            } else {
                DispatchQueue.main.async(execute: cleanup)
            }
        } else if let boxPtr {
            Unmanaged<WeakPowerSourceBox>.fromOpaque(boxPtr).release()
        }
    }

    // MARK: - KKModule Lifecycle

    public func start() {
        publishOnMain {
            self.isRunning = true
        }
    }

    public func stop() {
        deactivate()
        publishOnMain {
            self.isRunning = false
        }
    }

    // MARK: - Hotkeys & MCP

    public var hotkeyActions: [KKHotkeyAction] {
        [
            KKHotkeyAction(
                id: "caffeinate.toggle",
                title: "切换防休眠",
                defaultKeyCode: KKKeyCode.k,
                defaultModifiers: KKModifiers.control | KKModifiers.option,
                handler: { [weak self] in
                    self?.toggle(showHUD: true)
                }
            )
        ]
    }

    public var mcpTools: [KKMCPTool] {
        [
            KKMCPTool(
                name: "caffeinate_set",
                description: "开启或关闭系统防休眠（原生 IOKit IOPMAssertion + caffeinate -w 崩溃守护 + 低于 20% 电池电量自动保护）。",
                inputSchema: [
                    "type": "object",
                    "properties": [
                        "enabled": [
                            "type": "boolean",
                            "description": "true 开启防休眠，false 关闭防休眠"
                        ],
                        "minutes": [
                            "type": "integer",
                            "description": "持续分钟数（省略或 <=0 表示持续开启直到手动关闭）"
                        ],
                        "prevent_display_sleep": [
                            "type": "boolean",
                            "description": "是否同时防止显示器休眠（默认 true）",
                            "default": true
                        ]
                    ],
                    "required": ["enabled"]
                ],
                isWriteOperation: true,
                handler: { [weak self] args in
                    guard let self else { throw KKError("CaffeinateModule unavailable") }
                    guard let enabled = args["enabled"] as? Bool else {
                        throw KKError("缺少布尔参数 enabled", code: -32602)
                    }
                    let rawMinutes = (args["minutes"] as? Int) ?? (args["minutes"] as? Double).map(Int.init)
                    let mins = (rawMinutes != nil && rawMinutes! > 0) ? rawMinutes : nil
                    let preventDisplay = (args["prevent_display_sleep"] as? Bool) ?? true

                    let status = try await MainActor.run { () -> (isActive: Bool, preventDisplaySleep: Bool, remainingSeconds: Int?, expiresAt: Date?) in
                        if enabled {
                            try self.activateThrowing(minutes: mins, preventDisplaySleep: preventDisplay)
                        } else {
                            self.deactivate()
                        }
                        return self.currentSnapshot()
                    }

                    let iso = ISO8601DateFormatter()
                    iso.timeZone = .current
                    var resp: [String: Any] = [
                        "is_active": status.isActive,
                        "prevent_display_sleep": status.preventDisplaySleep
                    ]
                    resp["remaining_seconds"] = status.remainingSeconds ?? NSNull()
                    resp["expires_at"] = status.expiresAt.map { iso.string(from: $0) } ?? NSNull()
                    return resp
                }
            )
        ]
    }

    // MARK: - Public Controls

    public func activate(preset: CaffeinateDuration, preventDisplaySleep: Bool = true) {
        activate(minutes: preset.minutes, preventDisplaySleep: preventDisplaySleep)
    }

    public func activate(minutes: Int? = nil, preventDisplaySleep: Bool = true) {
        _ = try? activateThrowing(minutes: minutes, preventDisplaySleep: preventDisplaySleep)
    }

    public func activateThrowing(minutes: Int? = nil, preventDisplaySleep: Bool = true) throws {
        stateLock.lock()
        releaseAssertionLocked()
        cancelTimersLocked()

        let assertionType: String = preventDisplaySleep
            ? kIOPMAssertionTypeNoDisplaySleep
            : kIOPMAssertionTypeNoIdleSleep

        var newID: IOPMAssertionID = 0
        let reason = "kkTools Keep Awake" as CFString
        let kr = IOPMAssertionCreateWithName(
            assertionType as CFString,
            IOPMAssertionLevel(kIOPMAssertionLevelOn),
            reason,
            &newID
        )
        guard kr == kIOReturnSuccess else {
            stateLock.unlock()
            throw KKError("创建系统防休眠声明失败 (IOReturn: \(kr))")
        }

        assertionID = newID
        hasAssertion = true
        lockedPreventDisplaySleep = preventDisplaySleep

        let targetExpiry: Date?
        let initialRemaining: Int?
        if let mins = minutes, mins > 0 {
            let secs = mins * 60
            let expiry = Date().addingTimeInterval(TimeInterval(secs))
            targetExpiry = expiry
            initialRemaining = secs
            lockedExpiresAt = expiry
            lockedRemainingSeconds = secs
            spawnWatchdogCaffeinateLocked(preventDisplaySleep: preventDisplaySleep, durationSeconds: secs)
            startCountdownTimerLocked(expiresAt: expiry)
        } else {
            targetExpiry = nil
            initialRemaining = nil
            lockedExpiresAt = nil
            lockedRemainingSeconds = nil
            spawnWatchdogCaffeinateLocked(preventDisplaySleep: preventDisplaySleep, durationSeconds: nil)
        }
        startBatteryWatchdogTimerLocked()
        stateLock.unlock()

        installPowerSourceObserver()

        let label = Self.formatStatusLabel(isActive: true, remainingSeconds: initialRemaining)
        publishOnMain {
            self.isActive = true
            self.preventDisplaySleep = preventDisplaySleep
            self.expiresAt = targetExpiry
            self.remainingSeconds = initialRemaining
            self.activeLabel = label
        }

        // Immediately check if laptop is already below <20% on battery power
        _ = evaluateLowBatteryProtection()
    }

    public func deactivate() {
        stateLock.lock()
        releaseAssertionLocked()
        cancelTimersLocked()
        lockedExpiresAt = nil
        lockedRemainingSeconds = nil
        stateLock.unlock()

        removePowerSourceObserver()

        publishOnMain { [weak self] in
            guard let self else { return }
            self.isActive = false
            self.expiresAt = nil
            self.remainingSeconds = nil
            self.activeLabel = "未开启"
        }
    }

    public func toggle(defaultMinutes: Int? = 60, showHUD: Bool = true) {
        stateLock.lock()
        let activeNow = hasAssertion
        let currentPreventDisplay = lockedPreventDisplaySleep
        stateLock.unlock()

        if activeNow {
            deactivate()
            if showHUD {
                publishOnMain {
                    NotificationCenter.default.post(
                        name: .kkShowHUD,
                        object: nil,
                        userInfo: [
                            "title": "已关闭防休眠",
                            "icon": "cup.and.saucer",
                            "style": "info"
                        ]
                    )
                }
            }
        } else {
            do {
                try activateThrowing(minutes: defaultMinutes, preventDisplaySleep: currentPreventDisplay)
                stateLock.lock()
                let stillActiveAfterBatteryCheck = hasAssertion
                stateLock.unlock()
                if showHUD && stillActiveAfterBatteryCheck {
                    publishOnMain {
                        NotificationCenter.default.post(
                            name: .kkShowHUD,
                            object: nil,
                            userInfo: [
                                "title": "已开启防休眠",
                                "icon": "cup.and.saucer.fill",
                                "style": "success"
                            ]
                        )
                    }
                }
            } catch {
                if showHUD {
                    publishOnMain {
                        NotificationCenter.default.post(
                            name: .kkShowHUD,
                            object: nil,
                            userInfo: [
                                "title": "防休眠开启失败",
                                "subtitle": error.localizedDescription,
                                "style": "error"
                            ]
                        )
                    }
                }
            }
        }
    }

    public static func formatCountdown(_ seconds: Int) -> String {
        let clamped = max(0, seconds)
        let h = clamped / 3600
        let m = (clamped % 3600) / 60
        let s = clamped % 60
        if h > 0 {
            return String(format: "%d:%02d:%02d", h, m, s)
        }
        return String(format: "%02d:%02d", m, s)
    }

    // MARK: - Crash-Proof `/usr/bin/caffeinate -w <pid>` & Low-Battery Auto-Protection (`KeepingYouAwake`)

    /// Builds POSIX `argv` arguments for `/usr/bin/caffeinate` (absorbed from `KYASleepWakeTimer.m`):
    /// `-di` (or `-i`), optional `-t <seconds>`, and `-w <pid>` so kernel `EVFILT_PROC` auto-exits on `SIGKILL`.
    public static func buildCaffeinateArguments(
        preventDisplaySleep: Bool,
        durationSeconds: Int?,
        watchedPID: pid_t = ProcessInfo.processInfo.processIdentifier
    ) -> [String] {
        var args: [String] = [preventDisplaySleep ? "-di" : "-i"]
        if let secs = durationSeconds, secs > 0 {
            args.append(contentsOf: ["-t", "\(secs)"])
        }
        args.append(contentsOf: ["-w", "\(watchedPID)"])
        return args
    }

    /// Reads internal battery state via IOKit `IOPSCopyPowerSourcesInfo` (absorbed from `KYABatteryMonitor.m`).
    public static func currentBatteryPowerSnapshot() -> BatteryPowerSnapshot {
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef],
              !sources.isEmpty else {
            return BatteryPowerSnapshot(
                hasInternalBattery: false,
                isOnBatteryPower: false,
                isCharging: false,
                capacityPercent: nil
            )
        }

        for source in sources {
            guard let desc = IOPSGetPowerSourceDescription(blob, source)?.takeUnretainedValue() as? [String: Any],
                  let type = desc[kIOPSTypeKey as String] as? String,
                  type == (kIOPSInternalBatteryType as String) else {
                continue
            }

            let powerState = desc[kIOPSPowerSourceStateKey as String] as? String
            let onBattery = (powerState == (kIOPSBatteryPowerValue as String))
            let isCharging = (desc[kIOPSIsChargingKey as String] as? Bool) ?? false

            var percent: Int?
            if let cur = desc[kIOPSCurrentCapacityKey as String] as? Int {
                let maxCap = (desc[kIOPSMaxCapacityKey as String] as? Int) ?? 100
                if maxCap > 0 {
                    let rawPct = Int((Double(cur) / Double(maxCap) * 100.0).rounded())
                    percent = min(max(0, rawPct), 100)
                }
            }

            return BatteryPowerSnapshot(
                hasInternalBattery: true,
                isOnBatteryPower: onBattery,
                isCharging: isCharging,
                capacityPercent: percent
            )
        }

        return BatteryPowerSnapshot(
            hasInternalBattery: false,
            isOnBatteryPower: false,
            isCharging: false,
            capacityPercent: nil
        )
    }

    /// Pure predicate: returns `true` strictly when running on internal battery power (unplugged & not charging)
    /// and battery capacity is `< thresholdPercent` (default `< 20%`).
    public static func shouldAutoDeactivateForLowBattery(
        _ snapshot: BatteryPowerSnapshot,
        thresholdPercent: Int = 20
    ) -> Bool {
        guard snapshot.hasInternalBattery,
              snapshot.isOnBatteryPower,
              !snapshot.isCharging,
              let cap = snapshot.capacityPercent else {
            return false
        }
        return cap < thresholdPercent
    }

    /// Evaluates low-battery auto-protection and deactivates Caffeinate with a warning HUD if triggered.
    /// Accepts an optional `snapshotOverride` for deterministic unit testing on desktop Macs without batteries.
    @discardableResult
    public func evaluateLowBatteryProtection(snapshotOverride: BatteryPowerSnapshot? = nil) -> Bool {
        stateLock.lock()
        let protectionEnabled = _lowBatteryAutoProtectionEnabled
        let activeNow = hasAssertion
        let rawThreshold = _lowBatteryThresholdPercent
        stateLock.unlock()

        guard protectionEnabled, activeNow else { return false }

        let threshold = max(5, min(80, rawThreshold))
        let snap = snapshotOverride ?? Self.currentBatteryPowerSnapshot()
        guard Self.shouldAutoDeactivateForLowBattery(snap, thresholdPercent: threshold) else {
            return false
        }

        let currentPct = snap.capacityPercent ?? threshold
        deactivate()
        publishOnMain {
            NotificationCenter.default.post(
                name: .kkShowHUD,
                object: nil,
                userInfo: [
                    "title": "电池电量低（\(currentPct)% < \(threshold)%），已自动关闭防休眠",
                    "subtitle": "接通电源或电量恢复后可重新开启",
                    "icon": "battery.25",
                    "style": "warning"
                ]
            )
        }
        return true
    }

    // MARK: - Internal Helpers

    private func spawnWatchdogCaffeinateLocked(preventDisplaySleep: Bool, durationSeconds: Int?) {
        let caffeinateURL = URL(fileURLWithPath: "/usr/bin/caffeinate")
        guard FileManager.default.isExecutableFile(atPath: caffeinateURL.path) else { return }

        let proc = Process()
        proc.executableURL = caffeinateURL
        proc.arguments = Self.buildCaffeinateArguments(
            preventDisplaySleep: preventDisplaySleep,
            durationSeconds: durationSeconds
        )
        proc.standardInput = FileHandle.nullDevice
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = FileHandle.nullDevice

        proc.terminationHandler = { [weak self] finishedProc in
            guard let self else { return }
            self.stateLock.lock()
            let isCurrent = (self.caffeinateProcess === finishedProc)
            self.stateLock.unlock()
            if isCurrent {
                self.deactivate()
            }
        }

        do {
            try proc.run()
            caffeinateProcess = proc
        } catch {
            caffeinateProcess = nil
        }
    }

    private func installPowerSourceObserver() {
        let block = { [weak self] in
            guard let self else { return }
            self.stateLock.lock()
            guard self.hasAssertion, self.powerSourceRunLoopSource == nil else {
                self.stateLock.unlock()
                return
            }
            let box = WeakPowerSourceBox(self)
            let boxPtr = Unmanaged.passRetained(box).toOpaque()
            self.stateLock.unlock()

            let callback: IOPowerSourceCallbackType = { context in
                guard let context else { return }
                let box = Unmanaged<WeakPowerSourceBox>.fromOpaque(context).takeUnretainedValue()
                guard let module = box.get() else { return }
                _ = module.evaluateLowBatteryProtection()
            }
            if let source = IOPSNotificationCreateRunLoopSource(callback, boxPtr)?.takeRetainedValue() {
                self.stateLock.lock()
                if self.hasAssertion && self.powerSourceRunLoopSource == nil {
                    self.powerSourceRunLoopSource = source
                    self.powerSourceCallbackBox = box
                    self.powerSourceContextPtr = boxPtr
                    self.stateLock.unlock()
                    CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
                } else {
                    self.stateLock.unlock()
                    box.clear()
                    CFRunLoopSourceInvalidate(source)
                    Unmanaged<WeakPowerSourceBox>.fromOpaque(boxPtr).release()
                }
            } else {
                box.clear()
                Unmanaged<WeakPowerSourceBox>.fromOpaque(boxPtr).release()
            }
        }
        if Thread.isMainThread {
            block()
        } else {
            DispatchQueue.main.async(execute: block)
        }
    }

    private func removePowerSourceObserver() {
        stateLock.lock()
        let source = powerSourceRunLoopSource
        let box = powerSourceCallbackBox
        let boxPtr = powerSourceContextPtr
        powerSourceRunLoopSource = nil
        powerSourceCallbackBox = nil
        powerSourceContextPtr = nil
        stateLock.unlock()

        box?.clear()
        guard let source else {
            if let boxPtr {
                Unmanaged<WeakPowerSourceBox>.fromOpaque(boxPtr).release()
            }
            return
        }

        let cleanup = {
            CFRunLoopSourceInvalidate(source)
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
            if let boxPtr {
                Unmanaged<WeakPowerSourceBox>.fromOpaque(boxPtr).release()
            }
        }
        if Thread.isMainThread {
            cleanup()
        } else {
            DispatchQueue.main.async(execute: cleanup)
        }
    }

    private func currentSnapshot() -> (isActive: Bool, preventDisplaySleep: Bool, remainingSeconds: Int?, expiresAt: Date?) {
        stateLock.lock()
        defer { stateLock.unlock() }
        return (hasAssertion, lockedPreventDisplaySleep, lockedRemainingSeconds, lockedExpiresAt)
    }

    private func startCountdownTimerLocked(expiresAt target: Date) {
        let timer = DispatchSource.makeTimerSource(queue: timerQueue)
        timer.schedule(deadline: .now() + 1.0, repeating: 1.0, leeway: .milliseconds(150))
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            let rem = Int(ceil(target.timeIntervalSinceNow))
            if rem <= 0 {
                self.stateLock.lock()
                let stillMatches = self.hasAssertion && self.lockedExpiresAt == target
                self.stateLock.unlock()
                if stillMatches {
                    self.deactivate()
                }
            } else {
                self.stateLock.lock()
                let stillMatches = self.hasAssertion && self.lockedExpiresAt == target
                if stillMatches {
                    self.lockedRemainingSeconds = rem
                }
                self.stateLock.unlock()
                guard stillMatches else { return }
                let label = Self.formatStatusLabel(isActive: true, remainingSeconds: rem)
                self.publishOnMain { [weak self] in
                    guard let self else { return }
                    self.stateLock.lock()
                    let activeMatch = self.hasAssertion && self.lockedExpiresAt == target
                    self.stateLock.unlock()
                    guard activeMatch else { return }
                    self.remainingSeconds = rem
                    self.activeLabel = label
                }
            }
        }
        countdownTimer = timer
        timer.resume()
    }

    private func startBatteryWatchdogTimerLocked() {
        let timer = DispatchSource.makeTimerSource(queue: timerQueue)
        timer.schedule(deadline: .now() + 30.0, repeating: 30.0, leeway: .seconds(5))
        timer.setEventHandler { [weak self] in
            _ = self?.evaluateLowBatteryProtection()
        }
        batteryWatchdogTimer = timer
        timer.resume()
    }

    private func releaseAssertionLocked() {
        if let proc = caffeinateProcess {
            proc.terminationHandler = nil
            if proc.isRunning {
                proc.terminate()
            }
            caffeinateProcess = nil
        }
        if hasAssertion {
            IOPMAssertionRelease(assertionID)
            assertionID = 0
            hasAssertion = false
        }
    }

    private func cancelTimersLocked() {
        countdownTimer?.cancel()
        countdownTimer = nil
        batteryWatchdogTimer?.cancel()
        batteryWatchdogTimer = nil
    }

    private static func formatStatusLabel(isActive: Bool, remainingSeconds: Int?) -> String {
        guard isActive else { return "未开启" }
        if let rem = remainingSeconds {
            return "剩余 \(formatCountdown(rem))"
        }
        return "持续防休眠"
    }

    private func publishOnMain(_ block: @escaping () -> Void) {
        if Thread.isMainThread {
            block()
        } else {
            DispatchQueue.main.async(execute: block)
        }
    }
}
