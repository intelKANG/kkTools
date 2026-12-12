import Foundation
import AppKit
import ApplicationServices
import CoreGraphics
import CoreAudio
import Carbon
import Darwin
import IOKit.pwr_mgt
import Combine

// MARK: - Usage Query Models

public struct UsageDailyTotal: Identifiable, Equatable, Sendable {
    public var id: String { dayKey }
    public let dayKey: String
    public let activeSeconds: TimeInterval
    public let mediaSeconds: TimeInterval

    public var totalSeconds: TimeInterval { activeSeconds + mediaSeconds }

    public init(dayKey: String, activeSeconds: TimeInterval, mediaSeconds: TimeInterval) {
        self.dayKey = dayKey
        self.activeSeconds = activeSeconds
        self.mediaSeconds = mediaSeconds
    }
}

public struct UsageAppStat: Identifiable, Equatable, Sendable {
    public var id: String { bundleId }
    public let bundleId: String
    public let appName: String
    public let category: String
    public let activeSeconds: TimeInterval
    public let mediaSeconds: TimeInterval

    public var totalSeconds: TimeInterval { activeSeconds + mediaSeconds }

    public init(bundleId: String, appName: String, category: String, activeSeconds: TimeInterval, mediaSeconds: TimeInterval) {
        self.bundleId = bundleId
        self.appName = appName
        self.category = category
        self.activeSeconds = activeSeconds
        self.mediaSeconds = mediaSeconds
    }
}

public struct UsageDomainStat: Identifiable, Equatable, Sendable {
    public var id: String { domain }
    public let domain: String
    public let category: String
    public let activeSeconds: TimeInterval
    public let mediaSeconds: TimeInterval

    public var totalSeconds: TimeInterval { activeSeconds + mediaSeconds }

    public init(domain: String, category: String, activeSeconds: TimeInterval, mediaSeconds: TimeInterval) {
        self.domain = domain
        self.category = category
        self.activeSeconds = activeSeconds
        self.mediaSeconds = mediaSeconds
    }
}

public struct UsageHourlyBucket: Identifiable, Equatable, Sendable {
    public var id: Int { hour }
    public let hour: Int
    public let activeSeconds: TimeInterval
    public let mediaSeconds: TimeInterval

    public init(hour: Int, activeSeconds: TimeInterval, mediaSeconds: TimeInterval) {
        self.hour = hour
        self.activeSeconds = activeSeconds
        self.mediaSeconds = mediaSeconds
    }
}

public struct UsageSessionRecord: Identifiable, Equatable, Sendable {
    public let id: Int64
    public let startTs: TimeInterval
    public let endTs: TimeInterval
    public let dayKey: String
    public let appBundleId: String
    public let appName: String
    public let windowTitle: String
    public let domain: String
    public let category: String
    public let mode: String

    public var duration: TimeInterval { max(0, endTs - startTs) }

    public init(
        id: Int64,
        startTs: TimeInterval,
        endTs: TimeInterval,
        dayKey: String,
        appBundleId: String,
        appName: String,
        windowTitle: String,
        domain: String,
        category: String,
        mode: String
    ) {
        self.id = id
        self.startTs = startTs
        self.endTs = endTs
        self.dayKey = dayKey
        self.appBundleId = appBundleId
        self.appName = appName
        self.windowTitle = windowTitle
        self.domain = domain
        self.category = category
        self.mode = mode
    }
}

public struct UsageSummaryReport: Equatable, Sendable {
    public let days: Int
    public let startDayKey: String
    public let endDayKey: String
    public let activeSeconds: TimeInterval
    public let mediaSeconds: TimeInterval
    public let firstActiveTs: TimeInterval?
    public let lastActiveTs: TimeInterval?
    public let topApps: [UsageAppStat]
    public let topDomains: [UsageDomainStat]
    public let categorySeconds: [String: TimeInterval]

    public init(
        days: Int,
        startDayKey: String,
        endDayKey: String,
        activeSeconds: TimeInterval,
        mediaSeconds: TimeInterval,
        firstActiveTs: TimeInterval?,
        lastActiveTs: TimeInterval?,
        topApps: [UsageAppStat],
        topDomains: [UsageDomainStat],
        categorySeconds: [String: TimeInterval]
    ) {
        self.days = days
        self.startDayKey = startDayKey
        self.endDayKey = endDayKey
        self.activeSeconds = activeSeconds
        self.mediaSeconds = mediaSeconds
        self.firstActiveTs = firstActiveTs
        self.lastActiveTs = lastActiveTs
        self.topApps = topApps
        self.topDomains = topDomains
        self.categorySeconds = categorySeconds
    }
}

// MARK: - UsageTrackerModule

/// Active Computer Usage Tracker with AFK backtrack subtraction, passive media watch classification,
/// configurable day boundary (default 04:00), and thread-safe 1.5s-timeout Edge/Chrome/Safari/Arc/Brave domain tracking.
public final class UsageTrackerModule: ObservableObject, KKModule {
    public let id: String = KKModuleID.usage
    public let name: String = "用机时长"
    public let icon: String = "clock.badge.checkmark"

    @Published public private(set) var isRunning: Bool = false
    @Published public private(set) var todayActiveSeconds: TimeInterval = 0
    @Published public private(set) var todayMediaSeconds: TimeInterval = 0
    @Published public private(set) var currentMode: String = "active"
    @Published public private(set) var currentAppName: String = ""
    @Published public private(set) var currentDomain: String = ""

    private let db: Database
    private let settingsProvider: () -> SettingsSnapshot
    private let pollQueue = DispatchQueue(label: "com.kang.kktool.usage", qos: .utility)
    private static let pollQueueKey = DispatchSpecificKey<UInt8>()
    private var pollTimer: DispatchSourceTimer?

    private struct OpenSession {
        var rowId: Int64?
        var startTs: TimeInterval
        var endTs: TimeInterval
        var dayKey: String
        var bundleId: String
        var appName: String
        var windowTitle: String
        var domain: String
        var category: String
        var mode: String
    }

    private enum TrackerState {
        case active
        case media
        case idle
    }

    private var state: TrackerState = .idle
    private var openSession: OpenSession?
    private var lastPollTs: TimeInterval = 0
    private var isScreenLocked: Bool = false
    private var isDisplayAsleep: Bool = false
    private var isSystemAsleep: Bool = false
    private var isSessionActive: Bool = true

    // Event-driven browser URL cache (pollQueue-confined)
    private var lastQueriedBrowserBundle: String = ""
    private var lastQueriedBrowserPid: pid_t = 0
    private var lastQueriedWindowTitle: String = ""
    private var lastBrowserQueryTs: TimeInterval = 0
    private var cachedBrowserDomain: String = ""
    private var cachedBrowserIsPrivate: Bool = false
    private var deniedAutomationBundles: Set<String> = []
    private var promptedAutomationBundles: Set<String> = []
    private var arcQueryInFlight: Bool = false

    // Dedicated serial background queue for Arc AppleScript execution (never blocks main thread or pollQueue)
    private let arcScriptQueue = DispatchQueue(label: "com.kang.kktool.usagetracker.arcscript", qos: .utility)
    private var arcScript: NSAppleScript?

    private var workspaceObservers: [NSObjectProtocol] = []
    private var distributedObservers: [NSObjectProtocol] = []

    private static let pollIntervalSeconds: TimeInterval = 5.0
    private static let maxPollGapSeconds: TimeInterval = 20.0
    private static let emptyTitleBrowserRefreshInterval: TimeInterval = 15.0
    private static let appleEventTimeoutTicks: Int = 90 // 1.5s (60 ticks/sec)

    public static let lockAndSaverBundles: Set<String> = [
        "com.apple.loginwindow",
        "com.apple.ScreenSaver.Engine",
        "com.apple.ScreenSaver.iLife-Slideshow-Extension"
    ]

    public static let supportedBrowserBundles: Set<String> = [
        "com.microsoft.edgemac",
        "com.microsoft.edgemac.Beta",
        "com.microsoft.edgemac.Dev",
        "com.microsoft.edgemac.Canary",
        "com.google.Chrome",
        "com.google.Chrome.beta",
        "com.google.Chrome.dev",
        "com.google.Chrome.canary",
        "com.apple.Safari",
        "company.thebrowser.Browser",
        "com.brave.Browser"
    ]

    public static let mediaCapableBundles: Set<String> = [
        "com.microsoft.edgemac",
        "com.microsoft.edgemac.Beta",
        "com.microsoft.edgemac.Dev",
        "com.microsoft.edgemac.Canary",
        "com.google.Chrome",
        "com.google.Chrome.beta",
        "com.google.Chrome.dev",
        "com.google.Chrome.canary",
        "com.apple.Safari",
        "company.thebrowser.Browser",
        "com.brave.Browser",
        "org.mozilla.firefox",
        "com.colliderli.iina",
        "org.videolan.vlc",
        "com.apple.QuickTimePlayerX",
        "com.apple.TV",
        "io.mpv",
        "com.firecore.infuse",
        "com.apple.Music",
        "com.spotify.client",
        "com.netease.163music",
        "com.tencent.qqmusic",
        "us.zoom.xos",
        "com.tencent.meeting",
        "com.electron.lark",
        "tv.danmaku.bili"
    ]

    @MainActor
    public convenience init() {
        self.init(database: .shared, settings: SettingsStore.shared)
    }

    @MainActor
    public convenience init(database: Database = .shared, settings: SettingsStore) {
        self.init(database: database, settingsProvider: { settings.snapshot() })
    }

    public init(database: Database, settingsProvider: @escaping () -> SettingsSnapshot) {
        self.db = database
        self.settingsProvider = settingsProvider
        self.pollQueue.setSpecific(key: Self.pollQueueKey, value: 1)
        // Clean up any historical 0.0s or negative-duration zombie rows on init
        _ = try? self.db.execute("DELETE FROM usage_sessions WHERE end_ts <= start_ts;")
        refreshTodayPublishedStats()
    }

    deinit {
        pollTimer?.cancel()
        pollTimer = nil
        unregisterSystemObservers()
        if openSession != nil || state != .idle {
            let now = Date().timeIntervalSince1970
            let idleSec = Self.systemIdleSeconds()
            finalizeInactiveTransitionLocked(now: now, idleSeconds: idleSec, publishUI: false)
        }
    }

    // MARK: - KKModule Lifecycle

    public func start() {
        runOnPollQueueSync {
            guard pollTimer == nil else { return }
            isScreenLocked = Self.querySystemScreenLocked()
            isDisplayAsleep = false
            isSystemAsleep = false
            isSessionActive = Self.querySystemSessionOnConsole()
            lastPollTs = Date().timeIntervalSince1970

            registerSystemObservers()

            let timer = DispatchSource.makeTimerSource(queue: pollQueue)
            timer.schedule(deadline: .now() + 1.0, repeating: Self.pollIntervalSeconds, leeway: .milliseconds(500))
            timer.setEventHandler { [weak self] in
                self?.pollTick()
            }
            pollTimer = timer
            timer.resume()
        }

        publishOnMain {
            self.isRunning = true
        }
        refreshTodayPublishedStats()
    }

    public func stop() {
        let now = Date().timeIntervalSince1970
        let idleSec = Self.systemIdleSeconds()
        runOnPollQueueSync {
            let wasRunning = (pollTimer != nil)
            pollTimer?.cancel()
            pollTimer = nil
            unregisterSystemObservers()
            if wasRunning || openSession != nil || state != .idle {
                finalizeInactiveTransitionLocked(now: now, idleSeconds: idleSec)
            }
        }
        publishOnMain {
            self.isRunning = false
            self.currentMode = "idle"
            self.currentAppName = ""
            self.currentDomain = ""
        }
    }

    /// Deterministically handle pre-lock / pre-sleep / display-sleep / stop transition by subtracting
    /// current AFK idle time (`effectiveNow = now - idleSeconds`) before closing active sessions.
    public func handleSystemInactive(now: TimeInterval = Date().timeIntervalSince1970, idleSeconds: TimeInterval? = nil) {
        let idle = idleSeconds ?? Self.systemIdleSeconds()
        runOnPollQueueSync {
            self.finalizeInactiveTransitionLocked(now: now, idleSeconds: idle)
        }
    }

    // MARK: - MCP Tools

    public var mcpTools: [KKMCPTool] {
        [
            KKMCPTool(
                name: "usage_summary",
                description: "查询用机时长统计摘要，包括主动操作时长、被动媒体观看时长、高频应用、高频浏览器域名及当日首尾活跃时间。",
                inputSchema: [
                    "type": "object",
                    "properties": [
                        "days": [
                            "type": "integer",
                            "description": "统计最近几天（默认 1 表示今天，最大 90）",
                            "default": 1
                        ]
                    ]
                ],
                isWriteOperation: false,
                handler: { [weak self] args in
                    guard let self else { throw KKError("UsageTrackerModule unavailable") }
                    let rawDays = (args["days"] as? Int) ?? (args["days"] as? Double).map(Int.init) ?? 1
                    let days = min(max(1, rawDays), 90)
                    let report = self.querySummary(days: days)
                    let snap = self.settingsProvider()
                    let iso = ISO8601DateFormatter()
                    iso.timeZone = .current

                    let topApps: [[String: Any]] = report.topApps.prefix(15).map { app in
                        [
                            "bundle_id": app.bundleId,
                            "app_name": app.appName,
                            "category": app.category,
                            "active_minutes": Self.round1(app.activeSeconds / 60.0),
                            "media_minutes": Self.round1(app.mediaSeconds / 60.0)
                        ]
                    }
                    let topDomains: [[String: Any]] = report.topDomains.prefix(15).map { dom in
                        [
                            "domain": dom.domain,
                            "category": dom.category,
                            "active_minutes": Self.round1(dom.activeSeconds / 60.0),
                            "media_minutes": Self.round1(dom.mediaSeconds / 60.0)
                        ]
                    }

                    var payload: [String: Any] = [
                        "days": report.days,
                        "start_day": report.startDayKey,
                        "end_day": report.endDayKey,
                        "day_boundary_hour": snap.usageDayBoundaryHour,
                        "active_minutes": Self.round1(report.activeSeconds / 60.0),
                        "media_minutes": Self.round1(report.mediaSeconds / 60.0),
                        "active_seconds": Int(report.activeSeconds.rounded()),
                        "media_seconds": Int(report.mediaSeconds.rounded()),
                        "top_apps": topApps,
                        "top_domains": topDomains
                    ]
                    if let first = report.firstActiveTs {
                        payload["first_active"] = iso.string(from: Date(timeIntervalSince1970: first))
                    } else {
                        payload["first_active"] = NSNull()
                    }
                    if let last = report.lastActiveTs {
                        payload["last_active"] = iso.string(from: Date(timeIntervalSince1970: last))
                    } else {
                        payload["last_active"] = NSNull()
                    }
                    return payload
                }
            ),
            KKMCPTool(
                name: "usage_timeline",
                description: "查询指定日期合并后的用机时间线记录（按 YYYY-MM-DD，默认今天）。",
                inputSchema: [
                    "type": "object",
                    "properties": [
                        "date": [
                            "type": "string",
                            "description": "查询日期 YYYY-MM-DD（可选，默认为当前统计日）"
                        ]
                    ]
                ],
                isWriteOperation: false,
                handler: { [weak self] args in
                    guard let self else { throw KKError("UsageTrackerModule unavailable") }
                    let dateArg = (args["date"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                    let targetDay = (dateArg?.isEmpty == false) ? dateArg! : self.currentDayKey()
                    let sessions = self.queryTimeline(dayKey: targetDay)
                    let tf = DateFormatter()
                    tf.locale = Locale(identifier: "en_US_POSIX")
                    tf.timeZone = .current
                    tf.dateFormat = "HH:mm:ss"

                    let items: [[String: Any]] = sessions.map { s in
                        [
                            "start_ts": s.startTs,
                            "end_ts": s.endTs,
                            "start_time": tf.string(from: Date(timeIntervalSince1970: s.startTs)),
                            "end_time": tf.string(from: Date(timeIntervalSince1970: s.endTs)),
                            "duration_sec": Int(s.duration.rounded()),
                            "app_bundle_id": s.appBundleId,
                            "app_name": s.appName,
                            "window_title": s.windowTitle,
                            "domain": s.domain,
                            "category": s.category,
                            "mode": s.mode
                        ]
                    }
                    return [
                        "date": targetDay,
                        "session_count": items.count,
                        "sessions": items
                    ] as [String: Any]
                }
            )
        ]
    }

    // MARK: - Pure Testable Helpers

    /// Compute the logical day key (`YYYY-MM-DD`) applying `boundaryHour` (e.g., 04:00 -> 02:30 belongs to previous day).
    /// Uses Calendar hour comparison + day arithmetic so DST transitions never shift the boundary by an hour.
    public static func dayKey(for date: Date, boundaryHour: Int, calendar: Calendar = .current) -> String {
        let clampedBoundary = min(max(0, boundaryHour), 23)
        let hour = calendar.component(.hour, from: date)
        let logicalDate: Date
        if hour < clampedBoundary, let prev = calendar.date(byAdding: .day, value: -1, to: date) {
            logicalDate = prev
        } else {
            logicalDate = date
        }
        let comps = calendar.dateComponents([.year, .month, .day], from: logicalDate)
        let y = comps.year ?? 1970
        let m = comps.month ?? 1
        let d = comps.day ?? 1
        return String(format: "%04d-%02d-%02d", y, m, d)
    }

    /// Backtrack subtraction math: when transitioning Active -> Idle after `idleSeconds >= threshold`,
    /// roll `end_ts` back to `now - idleSeconds` (never earlier than `sessionStart` or later than `currentEnd`).
    public static func backtrackedEndTimestamp(
        sessionStart: TimeInterval,
        currentEnd: TimeInterval,
        idleDetectedAt: TimeInterval,
        idleSeconds: TimeInterval,
        threshold: TimeInterval
    ) -> TimeInterval {
        guard idleSeconds >= threshold else { return currentEnd }
        let cutoff = idleDetectedAt - idleSeconds
        return max(sessionStart, min(currentEnd, cutoff))
    }

    private static let allowedWebSchemes: Set<String> = ["http", "https", "ws", "wss", "ftp"]

    /// Strip query strings, paths, credentials, internal browser schemes (`edge://newtab`, `chrome-extension://`),
    /// and leading `www.` to keep only a clean web host/domain (tolerant of raw spaces/Unicode in URL queries).
    public static func extractCleanDomain(from rawURL: String) -> String {
        var trimmed = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        if trimmed == "__INPRIVATE__" { return "(InPrivate)" }
        if trimmed.lowercased().hasPrefix("view-source:") {
            trimmed = String(trimmed.dropFirst("view-source:".count)).trimmingCharacters(in: .whitespacesAndNewlines)
        }

        let resolvedURL: URL? = {
            if let direct = URL(string: trimmed), direct.host != nil {
                return direct
            }
            // Fallback when query/path carries unescaped spaces or raw Unicode from browser AppleEvents
            if let schemeRange = trimmed.range(of: "://") {
                let afterScheme = trimmed[schemeRange.upperBound...]
                let authorityEnd = afterScheme.firstIndex(where: { $0 == "/" || $0 == "?" || $0 == "#" }) ?? afterScheme.endIndex
                let authorityOnly = String(trimmed[..<authorityEnd])
                return URL(string: authorityOnly)
            }
            return nil
        }()

        guard let url = resolvedURL,
              let scheme = url.scheme?.lowercased(),
              allowedWebSchemes.contains(scheme),
              var host = url.host?.lowercased(),
              !host.isEmpty else {
            return ""
        }
        while host.hasSuffix(".") && host.count > 1 {
            host.removeLast()
        }
        if host.hasPrefix("www.") && host.count > 4 {
            host = String(host.dropFirst(4))
        }
        return host
    }

    /// Returns true when the bundle identifier belongs to macOS Lock Screen or Screen Saver.
    public static func isIgnoredLockOrSaverBundle(_ bundleId: String) -> Bool {
        if lockAndSaverBundles.contains(bundleId) { return true }
        let lower = bundleId.lowercased()
        return lower == "com.apple.loginwindow" || lower.hasPrefix("com.apple.screensaver")
    }

    /// Deterministic category tagging (`dev`, `docs`, `video`, `chat`, `browser`, `other`).
    public static func categorize(bundleId: String, domain: String) -> String {
        let b = bundleId.lowercased()
        let d = domain.lowercased()

        if !d.isEmpty && d != "(inprivate)" {
            let videoDomains = ["bilibili.com", "youtube.com", "youtu.be", "netflix.com", "twitch.tv", "douyu.com", "huya.com", "iqiyi.com", "v.qq.com", "youku.com", "vimeo.com", "tiktok.com", "douyin.com"]
            if videoDomains.contains(where: { d == $0 || d.hasSuffix("." + $0) }) { return "video" }

            let devDomains = ["github.com", "gitlab.com", "stackoverflow.com", "developer.apple.com", "npmjs.com", "pypi.org", "crates.io", "docs.rs", "swift.org", "localhost", "127.0.0.1", "vercel.com", "cloudflare.com", "huggingface.co", "leetcode.com", "leetcode.cn", "juejin.cn", "csdn.net", "docker.com"]
            if devDomains.contains(where: { d == $0 || d.hasSuffix("." + $0) }) { return "dev" }

            let docsDomains = ["notion.so", "docs.google.com", "feishu.cn", "yuque.com", "wikipedia.org", "zhihu.com", "medium.com", "substack.com", "arxiv.org", "readthedocs.io", "developer.mozilla.org"]
            if docsDomains.contains(where: { d == $0 || d.hasSuffix("." + $0) }) { return "docs" }

            let chatDomains = ["mail.google.com", "outlook.live.com", "slack.com", "discord.com", "web.telegram.org", "x.com", "twitter.com", "reddit.com", "weibo.com", "xiaohongshu.com"]
            if chatDomains.contains(where: { d == $0 || d.hasSuffix("." + $0) }) { return "chat" }
        }

        let devBundles = ["com.apple.dt.xcode", "com.microsoft.vscode", "com.todesktop.230313mzl4w4u92", "dev.zed.zed", "com.apple.terminal", "com.googlecode.iterm2", "com.mitchellh.ghostty", "dev.warp.warp-stable", "com.jetbrains.", "com.docker.docker", "com.postmanlabs.mac", "com.tinyapp.tableplus", "com.danpristupov.fork", "com.google.antigravity"]
        if devBundles.contains(where: { b == $0 || b.hasPrefix($0) }) { return "dev" }

        let docsBundles = ["com.apple.iwork.", "com.microsoft.word", "com.microsoft.excel", "com.microsoft.powerpoint", "notion.id", "md.obsidian", "abnerworks.typora", "net.shinyfrog.bear", "com.apple.notes", "com.apple.preview", "com.readdle.pdfexpert", "com.kingsoft.wpsoffice"]
        if docsBundles.contains(where: { b == $0 || b.hasPrefix($0) }) { return "docs" }

        let videoBundles = ["com.colliderli.iina", "org.videolan.vlc", "com.apple.quicktimeplayerx", "com.apple.tv", "io.mpv", "com.firecore.infuse", "tv.danmaku.bili"]
        if videoBundles.contains(where: { b == $0 || b.hasPrefix($0) }) { return "video" }

        let chatBundles = ["com.tencent.xinwechat", "com.tencent.qq", "com.tinyspeck.slackmacgap", "com.hnc.discord", "ru.keepcoder.telegram", "com.electron.lark", "com.alibaba.dingtalkmac", "com.apple.mobilesms", "com.apple.mail", "com.readdle.smartemail-macos", "us.zoom.xos", "com.tencent.meeting", "com.microsoft.teams"]
        if chatBundles.contains(where: { b == $0 || b.hasPrefix($0) }) { return "chat" }

        let browserBundles = ["com.microsoft.edgemac", "com.apple.safari", "company.thebrowser.browser", "com.brave.browser", "org.mozilla.firefox", "com.google.chrome"]
        if browserBundles.contains(where: { b == $0 || b.hasPrefix($0) }) { return "browser" }

        return "other"
    }

    /// Format seconds into concise tabular-friendly string (e.g. `3h 12m` or `45m`).
    public static func formatDuration(_ seconds: TimeInterval) -> String {
        let totalMinutes = Int(max(0, seconds) / 60)
        let hours = totalMinutes / 60
        let mins = totalMinutes % 60
        if hours > 0 {
            return "\(hours)h \(mins)m"
        }
        return "\(mins)m"
    }

    // MARK: - Testable Core Step Engine

    /// Process a single observation sample (exposed publicly for deterministic unit testing).
    public func processSample(
        now: TimeInterval,
        idleSeconds: TimeInterval,
        frontBundleId: String,
        frontAppName: String,
        windowTitle: String,
        domain: String,
        isMediaSignalActive: Bool,
        screenLocked: Bool = false
    ) {
        runOnPollQueueSync {
            self.processSampleLocked(
                now: now,
                idleSeconds: idleSeconds,
                frontBundleId: frontBundleId,
                frontAppName: frontAppName,
                windowTitle: windowTitle,
                domain: domain,
                isMediaSignalActive: isMediaSignalActive,
                screenLocked: screenLocked
            )
        }
    }

    // MARK: - Polling Implementation

    private func pollTick() {
        let now = Date().timeIntervalSince1970
        defer { lastPollTs = now }

        let idleSeconds = Self.systemIdleSeconds()

        // Keep lock/session state synchronized with WindowServer in case a distributed notification was missed
        let liveLocked = Self.querySystemScreenLocked()
        if liveLocked {
            isScreenLocked = true
        } else if isScreenLocked {
            isScreenLocked = false
        }

        if isSystemAsleep || isDisplayAsleep || isScreenLocked || !isSessionActive {
            finalizeInactiveTransitionLocked(now: now, idleSeconds: idleSeconds)
            return
        }

        // Guard against sleep/suspend gaps where the system didn't deliver willSleep first
        if lastPollTs > 0 && (now - lastPollTs) > Self.maxPollGapSeconds {
            closeOpenSessionLocked(at: nil)
            state = .idle
            clearBrowserCacheLocked()
        }

        let snap = settingsProvider()
        let threshold = TimeInterval(max(15, snap.usageIdleThresholdSec))

        let frontApp = NSWorkspace.shared.frontmostApplication
        let bundleId = frontApp?.bundleIdentifier ?? ""
        let appName = frontApp?.localizedName ?? bundleId
        let pid = frontApp?.processIdentifier ?? 0

        if Self.isIgnoredLockOrSaverBundle(bundleId) {
            finalizeInactiveTransitionLocked(now: now, idleSeconds: idleSeconds)
            return
        }

        let winInfo = Self.focusedWindowInfo(pid: pid, bundleId: bundleId)
        var windowTitle = winInfo.title
        var domain = ""

        if Self.supportedBrowserBundles.contains(bundleId), pid > 0 {
            let result = queryBrowserDomainEventDriven(
                bundleId: bundleId,
                pid: pid,
                windowTitle: windowTitle,
                isAXPrivateWindow: winInfo.isPrivateWindow,
                now: now
            )
            domain = result.domain
            if result.isPrivate {
                domain = "(InPrivate)"
                windowTitle = ""
            }
        } else {
            clearBrowserCacheLocked()
        }

        let isMediaSignal: Bool
        if idleSeconds >= threshold && Self.mediaCapableBundles.contains(bundleId) {
            let ownPID = ProcessInfo.processInfo.processIdentifier
            isMediaSignal = Self.isAudioOutputRunning()
                || Self.hasExternalDisplaySleepAssertion(
                    excludingPID: ownPID,
                    frontmostPID: pid,
                    frontmostBundleId: bundleId
                )
        } else {
            isMediaSignal = false
        }

        processSampleLocked(
            now: now,
            idleSeconds: idleSeconds,
            frontBundleId: bundleId,
            frontAppName: appName,
            windowTitle: windowTitle,
            domain: domain,
            isMediaSignalActive: isMediaSignal,
            screenLocked: isScreenLocked
        )
    }

    private func processSampleLocked(
        now: TimeInterval,
        idleSeconds: TimeInterval,
        frontBundleId: String,
        frontAppName: String,
        windowTitle: String,
        domain: String,
        isMediaSignalActive: Bool,
        screenLocked: Bool
    ) {
        if screenLocked || Self.isIgnoredLockOrSaverBundle(frontBundleId) {
            finalizeInactiveTransitionLocked(now: now, idleSeconds: idleSeconds)
            return
        }

        let snap = settingsProvider()
        let threshold = TimeInterval(max(15, snap.usageIdleThresholdSec))
        let boundaryHour = snap.usageDayBoundaryHour
        let dayKey = Self.dayKey(for: Date(timeIntervalSince1970: now), boundaryHour: boundaryHour)

        if idleSeconds < threshold {
            // Active user interaction
            if state == .media {
                closeOpenSessionLocked(at: now)
            }
            state = .active
            let category = Self.categorize(bundleId: frontBundleId, domain: domain)
            recordOrExtendSessionLocked(
                now: now,
                startOverride: nil,
                dayKey: dayKey,
                bundleId: frontBundleId,
                appName: frontAppName,
                windowTitle: windowTitle,
                domain: domain,
                category: category,
                mode: "active"
            )
            publishLiveState(mode: "active", appName: frontAppName, domain: domain)
            refreshTodayPublishedStats()
            return
        }

        // idleSeconds >= threshold: Active -> Idle backtrack subtraction!
        let cutoffTs = now - idleSeconds
        let wasActive = (state == .active)
        if wasActive {
            backtrackActiveSessionsLocked(to: cutoffTs, idleDetectedAt: now, idleSeconds: idleSeconds, threshold: threshold)
            openSession = nil
        }

        if isMediaSignalActive && Self.mediaCapableBundles.contains(frontBundleId) {
            let category = Self.categorize(bundleId: frontBundleId, domain: domain)
            let mediaStart = wasActive ? cutoffTs : now
            let mediaDayKey = Self.dayKey(for: Date(timeIntervalSince1970: now), boundaryHour: boundaryHour)
            state = .media
            recordOrExtendSessionLocked(
                now: now,
                startOverride: wasActive ? mediaStart : nil,
                dayKey: mediaDayKey,
                bundleId: frontBundleId,
                appName: frontAppName,
                windowTitle: windowTitle,
                domain: domain,
                category: category,
                mode: "media"
            )
            publishLiveState(mode: "media", appName: frontAppName, domain: domain)
            refreshTodayPublishedStats()
        } else {
            if state == .media {
                closeOpenSessionLocked(at: now)
            }
            state = .idle
            publishLiveState(mode: "idle", appName: "", domain: "")
            if wasActive {
                refreshTodayPublishedStats()
            }
        }
    }

    /// Backtrack open & trailing active sessions to the exact timestamp of last user input (`now - idleSeconds`),
    /// guaranteeing leaving the desk repeatedly never inflates active time.
    private func backtrackActiveSessionsLocked(
        to cutoffTs: TimeInterval,
        idleDetectedAt: TimeInterval,
        idleSeconds: TimeInterval,
        threshold: TimeInterval
    ) {
        _ = try? db.inTransaction {
            if let open = openSession, open.mode == "active" {
                let newEnd = Self.backtrackedEndTimestamp(
                    sessionStart: open.startTs,
                    currentEnd: open.endTs,
                    idleDetectedAt: idleDetectedAt,
                    idleSeconds: idleSeconds,
                    threshold: threshold
                )
                if newEnd <= open.startTs + 0.05 {
                    if let rid = open.rowId {
                        try db.execute("DELETE FROM usage_sessions WHERE id = ?;", params: [rid])
                    }
                } else if let rid = open.rowId {
                    try db.execute("UPDATE usage_sessions SET end_ts = ? WHERE id = ?;", params: [newEnd, rid])
                } else {
                    try db.execute(
                        """
                        INSERT INTO usage_sessions (start_ts, end_ts, day_key, app_bundle_id, app_name, window_title, domain, category, mode)
                        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?);
                        """,
                        params: [open.startTs, newEnd, open.dayKey, open.bundleId, open.appName, open.windowTitle, open.domain, open.category, open.mode]
                    )
                }
            }

            // Also clamp/remove any trailing active sessions created after cutoffTs (e.g. a notification window popped up while AFK)
            try db.execute(
                "DELETE FROM usage_sessions WHERE mode = 'active' AND start_ts >= ?;",
                params: [cutoffTs]
            )
            try db.execute(
                "UPDATE usage_sessions SET end_ts = ? WHERE mode = 'active' AND start_ts < ? AND end_ts > ?;",
                params: [cutoffTs, cutoffTs, cutoffTs]
            )
            try db.execute("DELETE FROM usage_sessions WHERE end_ts <= start_ts;")
        }
    }

    /// Subtract AFK tail (`now - idleSeconds`) and flush/clean `openSession` + trailing active rows before
    /// entering sleep, display sleep, screen lock, session resign, or module stop.
    private func finalizeInactiveTransitionLocked(now: TimeInterval, idleSeconds: TimeInterval, publishUI: Bool = true) {
        // Avoid redundant SQLite writes/queries and @Published churn when already idle (e.g. asleep/locked ticks)
        guard state != .idle || openSession != nil else { return }

        let clampedIdle = max(0, idleSeconds)
        let effectiveNow = now - clampedIdle

        if state == .active {
            let capturedOpen = openSession
            openSession = nil
            _ = try? db.inTransaction {
                if let open = capturedOpen {
                    let maxAllowedEnd = open.endTs + Self.maxPollGapSeconds
                    let boundedTarget = min(effectiveNow, maxAllowedEnd)
                    let finalEnd = max(open.startTs, boundedTarget)
                    if finalEnd <= open.startTs + 0.05 {
                        if let rid = open.rowId {
                            try db.execute("DELETE FROM usage_sessions WHERE id = ?;", params: [rid])
                        }
                    } else if let rid = open.rowId {
                        try db.execute("UPDATE usage_sessions SET end_ts = ? WHERE id = ?;", params: [finalEnd, rid])
                    } else {
                        try db.execute(
                            """
                            INSERT INTO usage_sessions (start_ts, end_ts, day_key, app_bundle_id, app_name, window_title, domain, category, mode)
                            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?);
                            """,
                            params: [open.startTs, finalEnd, open.dayKey, open.bundleId, open.appName, open.windowTitle, open.domain, open.category, open.mode]
                        )
                    }
                }
                try db.execute(
                    "DELETE FROM usage_sessions WHERE mode = 'active' AND start_ts >= ?;",
                    params: [effectiveNow]
                )
                try db.execute(
                    "UPDATE usage_sessions SET end_ts = ? WHERE mode = 'active' AND start_ts < ? AND end_ts > ?;",
                    params: [effectiveNow, effectiveNow, effectiveNow]
                )
                try db.execute("DELETE FROM usage_sessions WHERE end_ts <= start_ts;")
            }
        } else if state == .media {
            closeOpenSessionLocked(at: now)
        } else {
            closeOpenSessionLocked(at: nil)
        }

        state = .idle
        clearBrowserCacheLocked()
        if publishUI {
            publishLiveState(mode: "idle", appName: "", domain: "")
            refreshTodayPublishedStats()
        }
    }

    private func recordOrExtendSessionLocked(
        now: TimeInterval,
        startOverride: TimeInterval?,
        dayKey: String,
        bundleId: String,
        appName: String,
        windowTitle: String,
        domain: String,
        category: String,
        mode: String
    ) {
        guard !bundleId.isEmpty, !Self.isIgnoredLockOrSaverBundle(bundleId) else { return }

        if var current = openSession,
           current.dayKey == dayKey,
           current.bundleId == bundleId,
           current.domain == domain,
           current.windowTitle == windowTitle,
           current.mode == mode,
           (now - current.endTs) <= Self.maxPollGapSeconds {
            current.endTs = max(current.endTs, now)
            if current.endTs > current.startTs + 0.05 {
                if let rid = current.rowId {
                    _ = try? db.execute(
                        "UPDATE usage_sessions SET end_ts = ? WHERE id = ?;",
                        params: [current.endTs, rid]
                    )
                } else if let insertedId = insertSessionRowLocked(current) {
                    current.rowId = insertedId
                }
            }
            openSession = current
            return
        }

        // Flush previous contiguous session cleanly up to `now` so its final seconds are preserved
        // and zero-duration rows never remain in SQLite.
        let startTs: TimeInterval
        if let override = startOverride {
            closeOpenSessionLocked(at: nil)
            startTs = min(override, now)
        } else if let prev = openSession,
                  prev.mode == mode,
                  prev.dayKey == dayKey,
                  (now - prev.endTs) <= Self.maxPollGapSeconds {
            closeOpenSessionLocked(at: now)
            startTs = now
        } else {
            closeOpenSessionLocked(at: nil)
            startTs = now
        }

        let endTs = max(startTs, now)
        var session = OpenSession(
            rowId: nil,
            startTs: startTs,
            endTs: endTs,
            dayKey: dayKey,
            bundleId: bundleId,
            appName: appName,
            windowTitle: windowTitle,
            domain: domain,
            category: category,
            mode: mode
        )
        // Defer SQLite INSERT until endTs > startTs so 0.0s zombie rows can never exist
        if endTs > startTs + 0.05 {
            session.rowId = insertSessionRowLocked(session)
        }
        openSession = session
    }

    private func insertSessionRowLocked(_ session: OpenSession) -> Int64? {
        guard session.endTs > session.startTs else { return nil }
        return try? db.execute(
            """
            INSERT INTO usage_sessions (start_ts, end_ts, day_key, app_bundle_id, app_name, window_title, domain, category, mode)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?);
            """,
            params: [
                session.startTs,
                session.endTs,
                session.dayKey,
                session.bundleId,
                session.appName,
                session.windowTitle,
                session.domain,
                session.category,
                session.mode
            ]
        )
    }

    private func closeOpenSessionLocked(at endTs: TimeInterval? = nil) {
        guard var current = openSession else { return }
        openSession = nil

        let targetEnd: TimeInterval
        if let explicitEnd = endTs {
            if explicitEnd >= current.endTs {
                targetEnd = min(explicitEnd, current.endTs + Self.maxPollGapSeconds)
            } else {
                targetEnd = max(current.startTs, explicitEnd)
            }
        } else {
            targetEnd = current.endTs
        }

        if targetEnd <= current.startTs + 0.05 {
            if let rid = current.rowId {
                _ = try? db.execute("DELETE FROM usage_sessions WHERE id = ?;", params: [rid])
            }
            return
        }

        current.endTs = targetEnd
        if let rid = current.rowId {
            _ = try? db.execute("UPDATE usage_sessions SET end_ts = ? WHERE id = ?;", params: [targetEnd, rid])
        } else {
            _ = insertSessionRowLocked(current)
        }
    }

    private func clearBrowserCacheLocked() {
        lastQueriedBrowserBundle = ""
        lastQueriedBrowserPid = 0
        lastQueriedWindowTitle = ""
        lastBrowserQueryTs = 0
        cachedBrowserDomain = ""
        cachedBrowserIsPrivate = false
    }

    // MARK: - System Probes (Idle, Lock State, Audio, IOPM, AX, Direct 1.5s AppleEvents)

    private static func systemIdleSeconds() -> TimeInterval {
        guard let anyEvent = CGEventType(rawValue: ~0) else { return 0 }
        let sec = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: anyEvent)
        return max(0, sec)
    }

    private static func querySystemScreenLocked() -> Bool {
        guard let dict = CGSessionCopyCurrentDictionary() as? [String: Any] else {
            return false
        }
        return (dict["CGSSessionScreenIsLocked"] as? Bool) ?? false
    }

    private static func querySystemSessionOnConsole() -> Bool {
        guard let dict = CGSessionCopyCurrentDictionary() as? [String: Any] else {
            return true
        }
        return (dict["kCGSessionOnConsoleKey"] as? Bool) ?? true
    }

    private static func focusedWindowInfo(pid: pid_t, bundleId: String) -> (title: String, isPrivateWindow: Bool) {
        guard pid > 0, AXIsProcessTrusted() else { return ("", false) }
        let appElement = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(appElement, 0.5)
        var focusedWindow: CFTypeRef?
        let winErr = AXUIElementCopyAttributeValue(appElement, kAXFocusedWindowAttribute as CFString, &focusedWindow)
        guard winErr == .success, let windowRef = focusedWindow, CFGetTypeID(windowRef) == AXUIElementGetTypeID() else {
            return ("", false)
        }
        let windowElement = unsafeBitCast(windowRef, to: AXUIElement.self)
        AXUIElementSetMessagingTimeout(windowElement, 0.5)
        var titleRef: CFTypeRef?
        let titleErr = AXUIElementCopyAttributeValue(windowElement, kAXTitleAttribute as CFString, &titleRef)
        let title = (titleErr == .success) ? ((titleRef as? String) ?? "") : ""

        let isPrivate = detectAXPrivateBrowserWindow(windowElement: windowElement, title: title, bundleId: bundleId)
        return (title, isPrivate)
    }

    private static func detectAXPrivateBrowserWindow(windowElement: AXUIElement, title: String, bundleId: String) -> Bool {
        guard supportedBrowserBundles.contains(bundleId) else { return false }
        let lowerTitle = title.lowercased()
        if lowerTitle.contains("private browsing")
            || lowerTitle.contains("[inprivate]")
            || lowerTitle.contains("(incognito)")
            || lowerTitle.contains(" - inprivate")
            || lowerTitle.contains(" - incognito")
            || title.contains("无痕浏览")
            || title.contains("私密浏览")
            || title.contains("隐私浏览")
            || title.contains("无痕模式") {
            return true
        }

        // Modern Safari (macOS 14+) omits "Private Browsing" from kAXTitleAttribute once a page loads,
        // but exposes a Private indicator button/badge inside the window's AXToolbar.
        if bundleId == "com.apple.Safari" {
            return detectSafariToolbarPrivateIndicator(in: windowElement, depth: 0)
        }
        return false
    }

    private static func detectSafariToolbarPrivateIndicator(in element: AXUIElement, depth: Int) -> Bool {
        guard depth <= 3 else { return false }
        AXUIElementSetMessagingTimeout(element, 0.5)

        if depth > 0 {
            for attr in [kAXIdentifierAttribute, kAXTitleAttribute, kAXDescriptionAttribute, kAXValueAttribute] {
                var valRef: CFTypeRef?
                if AXUIElementCopyAttributeValue(element, attr as CFString, &valRef) == .success,
                   let str = valRef as? String, !str.isEmpty {
                    let lower = str.lowercased()
                    if lower == "private"
                        || lower == "private browsing"
                        || lower.contains("privatebrowsing")
                        || str == "无痕浏览"
                        || str == "私密浏览"
                        || str == "无痕"
                        || str == "私密" {
                        return true
                    }
                }
            }
        }

        var childrenRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &childrenRef) == .success,
              let children = childrenRef as? [AXUIElement] else {
            return false
        }

        for child in children.prefix(24) {
            AXUIElementSetMessagingTimeout(child, 0.5)
            if depth == 0 {
                var roleRef: CFTypeRef?
                let role = (AXUIElementCopyAttributeValue(child, kAXRoleAttribute as CFString, &roleRef) == .success)
                    ? (roleRef as? String ?? "")
                    : ""
                if role != (kAXToolbarRole as String) && role != (kAXGroupRole as String) {
                    continue
                }
            }
            if detectSafariToolbarPrivateIndicator(in: child, depth: depth + 1) {
                return true
            }
        }
        return false
    }

    private func queryBrowserDomainEventDriven(
        bundleId: String,
        pid: pid_t,
        windowTitle: String,
        isAXPrivateWindow: Bool,
        now: TimeInterval
    ) -> (domain: String, isPrivate: Bool) {
        if isAXPrivateWindow {
            lastQueriedBrowserBundle = bundleId
            lastQueriedBrowserPid = pid
            lastQueriedWindowTitle = windowTitle
            lastBrowserQueryTs = now
            cachedBrowserDomain = "(InPrivate)"
            cachedBrowserIsPrivate = true
            return ("(InPrivate)", true)
        }

        // Event-driven cache: re-use cached domain when same browser + PID + non-empty title,
        // or re-poll every 15s when windowTitle is empty (e.g. Accessibility permission disabled).
        if bundleId == lastQueriedBrowserBundle && pid == lastQueriedBrowserPid && windowTitle == lastQueriedWindowTitle {
            if !windowTitle.isEmpty || (now - lastBrowserQueryTs) < Self.emptyTitleBrowserRefreshInterval {
                return (cachedBrowserDomain, cachedBrowserIsPrivate)
            }
        }

        lastQueriedBrowserBundle = bundleId
        lastQueriedBrowserPid = pid
        lastQueriedWindowTitle = windowTitle
        lastBrowserQueryTs = now

        // Strictly verify target PID is already running & matches bundleId (NEVER launch Chrome or any browser)
        guard let runningApp = NSRunningApplication(processIdentifier: pid),
              !runningApp.isTerminated,
              runningApp.bundleIdentifier == bundleId else {
            cachedBrowserDomain = ""
            cachedBrowserIsPrivate = false
            return ("", false)
        }

        if deniedAutomationBundles.contains(bundleId) {
            cachedBrowserDomain = ""
            cachedBrowserIsPrivate = false
            return ("", false)
        }

        // Non-prompting TCC Automation permission preflight targeting the running PID
        guard let targetDesc = NSAppleEventDescriptor(processIdentifier: pid).aeDesc else {
            cachedBrowserDomain = ""
            cachedBrowserIsPrivate = false
            return ("", false)
        }
        let permStatus = AEDeterminePermissionToAutomateTarget(targetDesc, typeWildCard, typeWildCard, false)
        if permStatus == OSStatus(errAEEventNotPermitted) {
            deniedAutomationBundles.insert(bundleId)
            cachedBrowserDomain = ""
            cachedBrowserIsPrivate = false
            return ("", false)
        }
        if permStatus == OSStatus(errAEEventWouldRequireUserConsent) {
            // Never block pollQueue or stop() waiting on a modal TCC consent dialog!
            // Trigger a one-time async consent request only if the user is actively interacting right now.
            if !promptedAutomationBundles.contains(bundleId)
                && !isScreenLocked
                && !isDisplayAsleep
                && !isSystemAsleep
                && isSessionActive
                && Self.systemIdleSeconds() < 5.0 {
                promptedAutomationBundles.insert(bundleId)
                let targetPid = pid
                DispatchQueue.global(qos: .utility).async {
                    if let desc = NSAppleEventDescriptor(processIdentifier: targetPid).aeDesc {
                        _ = AEDeterminePermissionToAutomateTarget(desc, typeWildCard, typeWildCard, true)
                    }
                }
            }
            cachedBrowserDomain = ""
            cachedBrowserIsPrivate = false
            return ("", false)
        }
        guard permStatus == noErr else {
            cachedBrowserDomain = ""
            cachedBrowserIsPrivate = false
            return ("", false)
        }

        // Arc uses custom OSA scripting terminology (`incognito of front window`), so evaluate asynchronously
        // on a dedicated background serial queue without blocking Main Thread, pollQueue, or stop().
        if bundleId == "company.thebrowser.Browser" {
            scheduleArcDomainQuery(pid: pid, windowTitle: windowTitle)
            return (cachedBrowserDomain, cachedBrowserIsPrivate)
        }

        // Chromium (Edge, Chrome, Brave) & Safari: direct thread-safe Mach AppleEvents (`AESendMessage`)
        // targeting `pid` with a strict 1.5-second (90-tick) timeout and `kAENeverInteract`.
        let aeResult = Self.queryBrowserViaDirectAppleEvent(bundleId: bundleId, pid: pid)
        if aeResult.permissionDenied {
            deniedAutomationBundles.insert(bundleId)
            cachedBrowserDomain = ""
            cachedBrowserIsPrivate = false
            return ("", false)
        }
        if aeResult.isPrivate {
            cachedBrowserDomain = "(InPrivate)"
            cachedBrowserIsPrivate = true
            return ("(InPrivate)", true)
        }

        let clean = Self.extractCleanDomain(from: aeResult.rawURL)
        cachedBrowserDomain = clean
        cachedBrowserIsPrivate = false
        return (clean, false)
    }

    private func scheduleArcDomainQuery(pid: pid_t, windowTitle: String) {
        guard !arcQueryInFlight else { return }
        arcQueryInFlight = true

        arcScriptQueue.async { [weak self] in
            guard let self else { return }
            let rawResult = self.executeArcScript(pid: pid)
            self.pollQueue.async { [weak self] in
                guard let self else { return }
                self.arcQueryInFlight = false
                if rawResult.permissionDenied {
                    self.deniedAutomationBundles.insert("company.thebrowser.Browser")
                    self.cachedBrowserDomain = ""
                    self.cachedBrowserIsPrivate = false
                    return
                }
                guard self.lastQueriedBrowserBundle == "company.thebrowser.Browser",
                      self.lastQueriedBrowserPid == pid else {
                    return
                }
                let domain: String
                let isPriv: Bool
                if rawResult.raw == "__INPRIVATE__" {
                    domain = "(InPrivate)"
                    isPriv = true
                } else {
                    domain = Self.extractCleanDomain(from: rawResult.raw)
                    isPriv = false
                }
                self.cachedBrowserDomain = domain
                self.cachedBrowserIsPrivate = isPriv
                self.lastQueriedWindowTitle = windowTitle

                // Only backfill the active session when windowTitle is non-empty and still matches,
                // so an empty title or tab switch never retroactively overwrites a prior tab's persisted domain.
                if !windowTitle.isEmpty,
                   var open = self.openSession,
                   open.bundleId == "company.thebrowser.Browser",
                   open.windowTitle == windowTitle,
                   open.domain != domain {
                    open.domain = domain
                    open.category = Self.categorize(bundleId: open.bundleId, domain: domain)
                    if isPriv {
                        open.windowTitle = ""
                    }
                    self.openSession = open
                    if let rid = open.rowId {
                        _ = try? self.db.execute(
                            "UPDATE usage_sessions SET domain = ?, category = ?, window_title = ? WHERE id = ?;",
                            params: [open.domain, open.category, open.windowTitle, rid]
                        )
                    }
                    self.publishLiveState(mode: open.mode, appName: open.appName, domain: domain)
                }
            }
        }
    }

    private func executeArcScript(pid: pid_t) -> (raw: String, permissionDenied: Bool) {
        dispatchPrecondition(condition: .onQueue(arcScriptQueue))
        guard let app = NSRunningApplication(processIdentifier: pid),
              !app.isTerminated,
              app.bundleIdentifier == "company.thebrowser.Browser" else {
            return ("", false)
        }

        if arcScript == nil {
            let source = """
            if application id "company.thebrowser.Browser" is not running then return ""
            with timeout of 2 seconds
                tell application id "company.thebrowser.Browser"
                    if (count of windows) is 0 then return ""
                    set w to front window
                    try
                        if (incognito of w) is true then return "__INPRIVATE__"
                    end try
                    try
                        return (URL of active tab of w) as text
                    on error
                        return ""
                    end try
                end tell
            end timeout
            """
            if let compiled = NSAppleScript(source: source) {
                var compileErr: NSDictionary?
                compiled.compileAndReturnError(&compileErr)
                if compileErr == nil {
                    arcScript = compiled
                }
            }
        }

        guard let script = arcScript else { return ("", false) }
        var errorDict: NSDictionary?
        let desc = script.executeAndReturnError(&errorDict)
        if let err = errorDict {
            let errNum = (err[NSAppleScript.errorNumber] as? Int) ?? 0
            return ("", errNum == -1743)
        }
        return (desc.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "", false)
    }

    // MARK: - Direct AppleEvent Builder (`AESendMessage` 1.5s Timeout)

    private static func fourCharCode(_ s: StaticString) -> FourCharCode {
        precondition(s.utf8CodeUnitCount == 4)
        return s.withUTF8Buffer { buf in
            (FourCharCode(buf[0]) << 24)
                | (FourCharCode(buf[1]) << 16)
                | (FourCharCode(buf[2]) << 8)
                | FourCharCode(buf[3])
        }
    }

    private static func makeIndexedElementSpecifier(wantClass: DescType, index: Int32, container: NSAppleEventDescriptor) -> NSAppleEventDescriptor {
        let record = NSAppleEventDescriptor.record()
        record.setParam(NSAppleEventDescriptor(typeCode: wantClass), forKeyword: AEKeyword(keyAEDesiredClass))
        record.setParam(container, forKeyword: AEKeyword(keyAEContainer))
        record.setParam(NSAppleEventDescriptor(enumCode: OSType(formAbsolutePosition)), forKeyword: AEKeyword(keyAEKeyForm))
        record.setParam(NSAppleEventDescriptor(int32: index), forKeyword: AEKeyword(keyAEKeyData))
        return record.coerce(toDescriptorType: DescType(typeObjectSpecifier)) ?? record
    }

    private static func makePropertySpecifier(propertyCode: FourCharCode, container: NSAppleEventDescriptor) -> NSAppleEventDescriptor {
        let record = NSAppleEventDescriptor.record()
        record.setParam(NSAppleEventDescriptor(typeCode: DescType(cProperty)), forKeyword: AEKeyword(keyAEDesiredClass))
        record.setParam(container, forKeyword: AEKeyword(keyAEContainer))
        record.setParam(NSAppleEventDescriptor(enumCode: OSType(formPropertyID)), forKeyword: AEKeyword(keyAEKeyForm))
        record.setParam(NSAppleEventDescriptor(typeCode: propertyCode), forKeyword: AEKeyword(keyAEKeyData))
        return record.coerce(toDescriptorType: DescType(typeObjectSpecifier)) ?? record
    }

    private static func sendGetDataAppleEvent(pid: pid_t, objectSpecifier: NSAppleEventDescriptor) -> (value: String?, errorNumber: Int) {
        let target = NSAppleEventDescriptor(processIdentifier: pid)
        let event = NSAppleEventDescriptor(
            eventClass: AEEventClass(kAECoreSuite),
            eventID: AEEventID(kAEGetData),
            targetDescriptor: target,
            returnID: AEReturnID(kAutoGenerateReturnID),
            transactionID: AETransactionID(kAnyTransactionID)
        )
        event.setParam(objectSpecifier, forKeyword: AEKeyword(keyDirectObject))

        guard let eventDescPtr = event.aeDesc else {
            return (nil, -1)
        }

        var reply = AEDesc()
        let status = AESendMessage(
            eventDescPtr,
            &reply,
            AESendMode(kAEWaitReply | kAENeverInteract),
            appleEventTimeoutTicks
        )
        guard status == noErr else {
            return (nil, Int(status))
        }

        let replyDesc = NSAppleEventDescriptor(aeDescNoCopy: &reply)
        if let errDesc = replyDesc.paramDescriptor(forKeyword: AEKeyword(keyErrorNumber)),
           errDesc.int32Value != 0 {
            return (nil, Int(errDesc.int32Value))
        }
        let direct = replyDesc.paramDescriptor(forKeyword: AEKeyword(keyDirectObject))
        return (direct?.stringValue, 0)
    }

    private static func queryBrowserViaDirectAppleEvent(bundleId: String, pid: pid_t) -> (rawURL: String, isPrivate: Bool, permissionDenied: Bool) {
        let frontWindow = makeIndexedElementSpecifier(
            wantClass: DescType(cWindow),
            index: 1,
            container: NSAppleEventDescriptor.null()
        )

        if bundleId == "com.apple.Safari" {
            let winNameSpec = makePropertySpecifier(propertyCode: fourCharCode("pnam"), container: frontWindow)
            let nameReply = sendGetDataAppleEvent(pid: pid, objectSpecifier: winNameSpec)
            if nameReply.errorNumber == Int(errAEEventNotPermitted) {
                return ("", false, true)
            }
            if let wName = nameReply.value {
                let lower = wName.lowercased()
                if lower.contains("private browsing") || wName.contains("无痕浏览") || wName.contains("私密浏览") {
                    return ("", true, false)
                }
            }
            let currentTabSpec = makePropertySpecifier(propertyCode: fourCharCode("cTab"), container: frontWindow)
            let tabURLSpec = makePropertySpecifier(propertyCode: fourCharCode("pURL"), container: currentTabSpec)
            let urlReply = sendGetDataAppleEvent(pid: pid, objectSpecifier: tabURLSpec)
            if urlReply.errorNumber == Int(errAEEventNotPermitted) {
                return ("", false, true)
            }
            return (urlReply.value ?? "", false, false)
        }

        // Chromium family: Microsoft Edge (Stable/Beta/Dev/Canary), Google Chrome (Stable/Beta/Dev/Canary), Brave
        let modeSpec = makePropertySpecifier(propertyCode: fourCharCode("mode"), container: frontWindow)
        let modeReply = sendGetDataAppleEvent(pid: pid, objectSpecifier: modeSpec)
        if modeReply.errorNumber == Int(errAEEventNotPermitted) {
            return ("", false, true)
        }
        if let mode = modeReply.value?.lowercased(), mode == "incognito" || mode == "inprivate" {
            return ("", true, false)
        }

        let activeTabSpec = makePropertySpecifier(propertyCode: fourCharCode("acTa"), container: frontWindow)
        let urlSpec = makePropertySpecifier(propertyCode: fourCharCode("URL "), container: activeTabSpec)
        let urlReply = sendGetDataAppleEvent(pid: pid, objectSpecifier: urlSpec)
        if urlReply.errorNumber == Int(errAEEventNotPermitted) {
            return ("", false, true)
        }
        return (urlReply.value ?? "", false, false)
    }

    // MARK: - CoreAudio & Scoped IOPM Display Sleep Assertion Probes

    /// Check CoreAudio output devices for active audio playback (`kAudioDevicePropertyDeviceIsRunningSomewhere`).
    public static func isAudioOutputRunning() -> Bool {
        var propAddr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var dataSize: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &propAddr, 0, nil, &dataSize) == noErr,
              dataSize > 0 else {
            return false
        }

        let count = Int(dataSize) / MemoryLayout<AudioDeviceID>.size
        var deviceIDs = [AudioDeviceID](repeating: 0, count: count)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &propAddr, 0, nil, &dataSize, &deviceIDs) == noErr else {
            return false
        }

        for deviceID in deviceIDs {
            var streamAddr = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyStreamConfiguration,
                mScope: kAudioDevicePropertyScopeOutput,
                mElement: kAudioObjectPropertyElementMain
            )
            var streamSize: UInt32 = 0
            guard AudioObjectGetPropertyDataSize(deviceID, &streamAddr, 0, nil, &streamSize) == noErr,
                  streamSize > 0 else {
                continue
            }

            let rawPtr = UnsafeMutableRawPointer.allocate(byteCount: Int(streamSize), alignment: MemoryLayout<AudioBufferList>.alignment)
            defer { rawPtr.deallocate() }
            guard AudioObjectGetPropertyData(deviceID, &streamAddr, 0, nil, &streamSize, rawPtr) == noErr else {
                continue
            }

            let bufferList = UnsafeMutableAudioBufferListPointer(rawPtr.assumingMemoryBound(to: AudioBufferList.self))
            let outputChannels = bufferList.reduce(0) { $0 + Int($1.mNumberChannels) }
            guard outputChannels > 0 else { continue }

            var runningAddr = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyDeviceIsRunningSomewhere,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            var isRunning: UInt32 = 0
            var runningSize = UInt32(MemoryLayout<UInt32>.size)
            if AudioObjectGetPropertyData(deviceID, &runningAddr, 0, nil, &runningSize, &isRunning) == noErr,
               isRunning != 0 {
                return true
            }
        }
        return false
    }

    /// Check IOKit power assertions for `PreventUserIdleDisplaySleep` owned by the **frontmost** application
    /// (or its helper/WebKit subprocesses), ignoring kkTool itself and unrelated background utilities.
    public static func hasExternalDisplaySleepAssertion(
        excludingPID: pid_t,
        frontmostPID: pid_t = 0,
        frontmostBundleId: String = ""
    ) -> Bool {
        var unmanagedDict: Unmanaged<CFDictionary>?
        let kr = IOPMCopyAssertionsByProcess(&unmanagedDict)
        guard kr == kIOReturnSuccess,
              let dict = unmanagedDict?.takeRetainedValue() as? [NSNumber: [[String: Any]]] else {
            return false
        }
        for (pidNum, assertions) in dict {
            let pid = pid_t(pidNum.int32Value)
            if pid == excludingPID || pid <= 0 { continue }

            var hasDisplayAssertion = false
            var behalfPID: pid_t = 0
            var processName: String = ""

            for entry in assertions {
                if let type = entry["AssertionType"] as? String,
                   (type == "PreventUserIdleDisplaySleep" || type == "NoDisplaySleepAssertion") {
                    hasDisplayAssertion = true
                    if let bPid = (entry["AssertBehalfOfPID"] as? NSNumber)?.int32Value {
                        behalfPID = pid_t(bPid)
                    }
                    if let pName = entry["Process Name"] as? String {
                        processName = pName
                    }
                    break
                }
            }
            guard hasDisplayAssertion else { continue }

            // Require match with the frontmost app (or its child/WebKit helper) so background apps never cause false media sessions
            guard frontmostPID > 0 else {
                continue
            }
            if pid == frontmostPID || behalfPID == frontmostPID {
                return true
            }
            if parentProcessID(of: pid) == frontmostPID {
                return true
            }
            if frontmostBundleId == "com.apple.Safari" {
                let lowerProc = processName.lowercased()
                if lowerProc.contains("webkit") || lowerProc.contains("safari") {
                    return true
                }
            }
        }
        return false
    }

    private static func parentProcessID(of pid: pid_t) -> pid_t {
        guard pid > 0 else { return 0 }
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        let rc = sysctl(&mib, 4, &info, &size, nil, 0)
        guard rc == 0, size > 0 else { return 0 }
        return info.kp_eproc.e_ppid
    }

    // MARK: - System Sleep / Display Sleep / Lock / Session Observers

    private func registerSystemObservers() {
        let wsCenter = NSWorkspace.shared.notificationCenter

        let sleepObs = wsCenter.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: nil) { [weak self] _ in
            let now = Date().timeIntervalSince1970
            let idle = Self.systemIdleSeconds()
            self?.pollQueue.async {
                self?.isSystemAsleep = true
                self?.finalizeInactiveTransitionLocked(now: now, idleSeconds: idle)
            }
        }
        let wakeObs = wsCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: nil) { [weak self] _ in
            self?.pollQueue.async {
                self?.isSystemAsleep = false
                self?.isDisplayAsleep = false
                self?.isScreenLocked = Self.querySystemScreenLocked()
                self?.lastPollTs = Date().timeIntervalSince1970
            }
        }
        let screensSleepObs = wsCenter.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: nil) { [weak self] _ in
            let now = Date().timeIntervalSince1970
            let idle = Self.systemIdleSeconds()
            self?.pollQueue.async {
                self?.isDisplayAsleep = true
                self?.finalizeInactiveTransitionLocked(now: now, idleSeconds: idle)
            }
        }
        let screensWakeObs = wsCenter.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: nil) { [weak self] _ in
            self?.pollQueue.async {
                self?.isDisplayAsleep = false
                self?.isScreenLocked = Self.querySystemScreenLocked()
                self?.lastPollTs = Date().timeIntervalSince1970
            }
        }
        let sessionResignObs = wsCenter.addObserver(forName: NSWorkspace.sessionDidResignActiveNotification, object: nil, queue: nil) { [weak self] _ in
            let now = Date().timeIntervalSince1970
            let idle = Self.systemIdleSeconds()
            self?.pollQueue.async {
                self?.isSessionActive = false
                self?.finalizeInactiveTransitionLocked(now: now, idleSeconds: idle)
            }
        }
        let sessionActiveObs = wsCenter.addObserver(forName: NSWorkspace.sessionDidBecomeActiveNotification, object: nil, queue: nil) { [weak self] _ in
            self?.pollQueue.async {
                self?.isSessionActive = true
                self?.isScreenLocked = Self.querySystemScreenLocked()
                self?.lastPollTs = Date().timeIntervalSince1970
            }
        }
        workspaceObservers = [sleepObs, wakeObs, screensSleepObs, screensWakeObs, sessionResignObs, sessionActiveObs]

        let distCenter = DistributedNotificationCenter.default()
        let lockObs = distCenter.addObserver(forName: Notification.Name("com.apple.screenIsLocked"), object: nil, queue: nil) { [weak self] _ in
            let now = Date().timeIntervalSince1970
            let idle = Self.systemIdleSeconds()
            self?.pollQueue.async {
                self?.isScreenLocked = true
                self?.finalizeInactiveTransitionLocked(now: now, idleSeconds: idle)
            }
        }
        let unlockObs = distCenter.addObserver(forName: Notification.Name("com.apple.screenIsUnlocked"), object: nil, queue: nil) { [weak self] _ in
            self?.pollQueue.async {
                self?.isScreenLocked = false
                self?.lastPollTs = Date().timeIntervalSince1970
            }
        }
        distributedObservers = [lockObs, unlockObs]
    }

    private func unregisterSystemObservers() {
        let wsCenter = NSWorkspace.shared.notificationCenter
        for obs in workspaceObservers { wsCenter.removeObserver(obs) }
        workspaceObservers.removeAll()

        let distCenter = DistributedNotificationCenter.default()
        for obs in distributedObservers { distCenter.removeObserver(obs) }
        distributedObservers.removeAll()
    }

    // MARK: - Thread-Safe Query API (for UsageView & MCP)

    public func currentDayKey(now: Date = Date()) -> String {
        let boundary = settingsProvider().usageDayBoundaryHour
        return Self.dayKey(for: now, boundaryHour: boundary)
    }

    public func recentDayKeys(days: Int, endDate: Date = Date()) -> [String] {
        let count = max(1, days)
        let boundary = min(max(0, settingsProvider().usageDayBoundaryHour), 23)
        let cal = Calendar.current
        let endHour = cal.component(.hour, from: endDate)
        let logicalEnd: Date
        if endHour < boundary, let prev = cal.date(byAdding: .day, value: -1, to: endDate) {
            logicalEnd = prev
        } else {
            logicalEnd = endDate
        }
        let anchorDay = cal.startOfDay(for: logicalEnd)
        var result: [String] = []
        result.reserveCapacity(count)
        for offset in stride(from: count - 1, through: 0, by: -1) {
            if let d = cal.date(byAdding: .day, value: -offset, to: anchorDay) {
                let comps = cal.dateComponents([.year, .month, .day], from: d)
                result.append(String(format: "%04d-%02d-%02d", comps.year ?? 1970, comps.month ?? 1, comps.day ?? 1))
            }
        }
        return result
    }

    public func queryDailyTotals(days: Int = 7, endDate: Date = Date()) -> [UsageDailyTotal] {
        let keys = recentDayKeys(days: days, endDate: endDate)
        guard let firstKey = keys.first, let lastKey = keys.last else { return [] }

        let rows = (try? db.query(
            """
            SELECT day_key, mode, SUM(MAX(0, end_ts - start_ts)) AS total_sec
            FROM usage_sessions
            WHERE day_key >= ? AND day_key <= ? AND end_ts > start_ts
            GROUP BY day_key, mode;
            """,
            params: [firstKey, lastKey]
        )) ?? []

        var activeMap: [String: TimeInterval] = [:]
        var mediaMap: [String: TimeInterval] = [:]
        for row in rows {
            guard let dk = row.string("day_key"), let mode = row.string("mode") else { continue }
            let sec = row.double("total_sec") ?? 0
            if mode == "media" {
                mediaMap[dk, default: 0] += sec
            } else {
                activeMap[dk, default: 0] += sec
            }
        }

        return keys.map { dk in
            UsageDailyTotal(
                dayKey: dk,
                activeSeconds: activeMap[dk] ?? 0,
                mediaSeconds: mediaMap[dk] ?? 0
            )
        }
    }

    public func queryTopApps(days: Int = 1, limit: Int = 15, endDate: Date = Date()) -> [UsageAppStat] {
        let keys = recentDayKeys(days: days, endDate: endDate)
        guard let firstKey = keys.first, let lastKey = keys.last else { return [] }

        let rows = (try? db.query(
            """
            SELECT s.app_bundle_id AS app_bundle_id,
                   MAX(s.app_name) AS app_name,
                   COALESCE(
                       (SELECT c.category
                        FROM usage_sessions c
                        WHERE c.app_bundle_id = s.app_bundle_id
                          AND c.day_key >= ? AND c.day_key <= ?
                          AND c.end_ts > c.start_ts
                        GROUP BY c.category
                        ORDER BY SUM(MAX(0, c.end_ts - c.start_ts)) DESC, c.category ASC
                        LIMIT 1),
                       MAX(s.category)
                   ) AS category,
                   SUM(CASE WHEN s.mode = 'active' THEN MAX(0, s.end_ts - s.start_ts) ELSE 0 END) AS active_sec,
                   SUM(CASE WHEN s.mode = 'media' THEN MAX(0, s.end_ts - s.start_ts) ELSE 0 END) AS media_sec
            FROM usage_sessions s
            WHERE s.day_key >= ? AND s.day_key <= ? AND s.end_ts > s.start_ts
            GROUP BY s.app_bundle_id
            ORDER BY (active_sec + media_sec) DESC
            LIMIT ?;
            """,
            params: [firstKey, lastKey, firstKey, lastKey, limit]
        )) ?? []

        return rows.compactMap { row in
            guard let bid = row.string("app_bundle_id"), !bid.isEmpty else { return nil }
            let name = row.string("app_name") ?? bid
            let cat = row.string("category") ?? "other"
            let active = row.double("active_sec") ?? 0
            let media = row.double("media_sec") ?? 0
            return UsageAppStat(bundleId: bid, appName: name, category: cat, activeSeconds: active, mediaSeconds: media)
        }
    }

    public func queryTopDomains(days: Int = 1, limit: Int = 15, endDate: Date = Date()) -> [UsageDomainStat] {
        let keys = recentDayKeys(days: days, endDate: endDate)
        guard let firstKey = keys.first, let lastKey = keys.last else { return [] }

        let rows = (try? db.query(
            """
            SELECT s.domain AS domain,
                   COALESCE(
                       (SELECT c.category
                        FROM usage_sessions c
                        WHERE c.domain = s.domain
                          AND c.day_key >= ? AND c.day_key <= ?
                          AND c.end_ts > c.start_ts
                        GROUP BY c.category
                        ORDER BY SUM(MAX(0, c.end_ts - c.start_ts)) DESC, c.category ASC
                        LIMIT 1),
                       MAX(s.category)
                   ) AS category,
                   SUM(CASE WHEN s.mode = 'active' THEN MAX(0, s.end_ts - s.start_ts) ELSE 0 END) AS active_sec,
                   SUM(CASE WHEN s.mode = 'media' THEN MAX(0, s.end_ts - s.start_ts) ELSE 0 END) AS media_sec
            FROM usage_sessions s
            WHERE s.day_key >= ? AND s.day_key <= ? AND s.domain != '' AND s.end_ts > s.start_ts
            GROUP BY s.domain
            ORDER BY (active_sec + media_sec) DESC
            LIMIT ?;
            """,
            params: [firstKey, lastKey, firstKey, lastKey, limit]
        )) ?? []

        return rows.compactMap { row in
            guard let dom = row.string("domain"), !dom.isEmpty else { return nil }
            let cat = row.string("category") ?? "browser"
            let active = row.double("active_sec") ?? 0
            let media = row.double("media_sec") ?? 0
            return UsageDomainStat(domain: dom, category: cat, activeSeconds: active, mediaSeconds: media)
        }
    }

    public func queryHourlyBreakdown(dayKey: String? = nil, calendar: Calendar = .current) -> [UsageHourlyBucket] {
        let targetDay = dayKey ?? currentDayKey()
        let rows = (try? db.query(
            """
            SELECT start_ts, end_ts, mode
            FROM usage_sessions
            WHERE day_key = ? AND end_ts > start_ts;
            """,
            params: [targetDay]
        )) ?? []

        var activeByHour = [TimeInterval](repeating: 0, count: 24)
        var mediaByHour = [TimeInterval](repeating: 0, count: 24)

        for row in rows {
            guard let start = row.double("start_ts"), let end = row.double("end_ts"), end > start else { continue }
            let mode = row.string("mode") ?? "active"
            var cursor = start
            while cursor < end {
                let cursorDate = Date(timeIntervalSince1970: cursor)
                let hr = calendar.component(.hour, from: cursorDate)
                let nextHourBoundary: TimeInterval
                if let interval = calendar.dateInterval(of: .hour, for: cursorDate),
                   interval.end.timeIntervalSince1970 > cursor {
                    nextHourBoundary = interval.end.timeIntervalSince1970
                } else {
                    nextHourBoundary = cursor + 3600.0
                }
                let sliceEnd = min(end, nextHourBoundary)
                let delta = sliceEnd - cursor
                if delta <= 0 {
                    break
                }
                if hr >= 0 && hr < 24 {
                    if mode == "media" {
                        mediaByHour[hr] += delta
                    } else {
                        activeByHour[hr] += delta
                    }
                }
                cursor = sliceEnd
            }
        }

        return (0..<24).map { h in
            UsageHourlyBucket(hour: h, activeSeconds: activeByHour[h], mediaSeconds: mediaByHour[h])
        }
    }

    /// `ActivityWatch`-style timeline merger (`merge_events_by_keys` micro-gap pulsetime):
    /// Merges adjacent/overlapping micro-gap sessions strictly within the same `(appBundleId, domain, mode)`
    /// without ever bridging across intervening apps, domains, or active/media state changes.
    public func queryTimeline(dayKey: String? = nil, mergeGapSeconds: TimeInterval = 30) -> [UsageSessionRecord] {
        let targetDay = dayKey ?? currentDayKey()
        let rows = (try? db.query(
            """
            SELECT id, start_ts, end_ts, day_key, app_bundle_id, app_name, window_title, domain, category, mode
            FROM usage_sessions
            WHERE day_key = ? AND end_ts > start_ts
            ORDER BY start_ts ASC, end_ts ASC, id ASC;
            """,
            params: [targetDay]
        )) ?? []

        let raw: [UsageSessionRecord] = rows.compactMap { row in
            guard let id = row.int64("id"),
                  let startTs = row.double("start_ts"),
                  let endTs = row.double("end_ts"),
                  endTs > startTs,
                  let dk = row.string("day_key"),
                  let bid = row.string("app_bundle_id"),
                  !bid.isEmpty,
                  !Self.isIgnoredLockOrSaverBundle(bid),
                  let appName = row.string("app_name") else { return nil }
            return UsageSessionRecord(
                id: id,
                startTs: startTs,
                endTs: endTs,
                dayKey: dk,
                appBundleId: bid,
                appName: appName,
                windowTitle: row.string("window_title") ?? "",
                domain: row.string("domain") ?? "",
                category: row.string("category") ?? "other",
                mode: row.string("mode") ?? "active"
            )
        }

        let effectiveGap = max(0, mergeGapSeconds)
        var merged: [UsageSessionRecord] = []
        merged.reserveCapacity(raw.count)

        for item in raw {
            if let last = merged.last,
               last.appBundleId == item.appBundleId,
               last.domain == item.domain,
               last.mode == item.mode,
               item.startTs >= last.startTs,
               (item.startTs - last.endTs) <= effectiveGap {
                let updated = UsageSessionRecord(
                    id: last.id,
                    startTs: last.startTs,
                    endTs: max(last.endTs, item.endTs),
                    dayKey: last.dayKey,
                    appBundleId: last.appBundleId,
                    appName: last.appName,
                    windowTitle: item.windowTitle.isEmpty ? last.windowTitle : item.windowTitle,
                    domain: last.domain,
                    category: last.category,
                    mode: last.mode
                )
                merged[merged.count - 1] = updated
            } else {
                merged.append(item)
            }
        }
        return merged
    }

    public func querySummary(days: Int = 1, endDate: Date = Date()) -> UsageSummaryReport {
        let keys = recentDayKeys(days: days, endDate: endDate)
        let startKey = keys.first ?? currentDayKey(now: endDate)
        let endKey = keys.last ?? startKey

        let totalsRow = try? db.queryOne(
            """
            SELECT
                SUM(CASE WHEN mode = 'active' THEN MAX(0, end_ts - start_ts) ELSE 0 END) AS active_sec,
                SUM(CASE WHEN mode = 'media' THEN MAX(0, end_ts - start_ts) ELSE 0 END) AS media_sec,
                MIN(CASE WHEN mode = 'active' THEN start_ts ELSE NULL END) AS first_active,
                MAX(CASE WHEN mode = 'active' THEN end_ts ELSE NULL END) AS last_active
            FROM usage_sessions
            WHERE day_key >= ? AND day_key <= ? AND end_ts > start_ts;
            """,
            params: [startKey, endKey]
        )

        let catRows = (try? db.query(
            """
            SELECT category, SUM(MAX(0, end_ts - start_ts)) AS total_sec
            FROM usage_sessions
            WHERE day_key >= ? AND day_key <= ? AND end_ts > start_ts
            GROUP BY category;
            """,
            params: [startKey, endKey]
        )) ?? []

        var catMap: [String: TimeInterval] = [:]
        for row in catRows {
            if let cat = row.string("category") {
                catMap[cat] = row.double("total_sec") ?? 0
            }
        }

        return UsageSummaryReport(
            days: max(1, days),
            startDayKey: startKey,
            endDayKey: endKey,
            activeSeconds: totalsRow?.double("active_sec") ?? 0,
            mediaSeconds: totalsRow?.double("media_sec") ?? 0,
            firstActiveTs: totalsRow?.double("first_active"),
            lastActiveTs: totalsRow?.double("last_active"),
            topApps: queryTopApps(days: days, limit: 15, endDate: endDate),
            topDomains: queryTopDomains(days: days, limit: 15, endDate: endDate),
            categorySeconds: catMap
        )
    }

    // MARK: - Published State Updates

    public func refreshTodayPublishedStats() {
        let dk = currentDayKey()
        let row = try? db.queryOne(
            """
            SELECT
                SUM(CASE WHEN mode = 'active' THEN MAX(0, end_ts - start_ts) ELSE 0 END) AS active_sec,
                SUM(CASE WHEN mode = 'media' THEN MAX(0, end_ts - start_ts) ELSE 0 END) AS media_sec
            FROM usage_sessions
            WHERE day_key = ? AND end_ts > start_ts;
            """,
            params: [dk]
        )
        let active = row?.double("active_sec") ?? 0
        let media = row?.double("media_sec") ?? 0
        publishOnMain {
            self.todayActiveSeconds = active
            self.todayMediaSeconds = media
        }
    }

    private func publishLiveState(mode: String, appName: String, domain: String) {
        publishOnMain {
            self.currentMode = mode
            self.currentAppName = appName
            self.currentDomain = domain
        }
    }

    private func runOnPollQueueSync(_ block: () -> Void) {
        if DispatchQueue.getSpecific(key: Self.pollQueueKey) != nil {
            block()
        } else {
            pollQueue.sync(execute: block)
        }
    }

    private func publishOnMain(_ block: @escaping () -> Void) {
        if Thread.isMainThread {
            block()
        } else {
            DispatchQueue.main.async(execute: block)
        }
    }

    private static func round1(_ value: Double) -> Double {
        (value * 10.0).rounded() / 10.0
    }
}
