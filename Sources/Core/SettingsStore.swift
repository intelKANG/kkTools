import Foundation
import Combine

/// Codable keyCode + Carbon modifiers binding for global hotkeys.
public struct HotkeyBinding: Codable, Equatable, Hashable, Sendable {
    public var keyCode: UInt32
    public var modifiers: UInt32

    public init(keyCode: UInt32, modifiers: UInt32) {
        self.keyCode = keyCode
        self.modifiers = modifiers
    }
}

/// Single configurable metric item displayed in the macOS menu bar.
public struct MenuBarMetricItem: Codable, Equatable, Hashable, Identifiable, Sendable {
    public var id: String
    public var enabled: Bool

    public init(id: String, enabled: Bool) {
        self.id = id
        self.enabled = enabled
    }
}

/// Canonical metric IDs supported by `MenuBarConfig`.
public enum MenuBarMetricID {
    public static let activeTime = "activeTime"
    public static let netSpeed = "netSpeed"
    public static let todayTraffic = "todayTraffic"
    public static let cpuUsage = "cpuUsage"
    public static let memoryUsage = "memoryUsage"
    public static let cpuTemp = "cpuTemp"
    public static let gpuTemp = "gpuTemp"
    public static let ssdTemp = "ssdTemp"
    public static let extDriveTemp = "extDriveTemp"
    public static let fanRPM = "fanRPM"
    public static let systemPower = "systemPower"
    public static let battery = "battery"
    public static let listeningPorts = "listeningPorts"
    public static let caffeinate = "caffeinate"
    public static let standlock = "standlock"

    public static let defaultOrder: [String] = [
        activeTime,
        netSpeed,
        todayTraffic,
        cpuUsage,
        memoryUsage,
        cpuTemp,
        gpuTemp,
        ssdTemp,
        extDriveTemp,
        fanRPM,
        systemPower,
        battery,
        listeningPorts,
        caffeinate,
        standlock
    ]

    public static let thermalMetrics: Set<String> = [
        cpuTemp,
        gpuTemp,
        ssdTemp,
        extDriveTemp,
        fanRPM,
        systemPower
    ]
}

/// Full menu bar customization model persisted inside `~/.kktool/config.json`.
public struct MenuBarConfig: Codable, Equatable, Sendable {
    public var showAppIcon: Bool
    /// `"monogram"` (crisp rounded badge), `"sfSymbol"`, `"customText"`, or `"hidden"`.
    public var iconStyle: String
    /// Custom SF Symbol name used when `iconStyle == "sfSymbol"`.
    public var customSymbolName: String
    /// Custom short text (up to 4 characters) used for `"monogram"` badge or `"customText"` prefix.
    public var customMonogramText: String
    /// Ordered list of all supported metrics with individual toggles.
    public var items: [MenuBarMetricItem]
    /// Separator between metrics: `" · "`, `" "`, or `" | "`.
    public var separator: String
    /// Compact format (`52°` / `2:15`) vs standard (`52 °C` / `2h 15m`).
    public var compactFormat: Bool
    /// Show a subtle monochrome SF symbol before each enabled metric.
    public var showIconsInMetrics: Bool

    public static let defaultSymbolName: String = "square.grid.2x2"
    public static let defaultMonogramText: String = "kk"
    public static let validIconStyles: [String] = ["monogram", "sfSymbol", "customText", "hidden"]
    public static let validSeparators: [String] = [" · ", " ", " | "]
    public static let presetSymbolNames: [String] = [
        "square.grid.2x2",
        "command",
        "sparkles",
        "wrench.and.screwdriver",
        "bolt.fill",
        "cpu",
        "gauge.with.needle",
        "terminal",
        "cube",
        "wand.and.stars",
        "circle.grid.2x2.fill",
        "menubar.rectangle"
    ]

    public static func sanitizeSymbolName(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? defaultSymbolName : trimmed
    }

    public static func sanitizeMonogramText(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let clipped = String(trimmed.prefix(4))
        return clipped.isEmpty ? defaultMonogramText : clipped
    }

    public init(
        showAppIcon: Bool = true,
        iconStyle: String = "monogram",
        items: [MenuBarMetricItem]? = nil,
        separator: String = " · ",
        compactFormat: Bool = false,
        showIconsInMetrics: Bool = false,
        customSymbolName: String = "square.grid.2x2",
        customMonogramText: String = "kk"
    ) {
        let resolvedStyle: String
        if !showAppIcon || iconStyle == "hidden" {
            resolvedStyle = "hidden"
        } else if Self.validIconStyles.contains(iconStyle) {
            resolvedStyle = iconStyle
        } else {
            resolvedStyle = "monogram"
        }
        self.showAppIcon = resolvedStyle != "hidden"
        self.iconStyle = resolvedStyle
        self.customSymbolName = Self.sanitizeSymbolName(customSymbolName)
        self.customMonogramText = Self.sanitizeMonogramText(customMonogramText)
        self.items = items ?? Self.defaultItems(enabledSet: [
            MenuBarMetricID.activeTime,
            MenuBarMetricID.netSpeed,
            MenuBarMetricID.cpuTemp,
            MenuBarMetricID.caffeinate,
            MenuBarMetricID.standlock
        ])
        self.separator = Self.validSeparators.contains(separator) ? separator : " · "
        self.compactFormat = compactFormat
        self.showIconsInMetrics = showIconsInMetrics
    }

    private enum CodingKeys: String, CodingKey {
        case showAppIcon
        case iconStyle
        case customSymbolName
        case customMonogramText
        case items
        case separator
        case compactFormat
        case showIconsInMetrics
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let decodedShow = try c.decodeIfPresent(Bool.self, forKey: .showAppIcon) ?? true
        let decodedStyle = try c.decodeIfPresent(String.self, forKey: .iconStyle) ?? "monogram"
        let decodedSymbol = try c.decodeIfPresent(String.self, forKey: .customSymbolName) ?? Self.defaultSymbolName
        let decodedMonogram = try c.decodeIfPresent(String.self, forKey: .customMonogramText) ?? Self.defaultMonogramText
        let decodedItems = try c.decodeIfPresent([MenuBarMetricItem].self, forKey: .items)
        let decodedSeparator = try c.decodeIfPresent(String.self, forKey: .separator) ?? " · "
        let decodedCompact = try c.decodeIfPresent(Bool.self, forKey: .compactFormat) ?? false
        let decodedShowIcons = try c.decodeIfPresent(Bool.self, forKey: .showIconsInMetrics) ?? false
        self.init(
            showAppIcon: decodedShow,
            iconStyle: decodedStyle,
            items: decodedItems,
            separator: decodedSeparator,
            compactFormat: decodedCompact,
            showIconsInMetrics: decodedShowIcons,
            customSymbolName: decodedSymbol,
            customMonogramText: decodedMonogram
        )
    }

    public static func defaultItems(enabledSet: Set<String>) -> [MenuBarMetricItem] {
        MenuBarMetricID.defaultOrder.map { id in
            MenuBarMetricItem(id: id, enabled: enabledSet.contains(id))
        }
    }

    public static func makeDefault(fromLegacyWidgets legacy: Set<String>? = nil) -> MenuBarConfig {
        let enabled = legacy ?? [
            MenuBarMetricID.activeTime,
            MenuBarMetricID.netSpeed,
            MenuBarMetricID.cpuTemp,
            MenuBarMetricID.caffeinate,
            MenuBarMetricID.standlock
        ]
        return MenuBarConfig(
            showAppIcon: true,
            iconStyle: "monogram",
            items: defaultItems(enabledSet: enabled),
            separator: " · ",
            compactFormat: false,
            showIconsInMetrics: false,
            customSymbolName: defaultSymbolName,
            customMonogramText: defaultMonogramText
        )
    }

    /// Ensures all supported metrics appear once in a stable order and options stay valid.
    public func normalized() -> MenuBarConfig {
        var seen = Set<String>()
        var merged: [MenuBarMetricItem] = []
        let supported = Set(MenuBarMetricID.defaultOrder)
        for item in items where supported.contains(item.id) && !seen.contains(item.id) {
            seen.insert(item.id)
            merged.append(item)
        }
        for id in MenuBarMetricID.defaultOrder where !seen.contains(id) {
            merged.append(MenuBarMetricItem(id: id, enabled: false))
        }

        let cleanStyle: String
        if !showAppIcon || iconStyle == "hidden" {
            cleanStyle = "hidden"
        } else if Self.validIconStyles.contains(iconStyle) {
            cleanStyle = iconStyle
        } else {
            cleanStyle = "monogram"
        }

        return MenuBarConfig(
            showAppIcon: cleanStyle != "hidden",
            iconStyle: cleanStyle,
            items: merged,
            separator: Self.validSeparators.contains(separator) ? separator : " · ",
            compactFormat: compactFormat,
            showIconsInMetrics: showIconsInMetrics,
            customSymbolName: Self.sanitizeSymbolName(customSymbolName),
            customMonogramText: Self.sanitizeMonogramText(customMonogramText)
        )
    }

    public var enabledMetricIDs: Set<String> {
        Set(items.filter(\.enabled).map(\.id))
    }

    public var needsThermalMetrics: Bool {
        !enabledMetricIDs.isDisjoint(with: MenuBarMetricID.thermalMetrics)
    }

    public var needsExternalDriveMetric: Bool {
        isEnabled(MenuBarMetricID.extDriveTemp)
    }

    public func isEnabled(_ id: String) -> Bool {
        items.first(where: { $0.id == id })?.enabled ?? false
    }

    public mutating func setEnabled(_ id: String, enabled: Bool) {
        if let idx = items.firstIndex(where: { $0.id == id }) {
            items[idx].enabled = enabled
        } else if MenuBarMetricID.defaultOrder.contains(id) {
            items.append(MenuBarMetricItem(id: id, enabled: enabled))
        }
    }

    public mutating func moveItem(at index: Int, by delta: Int) {
        let target = index + delta
        guard items.indices.contains(index), items.indices.contains(target), index != target else { return }
        items.swapAt(index, target)
    }
}

/// Thread-safe value snapshot of user settings for background timers & MCPServer.
public struct SettingsSnapshot: Codable, Equatable, Sendable {
    public var enabledModules: Set<String>
    public var mcpEnabled: Bool
    public var mcpPort: Int
    public var mcpAllowedModules: Set<String>
    public var mcpAllowWriteOps: Bool
    public var hotkeys: [String: HotkeyBinding]
    public var usageIdleThresholdSec: Int
    public var usageDayBoundaryHour: Int
    public var clipboardMaxItems: Int
    public var clipboardExcludedBundles: [String]
    public var menuBarWidgets: Set<String>
    public var menuBarConfig: MenuBarConfig
    public var customTemplatesDir: String
    /// Tracks all module IDs already known to this config so newly added modules in future releases
    /// are enabled once on upgrade without re-enabling modules the user deliberately disabled.
    public var knownModules: Set<String>
    /// Automatically check for updates in background (enabled by default on first launch).
    public var autoCheckUpdates: Bool
    /// Preferred update source mode: `"china"` (China Mainland mirrors first, GitHub fallback) or `"github"`.
    public var updateMirrorMode: String
    /// Unix timestamp of the last successful update check.
    public var lastUpdateCheckTimestamp: TimeInterval
    /// Optional version string skipped by the user.
    public var skippedUpdateVersion: String

    public static func clampMCPPort(_ port: Int) -> Int {
        min(max(port, 1024), 65535)
    }

    public init(
        enabledModules: Set<String>,
        mcpEnabled: Bool,
        mcpPort: Int,
        mcpAllowedModules: Set<String>,
        mcpAllowWriteOps: Bool,
        hotkeys: [String: HotkeyBinding],
        usageIdleThresholdSec: Int,
        usageDayBoundaryHour: Int,
        clipboardMaxItems: Int,
        clipboardExcludedBundles: [String],
        menuBarWidgets: Set<String>,
        menuBarConfig: MenuBarConfig? = nil,
        customTemplatesDir: String,
        knownModules: Set<String> = Set(KKModuleID.all),
        autoCheckUpdates: Bool = true,
        updateMirrorMode: String = "china",
        lastUpdateCheckTimestamp: TimeInterval = 0,
        skippedUpdateVersion: String = ""
    ) {
        self.enabledModules = enabledModules
        self.mcpEnabled = mcpEnabled
        self.mcpPort = Self.clampMCPPort(mcpPort)
        self.mcpAllowedModules = mcpAllowedModules
        self.mcpAllowWriteOps = mcpAllowWriteOps
        self.hotkeys = hotkeys
        self.usageIdleThresholdSec = usageIdleThresholdSec
        self.usageDayBoundaryHour = usageDayBoundaryHour
        self.clipboardMaxItems = clipboardMaxItems
        self.clipboardExcludedBundles = clipboardExcludedBundles
        let resolvedConfig = (menuBarConfig ?? MenuBarConfig.makeDefault(fromLegacyWidgets: menuBarWidgets)).normalized()
        self.menuBarConfig = resolvedConfig
        self.menuBarWidgets = resolvedConfig.enabledMetricIDs
        self.customTemplatesDir = customTemplatesDir
        self.knownModules = knownModules
        self.autoCheckUpdates = autoCheckUpdates
        self.updateMirrorMode = (updateMirrorMode == "github") ? "github" : "china"
        self.lastUpdateCheckTimestamp = max(0, lastUpdateCheckTimestamp)
        self.skippedUpdateVersion = skippedUpdateVersion
    }

    private enum CodingKeys: String, CodingKey {
        case enabledModules
        case mcpEnabled
        case mcpPort
        case mcpAllowedModules
        case mcpAllowWriteOps
        case hotkeys
        case usageIdleThresholdSec
        case usageDayBoundaryHour
        case clipboardMaxItems
        case clipboardExcludedBundles
        case menuBarWidgets
        case menuBarConfig
        case customTemplatesDir
        case knownModules
        case autoCheckUpdates
        case updateMirrorMode
        case lastUpdateCheckTimestamp
        case skippedUpdateVersion
    }

    /// Merges newly introduced `KKModuleID.all` entries into `enabledModules` and `mcpAllowedModules`
    /// once on upgrade without touching modules the user previously saw and deliberately disabled.
    public mutating func migrateNewlyIntroducedModules() {
        let allIDs = Set(KKModuleID.all)
        let newlyIntroduced = allIDs.subtracting(knownModules)
        if !newlyIntroduced.isEmpty {
            enabledModules.formUnion(newlyIntroduced)
            mcpAllowedModules.formUnion(newlyIntroduced)
            knownModules.formUnion(allIDs)
        }
    }

    public init(from decoder: Decoder) throws {
        let def = Self.makeDefault()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.enabledModules = try c.decodeIfPresent(Set<String>.self, forKey: .enabledModules) ?? def.enabledModules
        self.mcpEnabled = try c.decodeIfPresent(Bool.self, forKey: .mcpEnabled) ?? def.mcpEnabled
        self.mcpPort = Self.clampMCPPort(try c.decodeIfPresent(Int.self, forKey: .mcpPort) ?? def.mcpPort)
        self.mcpAllowedModules = try c.decodeIfPresent(Set<String>.self, forKey: .mcpAllowedModules) ?? def.mcpAllowedModules
        self.mcpAllowWriteOps = try c.decodeIfPresent(Bool.self, forKey: .mcpAllowWriteOps) ?? def.mcpAllowWriteOps
        self.hotkeys = try c.decodeIfPresent([String: HotkeyBinding].self, forKey: .hotkeys) ?? def.hotkeys
        self.usageIdleThresholdSec = try c.decodeIfPresent(Int.self, forKey: .usageIdleThresholdSec) ?? def.usageIdleThresholdSec
        self.usageDayBoundaryHour = try c.decodeIfPresent(Int.self, forKey: .usageDayBoundaryHour) ?? def.usageDayBoundaryHour
        self.clipboardMaxItems = try c.decodeIfPresent(Int.self, forKey: .clipboardMaxItems) ?? def.clipboardMaxItems
        self.clipboardExcludedBundles = try c.decodeIfPresent([String].self, forKey: .clipboardExcludedBundles) ?? def.clipboardExcludedBundles
        let legacyWidgets = try c.decodeIfPresent(Set<String>.self, forKey: .menuBarWidgets)
        if let decodedConfig = try c.decodeIfPresent(MenuBarConfig.self, forKey: .menuBarConfig) {
            let normalized = decodedConfig.normalized()
            self.menuBarConfig = normalized
            self.menuBarWidgets = normalized.enabledMetricIDs
        } else {
            let seeded = MenuBarConfig.makeDefault(fromLegacyWidgets: legacyWidgets).normalized()
            self.menuBarConfig = seeded
            self.menuBarWidgets = seeded.enabledMetricIDs
        }
        self.customTemplatesDir = try c.decodeIfPresent(String.self, forKey: .customTemplatesDir) ?? def.customTemplatesDir
        if let decodedKnown = try c.decodeIfPresent(Set<String>.self, forKey: .knownModules) {
            self.knownModules = decodedKnown
        } else {
            // Existing pre-1.5.0 config: seed knownModules with legacy v1 modules + any already-present IDs
            self.knownModules = KKModuleID.legacyV1All.union(self.enabledModules).union(self.mcpAllowedModules)
        }
        self.autoCheckUpdates = try c.decodeIfPresent(Bool.self, forKey: .autoCheckUpdates) ?? def.autoCheckUpdates
        let decodedMirror = try c.decodeIfPresent(String.self, forKey: .updateMirrorMode) ?? def.updateMirrorMode
        self.updateMirrorMode = (decodedMirror == "github") ? "github" : "china"
        self.lastUpdateCheckTimestamp = max(0, try c.decodeIfPresent(TimeInterval.self, forKey: .lastUpdateCheckTimestamp) ?? 0)
        self.skippedUpdateVersion = try c.decodeIfPresent(String.self, forKey: .skippedUpdateVersion) ?? ""
        self.migrateNewlyIntroducedModules()
    }

    public static func makeDefault() -> SettingsSnapshot {
        let templatesDir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".kktool/templates").path
        let defaultConfig = MenuBarConfig.makeDefault()
        return SettingsSnapshot(
            enabledModules: Set(KKModuleID.all),
            mcpEnabled: true,
            mcpPort: 18220,
            mcpAllowedModules: Set(KKModuleID.all),
            mcpAllowWriteOps: false,
            hotkeys: [:],
            usageIdleThresholdSec: 180,
            usageDayBoundaryHour: 4,
            clipboardMaxItems: 500,
            clipboardExcludedBundles: [
                "com.apple.Passwords",
                "com.apple.keychainaccess",
                "com.bitwarden.desktop",
                "com.1password.1password",
                "com.agilebits.onepassword7",
                "org.keepassxc.keepassxc"
            ],
            menuBarWidgets: defaultConfig.enabledMetricIDs,
            menuBarConfig: defaultConfig,
            customTemplatesDir: templatesDir,
            autoCheckUpdates: true,
            updateMirrorMode: "china",
            lastUpdateCheckTimestamp: 0,
            skippedUpdateVersion: ""
        )
    }
}

/// FinderSync mirror payload saved to `~/.kktool/finder_config.json` & UserDefaults.
public struct FinderSyncConfigMirror: Codable, Sendable {
    public var enabled: Bool
    public var templatesDir: String
    public var templateNames: [String]
    public var updatedAt: TimeInterval

    public init(enabled: Bool, templatesDir: String, templateNames: [String], updatedAt: TimeInterval = Date().timeIntervalSince1970) {
        self.enabled = enabled
        self.templatesDir = templatesDir
        self.templateNames = templateNames
        self.updatedAt = updatedAt
    }
}

/// Persistent application settings stored in `~/.kktool/config.json`.
@MainActor
public final class SettingsStore: ObservableObject {
    public static let shared = SettingsStore()

    public static var kkToolDir: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".kktool", isDirectory: true)
    }

    public static var defaultConfigURL: URL {
        kkToolDir.appendingPathComponent("config.json")
    }

    public static var finderMirrorURL: URL {
        kkToolDir.appendingPathComponent("finder_config.json")
    }

    public static let sharedDefaultsSuite = "com.kang.kktool.shared"

    private static let builtInTemplateOrder: [String] = [
        "Document.docx",
        "Spreadsheet.xlsx",
        "Presentation.pptx",
        "Text.txt",
        "Note.md"
    ]

    @Published public var enabledModules: Set<String> {
        didSet {
            guard oldValue != enabledModules else { return }
            persistIfReady(syncFinder: true)
        }
    }
    @Published public var mcpEnabled: Bool { didSet { persistIfReady() } }
    @Published public var mcpPort: Int {
        didSet {
            let clamped = SettingsSnapshot.clampMCPPort(mcpPort)
            if mcpPort != clamped {
                mcpPort = clamped
                return
            }
            persistIfReady()
        }
    }
    @Published public var mcpAllowedModules: Set<String> { didSet { persistIfReady() } }
    @Published public var mcpAllowWriteOps: Bool { didSet { persistIfReady() } }
    @Published public var hotkeys: [String: HotkeyBinding] { didSet { persistIfReady() } }
    @Published public var usageIdleThresholdSec: Int { didSet { persistIfReady() } }
    @Published public var usageDayBoundaryHour: Int { didSet { persistIfReady() } }
    @Published public var clipboardMaxItems: Int { didSet { persistIfReady() } }
    @Published public var clipboardExcludedBundles: [String] { didSet { persistIfReady() } }
    @Published public var menuBarWidgets: Set<String> {
        didSet {
            guard isLoaded, !isSyncingMenuBar else { return }
            isSyncingMenuBar = true
            var updated = menuBarConfig
            for idx in updated.items.indices {
                updated.items[idx].enabled = menuBarWidgets.contains(updated.items[idx].id)
            }
            menuBarConfig = updated.normalized()
            isSyncingMenuBar = false
            persistIfReady()
        }
    }
    @Published public var menuBarConfig: MenuBarConfig {
        didSet {
            guard isLoaded, !isSyncingMenuBar else { return }
            isSyncingMenuBar = true
            let normalized = menuBarConfig.normalized()
            if normalized != menuBarConfig {
                menuBarConfig = normalized
            }
            let syncedWidgets = normalized.enabledMetricIDs
            if menuBarWidgets != syncedWidgets {
                menuBarWidgets = syncedWidgets
            }
            isSyncingMenuBar = false
            persistIfReady()
        }
    }
    @Published public var customTemplatesDir: String {
        didSet {
            guard oldValue != customTemplatesDir else { return }
            persistIfReady(syncFinder: true)
        }
    }
    @Published public var autoCheckUpdates: Bool { didSet { persistIfReady() } }
    @Published public var updateMirrorMode: String { didSet { persistIfReady() } }
    @Published public var lastUpdateCheckTimestamp: TimeInterval { didSet { persistIfReady() } }
    @Published public var skippedUpdateVersion: String { didSet { persistIfReady() } }

    /// Optional lifecycle hook notified when `resetToDefaults()` completes so `ModuleRegistry`
    /// can synchronize active modules, hotkeys, and MCPServer.
    public var onResetToDefaults: (() -> Void)?

    private let configURL: URL
    private let finderMirrorURL: URL
    private var isLoaded = false
    private var needsOriginalBackup = false
    @Published public private(set) var saveFailed = false
    private var isSyncingMenuBar = false
    private let snapshotLock = NSLock()
    private nonisolated(unsafe) var _snapshot: SettingsSnapshot

    public init(configURL: URL? = nil, finderMirrorURL: URL? = nil) {
        let resolvedConfig = configURL ?? Self.defaultConfigURL
        let resolvedFinder = finderMirrorURL ?? Self.finderMirrorURL
        self.configURL = resolvedConfig
        self.finderMirrorURL = resolvedFinder

        let loaded: SettingsSnapshot
        if let parsed = Self.loadSnapshot(from: resolvedConfig) {
            loaded = parsed
        } else {
            needsOriginalBackup = FileManager.default.fileExists(atPath: resolvedConfig.path)
            loaded = SettingsSnapshot.makeDefault()
        }
        self._snapshot = loaded

        self.enabledModules = loaded.enabledModules
        self.mcpEnabled = loaded.mcpEnabled
        self.mcpPort = loaded.mcpPort
        self.mcpAllowedModules = loaded.mcpAllowedModules
        self.mcpAllowWriteOps = loaded.mcpAllowWriteOps
        self.hotkeys = loaded.hotkeys
        self.usageIdleThresholdSec = loaded.usageIdleThresholdSec
        self.usageDayBoundaryHour = loaded.usageDayBoundaryHour
        self.clipboardMaxItems = loaded.clipboardMaxItems
        self.clipboardExcludedBundles = loaded.clipboardExcludedBundles
        self.menuBarConfig = loaded.menuBarConfig.normalized()
        self.menuBarWidgets = loaded.menuBarConfig.enabledMetricIDs
        self.customTemplatesDir = loaded.customTemplatesDir
        self.autoCheckUpdates = loaded.autoCheckUpdates
        self.updateMirrorMode = loaded.updateMirrorMode
        self.lastUpdateCheckTimestamp = loaded.lastUpdateCheckTimestamp
        self.skippedUpdateVersion = loaded.skippedUpdateVersion

        self.isLoaded = true
        // Ensure directory and initial files exist
        persist()
    }

    /// Thread-safe snapshot usable from any queue or actor.
    public nonisolated func snapshot() -> SettingsSnapshot {
        snapshotLock.lock()
        defer { snapshotLock.unlock() }
        return _snapshot
    }

    public func makeSnapshot() -> SettingsSnapshot {
        let normalizedMenuBar = menuBarConfig.normalized()
        return SettingsSnapshot(
            enabledModules: enabledModules,
            mcpEnabled: mcpEnabled,
            mcpPort: SettingsSnapshot.clampMCPPort(mcpPort),
            mcpAllowedModules: mcpAllowedModules,
            mcpAllowWriteOps: mcpAllowWriteOps,
            hotkeys: hotkeys,
            usageIdleThresholdSec: max(15, usageIdleThresholdSec),
            usageDayBoundaryHour: min(max(0, usageDayBoundaryHour), 23),
            clipboardMaxItems: max(20, clipboardMaxItems),
            clipboardExcludedBundles: clipboardExcludedBundles,
            menuBarWidgets: normalizedMenuBar.enabledMetricIDs,
            menuBarConfig: normalizedMenuBar,
            customTemplatesDir: customTemplatesDir,
            autoCheckUpdates: autoCheckUpdates,
            updateMirrorMode: updateMirrorMode,
            lastUpdateCheckTimestamp: lastUpdateCheckTimestamp,
            skippedUpdateVersion: skippedUpdateVersion
        )
    }

    private func persistIfReady(syncFinder: Bool = false) {
        guard isLoaded else { return }
        persist(syncFinder: syncFinder)
    }

    public func persist(syncFinder: Bool = true) {
        let snap = makeSnapshot()
        snapshotLock.lock()
        _snapshot = snap
        snapshotLock.unlock()

        let parent = configURL.deletingLastPathComponent()
        do {
            let fm = FileManager.default
            try fm.createDirectory(at: parent, withIntermediateDirectories: true)
            if needsOriginalBackup {
                guard (try configURL.resourceValues(forKeys: [.isRegularFileKey])).isRegularFile == true else {
                    throw KKError("配置路径不是普通文件")
                }
                let backup = parent.appendingPathComponent("\(configURL.lastPathComponent).corrupt.\(UUID().uuidString).bak")
                try fm.copyItem(at: configURL, to: backup)
                needsOriginalBackup = false
            }
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(snap).write(to: configURL, options: .atomic)
            if saveFailed { saveFailed = false }
        } catch {
            if !saveFailed {
                saveFailed = true
                NotificationCenter.default.post(name: .kkShowHUD, object: nil, userInfo: [
                    "title": "设置尚未写入磁盘", "subtitle": "请检查磁盘空间和写入权限后重试", "style": "error"
                ])
            }
            return
        }
        if syncFinder {
            syncFinderMirror(using: snap)
        }
    }

    /// Updates `~/.kktool/finder_config.json` with authoritative `enabled` + full `templateNames`
    /// so the sandboxed `FinderSync` extension stays 100% synchronized with host templates and module state.
    public func syncFinderMirror(using snap: SettingsSnapshot? = nil, templateNames explicitTemplateNames: [String]? = nil) {
        let current = snap ?? makeSnapshot()
        let expandedDir = NSString(string: current.customTemplatesDir).expandingTildeInPath
        let dirURL = URL(fileURLWithPath: expandedDir, isDirectory: true)
        let fm = FileManager.default

        let rawNames: [String]
        if let explicitTemplateNames {
            rawNames = explicitTemplateNames.filter { !$0.hasPrefix(".") }
        } else if let entries = try? fm.contentsOfDirectory(atPath: dirURL.path) {
            rawNames = entries.filter { name in
                guard !name.hasPrefix(".") else { return false }
                var isDir: ObjCBool = false
                let path = dirURL.appendingPathComponent(name).path
                return fm.fileExists(atPath: path, isDirectory: &isDir) && !isDir.boolValue
            }
        } else {
            rawNames = []
        }

        let builtInIndex = Dictionary(uniqueKeysWithValues: Self.builtInTemplateOrder.enumerated().map { ($1, $0) })
        let orderedNames = rawNames.sorted { lhs, rhs in
            let lIdx = builtInIndex[lhs]
            let rIdx = builtInIndex[rhs]
            switch (lIdx, rIdx) {
            case let (l?, r?):
                return l < r
            case (_?, nil):
                return true
            case (nil, _?):
                return false
            case (nil, nil):
                return lhs.localizedCaseInsensitiveCompare(rhs) == .orderedAscending
            }
        }

        let mirror = FinderSyncConfigMirror(
            enabled: current.enabledModules.contains(KKModuleID.finder),
            templatesDir: expandedDir,
            templateNames: orderedNames
        )

        let mirrorParent = finderMirrorURL.deletingLastPathComponent()
        try? fm.createDirectory(at: mirrorParent, withIntermediateDirectories: true)

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(mirror) {
            try? data.write(to: finderMirrorURL, options: .atomic)
        }
    }

    /// Convenience helper for `FinderActionsModule` whenever templates are added, created, or deleted.
    public func syncFinderTemplates(_ templateNames: [String]? = nil) {
        syncFinderMirror(using: nil, templateNames: templateNames)
    }

    public func resetToDefaults() {
        let def = SettingsSnapshot.makeDefault()
        isLoaded = false
        enabledModules = def.enabledModules
        mcpEnabled = def.mcpEnabled
        mcpPort = def.mcpPort
        mcpAllowedModules = def.mcpAllowedModules
        mcpAllowWriteOps = def.mcpAllowWriteOps
        hotkeys = def.hotkeys
        usageIdleThresholdSec = def.usageIdleThresholdSec
        usageDayBoundaryHour = def.usageDayBoundaryHour
        clipboardMaxItems = def.clipboardMaxItems
        clipboardExcludedBundles = def.clipboardExcludedBundles
        menuBarConfig = def.menuBarConfig
        menuBarWidgets = def.menuBarWidgets
        customTemplatesDir = def.customTemplatesDir
        autoCheckUpdates = def.autoCheckUpdates
        updateMirrorMode = def.updateMirrorMode
        lastUpdateCheckTimestamp = def.lastUpdateCheckTimestamp
        skippedUpdateVersion = def.skippedUpdateVersion
        isLoaded = true
        persist()
        onResetToDefaults?()
    }

    private static func loadSnapshot(from url: URL) -> SettingsSnapshot? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        let decoder = JSONDecoder()
        if let decoded = try? decoder.decode(SettingsSnapshot.self, from: data) {
            return decoded
        }
        // Partial/legacy fallback merge preserving hotkeys and menuBarConfig
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        var snap = SettingsSnapshot.makeDefault()
        if let arr = obj["enabledModules"] as? [String] { snap.enabledModules = Set(arr) }
        if let v = obj["mcpEnabled"] as? Bool { snap.mcpEnabled = v }
        if let v = obj["mcpPort"] as? Int { snap.mcpPort = SettingsSnapshot.clampMCPPort(v) }
        if let arr = obj["mcpAllowedModules"] as? [String] { snap.mcpAllowedModules = Set(arr) }
        if let v = obj["mcpAllowWriteOps"] as? Bool { snap.mcpAllowWriteOps = v }
        if let hkDict = obj["hotkeys"] as? [String: Any] {
            var recovered: [String: HotkeyBinding] = [:]
            for (actionId, rawVal) in hkDict {
                if let entry = rawVal as? [String: Any],
                   let kc = (entry["keyCode"] as? NSNumber)?.uint32Value,
                   let mods = (entry["modifiers"] as? NSNumber)?.uint32Value {
                    recovered[actionId] = HotkeyBinding(keyCode: kc, modifiers: mods)
                }
            }
            snap.hotkeys = recovered
        }
        if let v = obj["usageIdleThresholdSec"] as? Int { snap.usageIdleThresholdSec = v }
        if let v = obj["usageDayBoundaryHour"] as? Int { snap.usageDayBoundaryHour = v }
        if let v = obj["clipboardMaxItems"] as? Int { snap.clipboardMaxItems = v }
        if let arr = obj["clipboardExcludedBundles"] as? [String] { snap.clipboardExcludedBundles = arr }
        if let configObj = obj["menuBarConfig"] as? [String: Any] {
            if JSONSerialization.isValidJSONObject(configObj),
               let configData = try? JSONSerialization.data(withJSONObject: configObj),
               let decodedConfig = try? decoder.decode(MenuBarConfig.self, from: configData) {
                snap.menuBarConfig = decodedConfig.normalized()
                snap.menuBarWidgets = snap.menuBarConfig.enabledMetricIDs
            } else {
                var partial = MenuBarConfig.makeDefault()
                if let showIcon = configObj["showAppIcon"] as? Bool { partial.showAppIcon = showIcon }
                if let style = configObj["iconStyle"] as? String { partial.iconStyle = style }
                if let sym = configObj["customSymbolName"] as? String { partial.customSymbolName = sym }
                if let mono = configObj["customMonogramText"] as? String { partial.customMonogramText = mono }
                if let sep = configObj["separator"] as? String { partial.separator = sep }
                if let compact = configObj["compactFormat"] as? Bool { partial.compactFormat = compact }
                if let showIcons = configObj["showIconsInMetrics"] as? Bool { partial.showIconsInMetrics = showIcons }
                if let rawItems = configObj["items"] as? [[String: Any]] {
                    let parsedItems = rawItems.compactMap { dict -> MenuBarMetricItem? in
                        guard let id = dict["id"] as? String, let en = dict["enabled"] as? Bool else { return nil }
                        return MenuBarMetricItem(id: id, enabled: en)
                    }
                    if !parsedItems.isEmpty { partial.items = parsedItems }
                }
                snap.menuBarConfig = partial.normalized()
                snap.menuBarWidgets = snap.menuBarConfig.enabledMetricIDs
            }
        } else if let arr = obj["menuBarWidgets"] as? [String] {
            let legacy = Set(arr)
            snap.menuBarConfig = MenuBarConfig.makeDefault(fromLegacyWidgets: legacy).normalized()
            snap.menuBarWidgets = snap.menuBarConfig.enabledMetricIDs
        }
        if let v = obj["customTemplatesDir"] as? String { snap.customTemplatesDir = v }
        if let v = obj["autoCheckUpdates"] as? Bool { snap.autoCheckUpdates = v }
        if let v = obj["updateMirrorMode"] as? String { snap.updateMirrorMode = (v == "github") ? "github" : "china" }
        if let v = obj["lastUpdateCheckTimestamp"] as? TimeInterval { snap.lastUpdateCheckTimestamp = max(0, v) }
        if let v = obj["skippedUpdateVersion"] as? String { snap.skippedUpdateVersion = v }
        if let knownArr = obj["knownModules"] as? [String] {
            snap.knownModules = Set(knownArr)
        } else {
            snap.knownModules = KKModuleID.legacyV1All.union(snap.enabledModules).union(snap.mcpAllowedModules)
        }
        snap.migrateNewlyIntroducedModules()
        return snap
    }
}
