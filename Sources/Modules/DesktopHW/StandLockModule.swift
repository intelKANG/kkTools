import Foundation
import AppKit
import SwiftUI
import Combine
import CoreGraphics
import CoreAudio
import CoreMediaIO
import EventKit

// MARK: - StandLock Work Mode, Pomodoro & Presets Models

public enum StandLockWorkMode: String, CaseIterable, Identifiable, Codable, Sendable {
    case standLock = "standlock"
    case pomodoro = "pomodoro"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .standLock: return "久坐提醒"
        case .pomodoro: return "番茄钟"
        }
    }

    public var symbolName: String {
        switch self {
        case .standLock: return "figure.stand"
        case .pomodoro: return "timer"
        }
    }
}

public enum PomodoroPhase: String, CaseIterable, Codable, Equatable, Sendable {
    case focus
    case shortBreak
    case longBreak

    public var title: String {
        switch self {
        case .focus: return "专注中"
        case .shortBreak: return "短休息"
        case .longBreak: return "长休息"
        }
    }

    public var shortMenuBarPrefix: String {
        switch self {
        case .focus: return "专注"
        case .shortBreak: return "短休"
        case .longBreak: return "长休"
        }
    }
}

public enum PomodoroRunState: String, Codable, Equatable, Sendable {
    case idle
    case running
    case paused
    case awaitingNextPhase
}

public enum PomodoroPreset: String, CaseIterable, Identifiable, Codable, Sendable {
    case classic25
    case deep50
    case sprint15

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .classic25: return "经典番茄"
        case .deep50: return "深度番茄"
        case .sprint15: return "短专注"
        }
    }

    public var shortTitle: String { title }

    public var detail: String {
        switch self {
        case .classic25: return "25/5/15 分钟 · 4 轮"
        case .deep50: return "50/10/20 分钟 · 3 轮"
        case .sprint15: return "15/3/10 分钟 · 4 轮"
        }
    }

    public var focusMinutes: Int {
        switch self {
        case .classic25: return 25
        case .deep50: return 50
        case .sprint15: return 15
        }
    }

    public var shortBreakMinutes: Int {
        switch self {
        case .classic25: return 5
        case .deep50: return 10
        case .sprint15: return 3
        }
    }

    public var longBreakMinutes: Int {
        switch self {
        case .classic25: return 15
        case .deep50: return 20
        case .sprint15: return 10
        }
    }

    public var roundsBeforeLongBreak: Int {
        switch self {
        case .classic25: return 4
        case .deep50: return 3
        case .sprint15: return 4
        }
    }
}

public enum StandLockPreset: String, CaseIterable, Identifiable, Codable, Sendable {
    case eyeCare202020 = "eye_care_20_20_20"
    case pomodoro45 = "pomodoro_45"
    case deepWork60 = "deep_work_60"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .eyeCare202020: return "20-20-20 护眼"
        case .pomodoro45: return "45 分钟起身"
        case .deepWork60: return "深度工作"
        }
    }

    public var shortTitle: String {
        switch self {
        case .eyeCare202020: return "20-20-20 护眼"
        case .pomodoro45: return "45 分钟起身"
        case .deepWork60: return "60 分钟深度"
        }
    }

    public var detail: String {
        switch self {
        case .eyeCare202020: return "20 分钟工作 · 20 秒远眺"
        case .pomodoro45: return "45 分钟工作 · 2 分钟起身"
        case .deepWork60: return "60 分钟工作 · 5 分钟舒展"
        }
    }

    public var workIntervalMinutes: Int {
        switch self {
        case .eyeCare202020: return 20
        case .pomodoro45: return 45
        case .deepWork60: return 60
        }
    }

    public var breakDurationSeconds: Int {
        switch self {
        case .eyeCare202020: return 20
        case .pomodoro45: return 120
        case .deepWork60: return 300
        }
    }
}

public enum StandLockEnforcementMode: String, CaseIterable, Identifiable, Codable, Sendable {
    case gentle
    case confirm
    case strict

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .gentle: return "温和模式"
        case .confirm: return "确认模式"
        case .strict: return "严格锁屏"
        }
    }

    public var shortTitle: String {
        switch self {
        case .gentle: return "温和"
        case .confirm: return "确认"
        case .strict: return "严格"
        }
    }

    public var summary: String {
        switch self {
        case .gentle:
            return "点击「跳过本次」或按 ESC 即可结束休息。"
        case .confirm:
            return "需手动输入确认语（禁止粘贴）或长按按钮 10 秒才能跳过。"
        case .strict:
            return "倒计时结束前无法常规跳过，防止习惯性忽略（紧急退出：⌘⌥⇧ESC）。"
        }
    }
}

public struct StandLockExercise: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let description: String
    public let durationSeconds: Int
    public let symbolName: String

    public init(
        id: String,
        title: String,
        description: String,
        durationSeconds: Int,
        symbolName: String = "figure.stand"
    ) {
        self.id = id
        self.title = title
        self.description = description
        self.durationSeconds = durationSeconds
        self.symbolName = symbolName
    }

    /// Built-in 25 guided stretch & eye-care exercises absorbed from StandLock (`yagizdo/StandLock`, MIT)
    /// with Chinese localization.
    public static let builtIn: [StandLockExercise] = [
        StandLockExercise(
            id: "A1B2C3D4-E5F6-4A7B-8C9D-0E1F2A3B4C01",
            title: "体前屈触脚尖",
            description: "站起来，缓慢向前弯腰去触碰脚尖。保持 10 秒，然后慢慢起身。",
            durationSeconds: 15,
            symbolName: "figure.flexibility"
        ),
        StandLockExercise(
            id: "A1B2C3D4-E5F6-4A7B-8C9D-0E1F2A3B4C02",
            title: "肩部绕环",
            description: "肩膀向前绕环 10 次，再向后绕环 10 次。动作保持缓慢、可控。",
            durationSeconds: 20,
            symbolName: "figure.arms.open"
        ),
        StandLockExercise(
            id: "A1B2C3D4-E5F6-4A7B-8C9D-0E1F2A3B4C03",
            title: "远眺窗外",
            description: "走到窗边，看向远处的物体 20 秒。这有助于放松眼部肌肉。",
            durationSeconds: 20,
            symbolName: "eye"
        ),
        StandLockExercise(
            id: "A1B2C3D4-E5F6-4A7B-8C9D-0E1F2A3B4C04",
            title: "举臂伸展",
            description: "双臂举过头顶，十指交扣，向上伸展。保持 15 秒。",
            durationSeconds: 15,
            symbolName: "figure.cooldown"
        ),
        StandLockExercise(
            id: "A1B2C3D4-E5F6-4A7B-8C9D-0E1F2A3B4C05",
            title: "体侧伸展",
            description: "一只手臂举过头顶，身体向另一侧倾斜。保持 10 秒，然后换边。",
            durationSeconds: 20,
            symbolName: "figure.flexibility"
        ),
        StandLockExercise(
            id: "A1B2C3D4-E5F6-4A7B-8C9D-0E1F2A3B4C06",
            title: "颈部绕环",
            description: "缓慢转动头部画圈，顺时针 5 次，逆时针 5 次。",
            durationSeconds: 20,
            symbolName: "figure.mind.and.body"
        ),
        StandLockExercise(
            id: "A1B2C3D4-E5F6-4A7B-8C9D-0E1F2A3B4C07",
            title: "股四头肌伸展",
            description: "单腿站立，在身后抓住另一只脚，把脚跟拉向臀部。每侧保持 15 秒。",
            durationSeconds: 30,
            symbolName: "figure.stand"
        ),
        StandLockExercise(
            id: "A1B2C3D4-E5F6-4A7B-8C9D-0E1F2A3B4C08",
            title: "手腕绕环",
            description: "伸直手臂，转动手腕画圈，每个方向各 10 次。",
            durationSeconds: 15,
            symbolName: "hand.raised"
        ),
        StandLockExercise(
            id: "A1B2C3D4-E5F6-4A7B-8C9D-0E1F2A3B4C09",
            title: "在房间里走走",
            description: "在房间或办公室里走一小圈。活动双腿，促进血液循环。",
            durationSeconds: 30,
            symbolName: "figure.walk"
        ),
        StandLockExercise(
            id: "A1B2C3D4-E5F6-4A7B-8C9D-0E1F2A3B4C0A",
            title: "深呼吸",
            description: "做 5 次深呼吸：吸气 4 秒，屏息 4 秒，呼气 4 秒。",
            durationSeconds: 30,
            symbolName: "wind"
        ),
        StandLockExercise(
            id: "A1B2C3D4-E5F6-4A7B-8C9D-0E1F2A3B4C0B",
            title: "提踵",
            description: "站立，缓慢踮起脚尖，然后落回。重复 15 次。",
            durationSeconds: 20,
            symbolName: "figure.stand"
        ),
        StandLockExercise(
            id: "A1B2C3D4-E5F6-4A7B-8C9D-0E1F2A3B4C0C",
            title: "耸肩",
            description: "把肩膀向耳朵方向耸起，保持 3 秒，然后放松。重复 10 次。",
            durationSeconds: 15,
            symbolName: "figure.arms.open"
        ),
        StandLockExercise(
            id: "A1B2C3D4-E5F6-4A7B-8C9D-0E1F2A3B4C0D",
            title: "眼部休息",
            description: "轻轻闭上眼睛放松。让眼部肌肉完全休息 20 秒。",
            durationSeconds: 20,
            symbolName: "eye.slash"
        ),
        StandLockExercise(
            id: "A1B2C3D4-E5F6-4A7B-8C9D-0E1F2A3B4C0E",
            title: "站立深蹲",
            description: "做 10 次缓慢的徒手深蹲。保持背部挺直，膝盖不要超过脚尖。",
            durationSeconds: 30,
            symbolName: "figure.strengthtraining.functional"
        ),
        StandLockExercise(
            id: "A1B2C3D4-E5F6-4A7B-8C9D-0E1F2A3B4C0F",
            title: "手指伸展",
            description: "把手指尽量张开，保持 5 秒，然后握拳。重复 8 次。",
            durationSeconds: 15,
            symbolName: "hand.raised.fingers.spread"
        ),
        StandLockExercise(
            id: "A1B2C3D4-E5F6-4A7B-8C9D-0E1F2A3B4C10",
            title: "腘绳肌伸展",
            description: "把一只脚放在较低的平面上，保持腿部伸直，身体前倾。每侧保持 15 秒。",
            durationSeconds: 30,
            symbolName: "figure.flexibility"
        ),
        StandLockExercise(
            id: "A1B2C3D4-E5F6-4A7B-8C9D-0E1F2A3B4C11",
            title: "姿势检查",
            description: "背靠墙站立，让头部、肩膀和臀部都贴住墙面。保持这个姿势 15 秒。",
            durationSeconds: 15,
            symbolName: "figure.stand"
        ),
        StandLockExercise(
            id: "A1B2C3D4-E5F6-4A7B-8C9D-0E1F2A3B4C12",
            title: "喝水休息",
            description: "走到厨房喝满满一杯水。补足水分有助于集中注意力。",
            durationSeconds: 30,
            symbolName: "drop"
        ),
        StandLockExercise(
            id: "A1B2C3D4-E5F6-4A7B-8C9D-0E1F2A3B4C13",
            title: "手臂绕环",
            description: "向两侧伸直手臂，画小圈并逐渐加大幅度。向前 10 次，向后 10 次。",
            durationSeconds: 20,
            symbolName: "figure.arms.open"
        ),
        StandLockExercise(
            id: "A1B2C3D4-E5F6-4A7B-8C9D-0E1F2A3B4C14",
            title: "箱式呼吸",
            description: "吸气 4 秒，屏息 4 秒，呼气 4 秒，屏息 4 秒。重复 3 次。",
            durationSeconds: 30,
            symbolName: "lungs"
        ),
        StandLockExercise(
            id: "A1B2C3D4-E5F6-4A7B-8C9D-0E1F2A3B4C15",
            title: "扩胸",
            description: "双手在背后交扣，伸直手臂，一边打开胸部一边轻轻抬起手臂。",
            durationSeconds: 15,
            symbolName: "figure.cooldown"
        ),
        StandLockExercise(
            id: "A1B2C3D4-E5F6-4A7B-8C9D-0E1F2A3B4C16",
            title: "走楼梯",
            description: "附近有楼梯的话，上下走一层。短暂的活动能提升精力。",
            durationSeconds: 30,
            symbolName: "figure.stairs"
        ),
        StandLockExercise(
            id: "A1B2C3D4-E5F6-4A7B-8C9D-0E1F2A3B4C17",
            title: "20-20-20 法则",
            description: "看向 6 米外的物体，持续 20 秒。这能明显减轻电子屏幕造成的眼疲劳。",
            durationSeconds: 20,
            symbolName: "eye"
        ),
        StandLockExercise(
            id: "A1B2C3D4-E5F6-4A7B-8C9D-0E1F2A3B4C18",
            title: "髋部绕环",
            description: "双手叉腰，大幅度转动髋部画圈。顺时针 10 次，逆时针 10 次。",
            durationSeconds: 20,
            symbolName: "figure.core.training"
        ),
        StandLockExercise(
            id: "A1B2C3D4-E5F6-4A7B-8C9D-0E1F2A3B4C19",
            title: "脊柱扭转",
            description: "坐着或站着，把一只手放在对侧膝盖上，轻轻扭转躯干。每侧保持 10 秒。",
            durationSeconds: 20,
            symbolName: "figure.mind.and.body"
        )
    ]
}

// MARK: - StandLockConfig & StandLockStats

public struct StandLockConfig: Codable, Equatable, Sendable {
    public var workIntervalMinutes: Int
    public var breakDurationSeconds: Int
    public var enforcementMode: StandLockEnforcementMode
    public var confirmationPhrase: String
    public var preBreakNoticeEnabled: Bool
    public var preBreakNoticeSeconds: Int
    public var idleAutoCreditEnabled: Bool
    public var deferDuringCalls: Bool
    public var deferDuringCalendarEvents: Bool
    public var postCallGraceMinutes: Int
    public var scheduleWindowEnabled: Bool
    public var scheduleStartHour: Int
    public var scheduleStartMinute: Int
    public var scheduleEndHour: Int
    public var scheduleEndMinute: Int
    public var playChimeSound: Bool
    public var showExerciseGuide: Bool
    public var customBreakMessage: String
    public var workMode: StandLockWorkMode
    public var pomodoroFocusMinutes: Int
    public var pomodoroShortBreakMinutes: Int
    public var pomodoroLongBreakMinutes: Int
    public var pomodoroRoundsBeforeLongBreak: Int
    public var pomodoroAutoStartBreaks: Bool
    public var pomodoroAutoStartNextFocus: Bool
    public var pomodoroUseBreakOverlay: Bool
    public var pomodoroTaskLabel: String
    public var pomodoroPreferencesVersion: Int

    public static let currentPomodoroPreferencesVersion = 2
    public static let legacyShortConfirmationPhrase = "我是认真的"
    public static let defaultConfirmationPhrase = "我确认现在有紧急事项必须立即处理稍后会补足休息"
    public static let minimumConfirmationPhraseLength = 12
    public static let holdToSkipDurationSeconds: TimeInterval = 10.0

    public static func sanitizeConfirmationPhrase(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed == legacyShortConfirmationPhrase {
            return defaultConfirmationPhrase
        }
        return trimmed
    }

    /// Enforced phrase shown & required on the break overlay: guarantees at least `minimumConfirmationPhraseLength` chars.
    public var effectiveConfirmationPhrase: String {
        let sanitized = Self.sanitizeConfirmationPhrase(confirmationPhrase)
        return sanitized.count >= Self.minimumConfirmationPhraseLength
            ? sanitized
            : Self.defaultConfirmationPhrase
    }

    public init(
        workIntervalMinutes: Int = 45,
        breakDurationSeconds: Int = 120,
        enforcementMode: StandLockEnforcementMode = .gentle,
        confirmationPhrase: String = StandLockConfig.defaultConfirmationPhrase,
        preBreakNoticeEnabled: Bool = true,
        preBreakNoticeSeconds: Int = 30,
        idleAutoCreditEnabled: Bool = true,
        deferDuringCalls: Bool = true,
        deferDuringCalendarEvents: Bool = false,
        postCallGraceMinutes: Int = 2,
        scheduleWindowEnabled: Bool = false,
        scheduleStartHour: Int = 9,
        scheduleStartMinute: Int = 0,
        scheduleEndHour: Int = 22,
        scheduleEndMinute: Int = 0,
        playChimeSound: Bool = true,
        showExerciseGuide: Bool = true,
        customBreakMessage: String = "起身活动一下，让眼睛和肩颈放松片刻",
        workMode: StandLockWorkMode = .standLock,
        pomodoroFocusMinutes: Int = 25,
        pomodoroShortBreakMinutes: Int = 5,
        pomodoroLongBreakMinutes: Int = 15,
        pomodoroRoundsBeforeLongBreak: Int = 4,
        pomodoroAutoStartBreaks: Bool = true,
        pomodoroAutoStartNextFocus: Bool = false,
        pomodoroUseBreakOverlay: Bool = true,
        pomodoroTaskLabel: String = "",
        pomodoroPreferencesVersion: Int = StandLockConfig.currentPomodoroPreferencesVersion
    ) {
        self.workIntervalMinutes = Self.clampWorkMinutes(workIntervalMinutes)
        self.breakDurationSeconds = Self.clampBreakSeconds(breakDurationSeconds)
        self.enforcementMode = enforcementMode
        self.confirmationPhrase = Self.sanitizeConfirmationPhrase(confirmationPhrase)
        self.preBreakNoticeEnabled = preBreakNoticeEnabled
        self.preBreakNoticeSeconds = max(10, min(120, preBreakNoticeSeconds))
        self.idleAutoCreditEnabled = idleAutoCreditEnabled
        self.deferDuringCalls = deferDuringCalls
        self.deferDuringCalendarEvents = deferDuringCalendarEvents
        self.postCallGraceMinutes = max(0, min(10, postCallGraceMinutes))
        self.scheduleWindowEnabled = scheduleWindowEnabled
        self.scheduleStartHour = max(0, min(23, scheduleStartHour))
        self.scheduleStartMinute = max(0, min(59, scheduleStartMinute))
        self.scheduleEndHour = max(0, min(23, scheduleEndHour))
        self.scheduleEndMinute = max(0, min(59, scheduleEndMinute))
        self.playChimeSound = playChimeSound
        self.showExerciseGuide = showExerciseGuide
        self.customBreakMessage = customBreakMessage
        self.workMode = workMode
        self.pomodoroFocusMinutes = Self.clampPomodoroFocusMinutes(pomodoroFocusMinutes)
        self.pomodoroShortBreakMinutes = Self.clampPomodoroShortBreakMinutes(pomodoroShortBreakMinutes)
        self.pomodoroLongBreakMinutes = Self.clampPomodoroLongBreakMinutes(pomodoroLongBreakMinutes)
        self.pomodoroRoundsBeforeLongBreak = Self.clampPomodoroRoundsBeforeLongBreak(pomodoroRoundsBeforeLongBreak)
        self.pomodoroAutoStartBreaks = pomodoroAutoStartBreaks
        self.pomodoroAutoStartNextFocus = pomodoroAutoStartNextFocus
        self.pomodoroUseBreakOverlay = pomodoroUseBreakOverlay
        self.pomodoroTaskLabel = pomodoroTaskLabel
        self.pomodoroPreferencesVersion = pomodoroPreferencesVersion
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let def = StandLockConfig()
        self.workIntervalMinutes = Self.clampWorkMinutes(try c.decodeIfPresent(Int.self, forKey: .workIntervalMinutes) ?? def.workIntervalMinutes)
        self.breakDurationSeconds = Self.clampBreakSeconds(try c.decodeIfPresent(Int.self, forKey: .breakDurationSeconds) ?? def.breakDurationSeconds)
        self.enforcementMode = try c.decodeIfPresent(StandLockEnforcementMode.self, forKey: .enforcementMode) ?? def.enforcementMode
        let phrase = try c.decodeIfPresent(String.self, forKey: .confirmationPhrase) ?? def.confirmationPhrase
        self.confirmationPhrase = Self.sanitizeConfirmationPhrase(phrase)
        self.preBreakNoticeEnabled = try c.decodeIfPresent(Bool.self, forKey: .preBreakNoticeEnabled) ?? def.preBreakNoticeEnabled
        self.preBreakNoticeSeconds = max(10, min(120, try c.decodeIfPresent(Int.self, forKey: .preBreakNoticeSeconds) ?? def.preBreakNoticeSeconds))
        self.idleAutoCreditEnabled = try c.decodeIfPresent(Bool.self, forKey: .idleAutoCreditEnabled) ?? def.idleAutoCreditEnabled
        self.deferDuringCalls = try c.decodeIfPresent(Bool.self, forKey: .deferDuringCalls) ?? def.deferDuringCalls
        self.deferDuringCalendarEvents = try c.decodeIfPresent(Bool.self, forKey: .deferDuringCalendarEvents) ?? def.deferDuringCalendarEvents
        self.postCallGraceMinutes = max(0, min(10, try c.decodeIfPresent(Int.self, forKey: .postCallGraceMinutes) ?? def.postCallGraceMinutes))
        self.scheduleWindowEnabled = try c.decodeIfPresent(Bool.self, forKey: .scheduleWindowEnabled) ?? def.scheduleWindowEnabled
        self.scheduleStartHour = max(0, min(23, try c.decodeIfPresent(Int.self, forKey: .scheduleStartHour) ?? def.scheduleStartHour))
        self.scheduleStartMinute = max(0, min(59, try c.decodeIfPresent(Int.self, forKey: .scheduleStartMinute) ?? def.scheduleStartMinute))
        self.scheduleEndHour = max(0, min(23, try c.decodeIfPresent(Int.self, forKey: .scheduleEndHour) ?? def.scheduleEndHour))
        self.scheduleEndMinute = max(0, min(59, try c.decodeIfPresent(Int.self, forKey: .scheduleEndMinute) ?? def.scheduleEndMinute))
        self.playChimeSound = try c.decodeIfPresent(Bool.self, forKey: .playChimeSound) ?? def.playChimeSound
        self.showExerciseGuide = try c.decodeIfPresent(Bool.self, forKey: .showExerciseGuide) ?? def.showExerciseGuide
        self.customBreakMessage = try c.decodeIfPresent(String.self, forKey: .customBreakMessage) ?? def.customBreakMessage
        self.workMode = try c.decodeIfPresent(StandLockWorkMode.self, forKey: .workMode) ?? def.workMode
        self.pomodoroFocusMinutes = Self.clampPomodoroFocusMinutes(
            try c.decodeIfPresent(Int.self, forKey: .pomodoroFocusMinutes) ?? def.pomodoroFocusMinutes
        )
        self.pomodoroShortBreakMinutes = Self.clampPomodoroShortBreakMinutes(
            try c.decodeIfPresent(Int.self, forKey: .pomodoroShortBreakMinutes) ?? def.pomodoroShortBreakMinutes
        )
        self.pomodoroLongBreakMinutes = Self.clampPomodoroLongBreakMinutes(
            try c.decodeIfPresent(Int.self, forKey: .pomodoroLongBreakMinutes) ?? def.pomodoroLongBreakMinutes
        )
        self.pomodoroRoundsBeforeLongBreak = Self.clampPomodoroRoundsBeforeLongBreak(
            try c.decodeIfPresent(Int.self, forKey: .pomodoroRoundsBeforeLongBreak) ?? def.pomodoroRoundsBeforeLongBreak
        )
        let decodedPrefVersion = try c.decodeIfPresent(Int.self, forKey: .pomodoroPreferencesVersion) ?? 1
        if decodedPrefVersion < Self.currentPomodoroPreferencesVersion {
            self.pomodoroAutoStartBreaks = true
            self.pomodoroUseBreakOverlay = true
            self.pomodoroPreferencesVersion = Self.currentPomodoroPreferencesVersion
        } else {
            self.pomodoroAutoStartBreaks = try c.decodeIfPresent(Bool.self, forKey: .pomodoroAutoStartBreaks) ?? def.pomodoroAutoStartBreaks
            self.pomodoroUseBreakOverlay = try c.decodeIfPresent(Bool.self, forKey: .pomodoroUseBreakOverlay) ?? def.pomodoroUseBreakOverlay
            self.pomodoroPreferencesVersion = decodedPrefVersion
        }
        self.pomodoroAutoStartNextFocus = try c.decodeIfPresent(Bool.self, forKey: .pomodoroAutoStartNextFocus) ?? def.pomodoroAutoStartNextFocus
        self.pomodoroTaskLabel = try c.decodeIfPresent(String.self, forKey: .pomodoroTaskLabel) ?? def.pomodoroTaskLabel
    }

    public var workIntervalSeconds: Int {
        Self.clampWorkMinutes(workIntervalMinutes) * 60
    }

    public var matchingPreset: StandLockPreset? {
        StandLockPreset.allCases.first {
            $0.workIntervalMinutes == workIntervalMinutes && $0.breakDurationSeconds == breakDurationSeconds
        }
    }

    public var matchingPomodoroPreset: PomodoroPreset? {
        PomodoroPreset.allCases.first {
            $0.focusMinutes == pomodoroFocusMinutes
                && $0.shortBreakMinutes == pomodoroShortBreakMinutes
                && $0.longBreakMinutes == pomodoroLongBreakMinutes
                && $0.roundsBeforeLongBreak == pomodoroRoundsBeforeLongBreak
        }
    }

    public func pomodoroDurationSeconds(for phase: PomodoroPhase) -> Int {
        switch phase {
        case .focus:
            return Self.clampPomodoroFocusMinutes(pomodoroFocusMinutes) * 60
        case .shortBreak:
            return Self.clampPomodoroShortBreakMinutes(pomodoroShortBreakMinutes) * 60
        case .longBreak:
            return Self.clampPomodoroLongBreakMinutes(pomodoroLongBreakMinutes) * 60
        }
    }

    public var scheduleWindowLabel: String {
        String(format: "%02d:%02d – %02d:%02d", scheduleStartHour, scheduleStartMinute, scheduleEndHour, scheduleEndMinute)
    }

    public func isWithinScheduleWindow(at date: Date = Date(), calendar: Calendar = .current) -> Bool {
        guard scheduleWindowEnabled else { return true }
        let comps = calendar.dateComponents([.hour, .minute], from: date)
        let nowMin = (comps.hour ?? 0) * 60 + (comps.minute ?? 0)
        let startMin = scheduleStartHour * 60 + scheduleStartMinute
        let endMin = scheduleEndHour * 60 + scheduleEndMinute
        if startMin == endMin {
            return true
        }
        if startMin < endMin {
            return nowMin >= startMin && nowMin < endMin
        }
        // Overnight window (e.g. 22:00 – 06:00)
        return nowMin >= startMin || nowMin < endMin
    }

    public mutating func clampValues() {
        workIntervalMinutes = Self.clampWorkMinutes(workIntervalMinutes)
        breakDurationSeconds = Self.clampBreakSeconds(breakDurationSeconds)
        preBreakNoticeSeconds = max(10, min(120, preBreakNoticeSeconds))
        postCallGraceMinutes = max(0, min(10, postCallGraceMinutes))
        scheduleStartHour = max(0, min(23, scheduleStartHour))
        scheduleStartMinute = max(0, min(59, scheduleStartMinute))
        scheduleEndHour = max(0, min(23, scheduleEndHour))
        scheduleEndMinute = max(0, min(59, scheduleEndMinute))
        let trimmedPhrase = confirmationPhrase.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedPhrase.isEmpty || trimmedPhrase == Self.legacyShortConfirmationPhrase {
            confirmationPhrase = Self.defaultConfirmationPhrase
        }
        pomodoroFocusMinutes = Self.clampPomodoroFocusMinutes(pomodoroFocusMinutes)
        pomodoroShortBreakMinutes = Self.clampPomodoroShortBreakMinutes(pomodoroShortBreakMinutes)
        pomodoroLongBreakMinutes = Self.clampPomodoroLongBreakMinutes(pomodoroLongBreakMinutes)
        pomodoroRoundsBeforeLongBreak = Self.clampPomodoroRoundsBeforeLongBreak(pomodoroRoundsBeforeLongBreak)
    }

    public static func clampWorkMinutes(_ value: Int) -> Int {
        max(5, min(180, value))
    }

    public static func clampBreakSeconds(_ value: Int) -> Int {
        max(15, min(900, value))
    }

    public static func clampPomodoroFocusMinutes(_ value: Int) -> Int {
        max(5, min(120, value))
    }

    public static func clampPomodoroShortBreakMinutes(_ value: Int) -> Int {
        max(1, min(30, value))
    }

    public static func clampPomodoroLongBreakMinutes(_ value: Int) -> Int {
        max(5, min(60, value))
    }

    public static func clampPomodoroRoundsBeforeLongBreak(_ value: Int) -> Int {
        max(2, min(8, value))
    }
}

public struct StandLockStats: Codable, Equatable, Sendable {
    public var dayKey: String
    public var todayCompleted: Int
    public var todaySkipped: Int
    public var currentStreakDays: Int
    public var bestStreakDays: Int
    public var consecutiveCompleted: Int
    public var totalCompleted: Int
    public var totalBreakSeconds: Int
    public var lastCompletedDayKey: String?
    public var todayPomodoros: Int
    public var todayFocusSeconds: Int
    public var totalPomodoros: Int

    public init(
        dayKey: String = StandLockStats.todayKey(),
        todayCompleted: Int = 0,
        todaySkipped: Int = 0,
        currentStreakDays: Int = 0,
        bestStreakDays: Int = 0,
        consecutiveCompleted: Int = 0,
        totalCompleted: Int = 0,
        totalBreakSeconds: Int = 0,
        lastCompletedDayKey: String? = nil,
        todayPomodoros: Int = 0,
        todayFocusSeconds: Int = 0,
        totalPomodoros: Int = 0
    ) {
        self.dayKey = dayKey
        self.todayCompleted = max(0, todayCompleted)
        self.todaySkipped = max(0, todaySkipped)
        self.currentStreakDays = max(0, currentStreakDays)
        self.bestStreakDays = max(0, bestStreakDays)
        self.consecutiveCompleted = max(0, consecutiveCompleted)
        self.totalCompleted = max(0, totalCompleted)
        self.totalBreakSeconds = max(0, totalBreakSeconds)
        self.lastCompletedDayKey = lastCompletedDayKey
        self.todayPomodoros = max(0, todayPomodoros)
        self.todayFocusSeconds = max(0, todayFocusSeconds)
        self.totalPomodoros = max(0, totalPomodoros)
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let today = Self.todayKey()
        self.dayKey = try c.decodeIfPresent(String.self, forKey: .dayKey) ?? today
        self.todayCompleted = max(0, try c.decodeIfPresent(Int.self, forKey: .todayCompleted) ?? 0)
        self.todaySkipped = max(0, try c.decodeIfPresent(Int.self, forKey: .todaySkipped) ?? 0)
        self.currentStreakDays = max(0, try c.decodeIfPresent(Int.self, forKey: .currentStreakDays) ?? 0)
        self.bestStreakDays = max(0, try c.decodeIfPresent(Int.self, forKey: .bestStreakDays) ?? 0)
        self.consecutiveCompleted = max(0, try c.decodeIfPresent(Int.self, forKey: .consecutiveCompleted) ?? 0)
        self.totalCompleted = max(0, try c.decodeIfPresent(Int.self, forKey: .totalCompleted) ?? 0)
        self.totalBreakSeconds = max(0, try c.decodeIfPresent(Int.self, forKey: .totalBreakSeconds) ?? 0)
        self.lastCompletedDayKey = try c.decodeIfPresent(String.self, forKey: .lastCompletedDayKey)
        self.todayPomodoros = max(0, try c.decodeIfPresent(Int.self, forKey: .todayPomodoros) ?? 0)
        self.todayFocusSeconds = max(0, try c.decodeIfPresent(Int.self, forKey: .todayFocusSeconds) ?? 0)
        self.totalPomodoros = max(0, try c.decodeIfPresent(Int.self, forKey: .totalPomodoros) ?? 0)
    }

    public static func todayKey(for date: Date = Date(), calendar: Calendar = .current) -> String {
        let comps = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", comps.year ?? 1970, comps.month ?? 1, comps.day ?? 1)
    }

    public static func daysBetween(_ fromKey: String, _ toKey: String, calendar: Calendar = .current) -> Int? {
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "yyyy-MM-dd"
        guard let d1 = formatter.date(from: fromKey), let d2 = formatter.date(from: toKey) else {
            return nil
        }
        return calendar.dateComponents([.day], from: d1, to: d2).day
    }

    @discardableResult
    public mutating func rolloverIfNeeded(now: Date = Date(), calendar: Calendar = .current) -> Bool {
        let today = Self.todayKey(for: now, calendar: calendar)
        guard dayKey != today else { return false }
        dayKey = today
        todayCompleted = 0
        todaySkipped = 0
        todayPomodoros = 0
        todayFocusSeconds = 0
        if let last = lastCompletedDayKey,
           let gap = Self.daysBetween(last, today, calendar: calendar),
           gap > 1 {
            currentStreakDays = 0
        }
        return true
    }

    public mutating func recordCompleted(durationSeconds: Int, now: Date = Date(), calendar: Calendar = .current) {
        rolloverIfNeeded(now: now, calendar: calendar)
        let today = Self.todayKey(for: now, calendar: calendar)
        todayCompleted += 1
        consecutiveCompleted += 1
        totalCompleted += 1
        totalBreakSeconds += max(0, durationSeconds)

        if lastCompletedDayKey != today {
            if let last = lastCompletedDayKey,
               let gap = Self.daysBetween(last, today, calendar: calendar),
               gap == 1 {
                currentStreakDays += 1
            } else {
                currentStreakDays = 1
            }
            lastCompletedDayKey = today
            if currentStreakDays > bestStreakDays {
                bestStreakDays = currentStreakDays
            }
        }
    }

    public mutating func recordSkipped(now: Date = Date(), calendar: Calendar = .current) {
        rolloverIfNeeded(now: now, calendar: calendar)
        todaySkipped += 1
        consecutiveCompleted = 0
    }

    public mutating func recordPomodoroCompleted(focusSeconds: Int, now: Date = Date(), calendar: Calendar = .current) {
        rolloverIfNeeded(now: now, calendar: calendar)
        todayPomodoros += 1
        todayFocusSeconds += max(0, focusSeconds)
        totalPomodoros += 1
    }
}

// MARK: - StandLockModule

/// Smart Break & Posture Reminder module absorbing StandLock (`yagizdo/StandLock`, MIT):
/// - Idle-aware & screen-lock-aware work/break scheduler (`CGEventSourceSecondsSinceLastEventType`)
/// - Smart meeting/call auto-deferral via CoreAudio input devices, CoreMediaIO cameras, and optional EventKit
/// - Non-intrusive pre-break floating countdown HUD with quick snooze / break / skip
/// - Multi-monitor full-screen break overlay (`NSScreen.screens`) with 25 localized stretch exercises
///   and 3 enforcement modes (Gentle / Confirm / Strict with emergency exit `⌘⌥⇧ESC`).
@MainActor
public final class StandLockModule: NSObject, ObservableObject, @preconcurrency KKModule {
    public let id: String = "standlock"
    public let name: String = "久坐提醒"
    public let icon: String = "figure.stand"

    // MARK: - Public Published State

    @Published public private(set) var isRunning: Bool = false
    @Published public private(set) var isBreakActive: Bool = false
    @Published public private(set) var isPaused: Bool = false
    @Published public private(set) var isDeferredByCall: Bool = false
    @Published public private(set) var secondsUntilNextBreak: Int
    @Published public private(set) var breakRemainingSeconds: Int = 0
    @Published public var config: StandLockConfig {
        didSet {
            guard !isApplyingClampedConfig else { return }
            var sanitized = config
            sanitized.clampValues()
            if sanitized != config {
                isApplyingClampedConfig = true
                config = sanitized
                isApplyingClampedConfig = false
            }
            persistConfig()
            handleConfigChanged(old: oldValue, new: config)
        }
    }
    @Published public private(set) var stats: StandLockStats

    @Published public private(set) var currentExercise: StandLockExercise
    @Published public private(set) var deferralReason: String? = nil
    @Published public private(set) var isOutsideScheduleWindow: Bool = false
    @Published public private(set) var isPreBreakHUDVisible: Bool = false
    @Published public private(set) var lastStatusNote: String? = nil

    // MARK: - Pomodoro Published State

    @Published public private(set) var pomodoroPhase: PomodoroPhase = .focus
    @Published public private(set) var pomodoroRunState: PomodoroRunState = .idle
    @Published public private(set) var pomodoroRemainingSeconds: Int
    @Published public private(set) var pomodoroCompletedRoundsInCycle: Int = 0

    public var isPomodoroMode: Bool {
        config.workMode == .pomodoro
    }

    /// Minimum continuous zero-input duration required before auto-crediting an unlocked away episode.
    /// Prevents short 20s eye-care breaks or 2-minute reading pauses from falsely wiping work progress.
    public var effectiveIdleAutoCreditThresholdSeconds: Double {
        max(Double(config.breakDurationSeconds), 180.0)
    }

    // MARK: - Computed Menu Bar Label

    public var menuBarCountdownText: String {
        if !isRunning {
            return "已停用"
        }
        if isPomodoroMode {
            switch pomodoroRunState {
            case .idle:
                return "番茄待机"
            case .running:
                return "\(pomodoroPhase.shortMenuBarPrefix) \(Self.formatCompactBreakCountdown(pomodoroRemainingSeconds))"
            case .paused:
                return "暂停 \(Self.formatCompactBreakCountdown(pomodoroRemainingSeconds))"
            case .awaitingNextPhase:
                return "待\(pomodoroPhase.shortMenuBarPrefix)"
            }
        }
        if isBreakActive {
            return "休息 \(Self.formatCompactBreakCountdown(breakRemainingSeconds))"
        }
        if isPaused {
            return "暂停"
        }
        if isDeferredByCall {
            return "通话中"
        }
        if isOutsideScheduleWindow {
            return "静默"
        }
        let secs = max(0, secondsUntilNextBreak)
        if secs >= 3600 {
            let h = secs / 3600
            let m = (secs % 3600) / 60
            return m > 0 ? "\(h)h\(m)m" : "\(h)h"
        }
        if secs >= 60 {
            return "\((secs + 59) / 60)m"
        }
        return "\(secs)s"
    }

    public var isCalendarAuthorized: Bool {
        EKEventStore.authorizationStatus(for: .event) == .fullAccess
    }

    // MARK: - Private Engine State

    private static let hudNotificationName = Notification.Name("com.kang.kktool.ui.showHUD")
    private let configFileURL: URL
    private let statsFileURL: URL
    private let timerQueue = DispatchQueue(label: "com.kang.kktool.standlock.timer", qos: .userInitiated)
    private let probeQueue = DispatchQueue(label: "com.kang.kktool.standlock.probe", qos: .utility)

    private var tickTimer: DispatchSourceTimer?
    private var backgroundActivityToken: NSObjectProtocol?
    private var lastTickWallTime: Date?
    private var tickResidualSeconds: TimeInterval = 0
    private var lastBreakEndedAt: Date?
    private var tickCounter: Int = 0
    private var isApplyingClampedConfig: Bool = false

    private var preBreakDismissedForCurrentCycle: Bool = false
    private var hasCreditedCurrentIdleEpisode: Bool = false
    private var pendingAutoCreditReturnToast: Bool = false
    private var currentBreakPlannedDuration: Int = 120

    private var isScreenLocked: Bool = false
    private var screenLockedAt: Date?
    private var systemSleptAt: Date?

    private var lastCallProbeTime: Date = .distantPast
    private var cachedCallActive: Bool = false
    private var cachedCallDetail: String? = nil
    private var callGraceUntil: Date? = nil
    private var callProbeInFlight: Bool = false
    private var micSustainedSince: Date? = nil

    private var lastCalendarCheckTime: Date = .distantPast
    private var cachedCalendarBusy: Bool = false
    private var calendarProbeInFlight: Bool = false
    private nonisolated static let calendarEventStore = EKEventStore()

    private var workspaceObservers: [NSObjectProtocol] = []
    private var distributedObservers: [NSObjectProtocol] = []
    private var screenParamObserver: NSObjectProtocol?

    private var preBreakHUDController: StandLockPreBreakHUDController?
    private var overlayController: StandLockOverlayController?
    private var isPomodoroBreakOverlayActive: Bool = false

    // MARK: - Init & Deinit

    public convenience override init() {
        self.init(storageDirectory: nil)
    }

    public init(storageDirectory: URL?) {
        let baseDir = storageDirectory ?? FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".kktool", isDirectory: true)
        self.configFileURL = baseDir.appendingPathComponent("standlock_config.json")
        self.statsFileURL = baseDir.appendingPathComponent("standlock_stats.json")

        let rawConfigData = try? Data(contentsOf: configFileURL)
        let needsPrefVersionMigration = rawConfigData.flatMap { String(data: $0, encoding: .utf8) }.map { !$0.contains("pomodoroPreferencesVersion") } ?? false
        let loadedConfig = Self.loadJSON(StandLockConfig.self, from: configFileURL) ?? StandLockConfig()
        var loadedStats = Self.loadJSON(StandLockStats.self, from: statsFileURL) ?? StandLockStats()
        loadedStats.rolloverIfNeeded()

        self.config = loadedConfig
        self.stats = loadedStats
        self.secondsUntilNextBreak = loadedConfig.workIntervalSeconds
        self.pomodoroRemainingSeconds = loadedConfig.pomodoroDurationSeconds(for: .focus)
        self.currentExercise = StandLockExercise.builtIn.randomElement() ?? StandLockExercise.builtIn[0]

        super.init()
        if needsPrefVersionMigration {
            persistConfig()
        }
    }

    deinit {
        tickTimer?.cancel()
        tickTimer = nil
        if let token = backgroundActivityToken {
            ProcessInfo.processInfo.endActivity(token)
            backgroundActivityToken = nil
        }
        for obs in workspaceObservers {
            NSWorkspace.shared.notificationCenter.removeObserver(obs)
        }
        for obs in distributedObservers {
            DistributedNotificationCenter.default().removeObserver(obs)
        }
        if let obs = screenParamObserver {
            NotificationCenter.default.removeObserver(obs)
        }
    }

    // MARK: - KKModule Lifecycle

    public func start() {
        guard !isRunning else { return }
        isRunning = true
        if stats.rolloverIfNeeded() {
            persistStats()
        }
        if secondsUntilNextBreak <= 0 {
            secondsUntilNextBreak = config.workIntervalSeconds
        }
        lastTickWallTime = Date()
        tickResidualSeconds = 0
        installSystemObservers()
        startTickTimer()
        if isPomodoroMode {
            isOutsideScheduleWindow = false
        } else {
            refreshScheduleWindowState()
        }
        syncBackgroundActivityAssertion()
    }

    public func stop() {
        guard isRunning else { return }
        isRunning = false
        stopTickTimer()
        releaseBackgroundActivityAssertion()
        lastTickWallTime = nil
        tickResidualSeconds = 0
        removeSystemObservers()
        dismissPreBreakHUD()
        if isBreakActive {
            isBreakActive = false
            breakRemainingSeconds = 0
            dismissBreakOverlay()
        }
        if isPomodoroBreakOverlayActive {
            dismissPomodoroBreakOverlay()
        }
        if pomodoroRunState == .running {
            pomodoroRunState = .paused
        }
        isDeferredByCall = false
        deferralReason = nil
        callGraceUntil = nil
    }

    // MARK: - Hotkeys & MCP Tools

    public var hotkeyActions: [KKHotkeyAction] {
        [
            KKHotkeyAction(
                id: "standlock.break_now",
                title: "立即开始久坐休息",
                defaultKeyCode: nil,
                defaultModifiers: nil,
                handler: { [weak self] in
                    Task { @MainActor in
                        self?.startBreakNow()
                    }
                }
            ),
            KKHotkeyAction(
                id: "standlock.toggle_pause",
                title: "暂停 / 恢复久坐提醒",
                defaultKeyCode: nil,
                defaultModifiers: nil,
                handler: { [weak self] in
                    Task { @MainActor in
                        self?.togglePause()
                    }
                }
            )
        ]
    }

    public var mcpTools: [KKMCPTool] {
        [
            KKMCPTool(
                name: "standlock_status",
                description: "查询久坐提醒（StandLock）当前倒计时、休息状态、通话推迟状态、配置与今日/连续统计。",
                inputSchema: [
                    "type": "object",
                    "properties": [:]
                ],
                isWriteOperation: false,
                handler: { [weak self] _ in
                    guard let self else { throw KKError("StandLockModule unavailable") }
                    return await MainActor.run {
                        self.statusPayload()
                    }
                }
            ),
            KKMCPTool(
                name: "standlock_take_break",
                description: "立即开始一次全屏久坐休息与拉伸引导。",
                inputSchema: [
                    "type": "object",
                    "properties": [:]
                ],
                isWriteOperation: true,
                handler: { [weak self] _ in
                    guard let self else { throw KKError("StandLockModule unavailable") }
                    return await MainActor.run {
                        self.startBreakNow()
                        return self.statusPayload()
                    }
                }
            ),
            KKMCPTool(
                name: "standlock_snooze",
                description: "将下一次久坐休息推迟指定分钟数（默认 5 分钟）。",
                inputSchema: [
                    "type": "object",
                    "properties": [
                        "minutes": [
                            "type": "integer",
                            "description": "推迟分钟数（1–120，默认 5）",
                            "default": 5
                        ]
                    ]
                ],
                isWriteOperation: true,
                handler: { [weak self] args in
                    guard let self else { throw KKError("StandLockModule unavailable") }
                    let rawMinutes = (args["minutes"] as? Int)
                        ?? (args["minutes"] as? Double).map(Int.init)
                        ?? 5
                    let clamped = max(1, min(120, rawMinutes))
                    return await MainActor.run {
                        self.snooze(minutes: clamped)
                        return self.statusPayload()
                    }
                }
            ),
            KKMCPTool(
                name: "standlock_pause",
                description: "暂停或恢复久坐提醒计时器。",
                inputSchema: [
                    "type": "object",
                    "properties": [
                        "paused": [
                            "type": "boolean",
                            "description": "true 暂停，false 恢复"
                        ]
                    ],
                    "required": ["paused"]
                ],
                isWriteOperation: true,
                handler: { [weak self] args in
                    guard let self else { throw KKError("StandLockModule unavailable") }
                    guard let paused = args["paused"] as? Bool else {
                        throw KKError("缺少布尔参数 paused", code: -32602)
                    }
                    return await MainActor.run {
                        self.setPaused(paused)
                        return self.statusPayload()
                    }
                }
            )
        ]
    }

    public func handleURL(_ url: URL) -> Bool {
        guard let comps = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return false
        }
        let action = comps.queryItems?.first(where: { $0.name == "action" })?.value?.lowercased()
        switch action {
        case "break", "start":
            startBreakNow()
            return true
        case "snooze":
            let mins = comps.queryItems?.first(where: { $0.name == "minutes" })?.value.flatMap(Int.init) ?? 5
            snooze(minutes: mins)
            return true
        case "pause":
            setPaused(true)
            return true
        case "resume":
            setPaused(false)
            return true
        case "reset":
            resetTimer()
            return true
        case "pomodoro_start":
            startOrResumePomodoro()
            return true
        case "pomodoro_pause":
            pausePomodoro()
            return true
        case "pomodoro_toggle":
            togglePomodoroPlayPause()
            return true
        case "pomodoro_skip":
            skipPomodoroPhase()
            return true
        case "pomodoro_reset":
            resetPomodoroCycle()
            return true
        default:
            return false
        }
    }

    // MARK: - Work Mode & Pomodoro Controls

    public func switchWorkMode(to mode: StandLockWorkMode) {
        guard config.workMode != mode else { return }
        var updated = config
        updated.workMode = mode
        config = updated
    }

    public func startOrResumePomodoro() {
        if config.workMode != .pomodoro {
            switchWorkMode(to: .pomodoro)
        }
        if !isRunning {
            start()
        }
        guard pomodoroRunState != .running else { return }

        if pomodoroRemainingSeconds <= 0 {
            pomodoroRemainingSeconds = config.pomodoroDurationSeconds(for: pomodoroPhase)
        }
        let wasPaused = (pomodoroRunState == .paused)
        pomodoroRunState = .running
        lastTickWallTime = Date()
        ensureTickTimerRunning()

        if pomodoroPhase == .shortBreak || pomodoroPhase == .longBreak {
            if config.pomodoroUseBreakOverlay {
                presentPomodoroBreakOverlay()
            }
            lastStatusNote = wasPaused ? "已继续\(pomodoroPhase.title)" : "已开始\(pomodoroPhase.title)"
        } else {
            dismissPomodoroBreakOverlay()
            lastStatusNote = wasPaused ? "已继续专注" : "专注计时已开始"
        }
    }

    public func pausePomodoro() {
        guard pomodoroRunState == .running else { return }
        pomodoroRunState = .paused
        if isPomodoroBreakOverlayActive {
            dismissPomodoroBreakOverlay()
        }
        lastStatusNote = nil
        postHUD("番茄计时已暂停", style: "info", icon: "timer")
    }

    public func togglePomodoroPlayPause() {
        if pomodoroRunState == .running {
            pausePomodoro()
        } else {
            startOrResumePomodoro()
        }
    }

    public func skipPomodoroPhase() {
        switch pomodoroPhase {
        case .focus:
            dismissPomodoroBreakOverlay()
            let nextPhase: PomodoroPhase = pomodoroCompletedRoundsInCycle >= config.pomodoroRoundsBeforeLongBreak
                ? .longBreak
                : .shortBreak
            pomodoroPhase = nextPhase
            pomodoroRemainingSeconds = config.pomodoroDurationSeconds(for: nextPhase)
            if config.pomodoroAutoStartBreaks {
                if !isRunning {
                    start()
                }
                pomodoroRunState = .running
                lastTickWallTime = Date()
                ensureTickTimerRunning()
                if config.pomodoroUseBreakOverlay {
                    presentPomodoroBreakOverlay()
                }
                lastStatusNote = "已跳过专注，进入\(nextPhase.title)"
            } else {
                pomodoroRunState = .awaitingNextPhase
                lastStatusNote = "已跳过专注，等待开始\(nextPhase.title)"
            }
            postHUD("已跳过本段专注", subtitle: "下一段：\(nextPhase.title)", style: "info", icon: "timer")

        case .shortBreak, .longBreak:
            finishPomodoroBreakPhase(skipped: true)
        }
    }

    public func resetPomodoroCurrentPhase() {
        dismissPomodoroBreakOverlay()
        pomodoroRemainingSeconds = config.pomodoroDurationSeconds(for: pomodoroPhase)
        pomodoroRunState = (pomodoroPhase == .focus && pomodoroCompletedRoundsInCycle == 0) ? .idle : .awaitingNextPhase
        lastStatusNote = "已重置当前\(pomodoroPhase.shortMenuBarPrefix)阶段"
    }

    public func resetPomodoroCycle() {
        dismissPomodoroBreakOverlay()
        pomodoroPhase = .focus
        pomodoroRunState = .idle
        pomodoroCompletedRoundsInCycle = 0
        pomodoroRemainingSeconds = config.pomodoroDurationSeconds(for: .focus)
        lastStatusNote = nil
        postHUD("已重置本轮番茄钟", style: "info", icon: "timer")
    }

    public func applyPomodoroPreset(_ preset: PomodoroPreset) {
        var updated = config
        updated.pomodoroFocusMinutes = preset.focusMinutes
        updated.pomodoroShortBreakMinutes = preset.shortBreakMinutes
        updated.pomodoroLongBreakMinutes = preset.longBreakMinutes
        updated.pomodoroRoundsBeforeLongBreak = preset.roundsBeforeLongBreak
        config = updated

        let phaseSecs = updated.pomodoroDurationSeconds(for: pomodoroPhase)
        if pomodoroRunState == .idle || pomodoroRunState == .awaitingNextPhase {
            pomodoroRemainingSeconds = phaseSecs
        } else if pomodoroRemainingSeconds > phaseSecs {
            pomodoroRemainingSeconds = phaseSecs
        }
        lastStatusNote = nil
        postHUD("已切换为 \(preset.title)", style: "info", icon: "timer")
    }

    /// Deterministic helper for unit tests to advance active Pomodoro timer without wall-clock waiting.
    public func advancePomodoroForTesting(seconds: Int) {
        guard isPomodoroMode, seconds > 0 else { return }
        advancePomodoroCountdown(by: seconds)
    }

    private func advancePomodoroCountdown(by seconds: Int) {
        var delta = max(0, seconds)
        while delta > 0 && isPomodoroMode && pomodoroRunState == .running {
            if pomodoroRemainingSeconds > delta {
                pomodoroRemainingSeconds -= delta
                delta = 0
            } else {
                delta -= max(0, pomodoroRemainingSeconds)
                pomodoroRemainingSeconds = 0
                handlePomodoroPhaseCompleted()
            }
        }
    }

    private func handlePomodoroPhaseCompleted() {
        switch pomodoroPhase {
        case .focus:
            completePomodoroFocusPhase()
        case .shortBreak, .longBreak:
            finishPomodoroBreakPhase(skipped: false)
        }
    }

    private func completePomodoroFocusPhase() {
        let focusSeconds = config.pomodoroFocusMinutes * 60
        stats.recordPomodoroCompleted(focusSeconds: focusSeconds)
        persistStats()

        if config.playChimeSound {
            NSSound(named: NSSound.Name("Glass"))?.play()
        }

        pomodoroCompletedRoundsInCycle += 1
        let nextPhase: PomodoroPhase = pomodoroCompletedRoundsInCycle >= config.pomodoroRoundsBeforeLongBreak
            ? .longBreak
            : .shortBreak
        pomodoroPhase = nextPhase
        pomodoroRemainingSeconds = config.pomodoroDurationSeconds(for: nextPhase)

        postHUD(
            "完成 1 个番茄",
            subtitle: "今日已完成 \(stats.todayPomodoros) 个 · 下一段：\(nextPhase.title)",
            style: "success",
            icon: "timer"
        )

        if config.pomodoroAutoStartBreaks {
            pomodoroRunState = .running
            lastTickWallTime = Date()
            lastStatusNote = "专注完成，已自动开始\(nextPhase.title)"
            if config.pomodoroUseBreakOverlay {
                presentPomodoroBreakOverlay()
            }
        } else {
            pomodoroRunState = .awaitingNextPhase
            dismissPomodoroBreakOverlay()
            lastStatusNote = "专注完成，等待开始\(nextPhase.title)"
        }
    }

    private func finishPomodoroBreakPhase(skipped: Bool) {
        let wasLongBreak = (pomodoroPhase == .longBreak)
        let finishedTitle = pomodoroPhase.title
        dismissPomodoroBreakOverlay()

        if wasLongBreak {
            pomodoroCompletedRoundsInCycle = 0
        }
        pomodoroPhase = .focus
        pomodoroRemainingSeconds = config.pomodoroDurationSeconds(for: .focus)

        if !skipped {
            if config.playChimeSound {
                NSSound(named: NSSound.Name("Glass"))?.play()
            }
            postHUD("\(finishedTitle)结束", subtitle: "准备开始下一轮专注", style: "success", icon: "timer")
        } else {
            postHUD("已跳过\(finishedTitle)", subtitle: "已切回专注阶段", style: "info", icon: "timer")
        }

        if config.pomodoroAutoStartNextFocus {
            if !isRunning {
                start()
            }
            pomodoroRunState = .running
            lastTickWallTime = Date()
            ensureTickTimerRunning()
            lastStatusNote = skipped ? "已跳过\(finishedTitle)，已开始下一轮专注" : "\(finishedTitle)结束，已自动开始专注"
        } else {
            pomodoroRunState = .awaitingNextPhase
            lastStatusNote = skipped ? "已跳过\(finishedTitle)，等待开始专注" : "\(finishedTitle)结束，等待开始专注"
        }
    }

    // MARK: - Public Controls

    public func startBreakNow() {
        if !isRunning {
            start()
        }
        if config.workMode != .standLock {
            switchWorkMode(to: .standLock)
        }
        // Self-heal if isBreakActive ever drifted true without a live overlay in GUI mode.
        if isBreakActive && NSApp != nil && overlayController == nil {
            isBreakActive = false
            breakRemainingSeconds = 0
        }
        guard !isBreakActive else { return }

        dismissPreBreakHUD()
        preBreakDismissedForCurrentCycle = false
        hasCreditedCurrentIdleEpisode = false
        pendingAutoCreditReturnToast = false
        isScreenLocked = false
        isPaused = false
        isDeferredByCall = false
        deferralReason = nil
        callGraceUntil = nil
        lastStatusNote = nil
        lastTickWallTime = Date()
        ensureTickTimerRunning()

        currentBreakPlannedDuration = config.breakDurationSeconds
        breakRemainingSeconds = config.breakDurationSeconds
        isBreakActive = true
        nextExercise()

        if config.playChimeSound {
            NSSound(named: NSSound.Name("Tink"))?.play()
        }

        presentBreakOverlay()
    }

    public func endBreakEarly(skipped: Bool) {
        if isBreakActive {
            let elapsed = max(0, currentBreakPlannedDuration - breakRemainingSeconds)
            isBreakActive = false
            breakRemainingSeconds = 0
            dismissBreakOverlay()

            if skipped {
                stats.recordSkipped()
                lastStatusNote = "已跳过本次休息，重新开始计时"
                postHUD("已跳过本次休息", style: "info")
            } else {
                stats.recordCompleted(durationSeconds: max(elapsed, 1))
                lastStatusNote = "休息完成，保持好节奏"
                postHUD("休息完成", subtitle: "今日已完成 \(stats.todayCompleted) 次", style: "success")
            }
            persistStats()
            beginFreshWorkCycleAfterBreak()
            return
        }

        // If called from the pre-break HUD ("跳过"), skip the upcoming break cleanly.
        if skipped {
            dismissPreBreakHUD()
            stats.recordSkipped()
            persistStats()
            beginFreshWorkCycleAfterBreak()
            lastStatusNote = "已跳过即将到来的休息"
            postHUD("已跳过本次休息", style: "info")
        }
    }

    public func snooze(minutes: Int = 5) {
        let clamped = max(1, min(120, minutes))
        dismissPreBreakHUD()
        if isBreakActive {
            isBreakActive = false
            breakRemainingSeconds = 0
            dismissBreakOverlay()
        }
        isPaused = false
        isDeferredByCall = false
        deferralReason = nil
        callGraceUntil = nil
        preBreakDismissedForCurrentCycle = false
        hasCreditedCurrentIdleEpisode = false
        pendingAutoCreditReturnToast = false
        lastBreakEndedAt = Date()
        lastTickWallTime = Date()
        secondsUntilNextBreak = clamped * 60
        ensureTickTimerRunning()
        lastStatusNote = "已推迟 \(clamped) 分钟"
        postHUD("已推迟休息 \(clamped) 分钟", style: "info")
    }

    public func togglePause() {
        guard !isBreakActive else { return }
        if !isRunning {
            start()
        }
        setPaused(!isPaused)
    }

    public func setPaused(_ paused: Bool) {
        guard isPaused != paused else { return }
        isPaused = paused
        if paused {
            dismissPreBreakHUD()
            lastStatusNote = nil
            postHUD("久坐提醒已暂停", style: "info")
        } else {
            isScreenLocked = false
            hasCreditedCurrentIdleEpisode = false
            pendingAutoCreditReturnToast = false
            lastBreakEndedAt = Date()
            lastTickWallTime = Date()
            ensureTickTimerRunning()
            lastStatusNote = nil
            postHUD("久坐提醒已恢复", style: "success")
        }
    }

    public func resetTimer() {
        if !isRunning {
            start()
        }
        dismissPreBreakHUD()
        if isBreakActive {
            isBreakActive = false
            breakRemainingSeconds = 0
            dismissBreakOverlay()
        }
        isPaused = false
        isDeferredByCall = false
        deferralReason = nil
        callGraceUntil = nil
        secondsUntilNextBreak = config.workIntervalSeconds
        preBreakDismissedForCurrentCycle = false
        hasCreditedCurrentIdleEpisode = false
        pendingAutoCreditReturnToast = false
        isScreenLocked = false
        lastBreakEndedAt = Date()
        lastTickWallTime = Date()
        ensureTickTimerRunning()
        lastStatusNote = nil
        postHUD("计时已重置为 \(config.workIntervalMinutes) 分钟", style: "info")
    }

    public func applyPreset(_ preset: StandLockPreset) {
        var updated = config
        updated.workIntervalMinutes = preset.workIntervalMinutes
        updated.breakDurationSeconds = preset.breakDurationSeconds
        config = updated
        if !isBreakActive {
            secondsUntilNextBreak = updated.workIntervalSeconds
            preBreakDismissedForCurrentCycle = false
            dismissPreBreakHUD()
        }
        lastStatusNote = nil
        postHUD("已切换为 \(preset.shortTitle)", style: "info")
    }

    public func nextExercise() {
        let all = StandLockExercise.builtIn
        guard all.count > 1 else {
            if let first = all.first {
                currentExercise = first
            }
            return
        }
        let candidates = all.filter { $0.id != currentExercise.id }
        if let picked = candidates.randomElement() {
            currentExercise = picked
        }
    }

    /// Deterministic helper for unit tests to verify idle/away auto-credit reset without waiting real wall-clock time.
    @discardableResult
    public func evaluateIdleAutoCreditForTesting(idleSeconds: Double, screenLocked: Bool = false) -> Bool {
        guard !isPomodoroMode else { return false }
        guard config.idleAutoCreditEnabled, !isBreakActive, !isPaused else { return false }
        let threshold = effectiveIdleAutoCreditThresholdSeconds
        guard screenLocked || idleSeconds >= threshold else { return false }
        let spentWorkSeconds = config.workIntervalSeconds - secondsUntilNextBreak
        guard spentWorkSeconds >= 30 || secondsUntilNextBreak < config.workIntervalSeconds else { return false }
        secondsUntilNextBreak = config.workIntervalSeconds
        preBreakDismissedForCurrentCycle = false
        hasCreditedCurrentIdleEpisode = true
        lastStatusNote = "已经离开座位，本次休息算作完成"
        return true
    }

    /// Deterministic helper for unit tests to verify post-break cycle continuation even when
    /// the user kept hands off mouse/keyboard throughout the break (high system idle time).
    public func simulateNaturalBreakCompletionAndTickForTesting(systemIdleSeconds: Double) -> Int {
        isBreakActive = true
        breakRemainingSeconds = 1
        currentBreakPlannedDuration = config.breakDurationSeconds
        completeBreakNaturally()
        // Simulate 1 tick immediately after break completion with high pre-existing system idle
        let before = secondsUntilNextBreak
        advanceWorkCountdownForTesting(systemIdleSeconds: systemIdleSeconds, elapsedSeconds: 1)
        return before - secondsUntilNextBreak
    }

    private func advanceWorkCountdownForTesting(systemIdleSeconds: Double, elapsedSeconds: Int) {
        let now = Date()
        if config.idleAutoCreditEnabled {
            let effectiveIdle: Double
            if let endedAt = lastBreakEndedAt {
                effectiveIdle = min(systemIdleSeconds, max(0, now.timeIntervalSince(endedAt)))
            } else {
                effectiveIdle = systemIdleSeconds
            }
            if isScreenLocked || effectiveIdle >= effectiveIdleAutoCreditThresholdSeconds {
                return
            }
        }
        secondsUntilNextBreak = max(0, secondsUntilNextBreak - max(1, elapsedSeconds))
    }

    /// Deterministic helper for unit tests to verify call/meeting deferral state and menu bar text.
    public func setCallDeferralForTesting(active: Bool, reason: String? = "通话/会议中，结束后自动提醒") {
        cachedCallActive = active
        cachedCallDetail = active ? reason : nil
        isDeferredByCall = active
        deferralReason = active ? reason : nil
        if active {
            dismissPreBreakHUD()
        }
    }

    /// Requests Calendar access ONLY when explicitly triggered by the user toggling calendar deferral.
    public func requestCalendarAccess(completion: ((Bool) -> Void)? = nil) {
        if isCalendarAuthorized {
            completion?(true)
            return
        }
        Self.calendarEventStore.requestFullAccessToEvents { granted, _ in
            DispatchQueue.main.async {
                completion?(granted)
            }
        }
    }

    // MARK: - Internal Tick Loop (1s GCD DispatchSourceTimer)

    private func startTickTimer() {
        stopTickTimer()
        let timer = DispatchSource.makeTimerSource(queue: timerQueue)
        timer.schedule(deadline: .now() + 1.0, repeating: 1.0, leeway: .milliseconds(50))
        timer.setEventHandler { [weak self] in
            Task { @MainActor [weak self] in
                self?.onTick()
            }
        }
        timer.resume()
        tickTimer = timer
        lastTickWallTime = Date()
        tickResidualSeconds = 0
    }

    private var isActivelyCountingDown: Bool {
        guard isRunning else { return false }
        if isPomodoroMode {
            return pomodoroRunState == .running
        }
        if isBreakActive {
            return true
        }
        return !isPaused && !isOutsideScheduleWindow && !isScreenLocked && !hasCreditedCurrentIdleEpisode
    }

    private func syncBackgroundActivityAssertion() {
        if isActivelyCountingDown {
            if backgroundActivityToken == nil {
                backgroundActivityToken = ProcessInfo.processInfo.beginActivity(
                    options: [.userInitiatedAllowingIdleSystemSleep, .suddenTerminationDisabled],
                    reason: "StandLock active work/break countdown timer"
                )
            }
        } else {
            releaseBackgroundActivityAssertion()
        }
    }

    private func releaseBackgroundActivityAssertion() {
        if let token = backgroundActivityToken {
            ProcessInfo.processInfo.endActivity(token)
            backgroundActivityToken = nil
        }
    }

    private func ensureTickTimerRunning() {
        guard isRunning, tickTimer == nil else { return }
        startTickTimer()
    }

    private func stopTickTimer() {
        tickTimer?.setEventHandler {}
        tickTimer?.cancel()
        tickTimer = nil
    }

    private func onTick() {
        guard isRunning else { return }
        defer { syncBackgroundActivityAssertion() }
        tickCounter &+= 1
        let now = Date()
        let elapsedSeconds: Int
        if let last = lastTickWallTime {
            let rawDelta = now.timeIntervalSince(last)
            if rawDelta < 0 {
                // Guard against backward clock jumps (NTP or manual adjustment)
                tickResidualSeconds = 0
                elapsedSeconds = 0
            } else if rawDelta <= 60.0 {
                // Carry fractional remainder across ticks to eliminate cumulative drift
                let accumulated = rawDelta + tickResidualSeconds
                let whole = Int(floor(accumulated))
                tickResidualSeconds = accumulated - Double(whole)
                elapsedSeconds = whole
            } else {
                // Guard against large sleep/wake clock jumps (handled separately by workspace wake observers)
                tickResidualSeconds = 0
                elapsedSeconds = 1
            }
        } else {
            tickResidualSeconds = 0
            elapsedSeconds = 1
        }
        lastTickWallTime = now

        if stats.rolloverIfNeeded(now: now) {
            persistStats()
        }

        // 0. Pomodoro mode: active task-oriented countdown (no idle reset, no schedule silence, no call deferral)
        if isPomodoroMode {
            if pomodoroRunState == .running, elapsedSeconds > 0 {
                advancePomodoroCountdown(by: elapsedSeconds)
            }
            return
        }

        // 1. Active break countdown
        if isBreakActive {
            guard elapsedSeconds > 0 else { return }
            if breakRemainingSeconds > elapsedSeconds {
                breakRemainingSeconds -= elapsedSeconds
            } else {
                completeBreakNaturally()
            }
            return
        }

        // 2. Paused
        if isPaused {
            dismissPreBreakHUD()
            return
        }

        // 3. Schedule window check
        refreshScheduleWindowState(now: now)
        if isOutsideScheduleWindow {
            dismissPreBreakHUD()
            return
        }

        // 4. Smart Idle / Away Auto-Credit (`CGEventSourceSecondsSinceLastEventType`)
        if config.idleAutoCreditEnabled {
            let rawIdleSeconds = currentSystemIdleSeconds()
            // Self-heal stale screen-lock flag if user input is actively arriving at the desktop
            if isScreenLocked && rawIdleSeconds < 3.0 {
                isScreenLocked = false
            }
            // Never let hands-off idle accumulated *during* the just-finished break freeze the next work cycle!
            let effectiveIdleSeconds: Double
            if let endedAt = lastBreakEndedAt {
                effectiveIdleSeconds = min(rawIdleSeconds, max(0, now.timeIntervalSince(endedAt)))
            } else {
                effectiveIdleSeconds = rawIdleSeconds
            }
            let threshold = effectiveIdleAutoCreditThresholdSeconds

            if isScreenLocked || effectiveIdleSeconds >= threshold {
                if !hasCreditedCurrentIdleEpisode {
                    let spentWorkSeconds = config.workIntervalSeconds - secondsUntilNextBreak
                    if spentWorkSeconds >= 30 {
                        secondsUntilNextBreak = config.workIntervalSeconds
                        preBreakDismissedForCurrentCycle = false
                        dismissPreBreakHUD()
                        lastStatusNote = "已经离开座位，本次休息算作完成"
                        pendingAutoCreditReturnToast = true
                    }
                    hasCreditedCurrentIdleEpisode = true
                }
                // Hold countdown only while user remains genuinely locked or away >= 3 minutes
                return
            } else {
                if hasCreditedCurrentIdleEpisode && rawIdleSeconds < 5 {
                    hasCreditedCurrentIdleEpisode = false
                    if pendingAutoCreditReturnToast {
                        pendingAutoCreditReturnToast = false
                        postHUD("已经离开座位，本次休息算作完成", style: "success")
                    }
                }
            }
        }

        // 5. Smart Call / Camera / Calendar Auto-Deferral
        let needsImmediateProbe = secondsUntilNextBreak <= max(config.preBreakNoticeSeconds + 5, 10)
        if (config.deferDuringCalls || config.deferDuringCalendarEvents) && (tickCounter % 3 == 0 || needsImmediateProbe) {
            refreshCallAndMeetingStateAsync(now: now)
        }

        if let reason = activeDeferralReason(now: now) {
            isDeferredByCall = true
            deferralReason = reason
            dismissPreBreakHUD()
            // Keep countdown paused cleanly above 0 while deferred so it triggers smoothly after grace
            if secondsUntilNextBreak <= 1 {
                secondsUntilNextBreak = 1
            }
            return
        } else {
            if isDeferredByCall {
                isDeferredByCall = false
                deferralReason = nil
                // Give a clean pre-break notice window after call grace ends if countdown was held at 1s
                if secondsUntilNextBreak <= 5 {
                    secondsUntilNextBreak = config.preBreakNoticeEnabled
                        ? min(config.preBreakNoticeSeconds, 30)
                        : 5
                    preBreakDismissedForCurrentCycle = false
                }
            }
        }

        // 6. Normal work countdown
        if secondsUntilNextBreak > elapsedSeconds {
            secondsUntilNextBreak -= elapsedSeconds

            if config.preBreakNoticeEnabled,
               !preBreakDismissedForCurrentCycle,
               secondsUntilNextBreak <= config.preBreakNoticeSeconds {
                presentPreBreakHUDIfNeeded()
            } else if !config.preBreakNoticeEnabled || secondsUntilNextBreak > config.preBreakNoticeSeconds {
                dismissPreBreakHUD()
            }
        } else {
            secondsUntilNextBreak = 0
            startBreakNow()
        }
    }

    private func beginFreshWorkCycleAfterBreak() {
        secondsUntilNextBreak = config.workIntervalSeconds
        preBreakDismissedForCurrentCycle = false
        hasCreditedCurrentIdleEpisode = false
        pendingAutoCreditReturnToast = false
        isScreenLocked = false
        isDeferredByCall = false
        deferralReason = nil
        callGraceUntil = nil
        lastBreakEndedAt = Date()
        lastTickWallTime = Date()
        ensureTickTimerRunning()
    }

    private func completeBreakNaturally() {
        let completedDuration = currentBreakPlannedDuration
        isBreakActive = false
        breakRemainingSeconds = 0
        dismissBreakOverlay()

        stats.recordCompleted(durationSeconds: completedDuration)
        persistStats()

        beginFreshWorkCycleAfterBreak()
        lastStatusNote = "已完成本次休息，精力恢复！"

        if config.playChimeSound {
            NSSound(named: NSSound.Name("Glass"))?.play()
        }

        postHUD("休息完成", subtitle: "今日已完成 \(stats.todayCompleted) 次 · 连续 \(stats.currentStreakDays) 天", style: "success")
    }

    private func refreshScheduleWindowState(now: Date = Date()) {
        let within = config.isWithinScheduleWindow(at: now)
        isOutsideScheduleWindow = !within
    }

    private func handleWorkModeChanged(to mode: StandLockWorkMode) {
        dismissPreBreakHUD()
        dismissPomodoroBreakOverlay()
        dismissBreakOverlay()
        if isBreakActive {
            isBreakActive = false
            breakRemainingSeconds = 0
        }
        isDeferredByCall = false
        deferralReason = nil
        callGraceUntil = nil
        preBreakDismissedForCurrentCycle = false

        if mode == .pomodoro {
            isOutsideScheduleWindow = false
            pomodoroPhase = .focus
            pomodoroRunState = .idle
            pomodoroRemainingSeconds = config.pomodoroDurationSeconds(for: .focus)
            pomodoroCompletedRoundsInCycle = 0
            lastStatusNote = nil
        } else {
            pomodoroPhase = .focus
            pomodoroRunState = .idle
            pomodoroRemainingSeconds = config.pomodoroDurationSeconds(for: .focus)
            pomodoroCompletedRoundsInCycle = 0
            isPaused = false
            secondsUntilNextBreak = config.workIntervalSeconds
            hasCreditedCurrentIdleEpisode = false
            pendingAutoCreditReturnToast = false
            lastBreakEndedAt = Date()
            lastTickWallTime = Date()
            refreshScheduleWindowState()
            lastStatusNote = nil
        }
    }

    private func handleConfigChanged(old: StandLockConfig, new: StandLockConfig) {
        if old.workMode != new.workMode {
            handleWorkModeChanged(to: new.workMode)
            return
        }

        if old.workIntervalMinutes != new.workIntervalMinutes && !isBreakActive {
            let newWorkSecs = new.workIntervalSeconds
            if secondsUntilNextBreak > newWorkSecs || secondsUntilNextBreak == old.workIntervalSeconds {
                secondsUntilNextBreak = newWorkSecs
            }
        }

        let oldPomodoroPhaseSecs = old.pomodoroDurationSeconds(for: pomodoroPhase)
        let newPomodoroPhaseSecs = new.pomodoroDurationSeconds(for: pomodoroPhase)
        if oldPomodoroPhaseSecs != newPomodoroPhaseSecs {
            if pomodoroRunState == .idle || pomodoroRunState == .awaitingNextPhase || pomodoroRemainingSeconds == oldPomodoroPhaseSecs || pomodoroRemainingSeconds > newPomodoroPhaseSecs {
                pomodoroRemainingSeconds = newPomodoroPhaseSecs
            }
        }

        if old.pomodoroUseBreakOverlay && !new.pomodoroUseBreakOverlay && isPomodoroBreakOverlayActive {
            dismissPomodoroBreakOverlay()
        }

        if !new.preBreakNoticeEnabled {
            dismissPreBreakHUD()
        }
        if !new.deferDuringCalls {
            cachedCallActive = false
            cachedCallDetail = nil
            micSustainedSince = nil
            callGraceUntil = nil
        }
        if !new.deferDuringCalendarEvents {
            cachedCalendarBusy = false
        }
        if !new.deferDuringCalls && !new.deferDuringCalendarEvents {
            isDeferredByCall = false
            deferralReason = nil
        }
        if !isPomodoroMode {
            refreshScheduleWindowState()
        }
        syncBackgroundActivityAssertion()
    }

    // MARK: - Idle, Sleep & Screen Lock Observers

    private func currentSystemIdleSeconds() -> Double {
        let anyInput = CGEventType(rawValue: ~0)!
        let seconds = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: anyInput)
        if seconds.isNaN || seconds.isInfinite || seconds < 0 {
            return 0
        }
        return seconds
    }

    private func installSystemObservers() {
        removeSystemObservers()
        let wsCenter = NSWorkspace.shared.notificationCenter

        let willSleep = wsCenter.addObserver(
            forName: NSWorkspace.willSleepNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.systemSleptAt = Date()
            }
        }

        let didWake = wsCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleReturnedFromAway(since: self?.systemSleptAt)
                self?.systemSleptAt = nil
            }
        }

        let screensSlept = wsCenter.addObserver(
            forName: NSWorkspace.screensDidSleepNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                if self?.screenLockedAt == nil {
                    self?.screenLockedAt = Date()
                }
            }
        }

        let screensWoke = wsCenter.addObserver(
            forName: NSWorkspace.screensDidWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, !self.isScreenLocked else { return }
                self.handleReturnedFromAway(since: self.screenLockedAt)
                self.screenLockedAt = nil
            }
        }

        workspaceObservers = [willSleep, didWake, screensSlept, screensWoke]

        let distCenter = DistributedNotificationCenter.default()
        let locked = distCenter.addObserver(
            forName: Notification.Name("com.apple.screenIsLocked"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.isScreenLocked = true
                self?.screenLockedAt = Date()
                self?.dismissPreBreakHUD()
            }
        }

        let unlocked = distCenter.addObserver(
            forName: Notification.Name("com.apple.screenIsUnlocked"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.isScreenLocked = false
                let since = self.screenLockedAt
                self.screenLockedAt = nil
                self.handleReturnedFromAway(since: since)
            }
        }

        distributedObservers = [locked, unlocked]

        screenParamObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.isBreakActive || self.isPomodoroBreakOverlayActive else { return }
                self.overlayController?.rebuildForCurrentScreens()
            }
        }
    }

    private func removeSystemObservers() {
        for obs in workspaceObservers {
            NSWorkspace.shared.notificationCenter.removeObserver(obs)
        }
        workspaceObservers.removeAll()
        for obs in distributedObservers {
            DistributedNotificationCenter.default().removeObserver(obs)
        }
        distributedObservers.removeAll()
        if let obs = screenParamObserver {
            NotificationCenter.default.removeObserver(obs)
            screenParamObserver = nil
        }
    }

    private func handleReturnedFromAway(since startDate: Date?) {
        guard !isPomodoroMode else { return }
        guard isRunning, config.idleAutoCreditEnabled, !isPaused else { return }
        guard let startDate else { return }
        let awayDuration = Date().timeIntervalSince(startDate)
        guard awayDuration >= TimeInterval(config.breakDurationSeconds) else { return }

        if isBreakActive {
            completeBreakNaturally()
            return
        }

        let spent = config.workIntervalSeconds - secondsUntilNextBreak
        if spent >= 30 || secondsUntilNextBreak < config.workIntervalSeconds {
            secondsUntilNextBreak = config.workIntervalSeconds
            preBreakDismissedForCurrentCycle = false
            hasCreditedCurrentIdleEpisode = false
            pendingAutoCreditReturnToast = false
            dismissPreBreakHUD()
            lastStatusNote = "已经离开座位，本次休息算作完成"
            postHUD("已经离开座位，本次休息算作完成", style: "success")
        }
    }

    // MARK: - Smart Call / Camera / Calendar Detection

    private func activeDeferralReason(now: Date) -> String? {
        if cachedCallActive {
            return cachedCallDetail ?? "通话/会议中，结束后自动提醒"
        }
        if config.deferDuringCalendarEvents && cachedCalendarBusy {
            return "通话/会议中，结束后自动提醒"
        }
        if let graceUntil = callGraceUntil, now < graceUntil {
            let remaining = max(1, Int(ceil(graceUntil.timeIntervalSince(now))))
            return "通话刚结束，\(remaining) 秒后恢复提醒"
        }
        callGraceUntil = nil
        return nil
    }

    private func refreshCallAndMeetingStateAsync(now: Date) {
        let checkCalls = config.deferDuringCalls
        let checkCalendar = config.deferDuringCalendarEvents
        let graceMinutes = config.postCallGraceMinutes

        // Calendar check (only when already authorized — never prompts; off @MainActor!)
        if checkCalendar && !calendarProbeInFlight && now.timeIntervalSince(lastCalendarCheckTime) >= 30 {
            calendarProbeInFlight = true
            lastCalendarCheckTime = now
            let authorized = isCalendarAuthorized
            probeQueue.async { [weak self] in
                let busy = authorized ? Self.checkCurrentCalendarBusy(now: now) : false
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.calendarProbeInFlight = false
                    self.cachedCalendarBusy = self.config.deferDuringCalendarEvents ? busy : false
                }
            }
        } else if !checkCalendar {
            cachedCalendarBusy = false
        }

        guard checkCalls else {
            cachedCallActive = false
            cachedCallDetail = nil
            micSustainedSince = nil
            callGraceUntil = nil
            return
        }

        guard !callProbeInFlight, now.timeIntervalSince(lastCallProbeTime) >= 2.0 else { return }
        callProbeInFlight = true
        lastCallProbeTime = now

        probeQueue.async { [weak self] in
            let micProbe = Self.probeActiveMicrophoneCallSignal()
            let camActive = Self.isAnyCameraDeviceRunning()

            Task { @MainActor [weak self] in
                guard let self else { return }
                self.callProbeInFlight = false
                guard self.config.deferDuringCalls else {
                    self.cachedCallActive = false
                    self.cachedCallDetail = nil
                    self.micSustainedSince = nil
                    self.callGraceUntil = nil
                    return
                }
                let sampleTime = Date()
                let wasActive = self.cachedCallActive

                let sustainedMicActive: Bool
                if micProbe.hasCandidateMic {
                    if self.micSustainedSince == nil {
                        self.micSustainedSince = sampleTime
                    }
                    let heldSeconds = sampleTime.timeIntervalSince(self.micSustainedSince ?? sampleTime)
                    let requiredSeconds: TimeInterval = micProbe.isDedicatedMeetingApp
                        ? Self.meetingAppMicSustainSeconds
                        : Self.generalMicCallSustainSeconds
                    sustainedMicActive = heldSeconds >= requiredSeconds
                } else {
                    self.micSustainedSince = nil
                    sustainedMicActive = false
                }

                let active = camActive || sustainedMicActive
                let detail: String?
                if sustainedMicActive && camActive {
                    detail = "通话/会议中，结束后自动提醒"
                } else if camActive {
                    detail = "摄像头使用中，结束后自动提醒"
                } else if sustainedMicActive {
                    detail = "通话/会议中，结束后自动提醒"
                } else {
                    detail = nil
                }

                self.cachedCallActive = active
                self.cachedCallDetail = detail

                if wasActive && !active && graceMinutes > 0 {
                    // Only apply post-call grace when a break was actually blocked or imminent within the grace window
                    let graceThreshold = max(self.config.preBreakNoticeSeconds, graceMinutes * 60)
                    if self.secondsUntilNextBreak <= graceThreshold {
                        self.callGraceUntil = sampleTime.addingTimeInterval(TimeInterval(graceMinutes * 60))
                    }
                }
            }
        }
    }

    public struct MicrophoneCallProbeResult: Equatable, Sendable {
        public let hasCandidateMic: Bool
        public let isDedicatedMeetingApp: Bool
        public let activeBundleIDs: [String]
    }

    public nonisolated static let meetingAppMicSustainSeconds: TimeInterval = 6.0
    public nonisolated static let generalMicCallSustainSeconds: TimeInterval = 20.0

    /// Returns true for macOS IMEs, dictation, Siri, and voice-to-text input apps that briefly open the mic
    /// and must NEVER be misclassified as a live call or meeting.
    nonisolated public static func isVoiceInputOrDictationProcess(
        bundleID: String,
        bundlePath: String? = nil
    ) -> Bool {
        let bid = bundleID.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let path = (bundlePath ?? "").lowercased()
        if path.contains("/input methods/") || path.contains("/inputmethods/") {
            return true
        }
        let excludedTokens = [
            "inputmethod",
            "dictation",
            "corespeech",
            "assistantd",
            "com.apple.siri",
            "com.apple.speech",
            "accessibility.heard",
            "com.apple.controlcenter",
            "kkvoice",
            "typeless",
            "spokenly",
            "wispr",
            "superwhisper",
            "macwhisper",
            "whisper",
            "voiceink",
            "aquavoice",
            "shandianshuo",
            "doubaovoice",
            "voiceinput",
            "voicetype",
            "speechtotext",
            "wetype"
        ]
        for token in excludedTokens {
            if bid.contains(token) || path.contains(token) {
                return true
            }
        }
        return false
    }

    /// Returns true for dedicated video/voice calling and meeting applications.
    nonisolated public static func isDedicatedMeetingProcess(bundleID: String) -> Bool {
        let bid = bundleID.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !bid.isEmpty else { return false }
        let meetingBundles: Set<String> = [
            "com.apple.avconferenced",
            "com.apple.facetime",
            "com.apple.telephonyutilities",
            "us.zoom.xos",
            "com.tencent.meeting",
            "com.tencent.wemeet",
            "com.microsoft.teams",
            "com.microsoft.teams2",
            "com.electron.lark",
            "com.bytedance.feishu",
            "com.alibaba.dingtalkmac",
            "com.hnc.discord",
            "com.tinyspeck.slackmacgap",
            "com.cisco.webexmeetingsapp",
            "com.skype.skype"
        ]
        if meetingBundles.contains(bid) {
            return true
        }
        return bid.hasPrefix("com.tencent.meeting")
            || bid.hasPrefix("com.bytedance.feishu")
            || bid.hasPrefix("com.electron.lark")
            || bid.hasPrefix("us.zoom.")
            || bid.hasPrefix("com.microsoft.teams")
    }

    /// Inspects active CoreAudio recording processes (macOS 14.2+) to filter out voice-input/dictation apps
    /// before falling back to input-scoped CoreAudio device inspection.
    nonisolated public static func probeActiveMicrophoneCallSignal() -> MicrophoneCallProbeResult {
        if #available(macOS 14.2, *) {
            var listAddr = AudioObjectPropertyAddress(
                mSelector: kAudioHardwarePropertyProcessObjectList,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            var dataSize: UInt32 = 0
            if AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &listAddr, 0, nil, &dataSize) == noErr,
               dataSize > 0 {
                let count = Int(dataSize) / MemoryLayout<AudioObjectID>.size
                var processIDs = [AudioObjectID](repeating: 0, count: count)
                if AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &listAddr, 0, nil, &dataSize, &processIDs) == noErr {
                    var candidateBundles: [String] = []
                    var hasDedicatedMeeting = false

                    for procObj in processIDs {
                        var inAddr = AudioObjectPropertyAddress(
                            mSelector: kAudioProcessPropertyIsRunningInput,
                            mScope: kAudioObjectPropertyScopeGlobal,
                            mElement: kAudioObjectPropertyElementMain
                        )
                        var isRunningInput: UInt32 = 0
                        var inSize = UInt32(MemoryLayout<UInt32>.size)
                        guard AudioObjectGetPropertyData(procObj, &inAddr, 0, nil, &inSize, &isRunningInput) == noErr,
                              isRunningInput != 0 else {
                            continue
                        }

                        var bidAddr = AudioObjectPropertyAddress(
                            mSelector: kAudioProcessPropertyBundleID,
                            mScope: kAudioObjectPropertyScopeGlobal,
                            mElement: kAudioObjectPropertyElementMain
                        )
                        var cfBid: Unmanaged<CFString>?
                        var bidSize = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
                        var bundleID = ""
                        if AudioObjectGetPropertyData(procObj, &bidAddr, 0, nil, &bidSize, &cfBid) == noErr,
                           let str = cfBid?.takeRetainedValue() as String? {
                            bundleID = str
                        }

                        var pidAddr = AudioObjectPropertyAddress(
                            mSelector: kAudioProcessPropertyPID,
                            mScope: kAudioObjectPropertyScopeGlobal,
                            mElement: kAudioObjectPropertyElementMain
                        )
                        var pid: pid_t = 0
                        var pidSize = UInt32(MemoryLayout<pid_t>.size)
                        var bundlePath: String? = nil
                        if AudioObjectGetPropertyData(procObj, &pidAddr, 0, nil, &pidSize, &pid) == noErr, pid > 0 {
                            bundlePath = NSRunningApplication(processIdentifier: pid)?.bundleURL?.path
                        }

                        if isVoiceInputOrDictationProcess(bundleID: bundleID, bundlePath: bundlePath) {
                            continue
                        }
                        candidateBundles.append(bundleID)
                        if isDedicatedMeetingProcess(bundleID: bundleID) {
                            hasDedicatedMeeting = true
                        }
                    }

                    return MicrophoneCallProbeResult(
                        hasCandidateMic: !candidateBundles.isEmpty,
                        isDedicatedMeetingApp: hasDedicatedMeeting,
                        activeBundleIDs: candidateBundles
                    )
                }
            }
        }

        // Fallback for macOS 14.0–14.1: input-scoped CoreAudio device check (never triggers on playback)
        let running = isAnyMicrophoneInputRunning()
        return MicrophoneCallProbeResult(
            hasCandidateMic: running,
            isDedicatedMeetingApp: false,
            activeBundleIDs: []
        )
    }

    /// Checks CoreAudio hardware input devices for active microphone usage (input-scoped so playback never triggers).
    nonisolated public static func isAnyMicrophoneInputRunning() -> Bool {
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
            // Skip pure virtual loopback drivers (e.g. BlackHole) to avoid false call detection
            var transportAddr = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyTransportType,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            var transportType: UInt32 = 0
            var transportSize = UInt32(MemoryLayout<UInt32>.size)
            if AudioObjectGetPropertyData(deviceID, &transportAddr, 0, nil, &transportSize, &transportType) == noErr,
               transportType == kAudioDeviceTransportTypeVirtual {
                continue
            }

            var streamAddr = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyStreamConfiguration,
                mScope: kAudioObjectPropertyScopeInput,
                mElement: kAudioObjectPropertyElementMain
            )
            var streamSize: UInt32 = 0
            guard AudioObjectGetPropertyDataSize(deviceID, &streamAddr, 0, nil, &streamSize) == noErr,
                  streamSize > 0 else {
                continue
            }

            let rawPtr = UnsafeMutableRawPointer.allocate(
                byteCount: Int(streamSize),
                alignment: MemoryLayout<AudioBufferList>.alignment
            )
            defer { rawPtr.deallocate() }
            guard AudioObjectGetPropertyData(deviceID, &streamAddr, 0, nil, &streamSize, rawPtr) == noErr else {
                continue
            }

            let bufferList = UnsafeMutableAudioBufferListPointer(rawPtr.assumingMemoryBound(to: AudioBufferList.self))
            let inputChannels = bufferList.reduce(0) { $0 + Int($1.mNumberChannels) }
            guard inputChannels > 0 else { continue }

            var runningAddr = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyDeviceIsRunningSomewhere,
                mScope: kAudioObjectPropertyScopeInput,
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

    private nonisolated static let virtualCameraNameTokens: [String] = [
        "virtual", "obs", "loom", "snap camera", "camo", "epoccam",
        "mmhmm", "ecamm", "ndi", "iriun", "droidcam", "continuity", "desk view"
    ]

    /// Checks CoreMediaIO physical video devices for active camera usage (`kCMIODevicePropertyDeviceIsRunningSomewhere`),
    /// skipping virtual cameras (OBS, Loom, Continuity, etc.) so they cannot permanently suppress breaks.
    nonisolated public static func isAnyCameraDeviceRunning() -> Bool {
        var propAddr = CMIOObjectPropertyAddress(
            mSelector: CMIOObjectPropertySelector(kCMIOHardwarePropertyDevices),
            mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
            mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain)
        )
        var dataSize: UInt32 = 0
        guard CMIOObjectGetPropertyDataSize(CMIOObjectID(kCMIOObjectSystemObject), &propAddr, 0, nil, &dataSize) == noErr,
              dataSize > 0 else {
            return false
        }

        let count = Int(dataSize) / MemoryLayout<CMIODeviceID>.size
        var deviceIDs = [CMIODeviceID](repeating: 0, count: count)
        var dataUsed: UInt32 = 0
        guard CMIOObjectGetPropertyData(CMIOObjectID(kCMIOObjectSystemObject), &propAddr, 0, nil, dataSize, &dataUsed, &deviceIDs) == noErr else {
            return false
        }

        for deviceID in deviceIDs {
            // Skip virtual camera transport devices (matching CoreAudio virtual mic filtering)
            var transportAddr = CMIOObjectPropertyAddress(
                mSelector: CMIOObjectPropertySelector(kCMIODevicePropertyTransportType),
                mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
                mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain)
            )
            var transportType: UInt32 = 0
            var transportUsed: UInt32 = 0
            if CMIOObjectGetPropertyData(
                deviceID,
                &transportAddr,
                0,
                nil,
                UInt32(MemoryLayout<UInt32>.size),
                &transportUsed,
                &transportType
            ) == noErr, transportType == kAudioDeviceTransportTypeVirtual {
                continue
            }

            // Skip known virtual camera extensions (OBS, Loom, Continuity, etc.) that report non-virtual transport
            var nameAddr = CMIOObjectPropertyAddress(
                mSelector: CMIOObjectPropertySelector(kCMIOObjectPropertyName),
                mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
                mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain)
            )
            var cfName: Unmanaged<CFString>?
            var nameUsed: UInt32 = 0
            if CMIOObjectGetPropertyData(
                deviceID,
                &nameAddr,
                0,
                nil,
                UInt32(MemoryLayout<Unmanaged<CFString>?>.size),
                &nameUsed,
                &cfName
            ) == noErr, let deviceName = cfName?.takeRetainedValue() as String? {
                let lower = deviceName.lowercased()
                if virtualCameraNameTokens.contains(where: { lower.contains($0) }) {
                    continue
                }
            }

            var runningAddr = CMIOObjectPropertyAddress(
                mSelector: CMIOObjectPropertySelector(kCMIODevicePropertyDeviceIsRunningSomewhere),
                mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
                mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain)
            )
            var isRunning: UInt32 = 0
            var used: UInt32 = 0
            if CMIOObjectGetPropertyData(
                deviceID,
                &runningAddr,
                0,
                nil,
                UInt32(MemoryLayout<UInt32>.size),
                &used,
                &isRunning
            ) == noErr, isRunning != 0 {
                return true
            }
        }
        return false
    }

    /// Checks whether a non-all-day, busy calendar event is currently active (ONLY when already authorized; runs off `@MainActor`).
    private nonisolated static func checkCurrentCalendarBusy(now: Date) -> Bool {
        let start = now.addingTimeInterval(-60)
        let end = now.addingTimeInterval(60)
        let predicate = calendarEventStore.predicateForEvents(withStart: start, end: end, calendars: nil)
        let events = calendarEventStore.events(matching: predicate)
        for event in events {
            if event.isAllDay { continue }
            if event.status == .canceled { continue }
            if event.availability == .free { continue }
            if let startDate = event.startDate, let endDate = event.endDate,
               startDate <= now.addingTimeInterval(60) && endDate > now {
                return true
            }
        }
        return false
    }

    // MARK: - Pre-Break HUD & Full-Screen Overlay Bridges

    private func presentPreBreakHUDIfNeeded() {
        if preBreakHUDController == nil {
            let controller = StandLockPreBreakHUDController(
                module: self,
                onSnooze: { [weak self] in
                    self?.snooze(minutes: 5)
                },
                onTakeBreakNow: { [weak self] in
                    self?.startBreakNow()
                },
                onSkip: { [weak self] in
                    self?.endBreakEarly(skipped: true)
                }
            )
            preBreakHUDController = controller
            controller.show()
            isPreBreakHUDVisible = true
        }
    }

    private func dismissPreBreakHUD() {
        guard let controller = preBreakHUDController else { return }
        preBreakHUDController = nil
        isPreBreakHUDVisible = false
        controller.dismiss()
    }

    private func presentBreakOverlay() {
        guard NSApp != nil else { return }
        dismissBreakOverlay()
        isPomodoroBreakOverlayActive = false
        let controller = StandLockOverlayController(
            module: self,
            isPomodoroBreak: false,
            onSkip: { [weak self] in
                self?.endBreakEarly(skipped: true)
            },
            onSnooze: { [weak self] in
                self?.snooze(minutes: 5)
            },
            onEmergencyExit: { [weak self] in
                self?.endBreakEarly(skipped: true)
            },
            onNextExercise: { [weak self] in
                self?.nextExercise()
            }
        )
        overlayController = controller
        controller.present()
    }

    private func presentPomodoroBreakOverlay() {
        guard NSApp != nil else { return }
        dismissBreakOverlay()
        isPomodoroBreakOverlayActive = true
        nextExercise()
        let controller = StandLockOverlayController(
            module: self,
            isPomodoroBreak: true,
            onSkip: { [weak self] in
                self?.skipPomodoroPhase()
            },
            onSnooze: { [weak self] in
                self?.skipPomodoroPhase()
            },
            onEmergencyExit: { [weak self] in
                self?.skipPomodoroPhase()
            },
            onNextExercise: { [weak self] in
                self?.nextExercise()
            }
        )
        overlayController = controller
        controller.present()
    }

    private func dismissPomodoroBreakOverlay() {
        isPomodoroBreakOverlayActive = false
        dismissBreakOverlay()
    }

    private func dismissBreakOverlay() {
        guard let controller = overlayController else { return }
        overlayController = nil
        controller.dismiss()
    }

    // MARK: - Persistence & MCP Payload

    private func persistConfig() {
        Self.saveJSON(config, to: configFileURL)
    }

    private func persistStats() {
        Self.saveJSON(stats, to: statsFileURL)
    }

    private nonisolated static func loadJSON<T: Decodable>(_ type: T.Type, from url: URL) -> T? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    private nonisolated static func saveJSON<T: Encodable>(_ value: T, to url: URL) {
        let dir = url.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(value) {
            try? data.write(to: url, options: .atomic)
        }
    }

    private func statusPayload() -> [String: Any] {
        var payload: [String: Any] = [
            "work_mode": config.workMode.rawValue,
            "is_running": isRunning,
            "is_break_active": isBreakActive,
            "is_paused": isPaused,
            "is_deferred_by_call": isDeferredByCall,
            "is_outside_schedule_window": isOutsideScheduleWindow,
            "seconds_until_next_break": secondsUntilNextBreak,
            "break_remaining_seconds": breakRemainingSeconds,
            "pomodoro_phase": pomodoroPhase.rawValue,
            "pomodoro_run_state": pomodoroRunState.rawValue,
            "pomodoro_remaining_seconds": pomodoroRemainingSeconds,
            "pomodoro_completed_rounds_in_cycle": pomodoroCompletedRoundsInCycle,
            "menu_bar_text": menuBarCountdownText,
            "work_interval_minutes": config.workIntervalMinutes,
            "break_duration_seconds": config.breakDurationSeconds,
            "enforcement_mode": config.enforcementMode.rawValue,
            "current_exercise": [
                "id": currentExercise.id,
                "title": currentExercise.title,
                "description": currentExercise.description,
                "duration_seconds": currentExercise.durationSeconds
            ],
            "stats": [
                "day_key": stats.dayKey,
                "today_completed": stats.todayCompleted,
                "today_skipped": stats.todaySkipped,
                "current_streak_days": stats.currentStreakDays,
                "best_streak_days": stats.bestStreakDays,
                "consecutive_completed": stats.consecutiveCompleted,
                "total_completed": stats.totalCompleted,
                "total_break_seconds": stats.totalBreakSeconds,
                "today_pomodoros": stats.todayPomodoros,
                "today_focus_seconds": stats.todayFocusSeconds,
                "total_pomodoros": stats.totalPomodoros
            ]
        ]
        payload["deferral_reason"] = deferralReason ?? NSNull()
        return payload
    }

    private func postHUD(_ title: String, subtitle: String? = nil, style: String = "info", icon: String = "figure.stand") {
        var info: [String: Any] = [
            "title": title,
            "icon": icon,
            "style": style
        ]
        if let subtitle, !subtitle.isEmpty {
            info["subtitle"] = subtitle
        }
        NotificationCenter.default.post(name: Self.hudNotificationName, object: nil, userInfo: info)
    }

    public static func formatCompactBreakCountdown(_ seconds: Int) -> String {
        let clamped = max(0, seconds)
        let m = clamped / 60
        let s = clamped % 60
        return String(format: "%d:%02d", m, s)
    }

    public struct ConfirmationMatchResult: Equatable, Sendable {
        public let normalizedTyped: String
        public let normalizedTarget: String
        public let matchedPrefixCount: Int
        public let targetCount: Int
        public let isExactMatch: Bool
        public let firstMismatchCharacter: Character?
    }

    /// Normalizes confirmation phrase input for reliable comparison across Chinese IME commits
    /// (strips invisible zero-width format characters and canonicalizes NFC; strips accidental
    /// internal whitespace when the target phrase itself contains no spaces).
    public nonisolated static func normalizeConfirmationText(_ text: String, preservingInternalSpaces: Bool) -> String {
        let nfc = text.precomposedStringWithCanonicalMapping
        let invisibleScalars: Set<Unicode.Scalar> = [
            "\u{200B}", "\u{200C}", "\u{200D}", "\u{200E}", "\u{200F}",
            "\u{2060}", "\u{FEFF}", "\u{00AD}", "\u{FFFC}"
        ]
        let filteredScalars = nfc.unicodeScalars.filter { !invisibleScalars.contains($0) }
        let cleaned = String(String.UnicodeScalarView(filteredScalars))
        if preservingInternalSpaces {
            let parts = cleaned.components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }
            return parts.joined(separator: " ")
        }
        return String(cleaned.unicodeScalars.filter { !CharacterSet.whitespacesAndNewlines.contains($0) })
    }

    /// Evaluates live confirmation text against the required target phrase.
    public nonisolated static func evaluateConfirmationInput(_ typed: String, target: String) -> ConfirmationMatchResult {
        let trimmedTarget = target.trimmingCharacters(in: .whitespacesAndNewlines)
        let targetHasSpaces = trimmedTarget.unicodeScalars.contains { CharacterSet.whitespacesAndNewlines.contains($0) }
        let normTarget = normalizeConfirmationText(trimmedTarget, preservingInternalSpaces: targetHasSpaces)
        let normTyped = normalizeConfirmationText(typed, preservingInternalSpaces: targetHasSpaces)

        let typedChars = Array(normTyped)
        let targetChars = Array(normTarget)
        var prefix = 0
        for (a, b) in zip(typedChars, targetChars) {
            if a == b {
                prefix += 1
            } else {
                break
            }
        }
        let exact = !normTarget.isEmpty && normTyped == normTarget
        let mismatchChar: Character? = (!exact && typedChars.count > prefix && prefix < targetChars.count)
            ? targetChars[prefix]
            : nil
        return ConfirmationMatchResult(
            normalizedTyped: normTyped,
            normalizedTarget: normTarget,
            matchedPrefixCount: prefix,
            targetCount: targetChars.count,
            isExactMatch: exact,
            firstMismatchCharacter: mismatchChar
        )
    }

    public static func formatBreakDurationZH(_ seconds: Int) -> String {
        let clamped = max(0, seconds)
        let m = clamped / 60
        let s = clamped % 60
        if m > 0 && s > 0 {
            return "\(m) 分 \(s) 秒"
        }
        if m > 0 {
            return "\(m) 分钟"
        }
        return "\(s) 秒"
    }
}

// MARK: - Pre-Break Floating Countdown HUD (`StandLockPreBreakHUDController`)

@MainActor
private final class StandLockPreBreakHUDController {
    private unowned let module: StandLockModule
    private let onSnooze: () -> Void
    private let onTakeBreakNow: () -> Void
    private let onSkip: () -> Void
    private var panel: NSPanel?

    init(
        module: StandLockModule,
        onSnooze: @escaping () -> Void,
        onTakeBreakNow: @escaping () -> Void,
        onSkip: @escaping () -> Void
    ) {
        self.module = module
        self.onSnooze = onSnooze
        self.onTakeBreakNow = onTakeBreakNow
        self.onSkip = onSkip
    }

    func show() {
        guard panel == nil else { return }

        let rootView = StandLockPreBreakHUDView(
            module: module,
            onSnooze: onSnooze,
            onTakeBreakNow: onTakeBreakNow,
            onSkip: onSkip
        )
        let hostingView = NSHostingView(rootView: rootView)
        hostingView.translatesAutoresizingMaskIntoConstraints = false
        let fitting = hostingView.fittingSize
        let width = max(fitting.width, 410)
        let height = max(fitting.height, 48)

        let screen = activeScreen()
        let visibleFrame = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let originX = round(visibleFrame.midX - width / 2)
        let originY = round(visibleFrame.maxY - height - 18)

        let newPanel = NSPanel(
            contentRect: NSRect(x: originX, y: originY, width: width, height: height),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        newPanel.isOpaque = false
        newPanel.backgroundColor = .clear
        newPanel.hasShadow = true
        newPanel.level = .floating
        newPanel.hidesOnDeactivate = false
        newPanel.isReleasedWhenClosed = false
        newPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        newPanel.contentView = hostingView
        newPanel.alphaValue = 0
        panel = newPanel

        newPanel.orderFrontRegardless()
        newPanel.invalidateShadow()

        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.16
            newPanel.animator().alphaValue = 1.0
        }
    }

    func dismiss() {
        guard let currentPanel = panel else { return }
        panel = nil
        currentPanel.ignoresMouseEvents = true

        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.14
            currentPanel.animator().alphaValue = 0
        }, completionHandler: {
            DispatchQueue.main.async {
                currentPanel.orderOut(nil)
                DispatchQueue.main.async {
                    currentPanel.contentView = nil
                }
            }
        })
    }

    private func activeScreen() -> NSScreen? {
        let mouse = NSEvent.mouseLocation
        return NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main ?? NSScreen.screens.first
    }
}

private struct StandLockPreBreakHUDView: View {
    @ObservedObject var module: StandLockModule
    let onSnooze: () -> Void
    let onTakeBreakNow: () -> Void
    let onSkip: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "figure.stand")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Color(nsColor: .controlAccentColor))

            Text("\(max(0, module.secondsUntilNextBreak)) 秒后起身休息")
                .font(.system(size: 13, weight: .semibold).monospacedDigit())
                .foregroundStyle(Color(nsColor: .labelColor))
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)

            Spacer(minLength: 4)

            HStack(spacing: 6) {
                Button("推迟 5 分钟", action: onSnooze)
                    .buttonStyle(StandLockHUDChipButtonStyle(isPrimary: false))
                Button("立即休息", action: onTakeBreakNow)
                    .buttonStyle(StandLockHUDChipButtonStyle(isPrimary: true))
                Button("跳过", action: onSkip)
                    .buttonStyle(StandLockHUDChipButtonStyle(isPrimary: false))
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(
            ZStack {
                StandLockBackdropBlurView(material: .popover, blendingMode: .behindWindow, cornerRadius: 12)
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color(nsColor: .separatorColor).opacity(0.85), lineWidth: 1)
            }
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        )
    }
}

private struct StandLockHUDChipButtonStyle: ButtonStyle {
    let isPrimary: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(isPrimary ? Color.white : Color(nsColor: .labelColor))
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(
                        isPrimary
                            ? Color(nsColor: .controlAccentColor).opacity(configuration.isPressed ? 0.82 : 1.0)
                            : Color(nsColor: .controlBackgroundColor).opacity(configuration.isPressed ? 0.7 : 0.95)
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(
                        isPrimary ? Color.clear : Color(nsColor: .separatorColor),
                        lineWidth: 1
                    )
            )
    }
}

// MARK: - Full-Screen Multi-Monitor Break Overlay (`StandLockOverlayController`)

/// Borderless key-capable full-screen overlay window used during active breaks.
private final class StandLockOverlayWindow: NSWindow {
    var onEscapeKey: (() -> Void)?
    var onEmergencyExitKey: (() -> Void)?
    private lazy var noPasteEditor: StandLockNoPasteFieldEditor = {
        StandLockNoPasteFieldEditor()
    }()

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    override func fieldEditor(_ createFlag: Bool, for object: Any?) -> NSText? {
        if object is NoPasteNSTextField {
            return noPasteEditor
        }
        return super.fieldEditor(createFlag, for: object)
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { // ESC
            let mods = event.modifierFlags.intersection([.command, .option, .shift])
            if mods == [.command, .option, .shift] {
                onEmergencyExitKey?()
                return
            }
            onEscapeKey?()
            return
        }
        super.keyDown(with: event)
    }
}

@MainActor
public final class StandLockOverlayController {
    private unowned let module: StandLockModule
    private let isPomodoroBreak: Bool
    private let onSkip: () -> Void
    private let onSnooze: () -> Void
    private let onEmergencyExit: () -> Void
    private let onNextExercise: () -> Void

    private var windows: [StandLockOverlayWindow] = []
    private var localKeyMonitor: Any?
    private weak var previousFrontmostApp: NSRunningApplication?
    private var presentationGeneration: UInt64 = 0

    public init(
        module: StandLockModule,
        isPomodoroBreak: Bool = false,
        onSkip: @escaping () -> Void,
        onSnooze: @escaping () -> Void,
        onEmergencyExit: @escaping () -> Void,
        onNextExercise: @escaping () -> Void
    ) {
        self.module = module
        self.isPomodoroBreak = isPomodoroBreak
        self.onSkip = onSkip
        self.onSnooze = onSnooze
        self.onEmergencyExit = onEmergencyExit
        self.onNextExercise = onNextExercise
    }

    deinit {
        if let monitor = localKeyMonitor {
            NSEvent.removeMonitor(monitor)
            localKeyMonitor = nil
        }
    }

    public func present() {
        guard NSApp != nil else { return }
        presentationGeneration &+= 1
        let front = NSWorkspace.shared.frontmostApplication
        if front?.bundleIdentifier != Bundle.main.bundleIdentifier {
            previousFrontmostApp = front
        } else {
            previousFrontmostApp = nil
        }
        buildWindows(animated: true)
        installLocalKeyMonitor()
    }

    public func rebuildForCurrentScreens() {
        teardownWindowsImmediate()
        buildWindows(animated: false)
    }

    public func dismiss() {
        removeLocalKeyMonitor()
        let dismissGeneration = presentationGeneration
        let exitingWindows = windows
        windows.removeAll()
        let appToRestore = previousFrontmostApp
        previousFrontmostApp = nil
        guard !exitingWindows.isEmpty else { return }

        // Immediately release mouse hit-testing so fading overlay windows never swallow clicks below.
        for win in exitingWindows {
            win.ignoresMouseEvents = true
        }

        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.22
            for win in exitingWindows {
                win.animator().alphaValue = 0
            }
        }, completionHandler: { [weak self] in
            DispatchQueue.main.async {
                for win in exitingWindows {
                    win.orderOut(nil)
                    win.close()
                }
                // Only restore focus if no newer overlay has been presented since dismiss() started.
                let isCurrentGeneration = self.map { $0.presentationGeneration == dismissGeneration } ?? true
                if isCurrentGeneration {
                    let visibleNormalWindow = NSApp.windows.first { win in
                        win.isVisible && !exitingWindows.contains(where: { $0 === win }) && win.level == .normal && win.canBecomeKey
                    }
                    if let mainWin = visibleNormalWindow {
                        mainWin.makeKeyAndOrderFront(nil)
                    } else {
                        appToRestore?.activate()
                    }
                }
                // Deferred safe teardown prevents SwiftUI NSHostingView release inside an active click handler
                DispatchQueue.main.async {
                    for win in exitingWindows {
                        win.contentView = nil
                    }
                }
            }
        })
    }

    private func teardownWindowsImmediate() {
        let oldWindows = windows
        windows.removeAll()
        for win in oldWindows {
            win.orderOut(nil)
            win.close()
            DispatchQueue.main.async {
                win.contentView = nil
            }
        }
    }

    private func buildWindows(animated: Bool) {
        let screens = NSScreen.screens
        guard !screens.isEmpty else { return }

        let mouse = NSEvent.mouseLocation
        let primaryScreen = screens.first { NSMouseInRect(mouse, $0.frame, false) }
            ?? NSScreen.main
            ?? screens[0]

        var primaryWindow: StandLockOverlayWindow?

        for screen in screens {
            let isPrimary = (screen === primaryScreen)
            let win = StandLockOverlayWindow(
                contentRect: screen.frame,
                styleMask: [.borderless],
                backing: .buffered,
                defer: false
            )
            win.setFrame(screen.frame, display: true)
            win.isReleasedWhenClosed = false
            win.level = .screenSaver
            win.backgroundColor = .clear
            win.isOpaque = false
            win.hasShadow = false
            win.hidesOnDeactivate = false
            win.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]

            win.onEscapeKey = { [weak self] in
                guard let self else { return }
                if self.isPomodoroBreak || self.module.config.enforcementMode == .gentle {
                    self.onSkip()
                }
            }
            win.onEmergencyExitKey = { [weak self] in
                self?.onEmergencyExit()
            }

            let rootView = StandLockBreakOverlayView(
                module: module,
                isPrimaryDisplay: isPrimary,
                isPomodoroBreak: isPomodoroBreak,
                onSkip: onSkip,
                onSnooze: onSnooze,
                onNextExercise: onNextExercise
            )
            let hosting = NSHostingView(rootView: rootView)
            hosting.frame = NSRect(origin: .zero, size: screen.frame.size)
            hosting.autoresizingMask = [.width, .height]
            win.contentView = hosting
            win.alphaValue = animated ? 0 : 1

            windows.append(win)
            if isPrimary {
                primaryWindow = win
            }
        }

        NSApp.activate(ignoringOtherApps: true)
        for win in windows {
            win.orderFrontRegardless()
        }
        primaryWindow?.makeKeyAndOrderFront(nil)

        if animated {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.25
                for win in windows {
                    win.animator().alphaValue = 1.0
                }
            }
        }
    }

    private func installLocalKeyMonitor() {
        removeLocalKeyMonitor()
        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            if event.keyCode == 53 { // ESC
                let mods = event.modifierFlags.intersection([.command, .option, .shift])
                if mods == [.command, .option, .shift] {
                    Task { @MainActor [weak self] in
                        self?.onEmergencyExit()
                    }
                    return nil
                }
                if self.isPomodoroBreak || self.module.config.enforcementMode == .gentle {
                    Task { @MainActor [weak self] in
                        self?.onSkip()
                    }
                    return nil
                }
                return nil
            }
            return event
        }
    }

    private func removeLocalKeyMonitor() {
        if let monitor = localKeyMonitor {
            NSEvent.removeMonitor(monitor)
            localKeyMonitor = nil
        }
    }
}

// MARK: - Break Overlay SwiftUI Content

private struct StandLockBreakOverlayView: View {
    @ObservedObject var module: StandLockModule
    let isPrimaryDisplay: Bool
    let isPomodoroBreak: Bool
    let onSkip: () -> Void
    let onSnooze: () -> Void
    let onNextExercise: () -> Void

    @State private var showConfirmPanel = false
    @State private var typedPhrase = ""

    private var totalSeconds: Int {
        if isPomodoroBreak {
            return max(1, module.config.pomodoroDurationSeconds(for: module.pomodoroPhase))
        }
        return max(1, module.config.breakDurationSeconds)
    }

    private var displayedRemainingSeconds: Int {
        isPomodoroBreak ? module.pomodoroRemainingSeconds : module.breakRemainingSeconds
    }

    private var progress: Double {
        let remaining = Double(max(0, displayedRemainingSeconds))
        return min(1.0, max(0.0, 1.0 - remaining / Double(totalSeconds)))
    }

    private var overlayProgressColor: Color {
        if isPomodoroBreak {
            return module.pomodoroPhase == .longBreak
                ? Color(red: 0.35, green: 0.55, blue: 0.98)
                : Color(red: 0.18, green: 0.72, blue: 0.48)
        }
        return Color(red: 0.231, green: 0.510, blue: 0.965)
    }

    private var overlaySubtitleText: String {
        if isPomodoroBreak {
            let task = module.config.pomodoroTaskLabel.trimmingCharacters(in: .whitespacesAndNewlines)
            return task.isEmpty ? "放松片刻，准备进入下一轮专注" : "当前任务：\(task)"
        }
        return module.config.customBreakMessage
    }

    private var targetConfirmationPhrase: String {
        module.config.effectiveConfirmationPhrase
    }

    private var confirmationMatch: StandLockModule.ConfirmationMatchResult {
        StandLockModule.evaluateConfirmationInput(typedPhrase, target: targetConfirmationPhrase)
    }

    private var phraseMatches: Bool {
        confirmationMatch.isExactMatch
    }

    private var confirmationStatusText: String {
        let match = confirmationMatch
        if match.isExactMatch {
            return "已匹配 \(match.targetCount) / \(match.targetCount) 字 · 可点击确认跳过"
        }
        if let expected = match.firstMismatchCharacter {
            return "已匹配 \(match.matchedPrefixCount) / \(match.targetCount) 字（第 \(match.matchedPrefixCount + 1) 字应为「\(expected)」）· 禁止粘贴"
        }
        return "已匹配 \(match.matchedPrefixCount) / \(match.targetCount) 字 · 禁止粘贴"
    }

    var body: some View {
        ZStack {
            // Calm dark translucent frosted backdrop
            StandLockBackdropBlurView(material: .fullScreenUI, blendingMode: .behindWindow, cornerRadius: nil)
                .ignoresSafeArea()

            Color.black.opacity(0.62)
                .ignoresSafeArea()

            VStack(spacing: 24) {
                Spacer(minLength: 24)

                // Top header chip
                HStack(spacing: 8) {
                    Image(systemName: isPomodoroBreak ? "timer" : "figure.stand")
                        .font(.system(size: 13, weight: .semibold))
                    Text(
                        isPomodoroBreak
                            ? "番茄钟 · \(module.pomodoroPhase.title)"
                            : "久坐提醒 · \(module.config.enforcementMode.title)"
                    )
                    .font(.system(size: 13, weight: .medium))
                }
                .foregroundStyle(Color.white.opacity(0.75))
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(
                    Capsule()
                        .fill(Color.white.opacity(0.10))
                )

                // Large calm tabular-nums countdown
                Text(StandLockModule.formatCompactBreakCountdown(displayedRemainingSeconds))
                    .font(.system(size: 84, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundStyle(Color.white)
                    .contentTransition(.numericText())

                // Progress bar
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(Color.white.opacity(0.16))
                        Capsule()
                            .fill(overlayProgressColor)
                            .frame(width: max(6, geo.size.width * progress))
                            .animation(.linear(duration: 0.9), value: progress)
                    }
                }
                .frame(width: 320, height: 6)

                if !overlaySubtitleText.isEmpty {
                    Text(overlaySubtitleText)
                        .font(.system(size: 15, weight: .regular))
                        .foregroundStyle(Color.white.opacity(0.78))
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 460)
                }

                // Guided stretch exercise card
                if module.config.showExerciseGuide {
                    exerciseCard
                }

                // Controls only on primary display
                if isPrimaryDisplay {
                    enforcementControls
                        .padding(.top, 4)
                }

                Spacer(minLength: 24)

                // Discreet footer hint
                footerHint
                    .padding(.bottom, 22)
            }
            .padding(.horizontal, 36)
        }
    }

    private var exerciseCard: some View {
        let ex = module.currentExercise
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: ex.symbolName)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(Color(red: 0.38, green: 0.65, blue: 1.0))
                    .frame(width: 32, height: 32)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Color.white.opacity(0.10))
                    )

                VStack(alignment: .leading, spacing: 2) {
                    Text(ex.title)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(Color.white)
                    Text("建议时长 \(ex.durationSeconds) 秒")
                        .font(.system(size: 11, weight: .medium).monospacedDigit())
                        .foregroundStyle(Color.white.opacity(0.62))
                }

                Spacer(minLength: 12)

                if isPrimaryDisplay {
                    Button(action: onNextExercise) {
                        Label("换一个动作", systemImage: "arrow.triangle.2.circlepath")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Color.white.opacity(0.9))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(Color.white.opacity(0.12))
                            )
                    }
                    .buttonStyle(.plain)
                }
            }

            Text(ex.description)
                .font(.system(size: 14, weight: .regular))
                .foregroundStyle(Color.white.opacity(0.86))
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(18)
        .frame(maxWidth: 480, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.white.opacity(0.08))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.white.opacity(0.14), lineWidth: 1)
        )
    }

    @ViewBuilder
    private var enforcementControls: some View {
        if isPomodoroBreak {
            Button("跳过本次休息", action: onSkip)
                .buttonStyle(StandLockOverlayButtonStyle(prominent: true))
        } else {
            switch module.config.enforcementMode {
        case .gentle:
            HStack(spacing: 12) {
                Button("推迟 5 分钟", action: onSnooze)
                    .buttonStyle(StandLockOverlayButtonStyle(prominent: false))
                Button("跳过本次", action: onSkip)
                    .buttonStyle(StandLockOverlayButtonStyle(prominent: true))
            }

        case .confirm:
            VStack(spacing: 12) {
                if !showConfirmPanel {
                    Button("想要跳过本次休息") {
                        withAnimation(.easeOut(duration: 0.18)) {
                            showConfirmPanel = true
                        }
                    }
                    .buttonStyle(StandLockOverlayButtonStyle(prominent: false))
                } else {
                    let target = targetConfirmationPhrase
                    VStack(spacing: 12) {
                        Text("请逐字手动输入下方确认语（禁止粘贴），或持续长按按钮 \(Int(StandLockConfig.holdToSkipDurationSeconds)) 秒以跳过")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Color.white.opacity(0.75))
                            .multilineTextAlignment(.center)

                        Text(target)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(Color.white.opacity(0.95))
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .frame(maxWidth: 440)
                            .background(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(Color.white.opacity(0.07))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .strokeBorder(Color.white.opacity(0.14), lineWidth: 1)
                            )

                        HStack(spacing: 8) {
                            NoPasteSkipTextField(
                                text: $typedPhrase,
                                placeholder: "请手动输入上方 \(target.count) 字确认语…",
                                onSubmit: { liveText in
                                    typedPhrase = liveText
                                    if StandLockModule.evaluateConfirmationInput(liveText, target: target).isExactMatch {
                                        onSkip()
                                    }
                                }
                            )
                            .frame(width: 340, height: 28)

                            Button("确认跳过") {
                                if phraseMatches {
                                    onSkip()
                                }
                            }
                            .buttonStyle(StandLockOverlayButtonStyle(prominent: true))
                            .disabled(!phraseMatches)
                        }

                        Text(confirmationStatusText)
                            .font(.system(size: 11, weight: .medium).monospacedDigit())
                            .foregroundStyle(phraseMatches ? Color.green.opacity(0.9) : Color.white.opacity(0.58))

                        // Native AppKit 10-second press-and-hold button (immune to RunLoop eventTracking & 1Hz SwiftUI redraws)
                        StandLockHoldToSkipButton(
                            duration: StandLockConfig.holdToSkipDurationSeconds,
                            onComplete: onSkip
                        )
                        .frame(width: 280, height: 36)
                    }
                    .padding(18)
                    .frame(maxWidth: 480)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(Color.white.opacity(0.08))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.14), lineWidth: 1)
                    )
                }
            }

        case .strict:
            HStack(spacing: 6) {
                Image(systemName: "lock.fill")
                    .font(.system(size: 12, weight: .semibold))
                Text("严格锁屏中，请享受片刻放松")
                    .font(.system(size: 13, weight: .medium))
            }
            .foregroundStyle(Color.white.opacity(0.75))
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(
                Capsule()
                    .fill(Color.white.opacity(0.10))
            )
        }
        }
    }

    private var footerHint: some View {
        Group {
            if isPomodoroBreak {
                Text("按 ESC 或点击上方按钮可一键跳过本次休息")
            } else {
                switch module.config.enforcementMode {
                case .gentle:
                    Text("按 ESC 可立即跳过本次休息")
                case .confirm:
                    Text("手动输入确认语或长按 10 秒可跳过 · 紧急退出 ⌘⌥⇧ESC")
                case .strict:
                    Text("倒计时结束后自动解锁 · 紧急安全退出 ⌘⌥⇧ESC")
                }
            }
        }
        .font(.system(size: 11, weight: .regular))
        .foregroundStyle(Color.white.opacity(0.45))
    }
}

// MARK: - Native AppKit 10-Second Hold-to-Skip Control

@MainActor
private final class StandLockHoldToSkipNSView: NSView {
    var duration: TimeInterval = StandLockConfig.holdToSkipDurationSeconds
    var onComplete: (() -> Void)?

    private var isHolding: Bool = false
    private var holdStartTime: CFAbsoluteTime = 0
    private var progress: CGFloat = 0
    private var remainingSeconds: TimeInterval = StandLockConfig.holdToSkipDurationSeconds
    private var hasTriggered: Bool = false
    private var cancelledByDragOut: Bool = false
    private var dragOutResetWorkItem: DispatchWorkItem?
    private var holdTimer: DispatchSourceTimer?
    private var resignObserver: NSObjectProtocol?

    override var isOpaque: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    deinit {
        holdTimer?.cancel()
        holdTimer = nil
        if let obs = resignObserver {
            NotificationCenter.default.removeObserver(obs)
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let obs = resignObserver {
            NotificationCenter.default.removeObserver(obs)
            resignObserver = nil
        }
        if let win = window {
            resignObserver = NotificationCenter.default.addObserver(
                forName: NSWindow.didResignKeyNotification,
                object: win,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.cancelHold(draggedOut: false)
                }
            }
        }
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil {
            cancelHold(draggedOut: false)
            if let obs = resignObserver {
                NotificationCenter.default.removeObserver(obs)
                resignObserver = nil
            }
        }
        super.viewWillMove(toWindow: newWindow)
    }

    override func mouseDown(with event: NSEvent) {
        dragOutResetWorkItem?.cancel()
        dragOutResetWorkItem = nil
        cancelledByDragOut = false
        hasTriggered = false
        isHolding = true
        holdStartTime = CFAbsoluteTimeGetCurrent()
        progress = 0
        remainingSeconds = max(0.5, duration)
        startTimer()
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        guard isHolding else { return }
        let pt = convert(event.locationInWindow, from: nil)
        if !bounds.insetBy(dx: -12, dy: -12).contains(pt) {
            cancelHold(draggedOut: true)
        }
    }

    override func mouseUp(with event: NSEvent) {
        if isHolding {
            cancelHold(draggedOut: false)
        }
    }

    private func startTimer() {
        holdTimer?.cancel()
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now(), repeating: .milliseconds(33), leeway: .milliseconds(8))
        timer.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                self?.onHoldTick()
            }
        }
        timer.resume()
        holdTimer = timer
    }

    private func onHoldTick() {
        guard isHolding, !hasTriggered else { return }
        let total = max(0.5, duration)
        let elapsed = max(0, CFAbsoluteTimeGetCurrent() - holdStartTime)
        if elapsed > 0.18 && (NSEvent.pressedMouseButtons & 1) == 0 {
            cancelHold(draggedOut: false)
            return
        }
        progress = CGFloat(min(1.0, elapsed / total))
        remainingSeconds = max(0, total - elapsed)
        needsDisplay = true

        if elapsed >= total {
            hasTriggered = true
            isHolding = false
            holdTimer?.cancel()
            holdTimer = nil
            onComplete?()
        }
    }

    private func cancelHold(draggedOut: Bool) {
        let wasHolding = isHolding
        isHolding = false
        holdTimer?.cancel()
        holdTimer = nil
        progress = 0
        remainingSeconds = max(0.5, duration)
        if draggedOut && wasHolding {
            cancelledByDragOut = true
            dragOutResetWorkItem?.cancel()
            let item = DispatchWorkItem { [weak self] in
                self?.cancelledByDragOut = false
                self?.needsDisplay = true
            }
            dragOutResetWorkItem = item
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2, execute: item)
        }
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let rect = bounds.insetBy(dx: 0.5, dy: 0.5)
        let radius: CGFloat = 8
        let clipPath = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)

        NSGraphicsContext.saveGraphicsState()
        clipPath.addClip()

        // Base translucent fill
        NSColor.white.withAlphaComponent(isHolding ? 0.16 : 0.11).setFill()
        rect.fill()

        // Smooth orange progress fill
        if progress > 0.001 {
            let fillRect = NSRect(x: rect.minX, y: rect.minY, width: rect.width * progress, height: rect.height)
            NSColor.systemOrange.withAlphaComponent(0.62).setFill()
            fillRect.fill()
        }
        NSGraphicsContext.restoreGraphicsState()

        // Border
        clipPath.lineWidth = 1.0
        NSColor.white.withAlphaComponent(isHolding ? 0.35 : 0.22).setStroke()
        clipPath.stroke()

        // Centered icon + monospaced label
        let labelText: String
        if isHolding {
            labelText = String(format: "继续按住… %.1f 秒", remainingSeconds)
        } else if cancelledByDragOut {
            labelText = "已移出按钮，请重新长按 \(Int(duration)) 秒"
        } else {
            labelText = "长按 \(Int(duration)) 秒跳过"
        }

        let font = NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .medium)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: NSColor.white
        ]
        let attrStr = NSAttributedString(string: labelText, attributes: attrs)
        let textSize = attrStr.size()

        let symConfig = NSImage.SymbolConfiguration(pointSize: 12, weight: .medium)
            .applying(.init(paletteColors: [.white]))
        let iconImg = NSImage(systemSymbolName: "hand.tap", accessibilityDescription: nil)?
            .withSymbolConfiguration(symConfig)
        let iconW: CGFloat = iconImg != nil ? 15 : 0
        let spacing: CGFloat = iconImg != nil ? 6 : 0
        let totalW = iconW + spacing + textSize.width
        let startX = round((bounds.width - totalW) / 2.0)

        if let icon = iconImg {
            let iconRect = NSRect(
                x: startX,
                y: round((bounds.height - 15) / 2.0),
                width: 15,
                height: 15
            )
            icon.draw(in: iconRect)
        }

        let textOrigin = NSPoint(
            x: startX + iconW + spacing,
            y: round((bounds.height - textSize.height) / 2.0)
        )
        attrStr.draw(at: textOrigin)
    }
}

private struct StandLockHoldToSkipButton: NSViewRepresentable {
    let duration: TimeInterval
    let onComplete: () -> Void

    func makeNSView(context: Context) -> StandLockHoldToSkipNSView {
        let view = StandLockHoldToSkipNSView()
        view.duration = duration
        view.onComplete = onComplete
        return view
    }

    func updateNSView(_ nsView: StandLockHoldToSkipNSView, context: Context) {
        // Only refresh callback & duration — NEVER interrupt an active hold during 1Hz SwiftUI ticks.
        nsView.duration = duration
        nsView.onComplete = onComplete
    }
}

// MARK: - Anti-Paste AppKit Text Field for Confirmation Phrase

/// Custom plain-text field editor that strictly blocks clipboard/drag paste while
/// preserving full Chinese IME (WeType / Pinyin) multi-character composition & commit.
public final class StandLockNoPasteFieldEditor: NSTextView {
    public var onLiveTextChanged: ((String) -> Void)?

    public convenience init() {
        let textStorage = NSTextStorage()
        let layoutManager = NSLayoutManager()
        textStorage.addLayoutManager(layoutManager)
        let textContainer = NSTextContainer(
            size: NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        )
        textContainer.widthTracksTextView = false
        textContainer.heightTracksTextView = false
        layoutManager.addTextContainer(textContainer)
        self.init(frame: .zero, textContainer: textContainer)
    }

    public override init(frame frameRect: NSRect, textContainer container: NSTextContainer?) {
        super.init(frame: frameRect, textContainer: container)
        configureForConfirmationInput()
    }

    public required init?(coder: NSCoder) {
        super.init(coder: coder)
        configureForConfirmationInput()
    }

    private func configureForConfirmationInput() {
        isFieldEditor = true
        isRichText = false
        importsGraphics = false
        usesFontPanel = false
        usesRuler = false
        allowsUndo = true
        isAutomaticQuoteSubstitutionEnabled = false
        isAutomaticDashSubstitutionEnabled = false
        isAutomaticTextReplacementEnabled = false
        isAutomaticSpellingCorrectionEnabled = false
        isContinuousSpellCheckingEnabled = false
        isGrammarCheckingEnabled = false
        isAutomaticLinkDetectionEnabled = false
        isAutomaticDataDetectionEnabled = false
        unregisterDraggedTypes()
    }

    private func beepIfInteractive() {
        if NSApp != nil {
            NSSound.beep()
        }
    }

    private func notifyLiveTextChanged() {
        onLiveTextChanged?(self.string)
    }

    public override func insertText(_ string: Any, replacementRange: NSRange) {
        // NEVER reject multi-character Chinese IME commits (e.g. WeType/Pinyin inserting 2–23 chars at once).
        super.insertText(string, replacementRange: replacementRange)
        notifyLiveTextChanged()
    }

    public override func unmarkText() {
        super.unmarkText()
        notifyLiveTextChanged()
    }

    public override func didChangeText() {
        super.didChangeText()
        notifyLiveTextChanged()
    }

    public override func paste(_ sender: Any?) {
        beepIfInteractive()
    }

    public override func pasteAsPlainText(_ sender: Any?) {
        beepIfInteractive()
    }

    public override func pasteAsRichText(_ sender: Any?) {
        beepIfInteractive()
    }

    public override func readSelection(from pboard: NSPasteboard, type: NSPasteboard.PasteboardType) -> Bool {
        beepIfInteractive()
        return false
    }

    public override func readSelection(from pboard: NSPasteboard) -> Bool {
        beepIfInteractive()
        return false
    }

    public override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        []
    }

    public override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        beepIfInteractive()
        return false
    }

    public override func validateUserInterfaceItem(_ item: NSValidatedUserInterfaceItem) -> Bool {
        let blocked: Set<Selector> = [
            #selector(NSText.paste(_:)),
            #selector(NSTextView.pasteAsPlainText(_:)),
            #selector(NSTextView.pasteAsRichText(_:))
        ]
        if let action = item.action, blocked.contains(action) {
            return false
        }
        return super.validateUserInterfaceItem(item)
    }

    public override func menu(for event: NSEvent) -> NSMenu? {
        guard let menu = super.menu(for: event) else { return nil }
        let blocked: Set<Selector> = [
            #selector(NSText.paste(_:)),
            #selector(NSTextView.pasteAsPlainText(_:)),
            #selector(NSTextView.pasteAsRichText(_:))
        ]
        for item in menu.items {
            if let act = item.action, blocked.contains(act) {
                menu.removeItem(item)
            }
        }
        return menu
    }
}

private final class NoPasteNSTextField: NSTextField {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        unregisterDraggedTypes()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        unregisterDraggedTypes()
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if mods.contains(.command), event.charactersIgnoringModifiers?.lowercased() == "v" {
            if NSApp != nil {
                NSSound.beep()
            }
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}

private struct NoPasteSkipTextField: NSViewRepresentable {
    @Binding var text: String
    let placeholder: String
    let onSubmit: (String) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeNSView(context: Context) -> NoPasteNSTextField {
        let field = NoPasteNSTextField()
        field.placeholderString = placeholder
        field.isBordered = true
        field.isBezeled = true
        field.bezelStyle = .roundedBezel
        field.focusRingType = .default
        field.font = NSFont.systemFont(ofSize: 13)
        field.usesSingleLineMode = true
        field.lineBreakMode = .byTruncatingHead
        field.delegate = context.coordinator
        field.stringValue = text
        return field
    }

    func updateNSView(_ nsView: NoPasteNSTextField, context: Context) {
        context.coordinator.parent = self
        if nsView.placeholderString != placeholder {
            nsView.placeholderString = placeholder
        }

        if !context.coordinator.didRequestInitialFocus, let win = nsView.window {
            context.coordinator.didRequestInitialFocus = true
            DispatchQueue.main.async {
                if win.firstResponder == nil || win.firstResponder === win {
                    win.makeFirstResponder(nsView)
                }
            }
        }

        // Attach live editor callback & NEVER clobber active user editing during 1 Hz countdown ticks.
        if let editor = nsView.currentEditor() as? StandLockNoPasteFieldEditor {
            context.coordinator.bind(editor: editor)
            if !editor.hasMarkedText() {
                let liveText = editor.string
                if liveText != text {
                    DispatchQueue.main.async {
                        if self.text != liveText {
                            self.text = liveText
                        }
                    }
                }
            }
            return
        }

        if let editor = nsView.currentEditor() as? NSTextView {
            if !editor.hasMarkedText() {
                let liveText = editor.string
                if liveText != text {
                    DispatchQueue.main.async {
                        if self.text != liveText {
                            self.text = liveText
                        }
                    }
                }
            }
            return
        }

        if nsView.stringValue != text {
            nsView.stringValue = text
        }
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: NoPasteSkipTextField
        var didRequestInitialFocus: Bool = false

        init(_ parent: NoPasteSkipTextField) {
            self.parent = parent
        }

        func bind(editor: StandLockNoPasteFieldEditor) {
            editor.onLiveTextChanged = { [weak self] liveString in
                self?.syncText(liveString)
            }
        }

        private func syncText(_ liveString: String) {
            if parent.text != liveString {
                parent.text = liveString
            }
        }

        func controlTextDidBeginEditing(_ obj: Notification) {
            if let editor = obj.userInfo?["NSFieldEditor"] as? StandLockNoPasteFieldEditor {
                bind(editor: editor)
                syncText(editor.string)
            } else if let editor = obj.userInfo?["NSFieldEditor"] as? NSTextView {
                syncText(editor.string)
            }
        }

        func controlTextDidChange(_ obj: Notification) {
            if let editor = obj.userInfo?["NSFieldEditor"] as? StandLockNoPasteFieldEditor {
                bind(editor: editor)
                syncText(editor.string)
                return
            }
            if let editor = obj.userInfo?["NSFieldEditor"] as? NSTextView {
                syncText(editor.string)
                return
            }
            if let field = obj.object as? NSTextField {
                syncText(field.stringValue)
            }
        }

        func controlTextDidEndEditing(_ obj: Notification) {
            if let editor = obj.userInfo?["NSFieldEditor"] as? NSTextView {
                syncText(editor.string)
            } else if let field = obj.object as? NSTextField {
                syncText(field.stringValue)
            }
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            if commandSelector == #selector(NSResponder.insertNewline(_:)) {
                if textView.hasMarkedText() {
                    return false
                }
                let live = textView.string
                syncText(live)
                parent.onSubmit(live)
                return true
            }
            return false
        }
    }
}

private struct StandLockOverlayButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    let prominent: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(Color.white.opacity(isEnabled ? 1.0 : 0.4))
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(
                        prominent
                            ? Color(red: 0.231, green: 0.510, blue: 0.965).opacity(isEnabled ? (configuration.isPressed ? 0.78 : 0.95) : 0.35)
                            : Color.white.opacity(configuration.isPressed ? 0.20 : 0.12)
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Color.white.opacity(prominent ? 0.0 : 0.18), lineWidth: 1)
            )
    }
}

private struct StandLockBackdropBlurView: NSViewRepresentable {
    let material: NSVisualEffectView.Material
    let blendingMode: NSVisualEffectView.BlendingMode
    let cornerRadius: CGFloat?

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        configure(view)
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        configure(nsView)
    }

    private func configure(_ view: NSVisualEffectView) {
        view.material = material
        view.blendingMode = blendingMode
        view.state = .active
        if let radius = cornerRadius, radius > 0 {
            view.wantsLayer = true
            view.layer?.cornerRadius = radius
            view.layer?.cornerCurve = .continuous
            view.layer?.masksToBounds = true
        }
    }
}
