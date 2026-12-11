import AppKit
import SwiftUI

public struct StandLockView: View {
    @ObservedObject private var module: StandLockModule
    @ObservedObject private var settings = SettingsStore.shared
    @State private var calendarPermissionDenied = false

    private static let hourOptions: [Int] = Array(0..<24)
    private static let minuteOptions: [Int] = [0, 15, 30, 45]
    private static let postCallGraceOptions: [Int] = [0, 1, 2, 3, 5]
    private static let preBreakNoticeOptions: [Int] = [15, 30, 60]

    public init(module: StandLockModule) {
        self.module = module
    }

    public var body: some View {
        KKFloatingPageShell("久坐提醒") {
            statusBadge

            KKHelpPopoverButton(
                title: "久坐提醒",
                tips: [
                    "定时弹出全屏或轻量休息提示，帮助规律起身活动。",
                    "离座或锁屏时间达到单次休息时长时，会自动计为完成并重置下一轮倒计时。",
                    "开启通话或日历会议推迟后，会议进行期间不会打断当前操作。"
                ],
                helpText: "查看使用说明",
                width: 300
            )
        } content: {
            KKModuleDisabledBanner(moduleId: module.id, moduleName: module.name)
            countdownHeroCard
            statsKPIStrip
            presetsAndScheduleCard
            smartDeferralCard
            exercisePreviewCard
        }
    }

    // MARK: - Live Status Badge

    private var statusBadge: some View {
        Group {
            if !module.isRunning {
                KKStateBadge("已停用", tone: .neutral, showDot: false)
            } else if module.isBreakActive {
                KKStateBadge("休息中", tone: .accent, showDot: true)
            } else if module.isPaused {
                KKStateBadge("已暂停", tone: .warning, showDot: true)
            } else if module.isDeferredByCall {
                KKStateBadge("通话推迟", tone: .warning, showDot: true)
            } else if module.isOutsideScheduleWindow {
                KKStateBadge("非工作时段", tone: .neutral, showDot: false)
            } else {
                KKStateBadge("计时中", tone: .success, showDot: true)
            }
        }
    }

    // MARK: - 1. Live Countdown Hero

    private var countdownHeroCard: some View {
        let totalSecs = max(1, module.isBreakActive ? module.config.breakDurationSeconds : module.config.workIntervalSeconds)
        let remainingSecs = module.isBreakActive ? module.breakRemainingSeconds : module.secondsUntilNextBreak
        let progress = min(1.0, max(0.0, 1.0 - Double(remainingSecs) / Double(totalSecs)))

        return KKPlatter(padding: KKSpace.md) {
            VStack(alignment: .leading, spacing: KKSpace.md) {
                HStack(alignment: .center, spacing: KKSpace.lg) {
                    VStack(alignment: .leading, spacing: KKSpace.xs) {
                        Text(heroHeadline)
                            .font(KKFont.metaMedium)
                            .foregroundStyle(KKTheme.textSecondary)

                        HStack(alignment: .firstTextBaseline, spacing: KKSpace.sm) {
                            Text(KKFormat.countdown(remainingSecs))
                                .font(.system(size: 32, weight: .semibold, design: .rounded).monospacedDigit())
                                .foregroundStyle(module.isBreakActive ? KKTheme.accent : KKTheme.textPrimary)
                                .lineLimit(1)

                            Text(heroIntervalSubtitle)
                                .font(KKFont.metaNumeric)
                                .foregroundStyle(KKTheme.textTertiary)
                                .lineLimit(1)
                        }
                    }

                    Spacer(minLength: KKSpace.sm)

                    KKGlassControlGroup(spacing: KKSpace.sm) {
                        HStack(spacing: KKSpace.sm) {
                            Button(module.isBreakActive ? "结束休息" : "立即休息") {
                                if module.isBreakActive {
                                    module.endBreakEarly(skipped: true)
                                } else {
                                    module.startBreakNow()
                                }
                            }
                            .buttonStyle(KKPrimaryButtonStyle())
                            .disabled(!module.isRunning)

                            Button("推迟 5 分钟") {
                                module.snooze(minutes: 5)
                            }
                            .buttonStyle(KKSecondaryButtonStyle())
                            .disabled(!module.isRunning)

                            Button(module.isPaused ? "恢复" : "暂停") {
                                module.togglePause()
                            }
                            .buttonStyle(KKSecondaryButtonStyle())
                            .disabled(!module.isRunning || module.isBreakActive)

                            Button("重置") {
                                module.resetTimer()
                            }
                            .buttonStyle(KKSecondaryButtonStyle())
                            .disabled(!module.isRunning)
                        }
                    }
                }

                // Cycle progress track
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(KKTheme.hairlineSeparator)
                        Capsule()
                            .fill(progressBarColor)
                            .frame(width: max(4, geo.size.width * progress))
                    }
                }
                .frame(height: 5)

                if let bannerNote = activeHeroBannerNote {
                    HStack(spacing: KKSpace.xs) {
                        Image(systemName: bannerNote.icon)
                            .font(.system(size: 12, weight: .medium))
                            .symbolRenderingMode(.hierarchical)
                            .foregroundStyle(bannerNote.color)
                        Text(bannerNote.text)
                            .font(KKFont.meta)
                            .foregroundStyle(KKTheme.textSecondary)
                            .lineLimit(2)
                    }
                }
            }
        }
    }

    private var heroHeadline: String {
        if !module.isRunning {
            return "模块已停用"
        }
        if module.isBreakActive {
            return "正在休息 · 剩余时间"
        }
        if module.isPaused {
            return "计时已暂停 · 距下次休息"
        }
        if module.isDeferredByCall {
            return "通话或会议中 · 已自动顺延"
        }
        if module.isOutsideScheduleWindow {
            return "当前不在工作时段（\(module.config.scheduleWindowLabel)）"
        }
        return "距离下次休息"
    }

    private var heroIntervalSubtitle: String {
        "工作 \(module.config.workIntervalMinutes) 分钟 · 休息 \(StandLockModule.formatBreakDurationZH(module.config.breakDurationSeconds))"
    }

    private var progressBarColor: Color {
        if module.isPaused || module.isDeferredByCall {
            return KKTheme.statusWarning
        }
        if !module.isRunning || module.isOutsideScheduleWindow {
            return KKTheme.statusOffline
        }
        return KKTheme.accent
    }

    private var activeHeroBannerNote: (icon: String, text: String, color: Color)? {
        if module.isDeferredByCall, let reason = module.deferralReason {
            return ("video.fill", reason, KKTheme.statusWarning)
        }
        if module.isOutsideScheduleWindow {
            return ("moon.zzz", "非工作时段，已自动静默", KKTheme.textTertiary)
        }
        if let note = module.lastStatusNote, !note.isEmpty {
            return ("checkmark.circle", note, KKTheme.statusOnline)
        }
        return nil
    }

    // MARK: - 2. Today's Stats Strip (Unified Single-Surface Platter)

    private var statsKPIStrip: some View {
        let totalRounds = module.stats.todayCompleted + module.stats.todaySkipped
        return KKPlatter(padding: KKSpace.md) {
            HStack(spacing: KKSpace.md) {
                kpiColumn(
                    title: "今日完成",
                    value: "\(module.stats.todayCompleted) 次",
                    detail: module.stats.consecutiveCompleted > 0
                        ? "连续 \(module.stats.consecutiveCompleted) 次"
                        : "累计 \(module.stats.totalCompleted) 次"
                )

                verticalHairline

                kpiColumn(
                    title: "今日跳过",
                    value: "\(module.stats.todaySkipped) 次",
                    detail: module.stats.todaySkipped == 0
                        ? "今日零跳过"
                        : "今日共 \(totalRounds) 轮"
                )

                verticalHairline

                kpiColumn(
                    title: "当前连续",
                    value: "\(module.stats.currentStreakDays) 天",
                    detail: module.stats.currentStreakDays > 0
                        ? "已达标"
                        : "今日尚未完成"
                )

                verticalHairline

                kpiColumn(
                    title: "最长连续",
                    value: "\(module.stats.bestStreakDays) 天",
                    detail: "累计 \(KKFormat.durationZH(module.stats.totalBreakSeconds))"
                )
            }
        }
    }

    private var verticalHairline: some View {
        Rectangle()
            .fill(KKTheme.hairlineSeparator)
            .frame(width: 0.5)
            .padding(.vertical, 2)
    }

    private func kpiColumn(title: String, value: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: KKSpace.xs) {
            Text(title)
                .font(KKFont.meta)
                .foregroundStyle(KKTheme.textSecondary)
                .lineLimit(1)
            Text(value)
                .font(KKFont.titleNumeric)
                .foregroundStyle(KKTheme.textPrimary)
                .lineLimit(1)
            Text(detail)
                .font(KKFont.metaNumeric)
                .foregroundStyle(KKTheme.textTertiary)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - 3. Quick Presets, Custom Intervals & Enforcement Level

    private var presetsAndScheduleCard: some View {
        let activePreset = module.config.matchingPreset

        return KKGroupedSection("节奏与强度") {
            if let preset = activePreset {
                KKStateBadge(preset.title, tone: .accent)
            } else {
                KKStateBadge("自定义", tone: .neutral)
            }
        } content: {
            VStack(alignment: .leading, spacing: KKSpace.md) {
                KKGlassControlGroup(spacing: KKSpace.sm) {
                    HStack(spacing: KKSpace.sm) {
                        ForEach(StandLockPreset.allCases) { preset in
                            let isActive = activePreset == preset
                            Button {
                                module.applyPreset(preset)
                            } label: {
                                VStack(spacing: 2) {
                                    Text(preset.shortTitle)
                                        .font(KKFont.bodyMedium)
                                        .lineLimit(1)
                                    Text(preset.detail)
                                        .font(KKFont.metaNumeric)
                                        .foregroundStyle(isActive ? Color.white.opacity(0.85) : KKTheme.textSecondary)
                                        .lineLimit(1)
                                }
                                .padding(.vertical, 2)
                            }
                            .buttonStyle(KKEqualWidthSecondaryButtonStyle(isHighlighted: isActive, verticalPadding: 8))
                        }
                    }
                }

                KKHairlineDivider()

                // Custom work interval & break duration steppers
                HStack(spacing: KKSpace.xl) {
                    intervalStepperRow(
                        title: "工作间隔",
                        valueText: "\(module.config.workIntervalMinutes) 分钟",
                        canDecrement: module.config.workIntervalMinutes > 5,
                        canIncrement: module.config.workIntervalMinutes < 180,
                        onDecrement: {
                            module.config.workIntervalMinutes = max(5, module.config.workIntervalMinutes - 5)
                        },
                        onIncrement: {
                            module.config.workIntervalMinutes = min(180, module.config.workIntervalMinutes + 5)
                        }
                    )

                    intervalStepperRow(
                        title: "休息时长",
                        valueText: StandLockModule.formatBreakDurationZH(module.config.breakDurationSeconds),
                        canDecrement: module.config.breakDurationSeconds > 15,
                        canIncrement: module.config.breakDurationSeconds < 900,
                        onDecrement: {
                            let cur = module.config.breakDurationSeconds
                            let step = cur <= 60 ? 5 : (cur <= 180 ? 15 : 30)
                            module.config.breakDurationSeconds = max(15, cur - step)
                        },
                        onIncrement: {
                            let cur = module.config.breakDurationSeconds
                            let step = cur < 60 ? 5 : (cur < 180 ? 15 : 30)
                            module.config.breakDurationSeconds = min(900, cur + step)
                        }
                    )
                }

                KKHairlineDivider()

                // Enforcement mode picker
                VStack(alignment: .leading, spacing: KKSpace.sm) {
                    HStack(alignment: .center, spacing: KKSpace.md) {
                        Text("约束强度")
                            .font(KKFont.bodyMedium)
                            .foregroundStyle(KKTheme.textPrimary)

                        Spacer(minLength: KKSpace.sm)

                        Picker("", selection: $module.config.enforcementMode) {
                            ForEach(StandLockEnforcementMode.allCases) { mode in
                                Text(mode.shortTitle).tag(mode)
                            }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .frame(width: 220)
                    }

                    Text(module.config.enforcementMode.summary)
                        .font(KKFont.meta)
                        .foregroundStyle(KKTheme.textSecondary)

                    if module.config.enforcementMode == .confirm {
                        let trimmedLen = module.config.confirmationPhrase.trimmingCharacters(in: .whitespacesAndNewlines).count
                        VStack(alignment: .leading, spacing: KKSpace.xs) {
                            HStack(spacing: KKSpace.sm) {
                                Text("跳过确认语")
                                    .font(KKFont.metaMedium)
                                    .foregroundStyle(KKTheme.textSecondary)
                                TextField(StandLockConfig.defaultConfirmationPhrase, text: $module.config.confirmationPhrase)
                                    .textFieldStyle(.roundedBorder)
                                    .font(KKFont.body)
                                    .frame(maxWidth: 380)
                                Button("恢复默认") {
                                    module.config.confirmationPhrase = StandLockConfig.defaultConfirmationPhrase
                                }
                                .buttonStyle(KKSecondaryButtonStyle())
                            }
                            if trimmedLen < StandLockConfig.minimumConfirmationPhraseLength {
                                Text("至少输入 \(StandLockConfig.minimumConfirmationPhraseLength) 个字（当前 \(trimmedLen) 字），过短将在锁屏时自动回退为默认长句")
                                    .font(KKFont.meta)
                                    .foregroundStyle(KKTheme.statusWarning)
                            } else {
                                Text("跳过时禁止粘贴，或需持续长按跳过按钮 \(Int(StandLockConfig.holdToSkipDurationSeconds)) 秒")
                                    .font(KKFont.meta)
                                    .foregroundStyle(KKTheme.textTertiary)
                            }
                        }
                        .padding(.top, 2)
                    }
                }
            }
        }
    }

    private func intervalStepperRow(
        title: String,
        valueText: String,
        canDecrement: Bool,
        canIncrement: Bool,
        onDecrement: @escaping () -> Void,
        onIncrement: @escaping () -> Void
    ) -> some View {
        HStack(spacing: KKSpace.sm) {
            Text(title)
                .font(KKFont.bodyMedium)
                .foregroundStyle(KKTheme.textPrimary)
                .lineLimit(1)
            Spacer(minLength: KKSpace.sm)
            Text(valueText)
                .font(KKFont.bodyMediumNumeric)
                .foregroundStyle(KKTheme.textPrimary)
                .frame(minWidth: 68, alignment: .trailing)
            KKGlassControlGroup(spacing: 6) {
                HStack(spacing: 6) {
                    Button(action: onDecrement) {
                        Image(systemName: "minus")
                            .font(.system(size: 11, weight: .semibold))
                            .frame(width: 14, height: 14)
                    }
                    .buttonStyle(KKIconGlassButtonStyle())
                    .help("减少\(title)")
                    .accessibilityLabel("减少\(title)")
                    .disabled(!canDecrement)

                    Button(action: onIncrement) {
                        Image(systemName: "plus")
                            .font(.system(size: 11, weight: .semibold))
                            .frame(width: 14, height: 14)
                    }
                    .buttonStyle(KKIconGlassButtonStyle())
                    .help("增加\(title)")
                    .accessibilityLabel("增加\(title)")
                    .disabled(!canIncrement)
                }
            }
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: - 4. Smart Deferral & Automation

    private var showInMenuBarBinding: Binding<Bool> {
        Binding(
            get: { settings.menuBarConfig.normalized().isEnabled(MenuBarMetricID.standlock) },
            set: { enabled in
                var updated = settings.menuBarConfig.normalized()
                updated.setEnabled(MenuBarMetricID.standlock, enabled: enabled)
                settings.menuBarConfig = updated
            }
        )
    }

    private var smartDeferralCard: some View {
        KKGroupedSection("智能推迟与提醒") {
            VStack(alignment: .leading, spacing: 0) {
                // 0. Live Menu Bar Countdown Toggle
                toggleRow(
                    title: "在菜单栏显示倒计时",
                    detail: "在顶部菜单栏实时显示距下次休息的剩余时间或休息倒计时",
                    isOn: showInMenuBarBinding
                )
                .padding(.vertical, 8)

                KKHairlineDivider()

                // 1. Call / Mic / Camera deferral
                VStack(alignment: .leading, spacing: KKSpace.sm) {
                    toggleRow(
                        title: "通话或开启麦时推迟",
                        detail: "麦克风或摄像头启用时自动顺延",
                        isOn: $module.config.deferDuringCalls
                    )

                    if module.config.deferDuringCalls {
                        HStack(spacing: KKSpace.sm) {
                            Text("通话结束后缓冲")
                                .font(KKFont.meta)
                                .foregroundStyle(KKTheme.textSecondary)
                            Spacer(minLength: KKSpace.sm)
                            Picker("", selection: $module.config.postCallGraceMinutes) {
                                ForEach(Self.postCallGraceOptions, id: \.self) { mins in
                                    Text(mins == 0 ? "立即提醒" : "\(mins) 分钟").tag(mins)
                                }
                            }
                            .labelsHidden()
                            .frame(width: 110)
                        }
                        .padding(.leading, KKSpace.sm)
                    }
                }
                .padding(.vertical, 8)

                KKHairlineDivider()

                // 2. Calendar deferral (opt-in with direct System Settings action outlet on denial)
                HStack(alignment: .center, spacing: KKSpace.md) {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: KKSpace.xs) {
                            Text("日历会议时推迟")
                                .font(KKFont.bodyMedium)
                                .foregroundStyle(KKTheme.textPrimary)
                            if module.config.deferDuringCalendarEvents {
                                KKStateBadge(
                                    module.isCalendarAuthorized ? "已授权" : "需日历权限",
                                    tone: module.isCalendarAuthorized ? .success : .warning
                                )
                            } else if calendarPermissionDenied && !module.isCalendarAuthorized {
                                KKStateBadge("未授权日历", tone: .warning)
                            }
                        }
                        Text("系统日历有忙碌日程时自动顺延")
                            .font(KKFont.meta)
                            .foregroundStyle(KKTheme.textSecondary)
                    }
                    Spacer(minLength: KKSpace.sm)

                    if (calendarPermissionDenied || module.config.deferDuringCalendarEvents) && !module.isCalendarAuthorized {
                        Button("打开日历设置") {
                            openCalendarSettings()
                        }
                        .buttonStyle(KKSecondaryButtonStyle())
                    }

                    Toggle("", isOn: Binding(
                        get: { module.config.deferDuringCalendarEvents },
                        set: { enabled in
                            if enabled {
                                module.config.deferDuringCalendarEvents = true
                                if !module.isCalendarAuthorized {
                                    module.requestCalendarAccess { granted in
                                        if granted {
                                            calendarPermissionDenied = false
                                        } else {
                                            calendarPermissionDenied = true
                                            module.config.deferDuringCalendarEvents = false
                                            HUDToast.shared.show("未获得日历权限，请在系统设置中授权", style: .warning)
                                        }
                                    }
                                }
                            } else {
                                module.config.deferDuringCalendarEvents = false
                            }
                        }
                    ))
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .labelsHidden()
                    .accessibilityLabel("日历会议时推迟")
                }
                .padding(.vertical, 8)

                KKHairlineDivider()

                // 3. Work schedule window
                VStack(alignment: .leading, spacing: KKSpace.sm) {
                    toggleRow(
                        title: "工作时段限制",
                        detail: nil,
                        isOn: $module.config.scheduleWindowEnabled
                    )

                    if module.config.scheduleWindowEnabled {
                        HStack(spacing: KKSpace.sm) {
                            Text("生效时段")
                                .font(KKFont.meta)
                                .foregroundStyle(KKTheme.textSecondary)
                            Spacer(minLength: KKSpace.sm)

                            timePicker(
                                hour: $module.config.scheduleStartHour,
                                minute: $module.config.scheduleStartMinute
                            )
                            Text("至")
                                .font(KKFont.meta)
                                .foregroundStyle(KKTheme.textSecondary)
                            timePicker(
                                hour: $module.config.scheduleEndHour,
                                minute: $module.config.scheduleEndMinute
                            )
                        }
                        .padding(.leading, KKSpace.sm)
                    }
                }
                .padding(.vertical, 8)

                KKHairlineDivider()

                // 4. Idle / Away auto-credit
                toggleRow(
                    title: "离座自动重置",
                    detail: "锁屏达休息时长，或连续无操作满 3 分钟后自动重置",
                    isOn: $module.config.idleAutoCreditEnabled
                )
                .padding(.vertical, 8)

                KKHairlineDivider()

                // 5. Pre-break countdown HUD
                VStack(alignment: .leading, spacing: KKSpace.sm) {
                    HStack(alignment: .center, spacing: KKSpace.md) {
                        Text("休息前 \(module.config.preBreakNoticeSeconds) 秒预告")
                            .font(KKFont.bodyMediumNumeric)
                            .foregroundStyle(KKTheme.textPrimary)
                        Spacer(minLength: KKSpace.sm)
                        Toggle("", isOn: $module.config.preBreakNoticeEnabled)
                            .toggleStyle(.switch)
                            .controlSize(.small)
                            .labelsHidden()
                            .accessibilityLabel("休息前预告")
                    }

                    if module.config.preBreakNoticeEnabled {
                        HStack(spacing: KKSpace.sm) {
                            Text("提前时间")
                                .font(KKFont.meta)
                                .foregroundStyle(KKTheme.textSecondary)
                            Spacer(minLength: KKSpace.sm)
                            Picker("", selection: $module.config.preBreakNoticeSeconds) {
                                ForEach(Self.preBreakNoticeOptions, id: \.self) { secs in
                                    Text("\(secs) 秒").tag(secs)
                                }
                            }
                            .pickerStyle(.segmented)
                            .labelsHidden()
                            .frame(width: 180)
                        }
                        .padding(.leading, KKSpace.sm)
                    }
                }
                .padding(.vertical, 8)

                KKHairlineDivider()

                // 6. Chime sound
                toggleRow(
                    title: "休息起止提示音",
                    detail: nil,
                    isOn: $module.config.playChimeSound
                )
                .padding(.vertical, 8)
            }
        }
    }

    private func toggleRow(title: String, detail: String?, isOn: Binding<Bool>) -> some View {
        HStack(alignment: .center, spacing: KKSpace.md) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(KKFont.bodyMedium)
                    .foregroundStyle(KKTheme.textPrimary)
                if let detail, !detail.isEmpty {
                    Text(detail)
                        .font(KKFont.meta)
                        .foregroundStyle(KKTheme.textSecondary)
                }
            }
            Spacer(minLength: KKSpace.sm)
            Toggle("", isOn: isOn)
                .toggleStyle(.switch)
                .controlSize(.small)
                .labelsHidden()
                .accessibilityLabel(title)
        }
    }

    private func timePicker(hour: Binding<Int>, minute: Binding<Int>) -> some View {
        HStack(spacing: 4) {
            Picker("", selection: hour) {
                ForEach(Self.hourOptions, id: \.self) { h in
                    Text(String(format: "%02d", h))
                        .monospacedDigit()
                        .tag(h)
                }
            }
            .labelsHidden()
            .frame(width: 58)

            Text(":")
                .font(KKFont.bodyMediumNumeric)
                .foregroundStyle(KKTheme.textSecondary)

            Picker("", selection: minute) {
                ForEach(Self.minuteOptions, id: \.self) { m in
                    Text(String(format: "%02d", m))
                        .monospacedDigit()
                        .tag(m)
                }
            }
            .labelsHidden()
            .frame(width: 58)
        }
    }

    // MARK: - 5. Stretch Exercise Preview

    private var exercisePreviewCard: some View {
        let exercise = module.currentExercise

        return KKGroupedSection("拉伸动作") {
            Button {
                module.nextExercise()
            } label: {
                HStack(spacing: KKSpace.xs) {
                    Image(systemName: "arrow.triangle.2.circlepath")
                        .font(.system(size: 11, weight: .semibold))
                    Text("换一个")
                        .lineLimit(1)
                }
            }
            .buttonStyle(KKSecondaryButtonStyle())
        } content: {
            HStack(alignment: .top, spacing: KKSpace.md) {
                Image(systemName: exercise.symbolName)
                    .font(.system(size: 20, weight: .medium))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(KKTheme.accent)
                    .frame(width: 26, alignment: .center)
                    .padding(.top, 2)

                VStack(alignment: .leading, spacing: KKSpace.xs) {
                    HStack(spacing: KKSpace.sm) {
                        Text(exercise.title)
                            .font(KKFont.section)
                            .foregroundStyle(KKTheme.textPrimary)
                        KKStateBadge("建议 \(exercise.durationSeconds) 秒", tone: .neutral)
                    }

                    Text(exercise.description)
                        .font(KKFont.body)
                        .foregroundStyle(KKTheme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 0)
            }
        }
    }

    private func openCalendarSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars") {
            NSWorkspace.shared.open(url)
        }
    }
}
