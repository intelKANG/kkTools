import AppKit
import SwiftUI

/// Values only. A preview never starts the scheduler or alters the real break.
struct RestPresentation {
    let config: StandLockConfig
    let phase: PomodoroPhase?
    let remaining: Int
    let planned: Int

    var total: Int { max(1, phase.map { config.pomodoroDurationSeconds(for: $0) } ?? planned) }
    var progress: Double { max(0, min(1, 1 - Double(remaining) / Double(total))) }
    var title: String { phase == nil ? "久坐提醒" : "番茄钟" }
    var mode: String { phase?.title ?? config.enforcementMode.title }
    var message: String {
        guard phase != nil else { return config.customBreakMessage.trimmingCharacters(in: .whitespacesAndNewlines) }
        let task = config.pomodoroTaskLabel.trimmingCharacters(in: .whitespacesAndNewlines)
        return task.isEmpty ? "放松片刻，准备进入下一轮专注" : task
    }
    var canSkip: Bool { phase != nil || config.enforcementMode == .gentle }
    var accent: Color {
        phase == .longBreak ? Color(red: 0.83, green: 0.79, blue: 1)
                            : Color(red: 0.60, green: 0.95, blue: 0.85)
    }
}

private struct RestDial: View {
    let state: RestPresentation
    let diameter: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            Circle().fill(.black.opacity(0.12))
            Circle().stroke(.white.opacity(0.21), lineWidth: 3)
            Canvas { context, size in
                let center = size.width * 0.5
                context.translateBy(x: center, y: center)
                for tick in 0..<60 {
                    let major = tick.isMultiple(of: 5)
                    let mark = CGRect(x: -0.65, y: 8 - center, width: 1.3, height: major ? 7 : 3)
                    context.fill(Path(roundedRect: mark, cornerRadius: 1),
                                 with: .color(.white.opacity(major ? 0.52 : 0.22)))
                    context.rotate(by: .degrees(6))
                }
            }
            ZStack {
                Circle().trim(from: 0, to: state.progress)
                    .stroke(state.accent, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Circle().fill(state.accent).frame(width: 10, height: 10)
                    .shadow(color: state.accent.opacity(0.85), radius: 6)
                    .offset(y: -diameter / 2)
                    .rotationEffect(.degrees(360 * state.progress))
            }
            .animation(reduceMotion ? nil : .linear(duration: 0.5), value: state.progress)
            VStack(spacing: diameter * 0.014) {
                Label(state.title, systemImage: state.phase == nil ? "figure.stand" : "timer")
                    .font(.system(size: max(12, diameter * 0.053), weight: .medium))
                    .foregroundStyle(state.accent)
                Text(StandLockModule.formatCompactBreakCountdown(state.remaining))
                    .font(.system(size: diameter * 0.28, weight: .medium, design: .rounded).monospacedDigit())
                    .minimumScaleFactor(0.62)
                    .lineLimit(1)
                    .frame(width: diameter * 0.81)
                Text(state.mode)
                    .font(.system(size: max(11, diameter * 0.046), weight: .medium))
                    .foregroundStyle(.white.opacity(0.8))
            }
        }
        .frame(width: diameter, height: diameter)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(state.title)，\(state.mode)，剩余 \(StandLockModule.formatBreakDurationZH(state.remaining))")
    }
}

private struct RestSurface: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var solid
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 24, style: .continuous)
        content
            .background(Color(red: 0.035, green: 0.10, blue: 0.16)
                .opacity(solid || contrast == .increased ? 1 : 0.76), in: shape)
            .overlay(shape.strokeBorder(.white.opacity(contrast == .increased ? 0.55 : 0.19)))
    }
}

private struct RestButton: ButtonStyle {
    var accent: Color = .white
    var primary = false
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(primary && enabled ? Color.black : (enabled ? accent : .white.opacity(0.66)))
            .padding(.horizontal, 15)
            .frame(minHeight: 34)
            .background(primary && enabled ? accent : .white.opacity(0.11), in: Capsule())
            .overlay(Capsule().strokeBorder(.white.opacity(0.13)))
            .contentShape(Capsule())
            .opacity(configuration.isPressed ? 0.72 : 1)
    }
}

struct RestOverlay: View {
    let state: RestPresentation
    let exercise: StandLockExercise
    let primary: Bool
    let onSkip: () -> Void
    let onSnooze: () -> Void
    let onNextExercise: () -> Void
    @State private var confirming = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geo in
            let height = geo.size.height
            let width = max(1, min(540, geo.size.width - 40))
            let expanded = primary && confirming && !state.canSkip && state.config.enforcementMode == .confirm
            let compact = height < (expanded ? 810 : 670)
            let diameter = min(width * 0.86, min(320, max(158, height * (expanded ? 0.30 : 0.36))))
            let spacing: CGFloat = height < 550 ? 9 : (compact ? 12 : 24)
            ZStack {
                RestLandscape(longBreak: state.phase == .longBreak).equatable().ignoresSafeArea()
                ScrollViewReader { proxy in
                    ScrollView(.vertical) {
                        VStack(spacing: spacing) {
                            RestDial(state: state, diameter: diameter)
                            if !state.message.isEmpty {
                                Text(state.message)
                                    .font(.system(size: compact ? 16 : 19, weight: .medium))
                                    .lineSpacing(4).multilineTextAlignment(.center)
                                    .shadow(color: .black.opacity(0.8), radius: 6, y: 1)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            if state.config.showExerciseGuide {
                                guide(compact: compact)
                            }
                            if primary { controls.id("break-controls") }
                        }
                        .frame(width: width)
                        .padding(.vertical, spacing)
                        .frame(maxWidth: .infinity, minHeight: max(0, height - 36))
                    }
                    .scrollBounceBehavior(.basedOnSize)
                    .padding(.bottom, 36)
                    .onChange(of: expanded, initial: true) { _, isOpen in
                        if isOpen {
                            DispatchQueue.main.async { proxy.scrollTo("break-controls", anchor: .bottom) }
                        }
                    }
                }

                if primary {
                    Text(state.canSkip ? "按 Esc 跳过" : "紧急退出   ⌘ ⌥ ⇧ Esc")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.white.opacity(0.78))
                        .padding(.bottom, 16)
                        .frame(maxHeight: .infinity, alignment: .bottom)
                }
            }
            .foregroundStyle(.white)
            .environment(\.colorScheme, .dark)
        }
    }

    private func guide(compact: Bool) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: exercise.symbolName)
                .font(.system(size: compact ? 20 : 24, weight: .medium))
                .foregroundStyle(state.accent)
                .frame(width: compact ? 40 : 50, height: compact ? 40 : 50)
                .background(state.accent.opacity(0.14), in: Circle())
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 10) {
                    Text(exercise.title).font(.system(size: compact ? 16 : 18, weight: .semibold))
                    Text("\(exercise.durationSeconds) 秒")
                        .font(.system(size: 13, weight: .medium).monospacedDigit())
                        .foregroundStyle(state.accent)
                    Spacer(minLength: 0)
                    if primary {
                        Button(action: onNextExercise) {
                            Label("换一个", systemImage: "arrow.triangle.2.circlepath")
                                .font(.system(size: 13, weight: .medium))
                                .padding(.vertical, 5)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("换一个动作")
                    }
                }
                Text(exercise.description)
                    .font(.system(size: compact ? 14 : 16))
                    .foregroundStyle(.white.opacity(0.88))
                    .lineSpacing(4)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, compact ? 16 : 21)
        .padding(.vertical, compact ? 12 : 18)
        .modifier(RestSurface())
    }

    @ViewBuilder private var controls: some View {
        if state.canSkip {
            HStack(spacing: 10) {
                if state.phase == nil {
                    Button("推迟 5 分钟", action: onSnooze)
                }
                Button("跳过本次休息", action: onSkip)
            }
            .buttonStyle(RestButton())
        } else if state.config.enforcementMode == .strict {
            Label("倒计时结束后自动解锁", systemImage: "lock.fill")
                .font(.system(size: 13, weight: .medium)).foregroundStyle(.white.opacity(0.84))
        } else if confirming {
            RestConfirmation(target: state.config.effectiveConfirmationPhrase, accent: state.accent,
                             onSkip: onSkip, onCancel: { setConfirming(false) })
        } else {
            Button("跳过本次休息…") { setConfirming(true) }.buttonStyle(RestButton())
        }
    }

    private func setConfirming(_ value: Bool) {
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) {
            confirming = value
        }
    }
}

private struct RestConfirmation: View {
    let target: String
    let accent: Color
    let onSkip: () -> Void
    let onCancel: () -> Void
    @State private var text = ""
    @State private var composing = false

    var body: some View {
        let match = StandLockModule.evaluateConfirmationInput(text, target: target)
        VStack(alignment: .leading, spacing: 11) {
            HStack {
                StandLockHoldToSkipButton(duration: StandLockConfig.holdToSkipDurationSeconds, onComplete: onSkip)
                    .frame(maxWidth: .infinity).frame(height: 38)
                Button("继续休息", action: onCancel).buttonStyle(RestButton())
            }
            HStack {
                Text("或手动输入下方文字，不能粘贴")
                Spacer()
                Text(composing ? "正在选字…" : match.hint)
                    .foregroundStyle(match.hasError && !composing ? Color.orange : accent)
            }
            .font(.system(size: 12, weight: .medium).monospacedDigit())
            .foregroundStyle(.white.opacity(0.8))
            let marked = Text(String(match.normalizedTarget.prefix(match.matchedPrefixCount))).foregroundColor(accent)
            let pending = Text(String(match.normalizedTarget.dropFirst(match.matchedPrefixCount)))
            Text("\(marked)\(pending)")
                .font(.system(size: 16, weight: .medium))
                .lineSpacing(4)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                NoPasteSkipTextField(text: $text, composing: $composing, placeholder: "在这里输入确认语") { live in
                    if StandLockModule.evaluateConfirmationInput(live, target: target).isExactMatch { onSkip() }
                }
                .frame(maxWidth: .infinity).frame(height: 30)
                Button("确认跳过") {
                    if !composing && match.isExactMatch { onSkip() }
                }
                .buttonStyle(RestButton(accent: accent, primary: true))
                .disabled(composing || !match.isExactMatch)
            }
        }
        .padding(18)
        .modifier(RestSurface())
    }
}

extension StandLockModule.ConfirmationMatchResult {
    var hasError: Bool { normalizedTyped.count > matchedPrefixCount }

    var hint: String {
        if isExactMatch { return "已匹配，按回车跳过" }
        if let expected = firstMismatchCharacter { return "第 \(matchedPrefixCount + 1) 字应为「\(expected)」" }
        if hasError { return "多输入了 \(normalizedTyped.count - targetCount) 字" }
        return "\(matchedPrefixCount) / \(targetCount) 字"
    }
}

/// A regular, closable window uses the same field editor as the live overlay.
/// All completion paths lead only to close(). No real break, stats or preference writes.
@MainActor
enum RestPreview {
    static func makeWindow(config: StandLockConfig, phase: PomodoroPhase?, exercise: StandLockExercise) -> NSWindow {
        let frame = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1024, height: 768)
        let size = NSSize(width: min(1080, frame.width * 0.9), height: min(740, frame.height * 0.84))
        let window = StandLockOverlayWindow(contentRect: NSRect(origin: .zero, size: size),
                                          styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.title = "休息预览"
        window.minSize = NSSize(width: 460, height: 400)
        window.appearance = NSAppearance(named: .darkAqua)
        let close: () -> Void = { [weak window] in window?.close() }
        window.onEscapeKey = close
        window.onEmergencyExitKey = close
        let root = PreviewContent(config: config, phase: phase, exercise: exercise, close: close)
        let host = NSHostingView(rootView: root)
        host.sizingOptions = []
        host.frame = NSRect(origin: .zero, size: size)
        host.autoresizingMask = [.width, .height]
        window.contentView = host
        window.center()
        return window
    }

    private struct PreviewContent: View {
        let config: StandLockConfig
        let phase: PomodoroPhase?
        @State var exercise: StandLockExercise
        let close: () -> Void
        @State private var remaining: Int?

        private var duration: Int { phase.map { config.pomodoroDurationSeconds(for: $0) } ?? config.breakDurationSeconds }

        var body: some View {
            let state = RestPresentation(config: config, phase: phase, remaining: remaining ?? duration, planned: duration)
            RestOverlay(state: state, exercise: exercise, primary: true, onSkip: close, onSnooze: close) {
                if let next = StandLockExercise.builtIn.filter({ $0.id != exercise.id }).randomElement() {
                    exercise = next
                }
            }
            .task {
                for tick in (0..<duration).reversed() {
                    do { try await Task.sleep(for: .seconds(1)) } catch { return }
                    remaining = tick
                }
                close()
            }
        }
    }
}
