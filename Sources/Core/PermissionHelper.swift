import Foundation
import AppKit
import ApplicationServices
import CoreGraphics
import FinderSync

/// Authorization status for macOS system permissions.
public enum PermissionStatus: String, Sendable {
    case granted
    case denied
    case notDetermined
}

/// Deep-link targets in macOS System Settings.
public enum SystemSettingsPane {
    case accessibility
    case screenRecording
    case automation
    case extensions
    case fullDiskAccess

    public var url: URL {
        switch self {
        case .accessibility:
            return URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!
        case .screenRecording:
            return URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!
        case .automation:
            return URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation")!
        case .extensions:
            if ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 15 {
                return URL(string: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension")!
            }
            return URL(string: "x-apple.systempreferences:com.apple.ExtensionsPreferences")!
        case .fullDiskAccess:
            return URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!
        }
    }
}

/// Inspects macOS TCC permissions and provides one-click deep links to System Settings.
@MainActor
public final class PermissionHelper: ObservableObject {
    public static let shared = PermissionHelper()

    public nonisolated static let finderExtensionBundleID = "com.kang.kktool.findersync"
    public nonisolated static let edgeBundleID = "com.microsoft.edgemac"

    @Published public private(set) var accessibilityGranted: Bool = false
    @Published public private(set) var screenRecordingGranted: Bool = false
    @Published public private(set) var finderExtensionEnabled: Bool = false
    @Published public private(set) var finderExtensionInstalled: Bool = false
    @Published public private(set) var edgeAutomationStatus: PermissionStatus = .notDetermined

    public init() {}

    /// Refresh all permission states without blocking the main thread.
    public func refreshAll() {
        accessibilityGranted = Self.checkAccessibility(prompt: false)
        screenRecordingGranted = CGPreflightScreenCaptureAccess()

        Task {
            let finderState = await Self.queryFinderExtensionState()
            let edgeState = await Self.queryEdgeAutomationStatus()
            self.finderExtensionInstalled = finderState.installed
            self.finderExtensionEnabled = finderState.enabled
            self.edgeAutomationStatus = edgeState
        }
    }

    /// Synchronous Accessibility check.
    public nonisolated static func checkAccessibility(prompt: Bool = false) -> Bool {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        let options = [key: prompt] as CFDictionary
        return AXIsProcessTrustedWithOptions(options)
    }

    /// Trigger system prompt for Accessibility permission.
    public func requestAccessibility() {
        accessibilityGranted = Self.checkAccessibility(prompt: true)
        if !accessibilityGranted {
            openSystemSettings(.accessibility)
        }
    }

    /// Trigger system prompt for Screen Recording permission.
    public func requestScreenRecording() {
        let granted = CGRequestScreenCaptureAccess()
        screenRecordingGranted = granted
        if !granted {
            openSystemSettings(.screenRecording)
        }
    }

    /// Open a specific macOS System Settings privacy/extension pane.
    public func openSystemSettings(_ pane: SystemSettingsPane) {
        if pane == .extensions {
            if FIFinderSyncController.responds(to: #selector(FIFinderSyncController.showExtensionManagementInterface)) {
                FIFinderSyncController.showExtensionManagementInterface()
                return
            }
            if !NSWorkspace.shared.open(pane.url),
               let legacyURL = URL(string: "x-apple.systempreferences:com.apple.ExtensionsPreferences") {
                NSWorkspace.shared.open(legacyURL)
            }
            return
        }
        NSWorkspace.shared.open(pane.url)
    }

    /// Enable the bundled FinderSync extension via `pluginkit`.
    public func enableFinderExtension() async -> Bool {
        let appexPath = Bundle.main.builtInPlugInsURL?
            .appendingPathComponent("kkToolsFinder.appex").path
        let ok = await Task.detached(priority: .utility) { () -> Bool in
            if let path = appexPath, FileManager.default.fileExists(atPath: path) {
                _ = Self.runCommand("/usr/bin/pluginkit", args: ["-a", path])
            }
            let res = Self.runCommand("/usr/bin/pluginkit", args: ["-e", "use", "-i", Self.finderExtensionBundleID])
            return res.exitCode == 0
        }.value

        let state = await Self.queryFinderExtensionState()
        self.finderExtensionInstalled = state.installed
        self.finderExtensionEnabled = state.enabled
        return ok && state.enabled
    }

    /// Check FinderSync registration status via `pluginkit -m -i com.kang.kktool.findersync`.
    public nonisolated static func queryFinderExtensionState() async -> (installed: Bool, enabled: Bool) {
        await Task.detached(priority: .utility) {
            let res = runCommand("/usr/bin/pluginkit", args: ["-m", "-i", finderExtensionBundleID])
            let output = res.stdout
            let lines = output.components(separatedBy: .newlines).filter { $0.contains(finderExtensionBundleID) }
            guard let line = lines.first else {
                let controllerEnabled = FIFinderSyncController.isExtensionEnabled
                return (controllerEnabled, controllerEnabled)
            }
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            let enabled = trimmed.hasPrefix("+") || FIFinderSyncController.isExtensionEnabled
            return (true, enabled)
        }.value
    }

    /// Non-prompting check of Automation permission for Microsoft Edge.
    public nonisolated static func queryEdgeAutomationStatus() async -> PermissionStatus {
        await Task.detached(priority: .utility) {
            guard let target = NSAppleEventDescriptor(bundleIdentifier: edgeBundleID).aeDesc else {
                return .notDetermined
            }
            let status = AEDeterminePermissionToAutomateTarget(
                target,
                typeWildCard,
                typeWildCard,
                false
            )
            switch status {
            case noErr:
                return .granted
            case OSStatus(errAEEventNotPermitted):
                return .denied
            case OSStatus(errAEEventWouldRequireUserConsent):
                return .notDetermined
            default:
                // procNotFound (-600) when Edge isn't running
                return .notDetermined
            }
        }.value
    }

    /// Executes a command while draining stdout and stderr concurrently before `waitUntilExit()`
    /// so outputs exceeding the 64KB POSIX pipe buffer can never deadlock.
    private nonisolated static func runCommand(_ path: String, args: [String]) -> (exitCode: Int32, stdout: String) {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: path)
        proc.arguments = args
        let outPipe = Pipe()
        let errPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = errPipe

        do {
            try proc.run()
        } catch {
            try? outPipe.fileHandleForReading.close()
            try? outPipe.fileHandleForWriting.close()
            try? errPipe.fileHandleForReading.close()
            try? errPipe.fileHandleForWriting.close()
            return (-1, "")
        }

        try? outPipe.fileHandleForWriting.close()
        try? errPipe.fileHandleForWriting.close()

        let outHandle = outPipe.fileHandleForReading
        let errHandle = errPipe.fileHandleForReading
        var outData = Data()
        let group = DispatchGroup()

        group.enter()
        DispatchQueue.global(qos: .utility).async {
            outData = outHandle.readDataToEndOfFile()
            try? outHandle.close()
            group.leave()
        }

        group.enter()
        DispatchQueue.global(qos: .utility).async {
            _ = errHandle.readDataToEndOfFile()
            try? errHandle.close()
            group.leave()
        }

        proc.waitUntilExit()
        group.wait()

        return (proc.terminationStatus, String(data: outData, encoding: .utf8) ?? "")
    }
}
