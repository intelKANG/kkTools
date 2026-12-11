import Foundation
import Carbon

/// Canonical identifiers for all 13 kkTools modules.
public enum KKModuleID {
    public static let usage = "usage"
    public static let wol = "wol"
    public static let caffeinate = "caffeinate"
    public static let netports = "netports"
    public static let windowsnap = "windowsnap"
    public static let clipboard = "clipboard"
    public static let capture = "capture"
    public static let thermal = "thermal"
    public static let finder = "finder"
    public static let standlock = "standlock"
    public static let wallpaper = "wallpaper"
    public static let menubarHider = "menubar_hider"
    public static let quickShortcuts = "quick_shortcuts"

    public static let all: [String] = [
        usage, wol, caffeinate, netports, windowsnap,
        clipboard, capture, thermal, finder,
        standlock, wallpaper, menubarHider, quickShortcuts
    ]

    /// Legacy v1.0 module IDs used to migrate existing configs cleanly without re-enabling user-disabled modules.
    public static let legacyV1All: Set<String> = [
        usage, wol, caffeinate, netports, windowsnap,
        clipboard, capture, thermal, finder
    ]
}

/// Carbon modifier masks for global hotkeys (avoids importing Carbon everywhere).
public enum KKModifiers {
    public static let command: UInt32 = UInt32(cmdKey)      // 256
    public static let shift: UInt32   = UInt32(shiftKey)    // 512
    public static let option: UInt32  = UInt32(optionKey)   // 2048
    public static let control: UInt32 = UInt32(controlKey)  // 4096
}

/// Common ANSI virtual key codes for default hotkey definitions.
public enum KKKeyCode {
    public static let a: UInt32 = UInt32(kVK_ANSI_A)
    public static let c: UInt32 = UInt32(kVK_ANSI_C)
    public static let k: UInt32 = UInt32(kVK_ANSI_K)
    public static let n: UInt32 = UInt32(kVK_ANSI_N)
    public static let o: UInt32 = UInt32(kVK_ANSI_O)
    public static let q: UInt32 = UInt32(kVK_ANSI_Q)
    public static let v: UInt32 = UInt32(kVK_ANSI_V)
    public static let w: UInt32 = UInt32(kVK_ANSI_W)
    public static let leftArrow: UInt32 = UInt32(kVK_LeftArrow)
    public static let rightArrow: UInt32 = UInt32(kVK_RightArrow)
    public static let upArrow: UInt32 = UInt32(kVK_UpArrow)
    public static let downArrow: UInt32 = UInt32(kVK_DownArrow)
    public static let returnKey: UInt32 = UInt32(kVK_Return)
    public static let space: UInt32 = UInt32(kVK_Space)
}

/// Standardized error type for kkTool modules and MCP handlers.
public struct KKError: LocalizedError, Sendable {
    public let code: Int
    public let message: String

    public init(_ message: String, code: Int = -32000) {
        self.code = code
        self.message = message
    }

    public var errorDescription: String? { message }
}

/// A global hotkey action exposed by a `KKModule`.
public struct KKHotkeyAction {
    public let id: String
    public let title: String
    public let defaultKeyCode: UInt32?
    public let defaultModifiers: UInt32?
    public let handler: () -> Void

    public init(
        id: String,
        title: String,
        defaultKeyCode: UInt32? = nil,
        defaultModifiers: UInt32? = nil,
        handler: @escaping () -> Void
    ) {
        self.id = id
        self.title = title
        self.defaultKeyCode = defaultKeyCode
        self.defaultModifiers = defaultModifiers
        self.handler = handler
    }
}

/// An MCP tool exposed by a `KKModule`.
public struct KKMCPTool {
    public let name: String
    public let description: String
    public let inputSchema: [String: Any]
    public let isWriteOperation: Bool
    public let handler: ([String: Any]) async throws -> Any

    public init(
        name: String,
        description: String,
        inputSchema: [String: Any],
        isWriteOperation: Bool = false,
        handler: @escaping ([String: Any]) async throws -> Any
    ) {
        self.name = name
        self.description = description
        self.inputSchema = inputSchema
        self.isWriteOperation = isWriteOperation
        self.handler = handler
    }
}

/// Core protocol every kkTool feature module conforms to.
/// Disabling a module MUST stop all timers, observers, and background listeners.
public protocol KKModule: AnyObject {
    var id: String { get }
    var name: String { get }
    var icon: String { get }
    var isRunning: Bool { get }

    func start()
    func stop()

    var hotkeyActions: [KKHotkeyAction] { get }
    var mcpTools: [KKMCPTool] { get }

    func handleURL(_ url: URL) -> Bool
}

public extension KKModule {
    var hotkeyActions: [KKHotkeyAction] { [] }
    var mcpTools: [KKMCPTool] { [] }
    func handleURL(_ url: URL) -> Bool { false }
}
