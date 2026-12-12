import AppKit
import SwiftUI

/// Lightweight floating HUD toast overlay.
/// Creates its NSPanel lazily on show and destroys it completely after dismissal (0% idle GPU).
@MainActor
public final class HUDToast {
    public static let shared = HUDToast()

    public enum Style {
        case info
        case success
        case warning
        case error

        var defaultIcon: String {
            switch self {
            case .info: return "info.circle"
            case .success: return "checkmark.circle.fill"
            case .warning: return "exclamationmark.triangle.fill"
            case .error: return "xmark.circle.fill"
            }
        }

        var iconColor: Color {
            switch self {
            case .info: return KKTheme.accent
            case .success: return KKTheme.statusOnline
            case .warning: return KKTheme.statusWarning
            case .error: return KKTheme.statusDanger
            }
        }
    }

    private var panel: NSPanel?
    private var dismissWorkItem: DispatchWorkItem?
    private var presentationGeneration: UInt64 = 0

    public var isVisible: Bool {
        panel?.isVisible ?? false
    }

    private init() {
        NotificationCenter.default.addObserver(
            forName: .kkShowHUD,
            object: nil,
            queue: .main
        ) { [weak self] note in
            let title = (note.userInfo?["title"] as? String)
                ?? (note.userInfo?["message"] as? String)
                ?? (note.object as? String)
            let subtitle = note.userInfo?["subtitle"] as? String
            let icon = note.userInfo?["icon"] as? String
            let styleName = note.userInfo?["style"] as? String
            guard let title, !title.isEmpty else { return }
            let composed: String
            if let subtitle, !subtitle.isEmpty {
                composed = "\(title) · \(subtitle)"
            } else {
                composed = title
            }
            let style: Style
            switch styleName {
            case "success": style = .success
            case "warning": style = .warning
            case "error": style = .error
            default: style = .info
            }
            Task { @MainActor in
                self?.show(composed, icon: icon, style: style)
            }
        }
    }

    public func show(
        _ message: String,
        icon: String? = nil,
        style: Style = .info,
        duration: TimeInterval = 2.0
    ) {
        dismissWorkItem?.cancel()
        dismissWorkItem = nil
        presentationGeneration &+= 1
        let activeGeneration = presentationGeneration

        let contentView = HUDToastContentView(
            message: message,
            icon: icon ?? style.defaultIcon,
            iconColor: style.iconColor
        )
        let glassHost = KKGlassHostingView(
            rootView: contentView,
            cornerRadius: 20,
            style: .regular,
            isInteractive: false,
            fallbackMaterial: .popover
        )
        let fittingSize = glassHost.fittingSize
        let width = min(max(ceil(fittingSize.width), 160), 420)
        let height = max(ceil(fittingSize.height), 40)
        glassHost.updateGlass(cornerRadius: height / 2.0)
        glassHost.frame = NSRect(x: 0, y: 0, width: width, height: height)
        glassHost.autoresizingMask = [.width, .height]

        let targetPanel: NSPanel
        if let existing = panel {
            targetPanel = existing
            targetPanel.contentView = glassHost
        } else {
            let newPanel = NSPanel(
                contentRect: NSRect(x: 0, y: 0, width: width, height: height),
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            newPanel.isOpaque = false
            newPanel.backgroundColor = .clear
            newPanel.hasShadow = true
            newPanel.level = .floating
            newPanel.ignoresMouseEvents = true
            newPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
            newPanel.isReleasedWhenClosed = false
            newPanel.contentView = glassHost
            newPanel.alphaValue = 0
            panel = newPanel
            targetPanel = newPanel
        }

        let screen = activeScreen()
        let visibleFrame = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let originX = visibleFrame.midX - width / 2
        let originY = visibleFrame.minY + 72
        targetPanel.setFrame(NSRect(x: originX, y: originY, width: width, height: height), display: true)
        targetPanel.orderFrontRegardless()
        targetPanel.invalidateShadow()

        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.14
            targetPanel.animator().alphaValue = 1.0
        }

        let workItem = DispatchWorkItem { [weak self] in
            guard let self, self.presentationGeneration == activeGeneration else { return }
            self.dismiss()
        }
        dismissWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: workItem)
    }

    public func dismiss() {
        dismissWorkItem?.cancel()
        dismissWorkItem = nil
        guard let currentPanel = panel else { return }
        let dismissGeneration = presentationGeneration

        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.18
            currentPanel.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            Task { @MainActor in
                guard let self,
                      self.presentationGeneration == dismissGeneration,
                      self.panel === currentPanel else { return }
                currentPanel.orderOut(nil)
                self.panel = nil
                DispatchQueue.main.async {
                    currentPanel.contentView = nil
                }
            }
        })
    }

    private func activeScreen() -> NSScreen? {
        let mouse = NSEvent.mouseLocation
        return NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
    }
}

private struct HUDToastContentView: View {
    let message: String
    let icon: String
    let iconColor: Color

    var body: some View {
        HStack(spacing: KKSpace.sm) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .semibold))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(iconColor)
            Text(message)
                .font(KKFont.bodyMediumNumeric)
                .monospacedDigit()
                .foregroundStyle(KKTheme.textPrimary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: 388)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }
}
