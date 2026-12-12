import Foundation
import AppKit
import Carbon

/// Global hotkey engine powered by Carbon `RegisterEventHotKey` + `sindresorhus/KeyboardShortcuts` techniques:
/// - Zero global keystroke logging (never uses `CGEventTap`).
/// - `UCKeyTranslate` (`TISCopyCurrentASCIICapableKeyboardLayoutInputSource`) layout-aware key symbol fallback.
/// - `CopySymbolicHotKeys` macOS System Symbolic HotKey conflict detection (Spotlight, Mission Control, Screenshot, etc.)
///   with synthesized `Fn` (`0x20000`) normalization + `NSApp.mainMenu` shortcut conflict detection.
@MainActor
public final class HotkeyManager: ObservableObject {
    public static let shared = HotkeyManager()

    public struct RegisteredEntry {
        public let moduleId: String
        public let action: KKHotkeyAction
        public var binding: HotkeyBinding?
        fileprivate var carbonID: UInt32
        fileprivate var hotKeyRef: EventHotKeyRef?
    }

    @Published public private(set) var entries: [String: RegisteredEntry] = [:]
    @Published public private(set) var isSuspended: Bool = false
    @Published public private(set) var registrationErrors: [String: String] = [:]
    @Published public private(set) var systemConflictWarnings: [String: String] = [:]

    private var clearedActionIds: Set<String> = []
    private var idToActionId: [UInt32: String] = [:]
    private var nextCarbonID: UInt32 = 1
    private nonisolated(unsafe) var activeHotKeyRefs: [UInt32: EventHotKeyRef] = [:]
    private nonisolated(unsafe) var eventHandlerRef: EventHandlerRef?
    private let signature: OSType = 0x4B4B544C // 'KKTL'

    /// Undocumented Carbon `Fn` bit (`1 << 17 = 0x20000`) synthesized by macOS on function/arrow/nav keys in `CopySymbolicHotKeys`.
    private nonisolated static let carbonFunctionModifierMask: Int = 1 << 17
    private nonisolated static let supportedCarbonModifiersMask: UInt32 = UInt32(cmdKey | shiftKey | optionKey | controlKey)

    public init() {
        installCarbonHandler()
    }

    deinit {
        for ref in activeHotKeyRefs.values {
            UnregisterEventHotKey(ref)
        }
        activeHotKeyRefs.removeAll()
        if let ref = eventHandlerRef {
            RemoveEventHandler(ref)
        }
    }

    private func installCarbonHandler() {
        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        let callback: EventHandlerUPP = { _, event, userData -> OSStatus in
            guard let event = event, let userData = userData else {
                return OSStatus(eventNotHandledErr)
            }
            var hotKeyID = EventHotKeyID()
            let status = GetEventParameter(
                event,
                EventParamName(kEventParamDirectObject),
                EventParamType(typeEventHotKeyID),
                nil,
                MemoryLayout<EventHotKeyID>.size,
                nil,
                &hotKeyID
            )
            guard status == noErr else { return status }
            let manager = Unmanaged<HotkeyManager>.fromOpaque(userData).takeUnretainedValue()
            guard hotKeyID.signature == manager.signature else {
                return OSStatus(eventNotHandledErr)
            }
            let id = hotKeyID.id
            if Thread.isMainThread {
                MainActor.assumeIsolated {
                    manager.dispatch(carbonID: id)
                }
            } else {
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        manager.dispatch(carbonID: id)
                    }
                }
            }
            return noErr
        }
        InstallEventHandler(
            GetApplicationEventTarget(),
            callback,
            1,
            &eventType,
            selfPtr,
            &eventHandlerRef
        )
    }

    private func dispatch(carbonID: UInt32) {
        guard !isSuspended,
              let actionId = idToActionId[carbonID],
              let entry = entries[actionId] else { return }
        entry.action.handler()
    }

    /// Temporarily suspends or resumes all active Carbon `EventHotKeyRef` registrations.
    /// While `true`, pressing existing kkTool shortcuts inside the shortcut recorder delivers
    /// local key events for recording/conflict checks instead of firing live actions.
    public func setSuspended(_ suspended: Bool) {
        guard suspended != isSuspended else { return }
        isSuspended = suspended

        let sortedActionIds = entries.keys.sorted()
        if suspended {
            for actionId in sortedActionIds {
                guard var entry = entries[actionId] else { continue }
                if let ref = entry.hotKeyRef {
                    UnregisterEventHotKey(ref)
                    activeHotKeyRefs.removeValue(forKey: entry.carbonID)
                    entry.hotKeyRef = nil
                    entries[actionId] = entry
                }
            }
        } else {
            for actionId in sortedActionIds {
                guard var entry = entries[actionId] else { continue }
                if entry.hotKeyRef == nil,
                   let b = entry.binding,
                   b.keyCode != UInt32.max {
                    let ref = registerCarbonHotKey(
                        binding: b,
                        carbonID: entry.carbonID,
                        actionId: actionId
                    )
                    entry.hotKeyRef = ref
                    if let ref { activeHotKeyRefs[entry.carbonID] = ref }
                    entries[actionId] = entry
                }
            }
        }
    }

    /// Register all hotkey actions belonging to a module, loading overrides from `SettingsStore`.
    public func register(actions: [KKHotkeyAction], forModule moduleId: String, settings: SettingsStore) {
        unregister(moduleId: moduleId)
        let activeSystemHotKeys = Self.systemSymbolicHotKeys()
        for action in actions {
            let carbonID = nextCarbonID
            nextCarbonID &+= 1

            let binding: HotkeyBinding?
            if let override = settings.hotkeys[action.id] {
                if override.keyCode == UInt32.max {
                    binding = nil
                    clearedActionIds.insert(action.id)
                } else {
                    binding = HotkeyBinding(
                        keyCode: override.keyCode,
                        modifiers: override.modifiers & Self.supportedCarbonModifiersMask
                    )
                    clearedActionIds.remove(action.id)
                }
            } else if let kc = action.defaultKeyCode, let mods = action.defaultModifiers {
                binding = HotkeyBinding(keyCode: kc, modifiers: mods & Self.supportedCarbonModifiersMask)
                clearedActionIds.remove(action.id)
            } else {
                binding = nil
                clearedActionIds.remove(action.id)
            }

            var entry = RegisteredEntry(
                moduleId: moduleId,
                action: action,
                binding: binding,
                carbonID: carbonID,
                hotKeyRef: nil
            )
            if let b = binding, b.keyCode != UInt32.max {
                if isSuspended {
                    if let tempRef = registerCarbonHotKey(binding: b, carbonID: carbonID, actionId: action.id) {
                        UnregisterEventHotKey(tempRef)
                    }
                } else {
                    let ref = registerCarbonHotKey(binding: b, carbonID: carbonID, actionId: action.id)
                    entry.hotKeyRef = ref
                    if let ref { activeHotKeyRefs[carbonID] = ref }
                }
                updateSystemConflictWarning(for: b, actionId: action.id, preloadedSystemSet: activeSystemHotKeys)
            } else {
                registrationErrors.removeValue(forKey: action.id)
                systemConflictWarnings.removeValue(forKey: action.id)
            }
            entries[action.id] = entry
            idToActionId[carbonID] = action.id
        }
    }

    /// Unregister all hotkeys associated with a module (called when module stops).
    public func unregister(moduleId: String) {
        let toRemove = entries.values.filter { $0.moduleId == moduleId }
        for entry in toRemove {
            if let ref = entry.hotKeyRef {
                UnregisterEventHotKey(ref)
            }
            activeHotKeyRefs.removeValue(forKey: entry.carbonID)
            idToActionId.removeValue(forKey: entry.carbonID)
            entries.removeValue(forKey: entry.action.id)
            clearedActionIds.remove(entry.action.id)
            registrationErrors.removeValue(forKey: entry.action.id)
            systemConflictWarnings.removeValue(forKey: entry.action.id)
        }
    }

    /// Unregister every hotkey (e.g. on app quit).
    public func unregisterAll() {
        for entry in entries.values {
            if let ref = entry.hotKeyRef {
                UnregisterEventHotKey(ref)
            }
        }
        activeHotKeyRefs.removeAll()
        entries.removeAll()
        idToActionId.removeAll()
        clearedActionIds.removeAll()
        registrationErrors.removeAll()
        systemConflictWarnings.removeAll()
    }

    /// Rebind an action dynamically and persist to `SettingsStore`. Pass `nil` to clear binding.
    public func updateBinding(_ binding: HotkeyBinding?, forActionId actionId: String, settings: SettingsStore) {
        let normalizedBinding: HotkeyBinding?
        if let binding, binding.keyCode != UInt32.max {
            let clean = HotkeyBinding(
                keyCode: binding.keyCode,
                modifiers: binding.modifiers & Self.supportedCarbonModifiersMask
            )
            normalizedBinding = clean
            settings.hotkeys[actionId] = clean
            clearedActionIds.remove(actionId)
        } else {
            normalizedBinding = nil
            // Store sentinel keyCode = UInt32.max to mean explicitly cleared vs default
            settings.hotkeys[actionId] = HotkeyBinding(keyCode: UInt32.max, modifiers: 0)
            clearedActionIds.insert(actionId)
            registrationErrors.removeValue(forKey: actionId)
            systemConflictWarnings.removeValue(forKey: actionId)
        }

        guard var entry = entries[actionId] else { return }
        if let oldRef = entry.hotKeyRef {
            UnregisterEventHotKey(oldRef)
            activeHotKeyRefs.removeValue(forKey: entry.carbonID)
            entry.hotKeyRef = nil
        }
        if let b = normalizedBinding {
            entry.binding = b
            if isSuspended {
                if let tempRef = registerCarbonHotKey(binding: b, carbonID: entry.carbonID, actionId: actionId) {
                    UnregisterEventHotKey(tempRef)
                }
            } else {
                let ref = registerCarbonHotKey(binding: b, carbonID: entry.carbonID, actionId: actionId)
                entry.hotKeyRef = ref
                if let ref { activeHotKeyRefs[entry.carbonID] = ref }
            }
            updateSystemConflictWarning(for: b, actionId: actionId, preloadedSystemSet: nil)
        } else {
            entry.binding = nil
            registrationErrors.removeValue(forKey: actionId)
            systemConflictWarnings.removeValue(forKey: actionId)
        }
        entries[actionId] = entry
    }

    /// Reset a single action back to its default hotkey.
    public func resetToDefault(forActionId actionId: String, settings: SettingsStore) {
        settings.hotkeys.removeValue(forKey: actionId)
        clearedActionIds.remove(actionId)
        registrationErrors.removeValue(forKey: actionId)
        systemConflictWarnings.removeValue(forKey: actionId)

        guard var entry = entries[actionId] else { return }
        if let oldRef = entry.hotKeyRef {
            UnregisterEventHotKey(oldRef)
            activeHotKeyRefs.removeValue(forKey: entry.carbonID)
            entry.hotKeyRef = nil
        }
        if let kc = entry.action.defaultKeyCode, let mods = entry.action.defaultModifiers {
            let def = HotkeyBinding(keyCode: kc, modifiers: mods & Self.supportedCarbonModifiersMask)
            entry.binding = def
            if isSuspended {
                if let tempRef = registerCarbonHotKey(binding: def, carbonID: entry.carbonID, actionId: actionId) {
                    UnregisterEventHotKey(tempRef)
                }
            } else {
                let ref = registerCarbonHotKey(binding: def, carbonID: entry.carbonID, actionId: actionId)
                entry.hotKeyRef = ref
                if let ref { activeHotKeyRefs[entry.carbonID] = ref }
            }
            updateSystemConflictWarning(for: def, actionId: actionId, preloadedSystemSet: nil)
        } else {
            entry.binding = nil
        }
        entries[actionId] = entry
    }

    /// Current effective binding for an action (nil if unassigned/cleared).
    public func binding(forActionId actionId: String) -> HotkeyBinding? {
        guard let b = entries[actionId]?.binding, b.keyCode != UInt32.max else { return nil }
        return b
    }

    /// Returns `true` when the user explicitly cleared this action's shortcut (`keyCode == UInt32.max`)
    /// so UI tabs display `"未设置"` instead of falling back to hardcoded default keycaps.
    public func isExplicitlyCleared(actionId: String) -> Bool {
        if entries[actionId] != nil {
            return clearedActionIds.contains(actionId)
        }
        if let saved = SettingsStore.shared.hotkeys[actionId], saved.keyCode == UInt32.max {
            return true
        }
        return false
    }

    /// Returns a human-readable registration error if Carbon `RegisterEventHotKey` failed
    /// (e.g. shortcut already claimed exclusively by another app).
    public func registrationError(forActionId actionId: String) -> String? {
        registrationErrors[actionId]
    }

    /// Returns a human-readable warning if `CopySymbolicHotKeys` reports that macOS itself reserves this shortcut
    /// (even when `RegisterEventHotKey` returned `noErr`, such as `⌘Space` Spotlight, `⌃↑` Mission Control, `⌘⇧4` Screenshot).
    public func systemConflictWarning(forActionId actionId: String) -> String? {
        systemConflictWarnings[actionId]
    }

    /// Returns a conflicting `KKHotkeyAction` if another registered action uses the same shortcut.
    public func conflict(for binding: HotkeyBinding, excludingActionId: String) -> KKHotkeyAction? {
        guard binding.keyCode != UInt32.max else { return nil }
        let clean = HotkeyBinding(
            keyCode: binding.keyCode,
            modifiers: binding.modifiers & Self.supportedCarbonModifiersMask
        )
        for (id, entry) in entries where id != excludingActionId {
            if let existing = entry.binding, existing.keyCode != UInt32.max, existing == clean {
                return entry.action
            }
        }
        return nil
    }

    /// Sorted list of all currently registered actions for UI display.
    public func allActions() -> [RegisteredEntry] {
        entries.values.sorted { lhs, rhs in
            if lhs.moduleId != rhs.moduleId { return lhs.moduleId < rhs.moduleId }
            return lhs.action.id < rhs.action.id
        }
    }

    private func registerCarbonHotKey(binding: HotkeyBinding, carbonID: UInt32, actionId: String) -> EventHotKeyRef? {
        guard binding.keyCode != UInt32.max else {
            registrationErrors.removeValue(forKey: actionId)
            return nil
        }
        var ref: EventHotKeyRef?
        let hotKeyID = EventHotKeyID(signature: signature, id: carbonID)
        let status = RegisterEventHotKey(
            binding.keyCode,
            binding.modifiers & Self.supportedCarbonModifiersMask,
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &ref
        )
        if status != noErr {
            let formatted = Self.format(binding: binding)
            let errMsg: String
            if status == OSStatus(eventHotKeyExistsErr) {
                errMsg = "快捷键 \(formatted) 已被系统或其他应用（如 Spotlight / Raycast）占用"
            } else {
                errMsg = "快捷键 \(formatted) 系统注册失败（错误码 \(status)）"
            }
            registrationErrors[actionId] = errMsg
            fputs("[kkTool][HotkeyManager] Failed to register hotkey \(formatted): OSStatus \(status)\n", stderr)
            return nil
        }
        registrationErrors.removeValue(forKey: actionId)
        return ref
    }

    private func updateSystemConflictWarning(
        for binding: HotkeyBinding,
        actionId: String,
        preloadedSystemSet: Set<HotkeyBinding>?
    ) {
        if let desc = Self.systemShortcutDescription(for: binding, preloadedSystemSet: preloadedSystemSet) {
            let formatted = Self.format(binding: binding)
            systemConflictWarnings[actionId] = "快捷键 \(formatted) 已被「\(desc)」占用，可能被 macOS 优先拦截"
        } else {
            systemConflictWarnings.removeValue(forKey: actionId)
        }
    }

    // MARK: - System Symbolic HotKeys & MainMenu Conflict Checks (`sindresorhus/KeyboardShortcuts`)

    /// Keys whose macOS symbolic hotkey / raw event representations intrinsically carry the synthesized `Fn` bit (`0x20000`).
    /// Absorbed from `KeyboardShortcuts/Key.swift` (`keysWithSynthesizedFunctionModifier`).
    public nonisolated static func hasSynthesizedFunctionModifier(_ keyCode: UInt32) -> Bool {
        if isFunctionKey(keyCode) { return true }
        switch Int(keyCode) {
        case kVK_Help,
             kVK_ForwardDelete,
             kVK_ANSI_KeypadClear,
             kVK_Home,
             kVK_End,
             kVK_PageUp,
             kVK_PageDown,
             kVK_UpArrow,
             kVK_RightArrow,
             kVK_DownArrow,
             kVK_LeftArrow:
            return true
        default:
            return false
        }
    }

    /// Queries Carbon `CopySymbolicHotKeys` for all currently **enabled** macOS system keyboard shortcuts,
    /// normalizing synthesized `Fn` modifiers (`0x20000`) on function and navigation keys.
    public nonisolated static func systemSymbolicHotKeys() -> Set<HotkeyBinding> {
        var shortcutsUnmanaged: Unmanaged<CFArray>?
        guard CopySymbolicHotKeys(&shortcutsUnmanaged) == noErr,
              let shortcuts = shortcutsUnmanaged?.takeRetainedValue() as? [[String: Any]] else {
            return []
        }

        var result = Set<HotkeyBinding>()
        result.reserveCapacity(shortcuts.count)

        for entry in shortcuts {
            guard (entry[kHISymbolicHotKeyEnabled as String] as? Bool) == true,
                  let rawKeyCode = entry[kHISymbolicHotKeyCode as String] as? Int,
                  rawKeyCode >= 0,
                  rawKeyCode != 0xFFFF,
                  let rawModifiers = entry[kHISymbolicHotKeyModifiers as String] as? Int else {
                continue
            }

            let keyCode = UInt32(rawKeyCode)
            let hasFnBit = (rawModifiers & carbonFunctionModifierMask) != 0
            if hasFnBit && !hasSynthesizedFunctionModifier(keyCode) {
                // Ordinary key requiring physical Fn (e.g. Fn+Q Quick Note / Fn+E Emoji) does not collide with non-Fn hotkeys
                continue
            }

            let cleanModifiers = UInt32(rawModifiers) & supportedCarbonModifiersMask
            // Per KeyboardShortcuts (`Shortcut.isTakenBySystem`), bare F12 is intentionally not treated as taken
            if Int(keyCode) == kVK_F12 && cleanModifiers == 0 {
                continue
            }
            result.insert(HotkeyBinding(keyCode: keyCode, modifiers: cleanModifiers))
        }
        return result
    }

    /// Returns `true` if `binding` is currently enabled in macOS System Settings › Keyboard › Keyboard Shortcuts.
    public nonisolated static func isTakenBySystem(_ binding: HotkeyBinding) -> Bool {
        guard binding.keyCode != UInt32.max else { return false }
        let clean = HotkeyBinding(
            keyCode: binding.keyCode,
            modifiers: binding.modifiers & supportedCarbonModifiersMask
        )
        if Int(clean.keyCode) == kVK_F12 && clean.modifiers == 0 {
            return false
        }
        return systemSymbolicHotKeys().contains(clean)
    }

    /// Returns the human-readable macOS feature name if `binding` conflicts with an enabled system symbolic hotkey.
    public nonisolated static func systemShortcutDescription(
        for binding: HotkeyBinding,
        preloadedSystemSet: Set<HotkeyBinding>? = nil
    ) -> String? {
        guard binding.keyCode != UInt32.max else { return nil }
        let clean = HotkeyBinding(
            keyCode: binding.keyCode,
            modifiers: binding.modifiers & supportedCarbonModifiersMask
        )
        if Int(clean.keyCode) == kVK_F12 && clean.modifiers == 0 {
            return nil
        }
        let systemSet = preloadedSystemSet ?? systemSymbolicHotKeys()
        guard systemSet.contains(clean) else { return nil }

        let kc = Int(clean.keyCode)
        let mods = clean.modifiers
        let cmd = UInt32(cmdKey)
        let shift = UInt32(shiftKey)
        let opt = UInt32(optionKey)
        let ctrl = UInt32(controlKey)

        if kc == kVK_Space && mods == cmd { return "Spotlight 搜索" }
        if kc == kVK_Space && mods == (cmd | opt) { return "访达 Spotlight 搜索窗口" }
        if kc == kVK_Space && (mods == ctrl || mods == (ctrl | opt)) { return "macOS 输入法切换" }
        if kc == kVK_UpArrow && mods == ctrl { return "调度中心 (Mission Control)" }
        if kc == kVK_DownArrow && mods == ctrl { return "应用程序窗口 (App Exposé)" }
        if (kc == kVK_LeftArrow || kc == kVK_RightArrow) && mods == ctrl { return "macOS 桌面空间切换" }
        if (kc == kVK_ANSI_3 || kc == kVK_ANSI_4 || kc == kVK_ANSI_5) && (mods & (cmd | shift)) == (cmd | shift) {
            return "macOS 系统截屏"
        }
        if kc == kVK_ANSI_Q && mods == (ctrl | cmd) { return "macOS 锁定屏幕" }
        if kc == kVK_Escape && mods == (opt | cmd) { return "macOS 强制退出窗口" }
        if kc == kVK_ANSI_Grave && mods == cmd { return "同应用窗口切换" }
        if kc == kVK_ANSI_H && mods == cmd { return "隐藏当前应用" }
        return "macOS 系统快捷键"
    }

    /// Walks `NSApp.mainMenu` recursively (absorbed from `KeyboardShortcuts` `menuItemWithMatchingShortcut`)
    /// to detect conflicts with standard app menu items (`⌘Q`, `⌘W`, `⌘M`, `⌘C`, `⌘V`, etc.).
    public static func mainMenuConflictTitle(for binding: HotkeyBinding) -> String? {
        guard binding.keyCode != UInt32.max, let mainMenu = NSApp.mainMenu else { return nil }
        guard let targetEquiv = menuItemKeyEquivalent(for: binding.keyCode)?.lowercased(),
              !targetEquiv.isEmpty else {
            return nil
        }
        let targetFlags = cocoaModifierFlags(fromCarbon: binding.modifiers)
        return findMatchingMenuItem(in: mainMenu, keyEquivalentLower: targetEquiv, modifiers: targetFlags)?.title
    }

    private static func findMatchingMenuItem(
        in menu: NSMenu,
        keyEquivalentLower: String,
        modifiers: NSEvent.ModifierFlags
    ) -> NSMenuItem? {
        for item in menu.items {
            var itemKey = item.keyEquivalent
            var itemMods = item.keyEquivalentModifierMask.intersection([.command, .shift, .option, .control])
            if !itemKey.isEmpty {
                if itemKey.lowercased() != itemKey {
                    itemKey = itemKey.lowercased()
                    itemMods.insert(.shift)
                }
                if itemKey == keyEquivalentLower && itemMods == modifiers {
                    return item
                }
            }
            if let sub = item.submenu,
               let match = findMatchingMenuItem(in: sub, keyEquivalentLower: keyEquivalentLower, modifiers: modifiers) {
                return match
            }
        }
        return nil
    }

    private static func menuItemKeyEquivalent(for keyCode: UInt32) -> String? {
        switch Int(keyCode) {
        case kVK_Return: return "\r"
        case kVK_Tab: return "\t"
        case kVK_Space: return " "
        case kVK_Delete: return "\u{0008}"
        case kVK_ForwardDelete: return "\u{007F}"
        case kVK_Escape: return "\u{001B}"
        default:
            if isSpecialNonLayoutKey(keyCode) { return nil }
            if let translated = translateKeyViaUCKeyLayout(keyCode) {
                return translated.lowercased()
            }
            return ansiCharacterFallback(for: keyCode)?.lowercased()
        }
    }

    // MARK: - Formatting, Modifier Symbols & `UCKeyTranslate` Helpers

    /// Normalizes `NSEvent.ModifierFlags` into Carbon modifiers, stripping `.capsLock`, `.numericPad`, and `.function`
    /// just like `KeyboardShortcuts` (`NSEvent.modifiers`).
    public nonisolated static func carbonModifiers(from flags: NSEvent.ModifierFlags) -> UInt32 {
        let clean = flags
            .intersection(.deviceIndependentFlagsMask)
            .subtracting([.capsLock, .numericPad, .function])
        var mask: UInt32 = 0
        if clean.contains(.command) { mask |= UInt32(cmdKey) }
        if clean.contains(.shift)   { mask |= UInt32(shiftKey) }
        if clean.contains(.option)  { mask |= UInt32(optionKey) }
        if clean.contains(.control) { mask |= UInt32(controlKey) }
        return mask
    }

    public nonisolated static func cocoaModifierFlags(fromCarbon carbon: UInt32) -> NSEvent.ModifierFlags {
        var flags: NSEvent.ModifierFlags = []
        if (carbon & UInt32(controlKey)) != 0 { flags.insert(.control) }
        if (carbon & UInt32(optionKey))  != 0 { flags.insert(.option) }
        if (carbon & UInt32(shiftKey))   != 0 { flags.insert(.shift) }
        if (carbon & UInt32(cmdKey))     != 0 { flags.insert(.command) }
        return flags
    }

    /// Formats Carbon modifier mask into standard Apple symbolic order (`⌃⌥⇧⌘`), used for live recorder preview (`⌘⇧…`).
    public nonisolated static func formatModifiers(_ modifiers: UInt32) -> String {
        var out = ""
        if (modifiers & UInt32(controlKey)) != 0 { out += "⌃" }
        if (modifiers & UInt32(optionKey))  != 0 { out += "⌥" }
        if (modifiers & UInt32(shiftKey))   != 0 { out += "⇧" }
        if (modifiers & UInt32(cmdKey))     != 0 { out += "⌘" }
        return out
    }

    public nonisolated static func isFunctionKey(_ keyCode: UInt32) -> Bool {
        switch Int(keyCode) {
        case kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6,
             kVK_F7, kVK_F8, kVK_F9, kVK_F10, kVK_F11, kVK_F12,
             kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18,
             kVK_F19, kVK_F20:
            return true
        default:
            return false
        }
    }

    public nonisolated static func format(binding: HotkeyBinding) -> String {
        guard binding.keyCode != UInt32.max else { return "未设置" }
        return format(keyCode: binding.keyCode, modifiers: binding.modifiers)
    }

    public nonisolated static func format(keyCode: UInt32, modifiers: UInt32) -> String {
        guard keyCode != UInt32.max else { return "未设置" }
        return formatModifiers(modifiers) + keyName(for: keyCode)
    }

    /// Translates a virtual key code into its display symbol on the user's current ASCII-capable keyboard layout
    /// using Carbon `TISCopyCurrentASCIICapableKeyboardLayoutInputSource` + `UCKeyTranslate`
    /// (absorbed from `sindresorhus/KeyboardShortcuts` `Shortcut.keyToCharacter()`).
    /// - Important: `TISGetInputSourceProperty` is main-thread-affine (`@MainActor`).
    public static func translateKeyViaUCKeyLayout(_ keyCode: UInt32) -> String? {
        guard keyCode <= UInt32(UInt16.max),
              !isSpecialNonLayoutKey(keyCode),
              let source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
              let layoutDataPtr = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else {
            return nil
        }

        let layoutData = unsafeBitCast(layoutDataPtr, to: CFData.self)
        guard let bytePtr = CFDataGetBytePtr(layoutData) else { return nil }
        let keyLayout = UnsafeRawPointer(bytePtr).assumingMemoryBound(to: UCKeyboardLayout.self)

        var deadKeyState: UInt32 = 0
        let maxLength = 4
        var actualLength = 0
        var chars = [UniChar](repeating: 0, count: maxLength)

        let error = UCKeyTranslate(
            keyLayout,
            UInt16(keyCode),
            UInt16(kUCKeyActionDisplay),
            0,
            UInt32(LMGetKbdType()),
            OptionBits(kUCKeyTranslateNoDeadKeysBit),
            &deadKeyState,
            maxLength,
            &actualLength,
            &chars
        )
        guard error == noErr, actualLength > 0 else { return nil }

        let raw = String(utf16CodeUnits: chars, count: actualLength)
            .trimmingCharacters(in: .controlCharacters)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return nil }
        return raw.uppercased()
    }

    public nonisolated static func keyName(for keyCode: UInt32) -> String {
        if let special = specialKeyName(for: keyCode) {
            return special
        }
        // `TISGetInputSourceProperty` must only execute on the main thread
        if Thread.isMainThread {
            if let translated = MainActor.assumeIsolated({ translateKeyViaUCKeyLayout(keyCode) }) {
                return translated
            }
        }
        if let ansi = ansiCharacterFallback(for: keyCode) {
            return ansi
        }
        return "Key(\(keyCode))"
    }

    private nonisolated static func isSpecialNonLayoutKey(_ keyCode: UInt32) -> Bool {
        specialKeyName(for: keyCode) != nil
    }

    private nonisolated static func specialKeyName(for keyCode: UInt32) -> String? {
        switch Int(keyCode) {
        case kVK_ISO_Section: return "§"
        case kVK_Return: return "↩"
        case kVK_Tab: return "⇥"
        case kVK_Space: return "Space"
        case kVK_Delete: return "⌫"
        case kVK_ForwardDelete: return "⌦"
        case kVK_Escape: return "⎋"
        case kVK_LeftArrow: return "←"
        case kVK_RightArrow: return "→"
        case kVK_UpArrow: return "↑"
        case kVK_DownArrow: return "↓"
        case kVK_Home: return "↖"
        case kVK_End: return "↘"
        case kVK_PageUp: return "⇞"
        case kVK_PageDown: return "⇟"
        case kVK_Help: return "Help"
        case kVK_F1: return "F1"
        case kVK_F2: return "F2"
        case kVK_F3: return "F3"
        case kVK_F4: return "F4"
        case kVK_F5: return "F5"
        case kVK_F6: return "F6"
        case kVK_F7: return "F7"
        case kVK_F8: return "F8"
        case kVK_F9: return "F9"
        case kVK_F10: return "F10"
        case kVK_F11: return "F11"
        case kVK_F12: return "F12"
        case kVK_F13: return "F13"
        case kVK_F14: return "F14"
        case kVK_F15: return "F15"
        case kVK_F16: return "F16"
        case kVK_F17: return "F17"
        case kVK_F18: return "F18"
        case kVK_F19: return "F19"
        case kVK_F20: return "F20"
        case kVK_ANSI_Keypad0: return "KP0"
        case kVK_ANSI_Keypad1: return "KP1"
        case kVK_ANSI_Keypad2: return "KP2"
        case kVK_ANSI_Keypad3: return "KP3"
        case kVK_ANSI_Keypad4: return "KP4"
        case kVK_ANSI_Keypad5: return "KP5"
        case kVK_ANSI_Keypad6: return "KP6"
        case kVK_ANSI_Keypad7: return "KP7"
        case kVK_ANSI_Keypad8: return "KP8"
        case kVK_ANSI_Keypad9: return "KP9"
        case kVK_ANSI_KeypadDecimal: return "KP."
        case kVK_ANSI_KeypadMultiply: return "KP*"
        case kVK_ANSI_KeypadPlus: return "KP+"
        case kVK_ANSI_KeypadClear: return "⌧"
        case kVK_ANSI_KeypadDivide: return "KP/"
        case kVK_ANSI_KeypadEnter: return "KP↩"
        case kVK_ANSI_KeypadMinus: return "KP-"
        case kVK_ANSI_KeypadEquals: return "KP="
        case kVK_JIS_Yen: return "¥"
        case kVK_JIS_Underscore: return "_"
        case kVK_JIS_KeypadComma: return "KP,"
        default: return nil
        }
    }

    private nonisolated static func ansiCharacterFallback(for keyCode: UInt32) -> String? {
        switch Int(keyCode) {
        case kVK_ANSI_A: return "A"
        case kVK_ANSI_B: return "B"
        case kVK_ANSI_C: return "C"
        case kVK_ANSI_D: return "D"
        case kVK_ANSI_E: return "E"
        case kVK_ANSI_F: return "F"
        case kVK_ANSI_G: return "G"
        case kVK_ANSI_H: return "H"
        case kVK_ANSI_I: return "I"
        case kVK_ANSI_J: return "J"
        case kVK_ANSI_K: return "K"
        case kVK_ANSI_L: return "L"
        case kVK_ANSI_M: return "M"
        case kVK_ANSI_N: return "N"
        case kVK_ANSI_O: return "O"
        case kVK_ANSI_P: return "P"
        case kVK_ANSI_Q: return "Q"
        case kVK_ANSI_R: return "R"
        case kVK_ANSI_S: return "S"
        case kVK_ANSI_T: return "T"
        case kVK_ANSI_U: return "U"
        case kVK_ANSI_V: return "V"
        case kVK_ANSI_W: return "W"
        case kVK_ANSI_X: return "X"
        case kVK_ANSI_Y: return "Y"
        case kVK_ANSI_Z: return "Z"
        case kVK_ANSI_0: return "0"
        case kVK_ANSI_1: return "1"
        case kVK_ANSI_2: return "2"
        case kVK_ANSI_3: return "3"
        case kVK_ANSI_4: return "4"
        case kVK_ANSI_5: return "5"
        case kVK_ANSI_6: return "6"
        case kVK_ANSI_7: return "7"
        case kVK_ANSI_8: return "8"
        case kVK_ANSI_9: return "9"
        case kVK_ANSI_Minus: return "-"
        case kVK_ANSI_Equal: return "="
        case kVK_ANSI_LeftBracket: return "["
        case kVK_ANSI_RightBracket: return "]"
        case kVK_ANSI_Backslash: return "\\"
        case kVK_ANSI_Semicolon: return ";"
        case kVK_ANSI_Quote: return "'"
        case kVK_ANSI_Comma: return ","
        case kVK_ANSI_Period: return "."
        case kVK_ANSI_Slash: return "/"
        case kVK_ANSI_Grave: return "`"
        default: return nil
        }
    }
}
