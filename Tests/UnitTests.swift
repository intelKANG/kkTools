import Foundation
import AppKit
import Carbon
import CoreImage
import FinderSync
import Network

private var passedCount = 0
private var failedMessages: [String] = []

private func expect(_ condition: Bool, _ message: String, file: StaticString = #file, line: UInt = #line) {
    if condition {
        passedCount += 1
    } else {
        let msg = "FAIL [\(file):\(line)] \(message)"
        failedMessages.append(msg)
        fputs("\(msg)\n", stderr)
    }
}

private func expectEqual<T: Equatable>(_ actual: T, _ expected: T, _ message: String, file: StaticString = #file, line: UInt = #line) {
    if actual == expected {
        passedCount += 1
    } else {
        let msg = "FAIL [\(file):\(line)] \(message) — expected=\(expected), actual=\(actual)"
        failedMessages.append(msg)
        fputs("\(msg)\n", stderr)
    }
}

private func makeDate(year: Int, month: Int, day: Int, hour: Int, minute: Int, second: Int = 0, calendar: Calendar) -> Date {
    var comps = DateComponents()
    comps.year = year
    comps.month = month
    comps.day = day
    comps.hour = hour
    comps.minute = minute
    comps.second = second
    comps.timeZone = calendar.timeZone
    return calendar.date(from: comps)!
}

@main
struct KKToolUnitTests {
    static func main() {
        let tempRoot = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("kktool_unit_tests_\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        print("=== Running kkTool Automated Unit Tests ===")

        let navigation = DashboardSection.matchingGroups("", hasFan: true).flatMap(\.items)
        expectEqual(navigation.count, DashboardSection.allCases.count, "One row per dashboard destination")
        expectEqual(Set(navigation), Set(DashboardSection.allCases), "Every destination is reachable")
        expectEqual(DashboardSection.matchingGroups("  ", hasFan: false).flatMap(\.items),
                    navigation.filter { $0 != .thermal }, "Fanless navigation matches hardware")
        for section in DashboardSection.allCases {
            let pages = DashboardSection.matchingGroups(section.title, hasFan: true).flatMap(\.items)
            expect(pages.contains(section), "Find by display title: \(section.title)")
        }
        for (q, target) in [("取色", DashboardSection.capture), (" oCr   截图 ", .capture),
                            ("番茄钟", .standlock), ("防休眠", .settings), ("Mcp", .aiMCP),
                            ("复制", .clipboard), ("finder", .finder), ("leader", .quickShortcuts)] {
            expectEqual(DashboardSection.matchingGroups(q, hasFan: true).flatMap(\.items).first,
                        target, "Search resolves \(q)")
        }
        expect(DashboardSection.matchingGroups("风扇", hasFan: false).isEmpty, "No hidden fan destination")
        expect(DashboardSection.matchingGroups("no-results-919", hasFan: true).isEmpty, "No unrelated results")

        testUsageDayBoundary()
        testUsageAFKBacktrackAndMedia(tempRoot: tempRoot)
        testUsageDomainAndCategorization()
        testWakeOnLANMagicPacket()
        testClipboardPrivacyAndFTS5(tempRoot: tempRoot)
        testFanScheduleRules()
        testFanCurveInterpolationAndHysteresis()
        testHighTempSafetyGuard()
        testMenuBarConfigAndFormatting()
        testMenuBarRightClickModuleToggles()
        testCaptureOverlayNoCrashLifecycle()
        testOOXMLTemplates(tempRoot: tempRoot)
        testZeroDefaultHotkeyConflicts()

        // Wave 2 Deep Audit Regressions
        testFinderSyncXPCSimulationAndBundles(tempRoot: tempRoot)
        testUsageHourlyBreakdownPreSleepZombieAndLoginWindow(tempRoot: tempRoot)
        testWakeOnLANActiveInterfaces()
        testWindowSnapVerticalCrossDisplay()
        testCaptureRetinaStrokeAnd144DPI(tempRoot: tempRoot)
        testClipboardUpdateSnippetAndMissingImageGuard(tempRoot: tempRoot)
        testHotkeySuspendClearedSentinelAndKeyNames(tempRoot: tempRoot)
        testDatabaseNestedTransactionsAndNaNGuard(tempRoot: tempRoot)
        testMCPServerHTTPBoundsNaNAndBridgeURL(tempRoot: tempRoot)

        // Wave 3 Anti-Hunting Thermal Physics & iFanControl Parity Tests
        testAntiHuntingThermalPhysics()

        // Wave 4 Finder New-File No-Auto-Open Regression Tests
        testFinderNewFileNoAutoOpenFinderRegression(tempRoot: tempRoot)

        // Wave 5 Open-Source Integration Tests (Maccy, TRex, Rectangle, KeyboardShortcuts, Stats/PortKiller, KeepingYouAwake, FinderSync)
        testWave5OSSIntegrations(tempRoot: tempRoot)

        // Wave 6 Feature & Bugfix Regression Suite (StandLock, Wallpaper, WakeOnLAN, FinderSync Context Separation, Migration)
        testWave6StandLock(tempRoot: tempRoot)
        testWave6Wallpaper(tempRoot: tempRoot)
        testWave6WakeOnLAN()
        testWave6FinderContextSeparation(tempRoot: tempRoot)
        testWave6SettingsMigrationAndMenuBarStandLock()
        testMenuBarHiderModule(tempRoot: tempRoot)
        testQuickShortcutsModule(tempRoot: tempRoot)
        testAppUpdaterAndSettingsDefaults(tempRoot: tempRoot)

        // Wave 7 Multi-Module Upgrade Regressions (Capture Mosaic/QR, Wallpaper Default, MenuBar 15 Metrics, StandLock Pomodoro)
        testWave7CaptureMosaicAndQR()
        testWave7WallpaperDefaultNewest()
        testWave7MenuBarCustomIconAnd7Metrics()
        testWave7StandLockPomodoro(tempRoot: tempRoot)
        testWave7FanlessDeviceDetection(tempRoot: tempRoot)

        // Wave 8 Polish Regressions (StandLock Chinese IME + Anti-Paste, Repeated Pause/Break/Reset Cycles, MenuBar Mode Switch)
        testRestPresentation()
        testWave8StandLockIMEConfirmationAndAntiPaste()
        testWave8StandLockRepeatedControlsAndBreakCycles(tempRoot: tempRoot)
        testWave8MenuBarStandLockPomodoroModeSwitching(tempRoot: tempRoot)

        // Wave 9 Security & Reliability Audit Hardening Regressions
        testWave9AuditHardeningRegressions(tempRoot: tempRoot)

        print("=== Summary: \(passedCount) passed, \(failedMessages.count) failed ===")
        if !failedMessages.isEmpty {
            exit(1)
        }
    }

    // 1. UsageTracker 04:00 day boundary logic
    static func testUsageDayBoundary() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 8 * 3600)!

        let t0230 = makeDate(year: 2026, month: 6, day: 15, hour: 2, minute: 30, calendar: cal)
        let t0359 = makeDate(year: 2026, month: 6, day: 15, hour: 3, minute: 59, second: 59, calendar: cal)
        let t0400 = makeDate(year: 2026, month: 6, day: 15, hour: 4, minute: 0, second: 0, calendar: cal)
        let t2359 = makeDate(year: 2026, month: 6, day: 15, hour: 23, minute: 59, calendar: cal)
        let tMonthBoundary = makeDate(year: 2026, month: 3, day: 1, hour: 1, minute: 15, calendar: cal)

        expectEqual(UsageTrackerModule.dayKey(for: t0230, boundaryHour: 4, calendar: cal), "2026-06-14", "02:30 belongs to previous day under 04:00 boundary")
        expectEqual(UsageTrackerModule.dayKey(for: t0359, boundaryHour: 4, calendar: cal), "2026-06-14", "03:59:59 belongs to previous day under 04:00 boundary")
        expectEqual(UsageTrackerModule.dayKey(for: t0400, boundaryHour: 4, calendar: cal), "2026-06-15", "04:00:00 starts new day")
        expectEqual(UsageTrackerModule.dayKey(for: t2359, boundaryHour: 4, calendar: cal), "2026-06-15", "23:59 belongs to same day")
        expectEqual(UsageTrackerModule.dayKey(for: tMonthBoundary, boundaryHour: 4, calendar: cal), "2026-02-28", "March 1 01:15 rolls back across month boundary to Feb 28")
        expectEqual(UsageTrackerModule.dayKey(for: t0230, boundaryHour: 0, calendar: cal), "2026-06-15", "00:00 boundary keeps 02:30 on same day")
    }

    // 2. UsageTracker AFK backtrack subtraction math & end-to-end DB verification
    static func testUsageAFKBacktrackAndMedia(tempRoot: URL) {
        // Pure formula checks
        let rolled = UsageTrackerModule.backtrackedEndTimestamp(
            sessionStart: 1000,
            currentEnd: 1200,
            idleDetectedAt: 1205,
            idleSeconds: 185,
            threshold: 180
        )
        expectEqual(rolled, 1020, "Backtrack subtracts full idleSeconds from idleDetectedAt")

        let belowThreshold = UsageTrackerModule.backtrackedEndTimestamp(
            sessionStart: 1000,
            currentEnd: 1150,
            idleDetectedAt: 1155,
            idleSeconds: 179,
            threshold: 180
        )
        expectEqual(belowThreshold, 1150, "Below threshold does not backtrack")

        let clampedToStart = UsageTrackerModule.backtrackedEndTimestamp(
            sessionStart: 1100,
            currentEnd: 1200,
            idleDetectedAt: 1205,
            idleSeconds: 190,
            threshold: 180
        )
        expectEqual(clampedToStart, 1100, "Backtrack never goes earlier than sessionStart")

        // End-to-end DB simulation: user actively works 60s, walks away for 185s (idle), returns for 40s, walks away again
        let dbPath = tempRoot.appendingPathComponent("usage_test.db").path
        let db = try! Database(path: dbPath)
        var snap = SettingsSnapshot.makeDefault()
        snap.usageIdleThresholdSec = 180
        snap.usageDayBoundaryHour = 4

        let tracker = UsageTrackerModule(database: db, settingsProvider: { snap })

        let cal = Calendar.current
        let baseDate = makeDate(year: 2026, month: 6, day: 15, hour: 10, minute: 0, calendar: cal)
        let t0 = baseDate.timeIntervalSince1970

        // Active from t0 to t0+60 (samples every 5s, idle=0)
        for offset in stride(from: 0.0, through: 60.0, by: 5.0) {
            tracker.processSample(
                now: t0 + offset,
                idleSeconds: 0,
                frontBundleId: "com.apple.dt.Xcode",
                frontAppName: "Xcode",
                windowTitle: "kkTool.swift",
                domain: "",
                isMediaSignalActive: false
            )
        }
        // User leaves desk at t0+60; polls continue while idle grows from 5s to 175s (still < 180)
        for offset in stride(from: 65.0, through: 235.0, by: 5.0) {
            tracker.processSample(
                now: t0 + offset,
                idleSeconds: offset - 60.0,
                frontBundleId: "com.apple.dt.Xcode",
                frontAppName: "Xcode",
                windowTitle: "kkTool.swift",
                domain: "",
                isMediaSignalActive: false
            )
        }
        // At t0+240, idleSeconds = 180 -> hits threshold! Must backtrack end_ts to t0+60!
        tracker.processSample(
            now: t0 + 240.0,
            idleSeconds: 180.0,
            frontBundleId: "com.apple.dt.Xcode",
            frontAppName: "Xcode",
            windowTitle: "kkTool.swift",
            domain: "",
            isMediaSignalActive: false
        )

        // User returns at t0+400 for 40s in Edge watching bilibili, then goes passive media
        for offset in stride(from: 400.0, through: 440.0, by: 5.0) {
            tracker.processSample(
                now: t0 + offset,
                idleSeconds: 0,
                frontBundleId: "com.microsoft.edgemac",
                frontAppName: "Microsoft Edge",
                windowTitle: "Bilibili",
                domain: "bilibili.com",
                isMediaSignalActive: false
            )
        }
        // User stops touching mouse/kb at t0+440 while video keeps playing until t0+625
        for offset in stride(from: 445.0, through: 615.0, by: 5.0) {
            tracker.processSample(
                now: t0 + offset,
                idleSeconds: offset - 440.0,
                frontBundleId: "com.microsoft.edgemac",
                frontAppName: "Microsoft Edge",
                windowTitle: "Bilibili",
                domain: "bilibili.com",
                isMediaSignalActive: false
            )
        }
        tracker.processSample(
            now: t0 + 620.0,
            idleSeconds: 180.0,
            frontBundleId: "com.microsoft.edgemac",
            frontAppName: "Microsoft Edge",
            windowTitle: "Bilibili",
            domain: "bilibili.com",
            isMediaSignalActive: true
        )
        tracker.processSample(
            now: t0 + 625.0,
            idleSeconds: 185.0,
            frontBundleId: "com.microsoft.edgemac",
            frontAppName: "Microsoft Edge",
            windowTitle: "Bilibili",
            domain: "bilibili.com",
            isMediaSignalActive: true
        )

        let summary = tracker.querySummary(days: 1, endDate: baseDate)
        // Active should be ~60s (Xcode) + ~40s (Edge) = 100s (NOT 240 + 220 = 460s!)
        expect(abs(summary.activeSeconds - 100.0) <= 1.0, "AFK backtrack yields ~100s net active time, got \(summary.activeSeconds)")
        // Media should be ~185s (t0+440 to t0+625)
        expect(abs(summary.mediaSeconds - 185.0) <= 1.0, "Passive media mode records ~185s separate from active, got \(summary.mediaSeconds)")
    }

    static func testUsageDomainAndCategorization() {
        expectEqual(UsageTrackerModule.extractCleanDomain(from: "https://www.GitHub.com/user/repo?token=secret#top"), "github.com", "Strip www, path, query, fragment")
        expectEqual(UsageTrackerModule.extractCleanDomain(from: "__INPRIVATE__"), "(InPrivate)", "Preserve InPrivate sentinel")
        expectEqual(UsageTrackerModule.categorize(bundleId: "com.microsoft.edgemac", domain: "bilibili.com"), "video", "Categorize bilibili as video")
        expectEqual(UsageTrackerModule.categorize(bundleId: "com.microsoft.edgemac", domain: "github.com"), "dev", "Categorize github as dev")
    }

    // 3. WakeOnLAN 102-byte magic packet structure
    static func testWakeOnLANMagicPacket() {
        let packet = try? WakeOnLANModule.buildMagicPacket(macAddress: "AA:BB:CC:DD:EE:FF")
        expect(packet != nil, "Valid colon MAC produces magic packet")
        if let packet {
            expectEqual(packet.count, 102, "Magic packet must be exactly 102 bytes")
            let bytes = [UInt8](packet)
            expectEqual(Array(bytes[0..<6]), [0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF], "First 6 bytes must be 0xFF")
            let expectedMAC: [UInt8] = [0xAA, 0xBB, 0xCC, 0xDD, 0xEE, 0xFF]
            var all16Match = true
            for i in 0..<16 {
                let start = 6 + i * 6
                let slice = Array(bytes[start..<(start + 6)])
                if slice != expectedMAC {
                    all16Match = false
                    break
                }
            }
            expect(all16Match, "Remaining 96 bytes must be 16 exact repetitions of MAC address")
        }

        let dashPacket = try? WakeOnLANModule.buildMagicPacket(macAddress: "12-34-56-78-9a-bc")
        expectEqual(dashPacket?.count, 102, "Dash-separated lowercase MAC produces 102-byte packet")

        var invalidThrew = false
        do {
            _ = try WakeOnLANModule.buildMagicPacket(macAddress: "ZZ:BB:CC:DD:EE:FF")
        } catch {
            invalidThrew = true
        }
        expect(invalidThrew, "Invalid hex MAC throws error")
    }

    // 4. Clipboard ConcealedType / Bitwarden privacy filter & FTS5 search
    static func testClipboardPrivacyAndFTS5(tempRoot: URL) {
        let excluded = SettingsSnapshot.makeDefault().clipboardExcludedBundles
        expect(
            ClipboardModule.shouldIgnore(
                pasteboardTypeRawValues: ["public.utf8-plain-text", "org.nspasteboard.ConcealedType"],
                frontmostBundleID: "com.apple.TextEdit",
                excludedBundles: excluded
            ),
            "ConcealedType must be ignored"
        )
        expect(
            ClipboardModule.shouldIgnore(
                pasteboardTypeRawValues: ["org.nspasteboard.TransientType"],
                frontmostBundleID: "com.apple.TextEdit",
                excludedBundles: excluded
            ),
            "TransientType must be ignored"
        )
        expect(
            ClipboardModule.shouldIgnore(
                pasteboardTypeRawValues: ["org.nspasteboard.AutoGeneratedType"],
                frontmostBundleID: "com.apple.TextEdit",
                excludedBundles: excluded
            ),
            "AutoGeneratedType must be ignored"
        )
        expect(
            ClipboardModule.shouldIgnore(
                pasteboardTypeRawValues: ["com.agilebits.onepassword.secret"],
                frontmostBundleID: "com.apple.Safari",
                excludedBundles: excluded
            ),
            "1Password custom pasteboard type must be ignored"
        )
        expect(
            ClipboardModule.shouldIgnore(
                pasteboardTypeRawValues: ["public.utf8-plain-text"],
                frontmostBundleID: "com.bitwarden.desktop",
                excludedBundles: excluded
            ),
            "Bitwarden frontmost app must be ignored"
        )
        expect(
            ClipboardModule.shouldIgnore(
                pasteboardTypeRawValues: ["public.utf8-plain-text"],
                frontmostBundleID: "com.apple.keychainaccess",
                excludedBundles: excluded
            ),
            "Keychain Access must be ignored"
        )
        expect(
            !ClipboardModule.shouldIgnore(
                pasteboardTypeRawValues: ["public.utf8-plain-text"],
                frontmostBundleID: "com.apple.TextEdit",
                excludedBundles: excluded
            ),
            "Normal TextEdit copy must be allowed"
        )

        // FTS5 search + dedup + pinned snippets
        let dbPath = tempRoot.appendingPathComponent("clip_test.db").path
        let imgDir = tempRoot.appendingPathComponent("clip_images", isDirectory: true)
        let db = try! Database(path: dbPath)
        MainActor.assumeIsolated {
            let clip = ClipboardModule(database: db, imagesDir: imgDir)
            _ = clip.recordTextItem("swiftc -target arm64-apple-macosx14.0 main.swift", sourceApp: "Terminal", maxItems: 50)
            _ = clip.recordTextItem("Wake on LAN 局域网唤醒测试", sourceApp: "Notes", isPinned: true, snippetTitle: "WoL 备忘", maxItems: 50)
            _ = clip.recordTextItem("swiftc -target arm64-apple-macosx14.0 main.swift", sourceApp: "Terminal", maxItems: 50) // duplicate

            expectEqual(clip.fetchRecent(limit: 10).count, 2, "SHA256 deduplication keeps item count at 2")
            let ftsHits = clip.search(query: "arm64", limit: 10)
            expectEqual(ftsHits.count, 1, "FTS5 search matches 'arm64' token")
            expect(ftsHits.first?.textContent.contains("swiftc") == true, "FTS5 result contains swiftc command")

            let cjkHits = clip.search(query: "局域网唤醒", limit: 10)
            expectEqual(cjkHits.count, 1, "CJK search matches pinned Chinese snippet")
            expectEqual(cjkHits.first?.snippetTitle, "WoL 备忘", "Snippet title preserved")
        }
    }

    // 5. FanScheduleRule same-day (02:00-09:00) & overnight wrap-around (23:00-07:00)
    static func testFanScheduleRules() {
        let sameDay = FanScheduleRule(
            name: "夜间静音",
            enabled: true,
            startHour: 2, startMinute: 0,
            endHour: 9, endMinute: 0,
            mode: "manual",
            targetRPM: 1800
        )
        expect(!sameDay.matches(hour: 1, minute: 59), "Same-day 02:00-09:00 excludes 01:59")
        expect(sameDay.matches(hour: 2, minute: 0), "Same-day 02:00-09:00 includes start 02:00")
        expect(sameDay.matches(hour: 5, minute: 30), "Same-day 02:00-09:00 includes 05:30")
        expect(sameDay.matches(hour: 8, minute: 59), "Same-day 02:00-09:00 includes 08:59")
        expect(!sameDay.matches(hour: 9, minute: 0), "Same-day 02:00-09:00 excludes end 09:00")

        let overnight = FanScheduleRule(
            name: "跨夜低噪",
            enabled: true,
            startHour: 23, startMinute: 0,
            endHour: 7, endMinute: 0,
            mode: "manual",
            targetRPM: 1600
        )
        expect(!overnight.matches(hour: 22, minute: 59), "Overnight 23:00-07:00 excludes 22:59")
        expect(overnight.matches(hour: 23, minute: 0), "Overnight 23:00-07:00 includes start 23:00")
        expect(overnight.matches(hour: 23, minute: 59), "Overnight 23:00-07:00 includes 23:59")
        expect(overnight.matches(hour: 0, minute: 0), "Overnight 23:00-07:00 includes midnight 00:00")
        expect(overnight.matches(hour: 3, minute: 15), "Overnight 23:00-07:00 includes 03:15")
        expect(overnight.matches(hour: 6, minute: 59), "Overnight 23:00-07:00 includes 06:59")
        expect(!overnight.matches(hour: 7, minute: 0), "Overnight 23:00-07:00 excludes end 07:00")
        expect(!overnight.matches(hour: 14, minute: 0), "Overnight 23:00-07:00 excludes afternoon 14:00")

        let disabled = FanScheduleRule(
            name: "已禁用",
            enabled: false,
            startHour: 0, startMinute: 0,
            endHour: 23, endMinute: 59,
            mode: "manual",
            targetRPM: 3000
        )
        expect(!disabled.matches(hour: 12, minute: 0), "Disabled rule never matches")

        let matchedAt03 = ThermalFanModule.evaluateSchedule(rules: [disabled, sameDay, overnight], hour: 3, minute: 0)
        expectEqual(matchedAt03?.id, sameDay.id, "evaluateSchedule skips disabled rule and picks first enabled match")

        let matchedAt15 = ThermalFanModule.evaluateSchedule(rules: [disabled, sameDay, overnight], hour: 15, minute: 0)
        expect(matchedAt15 == nil, "Outside all windows returns nil (fallback to Automatic)")

        // Preset & Curve schedule rules + Codable round-trip
        let presetRule = FanScheduleRule(
            name: "日间静音预设",
            enabled: true,
            startHour: 9, startMinute: 0,
            endHour: 18, endMinute: 0,
            mode: "preset",
            targetRPM: 0,
            preset: .quiet
        )
        expectEqual(presetRule.mode, "preset", "Preset schedule preserves preset mode")
        expectEqual(presetRule.preset, .quiet, "Preset schedule preserves FanPreset.quiet")
        expect(presetRule.matches(hour: 12, minute: 30), "Preset rule matches 12:30")

        let curveCfg = FanCurveConfig(
            sensor: .externalDriveMax,
            startTempC: 42,
            maxTempC: 62,
            minRPM: 1400,
            maxRPM: 4200,
            hysteresisC: 2.0
        )
        let curveRule = FanScheduleRule(
            name: "外置硬盘温控曲线",
            enabled: true,
            startHour: 18, startMinute: 0,
            endHour: 23, endMinute: 0,
            mode: "sensorCurve",
            targetRPM: 0,
            curveConfig: curveCfg
        )
        expectEqual(curveRule.mode, "curve", "sensorCurve normalizes to 'curve'")
        expectEqual(curveRule.curveConfig?.sensor, .externalDriveMax, "Curve rule preserves externalDriveMax sensor")
        expect(curveRule.modeDisplaySummary.contains("温控曲线"), "Curve rule display summary includes 温控曲线")

        if let encoded = try? JSONEncoder().encode([presetRule, curveRule]),
           let decoded = try? JSONDecoder().decode([FanScheduleRule].self, from: encoded) {
            expectEqual(decoded.count, 2, "FanScheduleRule array round-trips via Codable")
            expectEqual(decoded[0].preset, .quiet, "Decoded preset rule keeps .quiet")
            expectEqual(decoded[1].curveConfig?.startTempC, 42.0, "Decoded curve rule keeps startTempC")
        } else {
            expect(false, "FanScheduleRule Codable round-trip failed")
        }
    }

    // 5b. Temperature Curve Interpolation, Safety Floor & Hysteresis
    static func testFanCurveInterpolationAndHysteresis() {
        let linear = FanCurveConfig(
            sensor: .cpuAvg,
            startTempC: 50,
            maxTempC: 90,
            minRPM: 1200,
            maxRPM: 4800,
            hysteresisC: 2.5
        )
        expectEqual(linear.evaluateTargetRPM(temperatureC: 40, hardwareMinRPM: 1000, hardwareMaxRPM: 5000), 1200, "Below startTemp clamps to minRPM")
        expectEqual(linear.evaluateTargetRPM(temperatureC: 50, hardwareMinRPM: 1000, hardwareMaxRPM: 5000), 1200, "At startTemp equals minRPM")
        expectEqual(linear.evaluateTargetRPM(temperatureC: 70, hardwareMinRPM: 1000, hardwareMaxRPM: 5000), 3000, "Midpoint 70°C interpolates to 3000 RPM")
        expectEqual(linear.evaluateTargetRPM(temperatureC: 90, hardwareMinRPM: 1000, hardwareMaxRPM: 5000), 4800, "At maxTemp equals maxRPM")
        expectEqual(linear.evaluateTargetRPM(temperatureC: 100, hardwareMinRPM: 1000, hardwareMaxRPM: 5000), 4800, "Above maxTemp clamps to maxRPM")

        // Safety floor + hardware clamping
        let floored = FanCurveConfig(
            sensor: .cpuAvg,
            startTempC: 50,
            maxTempC: 85,
            minRPM: 800,
            maxRPM: 6000,
            hysteresisC: 2.0,
            safetyFloorRPM: 1500
        )
        expectEqual(floored.evaluateTargetRPM(temperatureC: 45, hardwareMinRPM: 1200, hardwareMaxRPM: 4900), 1500, "Safety floor raises low-end RPM to 1500")
        expectEqual(floored.evaluateTargetRPM(temperatureC: 95, hardwareMinRPM: 1200, hardwareMaxRPM: 4900), 4900, "Hardware maxRPM clamps high-end RPM to 4900")

        // Multi-point piecewise linear curve (unsorted input gets sorted by temp)
        let multi = FanCurveConfig(
            sensor: .cpuMax,
            startTempC: 40,
            maxTempC: 90,
            minRPM: 1200,
            maxRPM: 4800,
            hysteresisC: 2.0,
            customPoints: [
                FanCurvePoint(tempC: 80, rpm: 4000),
                FanCurvePoint(tempC: 40, rpm: 1200),
                FanCurvePoint(tempC: 60, rpm: 2000)
            ]
        )
        expectEqual(multi.evaluateTargetRPM(temperatureC: 50, hardwareMinRPM: 1000, hardwareMaxRPM: 5000), 1600, "Piecewise seg1 midpoint 50°C -> 1600 RPM")
        expectEqual(multi.evaluateTargetRPM(temperatureC: 70, hardwareMinRPM: 1000, hardwareMaxRPM: 5000), 3000, "Piecewise seg2 midpoint 70°C -> 3000 RPM")

        // Hysteresis + minDeltaRPM evaluation
        let r0 = linear.evaluateWithHysteresis(currentTempC: 70, lastAppliedTempC: nil, lastAppliedRPM: nil, hardwareMinRPM: 1000, hardwareMaxRPM: 5000)
        expect(r0.shouldUpdate && r0.targetRPM == 3000 && r0.reason == "initial", "Initial evaluation updates immediately to 3000 RPM")

        let rSmallRise = linear.evaluateWithHysteresis(currentTempC: 70.5, lastAppliedTempC: 70, lastAppliedRPM: 3000, hardwareMinRPM: 1000, hardwareMaxRPM: 5000, minDeltaRPM: 100)
        expect(!rSmallRise.shouldUpdate && rSmallRise.reason == "delta_below_threshold", "Small rise (<100 RPM delta) holds speed")

        let rBigRise = linear.evaluateWithHysteresis(currentTempC: 75, lastAppliedTempC: 70, lastAppliedRPM: 3000, hardwareMinRPM: 1000, hardwareMaxRPM: 5000, minDeltaRPM: 100)
        expect(rBigRise.shouldUpdate && rBigRise.targetRPM == 3450 && rBigRise.reason == "temp_rise", "Rising temp responds immediately to 3450 RPM")

        let rHystHold = linear.evaluateWithHysteresis(currentTempC: 73.5, lastAppliedTempC: 75, lastAppliedRPM: 3450, hardwareMinRPM: 1000, hardwareMaxRPM: 5000, minDeltaRPM: 100)
        expect(!rHystHold.shouldUpdate && rHystHold.targetRPM == 3450 && rHystHold.reason == "hysteresis_hold", "Cooling by 1.5°C < 2.5°C hysteresis holds RPM")

        let rCoolDrop = linear.evaluateWithHysteresis(currentTempC: 72.0, lastAppliedTempC: 75, lastAppliedRPM: 3450, hardwareMinRPM: 1000, hardwareMaxRPM: 5000, minDeltaRPM: 100)
        expect(rCoolDrop.shouldUpdate && rCoolDrop.targetRPM == 3180 && rCoolDrop.reason == "temp_drop", "Cooling by 3.0°C >= 2.5°C hysteresis drops RPM cleanly")
    }

    // 5c. High-Temperature Safety Override (>= 95 °C with release margin)
    static func testHighTempSafetyGuard() {
        expect(!ThermalFanModule.evaluateSafetyGuard(enabled: true, cpuMaxTempC: 94.9, thresholdC: 95, currentlyActive: false), "94.9°C does not trigger 95°C safety guard")
        expect(ThermalFanModule.evaluateSafetyGuard(enabled: true, cpuMaxTempC: 95.0, thresholdC: 95, currentlyActive: false), "95.0°C triggers safety guard")
        expect(ThermalFanModule.evaluateSafetyGuard(enabled: true, cpuMaxTempC: 98.2, thresholdC: 95, currentlyActive: false), "98.2°C triggers safety guard")
        expect(ThermalFanModule.evaluateSafetyGuard(enabled: true, cpuMaxTempC: 88.0, thresholdC: 95, currentlyActive: true, releaseMarginC: 8.0), "88°C stays active inside 8°C release margin (>87°C)")
        expect(!ThermalFanModule.evaluateSafetyGuard(enabled: true, cpuMaxTempC: 87.0, thresholdC: 95, currentlyActive: true, releaseMarginC: 8.0), "87°C releases safety guard (threshold - 8°C)")
        expect(!ThermalFanModule.evaluateSafetyGuard(enabled: false, cpuMaxTempC: 102.0, thresholdC: 95, currentlyActive: false), "Disabled safety guard never triggers")
        expect(!ThermalFanModule.evaluateSafetyGuard(enabled: true, cpuMaxTempC: nil, thresholdC: 95, currentlyActive: false), "Nil CPU temp does not trigger safety guard")
    }

    // 5d. MenuBarConfig Serialization, Reordering, Icon Hiding, extDriveTemp & fanRPM Formatting
    static func testMenuBarConfigAndFormatting() {
        var cfg = MenuBarConfig.makeDefault()
        expect(cfg.showAppIcon && cfg.iconStyle == "monogram", "Default MenuBarConfig shows monogram icon")
        expect(!cfg.needsExternalDriveMetric, "Default config does not enable extDriveTemp")

        // Enable extDriveTemp & fanRPM, reorder fanRPM up, hide icon, switch separator & compact
        cfg.setEnabled(MenuBarMetricID.extDriveTemp, enabled: true)
        cfg.setEnabled(MenuBarMetricID.fanRPM, enabled: true)
        cfg.showAppIcon = false
        cfg.iconStyle = "hidden"
        cfg.separator = " | "
        cfg.compactFormat = true
        if let fanIdx = cfg.items.firstIndex(where: { $0.id == MenuBarMetricID.fanRPM }), fanIdx > 0 {
            let prevId = cfg.items[fanIdx - 1].id
            cfg.moveItem(at: fanIdx, by: -1)
            expectEqual(cfg.items[fanIdx - 1].id, MenuBarMetricID.fanRPM, "moveItem swaps fanRPM up one slot")
            expectEqual(cfg.items[fanIdx].id, prevId, "moveItem moves previous item down one slot")
        }

        let norm = cfg.normalized()
        expect(!norm.showAppIcon && norm.iconStyle == "hidden", "Normalized config keeps hidden app icon")
        expect(norm.needsThermalMetrics && norm.needsExternalDriveMetric, "Normalized config reports thermal + extDrive polling needed")

        // Codable round-trip
        if let data = try? JSONEncoder().encode(norm),
           let decoded = try? JSONDecoder().decode(MenuBarConfig.self, from: data) {
            expectEqual(decoded, norm, "MenuBarConfig round-trips cleanly via JSON")
        } else {
            expect(false, "MenuBarConfig JSON round-trip failed")
        }

        // Legacy SettingsSnapshot without menuBarConfig decodes backward-compatibly
        let legacyJSON = """
        {"menuBarWidgets":["cpuTemp","extDriveTemp","fanRPM"]}
        """
        if let legacySnap = try? JSONDecoder().decode(SettingsSnapshot.self, from: Data(legacyJSON.utf8)) {
            expect(legacySnap.menuBarConfig.isEnabled(MenuBarMetricID.extDriveTemp), "Legacy decode migrates extDriveTemp")
            expect(legacySnap.menuBarConfig.isEnabled(MenuBarMetricID.fanRPM), "Legacy decode migrates fanRPM")
            expect(!legacySnap.menuBarConfig.isEnabled(MenuBarMetricID.netSpeed), "Legacy decode keeps omitted metric disabled")
        } else {
            expect(false, "Legacy SettingsSnapshot decode failed")
        }

        // Formatter output checks
        let values = MenuBarMetricValues(
            activeSeconds: 3600 + 25 * 60,
            rxBytesPerSec: 2 * 1_048_576,
            txBytesPerSec: 512 * 1024,
            cpuTempC: 54.0,
            gpuTempC: 48.0,
            extDriveTempC: 49.0,
            fanRPM: 2400,
            caffeinateActive: false
        )
        let rendered = MenuBarFormatter.renderPlainText(config: norm, values: values)
        expect(rendered.contains(" | "), "Custom separator ' | ' applied")
        expect(rendered.contains("D49°"), "Compact extDriveTemp renders with 'D' label when multiple temps enabled, got: \(rendered)")
        expect(rendered.contains("2.4k") || rendered.contains("2400"), "Compact fanRPM renders speed, got: \(rendered)")
    }

    // 5e. MenuBar Right-Click Module Toggles (all 13 modules with checkmarks + toggle sync)
    static func testMenuBarRightClickModuleToggles() {
        MainActor.assumeIsolated {
            let registry = ModuleRegistry.shared
            if registry.modules.isEmpty {
                registry.register(UsageTrackerModule())
                registry.register(WakeOnLANModule())
                registry.register(CaffeinateModule())
                registry.register(NetPortsModule())
                registry.register(WindowSnapModule())
                registry.register(ClipboardModule())
                registry.register(CaptureModule())
                registry.register(ThermalFanModule())
                registry.register(FinderActionsModule())
                registry.register(StandLockModule())
                registry.register(WallpaperModule())
                let hider = MenuBarHiderModule()
                hider.bypassSystemStatusBarForTesting = true
                registry.register(hider)
                let qs = QuickShortcutsModule(storageDirectory: FileManager.default.temporaryDirectory.appendingPathComponent("qs_rc_\(UUID().uuidString)"))
                qs.bypassSystemIntegrationsForTesting = true
                registry.register(qs)
            }
            expectEqual(registry.modules.count, 13, "ModuleRegistry holds all 13 modules")

            let controller = MenuBarController(
                onOpenDashboard: { _ in },
                onOpenMenuBarSettings: {},
                onToggleClipboardPanel: {},
                onQuit: {}
            )
            let menu = controller.buildRightClickMenu()
            let moduleItems = menu.items.filter { ($0.representedObject as? String) != nil }
            expectEqual(moduleItems.count, 13, "Right-click NSMenu lists all 13 modules")

            let allMatchState = moduleItems.allSatisfy { item in
                guard let id = item.representedObject as? String else { return false }
                let expected: NSControl.StateValue = registry.isModuleEnabled(id) ? .on : .off
                return item.state == expected
            }
            expect(allMatchState, "All 13 right-click menu checkmarks match ModuleRegistry enabled state")

            // Verify toggling updates ModuleRegistry & restores original state
            if let wolItem = moduleItems.first(where: { ($0.representedObject as? String) == KKModuleID.wol }),
               let action = wolItem.action, let target = wolItem.target {
                let before = registry.isModuleEnabled(KKModuleID.wol)
                _ = target.perform(action, with: wolItem)
                let after = registry.isModuleEnabled(KKModuleID.wol)
                expectEqual(after, !before, "Clicking right-click module item flips ModuleRegistry enabled state")
                // Restore original state cleanly
                registry.setModuleEnabled(KKModuleID.wol, enabled: before)
            } else {
                expect(false, "Could not locate WakeOnLAN right-click menu item")
            }
        }
    }

    // 5f. CaptureModule Overlay & Color Picker Crash-Safe Lifecycle (no objc_release crash)
    static func testCaptureOverlayNoCrashLifecycle() {
        MainActor.assumeIsolated {
            _ = NSApplication.shared
            let cap = CaptureModule()
            cap.start()
            for mode in 0..<3 {
                autoreleasepool {
                    if mode == 0 {
                        cap.startRegionCapture()
                    } else if mode == 1 {
                        cap.startOCRCapture()
                    } else {
                        cap.startQRCapture()
                    }
                    RunLoop.main.run(until: Date().addingTimeInterval(0.08))
                    cap.dismissOverlays()
                    RunLoop.main.run(until: Date().addingTimeInterval(0.08))
                }
            }
            expect(!cap.hasActiveOverlay, "Capture overlays dismissed cleanly across 3 region/ocr/qr cycles without crash")
            cap.stop()
            RunLoop.main.run(until: Date().addingTimeInterval(0.08))
            expect(!cap.isRunning, "CaptureModule stops cleanly after overlay cycles")
        }
    }

    // 6. OOXML Template ZIP generation sanity check
    static func testOOXMLTemplates(tempRoot: URL) {
        let docx = OOXMLTemplateGenerator.makeDocxData()
        let xlsx = OOXMLTemplateGenerator.makeXlsxData()
        let pptx = OOXMLTemplateGenerator.makePptxData()

        for (name, data) in [("Document.docx", docx), ("Spreadsheet.xlsx", xlsx), ("Presentation.pptx", pptx)] {
            expect(data.count > 100, "\(name) generated non-empty data (\(data.count) bytes)")
            let header = [UInt8](data.prefix(4))
            expectEqual(header, [0x50, 0x4B, 0x03, 0x04], "\(name) starts with valid ZIP PK\\x03\\x04 magic")
        }
    }

    // 7. Zero default hotkey conflicts across all 13 modules
    static func testZeroDefaultHotkeyConflicts() {
        MainActor.assumeIsolated {
            let modules: [KKModule] = [
                UsageTrackerModule(),
                WakeOnLANModule(),
                CaffeinateModule(),
                NetPortsModule(),
                WindowSnapModule(),
                ClipboardModule(),
                CaptureModule(),
                ThermalFanModule(),
                FinderActionsModule(),
                StandLockModule(),
                WallpaperModule(),
                MenuBarHiderModule(),
                QuickShortcutsModule(storageDirectory: FileManager.default.temporaryDirectory.appendingPathComponent("qs_hk_\(UUID().uuidString)"))
            ]
            var seen: [HotkeyBinding: String] = [:]
            var conflicts: [String] = []
            for mod in modules {
                for action in mod.hotkeyActions {
                    if let kc = action.defaultKeyCode, let mods = action.defaultModifiers {
                        let binding = HotkeyBinding(keyCode: kc, modifiers: mods)
                        if let existing = seen[binding] {
                            conflicts.append("\(existing) <-> \(action.id) (\(HotkeyManager.format(binding: binding)))")
                        } else {
                            seen[binding] = action.id
                        }
                    }
                }
            }
            expect(conflicts.isEmpty, "Zero default hotkey conflicts across all 13 modules, found: \(conflicts.joined(separator: ", "))")
        }
    }

    // 8. FinderSync XPC `representedObject == nil` simulation (`MenuItemFromDict`), `.app` package check, & `enabled == false`
    static func testFinderSyncXPCSimulationAndBundles(tempRoot: URL) {
        let cfgURL = tempRoot.appendingPathComponent("finder_config_test.json")
        let targetDir = tempRoot.appendingPathComponent("PlainFolder", isDirectory: true)
        try? FileManager.default.createDirectory(at: targetDir, withIntermediateDirectories: true)

        let enabledConfig: [String: Any] = [
            "enabled": true,
            "templatesDir": tempRoot.path,
            "templateNames": ["Document.docx", "Spreadsheet.xlsx", "Note.md", "Boilerplate.py"]
        ]
        if let data = try? JSONSerialization.data(withJSONObject: enabledConfig, options: []) {
            try? data.write(to: cfgURL)
        }

        let ext = FinderSync()
        ext.configURLOverride = cfgURL
        ext.targetedURLOverride = targetDir

        var dispatched: [(action: String, params: [String: String])] = []
        ext.actionSink = { action, params in
            dispatched.append((action: action, params: params))
        }

        let menu = ext.menu(for: .contextualMenuForContainer)
        expect(!menu.items.isEmpty, "Enabled FinderSync returns non-empty menu")

        // Recursively strip representedObject = nil on EVERY NSMenuItem (exact FinderSync.framework MenuItemFromDict XPC behavior!)
        func stripRepresentedObjects(in m: NSMenu) {
            for item in m.items {
                item.representedObject = nil
                if let sub = item.submenu {
                    stripRepresentedObjects(in: sub)
                }
            }
        }
        stripRepresentedObjects(in: menu)

        if let newFileRoot = menu.items.first(where: { $0.title.contains("新建文件") }),
           let subMenu = newFileRoot.submenu {
            let actionableItems = subMenu.items.filter { !$0.isSeparatorItem && $0.action == #selector(FinderSync.handleNewFile(_:)) }
            expectEqual(actionableItems.count, 5, "Submenu contains 3 selected built-ins + 1 custom extra + 新建文件夹")

            for origItem in actionableItems {
                expect(origItem.representedObject == nil, "representedObject stripped to nil before XPC proxy test")
                expect(origItem.tag > 0, "Menu item carries positive deterministic tag (\(origItem.title))")

                // Allocate a brand-new proxy NSMenuItem carrying ONLY title + tag (exact MenuItemFromDict behavior)
                let xpcProxy = NSMenuItem(title: origItem.title, action: origItem.action, keyEquivalent: "")
                xpcProxy.tag = origItem.tag
                expect(xpcProxy.representedObject == nil, "Fresh XPC proxy has nil representedObject")
                ext.handleNewFile(xpcProxy)
            }

            let resolvedTemplates = dispatched.filter { $0.action == "newfile" }.compactMap { $0.params["template"] }
            expectEqual(
                resolvedTemplates,
                ["Document.docx", "Spreadsheet.xlsx", "Note.md", "Boilerplate.py", "folder"],
                "All templates resolved accurately via NSMenuItem.tag across XPC with representedObject == nil"
            )
            expect(dispatched.allSatisfy { $0.params["dir"] == targetDir.path }, "All newfile dispatches target PlainFolder")
        } else {
            expect(false, "Could not locate 新建文件 (kkTool) submenu")
        }

        // Test .app / .xcodeproj bundle classification -> isDirectoryURL == false & resolves to parent container
        let fakeAppURL = tempRoot.appendingPathComponent("DemoApp.app", isDirectory: true)
        try? FileManager.default.createDirectory(at: fakeAppURL.appendingPathComponent("Contents/MacOS"), withIntermediateDirectories: true)
        let fakeProjURL = tempRoot.appendingPathComponent("Demo.xcodeproj", isDirectory: true)
        try? FileManager.default.createDirectory(at: fakeProjURL, withIntermediateDirectories: true)

        expect(ext.isDirectoryURL(targetDir), "Plain folder is classified as directory")
        expect(!ext.isDirectoryURL(fakeAppURL), ".app bundle must NOT be classified as plain directory")
        expect(!ext.isDirectoryURL(fakeProjURL), ".xcodeproj package must NOT be classified as plain directory")
        expect(!ext.isDirectoryURL(URL(fileURLWithPath: "/Applications/kkTool.app", isDirectory: true)), "/Applications/kkTool.app must NOT be classified as plain directory")

        dispatched.removeAll()
        ext.targetedURLOverride = fakeAppURL
        ext.handleOpenTerminal(NSMenuItem())
        expectEqual(dispatched.last?.params["dir"], tempRoot.path, "Right-clicking .app resolves container directory to parent folder, never inside .app")

        // Test enabled == false in finder_config.json -> returns empty NSMenu()
        let disabledConfig: [String: Any] = [
            "enabled": false,
            "templatesDir": tempRoot.path,
            "templateNames": ["Document.docx"]
        ]
        if let data = try? JSONSerialization.data(withJSONObject: disabledConfig, options: []) {
            try? data.write(to: cfgURL)
        }
        let disabledMenu = ext.menu(for: .contextualMenuForContainer)
        expect(disabledMenu.items.isEmpty, "FinderSync returns empty NSMenu when enabled == false in finder_config.json")
    }

    // 9. UsageTracker cross-hour breakdown, pre-sleep/pre-lock AFK subtraction, zero 0.0s zombies, & loginwindow exclusion
    static func testUsageHourlyBreakdownPreSleepZombieAndLoginWindow(tempRoot: URL) {
        let dbPath = tempRoot.appendingPathComponent("usage_wave2.db").path
        let db = try! Database(path: dbPath)
        // Seed a historical 0.0s zombie row to verify init purges it
        _ = try? db.execute(
            """
            INSERT INTO usage_sessions (start_ts, end_ts, day_key, app_bundle_id, app_name, window_title, domain, category, mode)
            VALUES (1000.0, 1000.0, '2026-06-14', 'com.apple.TextEdit', 'TextEdit', 'Doc', '', 'productivity', 'active');
            """
        )

        var snap = SettingsSnapshot.makeDefault()
        snap.usageIdleThresholdSec = 180
        snap.usageDayBoundaryHour = 4
        let tracker = UsageTrackerModule(database: db, settingsProvider: { snap })

        let zombieAfterInit = (try? db.query("SELECT id FROM usage_sessions WHERE end_ts <= start_ts;")) ?? []
        expect(zombieAfterInit.isEmpty, "UsageTrackerModule init purges historical 0.0s zombie rows")

        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone.current

        // A) Cross-hour session 11:45–12:30 -> 15m (900s) in hour 11 and 30m (1800s) in hour 12, never >60m!
        let d1145 = makeDate(year: 2026, month: 6, day: 16, hour: 11, minute: 45, calendar: cal)
        let d1230 = makeDate(year: 2026, month: 6, day: 16, hour: 12, minute: 30, calendar: cal)
        try! db.execute(
            """
            INSERT INTO usage_sessions (start_ts, end_ts, day_key, app_bundle_id, app_name, window_title, domain, category, mode)
            VALUES (?, ?, '2026-06-16', 'com.apple.dt.Xcode', 'Xcode', 'Editor', '', 'dev', 'active');
            """,
            params: [d1145.timeIntervalSince1970, d1230.timeIntervalSince1970]
        )

        let buckets = tracker.queryHourlyBreakdown(dayKey: "2026-06-16", calendar: cal)
        expectEqual(buckets.count, 24, "Hourly breakdown returns 24 buckets")
        expect(abs(buckets[11].activeSeconds - 900.0) < 0.5, "11:45–12:30 puts exactly 15m (900s) into 11:00 bucket, got \(buckets[11].activeSeconds)")
        expect(abs(buckets[12].activeSeconds - 1800.0) < 0.5, "11:45–12:30 puts exactly 30m (1800s) into 12:00 bucket, got \(buckets[12].activeSeconds)")
        expect(abs(buckets[13].activeSeconds) < 0.5, "13:00 bucket must remain 0s, got \(buckets[13].activeSeconds)")
        expect(buckets.allSatisfy { $0.activeSeconds <= 3600.01 }, "No 1-hour bucket ever exceeds 60m (3600s)")

        // Half-hour UTC+5:30 timezone check on multi-hour 11:05–12:55 session
        var calIST = Calendar(identifier: .gregorian)
        calIST.timeZone = TimeZone(secondsFromGMT: 5 * 3600 + 1800)!
        let istStart = makeDate(year: 2026, month: 6, day: 17, hour: 11, minute: 5, calendar: calIST)
        let istEnd = makeDate(year: 2026, month: 6, day: 17, hour: 12, minute: 55, calendar: calIST)
        try! db.execute(
            """
            INSERT INTO usage_sessions (start_ts, end_ts, day_key, app_bundle_id, app_name, window_title, domain, category, mode)
            VALUES (?, ?, '2026-06-17', 'com.apple.Terminal', 'Terminal', 'zsh', '', 'dev', 'active');
            """,
            params: [istStart.timeIntervalSince1970, istEnd.timeIntervalSince1970]
        )
        let istBuckets = tracker.queryHourlyBreakdown(dayKey: "2026-06-17", calendar: calIST)
        expect(abs(istBuckets[11].activeSeconds - 3300.0) < 0.5, "UTC+5:30 11:05–12:55 -> 55m (3300s) in hour 11, got \(istBuckets[11].activeSeconds)")
        expect(abs(istBuckets[12].activeSeconds - 3300.0) < 0.5, "UTC+5:30 11:05–12:55 -> 55m (3300s) in hour 12, got \(istBuckets[12].activeSeconds)")
        expect(istBuckets.allSatisfy { $0.activeSeconds <= 3600.01 }, "UTC+5:30 buckets strictly <= 60m")

        // B) Pre-sleep / pre-lock AFK subtraction + zero 0.0s zombie rows + loginwindow exclusion
        let lockDayDate = makeDate(year: 2026, month: 6, day: 18, hour: 14, minute: 0, calendar: cal)
        let t0 = lockDayDate.timeIntervalSince1970

        // Active for 60s (t0 .. t0+60)
        for offset in stride(from: 0.0, through: 60.0, by: 5.0) {
            tracker.processSample(
                now: t0 + offset,
                idleSeconds: 0,
                frontBundleId: "com.microsoft.VSCode",
                frontAppName: "VS Code",
                windowTitle: "main.swift",
                domain: "",
                isMediaSignalActive: false
            )
        }
        // User walks away at t0+60; polls continue until t0+175 with idleSeconds = 115s (< 180s threshold!)
        for offset in stride(from: 65.0, through: 175.0, by: 5.0) {
            tracker.processSample(
                now: t0 + offset,
                idleSeconds: offset - 60.0,
                frontBundleId: "com.microsoft.VSCode",
                frontAppName: "VS Code",
                windowTitle: "main.swift",
                domain: "",
                isMediaSignalActive: false
            )
        }
        // Screen locks at t0+180 while idleSeconds = 120s (< 180s threshold!) -> MUST subtract 120s AFK tail!
        tracker.handleSystemInactive(now: t0 + 180.0, idleSeconds: 120.0)

        // Activity at loginwindow / ScreenSaverEngine must NEVER be credited as active work
        for offset in stride(from: 200.0, through: 230.0, by: 5.0) {
            tracker.processSample(
                now: t0 + offset,
                idleSeconds: 0,
                frontBundleId: "com.apple.loginwindow",
                frontAppName: "loginwindow",
                windowTitle: "",
                domain: "",
                isMediaSignalActive: false
            )
            tracker.processSample(
                now: t0 + offset + 2.0,
                idleSeconds: 0,
                frontBundleId: "com.apple.ScreenSaver.Engine",
                frontAppName: "ScreenSaverEngine",
                windowTitle: "",
                domain: "",
                isMediaSignalActive: false
            )
        }

        // Single-tick session followed immediately by sleep -> must NOT leave 0.0s zombie row
        tracker.processSample(
            now: t0 + 300.0,
            idleSeconds: 0,
            frontBundleId: "com.apple.Notes",
            frontAppName: "Notes",
            windowTitle: "Quick",
            domain: "",
            isMediaSignalActive: false
        )
        tracker.handleSystemInactive(now: t0 + 300.0, idleSeconds: 0)

        let lockDaySummary = tracker.querySummary(days: 1, endDate: lockDayDate)
        expect(abs(lockDaySummary.activeSeconds - 60.0) <= 1.0, "Pre-lock AFK subtraction + loginwindow exclusion yields ~60s active time, got \(lockDaySummary.activeSeconds)")

        let topApps = tracker.queryTopApps(days: 1, endDate: lockDayDate)
        expect(!topApps.contains(where: { $0.bundleId == "com.apple.loginwindow" || $0.bundleId == "com.apple.ScreenSaver.Engine" }), "loginwindow and ScreenSaver.Engine excluded from usage")

        let zombies = (try? db.query("SELECT id FROM usage_sessions WHERE end_ts <= start_ts;")) ?? []
        expectEqual(zombies.count, 0, "Zero 0.0s zombie rows in usage_sessions")
    }

    // 10. WakeOnLAN active LAN interface enumeration (en0 included, utun*/lo*/awdl*/llw*/bridge* excluded)
    static func testWakeOnLANActiveInterfaces() {
        let lanFlags = Int32(IFF_UP | IFF_BROADCAST)
        expect(WakeOnLANModule.isEligibleLANInterface(name: "en0", flags: lanFlags), "en0 UP|BROADCAST is eligible LAN interface")
        expect(WakeOnLANModule.isEligibleLANInterface(name: "en1", flags: lanFlags), "en1 UP|BROADCAST is eligible LAN interface")
        expect(!WakeOnLANModule.isEligibleLANInterface(name: "utun5", flags: Int32(IFF_UP | IFF_POINTOPOINT)), "utun5 POINTOPOINT excluded")
        expect(!WakeOnLANModule.isEligibleLANInterface(name: "utun0", flags: lanFlags), "utun0 excluded even if broadcast flag set")
        expect(!WakeOnLANModule.isEligibleLANInterface(name: "lo0", flags: Int32(IFF_UP | IFF_LOOPBACK)), "lo0 loopback excluded")
        expect(!WakeOnLANModule.isEligibleLANInterface(name: "awdl0", flags: lanFlags), "awdl0 excluded")
        expect(!WakeOnLANModule.isEligibleLANInterface(name: "llw0", flags: lanFlags), "llw0 excluded")
        expect(!WakeOnLANModule.isEligibleLANInterface(name: "bridge0", flags: lanFlags), "bridge0 excluded")

        let liveIfaces = WakeOnLANModule.activeLANBroadcastInterfaces()
        expect(!liveIfaces.isEmpty, "Live activeLANBroadcastInterfaces() finds at least 1 physical LAN interface")
        expect(liveIfaces.contains(where: { $0.name == "en0" }), "Live activeLANBroadcastInterfaces() includes en0, got \(liveIfaces.map(\.name))")
        if let en0 = liveIfaces.first(where: { $0.name == "en0" }) {
            expect(en0.broadcastAddress.hasSuffix(".255") && en0.broadcastAddress != "0.0.0.0", "en0 carries valid subnet broadcast IP (\(en0.broadcastAddress))")
        }
        let forbidden = liveIfaces.filter { iface in
            let n = iface.name.lowercased()
            return n.hasPrefix("utun") || n.hasPrefix("lo") || n.hasPrefix("awdl") || n.hasPrefix("llw") || n.hasPrefix("bridge")
        }
        expect(forbidden.isEmpty, "Zero utun/lo/awdl/llw/bridge interfaces in activeLANBroadcastInterfaces(), found: \(forbidden)")

        // Local network permission error classifier: offline target EHOSTUNREACH must NOT be misclassified as denied
        expect(!WakeOnLANModule.isNWLocalNetworkDeniedError(.posix(.EHOSTUNREACH)), "Offline host EHOSTUNREACH must not be misclassified as local network permission denied")
        expect(WakeOnLANModule.isNWLocalNetworkDeniedError(.dns(-65570)), "kDNSServiceErr_PolicyDenied (-65570) is authoritative local network denial")
        expect(WakeOnLANModule.isNWLocalNetworkDeniedError(.posix(.EPERM)), "POSIX EPERM is authoritative local network denial")
        expect(WakeOnLANModule.isNWLocalNetworkDeniedError(.posix(.EACCES)), "POSIX EACCES is authoritative local network denial")
    }

    // 11. WindowSnap cross-display vertical monitor (1080x1920 next to 2560x1440) target rect & intersection matching
    static func testWindowSnapVerticalCrossDisplay() {
        let screens: [(frame: CGRect, visibleFrame: CGRect)] = [
            // Screen 0: 5K 32C1U scaled 2560x1440
            (frame: CGRect(x: 0, y: 0, width: 2560, height: 1440),
             visibleFrame: CGRect(x: 0, y: 30, width: 2560, height: 1410)),
            // Screen 1: Vertical DELL U2419H 1080x1920 on the left with top/bottom step offsets
            (frame: CGRect(x: -1080, y: -177, width: 1080, height: 1920),
             visibleFrame: CGRect(x: -1030, y: -177, width: 1030, height: 1920))
        ]

        // Window near top step zone on vertical monitor (partially above y = -177) must match Screen 1, NOT teleport to Screen 0!
        let stepZoneWin = CGRect(x: -1020, y: -220, width: 900, height: 500)
        expectEqual(WindowSnapModule.bestScreenIndex(for: stepZoneWin, screens: screens), 1, "Window on vertical monitor step boundary stays on Screen 1")

        // Window straddling boundary (800px on Screen 1, 200px on Screen 0) matches Screen 1 by largest intersection area
        let straddleWin = CGRect(x: -800, y: 200, width: 1000, height: 900)
        expectEqual(WindowSnapModule.bestScreenIndex(for: straddleWin, screens: screens), 1, "Window mostly on vertical monitor matches Screen 1 by area")

        // Maximize & LeftHalf on vertical monitor use full 1920pt height (never clamped to 1410pt!)
        let maxVertical = WindowSnapModule.targetRect(for: .maximize, currentWindowRect: stepZoneWin, screens: screens)
        expectEqual(maxVertical, CGRect(x: -1030, y: -177, width: 1030, height: 1920), "Maximize on vertical monitor fills full 1030x1920 visibleFrame")

        let leftVertical = WindowSnapModule.targetRect(for: .leftHalf, currentWindowRect: stepZoneWin, screens: screens)
        expectEqual(leftVertical?.height, 1920, "LeftHalf on vertical monitor preserves full 1920pt height")
        expectEqual(leftVertical?.width, 515, "LeftHalf on vertical monitor uses half of 1030pt visible width")

        // Moving a wide 2000x1200 window from Screen 0 to Screen 1 via .nextScreen clamps width cleanly inside 1030pt
        let wideMainWin = CGRect(x: 200, y: 100, width: 2000, height: 1200)
        let movedToVertical = WindowSnapModule.targetRect(for: .nextScreen, currentWindowRect: wideMainWin, screens: screens)
        expectEqual(movedToVertical?.width, 1030, "nextScreen clamps 2000pt width to vertical monitor's 1030pt visible width")
        expectEqual(movedToVertical?.height, 1200, "nextScreen keeps 1200pt height inside 1920pt vertical monitor")
    }

    // 12. Capture Retina pixelScale = 2.0 stroke scaling (1:1 regardless of 200px vs 4000px width) + 144-DPI NSBitmapImageRep.size
    static func testCaptureRetinaStrokeAnd144DPI(tempRoot: URL) {
        func makeWhiteCGImage(width: Int, height: Int) -> CGImage {
            let cs = CGColorSpace(name: CGColorSpace.sRGB)!
            let ctx = CGContext(
                data: nil,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width * 4,
                space: cs,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )!
            ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
            ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
            return ctx.makeImage()!
        }

        func measureRedStrokeThicknessAtCenterX(_ image: CGImage) -> Int {
            let w = image.width
            let h = image.height
            var pixels = [UInt8](repeating: 0, count: w * h * 4)
            let cs = CGColorSpace(name: CGColorSpace.sRGB)!
            let ctx = CGContext(
                data: &pixels,
                width: w,
                height: h,
                bitsPerComponent: 8,
                bytesPerRow: w * 4,
                space: cs,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )!
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            let midX = w / 2
            var redRows = 0
            // Scan top half around y = 0.5 * h for the single horizontal arrow shaft
            for y in 0..<h {
                let offset = (y * w + midX) * 4
                let r = pixels[offset]
                let g = pixels[offset + 1]
                let b = pixels[offset + 2]
                if r > 200 && g < 180 && b < 180 {
                    redRows += 1
                }
            }
            return redRows
        }

        let arrow = CaptureAnnotation(
            tool: .arrow,
            start: CGPoint(x: 0.1, y: 0.5),
            end: CGPoint(x: 0.9, y: 0.5)
        )
        let smallOut = CaptureModule.compositeAnnotations([arrow], onto: makeWhiteCGImage(width: 200, height: 200), pixelScale: 2.0)
        let hugeOut = CaptureModule.compositeAnnotations([arrow], onto: makeWhiteCGImage(width: 4000, height: 1000), pixelScale: 2.0)

        let smallStrokePx = measureRedStrokeThicknessAtCenterX(smallOut)
        let hugeStrokePx = measureRedStrokeThicknessAtCenterX(hugeOut)
        expect((4...7).contains(smallStrokePx), "200px @2x arrow shaft thickness is ~5px, got \(smallStrokePx)px")
        expect((4...7).contains(hugeStrokePx), "4000px @2x arrow shaft thickness is ~5px (not 27px club!), got \(hugeStrokePx)px")
        expect(abs(smallStrokePx - hugeStrokePx) <= 1, "Retina stroke thickness matches 1:1 across 200px (\(smallStrokePx)px) and 4000px (\(hugeStrokePx)px)")

        // 144-DPI NSBitmapImageRep.size check
        let rawRetina = makeWhiteCGImage(width: 800, height: 400)
        let rep = CaptureModule.makeScaledBitmapRep(for: rawRetina, scaleFactor: 2.0)
        expectEqual(rep.pixelsWide, 800, "Retina bitmap preserves 800px width")
        expectEqual(rep.pixelsHigh, 400, "Retina bitmap preserves 400px height")
        expectEqual(rep.size, NSSize(width: 400, height: 200), "144-DPI logical point size is 400x200 (@2x)")

        let pngURL = tempRoot.appendingPathComponent("retina_check.png")
        try? CaptureModule.writePNG(rawRetina, to: pngURL, scaleFactor: 2.0)
        if let data = try? Data(contentsOf: pngURL), let reloaded = NSBitmapImageRep(data: data) {
            expectEqual(reloaded.pixelsWide, 800, "Saved PNG keeps 800px width")
            expect(abs(reloaded.size.width - 400.0) < 1.0 && abs(reloaded.size.height - 200.0) < 1.0, "Saved PNG pHYs metadata round-trips 144-DPI 400x200 logical size, got \(reloaded.size)")
        } else {
            expect(false, "Failed to write/reload 144-DPI Retina PNG")
        }

        // New CaptureConfig persistence, toolbar customization & 9-tool CaptureRenderer compositing (incl. mosaic, number, text, rounded corners, 1px border, JPEG)
        var capCfg = CaptureConfig()
        capCfg.showCrosshair = false
        capCfg.delaySeconds = 3
        capCfg.imageFormat = .jpeg
        capCfg.doubleClickAction = .pin
        capCfg.defaultCornerRadius = 12
        capCfg.addBorder1px = true
        capCfg.setPlacement(.menu, for: .mosaic)
        capCfg.setPlacement(.toolbar, for: .undo)
        if let cfgData = try? JSONEncoder().encode(capCfg),
           let cfgDecoded = try? JSONDecoder().decode(CaptureConfig.self, from: cfgData) {
            expectEqual(cfgDecoded.showCrosshair, false, "CaptureConfig preserves showCrosshair")
            expectEqual(cfgDecoded.delaySeconds, 3, "CaptureConfig preserves delaySeconds=3")
            expectEqual(cfgDecoded.imageFormat, .jpeg, "CaptureConfig preserves JPEG format")
            expectEqual(cfgDecoded.doubleClickAction, .pin, "CaptureConfig preserves doubleClickAction=.pin")
            expectEqual(cfgDecoded.defaultCornerRadius, 12, "CaptureConfig preserves defaultCornerRadius=12")
            expectEqual(cfgDecoded.placement(for: .mosaic), .menu, "CaptureConfig preserves custom .menu placement for mosaic")
            expectEqual(cfgDecoded.placement(for: .undo), .toolbar, "CaptureConfig preserves custom .toolbar placement for undo")
        } else {
            expect(false, "CaptureConfig Codable round-trip failed")
        }

        let richAnns: [CaptureAnnotation] = [
            CaptureAnnotation(tool: .ellipse, start: CGPoint(x: 0.1, y: 0.1), end: CGPoint(x: 0.4, y: 0.4), colorHex: "#3B82F6", lineWidth: 3.0),
            CaptureAnnotation(tool: .line, start: CGPoint(x: 0.2, y: 0.8), end: CGPoint(x: 0.8, y: 0.8), colorHex: "#22C55E", lineWidth: 2.5),
            CaptureAnnotation(tool: .brush, start: CGPoint(x: 0.2, y: 0.2), end: CGPoint(x: 0.5, y: 0.5), points: [CGPoint(x: 0.2, y: 0.2), CGPoint(x: 0.35, y: 0.4), CGPoint(x: 0.5, y: 0.5)], colorHex: "#F97316", lineWidth: 3.0),
            CaptureAnnotation(tool: .number, start: CGPoint(x: 0.7, y: 0.5), end: CGPoint(x: 0.7, y: 0.5), number: 1, colorHex: "#EF4444", lineWidth: 3.0),
            CaptureAnnotation(tool: .text, start: CGPoint(x: 0.2, y: 0.6), end: CGPoint(x: 0.2, y: 0.6), text: "测试标注", colorHex: "#EF4444", lineWidth: 3.0),
            CaptureAnnotation(tool: .mosaic, start: CGPoint(x: 0.5, y: 0.1), end: CGPoint(x: 0.9, y: 0.4), colorHex: "#EF4444", lineWidth: 3.0)
        ]
        let richOut = CaptureRenderer.composite(
            annotations: richAnns,
            onto: makeWhiteCGImage(width: 400, height: 300),
            pixelScale: 2.0,
            cornerRadius: 12,
            addBorder1px: true
        )
        expectEqual(richOut.width, 400, "Rich composite preserves width")
        expectEqual(richOut.height, 300, "Rich composite preserves height")

        let jpgURL = tempRoot.appendingPathComponent("retina_check.jpg")
        try? CaptureRenderer.writeImage(richOut, to: jpgURL, format: .jpeg, scaleFactor: 2.0)
        expect(FileManager.default.fileExists(atPath: jpgURL.path), "CaptureRenderer writes valid JPEG output")
    }

    // 13. Clipboard updateSnippet(id:title:text:) CRUD + missing image file guard before clearContents()
    static func testClipboardUpdateSnippetAndMissingImageGuard(tempRoot: URL) {
        let dbPath = tempRoot.appendingPathComponent("clip_wave2.db").path
        let imgDir = tempRoot.appendingPathComponent("clip_wave2_imgs", isDirectory: true)
        let db = try! Database(path: dbPath)

        MainActor.assumeIsolated {
            let clip = ClipboardModule(database: db, imagesDir: imgDir)
            _ = clip.recordTextItem("collision target text", sourceApp: "Notes", maxItems: 50)
            guard let created = clip.createSnippet(title: "初始标题", text: "oldtokenalpha123") else {
                expect(false, "createSnippet failed")
                return
            }
            expect(created.isPinned, "Created snippet is pinned")
            expectEqual(created.snippetTitle, "初始标题", "Initial snippet title matches")

            // Update snippet title & text
            clip.updateSnippet(id: created.id, title: "更新后标题", text: "newtokenomega999")
            let afterEdit = clip.fetchRecent(limit: 10).first(where: { $0.id == created.id })
            expectEqual(afterEdit?.snippetTitle, "更新后标题", "updateSnippet updates snippetTitle")
            expectEqual(afterEdit?.textContent, "newtokenomega999", "updateSnippet updates textContent")
            expectEqual(afterEdit?.isPinned, true, "updateSnippet preserves isPinned == true")
            expectEqual(clip.search(query: "oldtokenalpha123", limit: 10).count, 0, "FTS5 removes old snippet token")
            expectEqual(clip.search(query: "newtokenomega999", limit: 10).count, 1, "FTS5 indexes updated snippet token")

            // Update snippet to match an existing history row's text (dedup hash collision inside transaction)
            clip.updateSnippet(id: created.id, title: "合并去重标题", text: "collision target text")
            let allAfterCollision = clip.fetchRecent(limit: 10)
            expectEqual(allAfterCollision.count, 1, "updateSnippet safely deduplicates matching hash row")
            expectEqual(allAfterCollision.first?.snippetTitle, "合并去重标题", "Updated snippet survives hash deduplication")

            // Missing image file guard before pb.clearContents()
            let pb = NSPasteboard.general
            let previousString = pb.string(forType: .string)
            let sentinel = "KKTOOL_GUARD_SENTINEL_\(UUID().uuidString)"
            pb.clearContents()
            pb.setString(sentinel, forType: .string)

            let missingImageItem = ClipboardItem(
                id: 9999,
                contentType: .image,
                textContent: "[图片 100x100]",
                imagePath: tempRoot.appendingPathComponent("does_not_exist_\(UUID().uuidString).png").path,
                filePaths: [],
                sourceApp: "Preview",
                createdAt: Date(),
                isPinned: false,
                snippetTitle: nil,
                hash: "deadbeef"
            )
            let copied = clip.copyItemToPasteboard(missingImageItem)
            expect(!copied, "copyItemToPasteboard returns false when image file is missing")
            expectEqual(pb.string(forType: .string), sentinel, "Missing image file must NOT wipe existing pasteboard via clearContents()")

            // Restore previous pasteboard string cleanly
            pb.clearContents()
            if let prev = previousString {
                pb.setString(prev, forType: .string)
            }

            // Floating ClipboardPanelController opens at exact 720x480 with search TextField focused (NSTextView field editor)
            let panelCtrl = ClipboardPanelController(module: clip)
            panelCtrl.show()
            RunLoop.main.run(until: Date().addingTimeInterval(0.15))
            expect(panelCtrl.isVisible, "ClipboardPanelController becomes visible on show()")
            if let frame = panelCtrl.panelFrame {
                expect(abs(frame.width - 720) <= 2 && abs(frame.height - 480) <= 2, "ClipboardPanel frame is 720x480, got \(frame.size)")
            }
            if let keyWin = NSApp.windows.first(where: { $0.isVisible && abs($0.frame.width - 720) <= 2 }) {
                expect(keyWin.firstResponder is NSTextView, "ClipboardPanel search TextField acquires NSTextView firstResponder focus immediately on open, got \(String(describing: keyWin.firstResponder))")
            }
            panelCtrl.hide(restorePreviousApp: false)
            RunLoop.main.run(until: Date().addingTimeInterval(0.08))
            expect(!panelCtrl.isVisible, "ClipboardPanelController hides cleanly")
        }
    }

    // 14. HotkeyManager setSuspended(true/false), UInt32.max cleared sentinel, F13–F20 & keypad key names
    static func testHotkeySuspendClearedSentinelAndKeyNames(tempRoot: URL) {
        MainActor.assumeIsolated {
            let cfgURL = tempRoot.appendingPathComponent("hk_settings.json")
            let finderURL = tempRoot.appendingPathComponent("hk_finder.json")
            let store = SettingsStore(configURL: cfgURL, finderMirrorURL: finderURL)
            let hk = HotkeyManager()
            defer { hk.unregisterAll() }

            // Pre-populate cleared sentinel (UInt32.max) in SettingsStore before register()
            store.hotkeys["test.cleared"] = HotkeyBinding(keyCode: UInt32.max, modifiers: 0)

            let actions = [
                KKHotkeyAction(
                    id: "test.cleared",
                    title: "已清除动作",
                    defaultKeyCode: UInt32(kVK_F19),
                    defaultModifiers: KKModifiers.control | KKModifiers.option,
                    handler: {}
                ),
                KKHotkeyAction(
                    id: "test.active",
                    title: "正常动作",
                    defaultKeyCode: UInt32(kVK_F18),
                    defaultModifiers: KKModifiers.control | KKModifiers.option | KKModifiers.shift,
                    handler: {}
                )
            ]
            hk.register(actions: actions, forModule: "testmod", settings: store)

            expect(hk.binding(forActionId: "test.cleared") == nil, "UInt32.max sentinel loads as binding == nil")
            expect(hk.isExplicitlyCleared(actionId: "test.cleared"), "UInt32.max sentinel sets isExplicitlyCleared == true")
            expectEqual(HotkeyManager.format(binding: HotkeyBinding(keyCode: UInt32.max, modifiers: 0)), "未设置", "UInt32.max formats as 未设置")
            expect(!hk.isExplicitlyCleared(actionId: "test.active"), "Default action is not marked cleared")
            expect(hk.binding(forActionId: "test.active") != nil, "Default action keeps active binding")

            // setSuspended(true/false)
            expect(!hk.isSuspended, "HotkeyManager starts unsuspended")
            hk.setSuspended(true)
            expect(hk.isSuspended, "setSuspended(true) suspends Carbon hotkeys")
            expect(hk.binding(forActionId: "test.active") != nil, "Logical binding preserved while suspended")
            hk.setSuspended(false)
            expect(!hk.isSuspended, "setSuspended(false) resumes Carbon hotkeys")

            // updateBinding(nil) -> cleared, resetToDefault -> restored
            hk.updateBinding(nil, forActionId: "test.active", settings: store)
            expect(hk.binding(forActionId: "test.active") == nil && hk.isExplicitlyCleared(actionId: "test.active"), "updateBinding(nil) marks action explicitly cleared")
            hk.resetToDefault(forActionId: "test.active", settings: store)
            expect(hk.binding(forActionId: "test.active") != nil && !hk.isExplicitlyCleared(actionId: "test.active"), "resetToDefault restores default binding and clears flag")

            // F13–F20 & ANSI Keypad key names
            let expectedNames: [(Int, String)] = [
                (kVK_F13, "F13"), (kVK_F14, "F14"), (kVK_F15, "F15"), (kVK_F16, "F16"),
                (kVK_F17, "F17"), (kVK_F18, "F18"), (kVK_F19, "F19"), (kVK_F20, "F20"),
                (kVK_ANSI_Keypad0, "KP0"), (kVK_ANSI_Keypad5, "KP5"), (kVK_ANSI_Keypad9, "KP9"),
                (kVK_ANSI_KeypadEnter, "KP↩"), (kVK_ANSI_KeypadPlus, "KP+"), (kVK_ANSI_KeypadMinus, "KP-"),
                (kVK_ANSI_KeypadMultiply, "KP*"), (kVK_ANSI_KeypadDivide, "KP/"),
                (kVK_ANSI_KeypadDecimal, "KP."), (kVK_ANSI_KeypadEquals, "KP="),
                (kVK_ANSI_KeypadClear, "⌧"), (kVK_ISO_Section, "§")
            ]
            for (vk, expected) in expectedNames {
                expectEqual(HotkeyManager.keyName(for: UInt32(vk)), expected, "Key name for keyCode \(vk)")
            }
            expect(HotkeyManager.isFunctionKey(UInt32(kVK_F1)) && HotkeyManager.isFunctionKey(UInt32(kVK_F20)), "F1..F20 recognized as standalone function keys")
        }
    }

    // 15. Database nested re-entrant inTransaction (SAVEPOINT) + NaN/Infinity bind guard
    static func testDatabaseNestedTransactionsAndNaNGuard(tempRoot: URL) {
        let dbPath = tempRoot.appendingPathComponent("db_nested.db").path
        let db = try! Database(path: dbPath)
        try! db.execute("CREATE TABLE metrics (id INTEGER PRIMARY KEY, val REAL NOT NULL);")

        struct InnerAbort: Error {}

        do {
            try db.inTransaction {
                try db.execute("INSERT INTO metrics (id, val) VALUES (1, 10.5);")

                // Nested savepoint #1 commits cleanly
                try db.inTransaction {
                    try db.execute("INSERT INTO metrics (id, val) VALUES (2, 20.5);")
                }

                // Nested savepoint #2 throws and rolls back ONLY savepoint #2 without aborting outer transaction!
                do {
                    try db.inTransaction {
                        try db.execute("INSERT INTO metrics (id, val) VALUES (3, 30.5);")
                        throw InnerAbort()
                    }
                } catch is InnerAbort {
                    // Expected partial rollback
                }

                // NaN & Infinity bind into NOT NULL REAL column without throwing NOT NULL constraint error
                try db.execute("INSERT INTO metrics (id, val) VALUES (4, ?);", params: [Double.nan])
                try db.execute("INSERT INTO metrics (id, val) VALUES (5, ?);", params: [Double.infinity])
            }
        } catch {
            expect(false, "Nested inTransaction or NaN bind unexpectedly threw: \(error)")
        }

        let rows = (try? db.query("SELECT id, val FROM metrics ORDER BY id ASC;")) ?? []
        let ids = rows.compactMap { $0.int64("id") }
        expectEqual(ids, [1, 2, 4, 5], "Outer + committed inner savepoint rows survive while failed inner savepoint row 3 rolled back")
        expectEqual(rows.first(where: { $0.int64("id") == 4 })?.double("val"), 0.0, "NaN clamped to 0.0 in NOT NULL REAL column")
        expectEqual(rows.first(where: { $0.int64("id") == 5 })?.double("val"), 0.0, "Infinity clamped to 0.0 in NOT NULL REAL column")
    }

    // 16. MCPServer negative/huge Content-Length bounds, NaN JSON sanitization, & kktool-mcp KKTOOL_MCP_URL normalization
    static func testMCPServerHTTPBoundsNaNAndBridgeURL(tempRoot: URL) {
        // A) Negative Content-Length -> 400 Bad Request (no Range crash!)
        let negReq = Data("POST /mcp HTTP/1.1\r\nHost: 127.0.0.1\r\nContent-Length: -1\r\n\r\n{}".utf8)
        switch MCPServer.parseHTTPRequest(from: negReq) {
        case .error(let status, _):
            expect(status.hasPrefix("400"), "Negative Content-Length rejected with 400, got \(status)")
        default:
            expect(false, "Negative Content-Length must return .error(400)")
        }

        // B) Int.max & >4MB Content-Length -> 413 Payload Too Large (no integer overflow!)
        for hugeVal in ["9223372036854775807", "18446744073709551615", "5000000"] {
            let hugeReq = Data("POST /mcp HTTP/1.1\r\nHost: 127.0.0.1\r\nContent-Length: \(hugeVal)\r\n\r\n{}".utf8)
            switch MCPServer.parseHTTPRequest(from: hugeReq) {
            case .error(let status, _):
                expect(status.hasPrefix("413"), "Content-Length \(hugeVal) rejected with 413, got \(status)")
            default:
                expect(false, "Huge Content-Length \(hugeVal) must return .error(413)")
            }
        }

        // C) Transfer-Encoding: chunked decoding
        let chunkedReq = Data("POST /mcp HTTP/1.1\r\nHost: 127.0.0.1\r\nTransfer-Encoding: chunked\r\n\r\n7\r\n{\"id\":1\r\n1\r\n}\r\n0\r\n\r\n".utf8)
        switch MCPServer.parseHTTPRequest(from: chunkedReq) {
        case .ok(let parsed):
            expectEqual(String(data: parsed.body, encoding: .utf8), "{\"id\":1}", "Chunked HTTP body decoded accurately")
        default:
            expect(false, "Valid chunked HTTP request failed to parse")
        }

        // D) NaN / Infinity JSON sanitization (no NSInvalidArgumentException crash!)
        MainActor.assumeIsolated {
            let payload: [String: Any] = [
                "cpu_nan": Double.nan,
                "pos_inf": Double.infinity,
                "neg_inf": -Double.infinity,
                "valid_temp": 48.5,
                "flag": true,
                "nested": ["arr": [1, Double.nan, "ok"]]
            ]
            let jsonData = MCPServer.shared.serializeJSON(payload)
            if let decoded = try? JSONSerialization.jsonObject(with: jsonData) as? [String: Any] {
                expect(decoded["cpu_nan"] is NSNull, "Double.nan sanitized to JSON null")
                expect(decoded["pos_inf"] is NSNull, "+Infinity sanitized to JSON null")
                expect(decoded["neg_inf"] is NSNull, "-Infinity sanitized to JSON null")
                expectEqual(decoded["valid_temp"] as? Double, 48.5, "Finite Double preserved")
                expectEqual(decoded["flag"] as? Bool, true, "Bool true preserved (not coerced to 1)")
            } else {
                expect(false, "serializeJSON output was not valid JSON")
            }
        }

        // E) Live kktool-mcp binary with KKTOOL_MCP_URL="http://127.0.0.1:<port>/mcp" resolves to /mcp (NEVER /mcp/mcp!)
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let candidatePaths = [
            repoRoot.appendingPathComponent("build/kkTools.app/Contents/MacOS/kktool-mcp").path,
            "/Applications/kkTools.app/Contents/MacOS/kktool-mcp",
            "/Applications/kkTools.app/Contents/MacOS/kktools-mcp"
        ]
        guard let bridgeBin = candidatePaths.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else {
            expect(false, "Could not find compiled kktool-mcp binary")
            return
        }

        let listenFD = socket(AF_INET, SOCK_STREAM, 0)
        expect(listenFD >= 0, "Created ephemeral loopback socket for kktool-mcp URL test")
        guard listenFD >= 0 else { return }
        defer { close(listenFD) }

        var yes: Int32 = 1
        setsockopt(listenFD, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = 0
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")

        let bindRC = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(listenFD, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        expectEqual(bindRC, 0, "Bound ephemeral loopback socket")
        guard bindRC == 0, listen(listenFD, 4) == 0 else { return }

        var boundAddr = sockaddr_in()
        var addrLen = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafeMutablePointer(to: &boundAddr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                getsockname(listenFD, $0, &addrLen)
            }
        }
        let port = Int(UInt16(bigEndian: boundAddr.sin_port))

        var capturedRequestLine = ""
        let acceptDone = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
            var clientAddr = sockaddr_in()
            var clientLen = socklen_t(MemoryLayout<sockaddr_in>.size)
            let clientFD = withUnsafeMutablePointer(to: &clientAddr) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    accept(listenFD, $0, &clientLen)
                }
            }
            if clientFD >= 0 {
                var buf = [UInt8](repeating: 0, count: 4096)
                let n = recv(clientFD, &buf, buf.count, 0)
                if n > 0, let raw = String(bytes: buf[0..<n], encoding: .utf8) {
                    capturedRequestLine = raw.components(separatedBy: "\r\n").first ?? ""
                }
                let respBody = "{\"jsonrpc\":\"2.0\",\"id\":77,\"result\":{\"ok\":true}}"
                let resp = "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: \(respBody.utf8.count)\r\nConnection: close\r\n\r\n\(respBody)"
                _ = resp.withCString { ptr in send(clientFD, ptr, strlen(ptr), 0) }
                close(clientFD)
            }
            acceptDone.signal()
        }

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: bridgeBin)
        var env = ProcessInfo.processInfo.environment
        env["KKTOOL_MCP_URL"] = "http://127.0.0.1:\(port)/mcp"
        proc.environment = env
        let inPipe = Pipe()
        let outPipe = Pipe()
        proc.standardInput = inPipe
        proc.standardOutput = outPipe
        proc.standardError = Pipe()
        try? proc.run()

        let rpcIn = Data("{\"jsonrpc\":\"2.0\",\"id\":77,\"method\":\"ping\"}\n".utf8)
        try? inPipe.fileHandleForWriting.write(contentsOf: rpcIn)
        try? inPipe.fileHandleForWriting.close()
        let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()
        _ = acceptDone.wait(timeout: .now() + 5.0)

        expectEqual(capturedRequestLine, "POST /mcp HTTP/1.1", "KKTOOL_MCP_URL='.../mcp' sends POST /mcp (never /mcp/mcp!)")
        let bridgeStdout = String(data: outData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        expect(bridgeStdout.contains("\"id\":77") && bridgeStdout.contains("\"ok\":true"), "kktool-mcp returned valid JSON-RPC response over KKTOOL_MCP_URL, got: \(bridgeStdout)")
    }

    // 17. Anti-Hunting Thermal Physics (Tests A / B / C) & iFanControl Parity
    static func testAntiHuntingThermalPhysics() {
        let hwMin = 1000
        let hwMax = 4900

        // ---------------------------------------------------------------------
        // Test A (Burst Spike Immunity):
        // Simulate realistic Apple M4 bursty workload:
        //   50°C steady (12s) -> sudden 78°C spike (6s) -> back to 51°C (9s)
        //   -> 74°C spike (3s) -> 50°C steady (15s)
        // Assert target RPM changes by <= 150 RPM (in fact 0 RPM!) across
        // SmartSilent, Balanced Curve, and Steep Linear Curve across dt = 1s, 2s, 3s.
        // ---------------------------------------------------------------------
        func runBurstSequence(
            controllerTemplate: ThermalCurveController,
            curve: FanCurveConfig,
            dt: Double
        ) -> (minRPM: Int, maxRPM: Int, maxSmoothedTemp: Double, writeCountAfterInit: Int) {
            var ctrl = controllerTemplate
            let phases: [(durationSec: Double, tempC: Double)] = [
                (12.0, 50.0),
                (6.0, 78.0),
                (9.0, 51.0),
                (3.0, 74.0),
                (15.0, 50.0)
            ]
            var observedRPMs: [Int] = []
            var maxSmoothed = 0.0
            var writesAfterInit = 0
            var isFirst = true

            for phase in phases {
                let steps = max(1, Int(round(phase.durationSec / dt)))
                for _ in 0..<steps {
                    let res = ctrl.step(
                        rawTempC: phase.tempC,
                        cpuPeakTempC: phase.tempC + 6.0,
                        dt: dt,
                        config: curve,
                        hardwareMinRPM: hwMin,
                        hardwareMaxRPM: hwMax
                    )
                    observedRPMs.append(res.targetRPM)
                    maxSmoothed = max(maxSmoothed, res.smoothedTempC)
                    if isFirst {
                        isFirst = false
                    } else if res.shouldWrite {
                        writesAfterInit += 1
                    }
                }
            }
            return (
                observedRPMs.min() ?? hwMin,
                observedRPMs.max() ?? hwMin,
                maxSmoothed,
                writesAfterInit
            )
        }

        for dt in [1.0, 2.0, 3.0] {
            let smartRes = runBurstSequence(
                controllerTemplate: .smartSilent,
                curve: .smartSilentPreset,
                dt: dt
            )
            let smartSpan = smartRes.maxRPM - smartRes.minRPM
            expect(
                smartSpan <= 150 && smartSpan == 0,
                "Test A (SmartSilent dt=\(dt)s): M4 78°C/6s + 74°C/3s burst spikes cause 0 RPM hunting (min=\(smartRes.minRPM), max=\(smartRes.maxRPM), maxSmooth=\(String(format: "%.1f", smartRes.maxSmoothedTemp))°C)"
            )
            expectEqual(smartRes.minRPM, 1100, "Test A (SmartSilent dt=\(dt)s): baseline holds whisper-silent 1100 RPM")
            expectEqual(smartRes.writeCountAfterInit, 0, "Test A (SmartSilent dt=\(dt)s): zero unnecessary SMC writes during transient spikes")
            expect(smartRes.maxSmoothedTemp < 58.0, "Test A (SmartSilent dt=\(dt)s): smoothed control temp suppresses 78°C spike (<58°C, got \(smartRes.maxSmoothedTemp))")
        }

        let balancedBurst = runBurstSequence(
            controllerTemplate: .standard,
            curve: .balancedPreset,
            dt: 3.0
        )
        expect(
            (balancedBurst.maxRPM - balancedBurst.minRPM) <= 150,
            "Test A (Balanced Curve dt=3s): burst spikes <= 150 RPM delta (actual delta=\(balancedBurst.maxRPM - balancedBurst.minRPM), min=\(balancedBurst.minRPM), max=\(balancedBurst.maxRPM))"
        )

        let steepLinearCurve = FanCurveConfig(
            sensor: .cpuAvg,
            startTempC: 50,
            maxTempC: 85,
            minRPM: 1200,
            maxRPM: 4900,
            hysteresisC: 2.0,
            smoothCurve: false
        )
        let steepBurst = runBurstSequence(
            controllerTemplate: .standard,
            curve: steepLinearCurve,
            dt: 3.0
        )
        expect(
            (steepBurst.maxRPM - steepBurst.minRPM) <= 150,
            "Test A (Steep 50-85°C Linear Curve dt=3s): burst spikes <= 150 RPM delta instead of surging to 4160 RPM (actual delta=\(steepBurst.maxRPM - steepBurst.minRPM))"
        )

        // ---------------------------------------------------------------------
        // Test B (Sustained Load Smooth Glide & Gentle Cooldown):
        // Simulate sustained heavy compile:
        //   50°C steady -> 82°C held for 60s -> drops back to 50°C for 60s (+ 30s tail)
        // Assert step-by-step monotonic ramp-up respecting maxRampUpRPMPerSec,
        // zero overshoot oscillation, cooldown dwell hold, and gentle monotonic cooldown!
        // ---------------------------------------------------------------------
        func verifySustainedLoadAndCooldown(
            label: String,
            controllerTemplate: ThermalCurveController,
            curve: FanCurveConfig,
            expectedMinPeakRPM: Int
        ) {
            var ctrl = controllerTemplate
            let dt = 3.0
            let maxUpStep = max(ctrl.deadbandRPM, Int(round(ctrl.maxRampUpRPMPerSec * dt)))
            let maxDownStep = max(ctrl.deadbandRPM, Int(round(ctrl.maxCoolDownRPMPerSec * dt)))

            // Seed steady 50°C baseline (3 ticks = 9s)
            var baselineRPM = 0
            for _ in 0..<3 {
                baselineRPM = ctrl.step(rawTempC: 50.0, dt: dt, config: curve, hardwareMinRPM: hwMin, hardwareMaxRPM: hwMax).targetRPM
            }

            // Phase 1: 82°C sustained heavy compile for 60s (20 ticks of 3s)
            var rampRPMs: [Int] = [baselineRPM]
            var rampStepIncreases = 0
            var violatedRampMonotonicity = false
            var violatedRampSlewCap = false

            for _ in 0..<20 {
                let res = ctrl.step(rawTempC: 82.0, dt: dt, config: curve, hardwareMinRPM: hwMin, hardwareMaxRPM: hwMax)
                let prev = rampRPMs.last!
                let stepDelta = res.targetRPM - prev
                if stepDelta < 0 {
                    violatedRampMonotonicity = true
                }
                if stepDelta > maxUpStep {
                    violatedRampSlewCap = true
                }
                if stepDelta > 0 {
                    rampStepIncreases += 1
                }
                rampRPMs.append(res.targetRPM)
            }

            let peakRPM = rampRPMs.last!
            expect(!violatedRampMonotonicity, "Test B (\(label)): monotonic non-decreasing RPM during 60s 82°C sustained load (\(rampRPMs))")
            expect(!violatedRampSlewCap, "Test B (\(label)): every 3s ramp step <= \(maxUpStep) RPM slew limit (\(rampRPMs))")
            expect(rampStepIncreases >= 3, "Test B (\(label)): ramps smoothly across multiple steps (steps=\(rampStepIncreases), \(baselineRPM)->\(peakRPM) RPM)")
            expect(peakRPM >= expectedMinPeakRPM, "Test B (\(label)): reaches effective cooling >= \(expectedMinPeakRPM) RPM at 60s (actual=\(peakRPM) RPM)")

            // Phase 2: Load finishes -> raw temp drops back to 50°C for 60s (20 ticks of 3s)
            var coolRPMs: [Int] = [peakRPM]
            var coolStepDecreases = 0
            var violatedCoolMonotonicity = false
            var violatedCoolSlewCap = false

            for _ in 0..<20 {
                let res = ctrl.step(rawTempC: 50.0, dt: dt, config: curve, hardwareMinRPM: hwMin, hardwareMaxRPM: hwMax)
                let prev = coolRPMs.last!
                let drop = prev - res.targetRPM
                if drop < 0 {
                    violatedCoolMonotonicity = true
                }
                if drop > maxDownStep {
                    violatedCoolSlewCap = true
                }
                if drop > 0 {
                    coolStepDecreases += 1
                }
                coolRPMs.append(res.targetRPM)
            }

            let end60sCoolRPM = coolRPMs.last!
            expectEqual(coolRPMs[1], peakRPM, "Test B (\(label)): cooldown dwell/hysteresis prevents immediate cliff drop on first 50°C tick")
            expect(!violatedCoolMonotonicity, "Test B (\(label)): monotonic non-increasing RPM during 60s cooldown (zero hunting: \(coolRPMs))")
            expect(!violatedCoolSlewCap, "Test B (\(label)): every 3s cooldown step <= \(maxDownStep) RPM gentle decay limit (\(coolRPMs))")
            expect(coolStepDecreases >= 3 && end60sCoolRPM < peakRPM - 600, "Test B (\(label)): glides down smoothly over 60s (\(peakRPM)->\(end60sCoolRPM) RPM across \(coolStepDecreases) steps)")
        }

        verifySustainedLoadAndCooldown(
            label: "SmartSilent 省心托管",
            controllerTemplate: .smartSilent,
            curve: .smartSilentPreset,
            expectedMinPeakRPM: 2100
        )
        verifySustainedLoadAndCooldown(
            label: "Balanced 温控曲线",
            controllerTemplate: .standard,
            curve: .balancedPreset,
            expectedMinPeakRPM: 3000
        )

        // ---------------------------------------------------------------------
        // Test C (Emergency Thermal Safety >= 95°C):
        // 1) 1-tick (3s) M4 single-core 96.8°C boost does NOT false-blast fan.
        // 2) Sustained >= 95°C (>= 6s) immediately engages safetyOverrideActive
        //    and commands hardwareMaxRPM (4900 RPM)!
        // 3) Holds 4900 RPM inside 8°C release margin (89°C) and releases cleanly <= 87°C.
        // ---------------------------------------------------------------------
        var safetyCtrl = ThermalCurveController.smartSilent
        let s0 = safetyCtrl.step(rawTempC: 52.0, cpuPeakTempC: 58.0, dt: 3.0, config: .smartSilentPreset, hardwareMinRPM: hwMin, hardwareMaxRPM: hwMax)
        expect(!s0.safetyOverrideActive && s0.targetRPM == 1100, "Test C: normal 52°C starts at 1100 RPM")

        // Single 3s transient M4 boost to 96.8°C while composite is 55°C -> no false alarm
        let s1 = safetyCtrl.step(rawTempC: 55.0, cpuPeakTempC: 96.8, dt: 3.0, config: .smartSilentPreset, hardwareMinRPM: hwMin, hardwareMaxRPM: hwMax)
        expect(!s1.safetyOverrideActive && s1.targetRPM == 1100, "Test C: 1-tick 96.8°C transient core boost does not false-trigger emergency blast")

        // Cool tick decays overheat counter back to 0
        _ = safetyCtrl.step(rawTempC: 52.0, cpuPeakTempC: 60.0, dt: 3.0, config: .smartSilentPreset, hardwareMinRPM: hwMin, hardwareMaxRPM: hwMax)

        // Sustained >= 95°C overheating (2 ticks x 3s = 6.0s >= safetySustainedSeconds) -> immediate max cooling!
        _ = safetyCtrl.step(rawTempC: 95.5, cpuPeakTempC: 97.2, dt: 3.0, config: .smartSilentPreset, hardwareMinRPM: hwMin, hardwareMaxRPM: hwMax)
        let sEmergency = safetyCtrl.step(rawTempC: 96.4, cpuPeakTempC: 98.5, dt: 3.0, config: .smartSilentPreset, hardwareMinRPM: hwMin, hardwareMaxRPM: hwMax)
        expect(sEmergency.safetyOverrideActive, "Test C: sustained >= 95°C overheating activates safetyOverrideActive")
        expectEqual(sEmergency.reason, "safety_override", "Test C: step reason is 'safety_override'")
        expectEqual(sEmergency.targetRPM, hwMax, "Test C: emergency safety immediately ramps fan to hardwareMaxRPM (4900 RPM)")
        expect(sEmergency.shouldWrite, "Test C: emergency override flags immediate hardware SMC write")

        // Inside 8°C release margin (89°C > 87°C) -> stays locked at 4900 RPM
        let sHold = safetyCtrl.step(rawTempC: 89.0, cpuPeakTempC: 89.0, dt: 3.0, config: .smartSilentPreset, hardwareMinRPM: hwMin, hardwareMaxRPM: hwMax)
        expect(sHold.safetyOverrideActive && sHold.targetRPM == hwMax, "Test C: 89°C stays in emergency cooling inside 8°C release margin")

        // Cool below 87°C until both raw & smoothed temp <= 87°C -> releases safety override cleanly
        var released = false
        for _ in 0..<10 {
            let step = safetyCtrl.step(rawTempC: 60.0, cpuPeakTempC: 62.0, dt: 3.0, config: .smartSilentPreset, hardwareMinRPM: hwMin, hardwareMaxRPM: hwMax)
            if !step.safetyOverrideActive {
                released = true
                break
            }
        }
        expect(released, "Test C: safetyOverrideActive releases cleanly once chip cools below 87°C")

        // ---------------------------------------------------------------------
        // Test D (PCHIP Smooth Curve Monotonicity, Composite Sensor, iFanControl Parity & Live Edit Retarget):
        // ---------------------------------------------------------------------
        // D1: PCHIP flat plateau (25..64°C == exact 1100 RPM, zero spline dip/overshoot!) & monotonicity (64..94°C)
        let smartCurve = FanCurveConfig.smartSilentPreset
        var prevPCHIP = 1100
        var plateauExact = true
        var curveMonotonic = true
        for temp in 20...100 {
            let rpm = smartCurve.evaluateTargetRPM(temperatureC: Double(temp), hardwareMinRPM: hwMin, hardwareMaxRPM: hwMax)
            if temp <= 64 && rpm != 1100 {
                plateauExact = false
            }
            if rpm < prevPCHIP {
                curveMonotonic = false
            }
            prevPCHIP = rpm
        }
        expect(plateauExact, "Test D1: PCHIP smoothCurve keeps dead-flat 1100 RPM across 20–64°C with zero Catmull-Rom dip/overshoot")
        expect(curveMonotonic, "Test D1: PCHIP smoothCurve is 100% monotonically non-decreasing from 20°C to 100°C")

        // D2: Composite package sensor trims single-core M4 spike outlier
        let comp = AppleSMCClient.computeCompositePackageTemp(
            cpuCoreTemps: [46.0, 47.0, 47.5, 48.0, 48.5, 86.0], // 1 P-core spiked to 86°C while 5 cores are ~47.4°C
            cpuAvg: 53.8,
            gpuTemp: 45.0,
            socTemp: 41.0
        )
        expect(comp != nil && comp! >= 46.5 && comp! <= 50.5, "Test D2: computeCompositePackageTemp drops single-core 86°C outlier (got \(String(format: "%.2f", comp ?? -1))°C)")

        // D3: PureMilkchun/iFanControl 5-point default curve parity
        let ifan4900 = FanCurveConfig.iFanDefaultPreset(maxRPM: 4900)
        expectEqual(ifan4900.customPoints.count, 5, "Test D3: iFanDefaultPreset has 5 control points")
        expectEqual(ifan4900.evaluateTargetRPM(temperatureC: 62.6, hardwareMinRPM: hwMin, hardwareMaxRPM: hwMax), 1390, "Test D3: iFanDefaultPreset 62.6°C -> ~1390 RPM (rounded 10s from 1388)")
        expectEqual(ifan4900.evaluateTargetRPM(temperatureC: 100.0, hardwareMinRPM: hwMin, hardwareMaxRPM: hwMax), 3500, "Test D3: iFanDefaultPreset 100°C -> 3500 RPM (rounded 10s from 3504)")

        // D4: retargetForUserEdit preserves smoothedTempC across live curve drag commit
        var editCtrl = ThermalCurveController.standard
        _ = editCtrl.step(rawTempC: 50.0, dt: 3.0, config: .smartSilentPreset, hardwareMinRPM: hwMin, hardwareMaxRPM: hwMax)
        _ = editCtrl.step(rawTempC: 72.0, dt: 3.0, config: .smartSilentPreset, hardwareMinRPM: hwMin, hardwareMaxRPM: hwMax)
        _ = editCtrl.step(rawTempC: 72.0, dt: 3.0, config: .smartSilentPreset, hardwareMinRPM: hwMin, hardwareMaxRPM: hwMax)
        let smoothBeforeEdit = editCtrl.smoothedTempC!
        let retargeted = editCtrl.retargetForUserEdit(
            config: .coolingPreset,
            fallbackTempC: 72.0,
            hardwareMinRPM: hwMin,
            hardwareMaxRPM: hwMax
        )
        expectEqual(editCtrl.smoothedTempC, smoothBeforeEdit, "Test D4: retargetForUserEdit preserves smoothedTempC history without wiping filter state")
        expectEqual(retargeted.reason, "user_retarget", "Test D4: retargetForUserEdit returns 'user_retarget' reason")
        expect(retargeted.shouldWrite && retargeted.targetRPM > 1500, "Test D4: retargetForUserEdit updates targetRPM immediately for new coolingPreset")

        // D5: Smart schedule rule & FanCurvePresetSlot Codable round-trip
        let smartRule = FanScheduleRule(name: "全天省心", enabled: true, startHour: 9, startMinute: 0, endHour: 23, endMinute: 0, mode: "smartSilent")
        expectEqual(smartRule.mode, "smart", "Test D5: smartSilent schedule rule normalizes to 'smart'")
        expect(smartRule.modeDisplaySummary.contains("省心托管"), "Test D5: smart schedule rule summary displays 省心托管")

        let slots = FanCurvePresetSlot.defaultSlots()
        expectEqual(slots.count, 3, "Test D5: defaultSlots provides 3 renamable curve slots (Preset A/B/C parity)")
        if let slotData = try? JSONEncoder().encode(slots),
           let decodedSlots = try? JSONDecoder().decode([FanCurvePresetSlot].self, from: slotData) {
            expectEqual(decodedSlots, slots, "Test D5: FanCurvePresetSlot array round-trips via Codable")
        } else {
            expect(false, "Test D5: FanCurvePresetSlot Codable round-trip failed")
        }
    }

    // 18. Finder new-file defaults to revealInFinder == false (never calls activateFileViewerSelecting) & skips kktool:// URL when host is running
    static func testFinderNewFileNoAutoOpenFinderRegression(tempRoot: URL) {
        let workDir = tempRoot.appendingPathComponent("NoAutoOpenDir", isDirectory: true)
        try? FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)

        // A) parseRevealFlag strict opt-in semantics
        expect(!FinderActionsModule.parseRevealFlag(nil), "parseRevealFlag(nil) defaults to false")
        expect(!FinderActionsModule.parseRevealFlag(false), "parseRevealFlag(false) is false")
        expect(!FinderActionsModule.parseRevealFlag("false"), "parseRevealFlag(\"false\") is false")
        expect(!FinderActionsModule.parseRevealFlag("0"), "parseRevealFlag(\"0\") is false")
        expect(!FinderActionsModule.parseRevealFlag(1 as NSNumber), "parseRevealFlag(integer 1) is false (only JSON Bool true reveals)")
        expect(FinderActionsModule.parseRevealFlag(true), "parseRevealFlag(true) is true")
        expect(FinderActionsModule.parseRevealFlag("true"), "parseRevealFlag(\"true\") is true")
        expect(FinderActionsModule.parseRevealFlag("1"), "parseRevealFlag(\"1\") is true")

        MainActor.assumeIsolated {
            runFinderNewFileMainActorChecks(workDir: workDir)
        }

        // G) FinderSync IPC guard: when kkTool IS running, ONLY DistributedNotificationCenter is posted (0 kktool:// URL opens!)
        let ext = FinderSync()
        ext.targetedURLOverride = workDir
        let menu = ext.menu(for: .contextualMenuForContainer)
        let firstNewFileItem = menu.items
            .first(where: { $0.title.contains("新建文件") })?
            .submenu?
            .items
            .first(where: { !$0.isSeparatorItem && $0.action == #selector(FinderSync.handleNewFile(_:)) })
        expect(firstNewFileItem != nil, "Located first 新建文件 menu item for IPC channel guard test")

        if let item = firstNewFileItem {
            var distPosts: [String] = []
            var openedURLs: [URL] = []
            ext.distributedPostOverride = { distPosts.append($0) }
            ext.urlOpenOverride = { openedURLs.append($0) }

            // Case 1: Host kkTool IS running -> DistributedNotificationCenter ONLY, 0 URL opens
            ext.isHostRunningOverride = { true }
            ext.handleNewFile(item)
            expectEqual(distPosts.count, 1, "Host running: FinderSync posts DistributedNotificationCenter payload")
            expectEqual(openedURLs.count, 0, "Host running: FinderSync must NOT call NSWorkspace.shared.open(kktool://...)")
            if let jsonData = distPosts.first?.data(using: .utf8),
               let obj = try? JSONSerialization.jsonObject(with: jsonData) as? [String: Any] {
                expect(obj["reveal"] == nil, "FinderSync right-click payload omits reveal flag (defaults to false)")
            }

            // Case 2: Host kkTool is NOT running -> DistributedNotificationCenter + kktool:// launch fallback
            ext.isHostRunningOverride = { false }
            ext.handleNewFile(item)
            expectEqual(distPosts.count, 2, "Host not running: FinderSync still posts DistributedNotificationCenter")
            expectEqual(openedURLs.count, 1, "Host not running: FinderSync opens kktool:// fallback URL to cold-launch host")
        }
    }

    @MainActor
    private static func runFinderNewFileMainActorChecks(workDir: URL) {
        final class MCPBox: @unchecked Sendable {
            var done: Bool = false
            var out: [String: Any]?
        }

        let mod = FinderActionsModule()
        var interceptedReveals: [[URL]] = []
        mod.fileViewerRevealOverride = { urls in
            interceptedReveals.append(urls)
        }

        // B) Direct createNewFile (default parameter omitted) for file & folder -> 0 reveals
        let directDocx = try? mod.createNewFile(in: workDir.path, template: "Document.docx")
        expect(directDocx != nil && FileManager.default.fileExists(atPath: directDocx!.path), "createNewFile default creates Document.docx in place")
        let directFolder = try? mod.createNewFile(in: workDir.path, template: "folder")
        expect(directFolder != nil && FileManager.default.fileExists(atPath: directFolder!.path), "createNewFile default creates folder in place")
        expectEqual(mod.activateFileViewerCallCount, 0, "createNewFile default parameter must NOT call activateFileViewerSelecting")

        // C) Right-click IPC handleFinderCommand (DistributedNotificationCenter payload without reveal) -> 0 reveals
        let ipcHandled = mod.handleFinderCommand(params: [
            "action": "newfile",
            "template": "Note.md",
            "dir": workDir.path,
            "id": UUID().uuidString
        ])
        expect(ipcHandled, "handleFinderCommand(newfile) succeeds")
        expect(FileManager.default.fileExists(atPath: workDir.appendingPathComponent("Untitled.md").path), "IPC newfile creates Untitled.md in place")
        expectEqual(mod.activateFileViewerCallCount, 0, "Right-click IPC newfile must NOT call activateFileViewerSelecting")

        // D) kktool://finder?action=newfile URL fallback without reveal -> 0 reveals
        var comps = URLComponents(string: "kktool://finder")!
        comps.queryItems = [
            URLQueryItem(name: "action", value: "newfile"),
            URLQueryItem(name: "template", value: "Spreadsheet.xlsx"),
            URLQueryItem(name: "dir", value: workDir.path),
            URLQueryItem(name: "id", value: UUID().uuidString)
        ]
        let urlHandled = mod.handleURL(comps.url!)
        expect(urlHandled, "handleURL(kktool://finder?action=newfile) succeeds")
        expect(FileManager.default.fileExists(atPath: workDir.appendingPathComponent("Untitled.xlsx").path), "URL newfile creates Untitled.xlsx in place")
        expectEqual(mod.activateFileViewerCallCount, 0, "kktool://finder?action=newfile default must NOT call activateFileViewerSelecting")

        // E) MCP finder_new_file tool default (no reveal arg) -> 0 reveals
        let box = MCPBox()
        let targetPath = workDir.path
        Task { @MainActor in
            if let mcpTool = mod.mcpTools.first(where: { $0.name == "finder_new_file" }) {
                let raw = try? await mcpTool.handler([
                    "directory": targetPath,
                    "filename": "MCPCheck.txt"
                ])
                box.out = raw as? [String: Any]
            }
            box.done = true
        }
        let deadline = Date().addingTimeInterval(2.0)
        while !box.done && Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
        expect(box.done && (box.out?["created"] as? Bool == true), "MCP finder_new_file succeeded")
        expectEqual(box.out?["revealed"] as? Bool, false, "MCP finder_new_file defaults revealed == false")
        expect(FileManager.default.fileExists(atPath: workDir.appendingPathComponent("MCPCheck.txt").path), "MCP finder_new_file created MCPCheck.txt in place")
        expectEqual(mod.activateFileViewerCallCount, 0, "MCP finder_new_file default must NOT call activateFileViewerSelecting")
        expectEqual(interceptedReveals.count, 0, "Zero Finder reveal calls across direct, IPC, URL, and MCP defaults")

        // F) Explicit opt-in reveal=true DOES invoke reveal seam
        comps.queryItems = [
            URLQueryItem(name: "action", value: "newfile"),
            URLQueryItem(name: "template", value: "Text.txt"),
            URLQueryItem(name: "dir", value: workDir.path),
            URLQueryItem(name: "reveal", value: "true"),
            URLQueryItem(name: "id", value: UUID().uuidString)
        ]
        _ = mod.handleURL(comps.url!)
        expectEqual(mod.activateFileViewerCallCount, 1, "Explicit reveal=true invokes reveal seam once")
        expectEqual(interceptedReveals.count, 1, "Explicit reveal=true captured by fileViewerRevealOverride")
    }

    // 19. Wave 5 Open-Source Integration Suite
    static func testWave5OSSIntegrations(tempRoot: URL) {
        // A) Maccy: [NSURL] file paste, modifier-clean ⌘V flags, concealed/unpersistable ignore filters
        expect(ClipboardModule.pasteCommandEventFlags.contains(.maskCommand), "Maccy pasteCommandEventFlags contains .maskCommand")
        expect(!ClipboardModule.pasteCommandEventFlags.contains(.maskShift), "Maccy pasteCommandEventFlags clears residual .maskShift")
        expect(!ClipboardModule.pasteCommandEventFlags.contains(.maskAlternate), "Maccy pasteCommandEventFlags clears residual .maskAlternate")
        expect(!ClipboardModule.pasteCommandEventFlags.contains(.maskControl), "Maccy pasteCommandEventFlags clears residual .maskControl")
        expect(ClipboardModule.shouldIgnore(pasteboardTypeRawValues: ["com.agilebits.onepassword"], frontmostBundleID: "com.apple.TextEdit", excludedBundles: []), "Maccy ignores 1Password pasteboard type")
        expect(ClipboardModule.shouldIgnore(pasteboardTypeRawValues: ["net.antelle.keeweb"], frontmostBundleID: "com.apple.TextEdit", excludedBundles: []), "Maccy ignores KeeWeb pasteboard type")
        expect(ClipboardModule.shouldIgnore(pasteboardTypeRawValues: ["com.kang.kktool.fromClipboard"], frontmostBundleID: "com.apple.TextEdit", excludedBundles: []), "Maccy ignores self-origin marker")
        expect(!ClipboardModule.isPersistablePasteboardType("com.apple.webarchive"), "Maccy marks webarchive unpersistable")
        expect(!ClipboardModule.isPersistablePasteboardType("dyn.ah62d4rv4ge80g55sq2"), "Maccy marks dynamic UTI unpersistable")

        let sampleFile = tempRoot.appendingPathComponent("maccy_attach.txt")
        try? "Maccy NSURL attachment test".write(to: sampleFile, atomically: true, encoding: .utf8)
        let dbPath = tempRoot.appendingPathComponent("maccy_clip.db").path
        if let clipDB = try? Database(path: dbPath) {
            MainActor.assumeIsolated {
                let pb = NSPasteboard.general
                let savedText = pb.string(forType: .string)
                defer {
                    pb.clearContents()
                    if let savedText { pb.setString(savedText, forType: .string) }
                }
                let clipMod = ClipboardModule(database: clipDB)
                let fileItem = ClipboardItem(
                    id: 1,
                    contentType: .file,
                    textContent: sampleFile.path,
                    imagePath: nil,
                    filePaths: [sampleFile.path],
                    sourceApp: "Finder",
                    createdAt: Date(),
                    isPinned: false,
                    snippetTitle: nil,
                    hash: "maccy-file-hash"
                )
                let okObj = clipMod.copyItemToPasteboard(fileItem, plainTextOnly: false)
                expect(okObj, "Maccy copyItemToPasteboard(.file) succeeds")
                let readURLs = (pb.readObjects(forClasses: [NSURL.self], options: nil) as? [URL]) ?? []
                expectEqual(readURLs.first?.standardizedFileURL.path, sampleFile.standardizedFileURL.path, "Maccy writes real [NSURL] object to NSPasteboard for file items")

                let okPlain = clipMod.copyItemToPasteboard(fileItem, plainTextOnly: true)
                expect(okPlain, "Maccy copyItemToPasteboard(.file, plainTextOnly: true) succeeds")
                let plainURLs = (pb.readObjects(forClasses: [NSURL.self], options: nil) as? [URL]) ?? []
                expect(plainURLs.isEmpty && pb.string(forType: .string) == sampleFile.path, "Maccy plainTextOnly: true writes POSIX path string instead of NSURL")
            }
        } else {
            expect(false, "Failed to initialize ClipboardModule test DB")
        }

        // B) TRex: Vision QR detection (CoreImage synthetic QR) + 144-DPI Retina rep
        if let qrFilter = CIFilter(name: "CIQRCodeGenerator") {
            qrFilter.setValue("https://kktool.local/trex-qr-ok".data(using: .utf8), forKey: "inputMessage")
            qrFilter.setValue("M", forKey: "inputCorrectionLevel")
            if let outImg = qrFilter.outputImage?.transformed(by: CGAffineTransform(scaleX: 8, y: 8)) {
                let ctx = CIContext()
                if let cgQR = ctx.createCGImage(outImg, from: outImg.extent) {
                    final class QRBox: @unchecked Sendable {
                        var done = false
                        var codes: [String] = []
                    }
                    let box = QRBox()
                    Task {
                        box.codes = (try? await CaptureModule.detectBarcodes(in: cgQR)) ?? []
                        box.done = true
                    }
                    let deadline = Date().addingTimeInterval(5.0)
                    while !box.done && Date() < deadline {
                        RunLoop.main.run(until: Date().addingTimeInterval(0.01))
                    }
                    expect(box.done && box.codes.contains("https://kktool.local/trex-qr-ok"), "TRex detectBarcodes decodes synthetic QR code cleanly (got \(box.codes))")
                } else {
                    expect(false, "Failed to render synthetic QR CGImage")
                }
            }
        }

        // C) Rectangle: almostMaximize (90%), restore history reconciliation, Chromium/Electron detection, screen clamping
        let screenFull = CGRect(x: 0, y: 0, width: 2560, height: 1440)
        let screenVisible = CGRect(x: 0, y: 25, width: 2560, height: 1415)
        let almostRect = WindowSnapModule.targetRect(
            for: .almostMaximize,
            currentWindowRect: CGRect(x: 100, y: 100, width: 800, height: 600),
            screens: [(frame: screenFull, visibleFrame: screenVisible)]
        )
        expect(almostRect != nil && abs(almostRect!.width - 2560 * 0.9) <= 2.0 && abs(almostRect!.height - 1415 * 0.9) <= 2.0, "Rectangle almostMaximize computes 90% width & height")
        expect(almostRect != nil && abs(almostRect!.midX - screenVisible.midX) <= 2.0 && abs(almostRect!.midY - screenVisible.midY) <= 2.0, "Rectangle almostMaximize centers window in visibleFrame")

        var restoreMap: [CGWindowID: CGRect] = [:]
        var lastSnappedMap: [CGWindowID: CGRect] = [:]
        let origFrame = CGRect(x: 200, y: 200, width: 900, height: 600)
        let leftHalf = CGRect(x: 0, y: 25, width: 1280, height: 1415)
        let rightHalf = CGRect(x: 1280, y: 25, width: 1280, height: 1415)
        WindowSnapModule.reconcileRestoreHistory(windowID: 42, currentRect: origFrame, restoreRects: &restoreMap, lastSnappedRects: &lastSnappedMap)
        lastSnappedMap[42] = leftHalf
        WindowSnapModule.reconcileRestoreHistory(windowID: 42, currentRect: leftHalf, restoreRects: &restoreMap, lastSnappedRects: &lastSnappedMap)
        expectEqual(restoreMap[42], origFrame, "Rectangle reconcileRestoreHistory preserves original pre-snap rect across chained snaps")
        lastSnappedMap[42] = rightHalf
        let manuallyDragged = CGRect(x: 400, y: 300, width: 800, height: 500)
        WindowSnapModule.reconcileRestoreHistory(windowID: 42, currentRect: manuallyDragged, restoreRects: &restoreMap, lastSnappedRects: &lastSnappedMap)
        expectEqual(restoreMap[42], manuallyDragged, "Rectangle reconcileRestoreHistory updates restore rect after manual user drag")

        expect(WindowSnapEnhancedUIPolicy.isKnownChromiumBrowser(bundleIdentifier: "com.microsoft.edgemac"), "Rectangle detects Microsoft Edge as Chromium browser")
        expect(WindowSnapEnhancedUIPolicy.isKnownElectronApp(bundleIdentifier: "com.microsoft.VSCode"), "Rectangle detects VS Code as Electron app")
        let clamped = WindowSnapModule.constrainFrameToVisibleScreen(CGRect(x: 2200, y: 1200, width: 900, height: 600), visibleFrame: screenVisible)
        expect(clamped.maxX <= screenVisible.maxX + 1.0 && clamped.maxY <= screenVisible.maxY + 1.0, "Rectangle constrainFrameToVisibleScreen keeps window on-screen")

        // D) Stats & Port-Killer: primary physical interface, 64-bit delta, proc_pidpath, category classification
        let primaryIf = NetPortsModule.resolvePrimaryPhysicalInterface()
        expect(primaryIf != nil && !NetPortsModule.isExcludedOrVirtualInterfaceName(primaryIf!), "Stats resolvePrimaryPhysicalInterface returns non-virtual physical interface (\(primaryIf ?? "nil"))")
        expectEqual(NetPortsModule.counterDelta64(previous: 1000, current: 1650), 650, "Stats counterDelta64 computes normal delta")
        expectEqual(NetPortsModule.counterDelta64(previous: 5000, current: 200), 0, "Stats counterDelta64 returns 0 on counter reset without underflow")
        let selfPath = NetPortsModule.executablePath(for: getpid())
        expect(!selfPath.isEmpty && selfPath.hasPrefix("/"), "Port-Killer proc_pidpath resolves current process executable path (\(selfPath))")
        expectEqual(NetPortsModule.classifyProcess(processName: "ControlCenter", port: 5000), .systemOther, "Port-Killer classifies macOS ControlCenter :5000 as systemOther")
        expectEqual(NetPortsModule.classifyProcess(processName: "postgres", port: 5432), .database, "Port-Killer classifies postgres :5432 as database")
        expectEqual(NetPortsModule.classifyProcess(processName: "kkTools", port: 18220), .aiMCP, "Port-Killer classifies kkTools :18220 as aiMCP")
        expectEqual(NetPortsModule.classifyProcess(processName: "node", port: 3000, commandLine: "vite --port 3000"), .webFrontend, "Port-Killer classifies vite :3000 as webFrontend")

        // E) KeyboardShortcuts: UCKeyTranslate & System Symbolic HotKeys
        MainActor.assumeIsolated {
            let keyA = HotkeyManager.translateKeyViaUCKeyLayout(UInt32(kVK_ANSI_A))
            expectEqual(keyA, "A", "KeyboardShortcuts UCKeyTranslate maps kVK_ANSI_A to 'A'")
        }
        let sysHotKeys = HotkeyManager.systemSymbolicHotKeys()
        expect(!sysHotKeys.isEmpty, "KeyboardShortcuts systemSymbolicHotKeys reads macOS CopySymbolicHotKeys (\(sysHotKeys.count) entries)")

        // F) KeepingYouAwake: crash-proof -w <pid> watchdog args & <20% low-battery auto-protection
        let kyaArgs = CaffeinateModule.buildCaffeinateArguments(preventDisplaySleep: true, durationSeconds: 3600, watchedPID: 12345)
        expect(kyaArgs.contains("-di") && kyaArgs.contains("-t") && kyaArgs.contains("3600") && kyaArgs.contains("-w") && kyaArgs.contains("12345"), "KeepingYouAwake buildCaffeinateArguments includes -di -t 3600 -w 12345")
        expect(CaffeinateModule.shouldAutoDeactivateForLowBattery(BatteryPowerSnapshot(hasInternalBattery: true, isOnBatteryPower: true, isCharging: false, capacityPercent: 15), thresholdPercent: 20), "KeepingYouAwake triggers low-battery protection at 15% unplugged")
        expect(!CaffeinateModule.shouldAutoDeactivateForLowBattery(BatteryPowerSnapshot(hasInternalBattery: true, isOnBatteryPower: true, isCharging: false, capacityPercent: 25), thresholdPercent: 20), "KeepingYouAwake does not trigger at 25%")
        expect(!CaffeinateModule.shouldAutoDeactivateForLowBattery(BatteryPowerSnapshot(hasInternalBattery: true, isOnBatteryPower: true, isCharging: true, capacityPercent: 10), thresholdPercent: 20), "KeepingYouAwake does not trigger while charging")
        expect(!CaffeinateModule.shouldAutoDeactivateForLowBattery(BatteryPowerSnapshot(hasInternalBattery: false, isOnBatteryPower: false, isCharging: false, capacityPercent: nil), thresholdPercent: 20), "KeepingYouAwake does not trigger on desktop Mac without battery")

        // G) FinderSync: monitoredDirectoryURLs root coverage & appearance-baked 16x16 non-template icons
        let monitored = FinderSync.monitoredDirectoryURLs().map { $0.path }
        expect(monitored.contains("/"), "FinderSync monitoredDirectoryURLs includes root /")
        expect(!monitored.contains(where: { $0.contains("/Library/Containers/") }), "FinderSync monitoredDirectoryURLs contains zero container paths")
        let ext = FinderSync()
        ext.targetedURLOverride = tempRoot
        let menu = ext.menu(for: .contextualMenuForContainer)
        let newFileRoot = menu.items.first(where: { $0.title.contains("kkTools 新建文件") })
        expect(newFileRoot != nil, "FinderSync exposes unmistakable 'kkTools 新建文件' submenu")
        if let img = newFileRoot?.image {
            expect(!img.isTemplate && abs(img.size.width - 16) <= 0.5 && abs(img.size.height - 16) <= 0.5, "FinderSync menu icon is appearance-baked 16x16 non-template bitmap")
        }
        let manageItem = newFileRoot?.submenu?.items.first(where: { $0.title.contains("管理新建模板") })
        expect(manageItem != nil && manageItem?.action != #selector(FinderSync.handleNewFile(_:)), "FinderSync '管理新建模板…' uses a separate selector from handleNewFile(_:)")
    }

    // 20. Wave 6 — StandLock Regression Tests (idle auto-credit, call deferral, 3 modes, snooze, presets, streak persistence)
    static func testWave6StandLock(tempRoot: URL) {
        let storageDir = tempRoot.appendingPathComponent("standlock_unit", isDirectory: true)
        MainActor.assumeIsolated {
            let mod = StandLockModule(storageDirectory: storageDir)
            mod.start()
            defer { mod.stop() }
            expectEqual(mod.id, KKModuleID.standlock, "StandLockModule id is 'standlock'")
            expect(StandLockExercise.builtIn.count >= 20, "StandLock bundles >= 20 localized exercises (got \(StandLockExercise.builtIn.count))")

            // Preset intervals
            mod.applyPreset(.eyeCare202020)
            expectEqual(mod.config.workIntervalMinutes, 20, "20-20-20 preset sets 20m work")
            expectEqual(mod.config.breakDurationSeconds, 20, "20-20-20 preset sets 20s break")
            expectEqual(mod.secondsUntilNextBreak, 20 * 60, "20-20-20 preset resets secondsUntilNextBreak to 1200s")

            mod.applyPreset(.deepWork60)
            expectEqual(mod.config.workIntervalMinutes, 60, "deepWork60 preset sets 60m work")
            expectEqual(mod.config.breakDurationSeconds, 300, "deepWork60 preset sets 5m break")

            mod.applyPreset(.pomodoro45)
            expectEqual(mod.config.workIntervalMinutes, 45, "pomodoro45 preset sets 45m work")
            expectEqual(mod.config.breakDurationSeconds, 120, "pomodoro45 preset sets 2m break")

            // Snooze sets next break to N * 60s from now
            mod.snooze(minutes: 5)
            expectEqual(mod.secondsUntilNextBreak, 5 * 60, "snooze(5) schedules next break 300s from now")

            // Idle auto-credit reset (minimum 180s unlocked away threshold protects reading/watching pauses)
            let shortIdle = mod.evaluateIdleAutoCreditForTesting(idleSeconds: 125, screenLocked: false)
            expect(!shortIdle, "Short 125s reading pause (< 180s minimum away threshold) does not falsely wipe work progress")
            let longIdle = mod.evaluateIdleAutoCreditForTesting(idleSeconds: 185, screenLocked: false)
            expect(longIdle, "Sustained away idle >= 180s triggers idle auto-credit reset")
            expectEqual(mod.secondsUntilNextBreak, mod.config.workIntervalSeconds, "Idle auto-credit resets countdown to full workIntervalSeconds")

            // Post-break continuation: resting hands-off during a 120s break must NOT freeze the next work cycle!
            let postBreakDelta = mod.simulateNaturalBreakCompletionAndTickForTesting(systemIdleSeconds: 190)
            expectEqual(postBreakDelta, 1, "Next work cycle immediately ticks down after break completion even with high pre-existing system idle")

            // Call deferral state
            mod.setCallDeferralForTesting(active: true, reason: "通话/会议中，结束后自动提醒")
            expect(mod.isDeferredByCall, "Call deferral sets isDeferredByCall == true")
            expectEqual(mod.menuBarCountdownText, "通话中", "Call deferral menuBarCountdownText displays '通话中'")
            mod.setCallDeferralForTesting(active: false, reason: nil)
            expect(!mod.isDeferredByCall, "Clearing call deferral restores isDeferredByCall == false")

            // 3 enforcement modes round-trip
            for mode in [StandLockEnforcementMode.gentle, .confirm, .strict] {
                var cfg = mod.config
                cfg.enforcementMode = mode
                if let encoded = try? JSONEncoder().encode(cfg),
                   let decoded = try? JSONDecoder().decode(StandLockConfig.self, from: encoded) {
                    expectEqual(decoded.enforcementMode, mode, "StandLockConfig round-trips enforcementMode \(mode.rawValue)")
                } else {
                    expect(false, "StandLockConfig Codable failed for \(mode.rawValue)")
                }
            }
            expectEqual(StandLockEnforcementMode.allCases.count, 3, "StandLock exposes exactly 3 enforcement modes")

            // 10s hold-to-skip & stronger long confirmation phrase migration
            expectEqual(StandLockConfig.holdToSkipDurationSeconds, 10.0, "StandLock hold-to-skip duration is 10.0 seconds")
            expect(
                StandLockConfig.defaultConfirmationPhrase.count >= StandLockConfig.minimumConfirmationPhraseLength,
                "Default StandLock confirmation phrase is at least \(StandLockConfig.minimumConfirmationPhraseLength) characters"
            )
            let legacyShortJSON = #"{"confirmationPhrase":"我是认真的"}"#
            if let decodedLegacy = try? JSONDecoder().decode(StandLockConfig.self, from: Data(legacyShortJSON.utf8)) {
                expectEqual(
                    decodedLegacy.confirmationPhrase,
                    StandLockConfig.defaultConfirmationPhrase,
                    "Legacy 5-char confirmation phrase auto-migrates to stronger default sentence"
                )
            } else {
                expect(false, "Decoding legacy StandLockConfig confirmationPhrase failed")
            }
            var shortCfg = StandLockConfig()
            shortCfg.confirmationPhrase = "太短"
            expectEqual(
                shortCfg.effectiveConfirmationPhrase,
                StandLockConfig.defaultConfirmationPhrase,
                "Short custom phrase (<12 chars) falls back to defaultConfirmationPhrase on overlay"
            )

            // Pause / Resume
            mod.setPaused(true)
            expect(mod.isPaused && mod.menuBarCountdownText == "暂停", "Paused state sets menuBarCountdownText to '暂停'")
            mod.setPaused(false)
            expect(!mod.isPaused, "Resuming clears isPaused")
        }

        // Stats streak persistence across consecutive days
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 8 * 3600)!
        let day1 = makeDate(year: 2026, month: 6, day: 10, hour: 10, minute: 0, calendar: cal)
        let day2 = makeDate(year: 2026, month: 6, day: 11, hour: 10, minute: 0, calendar: cal)
        let day4 = makeDate(year: 2026, month: 6, day: 13, hour: 10, minute: 0, calendar: cal)

        var stats = StandLockStats(dayKey: StandLockStats.todayKey(for: day1, calendar: cal))
        stats.recordCompleted(durationSeconds: 120, now: day1, calendar: cal)
        expectEqual(stats.todayCompleted, 1, "Day 1 completion increments todayCompleted")
        expectEqual(stats.currentStreakDays, 1, "Day 1 sets currentStreakDays == 1")
        stats.recordCompleted(durationSeconds: 120, now: day2, calendar: cal)
        expectEqual(stats.currentStreakDays, 2, "Consecutive Day 2 increments currentStreakDays == 2")
        expectEqual(stats.bestStreakDays, 2, "bestStreakDays tracks peak streak == 2")
        stats.recordSkipped(now: day2, calendar: cal)
        expectEqual(stats.todaySkipped, 1, "recordSkipped increments todaySkipped")
        expectEqual(stats.consecutiveCompleted, 0, "recordSkipped resets consecutiveCompleted to 0")
        stats.recordCompleted(durationSeconds: 120, now: day4, calendar: cal)
        expectEqual(stats.currentStreakDays, 1, "Gap day resets currentStreakDays to 1")
        expectEqual(stats.bestStreakDays, 2, "Gap day preserves bestStreakDays == 2")

        // Verify JSON persistence to disk
        let statsURL = storageDir.appendingPathComponent("standlock_stats.json")
        if let data = try? JSONEncoder().encode(stats) {
            try? data.write(to: statsURL)
        }
        MainActor.assumeIsolated {
            let reloaded = StandLockModule(storageDirectory: storageDir)
            expectEqual(reloaded.stats.bestStreakDays, 2, "Reloaded StandLockModule preserves bestStreakDays from standlock_stats.json")
            expectEqual(reloaded.stats.totalCompleted, 3, "Reloaded StandLockModule preserves totalCompleted == 3")
        }

        // Voice input / IME / dictation process filtering vs dedicated meeting apps
        expect(
            StandLockModule.isVoiceInputOrDictationProcess(bundleID: "com.tencent.inputmethod.wetype"),
            "WeType voice input IME is ignored by call detection"
        )
        expect(
            StandLockModule.isVoiceInputOrDictationProcess(bundleID: "local.kkvoice.app"),
            "Voice dictation app (kkvoice) is ignored by call detection"
        )
        expect(
            StandLockModule.isVoiceInputOrDictationProcess(bundleID: "com.apple.CoreSpeech"),
            "macOS CoreSpeech dictation is ignored by call detection"
        )
        expect(
            StandLockModule.isVoiceInputOrDictationProcess(bundleID: "com.example.custom", bundlePath: "/Library/Input Methods/CustomIME.app"),
            "Any app inside /Input Methods/ is ignored by call detection"
        )
        expect(
            !StandLockModule.isVoiceInputOrDictationProcess(bundleID: "com.tencent.meeting"),
            "Tencent Meeting is NOT filtered out as voice input"
        )
        expect(
            StandLockModule.isDedicatedMeetingProcess(bundleID: "com.tencent.meeting"),
            "Tencent Meeting is recognized as dedicated meeting app"
        )
        expect(
            StandLockModule.isDedicatedMeetingProcess(bundleID: "us.zoom.xos"),
            "Zoom is recognized as dedicated meeting app"
        )
        expect(
            StandLockModule.isDedicatedMeetingProcess(bundleID: "com.apple.avconferenced"),
            "FaceTime / avconferenced is recognized as dedicated meeting app"
        )
    }

    // 21. Wave 6 — Wallpaper Regression Tests (pap.er GraphQL, orientation selection, favorites persistence, WebP->JPEG)
    static func testWave6Wallpaper(tempRoot: URL) {
        // A) pap.er GraphQL response parsing (Explore / Newest / Vertical)
        let sampleExploreJSON = """
        {
          "data": {
            "photos": {
              "after": "cursor-next-42",
              "before": null,
              "entries": [
                {
                  "id": "p-explore-1",
                  "type": "photo",
                  "color": "#1E293B",
                  "creator": "Alice Lens",
                  "urls": {
                    "wp": "https://img.paperapp.net/photos/abc123.jpg/full",
                    "thumb": "https://img.paperapp.net/photos/abc123.jpg/thumb"
                  }
                }
              ]
            }
          }
        }
        """
        if let parsed = try? WallpaperModule.parsePaperPhotosResponse(Data(sampleExploreJSON.utf8), isVertical: false) {
            expectEqual(parsed.items.count, 1, "parsePaperPhotosResponse decodes Explore entry")
            expectEqual(parsed.nextCursor, "cursor-next-42", "parsePaperPhotosResponse preserves pagination cursor")
            expectEqual(parsed.items.first?.id, "p-explore-1", "Parsed item id matches")
            expectEqual(parsed.items.first?.creator, "Alice Lens", "Parsed item creator matches")
            expectEqual(parsed.items.first?.isVertical, false, "Explore item marked horizontal")
        } else {
            expect(false, "parsePaperPhotosResponse failed on valid Explore payload")
        }

        if let parsedVert = try? WallpaperModule.parsePaperPhotosResponse(Data(sampleExploreJSON.utf8), isVertical: true) {
            expectEqual(parsedVert.items.first?.isVertical, true, "Vertical list marks items isVertical == true")
        } else {
            expect(false, "parsePaperPhotosResponse failed on Vertical payload")
        }

        // Verify all 3 pap.er list IDs exist
        expectEqual(WallpaperCategory.explore.paperListId, "2244936390884196352", "Explore pap.er listId exact")
        expectEqual(WallpaperCategory.newest.paperListId, "2416408299759992832", "Newest pap.er listId exact")
        expectEqual(WallpaperCategory.vertical.paperListId, "2245081321414066176", "Vertical pap.er listId exact")

        // A2) Pexels Official API v1 & Picsum (curated Unsplash) parsing + pexelsApiKey config persistence
        let samplePexelsJSON = """
        {
          "page": 1,
          "per_page": 30,
          "next_page": "https://api.pexels.com/v1/curated?page=2&per_page=30",
          "photos": [
            {
              "id": 123456,
              "width": 5472,
              "height": 3648,
              "photographer": "Jane Doe",
              "avg_color": "#2A3B4C",
              "alt": "Minimalist alpine ridge",
              "src": {
                "original": "https://images.pexels.com/photos/123456/pexels-photo-123456.jpeg",
                "large2x": "https://images.pexels.com/photos/123456/pexels-photo-123456.jpeg?auto=compress&cs=tinysrgb&dpr=2&h=650&w=940"
              }
            },
            {
              "id": 654321,
              "width": 2400,
              "height": 3600,
              "photographer": "John Portrait",
              "avg_color": "#111827",
              "alt": "",
              "src": {
                "original": "https://images.pexels.com/photos/654321/pexels-photo-654321.jpeg",
                "large": "https://images.pexels.com/photos/654321/pexels-photo-654321.jpeg?w=940"
              }
            }
          ]
        }
        """
        if let pxParsed = try? WallpaperModule.parsePexelsPhotosResponse(Data(samplePexelsJSON.utf8), fallbackVertical: false) {
            expectEqual(pxParsed.items.count, 2, "parsePexelsPhotosResponse decodes 2 entries")
            expectEqual(pxParsed.nextCursor, "2", "parsePexelsPhotosResponse advances cursor to page 2")
            expectEqual(pxParsed.items[0].id, "pexels-123456", "Pexels item id prefixed cleanly")
            expectEqual(pxParsed.items[0].creator, "Jane Doe", "Pexels photographer preserved")
            expectEqual(pxParsed.items[0].isVertical, false, "5472x3648 Pexels photo detected as horizontal")
            expectEqual(pxParsed.items[1].isVertical, true, "2400x3600 Pexels photo detected as vertical")
        } else {
            expect(false, "parsePexelsPhotosResponse failed on valid Pexels payload")
        }

        let samplePicsumJSON = """
        [
          { "id": "10", "author": "Paul Jarvis", "width": 2500, "height": 1667, "download_url": "https://picsum.photos/id/10/2500/1667" },
          { "id": "11", "author": "Small Shot", "width": 1200, "height": 800, "download_url": "https://picsum.photos/id/11/1200/800" },
          { "id": "12", "author": "Tall Lens", "width": 2400, "height": 3600, "download_url": "https://picsum.photos/id/12/2400/3600" }
        ]
        """
        if let picHoriz = try? WallpaperModule.parsePicsumListResponse(Data(samplePicsumJSON.utf8), forceVertical: false, currentPage: 1) {
            expectEqual(picHoriz.items.count, 1, "parsePicsumListResponse keeps high-res horizontal and filters <1800px & portrait")
            expectEqual(picHoriz.items[0].id, "picsum-10", "Picsum horizontal id matches")
            expectEqual(picHoriz.nextCursor, "2", "Picsum horizontal advances page 1 -> 2")
        } else {
            expect(false, "parsePicsumListResponse failed on horizontal payload")
        }
        if let picVert = try? WallpaperModule.parsePicsumListResponse(Data(samplePicsumJSON.utf8), forceVertical: true, currentPage: 1) {
            expectEqual(picVert.items.first?.id, "picsum-v-12", "Picsum vertical prioritizes native portrait photo first")
            expectEqual(picVert.items.first?.isVertical, true, "Picsum vertical marks isVertical == true")
        } else {
            expect(false, "parsePicsumListResponse failed on vertical payload")
        }

        let sampleUnsplashSearchJSON = """
        {
          "total_pages": 5,
          "results": [
            {
              "id": "u-abc123",
              "width": 6000,
              "height": 4000,
              "color": "#0F172A",
              "alt_description": "Foggy mountain peak",
              "urls": {
                "full": "https://images.unsplash.com/photo-1?q=85",
                "regular": "https://images.unsplash.com/photo-1?w=1080"
              },
              "user": { "name": "Ansel Test" }
            }
          ]
        }
        """
        if let uParsed = try? WallpaperModule.parseUnsplashPhotosResponse(Data(sampleUnsplashSearchJSON.utf8), fallbackVertical: false, currentPage: 1) {
            expectEqual(uParsed.items.count, 1, "parseUnsplashPhotosResponse decodes search result")
            expectEqual(uParsed.nextCursor, "2", "parseUnsplashPhotosResponse advances cursor 1 -> 2 when total_pages=5")
            expectEqual(uParsed.items[0].id, "unsplash-u-abc123", "Unsplash item id prefixed cleanly")
            expectEqual(uParsed.items[0].creator, "Ansel Test", "Unsplash photographer preserved")
            expectEqual(uParsed.items[0].isVertical, false, "6000x4000 Unsplash photo detected as horizontal")
        } else {
            expect(false, "parseUnsplashPhotosResponse failed on valid search payload")
        }

        var keyCfg = WallpaperConfig()
        keyCfg.onlineProvider = .unsplash
        keyCfg.unsplashAccessKey = "test-unsplash-key"
        keyCfg.pexelsApiKey = "test-pexels-key"
        if let encoded = try? JSONEncoder().encode(keyCfg),
           let decoded = try? JSONDecoder().decode(WallpaperConfig.self, from: encoded) {
            expectEqual(decoded.onlineProvider, .unsplash, "WallpaperConfig preserves onlineProvider across Codable round-trip")
            expectEqual(decoded.unsplashAccessKey, "test-unsplash-key", "WallpaperConfig preserves unsplashAccessKey across Codable round-trip")
            expectEqual(decoded.pexelsApiKey, "test-pexels-key", "WallpaperConfig preserves pexelsApiKey across Codable round-trip")
        } else {
            expect(false, "WallpaperConfig API key Codable round-trip failed")
        }

        // B) Smart horizontal / vertical multi-monitor partitioning (5K 32C1U + 4K portrait DELL U2419H)
        let screens = [
            WallpaperScreenInfo(index: 0, name: "32C1U", widthPx: 5120, heightPx: 2880, logicalWidth: 2560, logicalHeight: 1440, isVertical: false, isMain: true),
            WallpaperScreenInfo(index: 1, name: "DELL U2419H", widthPx: 2160, heightPx: 3840, logicalWidth: 1080, logicalHeight: 1920, isVertical: true, isMain: false)
        ]
        let part = WallpaperModule.partitionScreensByOrientation(screens)
        expectEqual(part.horizontal.map(\.name), ["32C1U"], "partitionScreensByOrientation picks 5K horizontal 32C1U")
        expectEqual(part.vertical.map(\.name), ["DELL U2419H"], "partitionScreensByOrientation picks 4K portrait DELL U2419H")

        // C) Favorites persistence (WallpaperConfig Codable + live toggleFavorite backup/restore)
        let favItem = WallpaperItem(
            id: "unit-fav-999",
            creator: "Unit Photographer",
            colorHex: "#334155",
            thumbURL: "https://img.paperapp.net/photos/test.jpg/thumb",
            fullURL: "https://img.paperapp.net/photos/test.jpg/full",
            localPath: nil,
            isVertical: false
        )
        var wpCfg = WallpaperConfig()
        wpCfg.favorites.append(favItem)
        wpCfg.autoRotateEnabled = true
        wpCfg.rotateInterval = .every3Hours
        wpCfg.smartOrientationMatch = true
        if let encoded = try? JSONEncoder().encode(wpCfg),
           let decoded = try? JSONDecoder().decode(WallpaperConfig.self, from: encoded) {
            expectEqual(decoded.favorites, [favItem], "WallpaperConfig persists favorites via JSON")
            expectEqual(decoded.rotateInterval, .every3Hours, "WallpaperConfig persists rotateInterval")
            expect(decoded.smartOrientationMatch, "WallpaperConfig persists smartOrientationMatch")
        } else {
            expect(false, "WallpaperConfig Codable round-trip failed")
        }

        let liveCfgURL = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".kktool", isDirectory: true)
            .appendingPathComponent("wallpaper_config.json")
        let cfgBackup = try? Data(contentsOf: liveCfgURL)
        defer {
            if let cfgBackup {
                try? cfgBackup.write(to: liveCfgURL, options: .atomic)
            } else {
                try? FileManager.default.removeItem(at: liveCfgURL)
            }
        }
        MainActor.assumeIsolated {
            let wpMod = WallpaperModule()
            let wasFav = wpMod.isFavorite(favItem)
            wpMod.toggleFavorite(favItem)
            expectEqual(wpMod.isFavorite(favItem), !wasFav, "toggleFavorite flips favorite state")
            let reloaded = WallpaperModule()
            expectEqual(reloaded.isFavorite(favItem), !wasFav, "Reloaded WallpaperModule preserves favorite on disk")
        }

        // D) WebP -> JPEG conversion (valid minimal 1x1 lossless WebP payload)
        // Standard 1x1 VP8L WebP (26 bytes): RIFF + size + WEBPVP8L + chunk_size + bitstream
        let minimalWebPBase64 = "UklGRh4AAABXRUJQVlA4TBEAAAAvAAAAAAfQ//73v/+BiOh/AAA="
        if let webpData = Data(base64Encoded: minimalWebPBase64),
           let jpegData = try? WallpaperModule.convertImageDataToJPEG(webpData, quality: 0.92) {
            let header = [UInt8](jpegData.prefix(3))
            expectEqual(header, [0xFF, 0xD8, 0xFF], "convertImageDataToJPEG decodes WebP and outputs valid JPEG header (FF D8 FF)")
            expect(jpegData.count > 100, "Converted JPEG from WebP is non-empty (\(jpegData.count) bytes)")
        } else {
            expect(false, "convertImageDataToJPEG failed on valid WebP input")
        }
    }

    // 22. Wave 6 — WakeOnLAN Regression Tests (bind/IP_BOUND_IF targets, ports 9&7, hostIP expansion, TCP ECONNREFUSED, ARP parser)
    static func testWave6WakeOnLAN() {
        // Paired WoL ports
        expectEqual(WakeOnLANModule.portsForWake(primaryPort: 9), [9, 7], "Primary port 9 pairs with secondary port 7")
        expectEqual(WakeOnLANModule.portsForWake(primaryPort: 7), [7, 9], "Primary port 7 pairs with secondary port 9")
        expectEqual(WakeOnLANModule.portsForWake(primaryPort: 40000), [40000], "Custom non-standard port stays [40000]")

        // Mock physical LAN interface en0 (192.168.1.22/24 -> 192.168.1.255)
        let en0 = LANBroadcastInterface(
            name: "en0",
            interfaceIndex: 6,
            address: "192.168.1.22",
            netmask: "255.255.255.0",
            broadcastAddress: "192.168.1.255"
        )
        expectEqual(WakeOnLANModule.primaryLANBroadcastAddress(from: [en0]), "192.168.1.255", "primaryLANBroadcastAddress derives 192.168.1.255 from en0")

        // Target expansion: 255.255.255.255 + hostIP 192.168.1.100 -> subnet broadcast + global broadcast + unicast hostIP on ports 9 & 7, bound to en0 sourceIP & interfaceIndex
        let targets = WakeOnLANModule.planTransmissionTargets(
            broadcastIP: "255.255.255.255",
            port: 9,
            hostIP: "192.168.1.100",
            interfaces: [en0]
        )
        let dests = Set(targets.map(\.destinationIP))
        let ports = Set(targets.map(\.port))
        expect(dests.contains("192.168.1.255"), "planTransmissionTargets expands 255.255.255.255 to subnet broadcast 192.168.1.255")
        expect(dests.contains("255.255.255.255"), "planTransmissionTargets retains global broadcast 255.255.255.255")
        expect(dests.contains("192.168.1.100"), "planTransmissionTargets includes direct unicast to hostIP 192.168.1.100")
        expectEqual(ports, Set([9, 7]), "planTransmissionTargets targets both port 9 and port 7")
        expect(targets.allSatisfy { $0.sourceIP == "192.168.1.22" && $0.interfaceIndex == 6 }, "All en0 targets carry bind() sourceIP 192.168.1.22 & IP_BOUND_IF index 6")

        // TCP probe online detection: 0 and ECONNREFUSED both prove host IP stack is awake!
        expect(WakeOnLANModule.interpretTCPProbeErrno(0), "TCP connect errno 0 means online")
        expect(WakeOnLANModule.interpretTCPProbeErrno(ECONNREFUSED), "TCP ECONNREFUSED (RST) proves Windows host IP stack is awake/online")
        expect(!WakeOnLANModule.interpretTCPProbeErrno(ETIMEDOUT), "TCP ETIMEDOUT means offline/sleeping")
        expect(!WakeOnLANModule.interpretTCPProbeErrno(EHOSTUNREACH), "TCP EHOSTUNREACH means offline/unreachable")

        // ARP parser: normalizes 1-nibble MACs, filters self/incomplete/broadcast/multicast/virtual interfaces
        let sampleARP = """
        win-pc.lan (192.168.1.100) at 0:11:22:33:44:55 on en0 ifscope [ethernet]
        ? (192.168.1.22) at aa:bb:cc:dd:ee:01 on en0 ifscope [ethernet]
        ? (192.168.1.99) at (incomplete) on en0 ifscope [ethernet]
        ? (192.168.1.255) at ff:ff:ff:ff:ff:ff on en0 ifscope [ethernet]
        ? (224.0.0.251) at 1:0:5e:0:0:fb on en0 ifscope [ethernet]
        ? (100.64.0.2) at 12:34:56:78:9a:bc on utun4 [point-to-point]
        nas.local (192.168.1.200) at 0:11:32:aa:b:cc on en0 ifscope [ethernet]
        """
        let discovered = WakeOnLANModule.parseARPOutput(sampleARP, interfaces: [en0])
        expectEqual(discovered.count, 2, "ARP parser keeps 2 valid LAN hosts and filters self/incomplete/broadcast/multicast/utun")
        if let win = discovered.first(where: { $0.ipAddress == "192.168.1.100" }) {
            expectEqual(win.macAddress, "00:11:22:33:44:55", "ARP parser normalizes 1-nibble MAC '0:11:22:33:44:55' to '00:11:22:33:44:55'")
            expectEqual(win.broadcastIP, "192.168.1.255", "ARP parser associates matching en0 subnet broadcast")
        } else {
            expect(false, "ARP parser failed to extract 192.168.1.100")
        }

        // Critical regression: RDP port 3389 probed first + blocked broadcast NEVER masked by unicast hostIP
        expectEqual(WakeOnLANModule.tcpProbePorts.first, 3389, "RDP port 3389 is probed first for Windows readiness")
        let maskedCheck = WakeOnLANModule.evaluateTransmissionFailure(
            plannedBroadcastCount: 4,
            succeededBroadcastCount: 0,
            succeededTotalCount: 2,
            broadcastPermissionError: KKError("本地网络发送被系统拦截，请开启 kkTools"),
            lastBroadcastError: KKError("No route to host"),
            permissionError: KKError("本地网络发送被系统拦截，请开启 kkTools"),
            lastError: KKError("No route to host")
        )
        expect(maskedCheck != nil && maskedCheck!.localizedDescription.contains("本地网络发送被系统拦截"), "Blocked broadcast is NEVER masked by unicast hostIP send")
        let healthyBroadcastCheck = WakeOnLANModule.evaluateTransmissionFailure(
            plannedBroadcastCount: 4,
            succeededBroadcastCount: 2,
            succeededTotalCount: 4,
            broadcastPermissionError: nil,
            lastBroadcastError: nil,
            permissionError: nil,
            lastError: nil
        )
        expect(healthyBroadcastCheck == nil, "Succeeded broadcast passes transmission evaluation")

        // Verify cancelWake immediately terminates active wake polling & flips waking -> offline
        let dummyDev = WolDevice(id: 9999, name: "DummyWin", macAddress: "00:11:22:33:44:55", broadcastIP: "192.168.1.255", port: 9, hostIP: "192.168.1.100")
        let wolMod = WakeOnLANModule()
        wolMod.startWakeStatusPolling(for: dummyDev)
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        expectEqual(wolMod.reachability[dummyDev.id], .waking, "startWakeStatusPolling sets status to .waking")
        wolMod.cancelWake(for: dummyDev.id)
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        expectEqual(wolMod.reachability[dummyDev.id], .offline, "cancelWake immediately stops polling and flips .waking -> .offline")
        expect(!wolMod.hasAnyWakingDevice, "hasAnyWakingDevice is false after cancelWake")
    }

    // 23. Wave 6 — FinderSync Context Separation Regression Tests (empty space vs selected file vs selected folder vs .app)
    static func testWave6FinderContextSeparation(tempRoot: URL) {
        let workDir = tempRoot.appendingPathComponent("FinderCtx", isDirectory: true)
        let plainSubdir = workDir.appendingPathComponent("MyProject", isDirectory: true)
        let sampleTxt = workDir.appendingPathComponent("readme.txt")
        let sampleDocx = workDir.appendingPathComponent("report.docx")
        let fakeApp = workDir.appendingPathComponent("Demo.app", isDirectory: true)
        try? FileManager.default.createDirectory(at: plainSubdir, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: fakeApp.appendingPathComponent("Contents/MacOS"), withIntermediateDirectories: true)
        try? "hello".write(to: sampleTxt, atomically: true, encoding: .utf8)
        try? OOXMLTemplateGenerator.makeDocxData().write(to: sampleDocx)

        let cfgURL = tempRoot.appendingPathComponent("finder_ctx_config.json")
        let prefsURL = tempRoot.appendingPathComponent("finder_ctx_prefs.json")
        let cfg: [String: Any] = [
            "enabled": true,
            "templatesDir": tempRoot.path,
            "templateNames": ["Document.docx", "Text.txt"]
        ]
        if let data = try? JSONSerialization.data(withJSONObject: cfg) {
            try? data.write(to: cfgURL)
        }
        // Flat quick actions (quickActionsInSubmenu = false) so we inspect top-level items directly
        let prefs: [String: Any] = [
            "quickActionsInSubmenu": false,
            "showOpenTerminal": true,
            "showOpenEditor": true,
            "showCopyPath": true,
            "showCopyName": true,
            "showToggleHidden": true
        ]
        if let data = try? JSONSerialization.data(withJSONObject: prefs) {
            try? data.write(to: prefsURL)
        }

        let ext = FinderSync()
        ext.configURLOverride = cfgURL
        ext.menuPrefsURLOverride = prefsURL
        ext.targetedURLOverride = workDir

        func titles(of menu: NSMenu) -> [String] {
            menu.items.filter { !$0.isSeparatorItem }.map(\.title)
        }

        // A) .contextualMenuForContainer (empty space)
        ext.selectedURLsOverride = []
        let containerTitles = titles(of: ext.menu(for: .contextualMenuForContainer))
        expect(containerTitles.contains("kkTools 新建文件"), "Empty space HAS 'kkTools 新建文件'")
        expect(containerTitles.contains("在此处打开终端"), "Empty space HAS '在此处打开终端'")
        expect(containerTitles.contains("切换显示隐藏文件"), "Empty space HAS '切换显示隐藏文件'")
        expect(!containerTitles.contains("复制文件名"), "Empty space has NO '复制文件名'")
        expect(!containerTitles.contains(where: { $0.contains("编辑器") || $0.hasPrefix("用 ") }), "Empty space has NO '用编辑器打开'")

        // B) .contextualMenuForItems with selected .txt / .docx file(s)
        ext.selectedURLsOverride = [sampleTxt, sampleDocx]
        let fileTitles = titles(of: ext.menu(for: .contextualMenuForItems))
        expect(!fileTitles.contains(where: { $0.contains("新建文件") }), "Selected files have NO '新建文件'")
        expect(!fileTitles.contains("在此处打开终端"), "Selected files have NO '在此处打开终端'")
        expect(!fileTitles.contains("切换显示隐藏文件"), "Selected files have NO '切换显示隐藏文件'")
        expect(fileTitles.contains("用编辑器打开"), "Selected files HAVE '用编辑器打开'")
        expect(fileTitles.contains("复制完整路径"), "Selected files HAVE '复制完整路径'")
        expect(fileTitles.contains("复制文件名"), "Selected files HAVE '复制文件名'")

        // C) .contextualMenuForItems with selected plain folder
        ext.selectedURLsOverride = [plainSubdir]
        let folderTitles = titles(of: ext.menu(for: .contextualMenuForItems))
        expect(folderTitles.contains("在此处打开终端"), "Selected plain folder HAS '在此处打开终端'")
        expect(folderTitles.contains("用编辑器打开"), "Selected plain folder HAS '用编辑器打开'")
        expect(folderTitles.contains("复制完整路径"), "Selected plain folder HAS '复制完整路径'")
        expect(!folderTitles.contains(where: { $0.contains("新建文件") }), "Selected plain folder has NO '新建文件'")
        expect(!folderTitles.contains("切换显示隐藏文件"), "Selected plain folder has NO '切换显示隐藏文件'")

        // D) .contextualMenuForItems with .app bundle -> treated as file, NOT plain folder
        ext.selectedURLsOverride = [fakeApp]
        let appTitles = titles(of: ext.menu(for: .contextualMenuForItems))
        expect(!appTitles.contains("在此处打开终端"), "Selected .app bundle has NO '在此处打开终端'")
        expect(!appTitles.contains(where: { $0.contains("新建文件") }), "Selected .app bundle has NO '新建文件'")
        expect(appTitles.contains("复制完整路径") && appTitles.contains("复制文件名"), "Selected .app bundle HAS '复制完整路径' & '复制文件名'")
    }

    // 24. Wave 6 — Backward-Compatible Settings Migration + MenuBar StandLock Formatting
    static func testWave6SettingsMigrationAndMenuBarStandLock() {
        // Legacy v1 config where user deliberately disabled 'thermal' and has no 'knownModules' key
        let legacyJSON = """
        {
          "enabledModules": ["usage", "wol", "caffeinate", "netports", "windowsnap", "clipboard", "capture", "finder"],
          "mcpAllowedModules": ["usage", "wol", "caffeinate", "netports", "windowsnap", "clipboard", "capture", "finder"],
          "mcpEnabled": true,
          "mcpPort": 18220
        }
        """
        if let migrated = try? JSONDecoder().decode(SettingsSnapshot.self, from: Data(legacyJSON.utf8)) {
            expect(migrated.enabledModules.contains(KKModuleID.standlock), "Migration auto-enables newly introduced 'standlock'")
            expect(migrated.enabledModules.contains(KKModuleID.wallpaper), "Migration auto-enables newly introduced 'wallpaper'")
            expect(migrated.mcpAllowedModules.contains(KKModuleID.standlock), "Migration auto-allows MCP for 'standlock'")
            expect(migrated.mcpAllowedModules.contains(KKModuleID.wallpaper), "Migration auto-allows MCP for 'wallpaper'")
            expect(!migrated.enabledModules.contains(KKModuleID.thermal), "Migration does NOT re-enable user-disabled 'thermal'")

            // Now simulate user deliberately disabling 'standlock' in v1.5 and re-decoding
            var afterUserDisable = migrated
            afterUserDisable.enabledModules.remove(KKModuleID.standlock)
            if let data = try? JSONEncoder().encode(afterUserDisable),
               let redecoded = try? JSONDecoder().decode(SettingsSnapshot.self, from: data) {
                expect(!redecoded.enabledModules.contains(KKModuleID.standlock), "Once known, user-disabled 'standlock' stays disabled across reloads")
            } else {
                expect(false, "Re-encoding migrated SettingsSnapshot failed")
            }
        } else {
            expect(false, "Decoding legacy v1 SettingsSnapshot failed")
        }

        // MenuBarConfig standlock countdown formatting (enabled by default so users see live countdown immediately)
        let mb = MenuBarConfig.makeDefault()
        expect(mb.isEnabled(MenuBarMetricID.standlock), "StandLock menu bar metric is enabled by default")
        let values = MenuBarMetricValues(standLockCountdownText: "32m")
        let rendered = MenuBarFormatter.renderPlainText(config: mb, values: values)
        expect(rendered.contains("32m"), "MenuBarFormatter renders StandLockModule.menuBarCountdownText when enabled (got '\(rendered)')")
    }

    // 25. MenuBarHiderModule (Hidden Bar Mode) — Position Guard, Lengths, Always-Hidden, Persistence & URL Routing
    static func testMenuBarHiderModule(tempRoot: URL) {
        let storageDir = tempRoot.appendingPathComponent("menubar_hider_unit", isDirectory: true)

        // Pure geometry validators
        expect(MenuBarHiderModule.isValidSeparatorOrder(separatorX: 900, toggleX: 960), "Separator left of toggle is valid")
        expect(!MenuBarHiderModule.isValidSeparatorOrder(separatorX: 980, toggleX: 960), "Separator right of toggle is invalid (prevents self-hiding)")
        expect(!MenuBarHiderModule.isValidSeparatorOrder(separatorX: 960, toggleX: 960), "Equal X positions rejected")
        expect(MenuBarHiderModule.isValidAlwaysHiddenOrder(alwaysHiddenX: 820, separatorX: 900), "Always-hidden separator left of primary is valid")
        expect(!MenuBarHiderModule.isValidAlwaysHiddenOrder(alwaysHiddenX: 920, separatorX: 900), "Always-hidden separator right of primary is invalid")

        // Off-screen parked status items on crowded dual-monitor menu bar must NOT false-trigger position warning
        let dualScreens = [
            NSRect(x: 0, y: 0, width: 2304, height: 1296),
            NSRect(x: -972, y: -255, width: 972, height: 1728)
        ]
        expect(!MenuBarHiderModule.isStatusItemFrameOnScreen(NSRect(x: -1010, y: 1443, width: 38, height: 30), screenFrames: dualScreens), "Flush off-screen parked toggle frame is recognized as off-screen")
        expect(!MenuBarHiderModule.isStatusItemFrameOnScreen(NSRect(x: -1004, y: 1443, width: 32, height: 30), screenFrames: dualScreens), "Flush off-screen parked separator frame is recognized as off-screen")
        expect(MenuBarHiderModule.isStatusItemFrameOnScreen(NSRect(x: 779, y: 1266, width: 40, height: 30), screenFrames: dualScreens), "Real on-screen menu bar frame is recognized as on-screen")

        // macOS 26/27 adaptive exact-fit collapsed spacer length computation
        let fitLen = MenuBarHiderModule.computeAdaptiveCollapsedLength(anchorMaxX: 818, appMenuRightEdge: 212, screenMinX: 0)
        expectEqual(fitLen, 554, "Adaptive collapsed spacer length fits cleanly between app menu (212) and separator anchor (818) with 52pt safe margin")
        let tightLen = MenuBarHiderModule.computeAdaptiveCollapsedLength(anchorMaxX: 250, appMenuRightEdge: 240, screenMinX: 0)
        expectEqual(tightLen, MenuBarHiderModule.expandedSeparatorLength, "Adaptive collapsed spacer never shrinks below expandedSeparatorLength (16pt)")

        // macOS 26/27 50%-of-screen single-item cap & dual-spacer chaining plan
        expectEqual(MenuBarHiderModule.singleSpacerMaxLength(forScreenWidth: 2304), 1136, "2304px screen single NSStatusItem cap is 1136pt (window.width = 1152 = 50%)")
        expectEqual(MenuBarHiderModule.singleSpacerMaxLength(forScreenWidth: 972), 470, "972px vertical monitor single NSStatusItem cap is 470pt (window.width = 486 = 50%)")
        let farRightPlan = MenuBarHiderModule.computeDualSpacerPlan(
            anchorMaxX: 2178,
            appMenuRightEdge: 351,
            screenFrame: dualScreens[0]
        )
        expectEqual(farRightPlan.primary, 1136, "Far-right separator on 2304px caps primary spacer at 1136pt")
        expect(farRightPlan.overflow != nil && farRightPlan.overflow! > 600, "Far-right separator on 2304px chains an overflow spacer covering remaining ~623pt gap")
        let midPlan = MenuBarHiderModule.computeDualSpacerPlan(
            anchorMaxX: 1100,
            appMenuRightEdge: 351,
            screenFrame: dualScreens[0]
        )
        expectEqual(midPlan.primary, 697, "Mid-bar separator uses a single spacer (697pt <= 1136pt cap)")
        expect(midPlan.overflow == nil, "Mid-bar separator needs no overflow spacer")
        expect(MenuBarHiderModule.isSpacerAccepted(frame: NSRect(x: 1026, y: 1266, width: 1152, height: 30), expectedMaxX: 2178, screenFrame: dualScreens[0]), "Flush accepted spacer passes isSpacerAccepted")
        expect(!MenuBarHiderModule.isSpacerAccepted(frame: NSRect(x: 962, y: 1266, width: 1168, height: 30), expectedMaxX: 2114, screenFrame: dualScreens[0]), "Rejected overflowing spacer (maxX=2130 != 2114) is detected by isSpacerAccepted")

        // Pure length calculations
        let collapsedLens = MenuBarHiderModule.targetSeparatorLengths(
            isCollapsed: true,
            useAlwaysHiddenSection: false,
            isShowingAlwaysHidden: false,
            separatorOrderValid: true,
            alwaysHiddenOrderValid: true
        )
        expectEqual(collapsedLens.primary, MenuBarHiderModule.collapsedSeparatorLength, "Collapsed primary separator expands to 10_000pt")
        expect(collapsedLens.alwaysHidden == nil, "Disabled always-hidden section returns nil length")

        let expandedWithAlways = MenuBarHiderModule.targetSeparatorLengths(
            isCollapsed: false,
            useAlwaysHiddenSection: true,
            isShowingAlwaysHidden: false,
            separatorOrderValid: true,
            alwaysHiddenOrderValid: true
        )
        expectEqual(expandedWithAlways.primary, MenuBarHiderModule.expandedSeparatorLength, "Normal expand shrinks primary separator to 16pt")
        expectEqual(expandedWithAlways.alwaysHidden, MenuBarHiderModule.collapsedSeparatorLength, "Normal expand keeps always-hidden separator at 10_000pt")

        let showAllWithAlways = MenuBarHiderModule.targetSeparatorLengths(
            isCollapsed: false,
            useAlwaysHiddenSection: true,
            isShowingAlwaysHidden: true,
            separatorOrderValid: true,
            alwaysHiddenOrderValid: true
        )
        expectEqual(showAllWithAlways.alwaysHidden, MenuBarHiderModule.expandedSeparatorLength, "Show-all mode shrinks always-hidden separator to 16pt for arrangement")

        MainActor.assumeIsolated {
            let mod = MenuBarHiderModule(storageDirectory: storageDir)
            mod.bypassSystemStatusBarForTesting = true
            mod.itemPositionsOverrideForTesting = (alwaysHiddenX: 800, separatorX: 900, toggleX: 960)
            mod.start()
            expect(mod.isRunning, "MenuBarHiderModule starts cleanly")
            expect(!mod.isCollapsed, "MenuBarHiderModule starts expanded by default")

            // Valid collapse & expand
            expect(mod.collapse(showFeedback: false), "Collapse succeeds when separator is left of toggle")
            expect(mod.isCollapsed && !mod.hasPositionWarning, "isCollapsed=true and no position warning")
            expectEqual(mod.currentComputedLengths().primary, 10_000, "Live computed primary length is 10_000 when collapsed")

            mod.expand(showFeedback: false)
            expect(!mod.isCollapsed, "Expand clears isCollapsed")
            expectEqual(mod.currentComputedLengths().primary, 16, "Live computed primary length is 16 when expanded")

            // Reversed-order safety guard
            mod.itemPositionsOverrideForTesting = (alwaysHiddenX: 800, separatorX: 990, toggleX: 960)
            expect(!mod.collapse(showFeedback: false), "Collapse refused when separator was dragged right of toggle")
            expect(!mod.isCollapsed && mod.hasPositionWarning, "Position warning raised and toggle arrow stays visible")

            // Restore valid positions & test always-hidden + URL routing + config persistence
            mod.itemPositionsOverrideForTesting = (alwaysHiddenX: 800, separatorX: 900, toggleX: 960)
            mod.config = MenuBarHiderConfig(useAlwaysHiddenSection: true, autoCollapseSeconds: 15, collapseOnLaunch: true)
            expect(mod.handleURL(URL(string: "kktools://menubar-hider/collapse")!), "URL scheme collapse handled")
            expect(mod.isCollapsed, "URL scheme collapsed hider")
            expect(mod.handleURL(URL(string: "kktools://menubar-hider/expand-all")!), "URL scheme expand-all handled")
            expect(!mod.isCollapsed && mod.isShowingAlwaysHidden, "URL scheme expand-all reveals always-hidden section")
            expectEqual(mod.hotkeyActions.count, 1, "MenuBarHiderModule exposes 1 hotkey action")
            expectEqual(mod.mcpTools.count, 2, "MenuBarHiderModule exposes 2 MCP tools")

            mod.stop()
            expect(!mod.isRunning && !mod.isCollapsed && !mod.isShowingAlwaysHidden, "stop() resets state cleanly")

            // Reload config from disk
            let reloaded = MenuBarHiderModule(storageDirectory: storageDir)
            expectEqual(reloaded.config.useAlwaysHiddenSection, true, "useAlwaysHiddenSection persisted")
            expectEqual(reloaded.config.autoCollapseSeconds, 15, "autoCollapseSeconds persisted")
            expectEqual(reloaded.config.collapseOnLaunch, true, "collapseOnLaunch persisted")
        }
    }

    // 26. QuickShortcutsModule (Thor Direct + LeaderKey Tree) — Sequence Resolution, IME KeyCode Map, Validation, Upstream JSON & Persistence
    static func testQuickShortcutsModule(tempRoot: URL) {
        let storageDir = tempRoot.appendingPathComponent("quick_shortcuts_unit", isDirectory: true)

        // IME-safe hardware keyCode mapping
        expectEqual(LeaderKeyMapper.triggerKey(forKeyCode: 31), "o", "Hardware keyCode 31 maps to 'o' even under Chinese IME")
        expectEqual(LeaderKeyMapper.triggerKey(forKeyCode: 14), "e", "Hardware keyCode 14 maps to 'e'")
        expectEqual(QuickShortcutsModule.parseKeySequence("o e"), ["o", "e"], "Space-separated sequence parses cleanly")
        expectEqual(QuickShortcutsModule.parseKeySequence("oe"), ["o", "e"], "Compact sequence parses into individual keys")
        expectEqual(QuickShortcutsModule.parseKeySequence("k,w"), ["k", "w"], "Comma-separated sequence parses cleanly")

        // Duplicate-key validation inside a group
        let dupRoot = LeaderNode(key: "", label: "根菜单", isGroup: true, children: [
            LeaderNode(key: "a", label: "App1", isGroup: false, actionKind: .application, value: "/Applications/A.app"),
            LeaderNode(key: "A", label: "App2", isGroup: false, actionKind: .application, value: "/Applications/B.app")
        ])
        let issues = QuickShortcutsModule.validateLeaderTree(dupRoot)
        expectEqual(issues.count, 1, "Duplicate case-insensitive key 'a'/'A' in same group produces 1 validation issue")

        MainActor.assumeIsolated {
            let mod = QuickShortcutsModule(storageDirectory: storageDir)
            mod.bypassSystemIntegrationsForTesting = true
            var fired: [(ShortcutActionKind, String, Bool)] = []
            mod.executionInterceptorForTesting = { kind, val, toggleHide in
                fired.append((kind, val, toggleHide))
            }
            mod.start()
            expect(mod.isRunning, "QuickShortcutsModule starts cleanly")
            expectEqual(mod.mcpTools.count, 3, "QuickShortcutsModule exposes 3 MCP tools")

            // Default LeaderKey tree resolves built-in kkTools group sequence 'k w'
            let resolvedKW = mod.resolveLeaderSequence(["k", "w"])
            expect(resolvedKW != nil && resolvedKW?.value == "kktools://wallpaper/next", "Default LeaderKey sequence 'k w' resolves to wallpaper next")

            // URL scheme run by sequence
            expect(mod.handleURL(URL(string: "kktools://shortcuts/run?seq=k,w")!), "URL scheme runs LeaderKey sequence 'k,w'")
            expectEqual(fired.count, 1, "Intercepted 1 execution from LeaderKey sequence")
            expectEqual(fired.first?.1, "kktools://wallpaper/next", "Executed exact wallpaper URL action")

            // Thor Direct Shortcut add + conflict detection + persistence
            let binding = HotkeyBinding(keyCode: UInt32(kVK_ANSI_E), modifiers: KKModifiers.option | KKModifiers.shift)
            let direct1 = DirectShortcutItem(name: "Edge", binding: binding, actionKind: .application, value: "/Applications/Microsoft Edge.app", toggleHideIfFrontmost: true)
            let direct2 = DirectShortcutItem(name: "Notes", binding: nil, actionKind: .application, value: "/System/Applications/Notes.app")
            mod.addDirectShortcut(direct1)
            mod.addDirectShortcut(direct2)
            let conflict = mod.setDirectShortcutBinding(id: direct2.id, binding: binding)
            expect(conflict != nil && conflict!.contains("冲突"), "Duplicate direct shortcut binding is rejected with conflict message")
            mod.execute(directItem: direct1)
            expectEqual(fired.last?.0, .application, "Thor direct shortcut executes application action")
            expectEqual(fired.last?.2, true, "Thor direct shortcut preserves toggleHideIfFrontmost=true")

            // Upstream mikker/LeaderKey JSON export -> import roundtrip
            if let exported = try? mod.exportLeaderKeyJSON() {
                let importedCount = (try? mod.importLeaderKeyJSON(exported)) ?? 0
                expect(importedCount >= 4, "Upstream mikker/LeaderKey JSON roundtrip preserves all leaf actions (got \(importedCount))")
            } else {
                expect(false, "exportLeaderKeyJSON failed")
            }

            // Reload from disk verifies persistence
            let reloaded = QuickShortcutsModule(storageDirectory: storageDir)
            reloaded.bypassSystemIntegrationsForTesting = true
            expect(reloaded.directShortcuts.contains(where: { $0.id == direct1.id }), "Persisted Thor direct shortcut reloaded cleanly")
            expect(reloaded.resolveLeaderSequence(["k", "w"]) != nil, "Persisted LeaderKey tree reloaded cleanly")

            mod.stop()
            expect(!mod.isRunning, "QuickShortcutsModule stops cleanly")
        }
    }

    // 27. Auto-Updater (China Mirror Primary + GitHub Fallback, SemVer, Manifest/API Parsing, SHA-256, Default ON)
    static func testAppUpdaterAndSettingsDefaults(tempRoot: URL) {
        // Default settings: auto-update ON + China mirror primary
        let def = SettingsSnapshot.makeDefault()
        expect(def.autoCheckUpdates, "SettingsSnapshot defaults autoCheckUpdates to true on first launch")
        expectEqual(def.updateMirrorMode, "china", "SettingsSnapshot defaults updateMirrorMode to 'china'")

        // Legacy JSON missing update keys still defaults to autoCheckUpdates=true & china mirror
        let legacyJSON = #"{"mcpPort":18220}"#
        if let decoded = try? JSONDecoder().decode(SettingsSnapshot.self, from: Data(legacyJSON.utf8)) {
            expect(decoded.autoCheckUpdates, "Legacy config without autoCheckUpdates defaults to true")
            expectEqual(decoded.updateMirrorMode, "china", "Legacy config without updateMirrorMode defaults to 'china'")
        } else {
            expect(false, "Legacy SettingsSnapshot decode failed in updater test")
        }

        // Auto-update toggle handler cancels safely and preserves idle state
        MainActor.assumeIsolated {
            let updater = AppUpdater()
            updater.handleAutoUpdateToggleChanged(enabled: false)
            if case .idle = updater.state {
                expect(true, "handleAutoUpdateToggleChanged(false) keeps idle state")
            } else {
                expect(false, "handleAutoUpdateToggleChanged(false) should keep idle state")
            }
        }

        // SemVer comparisons
        expect(AppUpdater.isNewerVersion("1.6.1", than: "1.6.0"), "1.6.1 > 1.6.0")
        expect(AppUpdater.isNewerVersion("1.10.0", than: "1.9.9"), "1.10.0 > 1.9.9")
        expect(AppUpdater.isNewerVersion("v2.0", than: "1.6.0"), "v2.0 > 1.6.0")
        expect(!AppUpdater.isNewerVersion("v1.6.0", than: "1.6.0"), "v1.6.0 is not newer than 1.6.0")
        expect(!AppUpdater.isNewerVersion("1.5.9", than: "1.6.0"), "1.5.9 is not newer than 1.6.0")

        // Mirror ordering: China mode prioritizes China mirrors & falls back to GitHub; GitHub mode reverses
        let chinaManifests = AppUpdater.manifestEndpoints(mode: .china)
        expect(chinaManifests.first?.isChinaMirror == true, "China mode prioritizes China mirror first for manifest")
        expect(chinaManifests.last?.isGitHubAPI == true, "China mode falls back to GitHub Releases API last")

        let githubManifests = AppUpdater.manifestEndpoints(mode: .github)
        expect(githubManifests.first?.isChinaMirror == false, "GitHub mode prioritizes GitHub direct first for manifest")
        expect(githubManifests.last?.isChinaMirror == true, "GitHub mode falls back to China mirrors")

        let assetURL = URL(string: "https://github.com/intelKANG/kkTools/releases/download/v1.6.0/kkTools-v1.6.0-arm64.zip")!
        let chinaDownloads = AppUpdater.downloadEndpoints(for: assetURL, mode: .china)
        expect(chinaDownloads.first?.isChinaMirror == true, "China mode prioritizes China mirror first for ZIP download")
        expectEqual(chinaDownloads.last?.url, assetURL, "China mode keeps GitHub direct asset URL as final fallback")

        // Manifest JSON parsing
        let manifestJSON = """
        {
          "version": "1.7.0",
          "build": 170,
          "tag": "v1.7.0",
          "publishedAt": "2026-12-15T00:00:00Z",
          "minMacOS": "14.0",
          "assetName": "kkTools-v1.7.0-arm64.zip",
          "downloadURL": "https://github.com/intelKANG/kkTools/releases/download/v1.7.0/kkTools-v1.7.0-arm64.zip",
          "sha256": "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855",
          "sizeBytes": 123456,
          "releaseNotes": "Bug fixes"
        }
        """
        if let parsed = AppUpdater.parseManifestData(Data(manifestJSON.utf8), isGitHubAPI: false) {
            expectEqual(parsed.version, "1.7.0", "Manifest parser extracts version")
            expectEqual(parsed.build, 170, "Manifest parser extracts build")
            expectEqual(parsed.assetName, "kkTools-v1.7.0-arm64.zip", "Manifest parser extracts assetName")
        } else {
            expect(false, "Manifest parser returned nil on valid updates/latest.json")
        }

        // GitHub Releases API JSON parsing
        let ghAPIJSON = """
        {
          "tag_name": "v1.8.0",
          "published_at": "2026-12-20T00:00:00Z",
          "body": "Release notes from GitHub",
          "assets": [
            {
              "name": "kkTools-v1.8.0-arm64.zip",
              "size": 987654,
              "browser_download_url": "https://github.com/intelKANG/kkTools/releases/download/v1.8.0/kkTools-v1.8.0-arm64.zip"
            }
          ]
        }
        """
        if let ghParsed = AppUpdater.parseManifestData(Data(ghAPIJSON.utf8), isGitHubAPI: true) {
            expectEqual(ghParsed.version, "1.8.0", "GitHub API parser strips leading v from tag_name")
            expectEqual(ghParsed.sizeBytes, 987654, "GitHub API parser extracts asset size")
        } else {
            expect(false, "GitHub API parser returned nil on valid release JSON")
        }

        // GitHub Releases API prefers direct-download .dmg over .zip
        let ghDMGJSON = """
        {
          "tag_name": "v1.9.0",
          "published_at": "2026-12-21T00:00:00Z",
          "body": "DMG release",
          "assets": [
            {
              "name": "kkTools-v1.9.0-arm64.zip",
              "size": 111111,
              "browser_download_url": "https://github.com/intelKANG/kkTools/releases/download/v1.9.0/kkTools-v1.9.0-arm64.zip"
            },
            {
              "name": "kkTools-v1.9.0-arm64.dmg",
              "size": 222222,
              "browser_download_url": "https://github.com/intelKANG/kkTools/releases/download/v1.9.0/kkTools-v1.9.0-arm64.dmg"
            }
          ]
        }
        """
        if let dmgParsed = AppUpdater.parseManifestData(Data(ghDMGJSON.utf8), isGitHubAPI: true) {
            expectEqual(dmgParsed.assetName, "kkTools-v1.9.0-arm64.dmg", "GitHub API parser prefers .dmg asset over .zip")
            expectEqual(dmgParsed.sizeBytes, 222222, "GitHub API parser extracts .dmg size")
        } else {
            expect(false, "GitHub API parser returned nil on .dmg release JSON")
        }

        // SHA-256 streaming helper check ("hello" -> 2cf24dba5fb0a30e26e83b2ac5b9e29e1b161e5c1fa7425e73043362938b9824)
        let hashFile = tempRoot.appendingPathComponent("sha_test.bin")
        try? Data("hello".utf8).write(to: hashFile)
        let actualHash = try? AppUpdater.sha256Hex(ofFileAt: hashFile)
        expectEqual(
            actualHash,
            "2cf24dba5fb0a30e26e83b2ac5b9e29e1b161e5c1fa7425e73043362938b9824",
            "AppUpdater.sha256Hex matches canonical SHA-256 digest"
        )
    }

    // 28. Wave 7 — Capture Mosaic Styles (pixelate / frostedGlass) & OCR/QR Toolbar Split Migration
    static func testWave7CaptureMosaicAndQR() {
        // High-contrast checkerboard image so pixelate & frostedGlass produce measurable pixel changes
        func makeCheckerboardCGImage(width: Int, height: Int, tileSize: Int = 8) -> CGImage {
            let cs = CGColorSpaceCreateDeviceRGB()
            var pixels = [UInt8](repeating: 255, count: width * height * 4)
            for y in 0..<height {
                for x in 0..<width {
                    let isDark = ((x / tileSize) + (y / tileSize)) % 2 == 0
                    let offset = (y * width + x) * 4
                    pixels[offset] = isDark ? 20 : 240
                    pixels[offset + 1] = isDark ? 60 : 220
                    pixels[offset + 2] = isDark ? 190 : 30
                    pixels[offset + 3] = 255
                }
            }
            let ctx = CGContext(
                data: &pixels,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width * 4,
                space: cs,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )!
            return ctx.makeImage()!
        }

        func rgbaBytes(of image: CGImage) -> [UInt8] {
            let w = image.width
            let h = image.height
            let cs = CGColorSpaceCreateDeviceRGB()
            var buf = [UInt8](repeating: 0, count: w * h * 4)
            let ctx = CGContext(
                data: &buf,
                width: w,
                height: h,
                bitsPerComponent: 8,
                bytesPerRow: w * 4,
                space: cs,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )!
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return buf
        }

        func differingPixels(_ a: [UInt8], _ b: [UInt8]) -> Int {
            guard a.count == b.count else { return max(a.count, b.count) }
            var diff = 0
            for i in stride(from: 0, to: a.count, by: 4) {
                let dr = abs(Int(a[i]) - Int(b[i]))
                let dg = abs(Int(a[i + 1]) - Int(b[i + 1]))
                let db = abs(Int(a[i + 2]) - Int(b[i + 2]))
                if dr + dg + db > 12 {
                    diff += 1
                }
            }
            return diff
        }

        let source = makeCheckerboardCGImage(width: 240, height: 180)
        let sourceBytes = rgbaBytes(of: source)

        let pixelateAnn = CaptureAnnotation(
            tool: .mosaic,
            start: CGPoint(x: 0.1, y: 0.1),
            end: CGPoint(x: 0.9, y: 0.9),
            lineWidth: 3.0,
            mosaicStyle: .pixelate
        )
        let frostedAnn = CaptureAnnotation(
            tool: .mosaic,
            start: CGPoint(x: 0.1, y: 0.1),
            end: CGPoint(x: 0.9, y: 0.9),
            lineWidth: 3.0,
            mosaicStyle: .frostedGlass
        )

        let pixelateOut = CaptureRenderer.composite(annotations: [pixelateAnn], onto: source, pixelScale: 2.0)
        let frostedOut = CaptureRenderer.composite(annotations: [frostedAnn], onto: source, pixelScale: 2.0)

        expectEqual(pixelateOut.width, 240, "Pixelate mosaic output preserves width")
        expectEqual(pixelateOut.height, 180, "Pixelate mosaic output preserves height")
        expectEqual(frostedOut.width, 240, "Frosted glass mosaic output preserves width")
        expectEqual(frostedOut.height, 180, "Frosted glass mosaic output preserves height")

        let pixBytes = rgbaBytes(of: pixelateOut)
        let frostBytes = rgbaBytes(of: frostedOut)
        let pixDiff = differingPixels(sourceBytes, pixBytes)
        let frostDiff = differingPixels(sourceBytes, frostBytes)
        let styleDiff = differingPixels(pixBytes, frostBytes)

        expect(pixDiff > 1000, "CaptureMosaicStyle.pixelate modifies pixels significantly vs source (diff=\(pixDiff))")
        expect(frostDiff > 1000, "CaptureMosaicStyle.frostedGlass modifies pixels significantly vs source (diff=\(frostDiff))")
        expect(styleDiff > 500, "Pixelate and frostedGlass render distinctly different outputs (diff=\(styleDiff))")

        // Default toolbar placements for split .ocr & .qr
        expectEqual(CaptureToolbarItemID.ocr.defaultPlacement, .toolbar, "CaptureToolbarItemID.ocr defaults to .toolbar")
        expectEqual(CaptureToolbarItemID.qr.defaultPlacement, .toolbar, "CaptureToolbarItemID.qr defaults to .toolbar")
        let defaultCfg = CaptureConfig()
        expectEqual(defaultCfg.placement(for: .ocr), .toolbar, "Default CaptureConfig places .ocr on .toolbar")
        expectEqual(defaultCfg.placement(for: .qr), .toolbar, "Default CaptureConfig places .qr on .toolbar")
        expectEqual(defaultCfg.defaultMosaicStyle, .pixelate, "Default CaptureConfig.defaultMosaicStyle is .pixelate")

        // Legacy JSON migration: "ocrQR": "menu" -> "ocr": .menu, "qr": .toolbar, "ocrQR" removed
        let legacyCaptureJSON = """
        {
          "defaultMosaicStyle": "frostedGlass",
          "toolPlacements": {
            "ocrQR": "menu",
            "pin": "menu"
          }
        }
        """
        if let migrated = try? JSONDecoder().decode(CaptureConfig.self, from: Data(legacyCaptureJSON.utf8)) {
            expectEqual(migrated.defaultMosaicStyle, .frostedGlass, "CaptureConfig decodes defaultMosaicStyle == .frostedGlass")
            expectEqual(migrated.placement(for: .ocr), .menu, "Legacy 'ocrQR': 'menu' migrates to .ocr == .menu")
            expectEqual(migrated.placement(for: .qr), .toolbar, "Legacy migration ensures new .qr defaults to .toolbar")
            expectEqual(migrated.placement(for: .pin), .menu, "Other custom placements remain intact")
            expect(migrated.toolPlacements["ocrQR"] == nil, "Legacy 'ocrQR' key is pruned after migration")
        } else {
            expect(false, "Legacy CaptureConfig JSON migration decode failed")
        }
    }

    // 29. Wave 7 — Wallpaper Default Category (.newest first & initial selectedCategory)
    static func testWave7WallpaperDefaultNewest() {
        expectEqual(WallpaperCategory.allCases.first, .newest, "WallpaperCategory.allCases.first must be .newest")
        MainActor.assumeIsolated {
            let wp = WallpaperModule()
            expectEqual(wp.selectedCategory, .newest, "Freshly initialized WallpaperModule defaults selectedCategory to .newest")
        }
    }

    // 30. Wave 7 — MenuBarConfig Custom Icon Styles & 7 New Metrics Formatting
    static func testWave7MenuBarCustomIconAnd7Metrics() {
        var cfg = MenuBarConfig.makeDefault()
        cfg.iconStyle = "customText"
        cfg.customSymbolName = "bolt.fill"
        cfg.customMonogramText = "KANG99" // should sanitize/clip to 4 chars on normalized() or init

        if let data = try? JSONEncoder().encode(cfg),
           let decoded = try? JSONDecoder().decode(MenuBarConfig.self, from: data) {
            expectEqual(decoded.iconStyle, "customText", "MenuBarConfig round-trips iconStyle == 'customText'")
            expectEqual(decoded.showAppIcon, true, "customText style keeps showAppIcon == true")
            expectEqual(decoded.customSymbolName, "bolt.fill", "MenuBarConfig round-trips customSymbolName")
            expectEqual(decoded.customMonogramText, "KANG", "MenuBarConfig clips customMonogramText to 4 characters")
        } else {
            expect(false, "MenuBarConfig custom icon JSON round-trip failed")
        }

        // Empty custom inputs fall back to defaults
        let fallbackJSON = #"{"iconStyle":"sfSymbol","customSymbolName":"  ","customMonogramText":"   "}"#
        if let decodedFallback = try? JSONDecoder().decode(MenuBarConfig.self, from: Data(fallbackJSON.utf8)) {
            expectEqual(decodedFallback.customSymbolName, MenuBarConfig.defaultSymbolName, "Blank customSymbolName falls back to default")
            expectEqual(decodedFallback.customMonogramText, MenuBarConfig.defaultMonogramText, "Blank customMonogramText falls back to 'kk'")
        } else {
            expect(false, "MenuBarConfig fallback decode failed")
        }

        // 7 new metrics: cpuUsage, memoryUsage, battery, ssdTemp, systemPower, todayTraffic, listeningPorts
        var allNewCfg = MenuBarConfig(
            showAppIcon: true,
            iconStyle: "monogram",
            items: MenuBarConfig.defaultItems(enabledSet: [
                MenuBarMetricID.cpuUsage,
                MenuBarMetricID.memoryUsage,
                MenuBarMetricID.battery,
                MenuBarMetricID.ssdTemp,
                MenuBarMetricID.systemPower,
                MenuBarMetricID.todayTraffic,
                MenuBarMetricID.listeningPorts,
                MenuBarMetricID.cpuTemp, // enable second temp so SSD label ("SSD 41 °C" / "S41°") is exercised
                MenuBarMetricID.standlock
            ]),
            separator: " · ",
            compactFormat: false,
            showIconsInMetrics: false
        )
        let values = MenuBarMetricValues(
            cpuTempC: 54.0,
            standLockCountdownText: "专注 24:30",
            cpuUsagePercent: 28.4,
            memoryUsagePercent: 63.6,
            batteryPercent: 85,
            batteryCharging: true,
            ssdTempC: 41.0,
            systemPowerWatts: 18.4,
            todayRxBytes: 1_500_000_000,
            todayTxBytes: 500_000_000,
            listeningPortCount: 9,
            standLockIsPomodoro: true
        )

        let stdRendered = MenuBarFormatter.renderPlainText(config: allNewCfg, values: values)
        expect(stdRendered.contains("CPU 28%"), "Standard cpuUsage renders 'CPU 28%', got: \(stdRendered)")
        expect(stdRendered.contains("内存 64%"), "Standard memoryUsage renders '内存 64%', got: \(stdRendered)")
        expect(stdRendered.contains("⚡85%"), "Standard charging battery renders '⚡85%', got: \(stdRendered)")
        expect(stdRendered.contains("SSD 41 °C"), "Standard ssdTemp renders 'SSD 41 °C', got: \(stdRendered)")
        expect(stdRendered.contains("18.4 W"), "Standard systemPower renders '18.4 W', got: \(stdRendered)")
        expect(stdRendered.contains("GB") || stdRendered.contains("MB"), "Standard todayTraffic renders formatted size, got: \(stdRendered)")
        expect(stdRendered.contains("9 端口"), "Standard listeningPorts renders '9 端口', got: \(stdRendered)")
        expect(stdRendered.contains("专注 24:30"), "Pomodoro countdown text rendered in standlock slot, got: \(stdRendered)")

        let stdSegments = MenuBarFormatter.renderSegments(config: allNewCfg, values: values)
        let standSeg = stdSegments.first(where: { $0.id == MenuBarMetricID.standlock })
        expectEqual(standSeg?.symbolName, "timer", "Pomodoro mode uses 'timer' SF Symbol in MenuBarFormatter")

        // Compact format checks
        allNewCfg.compactFormat = true
        let compactRendered = MenuBarFormatter.renderPlainText(config: allNewCfg, values: values)
        expect(compactRendered.contains("C28%"), "Compact cpuUsage renders 'C28%', got: \(compactRendered)")
        expect(compactRendered.contains("M64%"), "Compact memoryUsage renders 'M64%', got: \(compactRendered)")
        expect(compactRendered.contains("S41°"), "Compact ssdTemp renders 'S41°', got: \(compactRendered)")
        expect(compactRendered.contains("18W"), "Compact systemPower renders '18W', got: \(compactRendered)")
        expect(compactRendered.contains("1.9G"), "Compact todayTraffic renders '1.9G', got: \(compactRendered)")
        expect(compactRendered.contains("P9"), "Compact listeningPorts renders 'P9', got: \(compactRendered)")
    }

    // 31. Wave 7 — StandLock Pomodoro Mode (Switch, Play/Pause/Skip, 4-Round Cycle -> Long Break, No Idle Auto-Reset, Stats Persistence & MenuBar Text)
    static func testWave7StandLockPomodoro(tempRoot: URL) {
        let storageDir = tempRoot.appendingPathComponent("standlock_pomodoro_unit", isDirectory: true)
        MainActor.assumeIsolated {
            let mod = StandLockModule(storageDirectory: storageDir)
            mod.start()
            defer { mod.stop() }

            // Verify default Pomodoro preferences (auto-start breaks + break overlay enabled by default)
            let freshDefaults = StandLockConfig()
            expect(freshDefaults.pomodoroAutoStartBreaks, "Fresh StandLockConfig enables pomodoroAutoStartBreaks by default")
            expect(freshDefaults.pomodoroUseBreakOverlay, "Fresh StandLockConfig enables pomodoroUseBreakOverlay by default")
            expect(!freshDefaults.pomodoroAutoStartNextFocus, "Fresh StandLockConfig keeps pomodoroAutoStartNextFocus off by default")
            expectEqual(freshDefaults.pomodoroPreferencesVersion, StandLockConfig.currentPomodoroPreferencesVersion, "Fresh StandLockConfig has current pomodoroPreferencesVersion")

            // Legacy v1 JSON (no pomodoroPreferencesVersion) migrates auto-start breaks & break overlay to true once
            let legacyJSON = Data(#"{"workMode":"pomodoro","pomodoroAutoStartBreaks":false,"pomodoroUseBreakOverlay":false}"#.utf8)
            if let migrated = try? JSONDecoder().decode(StandLockConfig.self, from: legacyJSON) {
                expect(migrated.pomodoroAutoStartBreaks, "Legacy v1 config migrates pomodoroAutoStartBreaks to true")
                expect(migrated.pomodoroUseBreakOverlay, "Legacy v1 config migrates pomodoroUseBreakOverlay to true")
                expectEqual(migrated.pomodoroPreferencesVersion, StandLockConfig.currentPomodoroPreferencesVersion, "Legacy v1 config bumps pomodoroPreferencesVersion")
            } else {
                expect(false, "Failed to decode legacy v1 StandLockConfig JSON")
            }

            // v2 JSON with explicit false preserves user's manual opt-out
            let v2OptOutJSON = Data(#"{"workMode":"pomodoro","pomodoroAutoStartBreaks":false,"pomodoroUseBreakOverlay":false,"pomodoroPreferencesVersion":2}"#.utf8)
            if let v2Decoded = try? JSONDecoder().decode(StandLockConfig.self, from: v2OptOutJSON) {
                expect(!v2Decoded.pomodoroAutoStartBreaks, "v2 config preserves explicit pomodoroAutoStartBreaks == false")
                expect(!v2Decoded.pomodoroUseBreakOverlay, "v2 config preserves explicit pomodoroUseBreakOverlay == false")
            } else {
                expect(false, "Failed to decode v2 StandLockConfig JSON")
            }

            // Configure deterministic Pomodoro parameters (no sound / no full-screen overlay during unit tests)
            var cfg = mod.config
            cfg.playChimeSound = false
            cfg.pomodoroUseBreakOverlay = false
            cfg.pomodoroAutoStartBreaks = false
            cfg.pomodoroAutoStartNextFocus = false
            cfg.pomodoroFocusMinutes = 25
            cfg.pomodoroShortBreakMinutes = 5
            cfg.pomodoroLongBreakMinutes = 15
            cfg.pomodoroRoundsBeforeLongBreak = 4
            mod.config = cfg

            expectEqual(mod.config.workMode, .standLock, "StandLockModule defaults workMode to .standLock")
            expect(!mod.isPomodoroMode, "isPomodoroMode is false initially")

            // Switch to Pomodoro mode
            mod.switchWorkMode(to: .pomodoro)
            expect(mod.isPomodoroMode, "switchWorkMode(.pomodoro) activates Pomodoro mode")
            expectEqual(mod.pomodoroPhase, .focus, "Pomodoro starts in .focus phase")
            expectEqual(mod.pomodoroRunState, .idle, "Pomodoro starts in .idle waiting for manual start")
            expectEqual(mod.menuBarCountdownText, "番茄待机", "Idle Pomodoro menuBarCountdownText is '番茄待机'")

            // Manual start -> running -> advance 10s -> pause -> resume -> skip
            mod.startOrResumePomodoro()
            expectEqual(mod.pomodoroRunState, .running, "startOrResumePomodoro enters .running")
            expectEqual(mod.menuBarCountdownText, "专注 25:00", "Running focus menuBarCountdownText starts at '专注 25:00'")

            mod.advancePomodoroForTesting(seconds: 10)
            expectEqual(mod.pomodoroRemainingSeconds, 25 * 60 - 10, "advancePomodoroForTesting decrements remaining seconds accurately")
            expectEqual(mod.menuBarCountdownText, "专注 24:50", "Running focus menuBarCountdownText updates to '专注 24:50'")

            // Idle auto-credit MUST NOT reset Pomodoro countdown
            let idleTriggered = mod.evaluateIdleAutoCreditForTesting(idleSeconds: 600, screenLocked: false)
            expect(!idleTriggered, "Pomodoro mode never triggers idle auto-credit reset")
            expectEqual(mod.pomodoroRemainingSeconds, 25 * 60 - 10, "Pomodoro remaining seconds remain untouched after idle check")

            // Pause
            mod.pausePomodoro()
            expectEqual(mod.pomodoroRunState, .paused, "pausePomodoro enters .paused")
            expectEqual(mod.menuBarCountdownText, "暂停 24:50", "Paused Pomodoro menuBarCountdownText is '暂停 24:50'")

            // Skip focus -> shortBreak (awaitingNextPhase since autoStartBreaks == false) -> skip back to focus
            mod.skipPomodoroPhase()
            expectEqual(mod.pomodoroPhase, .shortBreak, "Skipping focus transitions to .shortBreak")
            expectEqual(mod.pomodoroRunState, .awaitingNextPhase, "With autoStartBreaks=false, skipped focus awaits user start")
            expectEqual(mod.menuBarCountdownText, "待短休", "Awaiting shortBreak menuBarCountdownText is '待短休'")
            expectEqual(mod.stats.todayPomodoros, 0, "Skipping focus does NOT increment todayPomodoros")

            mod.skipPomodoroPhase()
            expectEqual(mod.pomodoroPhase, .focus, "Skipping shortBreak returns to .focus")
            expectEqual(mod.pomodoroRunState, .awaitingNextPhase, "With autoStartNextFocus=false, skipped break awaits next focus")
            expectEqual(mod.menuBarCountdownText, "待专注", "Awaiting focus menuBarCountdownText is '待专注'")

            // Reset cycle and run all 4 full focus rounds -> shortBreak (x3) -> longBreak (round 4) -> reset cycle
            mod.resetPomodoroCycle()
            expectEqual(mod.pomodoroRunState, .idle, "resetPomodoroCycle returns to .idle")
            expectEqual(mod.pomodoroCompletedRoundsInCycle, 0, "resetPomodoroCycle zeroes completed rounds")

            for round in 1...4 {
                mod.startOrResumePomodoro()
                expectEqual(mod.pomodoroPhase, .focus, "Round \(round) begins in .focus")
                mod.advancePomodoroForTesting(seconds: 25 * 60)
                expectEqual(mod.stats.todayPomodoros, round, "Completing round \(round) increments todayPomodoros to \(round)")
                expectEqual(mod.pomodoroCompletedRoundsInCycle, round, "Completed rounds in cycle equals \(round)")

                if round < 4 {
                    expectEqual(mod.pomodoroPhase, .shortBreak, "Round \(round) transitions to .shortBreak")
                    expectEqual(mod.pomodoroRunState, .awaitingNextPhase, "Round \(round) waits before starting shortBreak")
                    mod.startOrResumePomodoro()
                    expectEqual(mod.menuBarCountdownText, "短休 5:00", "Running shortBreak menuBarCountdownText is '短休 5:00'")
                    mod.advancePomodoroForTesting(seconds: 5 * 60)
                    expectEqual(mod.pomodoroPhase, .focus, "Finished shortBreak transitions back to .focus")
                } else {
                    expectEqual(mod.pomodoroPhase, .longBreak, "Completing 4th focus round enters .longBreak")
                    expectEqual(mod.menuBarCountdownText, "待长休", "Awaiting longBreak menuBarCountdownText is '待长休'")
                    mod.startOrResumePomodoro()
                    expectEqual(mod.menuBarCountdownText, "长休 15:00", "Running longBreak menuBarCountdownText is '长休 15:00'")
                    mod.advancePomodoroForTesting(seconds: 15 * 60)
                    expectEqual(mod.pomodoroPhase, .focus, "Completing longBreak returns to .focus")
                    expectEqual(mod.pomodoroCompletedRoundsInCycle, 0, "Completing longBreak resets cycle round counter to 0")
                }
            }

            expectEqual(mod.stats.todayPomodoros, 4, "4 completed focus rounds yield todayPomodoros == 4")
            expectEqual(mod.stats.totalPomodoros, 4, "4 completed focus rounds yield totalPomodoros == 4")
            expectEqual(mod.stats.todayFocusSeconds, 4 * 25 * 60, "todayFocusSeconds accumulates 4 * 25min")

            // Verify JSON persistence across reload
            let reloaded = StandLockModule(storageDirectory: storageDir)
            expectEqual(reloaded.config.workMode, .pomodoro, "Reloaded StandLockModule preserves workMode == .pomodoro")
            expectEqual(reloaded.stats.todayPomodoros, 4, "Reloaded StandLockModule preserves todayPomodoros == 4")
            expectEqual(reloaded.stats.totalPomodoros, 4, "Reloaded StandLockModule preserves totalPomodoros == 4")
            expectEqual(reloaded.stats.todayFocusSeconds, 4 * 25 * 60, "Reloaded StandLockModule preserves todayFocusSeconds")
        }
    }

    // 32. Wave 7 — Fanless Mac Automatic Detection & Auto-Disable Thermal/Fan Control
    static func testWave7FanlessDeviceDetection(tempRoot: URL) {
        let model = ThermalFanModule.currentHardwareModel()
        expect(!model.isEmpty, "currentHardwareModel() returns non-empty sysctl hw.model (\(model))")

        // Known fanless models (Apple Silicon MacBook Air & 12-inch Retina MacBook)
        for fanless in ["MacBookAir10,1", "Mac14,2", "Mac14,15", "Mac15,12", "Mac15,13", "Mac16,12", "Mac16,13", "MacBook8,1", "MacBook9,1", "MacBook10,1"] {
            expect(ThermalFanModule.isKnownFanlessMacModel(fanless), "\(fanless) recognized as fanless Mac")
        }
        // Known fanned models
        for fanned in ["MacBookPro18,1", "Mac14,10", "Mac15,6", "MacBookAir9,1", "Macmini9,1", "MacStudio1,1"] {
            expect(!ThermalFanModule.isKnownFanlessMacModel(fanned), "\(fanned) recognized as fanned Mac")
        }

        // Deterministic SMC & model fallback resolution
        expect(!ThermalFanModule.detectDeviceHasPhysicalFans(smcFanCount: 0, hardwareModel: "MacBookPro18,1"), "SMC fanCount == 0 always reports fanless")
        expect(ThermalFanModule.detectDeviceHasPhysicalFans(smcFanCount: 2, hardwareModel: "Mac14,2"), "SMC fanCount == 2 always reports physical fans present")
        expect(!ThermalFanModule.detectDeviceHasPhysicalFans(smcFanCount: nil, hardwareModel: "Mac14,2"), "Fallback model Mac14,2 reports fanless")
        expect(ThermalFanModule.detectDeviceHasPhysicalFans(smcFanCount: nil, hardwareModel: "MacBookPro18,1"), "Fallback model MacBookPro18,1 reports physical fans")

        MainActor.assumeIsolated {
            let prevOverride = ThermalFanModule.hardwareFanSupportOverrideForTesting
            defer {
                ThermalFanModule.hardwareFanSupportOverrideForTesting = prevOverride
                ThermalFanModule.resetHardwareFanSupportCacheForTesting()
            }

            // Fresh ThermalFanModule defaults to .smartSilent (smart quiet mode)
            let freshThermal = ThermalFanModule(
                configURL: tempRoot.appendingPathComponent("fresh_fan_config.json"),
                scheduleConfigURL: tempRoot.appendingPathComponent("fresh_fan_schedules.json")
            )
            expectEqual(freshThermal.activeMode, .smartSilent, "Fresh ThermalFanModule defaults activeMode to .smartSilent")
            expectEqual(freshThermal.activePreset, .smartSilent, "Fresh ThermalFanModule defaults activePreset to .smartSilent")
            expectEqual(freshThermal.scheduleFallbackMode, .smartSilent, "Fresh ThermalFanModule defaults scheduleFallbackMode to .smartSilent")

            ThermalFanModule.hardwareFanSupportOverrideForTesting = false
            expect(!ThermalFanModule.deviceSupportsFanControl, "deviceSupportsFanControl respects false override")

            let cfgURL = tempRoot.appendingPathComponent("fanless_settings.json")
            let finderURL = tempRoot.appendingPathComponent("fanless_finder.json")
            let store = SettingsStore(configURL: cfgURL, finderMirrorURL: finderURL)
            store.mcpEnabled = false
            store.enabledModules.insert(KKModuleID.thermal)

            let hk = HotkeyManager()
            let mcp = MCPServer()
            let reg = ModuleRegistry(settings: store, hotkeyManager: hk, mcpServer: mcp)
            let thermal = ThermalFanModule()
            reg.register(thermal)

            reg.startAllEnabled()
            defer { reg.stopAll() }

            expect(!thermal.isRunning, "Fanless device never starts ThermalFanModule on startAllEnabled()")
            expect(!store.enabledModules.contains(KKModuleID.thermal), "Fanless device removes thermal from enabledModules on startAllEnabled()")
            expect(!reg.isModuleEnabled(KKModuleID.thermal), "isModuleEnabled(thermal) returns false on fanless device")

            // Attempt to re-enable thermal manually -> must be rejected
            reg.setModuleEnabled(KKModuleID.thermal, enabled: true)
            expect(!thermal.isRunning, "setModuleEnabled(thermal, true) refused on fanless device")
            expect(!store.enabledModules.contains(KKModuleID.thermal), "enabledModules keeps thermal excluded after manual enable attempt")

            // Right-click menu marks thermal as disabled with fanless label
            let controller = MenuBarController(
                onOpenDashboard: { _ in },
                onOpenMenuBarSettings: {},
                onToggleClipboardPanel: {},
                onQuit: {}
            )
            let menu = controller.buildRightClickMenu()
            if let thermalItem = menu.items.first(where: { ($0.representedObject as? String) == KKModuleID.thermal }) {
                expectEqual(thermalItem.state, .off, "Fanless right-click menu item state is .off")
                expect(!thermalItem.isEnabled, "Fanless right-click menu item is disabled")
                expect(thermalItem.title.contains("无风扇"), "Fanless right-click menu item displays fanless label, got: \(thermalItem.title)")
            } else {
                expect(false, "Could not find thermal item in right-click menu")
            }

            // Flip override back to true -> deviceSupportsFanControl becomes true
            ThermalFanModule.hardwareFanSupportOverrideForTesting = true
            expect(ThermalFanModule.deviceSupportsFanControl, "deviceSupportsFanControl respects true override")
        }
    }

    static func testRestPresentation() {
        MainActor.assumeIsolated {
            var cfg = StandLockConfig(enforcementMode: .confirm)
            func scene(_ remaining: Int, phase: PomodoroPhase? = nil, planned: Int = 120) -> RestPresentation {
                RestPresentation(config: cfg, phase: phase, remaining: remaining, planned: planned)
            }
            expectEqual(scene(120).progress, 0, "Fresh break has an empty progress ring")
            expectEqual(scene(60).progress, 0.5, "Halfway through a two-minute break")
            expectEqual(scene(-1).progress, 1, "Overdue timer clamps at one")
            expectEqual(scene(121).progress, 0, "Time over duration clamps at zero")
            expectEqual(scene(0, planned: 0).total, 1, "Guard against zero division")
            cfg.breakDurationSeconds = 300
            expectEqual(scene(60).progress, 0.5, "Next duration change leaves the current dial intact")
            expect(!scene(30).canSkip, "Confirm still requires the hold or the phrase")
            cfg.enforcementMode = .strict
            expect(!scene(30).canSkip, "Strict mode has no regular skip")
            expect(scene(30, phase: .shortBreak).canSkip, "Short Pomodoro uses its own exit rule")
            expect(scene(30, phase: .longBreak).canSkip, "Long Pomodoro uses its own exit rule")
            expectEqual(scene(150, phase: .shortBreak).progress, 0.5, "Five-minute Pomodoro break")
            expectEqual(scene(450, phase: .longBreak).progress, 0.5, "Fifteen-minute Pomodoro break")
            cfg.pomodoroTaskLabel = "  示例任务  "
            expectEqual(scene(10, phase: .longBreak).message, "示例任务", "Pomodoro shows its task")
            cfg.enforcementMode = .gentle
            expect(scene(30).canSkip, "Gentle mode keeps its ordinary skip")
            cfg.customBreakMessage = "  "
            expectEqual(scene(30).message, "", "Whitespace leaves no extra label")
            let phrase = StandLockConfig.defaultConfirmationPhrase
            func check(_ typed: String) -> StandLockModule.ConfirmationMatchResult {
                StandLockModule.evaluateConfirmationInput(typed, target: phrase)
            }
            expectEqual(check("").hint, "0 / 23 字", "Empty field shows the target length")
            expectEqual(check("我确认现有").hint, "第 5 字应为「在」", "Identify first wrong character")
            expectEqual(check(phrase + "字").hint, "多输入了 1 字", "Extra input cannot appear complete")
            expect(!check(phrase + "字").isExactMatch, "No acceptance with surplus characters")
            expect(!check(phrase).hasError, "Exact match has no warning")
            expectEqual(LeaderGridLayout.height(for: 0), 0, "No leader items")
            expectEqual(LeaderGridLayout.height(for: 1), LeaderGridLayout.rowHeight, "A single row is compact")
            expectEqual(LeaderGridLayout.height(for: 3), 84, "Odd item count still shows the last row")
            expectEqual(LeaderGridLayout.height(for: 36), 360, "Large groups leave space for header and footer")
        }
    }

    // 33. Wave 8 — StandLock Confirmation Phrase Chinese IME Multi-Char Commits & Strict Anti-Paste
    static func testWave8StandLockIMEConfirmationAndAntiPaste() {
        MainActor.assumeIsolated {
            let target = StandLockConfig.defaultConfirmationPhrase
            expectEqual(target.count, 23, "Default confirmation phrase has 23 Chinese characters")

            let editor = StandLockNoPasteFieldEditor()
            var liveEvents: [String] = []
            editor.onLiveTextChanged = { liveEvents.append($0) }

            // Multi-character Chinese IME commits (2–10 chars inserted at once, simulating WeType/Pinyin)
            let imeChunks = ["我确认现在", "有紧急事项必须", "立即处理", "稍后会补足休息"]
            for chunk in imeChunks {
                let endRange = NSRange(location: (editor.string as NSString).length, length: 0)
                editor.insertText(chunk, replacementRange: endRange)
            }
            expectEqual(editor.string, target, "StandLockNoPasteFieldEditor accepts multi-char Chinese IME commits intact")
            expectEqual(liveEvents.last, target, "onLiveTextChanged receives live full 23-char string on IME commit")

            let fullResult = StandLockModule.evaluateConfirmationInput(editor.string, target: target)
            expectEqual(fullResult.matchedPrefixCount, 23, "Full 23-char Chinese IME commit matches all 23 chars")
            expectEqual(fullResult.targetCount, 23, "Confirmation target count is 23")
            expect(fullResult.isExactMatch, "Full 23-char Chinese IME commit enables skip (isExactMatch == true)")
            expect(fullResult.firstMismatchCharacter == nil, "Exact match has no mismatch character")

            // Mid-string insertion & internal IME accidental spaces / zero-width chars still match accurately
            let withSpacesAndZWS = "我确认现在 有紧急事项\u{200B}必须立即处理 稍后会补足休息"
            let normalizedResult = StandLockModule.evaluateConfirmationInput(withSpacesAndZWS, target: target)
            expect(normalizedResult.isExactMatch, "Accidental internal spaces and zero-width chars in CJK IME input still exact-match")
            expectEqual(normalizedResult.matchedPrefixCount, 23, "Normalized CJK phrase matches 23/23")

            // Mid-string cursor fix: insert missing phrase in the middle of existing text
            editor.string = "我确认现在必须立即处理稍后会补足休息"
            let partial = StandLockModule.evaluateConfirmationInput(editor.string, target: target)
            expect(!partial.isExactMatch, "Incomplete phrase does not enable skip")
            expectEqual(partial.matchedPrefixCount, 5, "Prefix matches first 5 chars before gap")
            expectEqual(partial.firstMismatchCharacter, Character("有"), "First mismatch char identifies expected '有'")
            editor.insertText("有紧急事项", replacementRange: NSRange(location: 5, length: 0))
            let repaired = StandLockModule.evaluateConfirmationInput(editor.string, target: target)
            expect(repaired.isExactMatch, "Mid-string multi-char IME insertion repairs phrase to exact 23/23 match")

            // Real clipboard paste MUST remain strictly blocked!
            editor.string = ""
            let pb = NSPasteboard.general
            let savedClipboard = pb.string(forType: .string)
            defer {
                pb.clearContents()
                if let savedClipboard {
                    pb.setString(savedClipboard, forType: .string)
                }
            }
            pb.clearContents()
            pb.setString(target, forType: .string)

            editor.paste(nil)
            expectEqual(editor.string, "", "paste(_:) is strictly blocked")
            editor.pasteAsPlainText(nil)
            expectEqual(editor.string, "", "pasteAsPlainText(_:) is strictly blocked")
            editor.pasteAsRichText(nil)
            expectEqual(editor.string, "", "pasteAsRichText(_:) is strictly blocked")
            expect(!editor.readSelection(from: pb, type: .string), "readSelection(from:type:) returns false")
            expect(!editor.readSelection(from: pb), "readSelection(from:) returns false")
            expectEqual(editor.string, "", "readSelection leaves editor empty")

            let pasteItem = NSMenuItem(title: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
            let pastePlainItem = NSMenuItem(title: "Paste Plain", action: #selector(NSTextView.pasteAsPlainText(_:)), keyEquivalent: "")
            let pasteRichItem = NSMenuItem(title: "Paste Rich", action: #selector(NSTextView.pasteAsRichText(_:)), keyEquivalent: "")
            expect(!editor.validateUserInterfaceItem(pasteItem), "validateUserInterfaceItem disables paste(_:)")
            expect(!editor.validateUserInterfaceItem(pastePlainItem), "validateUserInterfaceItem disables pasteAsPlainText(_:)")
            expect(!editor.validateUserInterfaceItem(pasteRichItem), "validateUserInterfaceItem disables pasteAsRichText(_:)")
        }
    }

    // 34. Wave 8 — StandLock Repeated togglePause / startBreakNow / resetTimer Cycles Never Get Stuck
    static func testWave8StandLockRepeatedControlsAndBreakCycles(tempRoot: URL) {
        let storageDir = tempRoot.appendingPathComponent("standlock_controls_cycles", isDirectory: true)
        MainActor.assumeIsolated {
            let mod = StandLockModule(storageDirectory: storageDir)
            var cfg = mod.config
            cfg.playChimeSound = false
            cfg.workMode = .standLock
            cfg.workIntervalMinutes = 45
            cfg.breakDurationSeconds = 120
            mod.config = cfg

            mod.start()
            defer {
                if mod.isBreakActive {
                    mod.endBreakEarly(skipped: true)
                }
                mod.stop()
            }

            // Repeated pause/resume cycles (10 toggles) never drift or emit layout-jumping lastStatusNote
            for cycle in 1...5 {
                mod.togglePause()
                expect(mod.isPaused, "Cycle \(cycle): togglePause enters paused state")
                expect(mod.isRunning, "Cycle \(cycle): module remains running while paused")
                expect(!mod.isBreakActive, "Cycle \(cycle): isBreakActive stays false while paused")
                expect(mod.lastStatusNote == nil, "Cycle \(cycle): pause keeps lastStatusNote nil (no vertical banner jump)")

                mod.togglePause()
                expect(!mod.isPaused, "Cycle \(cycle): second togglePause resumes cleanly")
                expect(mod.isRunning, "Cycle \(cycle): module remains running after resume")
                expect(mod.lastStatusNote == nil, "Cycle \(cycle): resume keeps lastStatusNote nil")
            }

            // While paused + call-deferred after a snooze, resetTimer() clears pause & call deferral and restores countdown
            mod.snooze(minutes: 5)
            expectEqual(mod.secondsUntilNextBreak, 5 * 60, "snooze(5) lowers secondsUntilNextBreak to 300s")
            mod.togglePause()
            mod.setCallDeferralForTesting(active: true)
            mod.resetTimer()
            expect(!mod.isPaused, "resetTimer() clears isPaused")
            expect(!mod.isDeferredByCall, "resetTimer() clears isDeferredByCall")
            expect(!mod.isBreakActive, "resetTimer() keeps isBreakActive false")
            expectEqual(mod.secondsUntilNextBreak, 45 * 60, "resetTimer() restores full workIntervalSeconds")
            expect(mod.lastStatusNote == nil, "resetTimer() leaves lastStatusNote nil")

            // Repeated startBreakNow() while paused -> endBreakEarly / resetTimer cycles never jam controls
            for round in 1...3 {
                mod.togglePause()
                expect(mod.isPaused, "Round \(round): paused before startBreakNow")

                mod.startBreakNow()
                expect(mod.isBreakActive, "Round \(round): startBreakNow() activates break even from paused state")
                expect(!mod.isPaused, "Round \(round): startBreakNow() clears isPaused")
                expectEqual(mod.breakRemainingSeconds, 120, "Round \(round): breakRemainingSeconds initialized to 120s")

                // togglePause() is ignored during active break and does not corrupt isPaused
                mod.togglePause()
                expect(!mod.isPaused, "Round \(round): togglePause during active break does not latch isPaused")

                if round == 2 {
                    // Test resetTimer() aborting an active break cleanly
                    mod.resetTimer()
                    expect(!mod.isBreakActive, "Round \(round): resetTimer() exits active break cleanly")
                    expectEqual(mod.breakRemainingSeconds, 0, "Round \(round): resetTimer() zeroes breakRemainingSeconds")
                } else {
                    mod.endBreakEarly(skipped: true)
                    expect(!mod.isBreakActive, "Round \(round): endBreakEarly exits active break cleanly")
                    expectEqual(mod.breakRemainingSeconds, 0, "Round \(round): endBreakEarly zeroes breakRemainingSeconds")
                }

                // Controls immediately remain responsive after break ends
                mod.togglePause()
                expect(mod.isPaused, "Round \(round): togglePause responsive immediately after break ends")
                mod.togglePause()
                expect(!mod.isPaused, "Round \(round): resume responsive immediately after break ends")
            }

            // Calling startBreakNow() while in Pomodoro mode transitions cleanly to StandLock & starts break
            mod.switchWorkMode(to: .pomodoro)
            expect(mod.isPomodoroMode, "Switched to Pomodoro before startBreakNow test")
            mod.startBreakNow()
            expectEqual(mod.config.workMode, .standLock, "startBreakNow() switches back to .standLock from Pomodoro")
            expect(mod.isBreakActive, "startBreakNow() starts break after switching from Pomodoro")
            mod.endBreakEarly(skipped: true)
            expect(!mod.isBreakActive, "Break ended cleanly after Pomodoro->StandLock startBreakNow")
        }
    }

    // 35. Wave 8 — MenuBar StandLock <-> Pomodoro Mode Switching & Formatting Consistency
    static func testWave8MenuBarStandLockPomodoroModeSwitching(tempRoot: URL) {
        let storageDir = tempRoot.appendingPathComponent("menubar_standlock_switch", isDirectory: true)
        MainActor.assumeIsolated {
            let mod = StandLockModule(storageDirectory: storageDir)
            var cfg = mod.config
            cfg.playChimeSound = false
            cfg.pomodoroUseBreakOverlay = false
            cfg.pomodoroFocusMinutes = 25
            cfg.workIntervalMinutes = 45
            mod.config = cfg

            mod.start()
            defer { mod.stop() }

            let mbCfg = MenuBarConfig(
                items: MenuBarConfig.defaultItems(enabledSet: [MenuBarMetricID.standlock]),
                showIconsInMetrics: true
            )

            // Initial StandLock mode state & MenuBar segment icon
            expectEqual(mod.config.workMode, .standLock, "Starts in .standLock mode")
            expect(!mod.isPomodoroMode, "isPomodoroMode is false in .standLock")
            let standValues = MenuBarMetricValues(
                standLockCountdownText: mod.menuBarCountdownText,
                standLockIsPomodoro: mod.isPomodoroMode
            )
            let standSeg = MenuBarFormatter.renderSegments(config: mbCfg, values: standValues).first
            expectEqual(standSeg?.symbolName, "figure.stand", "StandLock mode renders figure.stand icon in MenuBar")

            // Switch to Pomodoro (same call MenuBarStandLockSection's KKSegmentedControl triggers)
            mod.switchWorkMode(to: .pomodoro)
            expectEqual(mod.config.workMode, .pomodoro, "MenuBar switchWorkMode(.pomodoro) updates workMode")
            expect(mod.isPomodoroMode, "isPomodoroMode becomes true")
            expectEqual(mod.pomodoroRunState, .idle, "Pomodoro starts idle")
            expectEqual(mod.menuBarCountdownText, "番茄待机", "Idle Pomodoro countdown text is '番茄待机'")

            // Toggle Pomodoro start & pause from MenuBar action
            mod.togglePomodoroPlayPause()
            expectEqual(mod.pomodoroRunState, .running, "togglePomodoroPlayPause starts Pomodoro")
            let pomoValues = MenuBarMetricValues(
                standLockCountdownText: mod.menuBarCountdownText,
                standLockIsPomodoro: mod.isPomodoroMode
            )
            let pomoSeg = MenuBarFormatter.renderSegments(config: mbCfg, values: pomoValues).first
            expectEqual(pomoSeg?.symbolName, "timer", "Pomodoro mode renders timer icon in MenuBar")
            expect(pomoSeg?.text.contains("专注 25:00") == true, "Pomodoro running text shows '专注 25:00', got: \(pomoSeg?.text ?? "nil")")

            mod.togglePomodoroPlayPause()
            expectEqual(mod.pomodoroRunState, .paused, "Second togglePomodoroPlayPause pauses Pomodoro")

            // Switch back to StandLock while Pomodoro is paused -> StandLock remains clean and responsive
            mod.switchWorkMode(to: .standLock)
            expectEqual(mod.config.workMode, .standLock, "Switching back to .standLock succeeds")
            expect(!mod.isPomodoroMode, "isPomodoroMode becomes false again")
            expect(!mod.isBreakActive, "No stale break active after mode switch")
            mod.togglePause()
            expect(mod.isPaused, "StandLock pause works cleanly after returning from Pomodoro")
            mod.togglePause()
            expect(!mod.isPaused, "StandLock resume works cleanly after returning from Pomodoro")

            // Switch to Pomodoro again -> reset & skip still operate cleanly
            mod.switchWorkMode(to: .pomodoro)
            mod.skipPomodoroPhase()
            expectEqual(mod.pomodoroPhase, .shortBreak, "Pomodoro skip works cleanly after mode round-trip")
            mod.resetPomodoroCycle()
            expectEqual(mod.pomodoroPhase, .focus, "Pomodoro reset returns to focus")
            expectEqual(mod.pomodoroRunState, .idle, "Pomodoro reset returns to idle")
        }
    }

    // 36. Wave 9 — Security & Reliability Audit Hardening Regressions
    static func testWave9AuditHardeningRegressions(tempRoot: URL) {
        // 1) AppUpdater: rejects empty/invalid sha256, rejects non-GitHub downloadURL, sanitizes traversal assetName, cancel resets state
        let validHash = "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"
        let validURL = "https://github.com/intelKANG/kkTools/releases/download/v1.9.0/kkTools-v1.9.0-arm64.dmg"

        let emptyShaManifest = """
        {"version":"1.9.0","build":190,"tag":"v1.9.0","publishedAt":"","minMacOS":"14.0","assetName":"kkTools.dmg","downloadURL":"\(validURL)","sha256":"","sizeBytes":100,"releaseNotes":""}
        """
        expect(AppUpdater.parseManifestData(Data(emptyShaManifest.utf8), isGitHubAPI: false) == nil, "AppUpdater rejects manifest with empty sha256")

        let invalidShaManifest = """
        {"version":"1.9.0","build":190,"tag":"v1.9.0","publishedAt":"","minMacOS":"14.0","assetName":"kkTools.dmg","downloadURL":"\(validURL)","sha256":"not-a-valid-sha256","sizeBytes":100,"releaseNotes":""}
        """
        expect(AppUpdater.parseManifestData(Data(invalidShaManifest.utf8), isGitHubAPI: false) == nil, "AppUpdater rejects manifest with invalid sha256")

        let evilURLManifest = """
        {"version":"1.9.0","build":190,"tag":"v1.9.0","publishedAt":"","minMacOS":"14.0","assetName":"kkTools.dmg","downloadURL":"https://evil.example/kkTools.dmg","sha256":"\(validHash)","sizeBytes":100,"releaseNotes":""}
        """
        expect(AppUpdater.parseManifestData(Data(evilURLManifest.utf8), isGitHubAPI: false) == nil, "AppUpdater rejects manifest with non-GitHub downloadURL")
        expect(!AppUpdater.isAllowedDownloadURL("https://github.com/other/repo/releases/download/v1.0/app.dmg"), "AppUpdater rejects other GitHub repo URL")
        expect(!AppUpdater.isAllowedDownloadURL("http://github.com/intelKANG/kkTools/releases/download/v1.0/app.dmg"), "AppUpdater rejects non-HTTPS GitHub URL")
        expect(AppUpdater.isAllowedDownloadURL(validURL), "AppUpdater accepts official HTTPS GitHub release URL")

        let traversalURL = URL(string: "https://github.com/intelKANG/kkTools/releases/download/v1.9.0/..%2F..%2Fevil.dmg")!
        expectEqual(AppUpdater.validatedArchiveFilename(for: traversalURL), "update.dmg", "AppUpdater maps archive filename to fixed update.dmg ignoring traversal")
        expect(AppUpdater.validatedArchiveFilename(for: URL(string: "https://github.com/intelKANG/kkTools/releases/download/v1.9.0/payload.sh")!) == nil, "AppUpdater rejects non-dmg/zip archive extension")

        MainActor.assumeIsolated {
            let updater = AppUpdater()
            updater.checkForUpdates(manual: true)
            updater.handleAutoUpdateToggleChanged(enabled: false)
            if case .idle = updater.state {
                expect(true, "AppUpdater cancel via handleAutoUpdateToggleChanged(false) resets state cleanly to .idle")
            } else {
                expect(false, "AppUpdater cancel should reset state to .idle, got \(updater.state)")
            }
        }

        // 2) MCPServer: rejects Origin (403) & non-loopback Host (403), no wildcard CORS, rejects oversized JSON-RPC batch (> 64)
        let originReq = MCPServer.HTTPRequest(
            method: "POST",
            path: "/mcp",
            queryItems: [:],
            headers: ["host": "127.0.0.1:18220", "origin": "https://evil.example"],
            body: Data()
        )
        expectEqual(MCPServer.validateRequestOriginAndHost(originReq)?.status, "403 Forbidden", "MCPServer rejects Origin header with 403 Forbidden")

        let badHostReq = MCPServer.HTTPRequest(
            method: "GET",
            path: "/health",
            queryItems: [:],
            headers: ["host": "evil.example:18220"],
            body: Data()
        )
        expectEqual(MCPServer.validateRequestOriginAndHost(badHostReq)?.status, "403 Forbidden", "MCPServer rejects non-loopback Host header with 403 Forbidden")

        let goodReq = MCPServer.HTTPRequest(
            method: "GET",
            path: "/health",
            queryItems: [:],
            headers: ["host": "127.0.0.1:18220"],
            body: Data()
        )
        expect(MCPServer.validateRequestOriginAndHost(goodReq) == nil, "MCPServer allows loopback Host with no Origin")
        expect(MCPServer.isAllowedLoopbackHost("localhost:18220") && MCPServer.isAllowedLoopbackHost("[::1]:18220"), "MCPServer allows localhost and [::1]")
        expect(!MCPServer.isAllowedLoopbackHost("192.168.1.50:18220"), "MCPServer rejects LAN IP Host")

        func sendRawLoopbackHTTP(port: UInt16, rawRequest: String) -> String {
            let fd = Darwin.socket(AF_INET, SOCK_STREAM, 0)
            guard fd >= 0 else { return "" }
            defer { Darwin.close(fd) }
            var tv = timeval(tv_sec: 2, tv_usec: 0)
            setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
            setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))

            var addr = sockaddr_in()
            addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            addr.sin_family = sa_family_t(AF_INET)
            addr.sin_port = port.bigEndian
            addr.sin_addr.s_addr = inet_addr("127.0.0.1")

            let connected = withUnsafePointer(to: &addr) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
            guard connected == 0 else { return "" }

            let reqBytes = Array(rawRequest.utf8)
            _ = reqBytes.withUnsafeBytes { ptr in
                Darwin.send(fd, ptr.baseAddress, ptr.count, 0)
            }
            var responseData = Data()
            var buf = [UInt8](repeating: 0, count: 4096)
            while true {
                let n = Darwin.recv(fd, &buf, buf.count, 0)
                if n > 0 {
                    responseData.append(buf, count: n)
                } else {
                    break
                }
            }
            return String(data: responseData, encoding: .utf8) ?? ""
        }

        let testPort: UInt16 = 18297
        let liveMCP = MainActor.assumeIsolated { () -> MCPServer in
            let srv = MCPServer()
            srv.start(port: Int(testPort))
            return srv
        }
        defer {
            MainActor.assumeIsolated { liveMCP.stop() }
        }
        Thread.sleep(forTimeInterval: 0.15)

        let healthResp = sendRawLoopbackHTTP(
            port: testPort,
            rawRequest: "GET /health HTTP/1.1\r\nHost: 127.0.0.1:\(testPort)\r\nConnection: close\r\n\r\n"
        )
        expect(healthResp.contains("200 OK"), "Live MCPServer /health returns 200 OK")
        expect(!healthResp.lowercased().contains("access-control-allow-origin"), "Live MCPServer omits wildcard Access-Control-Allow-Origin header")

        let originResp = sendRawLoopbackHTTP(
            port: testPort,
            rawRequest: "POST /mcp HTTP/1.1\r\nHost: 127.0.0.1:\(testPort)\r\nOrigin: https://evil.example\r\nContent-Type: application/json\r\nContent-Length: 2\r\nConnection: close\r\n\r\n{}"
        )
        expect(originResp.contains("403 Forbidden"), "Live MCPServer rejects Origin header over HTTP with 403 Forbidden")

        let badHostResp = sendRawLoopbackHTTP(
            port: testPort,
            rawRequest: "GET /health HTTP/1.1\r\nHost: evil.example:\(testPort)\r\nConnection: close\r\n\r\n"
        )
        expect(badHostResp.contains("403 Forbidden"), "Live MCPServer rejects non-loopback Host header over HTTP with 403 Forbidden")

        let oversizedItems = Array(repeating: #"{"jsonrpc":"2.0","id":1,"method":"tools/list"}"#, count: MCPServer.maxBatchSize + 1)
        let oversizedBody = "[\(oversizedItems.joined(separator: ","))]"
        let batchResp = sendRawLoopbackHTTP(
            port: testPort,
            rawRequest: "POST /mcp HTTP/1.1\r\nHost: 127.0.0.1:\(testPort)\r\nContent-Type: application/json\r\nContent-Length: \(oversizedBody.utf8.count)\r\nConnection: close\r\n\r\n\(oversizedBody)"
        )
        expect(batchResp.contains("400 Bad Request") && batchResp.contains("exceeds limit"), "Live MCPServer rejects oversized JSON-RPC batch (> \(MCPServer.maxBatchSize))")

        // 3) FinderActionsModule & ModuleRegistry: traversal rejection, self-overwrite preservation, disabled module URL blocking
        MainActor.assumeIsolated {
            let prevTemplatesDir = SettingsStore.shared.customTemplatesDir
            let secTemplatesDir = tempRoot.appendingPathComponent("finder_sec_templates", isDirectory: true)
            let secWorkDir = tempRoot.appendingPathComponent("finder_sec_work", isDirectory: true)
            try? FileManager.default.createDirectory(at: secTemplatesDir, withIntermediateDirectories: true)
            try? FileManager.default.createDirectory(at: secWorkDir, withIntermediateDirectories: true)
            SettingsStore.shared.customTemplatesDir = secTemplatesDir.path
            defer { SettingsStore.shared.customTemplatesDir = prevTemplatesDir }

            let finderMod = FinderActionsModule()
            var templateTraversalBlocked = false
            do {
                _ = try finderMod.createNewFile(in: secWorkDir.path, template: "../outside.txt", revealInFinder: false)
            } catch {
                templateTraversalBlocked = true
            }
            expect(templateTraversalBlocked, "FinderActionsModule.createNewFile rejects ../ traversal in template")

            var customFilenameTraversalBlocked = false
            do {
                _ = try finderMod.createNewFile(in: secWorkDir.path, template: "Text.txt", customFilename: "../escape.txt", revealInFinder: false)
            } catch {
                customFilenameTraversalBlocked = true
            }
            expect(customFilenameTraversalBlocked, "FinderActionsModule.createNewFile rejects ../ traversal in customFilename")

            var deleteTraversalBlocked = false
            do {
                try finderMod.deleteTemplate(named: "../outside.txt")
            } catch {
                deleteTraversalBlocked = true
            }
            expect(deleteTraversalBlocked, "FinderActionsModule.deleteTemplate rejects ../ traversal")

            let selfFile = secTemplatesDir.appendingPathComponent("SelfKeep.txt")
            try? "keep-me-intact".write(to: selfFile, atomically: true, encoding: .utf8)
            do {
                try finderMod.addCustomTemplate(from: selfFile)
                let stillThere = (try? String(contentsOf: selfFile, encoding: .utf8)) == "keep-me-intact"
                expect(stillThere, "FinderActionsModule.addCustomTemplate self-overwrite preserves existing file intact")
            } catch {
                expect(false, "FinderActionsModule.addCustomTemplate self-overwrite threw unexpected error: \(error)")
            }

            // ModuleRegistry.handleURL blocks disabled modules
            let regCfgURL = tempRoot.appendingPathComponent("reg_disabled_settings.json")
            let regFinderURL = tempRoot.appendingPathComponent("reg_disabled_finder.json")
            let regStore = SettingsStore(configURL: regCfgURL, finderMirrorURL: regFinderURL)
            regStore.mcpEnabled = false
            regStore.enabledModules.remove(KKModuleID.menubarHider)
            let reg = ModuleRegistry(settings: regStore, hotkeyManager: HotkeyManager(), mcpServer: MCPServer())
            let hider = MenuBarHiderModule(storageDirectory: tempRoot.appendingPathComponent("reg_hider", isDirectory: true))
            hider.bypassSystemStatusBarForTesting = true
            reg.register(hider)
            let handledDisabled = reg.handleURL(URL(string: "kktools://menubar-hider/collapse")!)
            expect(!handledDisabled, "ModuleRegistry.handleURL blocks disabled module")
            expect(!hider.isRunning, "ModuleRegistry.handleURL does not auto-start disabled module")
        }

        // 4) Database: empty Data() binds as non-null empty blob, string with \0 preserves full length
        do {
            let db = try Database(path: tempRoot.appendingPathComponent("wave9_db.sqlite").path)
            try db.executeRaw("CREATE TABLE kv_sec (id INTEGER PRIMARY KEY, b BLOB, s TEXT);")
            let embeddedNul = "abc\0def"
            _ = try db.execute("INSERT INTO kv_sec (id, b, s) VALUES (?, ?, ?);", params: [1, Data(), embeddedNul])
            if let row = try db.queryOne("SELECT typeof(b) AS bt, length(b) AS bl, b, length(CAST(s AS BLOB)) AS sl, s FROM kv_sec WHERE id = 1;") {
                expectEqual(row.string("bt"), "blob", "Database binds empty Data() as non-null SQLite blob")
                expectEqual(row.int("bl"), 0, "Database empty Data() blob has length 0")
                expectEqual(row.data("b"), Data(), "Database reads back empty Data() as non-nil empty Data")
                expectEqual(row.int("sl"), 7, "Database preserves full UTF-8 byte length across embedded NUL")
                expectEqual(row.string("s"), embeddedNul, "Database round-trips string containing embedded NUL intact")
            } else {
                expect(false, "Database queryOne returned nil for wave9_db test row")
            }
        } catch {
            expect(false, "Database Wave 9 test threw error: \(error)")
        }

        // 5) HotkeyManager: out-of-range keyCode > UInt16.max does not crash
        let overKeyName = HotkeyManager.keyName(for: UInt32(UInt16.max) + 1)
        let maxKeyFormatted = HotkeyManager.format(keyCode: UInt32.max, modifiers: KKModifiers.command)
        expect(!overKeyName.isEmpty, "HotkeyManager.keyName handles keyCode > UInt16.max without crash (\(overKeyName))")
        expect(!maxKeyFormatted.isEmpty, "HotkeyManager.format handles UInt32.max keyCode without crash (\(maxKeyFormatted))")

        // 6) NetPortsModule: port_kill rejects out-of-range 64-bit PID and refuses non-listening PID
        MainActor.assumeIsolated {
            let netMod = NetPortsModule()
            if let killTool = netMod.mcpTools.first(where: { $0.name == "port_kill" }) {
                var done1 = false
                var outOfRangeCode: Int?
                Task { @MainActor in
                    do {
                        _ = try await killTool.handler(["pid": Int(Int32.max) + 100])
                    } catch let err as KKError {
                        outOfRangeCode = err.code
                    } catch {
                        outOfRangeCode = -1
                    }
                    done1 = true
                }
                let deadline1 = Date().addingTimeInterval(5.0)
                while !done1 && Date() < deadline1 {
                    RunLoop.main.run(until: Date().addingTimeInterval(0.02))
                }
                expectEqual(outOfRangeCode, -32602, "NetPortsModule port_kill rejects out-of-range 64-bit PID with -32602")

                var done2 = false
                var refusedNonListening = false
                Task { @MainActor in
                    do {
                        _ = try await killTool.handler(["pid": 999_999])
                    } catch {
                        refusedNonListening = true
                    }
                    done2 = true
                }
                let deadline2 = Date().addingTimeInterval(8.0)
                while !done2 && Date() < deadline2 {
                    RunLoop.main.run(until: Date().addingTimeInterval(0.02))
                }
                expect(refusedNonListening, "NetPortsModule port_kill refuses non-listening PID")
            } else {
                expect(false, "NetPortsModule missing port_kill MCP tool")
            }
        }

        // 7) HUDToast: rapid back-to-back show() during fade-out does not kill the new toast
        MainActor.assumeIsolated {
            _ = NSApplication.shared
            HUDToast.shared.show("Toast 1", duration: 5.0)
            HUDToast.shared.dismiss() // begins 0.18s fade-out animation
            HUDToast.shared.show("Toast 2", duration: 5.0) // supersedes fade-out
            RunLoop.main.run(until: Date().addingTimeInterval(0.32))
            expect(HUDToast.shared.isVisible, "HUDToast rapid show() during fade-out keeps new toast visible")
            HUDToast.shared.dismiss()
            RunLoop.main.run(until: Date().addingTimeInterval(0.28))
        }

        // 8) AppDelegate: resolveNavigationRoute maps short tab=menubar / tab=mcp / tab=hotkeys
        MainActor.assumeIsolated {
            let rMenuBar = AppDelegate.resolveNavigationRoute(tabRaw: "menubar", subtabRaw: nil)
            expectEqual(rMenuBar.section, .menubarHider, "AppDelegate.resolveNavigationRoute maps tab=menubar -> .menubarHider")

            let rMCP = AppDelegate.resolveNavigationRoute(tabRaw: "mcp", subtabRaw: nil)
            expectEqual(rMCP.section, .aiMCP, "AppDelegate.resolveNavigationRoute maps tab=mcp -> .aiMCP")

            let rHotkeys = AppDelegate.resolveNavigationRoute(tabRaw: "hotkeys", subtabRaw: nil)
            expectEqual(rHotkeys.section, .quickShortcuts, "AppDelegate.resolveNavigationRoute maps tab=hotkeys -> .quickShortcuts")
            expectEqual(rHotkeys.quickShortcutsTab, .globalHotkeys, "AppDelegate.resolveNavigationRoute maps tab=hotkeys -> .globalHotkeys subtab")
        }
    }
}
