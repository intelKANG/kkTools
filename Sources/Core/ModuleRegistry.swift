import Foundation
import Combine

/// Central lifecycle orchestrator wiring `KKModule` instances to `SettingsStore`, `HotkeyManager`, and `MCPServer`.
@MainActor
public final class ModuleRegistry: ObservableObject {
    public static let shared = ModuleRegistry()

    @Published public private(set) var modules: [any KKModule] = []
    @Published public private(set) var runningModuleIDs: Set<String> = []

    public let settings: SettingsStore
    public let hotkeyManager: HotkeyManager
    public let mcpServer: MCPServer

    private var modulesByID: [String: any KKModule] = [:]

    public convenience init() {
        self.init(settings: .shared, hotkeyManager: .shared, mcpServer: .shared)
    }

    public init(
        settings: SettingsStore,
        hotkeyManager: HotkeyManager,
        mcpServer: MCPServer
    ) {
        self.settings = settings
        self.hotkeyManager = hotkeyManager
        self.mcpServer = mcpServer
        self.mcpServer.configure(settings: settings)
        self.settings.onResetToDefaults = { [weak self] in
            self?.startAllEnabled()
        }
    }

    /// Register a module before startup.
    public func register(_ module: any KKModule) {
        guard modulesByID[module.id] == nil else { return }
        modules.append(module)
        modulesByID[module.id] = module
    }

    /// Look up a module by concrete type.
    public func module<T: KKModule>(ofType type: T.Type) -> T? {
        for mod in modules {
            if let typed = mod as? T {
                return typed
            }
        }
        return nil
    }

    /// Look up a module by canonical ID.
    public func module(id: String) -> (any KKModule)? {
        modulesByID[id]
    }

    /// Start all modules currently enabled in `SettingsStore`, register their hotkeys, and start MCP if enabled.
    public func startAllEnabled() {
        if !ThermalFanModule.deviceSupportsFanControl {
            settings.enabledModules.remove(KKModuleID.thermal)
            if let thermalMod = modulesByID[KKModuleID.thermal], thermalMod.isRunning {
                stopModuleInternal(thermalMod)
            } else {
                runningModuleIDs.remove(KKModuleID.thermal)
            }
        }
        for mod in modules {
            if mod.id == KKModuleID.thermal && !ThermalFanModule.deviceSupportsFanControl {
                if mod.isRunning {
                    stopModuleInternal(mod)
                }
                continue
            }
            if settings.enabledModules.contains(mod.id) {
                startModuleInternal(mod)
            } else if mod.isRunning {
                stopModuleInternal(mod)
            }
        }
        mcpServer.syncTools(from: modules)
        syncMCPServer()
    }

    /// Gracefully stop all modules, unregister all global hotkeys, and shut down MCPServer.
    public func stopAll() {
        for mod in modules {
            if mod.isRunning {
                mod.stop()
            }
        }
        runningModuleIDs.removeAll()
        hotkeyManager.unregisterAll()
        mcpServer.stop()
    }

    /// True lifecycle toggle: enabling starts timers & hotkeys; disabling stops all timers/listeners & unregisters hotkeys.
    public func setModuleEnabled(_ id: String, enabled: Bool) {
        if id == KKModuleID.thermal && enabled && !ThermalFanModule.deviceSupportsFanControl {
            settings.enabledModules.remove(KKModuleID.thermal)
            if let mod = modulesByID[id] {
                stopModuleInternal(mod)
            } else {
                runningModuleIDs.remove(id)
            }
            mcpServer.syncTools(from: modules)
            NotificationCenter.default.post(
                name: Notification.Name("com.kang.kktool.ui.showHUD"),
                object: nil,
                userInfo: ["title": "当前设备无内置风扇，不开启温控功能", "style": "info"]
            )
            return
        }

        if enabled {
            settings.enabledModules.insert(id)
        } else {
            settings.enabledModules.remove(id)
        }

        guard let mod = modulesByID[id] else { return }
        if enabled {
            startModuleInternal(mod)
        } else {
            stopModuleInternal(mod)
        }
        mcpServer.syncTools(from: modules)
    }

    public func isModuleEnabled(_ id: String) -> Bool {
        if id == KKModuleID.thermal && !ThermalFanModule.deviceSupportsFanControl {
            return false
        }
        return settings.enabledModules.contains(id)
    }

    /// Start, stop, or restart `MCPServer` to match `SettingsStore.mcpEnabled` and `SettingsStore.mcpPort`.
    public func syncMCPServer() {
        mcpServer.syncTools(from: modules)
        if settings.mcpEnabled {
            if !mcpServer.isRunning || mcpServer.port != settings.mcpPort {
                mcpServer.start(port: settings.mcpPort)
            }
        } else {
            mcpServer.stop()
        }
    }

    /// Dispatch incoming `kktools://<moduleId>?...` (or legacy `kktool://`) custom URL scheme events.
    @discardableResult
    public func handleURL(_ url: URL) -> Bool {
        let scheme = url.scheme?.lowercased() ?? ""
        guard scheme == "kktool" || scheme == "kktools" else { return false }
        let host = url.host?.lowercased() ?? ""

        if let target = modulesByID[host] {
            if target.id == KKModuleID.thermal && !ThermalFanModule.deviceSupportsFanControl {
                return false
            }
            guard settings.enabledModules.contains(target.id) else {
                return false
            }
            if !target.isRunning {
                startModuleInternal(target)
            }
            if target.handleURL(url) {
                return true
            }
        }

        for mod in modules where mod.isRunning {
            if mod.handleURL(url) {
                return true
            }
        }
        return false
    }

    private func startModuleInternal(_ mod: any KKModule) {
        if !mod.isRunning {
            mod.start()
        }
        hotkeyManager.register(actions: mod.hotkeyActions, forModule: mod.id, settings: settings)
        runningModuleIDs.insert(mod.id)
    }

    private func stopModuleInternal(_ mod: any KKModule) {
        hotkeyManager.unregister(moduleId: mod.id)
        if mod.isRunning {
            mod.stop()
        }
        runningModuleIDs.remove(mod.id)
    }
}
