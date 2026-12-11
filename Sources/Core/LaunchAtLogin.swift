import Foundation
import ServiceManagement

/// Manages macOS Launch at Login via `SMAppService.mainApp`.
@MainActor
public final class LaunchAtLogin: ObservableObject {
    public static let shared = LaunchAtLogin()

    @Published public private(set) var isEnabled: Bool = false
    @Published public private(set) var statusDescription: String = "未启用"
    @Published public private(set) var lastError: String?

    public init() {
        refresh()
    }

    public func refresh() {
        let status = SMAppService.mainApp.status
        switch status {
        case .enabled:
            isEnabled = true
            statusDescription = "已开启"
        case .requiresApproval:
            isEnabled = false
            statusDescription = "需在系统设置中批准"
        case .notRegistered:
            isEnabled = false
            statusDescription = "未启用"
        case .notFound:
            isEnabled = false
            statusDescription = "未安装到应用程序目录"
        @unknown default:
            isEnabled = false
            statusDescription = "未知状态"
        }
    }

    public func setEnabled(_ enabled: Bool) {
        lastError = nil
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            refresh()
        } catch {
            lastError = error.localizedDescription
            refresh()
        }
    }
}
