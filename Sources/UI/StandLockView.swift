import AppKit
import SwiftUI

public struct StandLockView: View {
    @ObservedObject private var module: StandLockModule
    @ObservedObject private var settings = SettingsStore.shared
    @State private var previewWindow: NSWindow?
    @State private var calendarPermissionDenied = false

    private static let hourOptions: [Int] = Array(0..<24)
    private static let minuteOptions: [Int] = [0, 15, 30, 45]
    private static let postCallGraceOptions: [Int] = [0, 1, 2, 3, 5]
    private static let preBreakNoticeOptions: [Int] = [15, 30, 60]

    public init(module: StandLockModule) {
        self.module = module
    }

    public var body: some View {
        KKFloatingPageShell(scrollable: true) {
            modeSwitcherBar
        } content: {
            KKModuleDisabledBanner(moduleId: module.id, moduleName: module.name)

            if module.isPomodoroMode {
                pomodoroHeroCard
                pomodoroStatsKPIStrip
                pomodoroRhythmCard
                pomodoroPreferencesCard
            } else {
                countdownHeroCard
                statsKPIStrip
                presetsAndScheduleCard
                smartDeferralCard
                exercisePreviewCard
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)) { note in
            if let closed = note.object as? NSWindow, closed === previewWindow { previewWindow = nil }
        }
        .onDisappear {
            previewWindow?.close()
            previewWindow = nil
        }
    }

    // MARK: - Toolbar Mode Switcher

    private var modeSwitcherBar: some View {
        HStack {
            KKSegmentedControl(
                items: StandLockWorkMode.allCases,
                selection: module.config.workMode,
                onSelect: { module.switchWorkMode(to: $0) },
                title: { $0.title },
                icon: { $0.symbolName }
            )
            Spacer(minLength: 8)
            Button {
                previewWindow?.close()
                let phase: PomodoroPhase? = module.isPomodoroMode
                    ? (module.pomodoroPhase == .longBreak ? .longBreak : .shortBreak) : nil
                let window = RestPreview.makeWindow(config: module.config, phase: phase, exercise: module.currentExercise)
                previewWindow = window
                window.makeKeyAndOrderFront(nil)
            } label: {
                Label("预览休息界面", systemImage: "eye").labelStyle(.titleAndIcon)
            }
            .buttonStyle(KKSecondaryButtonStyle())
            .help("在普通窗口预览，不改变计时和统计")
        }
    }

    // MARK: - 1. Live Countdown Hero

    private var countdownHeroCard: some View {
        let totalSecs = max(1, module.isBreakActive ? module.currentBreakPlannedDuration : module.config.workIntervalSeconds)
        let remainingSecs = module.isBreakActive ? module.breakRemainingSeconds : module.secondsUntilNextBreak
        let progress = min(1.0, max(0.0, 1.0 - Double(remainingSecs) / Double(totalSecs)))

        return KKPlatter(padding: KKSpace.md) {
            VStack(alignment: .leading, spacing: KKSpace.md) {
                HStack(alignment: .center, spacing: KKSpace.lg) {
                    CycleDial(progress: progress, symbol: module.isPaused ? "pause.fill" : "figure.walk", color: progressBarColor)
                    VStack(alignment: .leading, spacing: KKSpace.xs) {
                        HStack(spacing: 6) {
                            Circle()
                                .fill(heroStatusDotColor)
                                .frame(width: 6, height: 6)
                            Text(heroHeadline)
                                .font(KKFont.metaMedium)
                                .foregroundStyle(heroHeadlineColor)
                                .lineLimit(1)
                        }

                        HStack(alignment: .firstTextBaseline, spacing: KKSpace.sm) {
                            Text(KKFormat.countdown(remainingSecs))
                                .font(.system(size: 32, weight: .semibold, design: .rounded).monospacedDigit())
                                .foregroundStyle(module.isBreakActive ? KKTheme.accent : KKTheme.textPrimary)
                                .lineLimit(1)

                            Text(heroIntervalSubtitle)
                                .font(KKFont.metaNumeric)
                                .foregroundStyle(KKTheme.textSecondary)
                                .lineLimit(1)
                        }
                    }

                    Spacer(minLength: KKSpace.sm)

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

                        Button {
                            module.togglePause()
                        } label: {
                            Text(module.isPaused ? "恢复" : "暂停")
                                .frame(minWidth: 32)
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
            return module.deferralReason ?? "通话或会议中 · 已自动推迟"
        }
        if module.isOutsideScheduleWindow {
            return "当前不在工作时段（\(module.config.scheduleWindowLabel)）"
        }
        return "距离下次休息"
    }

    private var heroHeadlineColor: Color {
        if module.isPaused || module.isDeferredByCall {
            return KKTheme.statusWarning
        }
        if module.isBreakActive {
            return KKTheme.accent
        }
        return KKTheme.textSecondary
    }

    private var heroStatusDotColor: Color {
        if !module.isRunning || module.isOutsideScheduleWindow {
            return KKTheme.statusOffline
        }
        if module.isBreakActive {
            return KKTheme.accent
        }
        if module.isPaused || module.isDeferredByCall {
            return KKTheme.statusWarning
        }
        return KKTheme.statusOnline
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
                        : "今日未完成"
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
                .foregroundStyle(KKTheme.textSecondary)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - 3. Quick Presets, Custom Intervals & Enforcement Level

    private var presetsAndScheduleCard: some View {
        let activePreset = module.config.matchingPreset

        return KKGroupedSection("节奏与强度") {
            VStack(alignment: .leading, spacing: KKSpace.md) {
                HStack(spacing: KKSpace.sm) {
                    ForEach(StandLockPreset.allCases) { preset in
                        let isActive = activePreset == preset
                        Button {
                            module.applyPreset(preset)
                        } label: {
                            VStack(spacing: 4) {
                                HStack(spacing: 4) {
                                    if isActive {
                                        Image(systemName: "checkmark.circle.fill").foregroundStyle(KKTheme.accent)
                                    }
                                    Text(preset.shortTitle)
                                    .font(KKFont.bodyMedium)
                                    .lineLimit(1)
                                }
                                Text(preset.detail)
                                    .font(KKFont.metaNumeric)
                                    .foregroundStyle(isActive ? KKTheme.textPrimary.opacity(0.75) : KKTheme.textSecondary)
                                    .lineLimit(1)
                            }
                            .padding(.vertical, 2)
                        }
                        .buttonStyle(KKEqualWidthSecondaryButtonStyle(isHighlighted: isActive, verticalPadding: 8))
                        .accessibilityAddTraits(isActive ? .isSelected : [])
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
                        Text("提醒强度")
                            .font(KKFont.bodyMedium)
                            .foregroundStyle(KKTheme.textPrimary)

                        Spacer(minLength: KKSpace.sm)

                        KKSegmentedControl(
                            items: StandLockEnforcementMode.allCases,
                            selection: $module.config.enforcementMode,
                            title: { $0.shortTitle }
                        )
                        .controlSize(.small)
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
                                Text("至少输入 \(StandLockConfig.minimumConfirmationPhraseLength) 个字（当前 \(trimmedLen) 字），过短将自动回退默认长句")
                                    .font(KKFont.meta)
                                    .foregroundStyle(KKTheme.statusWarning)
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
                    detail: nil,
                    isOn: showInMenuBarBinding
                )
                .padding(.vertical, 8)

                KKHairlineDivider()

                // 1. Call / Mic / Camera deferral
                VStack(alignment: .leading, spacing: KKSpace.sm) {
                    toggleRow(
                        title: "通话或使用麦克风时推迟",
                        detail: nil,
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
                    detail: "锁屏或离开超过 3 分钟自动重置",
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
                    title: "休息开始与结束提示音",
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

    // MARK: - Pomodoro Mode Sections

    private var pomodoroHeroCard: some View {
        let totalSecs = max(1, module.config.pomodoroDurationSeconds(for: module.pomodoroPhase))
        let remainingSecs = max(0, module.pomodoroRemainingSeconds)
        let progress = min(1.0, max(0.0, 1.0 - Double(remainingSecs) / Double(totalSecs)))
        let totalRounds = module.config.pomodoroRoundsBeforeLongBreak
        let completedRounds = min(totalRounds, module.pomodoroCompletedRoundsInCycle)

        return KKPlatter(padding: KKSpace.md) {
            VStack(alignment: .leading, spacing: KKSpace.md) {
                // Phase badge & round progress dots
                HStack(alignment: .center, spacing: KKSpace.sm) {
                    pomodoroPhaseBadge

                    Spacer(minLength: KKSpace.sm)

                    HStack(spacing: 6) {
                        Text("本轮")
                            .font(KKFont.meta)
                            .foregroundStyle(KKTheme.textSecondary)

                        ForEach(0..<totalRounds, id: \.self) { index in
                            let isCompleted = index < completedRounds
                            let isCurrentActive = index == completedRounds
                                && module.pomodoroPhase == .focus
                                && module.pomodoroRunState == .running

                            Circle()
                                .fill(
                                    isCompleted
                                        ? pomodoroPhaseAccentColor
                                        : (isCurrentActive ? pomodoroPhaseAccentColor.opacity(0.35) : KKTheme.hairlineSeparator)
                                )
                                .overlay(
                                    Circle()
                                        .strokeBorder(
                                            isCurrentActive ? pomodoroPhaseAccentColor : Color.clear,
                                            lineWidth: 1.5
                                        )
                                )
                                .frame(width: 8, height: 8)
                        }

                        Text("\(completedRounds)/\(totalRounds)")
                            .font(KKFont.metaNumeric)
                            .foregroundStyle(KKTheme.textSecondary)
                    }
                }

                // Optional single-line current focus task input
                HStack(spacing: KKSpace.sm) {
                    Image(systemName: "checklist")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(KKTheme.textSecondary)

                    TextField("当前专注任务（可选）", text: $module.config.pomodoroTaskLabel)
                        .textFieldStyle(.roundedBorder)
                        .font(KKFont.body)

                    if !module.config.pomodoroTaskLabel.isEmpty {
                        Button {
                            module.config.pomodoroTaskLabel = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 13))
                                .foregroundStyle(KKTheme.textSecondary)
                        }
                        .buttonStyle(.plain)
                        .help("清空任务名")
                        .accessibilityLabel("清空当前专注任务")
                    }
                }

                // Large monospaced countdown + dedicated Pomodoro action controls
                HStack(alignment: .center, spacing: KKSpace.lg) {
                    CycleDial(progress: progress, symbol: "timer", color: pomodoroProgressBarColor)
                    VStack(alignment: .leading, spacing: KKSpace.xs) {
                        Text(KKFormat.countdown(remainingSecs))
                            .font(.system(size: 36, weight: .semibold, design: .rounded).monospacedDigit())
                            .foregroundStyle(pomodoroCountdownTextColor)
                            .lineLimit(1)

                        Text(
                            "专注 \(module.config.pomodoroFocusMinutes) 分钟 · 短休 \(module.config.pomodoroShortBreakMinutes) 分钟 · 长休 \(module.config.pomodoroLongBreakMinutes) 分钟"
                        )
                        .font(KKFont.metaNumeric)
                        .foregroundStyle(KKTheme.textSecondary)
                        .lineLimit(1)
                    }

                    Spacer(minLength: KKSpace.sm)

                    HStack(spacing: KKSpace.sm) {
                        Button(pomodoroPrimaryActionTitle) {
                            module.togglePomodoroPlayPause()
                        }
                        .buttonStyle(KKPrimaryButtonStyle())
                        .disabled(!module.isRunning)

                        Button("跳过当前") {
                            module.skipPomodoroPhase()
                        }
                        .buttonStyle(KKSecondaryButtonStyle())
                        .disabled(!module.isRunning)

                        Button("重置本轮") {
                            module.resetPomodoroCycle()
                        }
                        .buttonStyle(KKSecondaryButtonStyle())
                        .disabled(!module.isRunning)
                    }
                }
            }
        }
    }

    private var pomodoroPhaseBadge: some View {
        Group {
            switch module.pomodoroPhase {
            case .focus:
                switch module.pomodoroRunState {
                case .idle:
                    KKStateBadge("待开始", tone: .neutral, showDot: false)
                case .running:
                    KKStateBadge("专注中", tone: .accent, showDot: true)
                case .paused:
                    KKStateBadge("专注已暂停", tone: .warning, showDot: true)
                case .awaitingNextPhase:
                    KKStateBadge("待开始专注", tone: .warning, showDot: true)
                }
            case .shortBreak:
                switch module.pomodoroRunState {
                case .running:
                    KKStateBadge("短休息", tone: .success, showDot: true)
                case .paused:
                    KKStateBadge("短休息已暂停", tone: .warning, showDot: true)
                case .idle, .awaitingNextPhase:
                    KKStateBadge("待开始短休", tone: .success, showDot: false)
                }
            case .longBreak:
                switch module.pomodoroRunState {
                case .running:
                    KKStateBadge("长休息", tone: .success, showDot: true)
                case .paused:
                    KKStateBadge("长休息已暂停", tone: .warning, showDot: true)
                case .idle, .awaitingNextPhase:
                    KKStateBadge("待开始长休", tone: .success, showDot: false)
                }
            }
        }
    }

    private var pomodoroPrimaryActionTitle: String {
        switch module.pomodoroRunState {
        case .running:
            return "暂停"
        case .paused:
            return "继续"
        case .idle, .awaitingNextPhase:
            switch module.pomodoroPhase {
            case .focus:
                return "开始专注"
            case .shortBreak:
                return "开始短休息"
            case .longBreak:
                return "开始长休息"
            }
        }
    }

    private var pomodoroPhaseAccentColor: Color {
        switch module.pomodoroPhase {
        case .focus:
            return KKTheme.accent
        case .shortBreak:
            return KKTheme.statusOnline
        case .longBreak:
            return Color(nsColor: .systemIndigo)
        }
    }

    private var pomodoroCountdownTextColor: Color {
        if !module.isRunning {
            return KKTheme.textSecondary
        }
        switch module.pomodoroRunState {
        case .running:
            return module.pomodoroPhase == .focus ? KKTheme.textPrimary : pomodoroPhaseAccentColor
        case .paused:
            return KKTheme.statusWarning
        case .idle, .awaitingNextPhase:
            return KKTheme.textPrimary
        }
    }

    private var pomodoroProgressBarColor: Color {
        if !module.isRunning || module.pomodoroRunState == .idle {
            return KKTheme.statusOffline
        }
        if module.pomodoroRunState == .paused {
            return KKTheme.statusWarning
        }
        return pomodoroPhaseAccentColor
    }

    // MARK: - Pomodoro Stats KPI Strip

    private var pomodoroStatsKPIStrip: some View {
        KKPlatter(padding: KKSpace.md) {
            HStack(spacing: KKSpace.md) {
                kpiColumn(
                    title: "今日番茄",
                    value: "\(module.stats.todayPomodoros) 个",
                    detail: "每段 \(module.config.pomodoroFocusMinutes) 分钟"
                )

                verticalHairline

                kpiColumn(
                    title: "今日专注",
                    value: KKFormat.durationZH(module.stats.todayFocusSeconds),
                    detail: "满 \(module.config.pomodoroRoundsBeforeLongBreak) 轮长休"
                )

                verticalHairline

                kpiColumn(
                    title: "累计番茄",
                    value: "\(module.stats.totalPomodoros) 个",
                    detail: "累计完成"
                )
            }
        }
    }

    // MARK: - Pomodoro Rhythm Card

    private var pomodoroRhythmCard: some View {
        let activePreset = module.config.matchingPomodoroPreset

        return KKGroupedSection("专注节奏") {
            VStack(alignment: .leading, spacing: KKSpace.md) {
                HStack(spacing: KKSpace.sm) {
                    ForEach(PomodoroPreset.allCases) { preset in
                        let isActive = activePreset == preset
                        Button {
                            module.applyPomodoroPreset(preset)
                        } label: {
                            VStack(spacing: 2) {
                                Text(preset.title)
                                    .font(KKFont.bodyMedium)
                                    .lineLimit(1)
                                Text(preset.detail)
                                    .font(KKFont.metaNumeric)
                                    .foregroundStyle(isActive ? KKTheme.textPrimary.opacity(0.75) : KKTheme.textSecondary)
                                    .lineLimit(1)
                            }
                            .padding(.vertical, 2)
                        }
                        .buttonStyle(KKEqualWidthSecondaryButtonStyle(isHighlighted: isActive, verticalPadding: 8))
                    }
                }

                KKHairlineDivider()

                VStack(alignment: .leading, spacing: KKSpace.md) {
                    HStack(spacing: KKSpace.xl) {
                        intervalStepperRow(
                            title: "专注时长",
                            valueText: "\(module.config.pomodoroFocusMinutes) 分钟",
                            canDecrement: module.config.pomodoroFocusMinutes > 5,
                            canIncrement: module.config.pomodoroFocusMinutes < 120,
                            onDecrement: {
                                module.config.pomodoroFocusMinutes = max(5, module.config.pomodoroFocusMinutes - 5)
                            },
                            onIncrement: {
                                module.config.pomodoroFocusMinutes = min(120, module.config.pomodoroFocusMinutes + 5)
                            }
                        )

                        intervalStepperRow(
                            title: "短休息",
                            valueText: "\(module.config.pomodoroShortBreakMinutes) 分钟",
                            canDecrement: module.config.pomodoroShortBreakMinutes > 1,
                            canIncrement: module.config.pomodoroShortBreakMinutes < 30,
                            onDecrement: {
                                module.config.pomodoroShortBreakMinutes = max(1, module.config.pomodoroShortBreakMinutes - 1)
                            },
                            onIncrement: {
                                module.config.pomodoroShortBreakMinutes = min(30, module.config.pomodoroShortBreakMinutes + 1)
                            }
                        )
                    }

                    HStack(spacing: KKSpace.xl) {
                        intervalStepperRow(
                            title: "长休息",
                            valueText: "\(module.config.pomodoroLongBreakMinutes) 分钟",
                            canDecrement: module.config.pomodoroLongBreakMinutes > 5,
                            canIncrement: module.config.pomodoroLongBreakMinutes < 60,
                            onDecrement: {
                                module.config.pomodoroLongBreakMinutes = max(5, module.config.pomodoroLongBreakMinutes - 5)
                            },
                            onIncrement: {
                                module.config.pomodoroLongBreakMinutes = min(60, module.config.pomodoroLongBreakMinutes + 5)
                            }
                        )

                        intervalStepperRow(
                            title: "长休息周期",
                            valueText: "\(module.config.pomodoroRoundsBeforeLongBreak) 轮",
                            canDecrement: module.config.pomodoroRoundsBeforeLongBreak > 2,
                            canIncrement: module.config.pomodoroRoundsBeforeLongBreak < 8,
                            onDecrement: {
                                module.config.pomodoroRoundsBeforeLongBreak = max(2, module.config.pomodoroRoundsBeforeLongBreak - 1)
                            },
                            onIncrement: {
                                module.config.pomodoroRoundsBeforeLongBreak = min(8, module.config.pomodoroRoundsBeforeLongBreak + 1)
                            }
                        )
                    }
                }
            }
        }
    }

    // MARK: - Pomodoro Preferences Card

    private var pomodoroPreferencesCard: some View {
        KKGroupedSection("偏好设置") {
            VStack(alignment: .leading, spacing: 0) {
                toggleRow(
                    title: "在菜单栏显示倒计时",
                    detail: nil,
                    isOn: showInMenuBarBinding
                )
                .padding(.vertical, 8)

                KKHairlineDivider()

                toggleRow(
                    title: "专注后自动开始休息",
                    detail: nil,
                    isOn: $module.config.pomodoroAutoStartBreaks
                )
                .padding(.vertical, 8)

                KKHairlineDivider()

                toggleRow(
                    title: "休息后自动开始下一轮",
                    detail: nil,
                    isOn: $module.config.pomodoroAutoStartNextFocus
                )
                .padding(.vertical, 8)

                KKHairlineDivider()

                toggleRow(
                    title: "休息时全屏护眼遮罩",
                    detail: nil,
                    isOn: $module.config.pomodoroUseBreakOverlay
                )
                .padding(.vertical, 8)

                KKHairlineDivider()

                toggleRow(
                    title: "阶段切换提示音",
                    detail: nil,
                    isOn: $module.config.playChimeSound
                )
                .padding(.vertical, 8)
            }
        }
    }
}

private struct CycleDial: View {
    let progress: Double
    let symbol: String
    let color: Color

    var body: some View {
        ZStack {
            Circle().stroke(color.opacity(0.14), lineWidth: 6)
            Circle()
                .trim(from: 0, to: progress)
                .stroke(color.gradient, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Image(systemName: symbol)
                .font(.system(size: 24, weight: .medium))
                .foregroundStyle(color)
        }
        .frame(width: 56, height: 56)
        .padding(5)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("本轮进度")
        .accessibilityValue(Text(progress, format: .percent.precision(.fractionLength(0))))
    }
}
