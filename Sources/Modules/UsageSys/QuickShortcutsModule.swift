import AppKit
import Carbon
import Combine
import Foundation
import SwiftUI

// MARK: - Unified Action Models (Thor Direct Shortcuts + LeaderKey Tree)

public enum ShortcutActionKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case application
    case folder
    case url
    case command
    case shortcut

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .application: return "应用"
        case .folder: return "文件 / 文件夹"
        case .url: return "网址 / URL"
        case .command: return "Shell 命令"
        case .shortcut: return "系统快捷指令"
        }
    }

    public var symbolName: String {
        switch self {
        case .application: return "app.dashed"
        case .folder: return "folder"
        case .url: return "globe"
        case .command: return "terminal"
        case .shortcut: return "sparkles.rectangle.stack"
        }
    }

    public var valuePlaceholder: String {
        switch self {
        case .application: return "/Applications/Microsoft Edge.app"
        case .folder: return "~/Downloads"
        case .url: return "https://github.com 或 kktools://wallpaper/next"
        case .command: return "open -a Terminal ~"
        case .shortcut: return "快捷指令名称（在「快捷指令」App 中查看）"
        }
    }
}

/// Mode 1 (Thor): A standalone global hotkey bound directly to any action.
public struct DirectShortcutItem: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var name: String
    public var enabled: Bool
    public var binding: HotkeyBinding?
    public var actionKind: ShortcutActionKind
    public var value: String
    /// Thor signature behavior: when the target app is already frontmost, pressing the hotkey hides it.
    public var toggleHideIfFrontmost: Bool
    /// When `actionKind == .command`, optionally show stdout summary in HUD toast.
    public var showOutputHUD: Bool

    public init(
        id: UUID = UUID(),
        name: String,
        enabled: Bool = true,
        binding: HotkeyBinding? = nil,
        actionKind: ShortcutActionKind = .application,
        value: String = "",
        toggleHideIfFrontmost: Bool = true,
        showOutputHUD: Bool = false
    ) {
        self.id = id
        self.name = name
        self.enabled = enabled
        self.binding = binding
        self.actionKind = actionKind
        self.value = value
        self.toggleHideIfFrontmost = toggleHideIfFrontmost
        self.showOutputHUD = showOutputHUD
    }

    public var actionID: String {
        "quick_shortcuts.direct.\(id.uuidString)"
    }

    public var resolvedTitle: String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return trimmed }
        return ShortcutActionDescriptor.bestGuessName(kind: actionKind, value: value)
    }
}

/// Mode 2 (LeaderKey): A node in the recursive Leader Key tree (either a Group or a leaf Action).
public struct LeaderNode: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    /// Single printable key trigger inside its parent group (e.g. `"o"`, `"e"`, `"1"`). Empty for root.
    public var key: String
    public var label: String
    public var isGroup: Bool
    public var actionKind: ShortcutActionKind
    public var value: String
    public var toggleHideIfFrontmost: Bool
    public var showOutputHUD: Bool
    public var children: [LeaderNode]

    public init(
        id: UUID = UUID(),
        key: String,
        label: String,
        isGroup: Bool = false,
        actionKind: ShortcutActionKind = .application,
        value: String = "",
        toggleHideIfFrontmost: Bool = true,
        showOutputHUD: Bool = false,
        children: [LeaderNode] = []
    ) {
        self.id = id
        self.key = key
        self.label = label
        self.isGroup = isGroup
        self.actionKind = actionKind
        self.value = value
        self.toggleHideIfFrontmost = toggleHideIfFrontmost
        self.showOutputHUD = showOutputHUD
        self.children = children
    }

    public var resolvedTitle: String {
        let trimmed = label.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return trimmed }
        if isGroup { return "分组" }
        return ShortcutActionDescriptor.bestGuessName(kind: actionKind, value: value)
    }

    public var normalizedKey: String {
        Self.normalizeTriggerKey(key)
    }

    public static func normalizeTriggerKey(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let first = trimmed.first else { return "" }
        return String(first).lowercased()
    }
}

public struct LeaderValidationIssue: Equatable, Sendable {
    public let nodeID: UUID
    public let message: String

    public init(nodeID: UUID, message: String) {
        self.nodeID = nodeID
        self.message = message
    }
}

public struct QuickShortcutsStorePayload: Codable, Equatable, Sendable {
    public var directShortcuts: [DirectShortcutItem]
    public var leaderRoot: LeaderNode

    public init(directShortcuts: [DirectShortcutItem], leaderRoot: LeaderNode) {
        self.directShortcuts = directShortcuts
        self.leaderRoot = leaderRoot
    }
}

public enum ShortcutActionDescriptor {
    public static func bestGuessName(kind: ShortcutActionKind, value: String) -> String {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return kind.displayName }
        switch kind {
        case .application:
            return (trimmed as NSString).lastPathComponent.replacingOccurrences(of: ".app", with: "")
        case .folder:
            let expanded = (trimmed as NSString).expandingTildeInPath
            let last = (expanded as NSString).lastPathComponent
            return last.isEmpty ? trimmed : last
        case .url:
            if let host = URL(string: trimmed)?.host, !host.isEmpty {
                return host
            }
            return trimmed
        case .command:
            return trimmed.split(whereSeparator: { $0.isWhitespace }).first.map(String.init) ?? trimmed
        case .shortcut:
            return trimmed
        }
    }
}

// MARK: - LeaderKey Upstream JSON Interop (`mikker/LeaderKey` schema)

private struct UpstreamLeaderNode: Codable {
    var key: String?
    var type: String
    var label: String?
    var value: String?
    var actions: [UpstreamLeaderNode]?
}

// MARK: - Hardware KeyCode -> ASCII Character Mapper (IME-Safe for Chinese Pinyin)

public enum LeaderKeyMapper {
    private static let keyCodeMap: [UInt16: String] = [
        0: "a", 1: "s", 2: "d", 3: "f", 4: "h", 5: "g", 6: "z", 7: "x",
        8: "c", 9: "v", 11: "b", 12: "q", 13: "w", 14: "e", 15: "r",
        16: "y", 17: "t", 18: "1", 19: "2", 20: "3", 21: "4", 22: "6",
        23: "5", 24: "=", 25: "9", 26: "7", 27: "-", 28: "8", 29: "0",
        30: "]", 31: "o", 32: "u", 33: "[", 34: "i", 35: "p", 37: "l",
        38: "j", 39: "'", 40: "k", 41: ";", 42: "\\", 43: ",", 44: "/",
        45: "n", 46: "m", 47: ".", 50: "`"
    ]

    /// Maps an `NSEvent` to a lowercase single-character trigger key regardless of active Chinese IME.
    public static func triggerKey(for event: NSEvent) -> String? {
        if let mapped = keyCodeMap[event.keyCode] {
            return mapped
        }
        if let raw = event.charactersIgnoringModifiers?.trimmingCharacters(in: .whitespacesAndNewlines),
           let first = raw.first,
           first.isASCII {
            return String(first).lowercased()
        }
        return nil
    }

    /// Pure keyCode lookup for unit tests.
    public static func triggerKey(forKeyCode keyCode: UInt16) -> String? {
        keyCodeMap[keyCode]
    }
}

// MARK: - QuickShortcutsModule (Thor + LeaderKey Dual-Mode Engine)

@MainActor
public final class QuickShortcutsModule: NSObject, ObservableObject, @preconcurrency KKModule {
    public let id: String = KKModuleID.quickShortcuts
    public let name: String = "快捷触发"
    public let icon: String = "command.square"

    public static let leaderHotkeyActionID = "quick_shortcuts.leader"

    @Published public private(set) var isRunning: Bool = false
    @Published public var directShortcuts: [DirectShortcutItem] = []
    @Published public var leaderRoot: LeaderNode = QuickShortcutsModule.makeDefaultLeaderRoot()
    @Published public private(set) var validationIssues: [LeaderValidationIssue] = []
    @Published public private(set) var isLeaderOverlayVisible: Bool = false
    @Published public private(set) var lastTriggeredSummary: String?

    private final class ActiveProcessRegistry: @unchecked Sendable {
        private let lock = NSLock()
        private var active: [ObjectIdentifier: Process] = [:]

        func register(_ proc: Process) {
            lock.lock()
            active[ObjectIdentifier(proc)] = proc
            lock.unlock()
        }

        func unregister(_ proc: Process) {
            lock.lock()
            active.removeValue(forKey: ObjectIdentifier(proc))
            lock.unlock()
        }

        func terminateAll() {
            lock.lock()
            let procs = Array(active.values)
            active.removeAll()
            lock.unlock()
            for proc in procs where proc.isRunning {
                proc.terminate()
                let pid = proc.processIdentifier
                DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.3) {
                    if proc.isRunning && pid > 0 {
                        _ = Darwin.kill(pid, SIGKILL)
                    }
                }
            }
        }
    }

    private let configFileURL: URL
    private var overlayController: LeaderKeyOverlayController?
    private var isBootstrapping: Bool = true
    private let activeProcessRegistry = ActiveProcessRegistry()

    /// Testing seam: when non-nil, intercepts action execution instead of launching apps/commands.
    public var executionInterceptorForTesting: ((_ kind: ShortcutActionKind, _ value: String, _ toggleHide: Bool) -> Void)?
    /// Testing seam: when true, suppresses real `HotkeyManager` / `NSPanel` UI side effects.
    public var bypassSystemIntegrationsForTesting: Bool = false

    public convenience override init() {
        let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".kktool", isDirectory: true)
        self.init(storageDirectory: dir)
    }

    public init(storageDirectory: URL?) {
        let dir = storageDirectory ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".kktool", isDirectory: true)
        self.configFileURL = dir.appendingPathComponent("quick_shortcuts.json")
        super.init()
        loadFromDisk()
        isBootstrapping = false
    }

    // MARK: - KKModule Lifecycle

    public func start() {
        guard !isRunning else { return }
        isRunning = true
        if !bypassSystemIntegrationsForTesting {
            syncHotkeysWithManager()
        }
    }

    public func stop() {
        hideLeaderOverlay()
        activeProcessRegistry.terminateAll()
        isRunning = false
    }

    // MARK: - Hotkeys (LeaderKey Trigger + All Enabled Thor Direct Shortcuts)

    public var hotkeyActions: [KKHotkeyAction] {
        var list: [KKHotkeyAction] = [
            KKHotkeyAction(
                id: Self.leaderHotkeyActionID,
                title: "呼出先导键面板 (Leader Key)",
                defaultKeyCode: KKKeyCode.space,
                defaultModifiers: KKModifiers.control | KKModifiers.option,
                handler: { [weak self] in
                    Task { @MainActor in
                        self?.toggleLeaderOverlay()
                    }
                }
            )
        ]

        for item in directShortcuts where item.enabled {
            let captured = item
            list.append(
                KKHotkeyAction(
                    id: captured.actionID,
                    title: "快捷触发：\(captured.resolvedTitle)",
                    defaultKeyCode: captured.binding?.keyCode,
                    defaultModifiers: captured.binding?.modifiers,
                    handler: { [weak self] in
                        Task { @MainActor in
                            self?.execute(directItem: captured)
                        }
                    }
                )
            )
        }
        return list
    }

    public func syncHotkeysWithManager() {
        guard isRunning, !bypassSystemIntegrationsForTesting else { return }
        HotkeyManager.shared.register(actions: hotkeyActions, forModule: id, settings: SettingsStore.shared)
    }

    // MARK: - MCP Tools & URL Routing

    public var mcpTools: [KKMCPTool] {
        [
            KKMCPTool(
                name: "shortcuts_list",
                description: "List all user-defined direct shortcuts (Thor mode) and LeaderKey sequences configured in kkTools.",
                inputSchema: [
                    "type": "object",
                    "properties": [:] as [String: Any]
                ],
                isWriteOperation: false,
                handler: { [weak self] _ in
                    await MainActor.run {
                        guard let self else { return ["running": false] as [String: Any] }
                        return self.summaryDictionary()
                    }
                }
            ),
            KKMCPTool(
                name: "shortcuts_run",
                description: "Run a configured direct shortcut by name or a LeaderKey sequence (e.g. sequence='o e' or name='终端').",
                inputSchema: [
                    "type": "object",
                    "properties": [
                        "name": [
                            "type": "string",
                            "description": "Direct shortcut display name to execute."
                        ],
                        "sequence": [
                            "type": "string",
                            "description": "LeaderKey key sequence separated by spaces or commas (e.g. 'o e' or 't')."
                        ]
                    ]
                ],
                isWriteOperation: true,
                handler: { [weak self] args in
                    await MainActor.run {
                        guard let self else { return ["ok": false] as [String: Any] }
                        if let seq = (args["sequence"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                           !seq.isEmpty {
                            let keys = Self.parseKeySequence(seq)
                            if let target = self.resolveLeaderSequence(keys) {
                                if target.isGroup {
                                    self.executeLeaderGroup(target)
                                } else {
                                    self.execute(leaderNode: target)
                                }
                                return [
                                    "ok": true,
                                    "mode": "leader",
                                    "label": target.resolvedTitle,
                                    "sequence": keys.joined(separator: " ")
                                ] as [String: Any]
                            }
                            return ["ok": false, "error": "未找到匹配的先导键连招：\(seq)"] as [String: Any]
                        }
                        if let name = (args["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                           !name.isEmpty {
                            if let item = self.directShortcuts.first(where: { $0.resolvedTitle.caseInsensitiveCompare(name) == .orderedSame }) {
                                self.execute(directItem: item)
                                return [
                                    "ok": true,
                                    "mode": "direct",
                                    "name": item.resolvedTitle
                                ] as [String: Any]
                            }
                            return ["ok": false, "error": "未找到直达快捷键：\(name)"] as [String: Any]
                        }
                        return ["ok": false, "error": "请提供 name 或 sequence 参数"] as [String: Any]
                    }
                }
            ),
            KKMCPTool(
                name: "shortcuts_open_leader",
                description: "Show or toggle the floating LeaderKey shortcut palette on screen.",
                inputSchema: [
                    "type": "object",
                    "properties": [:] as [String: Any]
                ],
                isWriteOperation: true,
                handler: { [weak self] _ in
                    await MainActor.run {
                        self?.showLeaderOverlay()
                        return ["ok": true, "visible": self?.isLeaderOverlayVisible ?? false] as [String: Any]
                    }
                }
            )
        ]
    }

    public func handleURL(_ url: URL) -> Bool {
        let host = url.host?.lowercased() ?? ""
        guard host == "shortcuts" || host == "leader" || host == "quick-shortcuts" else {
            return false
        }
        guard isRunning else { return true }
        let path = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/")).lowercased()
        let comps = URLComponents(url: url, resolvingAgainstBaseURL: false)

        if host == "leader" || path == "leader" || path == "open" || path.isEmpty {
            toggleLeaderOverlay()
            return true
        }
        if path == "run" {
            if let seq = comps?.queryItems?.first(where: { $0.name == "seq" || $0.name == "sequence" })?.value {
                let keys = Self.parseKeySequence(seq)
                if let node = resolveLeaderSequence(keys) {
                    if node.isGroup {
                        executeLeaderGroupFromURL(node)
                    } else if Self.isAllowedForURLTrigger(node.actionKind) {
                        execute(leaderNode: node)
                    } else {
                        postHUD("安全限制：URL 禁止直接触发命令或快捷指令「\(node.resolvedTitle)」", style: "warning")
                    }
                }
            } else if let name = comps?.queryItems?.first(where: { $0.name == "name" })?.value,
                      let item = directShortcuts.first(where: { $0.resolvedTitle.caseInsensitiveCompare(name) == .orderedSame }) {
                if Self.isAllowedForURLTrigger(item.actionKind) {
                    execute(directItem: item)
                } else {
                    postHUD("安全限制：URL 禁止直接触发命令或快捷指令「\(item.resolvedTitle)」", style: "warning")
                }
            }
            return true
        }
        return false
    }

    private static func isAllowedForURLTrigger(_ kind: ShortcutActionKind) -> Bool {
        switch kind {
        case .application, .url, .folder:
            return true
        case .command, .shortcut:
            return false
        }
    }

    private func executeLeaderGroupFromURL(_ group: LeaderNode) {
        var blockedCount = 0
        func walk(_ node: LeaderNode) {
            for child in node.children {
                if child.isGroup {
                    walk(child)
                } else if Self.isAllowedForURLTrigger(child.actionKind) {
                    execute(leaderNode: child)
                } else {
                    blockedCount += 1
                }
            }
        }
        walk(group)
        if blockedCount > 0 {
            postHUD("安全限制：已拦截 \(blockedCount) 个命令/快捷指令动作", style: "warning")
        }
    }

    public func summaryDictionary() -> [String: Any] {
        let directList: [[String: Any]] = directShortcuts.map { item in
            [
                "id": item.id.uuidString,
                "name": item.resolvedTitle,
                "enabled": item.enabled,
                "shortcut": item.binding.map { HotkeyManager.format(binding: $0) } ?? "",
                "kind": item.actionKind.rawValue,
                "value": item.value,
                "toggle_hide": item.toggleHideIfFrontmost
            ]
        }
        let leaderEntries = Self.flattenLeaderSequences(from: leaderRoot).map { entry in
            [
                "sequence": entry.sequence.joined(separator: " "),
                "label": entry.node.resolvedTitle,
                "kind": entry.node.actionKind.rawValue,
                "value": entry.node.value
            ] as [String: Any]
        }
        let leaderHotkeyStr = HotkeyManager.shared.binding(forActionId: Self.leaderHotkeyActionID)
            .map { HotkeyManager.format(binding: $0) } ?? "未设置"
        return [
            "running": isRunning,
            "leader_hotkey": leaderHotkeyStr,
            "direct_count": directShortcuts.count,
            "direct_shortcuts": directList,
            "leader_action_count": leaderEntries.count,
            "leader_sequences": leaderEntries,
            "validation_issue_count": validationIssues.count
        ]
    }

    // MARK: - Direct Shortcut CRUD (Thor Mode)

    public func addDirectShortcut(_ item: DirectShortcutItem) {
        directShortcuts.append(item)
        persistAndRefresh()
    }

    public func updateDirectShortcut(_ item: DirectShortcutItem) {
        guard let idx = directShortcuts.firstIndex(where: { $0.id == item.id }) else { return }
        directShortcuts[idx] = item
        persistAndRefresh()
    }

    public func deleteDirectShortcut(id: UUID) {
        if let removed = directShortcuts.first(where: { $0.id == id }) {
            SettingsStore.shared.hotkeys.removeValue(forKey: removed.actionID)
        }
        directShortcuts.removeAll { $0.id == id }
        persistAndRefresh()
    }

    public func setDirectShortcutBinding(id: UUID, binding: HotkeyBinding?) -> String? {
        guard let idx = directShortcuts.firstIndex(where: { $0.id == id }) else { return nil }
        let actionID = directShortcuts[idx].actionID
        if let binding {
            // Check conflict against other direct shortcuts
            if let clash = directShortcuts.first(where: { $0.id != id && $0.enabled && $0.binding == binding }) {
                return "与直达快捷键「\(clash.resolvedTitle)」冲突"
            }
            // Check conflict against all other kkTools module hotkeys
            if let conflict = HotkeyManager.shared.entries.values.first(where: {
                $0.action.id != actionID && $0.binding == binding
            }) {
                return "与「\(conflict.action.title)」冲突"
            }
        }
        directShortcuts[idx].binding = binding
        // Clear any stale SettingsStore override so the item's own binding is canonical
        if !bypassSystemIntegrationsForTesting {
            SettingsStore.shared.hotkeys.removeValue(forKey: actionID)
        }
        persistAndRefresh()
        return nil
    }

    // MARK: - LeaderKey Tree CRUD & Validation

    public func updateLeaderRoot(_ newRoot: LeaderNode) {
        leaderRoot = newRoot
        persistAndRefresh()
    }

    public func addLeaderNode(_ node: LeaderNode, toParentID parentID: UUID) {
        var copy = leaderRoot
        if Self.insertNode(node, parentID: parentID, in: &copy) {
            leaderRoot = copy
            persistAndRefresh()
        }
    }

    public func updateLeaderNode(_ node: LeaderNode) {
        var copy = leaderRoot
        if Self.replaceNode(node, in: &copy) {
            leaderRoot = copy
            persistAndRefresh()
        }
    }

    public func deleteLeaderNode(id: UUID) {
        guard id != leaderRoot.id else { return }
        var copy = leaderRoot
        if Self.removeNode(id: id, in: &copy) {
            leaderRoot = copy
            persistAndRefresh()
        }
    }

    public func resetLeaderTreeToDefault() {
        leaderRoot = Self.makeDefaultLeaderRoot()
        persistAndRefresh()
    }

    /// Validates a LeaderKey tree for duplicate keys within the same group or empty leaf keys.
    public nonisolated static func validateLeaderTree(_ root: LeaderNode) -> [LeaderValidationIssue] {
        var issues: [LeaderValidationIssue] = []
        func visit(_ group: LeaderNode, pathLabel: String) {
            var seen: [String: LeaderNode] = [:]
            for child in group.children {
                let norm = child.normalizedKey
                if norm.isEmpty {
                    issues.append(LeaderValidationIssue(
                        nodeID: child.id,
                        message: "「\(pathLabel) / \(child.resolvedTitle)」未设置触发键"
                    ))
                } else if let prev = seen[norm] {
                    issues.append(LeaderValidationIssue(
                        nodeID: child.id,
                        message: "「\(pathLabel)」中按键 [\(norm.uppercased())] 重复（\(prev.resolvedTitle) 与 \(child.resolvedTitle)）"
                    ))
                } else {
                    seen[norm] = child
                }
                if child.isGroup {
                    visit(child, pathLabel: "\(pathLabel) › \(child.resolvedTitle)")
                } else if child.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    issues.append(LeaderValidationIssue(
                        nodeID: child.id,
                        message: "「\(child.resolvedTitle)」未填写目标路径或命令"
                    ))
                }
            }
        }
        visit(root, pathLabel: "根菜单")
        return issues
    }

    /// Parses sequences like `"o e"`, `"o,e"`, `"o->e"`, or `"oe"` into individual normalized single-character keys.
    public nonisolated static func parseKeySequence(_ raw: String) -> [String] {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        let separators = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ",>/"))
        let parts = trimmed.components(separatedBy: separators).filter { !$0.isEmpty }
        if parts.count == 1, let single = parts.first, single.count > 1 {
            return single.map { String($0).lowercased() }
        }
        return parts.compactMap { part in
            let norm = LeaderNode.normalizeTriggerKey(part)
            return norm.isEmpty ? nil : norm
        }
    }

    public func resolveLeaderSequence(_ keys: [String]) -> LeaderNode? {
        Self.resolveLeaderSequence(keys, in: leaderRoot)
    }

    public nonisolated static func resolveLeaderSequence(_ keys: [String], in root: LeaderNode) -> LeaderNode? {
        guard !keys.isEmpty else { return nil }
        var current = root
        for (idx, rawKey) in keys.enumerated() {
            let norm = LeaderNode.normalizeTriggerKey(rawKey)
            guard let next = current.children.first(where: { $0.normalizedKey == norm }) else {
                return nil
            }
            if idx == keys.count - 1 {
                return next
            }
            guard next.isGroup else { return nil }
            current = next
        }
        return nil
    }

    public nonisolated static func flattenLeaderSequences(from root: LeaderNode) -> [(sequence: [String], node: LeaderNode)] {
        var result: [(sequence: [String], node: LeaderNode)] = []
        func walk(_ group: LeaderNode, prefix: [String]) {
            for child in group.children {
                let nextSeq = prefix + [child.normalizedKey]
                if child.isGroup {
                    walk(child, prefix: nextSeq)
                } else {
                    result.append((nextSeq, child))
                }
            }
        }
        walk(root, prefix: [])
        return result
    }

    // MARK: - Upstream `mikker/LeaderKey` JSON Import / Export

    public func exportLeaderKeyJSON() throws -> Data {
        let upstream = Self.toUpstreamNode(leaderRoot, isRoot: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(upstream)
    }

    private static let maxImportDepth = 16
    private static let maxImportNodes = 500

    public func importLeaderKeyJSON(_ data: Data) throws -> Int {
        let decoded = try JSONDecoder().decode(UpstreamLeaderNode.self, from: data)
        var nodeCount = 0
        let importedRoot = try Self.fromUpstreamNode(decoded, isRoot: true, depth: 0, nodeCount: &nodeCount)
        guard !importedRoot.children.isEmpty else {
            throw KKError("导入的 LeaderKey 配置为空")
        }
        let leafCount = Self.flattenLeaderSequences(from: importedRoot).count
        leaderRoot = importedRoot
        persistAndRefresh()
        return leafCount
    }

    private static func toUpstreamNode(_ node: LeaderNode, isRoot: Bool) -> UpstreamLeaderNode {
        if node.isGroup || isRoot {
            return UpstreamLeaderNode(
                key: isRoot ? nil : node.normalizedKey,
                type: "group",
                label: isRoot ? nil : node.label,
                value: nil,
                actions: node.children.map { toUpstreamNode($0, isRoot: false) }
            )
        }
        let typeStr: String
        switch node.actionKind {
        case .application: typeStr = "application"
        case .folder: typeStr = "folder"
        case .url: typeStr = "url"
        case .command: typeStr = "command"
        case .shortcut: typeStr = "shortcut"
        }
        return UpstreamLeaderNode(
            key: node.normalizedKey,
            type: typeStr,
            label: node.label.isEmpty ? nil : node.label,
            value: node.value,
            actions: nil
        )
    }

    private static func fromUpstreamNode(
        _ raw: UpstreamLeaderNode,
        isRoot: Bool,
        depth: Int,
        nodeCount: inout Int
    ) throws -> LeaderNode {
        guard depth <= maxImportDepth else {
            throw KKError("LeaderKey 配置嵌套深度超过上限（\(maxImportDepth) 层）")
        }
        nodeCount += 1
        guard nodeCount <= maxImportNodes else {
            throw KKError("LeaderKey 配置节点总数超过上限（\(maxImportNodes) 个）")
        }

        let normalizedType = raw.type.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if normalizedType == "group" || isRoot {
            var children: [LeaderNode] = []
            children.reserveCapacity((raw.actions ?? []).count)
            for child in (raw.actions ?? []) {
                children.append(try fromUpstreamNode(child, isRoot: false, depth: depth + 1, nodeCount: &nodeCount))
            }
            return LeaderNode(
                key: isRoot ? "" : LeaderNode.normalizeTriggerKey(raw.key ?? ""),
                label: isRoot ? "根菜单" : (raw.label ?? "分组"),
                isGroup: true,
                children: children
            )
        }
        let kind: ShortcutActionKind
        switch normalizedType {
        case "application": kind = .application
        case "folder": kind = .folder
        case "url": kind = .url
        case "command": kind = .command
        case "shortcut": kind = .shortcut
        default:
            throw KKError("不支持的 LeaderKey 动作类型：\(raw.type)")
        }
        return LeaderNode(
            key: LeaderNode.normalizeTriggerKey(raw.key ?? ""),
            label: raw.label ?? "",
            isGroup: false,
            actionKind: kind,
            value: raw.value ?? "",
            toggleHideIfFrontmost: true
        )
    }

    // MARK: - LeaderKey Floating Overlay Control

    public func toggleLeaderOverlay() {
        if isLeaderOverlayVisible {
            hideLeaderOverlay()
        } else {
            showLeaderOverlay()
        }
    }

    public func showLeaderOverlay() {
        guard !bypassSystemIntegrationsForTesting else {
            isLeaderOverlayVisible = true
            return
        }
        if overlayController == nil {
            overlayController = LeaderKeyOverlayController(module: self)
        }
        overlayController?.show()
        isLeaderOverlayVisible = true
    }

    public func hideLeaderOverlay() {
        overlayController?.hide()
        isLeaderOverlayVisible = false
    }

    // MARK: - Action Execution (Thor Smart Toggle + Async Shell/Shortcuts)

    public func execute(directItem: DirectShortcutItem) {
        executeAction(
            kind: directItem.actionKind,
            value: directItem.value,
            title: directItem.resolvedTitle,
            toggleHideIfFrontmost: directItem.toggleHideIfFrontmost,
            showOutputHUD: directItem.showOutputHUD
        )
    }

    public func execute(leaderNode: LeaderNode) {
        executeAction(
            kind: leaderNode.actionKind,
            value: leaderNode.value,
            title: leaderNode.resolvedTitle,
            toggleHideIfFrontmost: leaderNode.toggleHideIfFrontmost,
            showOutputHUD: leaderNode.showOutputHUD
        )
    }

    /// LeaderKey `⌃ + GroupKey` batch execution: runs every leaf action inside a group.
    public func executeLeaderGroup(_ group: LeaderNode) {
        for child in group.children {
            if child.isGroup {
                executeLeaderGroup(child)
            } else {
                execute(leaderNode: child)
            }
        }
    }

    public func executeAction(
        kind: ShortcutActionKind,
        value: String,
        title: String,
        toggleHideIfFrontmost: Bool = true,
        showOutputHUD: Bool = false
    ) {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            postHUD("「\(title)」目标为空", style: "warning")
            return
        }
        lastTriggeredSummary = "最近触发：\(title)"

        if let interceptor = executionInterceptorForTesting {
            interceptor(kind, trimmed, toggleHideIfFrontmost)
            return
        }

        switch kind {
        case .application:
            launchOrToggleApplication(pathOrName: trimmed, title: title, toggleHideIfFrontmost: toggleHideIfFrontmost)
        case .folder:
            let expanded = (trimmed as NSString).expandingTildeInPath
            let url = URL(fileURLWithPath: expanded)
            if FileManager.default.fileExists(atPath: expanded) {
                NSWorkspace.shared.open(url)
            } else {
                postHUD("路径不存在：\(trimmed)", style: "error")
            }
        case .url:
            let finalStr: String
            if Self.hasExplicitURLScheme(trimmed) {
                finalStr = trimmed
            } else {
                finalStr = "https://\(trimmed)"
            }
            if let url = URL(string: finalStr) {
                NSWorkspace.shared.open(url)
            } else {
                postHUD("无效的 URL：\(trimmed)", style: "error")
            }
        case .command:
            runShellCommandAsync(trimmed, title: title, showOutputHUD: showOutputHUD)
        case .shortcut:
            runAppleShortcutAsync(name: trimmed, title: title)
        }
    }

    /// Thor-grade application switching:
    /// - If target app is already frontmost & `toggleHideIfFrontmost` is true -> `hide()` it cleanly.
    /// - If target app is already running -> unhide & activate, or reopen via `openApplication` if minimized/no windows.
    /// - Otherwise -> launch cleanly via `NSWorkspace.shared.openApplication`.
    private func launchOrToggleApplication(pathOrName: String, title: String, toggleHideIfFrontmost: Bool) {
        let resolvedURL: URL?
        let expanded = (pathOrName as NSString).expandingTildeInPath
        if FileManager.default.fileExists(atPath: expanded) {
            resolvedURL = URL(fileURLWithPath: expanded)
        } else {
            let candidates = [
                "/Applications/\(pathOrName).app",
                "/System/Applications/\(pathOrName).app",
                "/System/Applications/Utilities/\(pathOrName).app",
                "/Applications/\(pathOrName)"
            ]
            resolvedURL = candidates.first(where: { FileManager.default.fileExists(atPath: $0) }).map { URL(fileURLWithPath: $0) }
        }

        guard let appURL = resolvedURL else {
            postHUD("未找到应用：\(title)", style: "error")
            return
        }

        let targetBundleID = Bundle(url: appURL)?.bundleIdentifier
        let runningMatch = NSWorkspace.shared.runningApplications.first { app in
            if let bid = targetBundleID, let appBID = app.bundleIdentifier, bid == appBID {
                return true
            }
            return app.bundleURL?.standardizedFileURL == appURL.standardizedFileURL
        }

        if let running = runningMatch {
            let isFrontmost = NSWorkspace.shared.frontmostApplication?.processIdentifier == running.processIdentifier
            if isFrontmost && toggleHideIfFrontmost {
                running.hide()
                return
            }
            if running.isHidden {
                running.unhide()
            }
            // Activate + openApplication ensures apps with closed windows (e.g. Finder/Edge/WeChat) raise a window.
            let cfg = NSWorkspace.OpenConfiguration()
            cfg.activates = true
            NSWorkspace.shared.openApplication(at: appURL, configuration: cfg) { _, _ in }
            running.activate()
            return
        }

        let cfg = NSWorkspace.OpenConfiguration()
        cfg.activates = true
        NSWorkspace.shared.openApplication(at: appURL, configuration: cfg) { [weak self] _, err in
            if let err {
                Task { @MainActor in
                    self?.postHUD("启动「\(title)」失败：\(err.localizedDescription)", style: "error")
                }
            }
        }
    }

    nonisolated private static let commandTimeoutSeconds: TimeInterval = 15.0
    nonisolated private static let maxOutputCaptureBytes = 64 * 1024

    private static func hasExplicitURLScheme(_ value: String) -> Bool {
        if value.contains("://") { return true }
        guard let colonIdx = value.firstIndex(of: ":") else { return false }
        let prefix = value[..<colonIdx]
        guard let first = prefix.first, first.isLetter else { return false }
        let validScheme = prefix.allSatisfy { $0.isLetter || $0.isNumber || $0 == "+" || $0 == "-" }
        guard validScheme else { return false }
        let afterColon = value[value.index(after: colonIdx)...]
        if prefix.lowercased() == "localhost", afterColon.first?.isNumber == true {
            return false
        }
        return !afterColon.isEmpty
    }

    nonisolated private static func readCappedPipeData(from handle: FileHandle, maxBytes: Int) -> Data {
        var result = Data()
        while true {
            let chunk = handle.readData(ofLength: 8192)
            if chunk.isEmpty { break }
            if result.count < maxBytes {
                let remaining = maxBytes - result.count
                if chunk.count <= remaining {
                    result.append(chunk)
                } else {
                    result.append(chunk.prefix(remaining))
                }
            }
        }
        return result
    }

    private func runShellCommandAsync(_ command: String, title: String, showOutputHUD: Bool) {
        let registry = activeProcessRegistry
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/bin/zsh")
            proc.arguments = ["-lc", command]

            let outPipe = Pipe()
            let errPipe = Pipe()
            proc.standardInput = FileHandle.nullDevice
            proc.standardOutput = outPipe
            proc.standardError = errPipe

            do {
                try proc.run()
            } catch {
                try? outPipe.fileHandleForReading.close()
                try? errPipe.fileHandleForReading.close()
                Task { @MainActor in
                    self?.postHUD("执行「\(title)」失败：\(error.localizedDescription)", style: "error")
                }
                return
            }

            registry.register(proc)
            defer { registry.unregister(proc) }

            let timeoutLock = NSLock()
            var didTimeout = false
            let timeoutWork = DispatchWorkItem {
                timeoutLock.lock()
                didTimeout = true
                timeoutLock.unlock()
                if proc.isRunning {
                    proc.terminate()
                    let pid = proc.processIdentifier
                    DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.3) {
                        if proc.isRunning && pid > 0 {
                            _ = Darwin.kill(pid, SIGKILL)
                        }
                    }
                }
            }
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + Self.commandTimeoutSeconds, execute: timeoutWork)

            // Drain stdout & stderr concurrently with 64 KB capture cap to prevent POSIX pipe deadlocks & unbounded memory
            var outData = Data()
            var errData = Data()
            let group = DispatchGroup()
            group.enter()
            DispatchQueue.global(qos: .utility).async {
                outData = Self.readCappedPipeData(from: outPipe.fileHandleForReading, maxBytes: Self.maxOutputCaptureBytes)
                try? outPipe.fileHandleForReading.close()
                group.leave()
            }
            group.enter()
            DispatchQueue.global(qos: .utility).async {
                errData = Self.readCappedPipeData(from: errPipe.fileHandleForReading, maxBytes: Self.maxOutputCaptureBytes)
                try? errPipe.fileHandleForReading.close()
                group.leave()
            }

            proc.waitUntilExit()
            timeoutWork.cancel()
            group.wait()

            timeoutLock.lock()
            let timedOut = didTimeout
            timeoutLock.unlock()

            let exitCode = proc.terminationStatus
            let outText = String(decoding: outData, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            let errText = String(decoding: errData, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)

            Task { @MainActor in
                if timedOut {
                    self?.postHUD("命令「\(title)」执行超时（\(Int(Self.commandTimeoutSeconds)) 秒）", style: "error")
                } else if exitCode != 0 {
                    let snippet = String((errText.isEmpty ? outText : errText).prefix(80))
                    self?.postHUD("命令「\(title)」退出码 \(exitCode)\(snippet.isEmpty ? "" : "：\(snippet)")", style: "error")
                } else if showOutputHUD {
                    let snippet = String(outText.prefix(80))
                    self?.postHUD(snippet.isEmpty ? "已执行「\(title)」" : "\(title)：\(snippet)", style: "success")
                }
            }
        }
    }

    private func runAppleShortcutAsync(name: String, title: String) {
        let registry = activeProcessRegistry
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/usr/bin/shortcuts")
            proc.arguments = ["run", "--", name]
            let errPipe = Pipe()
            proc.standardInput = FileHandle.nullDevice
            proc.standardOutput = FileHandle.nullDevice
            proc.standardError = errPipe

            do {
                try proc.run()
            } catch {
                try? errPipe.fileHandleForReading.close()
                Task { @MainActor in
                    self?.postHUD("运行快捷指令「\(title)」失败：\(error.localizedDescription)", style: "error")
                }
                return
            }

            registry.register(proc)
            defer { registry.unregister(proc) }

            let timeoutLock = NSLock()
            var didTimeout = false
            let timeoutWork = DispatchWorkItem {
                timeoutLock.lock()
                didTimeout = true
                timeoutLock.unlock()
                if proc.isRunning {
                    proc.terminate()
                    let pid = proc.processIdentifier
                    DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.3) {
                        if proc.isRunning && pid > 0 {
                            _ = Darwin.kill(pid, SIGKILL)
                        }
                    }
                }
            }
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + Self.commandTimeoutSeconds, execute: timeoutWork)

            var errData = Data()
            let group = DispatchGroup()
            group.enter()
            DispatchQueue.global(qos: .utility).async {
                errData = Self.readCappedPipeData(from: errPipe.fileHandleForReading, maxBytes: Self.maxOutputCaptureBytes)
                try? errPipe.fileHandleForReading.close()
                group.leave()
            }
            proc.waitUntilExit()
            timeoutWork.cancel()
            group.wait()

            timeoutLock.lock()
            let timedOut = didTimeout
            timeoutLock.unlock()

            let exitCode = proc.terminationStatus
            let errText = String(decoding: errData, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            Task { @MainActor in
                if timedOut {
                    self?.postHUD("快捷指令「\(title)」运行超时（\(Int(Self.commandTimeoutSeconds)) 秒）", style: "error")
                } else if exitCode != 0 {
                    let snippet = String(errText.prefix(80))
                    self?.postHUD("快捷指令「\(title)」失败\(snippet.isEmpty ? "" : "：\(snippet)")", style: "error")
                } else {
                    self?.postHUD("已运行快捷指令「\(title)」", style: "success")
                }
            }
        }
    }

    // MARK: - Persistence & Default Starter Config

    private func persistAndRefresh() {
        validationIssues = Self.validateLeaderTree(leaderRoot)
        saveToDisk()
        syncHotkeysWithManager()
    }

    private func loadFromDisk() {
        if let data = try? Data(contentsOf: configFileURL),
           let payload = try? JSONDecoder().decode(QuickShortcutsStorePayload.self, from: data) {
            directShortcuts = payload.directShortcuts
            leaderRoot = payload.leaderRoot
        } else {
            directShortcuts = Self.makeDefaultDirectShortcuts()
            leaderRoot = Self.makeDefaultLeaderRoot()
        }
        validationIssues = Self.validateLeaderTree(leaderRoot)
    }

    private func saveToDisk() {
        guard !isBootstrapping else { return }
        let dir = configFileURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let payload = QuickShortcutsStorePayload(directShortcuts: directShortcuts, leaderRoot: leaderRoot)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        if let data = try? encoder.encode(payload) {
            try? data.write(to: configFileURL, options: .atomic)
        }
    }

    /// Starter Thor list (unbound by default so we never hijack user hotkeys on first install).
    public static func makeDefaultDirectShortcuts() -> [DirectShortcutItem] {
        var list: [DirectShortcutItem] = []
        let candidates: [(name: String, path: String)] = [
            ("Microsoft Edge", "/Applications/Microsoft Edge.app"),
            ("微信", "/Applications/WeChat.app"),
            ("终端", "/System/Applications/Utilities/Terminal.app")
        ]
        for c in candidates where FileManager.default.fileExists(atPath: c.path) {
            list.append(DirectShortcutItem(
                name: c.name,
                enabled: true,
                binding: nil,
                actionKind: .application,
                value: c.path,
                toggleHideIfFrontmost: true
            ))
        }
        return list
    }

    /// Practical starter LeaderKey tree matching installed macOS apps & kkTools built-in flows.
    public static func makeDefaultLeaderRoot() -> LeaderNode {
        var appChildren: [LeaderNode] = []
        let appCandidates: [(key: String, label: String, path: String)] = [
            ("e", "Microsoft Edge", "/Applications/Microsoft Edge.app"),
            ("w", "微信", "/Applications/WeChat.app"),
            ("n", "Notion", "/Applications/Notion.app"),
            ("s", "系统设置", "/System/Applications/System Settings.app"),
            ("t", "终端", "/System/Applications/Utilities/Terminal.app")
        ]
        for c in appCandidates where FileManager.default.fileExists(atPath: c.path) {
            appChildren.append(LeaderNode(key: c.key, label: c.label, isGroup: false, actionKind: .application, value: c.path))
        }
        if appChildren.isEmpty {
            appChildren.append(LeaderNode(key: "t", label: "终端", isGroup: false, actionKind: .application, value: "/System/Applications/Utilities/Terminal.app"))
        }

        let folderGroup = LeaderNode(
            key: "d",
            label: "常用目录",
            isGroup: true,
            children: [
                LeaderNode(key: "d", label: "下载", isGroup: false, actionKind: .folder, value: "~/Downloads"),
                LeaderNode(key: "p", label: "桌面", isGroup: false, actionKind: .folder, value: "~/Desktop"),
                LeaderNode(key: "w", label: "文稿", isGroup: false, actionKind: .folder, value: "~/Documents")
            ]
        )

        let kkGroup = LeaderNode(
            key: "k",
            label: "kkTools 工具",
            isGroup: true,
            children: [
                LeaderNode(key: "c", label: "剪贴板浮窗", isGroup: false, actionKind: .url, value: "kktools://clipboard"),
                LeaderNode(key: "w", label: "换一张壁纸", isGroup: false, actionKind: .url, value: "kktools://wallpaper/next"),
                LeaderNode(key: "h", label: "收纳/展开菜单栏", isGroup: false, actionKind: .url, value: "kktools://menubar-hider/toggle"),
                LeaderNode(key: "b", label: "立即久坐休息", isGroup: false, actionKind: .url, value: "kktools://standlock/break")
            ]
        )

        return LeaderNode(
            key: "",
            label: "根菜单",
            isGroup: true,
            children: [
                LeaderNode(key: "t", label: "终端", isGroup: false, actionKind: .application, value: "/System/Applications/Utilities/Terminal.app"),
                LeaderNode(key: "f", label: "访达", isGroup: false, actionKind: .application, value: "/System/Library/CoreServices/Finder.app"),
                LeaderNode(key: "o", label: "打开应用", isGroup: true, children: appChildren),
                folderGroup,
                kkGroup
            ]
        )
    }

    // MARK: - Recursive Tree Mutation Helpers

    private static func insertNode(_ node: LeaderNode, parentID: UUID, in current: inout LeaderNode) -> Bool {
        if current.id == parentID {
            current.children.append(node)
            return true
        }
        for i in current.children.indices where current.children[i].isGroup {
            if insertNode(node, parentID: parentID, in: &current.children[i]) {
                return true
            }
        }
        return false
    }

    private static func replaceNode(_ updated: LeaderNode, in current: inout LeaderNode) -> Bool {
        if current.id == updated.id {
            current = updated
            return true
        }
        for i in current.children.indices {
            if current.children[i].id == updated.id {
                current.children[i] = updated
                return true
            }
            if current.children[i].isGroup && replaceNode(updated, in: &current.children[i]) {
                return true
            }
        }
        return false
    }

    private static func removeNode(id: UUID, in current: inout LeaderNode) -> Bool {
        if let idx = current.children.firstIndex(where: { $0.id == id }) {
            current.children.remove(at: idx)
            return true
        }
        for i in current.children.indices where current.children[i].isGroup {
            if removeNode(id: id, in: &current.children[i]) {
                return true
            }
        }
        return false
    }

    private func postHUD(_ message: String, style: String) {
        NotificationCenter.default.post(
            name: .kkShowHUD,
            object: nil,
            userInfo: ["message": message, "style": style]
        )
    }
}

// MARK: - Floating LeaderKey Overlay Panel (`mikker/LeaderKey` MainWindow Pattern)

@MainActor
private final class LeaderKeyOverlayState: ObservableObject {
    @Published var groupStack: [LeaderNode] = []
    @Published var missMessage: String?

    var currentGroup: LeaderNode? {
        groupStack.last
    }

    var breadcrumbs: [String] {
        groupStack.dropFirst().map(\.resolvedTitle)
    }
}

private final class LeaderKeyFloatingPanel: NSPanel {
    var onKeyEvent: ((NSEvent) -> Void)?

    override var acceptsFirstResponder: Bool { true }
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    init(contentRect: NSRect) {
        super.init(
            contentRect: contentRect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isFloatingPanel = true
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        isReleasedWhenClosed = false
        backgroundColor = .clear
        isOpaque = false
        hasShadow = true
        animationBehavior = .none
    }

    override func keyDown(with event: NSEvent) {
        onKeyEvent?(event)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.keyCode == 53 { // Escape
            onKeyEvent?(event)
            return true
        }
        if event.modifierFlags.contains(.command) {
            let ch = event.charactersIgnoringModifiers?.lowercased()
            if ch == "w" {
                onKeyEvent?(event)
                return true
            }
        }
        return false
    }
}

@MainActor
private final class LeaderKeyOverlayController: NSObject, NSWindowDelegate {
    private weak var module: QuickShortcutsModule?
    private let state = LeaderKeyOverlayState()
    private var panel: LeaderKeyFloatingPanel?
    private var glassHostingView: KKGlassHostingView<LeaderKeyOverlayView>?
    private var presentationGeneration: UInt64 = 0

    init(module: QuickShortcutsModule) {
        self.module = module
        super.init()
    }

    func show() {
        guard let module else { return }
        presentationGeneration &+= 1
        state.groupStack = [module.leaderRoot]
        state.missMessage = nil

        if panel == nil {
            let p = LeaderKeyFloatingPanel(contentRect: NSRect(x: 0, y: 0, width: 420, height: 280))
            p.delegate = self
            p.onKeyEvent = { [weak self] event in
                Task { @MainActor in
                    self?.handleKeyDown(event)
                }
            }

            let rootView = LeaderKeyOverlayView(
                state: state,
                onSelectNode: { [weak self] node in
                    self?.activateNode(node, modifiers: NSEvent.modifierFlags)
                },
                onBack: { [weak self] in
                    self?.navigateUpOrClose()
                }
            )
            let glassHosting = KKGlassHostingView(
                rootView: rootView,
                cornerRadius: KKSpace.radiusFloatingPanel,
                style: .regular,
                isInteractive: true,
                fallbackMaterial: .hudWindow
            )
            p.contentView = glassHosting
            panel = p
            glassHostingView = glassHosting
        }

        resizeAndCenterOnActiveScreen()
        panel?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func hide() {
        guard let currentPanel = panel else { return }
        presentationGeneration &+= 1
        let hideGen = presentationGeneration
        currentPanel.delegate = nil
        currentPanel.onKeyEvent = nil
        currentPanel.orderOut(nil)
        panel = nil
        let oldHosting = glassHostingView
        glassHostingView = nil
        module?.syncOverlayHiddenState()

        // Deferred teardown past autorelease pool drain (prevents NSWindow objc_release crash)
        DispatchQueue.main.async { [weak self] in
            currentPanel.contentViewController = nil
            currentPanel.contentView = nil
            _ = oldHosting
            _ = self?.presentationGeneration == hideGen
        }
    }

    func windowDidResignKey(_ notification: Notification) {
        hide()
    }

    private func resizeAndCenterOnActiveScreen() {
        guard let panel, let glassHosting = glassHostingView else { return }
        glassHosting.hostingView.invalidateIntrinsicContentSize()
        glassHosting.hostingView.layoutSubtreeIfNeeded()
        let fitted = glassHosting.fittingSize
        let width = min(max(fitted.width, 380), 460)
        let height = min(max(fitted.height, 140), 500)

        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) }) ?? NSScreen.main ?? NSScreen.screens.first
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 800)

        let x = round(visible.midX - width / 2.0)
        let y = round(visible.minY + visible.height * 0.56 - height / 2.0)
        panel.setFrame(NSRect(x: x, y: y, width: width, height: height), display: true)
    }

    private func handleKeyDown(_ event: NSEvent) {
        if event.keyCode == 53 { // ESC
            hide()
            return
        }
        if event.modifierFlags.contains(.command),
           event.charactersIgnoringModifiers?.lowercased() == "w" {
            hide()
            return
        }
        if event.keyCode == 51 { // Backspace
            navigateUpOrClose()
            return
        }
        guard let key = LeaderKeyMapper.triggerKey(for: event),
              let current = state.currentGroup else {
            return
        }
        guard let hit = current.children.first(where: { $0.normalizedKey == key }) else {
            state.missMessage = "未绑定按键 [\(key.uppercased())]"
            NSSound.beep()
            return
        }
        state.missMessage = nil
        activateNode(hit, modifiers: event.modifierFlags)
    }

    private func navigateUpOrClose() {
        state.missMessage = nil
        if state.groupStack.count > 1 {
            state.groupStack.removeLast()
            resizeAndCenterOnActiveScreen()
        } else {
            hide()
        }
    }

    private func activateNode(_ node: LeaderNode, modifiers: NSEvent.ModifierFlags) {
        guard let module else { return }
        let sticky = modifiers.contains(.option)
        let runWholeGroup = modifiers.contains(.control)

        if node.isGroup {
            if runWholeGroup {
                if !sticky { hide() }
                module.executeLeaderGroup(node)
            } else {
                state.groupStack.append(node)
                resizeAndCenterOnActiveScreen()
            }
        } else {
            if !sticky {
                hide()
            }
            module.execute(leaderNode: node)
        }
    }
}

private extension QuickShortcutsModule {
    func syncOverlayHiddenState() {
        if isLeaderOverlayVisible {
            isLeaderOverlayVisible = false
        }
    }
}

// MARK: - LeaderKey Overlay SwiftUI View

enum LeaderGridLayout {
    static let rowHeight: CGFloat = 38
    static func height(for count: Int) -> CGFloat {
        let rows = min(8, (max(0, count) + 1) / 2)
        return CGFloat(rows) * rowHeight + CGFloat(max(0, rows - 1)) * KKSpace.sm
    }
}

private struct LeaderKeyOverlayView: View {
    @ObservedObject var state: LeaderKeyOverlayState
    let onSelectNode: (LeaderNode) -> Void
    let onBack: () -> Void

    var body: some View {
        let items = state.currentGroup?.children ?? []
        let tileRadius = KKSpace.concentricRadius(outer: KKSpace.radiusFloatingPanel, inset: 8)

        VStack(alignment: .leading, spacing: KKSpace.platterSpacing) {
            // Breadcrumb Header
            HStack(spacing: 6) {
                Image(systemName: "command.square.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(KKTheme.accent)

                Text("先导键")
                    .font(KKFont.section)
                    .foregroundStyle(KKTheme.textPrimary)
                    .lineLimit(1)

                ForEach(Array(state.breadcrumbs.enumerated()), id: \.offset) { _, crumb in
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(KKTheme.textTertiary)
                    Text(crumb)
                        .font(KKFont.bodyMedium)
                        .foregroundStyle(KKTheme.textPrimary)
                        .lineLimit(1)
                }

                Spacer(minLength: KKSpace.sm)

                Text("\(items.count) 项")
                    .font(KKFont.metaNumeric)
                    .foregroundStyle(KKTheme.textSecondary)
                    .fixedSize()
                if state.groupStack.count > 1 {
                    Button(action: onBack) {
                        Text("返回")
                            .font(KKFont.metaMedium)
                            .foregroundStyle(KKTheme.textPrimary)
                            .lineLimit(1)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 3)
                            .background(
                                Capsule()
                                    .fill(KKTheme.glassPlatterFill)
                            )
                    }
                    .buttonStyle(.plain)
                    .help("返回上一级分组")
                    .accessibilityLabel("返回上一级分组")
                }
            }
            .padding(.horizontal, 2)

            if items.isEmpty {
                KKGlassPlatter(cornerRadius: tileRadius, padding: KKSpace.lg) {
                    Text("当前分组暂无快捷动作")
                        .font(KKFont.meta)
                        .foregroundStyle(KKTheme.textSecondary)
                        .frame(maxWidth: .infinity, alignment: .center)
                }
            } else {
                ScrollView {
                    LazyVGrid(
                        columns: [GridItem(.flexible(), spacing: KKSpace.sm), GridItem(.flexible(), spacing: KKSpace.sm)],
                        spacing: KKSpace.sm
                    ) {
                        ForEach(items) { node in
                            LeaderOverlayItemRow(node: node, cornerRadius: tileRadius) {
                                onSelectNode(node)
                            }
                            .frame(height: LeaderGridLayout.rowHeight)
                        }
                    }
                    .padding(.trailing, items.count > 16 ? 10 : 0)
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(height: LeaderGridLayout.height(for: items.count))
                .id(state.currentGroup?.id)
            }

            HStack(spacing: KKSpace.sm) {
                if let miss = state.missMessage {
                    Text(miss)
                        .font(KKFont.metaMedium)
                        .foregroundStyle(KKTheme.statusWarning)
                        .lineLimit(1)
                } else {
                    Text("ESC 关闭 · ⌫ 返回 · ⌥ 连续触发 · ⌃ 整组运行")
                        .font(KKFont.meta)
                        .foregroundStyle(KKTheme.textSecondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 2)
        }
        .padding(14)
        .frame(width: 420)
        .background(KKTheme.surfaceBackground.opacity(0.55), in: RoundedRectangle(cornerRadius: KKSpace.radiusFloatingPanel))
    }
}

private struct LeaderOverlayItemRow: View {
    let node: LeaderNode
    let cornerRadius: CGFloat
    let onTap: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: onTap) {
            KKGlassPlatter(cornerRadius: cornerRadius, padding: 8) {
                HStack(spacing: KKSpace.sm) {
                    Text(node.normalizedKey.isEmpty ? "?" : node.normalizedKey.uppercased())
                        .font(KKFont.monoMetaNumeric.weight(.semibold))
                        .foregroundStyle(KKTheme.textPrimary)
                        .frame(width: 24, height: 22)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(Color.primary.opacity(isHovered ? 0.14 : 0.09))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .strokeBorder(Color.primary.opacity(0.18), lineWidth: 0.75)
                        )

                    LeaderNodeIconView(node: node)
                        .frame(width: 16, height: 16)

                    Text(node.resolvedTitle)
                        .font(KKFont.bodyMedium)
                        .foregroundStyle(KKTheme.textPrimary)
                        .lineLimit(1)

                    Spacer(minLength: 2)

                    if node.isGroup {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(KKTheme.textTertiary)
                    }
                }
            }
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(isHovered ? KKTheme.glassPlatterHover : Color.clear)
                    .allowsHitTesting(false)
            )
            .contentShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            isHovered = hovering
        }
    }
}

private struct LeaderNodeIconView: View {
    private static let iconCache: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 128
        return cache
    }()

    let node: LeaderNode

    private static func cachedIcon(forPath expanded: String) -> NSImage? {
        let key = expanded as NSString
        if let cached = iconCache.object(forKey: key) {
            return cached
        }
        guard FileManager.default.fileExists(atPath: expanded) else { return nil }
        let icon = NSWorkspace.shared.icon(forFile: expanded)
        iconCache.setObject(icon, forKey: key)
        return icon
    }

    var body: some View {
        if node.isGroup {
            Image(systemName: "folder.fill")
                .font(.system(size: 12.5))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(KKTheme.accent)
        } else if node.actionKind == .application {
            let expanded = (node.value as NSString).expandingTildeInPath
            if let icon = Self.cachedIcon(forPath: expanded) {
                Image(nsImage: icon)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
            } else {
                Image(systemName: node.actionKind.symbolName)
                    .font(.system(size: 12.5))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(KKTheme.textSecondary)
            }
        } else {
            Image(systemName: node.actionKind.symbolName)
                .font(.system(size: 12.5))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(KKTheme.textSecondary)
        }
    }
}
