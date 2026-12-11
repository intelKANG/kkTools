import Foundation
import AppKit

/// Tracks the most recently active external (non-kkTool) macOS application so floating panels
/// (`ClipboardPanel`, `CaptureModule`, `WindowSnapModule`, `MenuBarFloatingPanel`) can reliably
/// restore focus or target the user's real foreground window even after `kkTool` activates itself.
@MainActor
public final class AppFocusTracker {
    public static let shared = AppFocusTracker()

    public private(set) var lastExternalApp: NSRunningApplication?

    private var activateObserver: NSObjectProtocol?
    private var terminateObserver: NSObjectProtocol?

    private static let ignoredBundleIDs: Set<String> = [
        "com.kang.kktool",
        "com.kang.kktool.findersync",
        "com.apple.loginwindow",
        "com.apple.ScreenSaver.Engine"
    ]

    public init() {}

    /// Starts observing `NSWorkspace` app activation changes and seeds `lastExternalApp`
    /// if the current frontmost app is an external user application.
    public func startTracking() {
        if let frontmost = NSWorkspace.shared.frontmostApplication,
           Self.isValidExternalApp(frontmost) {
            lastExternalApp = frontmost
        }

        guard activateObserver == nil else { return }

        let center = NSWorkspace.shared.notificationCenter
        activateObserver = center.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            let app = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)
                ?? NSWorkspace.shared.frontmostApplication
            guard let app else { return }
            MainActor.assumeIsolated {
                guard let self else { return }
                if Self.isValidExternalApp(app) {
                    self.lastExternalApp = app
                }
            }
        }

        terminateObserver = center.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            let terminated = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            guard let pid = terminated?.processIdentifier else { return }
            MainActor.assumeIsolated {
                guard let self else { return }
                if self.lastExternalApp?.processIdentifier == pid {
                    self.lastExternalApp = nil
                }
            }
        }
    }

    /// Re-activates the most recently active external application if still running.
    @discardableResult
    public func restoreLastExternalApp() -> Bool {
        guard let app = lastExternalApp, !app.isTerminated else {
            lastExternalApp = nil
            return false
        }
        return activateRunningApp(app)
    }

    private static func isValidExternalApp(_ app: NSRunningApplication) -> Bool {
        guard !app.isTerminated else { return false }
        if app.processIdentifier == ProcessInfo.processInfo.processIdentifier {
            return false
        }
        let selfBundleID = Bundle.main.bundleIdentifier ?? "com.kang.kktool"
        if let bundleID = app.bundleIdentifier {
            if bundleID == selfBundleID || ignoredBundleIDs.contains(bundleID) {
                return false
            }
        }
        if let name = app.localizedName,
           name == "loginwindow" || name == "ScreenSaverEngine" {
            return false
        }
        return true
    }

    private func activateRunningApp(_ app: NSRunningApplication) -> Bool {
        if #available(macOS 14.0, *) {
            NSApp.yieldActivation(to: app)
        }
        // rawValue (1 << 1) == .activateIgnoringOtherApps without triggering macOS 14 deprecation warning under -warnings-as-errors
        let forceOptions = NSApplication.ActivationOptions(rawValue: 1 << 1)
        _ = app.activate(options: forceOptions)
        return true
    }
}
