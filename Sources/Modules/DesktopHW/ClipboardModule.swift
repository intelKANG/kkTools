import Foundation
import AppKit
import Carbon
import CryptoKit
import Combine
import ImageIO
import UniformTypeIdentifiers

// MARK: - Notifications

public extension Notification.Name {
    static let kkClipboardTogglePanel = Notification.Name("com.kang.kktool.clipboard.togglePanel")
    static let kkClipboardHidePanel = Notification.Name("com.kang.kktool.clipboard.hidePanel")
    static let kkShowHUD = Notification.Name("com.kang.kktool.ui.showHUD")
}

// MARK: - Models

public enum ClipboardContentType: String, Codable, CaseIterable, Sendable {
    case text
    case image
    case file

    public var displayName: String {
        switch self {
        case .text: return "文本"
        case .image: return "图片"
        case .file: return "文件"
        }
    }
}

public struct ClipboardItem: Identifiable, Hashable, Codable, Sendable {
    public let id: Int64
    public let contentType: ClipboardContentType
    public let textContent: String
    public let imagePath: String?
    public let filePaths: [String]
    public let sourceApp: String
    public let createdAt: Date
    public let isPinned: Bool
    public let snippetTitle: String?
    public let hash: String

    public init(
        id: Int64,
        contentType: ClipboardContentType,
        textContent: String,
        imagePath: String?,
        filePaths: [String],
        sourceApp: String,
        createdAt: Date,
        isPinned: Bool,
        snippetTitle: String?,
        hash: String
    ) {
        self.id = id
        self.contentType = contentType
        self.textContent = textContent
        self.imagePath = imagePath
        self.filePaths = filePaths
        self.sourceApp = sourceApp
        self.createdAt = createdAt
        self.isPinned = isPinned
        self.snippetTitle = snippetTitle
        self.hash = hash
    }

    public var thumbnailPath: String? {
        guard let imagePath else { return nil }
        let url = URL(fileURLWithPath: imagePath)
        let base = url.deletingPathExtension().lastPathComponent
        let thumb = url.deletingLastPathComponent().appendingPathComponent("\(base)_thumb.png").path
        return FileManager.default.fileExists(atPath: thumb) ? thumb : imagePath
    }

    public var previewText: String {
        if let title = snippetTitle, !title.isEmpty {
            return title
        }
        switch contentType {
        case .text:
            return textContent.trimmingCharacters(in: .whitespacesAndNewlines)
        case .image:
            return textContent.isEmpty ? "图片" : textContent
        case .file:
            if filePaths.count == 1, let first = filePaths.first {
                return URL(fileURLWithPath: first).lastPathComponent
            }
            return filePaths.isEmpty ? textContent : "\(filePaths.count) 个文件"
        }
    }

    /// Parses `#RGB`, `#RRGGBB`, or `#RRGGBBAA` hex color strings for Maccy-style color swatch preview.
    public var parsedHexColor: NSColor? {
        guard contentType == .text else { return nil }
        let trimmed = textContent.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("#") else { return nil }
        let hex = String(trimmed.dropFirst())
        guard hex.count == 6 || hex.count == 8 || hex.count == 3 else { return nil }
        guard hex.allSatisfy(\.isHexDigit) else { return nil }

        let normalized: String
        if hex.count == 3 {
            normalized = hex.map { "\($0)\($0)" }.joined() + "FF"
        } else if hex.count == 6 {
            normalized = hex + "FF"
        } else {
            normalized = hex
        }
        guard let value = UInt64(normalized, radix: 16) else { return nil }
        let r = CGFloat((value >> 24) & 0xFF) / 255.0
        let g = CGFloat((value >> 16) & 0xFF) / 255.0
        let b = CGFloat((value >> 8) & 0xFF) / 255.0
        let a = CGFloat(value & 0xFF) / 255.0
        return NSColor(srgbRed: r, green: g, blue: b, alpha: a)
    }

    public func toDictionary() -> [String: Any] {
        var dict: [String: Any] = [
            "id": id,
            "content_type": contentType.rawValue,
            "text_content": textContent,
            "source_app": sourceApp,
            "created_ts": createdAt.timeIntervalSince1970,
            "is_pinned": isPinned,
            "hash": hash
        ]
        if let imagePath { dict["image_path"] = imagePath }
        if !filePaths.isEmpty { dict["file_paths"] = filePaths }
        if let snippetTitle, !snippetTitle.isEmpty { dict["snippet_title"] = snippetTitle }
        return dict
    }
}

// MARK: - ClipboardModule (Integrated with p0deje/Maccy MIT Engine)

@MainActor
public final class ClipboardModule: ObservableObject, @preconcurrency KKModule {
    public let id: String = KKModuleID.clipboard
    public let name: String = "剪贴板与片段"
    public let icon: String = "doc.on.clipboard"

    @Published public private(set) var isRunning: Bool = false
    @Published public private(set) var recentItems: [ClipboardItem] = []
    @Published public private(set) var pinnedItems: [ClipboardItem] = []
    @Published public private(set) var totalCount: Int = 0

    /// Optional callback for UI to toggle the floating Clipboard Spotlight panel.
    public var onTogglePanel: (() -> Void)?
    /// Optional callback for UI to hide the floating Clipboard panel before pasting.
    public var onHidePanel: (() -> Void)?

    /// Complete dynamic ignore list absorbed from `p0deje/Maccy` (`Clipboard.swift` + `Defaults.Keys+Names.swift`).
    /// Covers nspasteboard.org standard markers plus 1Password, TextExpander/TypeIt4Me, LaunchBar/Butler, Pasteboard Generator, and KeeWeb.
    public nonisolated static let concealedPasteboardTypes: Set<String> = [
        "org.nspasteboard.ConcealedType",
        "org.nspasteboard.TransientType",
        "org.nspasteboard.AutoGeneratedType",
        "com.agilebits.onepassword",
        "com.agilebits.onepassword.concealed",
        "com.typeit4me.clipping",
        "de.petermaurer.TransientPasteboardType",
        "Pasteboard generator type",
        "net.antelle.keeweb"
    ]

    /// Unpersistable giant/ephemeral pasteboard types from `p0deje/Maccy` (tens of MBs of WebArchive dumps & Word link markers).
    public nonisolated static let unpersistablePasteboardTypes: Set<String> = [
        "com.apple.webarchive",
        "Apple Web Archive pasteboard type"
    ]

    public nonisolated static let universalClipboardPasteboardType = NSPasteboard.PasteboardType("com.apple.is-remote-clipboard")
    public nonisolated static let fromKKToolPasteboardType = NSPasteboard.PasteboardType("com.kang.kktool.fromClipboard")
    public nonisolated static let sourcePasteboardType = NSPasteboard.PasteboardType("org.nspasteboard.source")

    private nonisolated static let heicPasteboardType = NSPasteboard.PasteboardType("public.heic")
    private nonisolated static let jpegPasteboardType = NSPasteboard.PasteboardType("public.jpeg")
    private nonisolated static let microsoftObjectLinkType = NSPasteboard.PasteboardType("com.microsoft.ObjectLink")
    private nonisolated static let microsoftLinkSourceType = NSPasteboard.PasteboardType("com.microsoft.Link-Source")
    private nonisolated static let maxRichSidecarBytes = 512 * 1024 // 512 KB cap to keep disk/pasteboard lean
    private nonisolated static let maxImageIngestBytes = 20 * 1024 * 1024 // 20 MB cap to prevent OOM/freezes
    private nonisolated static let maxTextIngestBytes = 2 * 1024 * 1024 // 2 MB cap to prevent DB/UI stalls
    private nonisolated static let maxHTMLParseBytes = 4 * 1024 * 1024 // 4 MB cap for raw HTML/RTF extraction

    private nonisolated static let htmlScriptStyleRegex = try? NSRegularExpression(
        pattern: "<(script|style)\\b[^>]*>.*?</\\1>",
        options: [.caseInsensitive, .dotMatchesLineSeparators]
    )
    private nonisolated static let htmlCommentRegex = try? NSRegularExpression(
        pattern: "<!--.*?-->",
        options: [.dotMatchesLineSeparators]
    )
    private nonisolated static let htmlBlockBreakRegex = try? NSRegularExpression(
        pattern: "<br\\s*/?>|</(?:p|div|li|tr|h[1-6])>",
        options: [.caseInsensitive]
    )
    private nonisolated static let htmlTagRegex = try? NSRegularExpression(
        pattern: "<[^>]+>",
        options: [.dotMatchesLineSeparators]
    )

    /// Event flags used by `p0deje/Maccy` (`CGEventFlags.maskCommand | 0x000008` NX_DEVICELCMDKEYMASK),
    /// explicitly stripping residual `.maskShift` / `.maskAlternate` / `.maskControl` from `⌘⇧V`.
    public nonisolated static let pasteCommandEventFlags = CGEventFlags(
        rawValue: CGEventFlags.maskCommand.rawValue | 0x000008
    )

    private let db: Database
    private let imagesDir: URL
    private let richDir: URL
    private var pollTimer: Timer?
    private var lastChangeCount: Int = 0
    private var inFlightHandoffChangeCount: Int?
    private let handoffQueue = DispatchQueue(label: "com.kang.kktool.clipboard.handoff", qos: .utility)
    private let imageEncodeQueue = DispatchQueue(label: "com.kang.kktool.clipboard.image", qos: .utility)

    public init(database: Database = .shared, imagesDir: URL? = nil) {
        self.db = database
        let resolvedImagesDir = imagesDir ?? SettingsStore.kkToolDir.appendingPathComponent("clipboard_images", isDirectory: true)
        self.imagesDir = resolvedImagesDir
        self.richDir = resolvedImagesDir
            .deletingLastPathComponent()
            .appendingPathComponent("\(resolvedImagesDir.lastPathComponent)_rich", isDirectory: true)
        try? FileManager.default.createDirectory(at: self.imagesDir, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: self.richDir, withIntermediateDirectories: true)
        reloadCache()
    }

    deinit {
        pollTimer?.invalidate()
        pollTimer = nil
    }

    // MARK: - Lifecycle

    public func start() {
        guard !isRunning else { return }
        isRunning = true
        lastChangeCount = NSPasteboard.general.changeCount
        reloadCache()

        let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.pollPasteboard()
            }
        }
        timer.tolerance = 0.15
        RunLoop.main.add(timer, forMode: .common)
        pollTimer = timer
    }

    public func stop() {
        guard isRunning else { return }
        isRunning = false
        pollTimer?.invalidate()
        pollTimer = nil
        inFlightHandoffChangeCount = nil
    }

    // MARK: - Hotkeys & MCP Tools

    public var hotkeyActions: [KKHotkeyAction] {
        [
            KKHotkeyAction(
                id: "clipboard.toggle",
                title: "打开剪贴板历史",
                defaultKeyCode: KKKeyCode.v,
                defaultModifiers: KKModifiers.command | KKModifiers.shift,
                handler: { [weak self] in
                    Task { @MainActor in
                        self?.triggerTogglePanel()
                    }
                }
            )
        ]
    }

    public var mcpTools: [KKMCPTool] {
        [
            KKMCPTool(
                name: "clipboard_recent",
                description: "Get recent clipboard history items (respects privacy exclusions). Supports optional limit and content type filter.",
                inputSchema: [
                    "type": "object",
                    "properties": [
                        "limit": ["type": "integer", "description": "Maximum number of items to return (default 20, max 100)"],
                        "type": ["type": "string", "enum": ["text", "image", "file"], "description": "Optional content type filter"]
                    ]
                ],
                isWriteOperation: false,
                handler: { [weak self] args in
                    guard let self else { throw KKError("ClipboardModule unavailable") }
                    let limit = min(max(1, (args["limit"] as? Int) ?? 20), 100)
                    let typeFilter = (args["type"] as? String).flatMap(ClipboardContentType.init(rawValue:))
                    let items = await MainActor.run { self.fetchRecent(limit: limit, type: typeFilter) }
                    return [
                        "count": items.count,
                        "items": items.map { $0.toDictionary() }
                    ]
                }
            ),
            KKMCPTool(
                name: "clipboard_search",
                description: "Search clipboard history and pinned snippets using SQLite FTS5 full-text search.",
                inputSchema: [
                    "type": "object",
                    "properties": [
                        "query": ["type": "string", "description": "Search query text"],
                        "limit": ["type": "integer", "description": "Maximum results (default 20, max 100)"]
                    ],
                    "required": ["query"]
                ],
                isWriteOperation: false,
                handler: { [weak self] args in
                    guard let self else { throw KKError("ClipboardModule unavailable") }
                    guard let query = args["query"] as? String, !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                        throw KKError("Missing required parameter: query", code: -32602)
                    }
                    let limit = min(max(1, (args["limit"] as? Int) ?? 20), 100)
                    let items = await MainActor.run { self.search(query: query, limit: limit) }
                    return [
                        "query": query,
                        "count": items.count,
                        "items": items.map { $0.toDictionary() }
                    ]
                }
            ),
            KKMCPTool(
                name: "clipboard_copy",
                description: "Write text to the macOS system clipboard.",
                inputSchema: [
                    "type": "object",
                    "properties": [
                        "text": ["type": "string", "description": "Text to copy into the system clipboard"]
                    ],
                    "required": ["text"]
                ],
                isWriteOperation: true,
                handler: { [weak self] args in
                    guard let self else { throw KKError("ClipboardModule unavailable") }
                    guard let text = args["text"] as? String else {
                        throw KKError("Missing required parameter: text", code: -32602)
                    }
                    let copied = await MainActor.run { self.copyText(text, record: true) }
                    guard copied else { throw KKError("剪贴板写入失败") }
                    return [
                        "copied": true,
                        "length": text.count
                    ]
                }
            ),
            KKMCPTool(
                name: "snippets_list",
                description: "List all pinned clipboard snippets.",
                inputSchema: [
                    "type": "object",
                    "properties": [:]
                ],
                isWriteOperation: false,
                handler: { [weak self] _ in
                    guard let self else { throw KKError("ClipboardModule unavailable") }
                    let items = await MainActor.run { self.fetchRecent(limit: 200, pinnedOnly: true) }
                    return [
                        "count": items.count,
                        "snippets": items.map { $0.toDictionary() }
                    ]
                }
            )
        ]
    }

    public func triggerTogglePanel() {
        if let onTogglePanel {
            onTogglePanel()
        } else {
            NotificationCenter.default.post(name: .kkClipboardTogglePanel, object: self)
        }
    }

    // MARK: - Maccy Privacy & Persistable Type Filter (Pure, Unit-Testable)

    public nonisolated static func isPersistablePasteboardType(_ rawType: String) -> Bool {
        !unpersistablePasteboardTypes.contains(rawType)
            && !rawType.hasPrefix("dyn.")
            && !rawType.hasPrefix("com.microsoft.ole.source.")
    }

    public nonisolated static func shouldIgnore(
        pasteboardTypeRawValues: [String],
        frontmostBundleID: String?,
        excludedBundles: [String]
    ) -> Bool {
        for rawType in pasteboardTypeRawValues {
            if rawType == fromKKToolPasteboardType.rawValue {
                return true
            }
            if concealedPasteboardTypes.contains(rawType) {
                return true
            }
            if rawType.hasPrefix("com.agilebits.onepassword") {
                return true
            }
        }
        if let bundle = frontmostBundleID?.lowercased(), !bundle.isEmpty {
            for excluded in excludedBundles {
                if excluded.lowercased() == bundle {
                    return true
                }
            }
        }
        return false
    }

    public nonisolated static func shouldIgnorePasteboard(
        _ pasteboard: NSPasteboard,
        frontmostBundleID: String?,
        excludedBundles: [String]
    ) -> Bool {
        let rawTypes = (pasteboard.types ?? []).map(\.rawValue)
        return shouldIgnore(
            pasteboardTypeRawValues: rawTypes,
            frontmostBundleID: frontmostBundleID,
            excludedBundles: excludedBundles
        )
    }

    /// Returns whether rich RTF or HTML formatting sidecar data exists for the given item.
    public nonisolated func hasRichFormatting(for item: ClipboardItem) -> Bool {
        guard item.contentType == .text else { return false }
        let fm = FileManager.default
        let rtfPath = richDir.appendingPathComponent("\(item.hash).rtf").path
        let htmlPath = richDir.appendingPathComponent("\(item.hash).html").path
        return fm.fileExists(atPath: rtfPath) || fm.fileExists(atPath: htmlPath)
    }

    /// Returns descriptive badges (`["RTF", "HTML"]`) for rich text sidecars when present.
    public nonisolated func richFormatLabels(for item: ClipboardItem) -> [String] {
        guard item.contentType == .text else { return [] }
        let fm = FileManager.default
        var labels: [String] = []
        if fm.fileExists(atPath: richDir.appendingPathComponent("\(item.hash).rtf").path) {
            labels.append("RTF")
        }
        if fm.fileExists(atPath: richDir.appendingPathComponent("\(item.hash).html").path) {
            labels.append("HTML")
        }
        return labels
    }

    // MARK: - Pasteboard Polling & Non-Blocking Universal Clipboard Handoff

    private func pollPasteboard() {
        let pb = NSPasteboard.general
        let current = pb.changeCount
        guard current != lastChangeCount else { return }
        lastChangeCount = current

        // Reading `pb.types` only inspects local pasteboard server metadata (<0.1ms)
        // without triggering a blocking Continuity/AWDL transfer for Universal Clipboard.
        let types = pb.types ?? []
        let rawTypes = types.map(\.rawValue)

        let snap = SettingsStore.shared.snapshot()
        let frontApp = NSWorkspace.shared.frontmostApplication
        let frontBundle = frontApp?.bundleIdentifier
        let sourceAppName = frontApp?.localizedName ?? frontBundle ?? ""

        if Self.shouldIgnore(
            pasteboardTypeRawValues: rawTypes,
            frontmostBundleID: frontBundle,
            excludedBundles: snap.clipboardExcludedBundles
        ) {
            return
        }

        // Universal Clipboard (`com.apple.is-remote-clipboard` from iPhone/iPad):
        // Fetching remote Handoff data over BLE/AWDL can block the calling thread for several seconds.
        // Offload payload materialization onto `handoffQueue` and apply Maccy's `universalClipboardText`
        // & `universalClipboardImage` disambiguation so the main thread never stutters.
        if types.contains(Self.universalClipboardPasteboardType) {
            guard inFlightHandoffChangeCount != current else { return }
            inFlightHandoffChangeCount = current
            let maxItems = snap.clipboardMaxItems
            let advertisedSet = Set(types)

            handoffQueue.async { [weak self] in
                let payload = Self.readUniversalClipboardPayload(expectedChangeCount: current, advertisedTypes: advertisedSet)
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    if self.inFlightHandoffChangeCount == current {
                        self.inFlightHandoffChangeCount = nil
                    }
                    guard let payload else { return }
                    self.ingestExtractedPayload(payload, sourceApp: "iCloud 通用剪贴板", maxItems: maxItems)
                }
            }
            return
        }

        captureLocalPasteboard(pb, sourceApp: sourceAppName, maxItems: snap.clipboardMaxItems)
    }

    private enum ExtractedPasteboardPayload: Sendable {
        case files([String])
        case image(Data)
        case text(plain: String, rtf: Data?, html: Data?)
    }

    /// Reads Universal Clipboard (iPhone/iPad Handoff) data off the main thread using `p0deje/Maccy`'s
    /// `universalClipboardText` / `universalClipboardImage` rules (`HistoryItem.swift:160-185, 233-236`).
    private nonisolated static func readUniversalClipboardPayload(
        expectedChangeCount: Int,
        advertisedTypes: Set<NSPasteboard.PasteboardType>
    ) -> ExtractedPasteboardPayload? {
        let pb = NSPasteboard.general
        guard pb.changeCount == expectedChangeCount else { return nil }

        let inlineRichOrMediaTypes: [NSPasteboard.PasteboardType] = [
            .html, .tiff, .png, jpegPasteboardType, .rtf, .string, heicPasteboardType
        ]
        let hasInlineContent = !advertisedTypes.isDisjoint(with: Set(inlineRichOrMediaTypes))

        // Extract any file URLs via pure Data representation (thread-safe off main thread)
        let rawFileURLs: [URL] = (pb.pasteboardItems ?? []).compactMap { item in
            guard let data = item.data(forType: .fileURL) else { return nil }
            return URL(dataRepresentation: data, relativeTo: nil, isAbsolute: true)
        }.filter(\.isFileURL)

        let imageExtensions: Set<String> = ["jpeg", "jpg", "png", "heic", "tiff", "tif", "gif", "webp"]
        if let firstURL = rawFileURLs.first,
           imageExtensions.contains(firstURL.pathExtension.lowercased()),
           let fileSize = (try? firstURL.resourceValues(forKeys: [.fileSizeKey]))?.fileSize,
           fileSize > 0, fileSize <= maxImageIngestBytes,
           let fileImgData = try? Data(contentsOf: firstURL),
           !fileImgData.isEmpty, fileImgData.count <= maxImageIngestBytes {
            return .image(fileImgData)
        }

        // Maccy rule: when Universal Clipboard carries text/RTF/HTML alongside a temporary Handoff
        // cache file URL (`universalClipboardText`), treat it as text/image, NEVER as a temp file URL!
        if !hasInlineContent, !rawFileURLs.isEmpty {
            let paths = Array(NSOrderedSet(array: rawFileURLs.map { $0.standardizedFileURL.path })) as? [String] ?? []
            if !paths.isEmpty {
                return .files(paths)
            }
        }

        let plain = pb.string(forType: .string)
        let hasNonEmptyPlain = !(plain?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)

        if !hasNonEmptyPlain {
            if let imgData = pb.data(forType: .png)
                ?? pb.data(forType: .tiff)
                ?? pb.data(forType: jpegPasteboardType)
                ?? pb.data(forType: heicPasteboardType),
               !imgData.isEmpty,
               imgData.count <= maxImageIngestBytes {
                return .image(imgData)
            }
        }

        let rtfData = pb.data(forType: .rtf)
        let htmlData = pb.data(forType: .html)
        if let resolvedText = resolvePlainText(plain: plain, rtfData: rtfData, htmlData: htmlData) {
            return .text(plain: resolvedText, rtf: rtfData, html: htmlData)
        }

        return nil
    }

    private func captureLocalPasteboard(_ pb: NSPasteboard, sourceApp: String, maxItems: Int) {
        // 1. Check File URLs first (Finder copies both `public.file-url` and filename `.string` + icon `.tiff`).
        //    Merges multiple `NSPasteboardItem` entries just like `Maccy`.
        let objectURLs = (pb.readObjects(
            forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]
        ) as? [URL]) ?? []

        let fallbackItemURLs: [URL]
        if objectURLs.isEmpty {
            fallbackItemURLs = (pb.pasteboardItems ?? []).compactMap { item in
                guard let data = item.data(forType: .fileURL) else { return nil }
                return URL(dataRepresentation: data, relativeTo: nil, isAbsolute: true)
            }.filter(\.isFileURL)
        } else {
            fallbackItemURLs = []
        }

        let mergedFileURLs = objectURLs.isEmpty ? fallbackItemURLs : objectURLs
        if !mergedFileURLs.isEmpty {
            var seen = Set<String>()
            var paths: [String] = []
            for url in mergedFileURLs {
                let path = url.standardizedFileURL.path
                if !path.isEmpty && seen.insert(path).inserted {
                    paths.append(path)
                }
            }
            if !paths.isEmpty {
                ingestExtractedPayload(.files(paths), sourceApp: sourceApp, maxItems: maxItems)
                return
            }
        }

        // 2. Merge multi-item pasteboard types (BBEdit / Edge / Word compatibility from `Maccy/Clipboard.swift:194-223`)
        var types = Set(pb.types ?? [])
        if types.isSuperset(of: [Self.microsoftLinkSourceType, Self.microsoftObjectLinkType]) {
            types.subtract([Self.microsoftLinkSourceType, Self.microsoftObjectLinkType, .pdf])
        }
        types = types.filter { Self.isPersistablePasteboardType($0.rawValue) }

        let plain = pb.string(forType: .string)
        let rtfData = types.contains(.rtf) ? pb.data(forType: .rtf) : nil
        let htmlData = types.contains(.html) ? pb.data(forType: .html) : nil
        let resolvedText = Self.resolvePlainText(plain: plain, rtfData: rtfData, htmlData: htmlData)
        let hasText = resolvedText != nil

        // 3. Check Image (`.png`, `.tiff`, `public.jpeg`, `public.heic`) — skip when copied text also carries rich HTML/RTF
        let hasImage = types.contains(.png)
            || types.contains(.tiff)
            || types.contains(Self.jpegPasteboardType)
            || types.contains(Self.heicPasteboardType)

        if hasImage && !hasText {
            if let imageData = pb.data(forType: .png)
                ?? pb.data(forType: .tiff)
                ?? pb.data(forType: Self.jpegPasteboardType)
                ?? pb.data(forType: Self.heicPasteboardType),
               !imageData.isEmpty,
               imageData.count <= Self.maxImageIngestBytes {
                ingestExtractedPayload(.image(imageData), sourceApp: sourceApp, maxItems: maxItems)
                return
            }
        }

        // 4. Text + optional lightweight RTF/HTML rich sidecars
        if let resolvedText {
            ingestExtractedPayload(
                .text(plain: resolvedText, rtf: rtfData, html: htmlData),
                sourceApp: sourceApp,
                maxItems: maxItems
            )
        }
    }

    private nonisolated static func resolvePlainText(plain: String?, rtfData: Data?, htmlData: Data?) -> String? {
        if let plain {
            guard plain.utf8.count <= maxTextIngestBytes else { return nil }
            if !plain.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return plain
            }
        }
        if let rtfData,
           rtfData.count <= maxHTMLParseBytes,
           let attr = NSAttributedString(rtf: rtfData, documentAttributes: nil),
           attr.string.utf8.count <= maxTextIngestBytes,
           !attr.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return attr.string
        }
        if let htmlData,
           let stripped = stripHTMLToPlainText(htmlData),
           stripped.utf8.count <= maxTextIngestBytes,
           !stripped.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return stripped
        }
        return nil
    }

    /// Pure-Swift, zero-network HTML-to-plain-text stripper (thread-safe off `@MainActor`, avoids WebKit SSRF/deadlocks).
    public nonisolated static func stripHTMLToPlainText(_ htmlData: Data) -> String? {
        guard !htmlData.isEmpty, htmlData.count <= maxHTMLParseBytes else { return nil }
        guard var text = String(data: htmlData, encoding: .utf8)
            ?? String(data: htmlData, encoding: .utf16)
            ?? String(data: htmlData, encoding: .isoLatin1) else {
            return nil
        }

        func replacing(_ regex: NSRegularExpression?, in input: String, with template: String) -> String {
            guard let regex else { return input }
            let range = NSRange(input.startIndex..<input.endIndex, in: input)
            return regex.stringByReplacingMatches(in: input, options: [], range: range, withTemplate: template)
        }

        text = replacing(htmlScriptStyleRegex, in: text, with: "")
        text = replacing(htmlCommentRegex, in: text, with: "")
        text = replacing(htmlBlockBreakRegex, in: text, with: "\n")
        text = replacing(htmlTagRegex, in: text, with: "")

        // Decode common HTML entities (&amp; last to avoid double-decoding)
        text = text.replacingOccurrences(of: "&nbsp;", with: " ")
        text = text.replacingOccurrences(of: "&lt;", with: "<")
        text = text.replacingOccurrences(of: "&gt;", with: ">")
        text = text.replacingOccurrences(of: "&quot;", with: "\"")
        text = text.replacingOccurrences(of: "&#39;", with: "'")
        text = text.replacingOccurrences(of: "&apos;", with: "'")
        text = text.replacingOccurrences(of: "&amp;", with: "&")

        return text
    }

    private func ingestExtractedPayload(_ payload: ExtractedPasteboardPayload, sourceApp: String, maxItems: Int) {
        switch payload {
        case .files(let paths):
            guard !paths.isEmpty else { return }
            let namesText = paths.map { URL(fileURLWithPath: $0).lastPathComponent }.joined(separator: "\n")
            let filesJSON = (try? JSONSerialization.data(withJSONObject: paths))
                .flatMap { String(data: $0, encoding: .utf8) } ?? "[]"
            let hash = Self.sha256("file:\(paths.joined(separator: "\0"))")
            _ = recordItem(
                contentType: .file,
                textContent: namesText,
                imagePath: nil,
                filePathsJSON: filesJSON,
                sourceApp: sourceApp,
                hash: hash,
                maxItems: maxItems
            )

        case .image(let imageData):
            guard !imageData.isEmpty, imageData.count <= Self.maxImageIngestBytes else { return }
            let targetDir = imagesDir
            imageEncodeQueue.async { [weak self] in
                guard let saved = Self.saveCompressedImage(from: imageData, into: targetDir) else { return }
                let hash = Self.sha256Data(saved.pngData)
                let desc = "图片 \(saved.width)×\(saved.height)"
                Task { @MainActor [weak self] in
                    guard let self else {
                        Self.removeImageAndThumbFiles(at: saved.imagePath)
                        return
                    }
                    let recorded = self.recordItem(
                        contentType: .image,
                        textContent: desc,
                        imagePath: saved.imagePath,
                        filePathsJSON: nil,
                        sourceApp: sourceApp,
                        hash: hash,
                        maxItems: maxItems,
                        cleanupDuplicateImagePath: saved.imagePath
                    )
                    if recorded == nil {
                        self.removeImageAndThumb(at: saved.imagePath)
                    }
                }
            }

        case .text(let plain, let rtfData, let htmlData):
            guard plain.utf8.count <= Self.maxTextIngestBytes,
                  !plain.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
            let hash = Self.sha256("text:\(plain)")
            if recordItem(
                contentType: .text,
                textContent: plain,
                imagePath: nil,
                filePathsJSON: nil,
                sourceApp: sourceApp,
                hash: hash,
                maxItems: maxItems
            ) != nil {
                saveRichSidecars(forHash: hash, rtfData: rtfData, htmlData: htmlData)
            }
        }
    }

    @discardableResult
    public func recordTextItem(
        _ text: String,
        sourceApp: String = "kkTools",
        isPinned: Bool = false,
        snippetTitle: String? = nil,
        maxItems: Int? = nil
    ) -> ClipboardItem? {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        let hash = Self.sha256("text:\(text)")
        let limit = maxItems ?? SettingsStore.shared.snapshot().clipboardMaxItems
        return recordItem(
            contentType: .text,
            textContent: text,
            imagePath: nil,
            filePathsJSON: nil,
            sourceApp: sourceApp,
            hash: hash,
            maxItems: limit,
            isPinned: isPinned,
            snippetTitle: snippetTitle
        )
    }

    @discardableResult
    private func recordItem(
        contentType: ClipboardContentType,
        textContent: String,
        imagePath: String?,
        filePathsJSON: String?,
        sourceApp: String,
        hash: String,
        maxItems: Int,
        isPinned: Bool = false,
        snippetTitle: String? = nil,
        cleanupDuplicateImagePath: String? = nil
    ) -> ClipboardItem? {
        let now = Date().timeIntervalSince1970
        do {
            if let existing = try db.queryOne("SELECT id, image_path, is_pinned, snippet_title FROM clipboard_items WHERE hash = ?;", params: [hash]),
               let existingID = existing.int64("id") {
                if isPinned && existing.bool("is_pinned") == true,
                   existing.string("snippet_title") != snippetTitle { return nil }
                // Deduplicate: bump timestamp and clean up newly created duplicate image file if different
                let existingPath = existing.string("image_path")
                if let dupPath = cleanupDuplicateImagePath, dupPath != existingPath {
                    if let existingPath, FileManager.default.fileExists(atPath: existingPath) {
                        removeImageAndThumb(at: dupPath)
                    } else {
                        try db.execute("UPDATE clipboard_items SET image_path = ? WHERE id = ?;", params: [dupPath, existingID])
                    }
                }
                if isPinned || snippetTitle != nil {
                    try db.execute(
                        "UPDATE clipboard_items SET created_ts = ?, source_app = ?, is_pinned = CASE WHEN ? = 1 THEN 1 ELSE is_pinned END, snippet_title = COALESCE(?, snippet_title) WHERE id = ?;",
                        params: [now, sourceApp, isPinned ? 1 : 0, snippetTitle, existingID]
                    )
                } else {
                    try db.execute(
                        "UPDATE clipboard_items SET created_ts = ?, source_app = ? WHERE id = ?;",
                        params: [now, sourceApp, existingID]
                    )
                }
                reloadCache()
                return fetchItem(id: existingID)
            } else {
                let insertedID = try db.execute(
                    """
                    INSERT INTO clipboard_items
                        (content_type, text_content, image_path, file_paths, source_app, created_ts, is_pinned, snippet_title, hash)
                    VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?);
                    """,
                    params: [
                        contentType.rawValue,
                        textContent,
                        imagePath,
                        filePathsJSON,
                        sourceApp,
                        now,
                        isPinned ? 1 : 0,
                        snippetTitle,
                        hash
                    ]
                )
                trimOldItems(maxItems: maxItems)
                reloadCache()
                return fetchItem(id: insertedID)
            }
        } catch {
            fputs("[kkTool][Clipboard] DB record failed: \(error)\n", stderr)
            return nil
        }
    }

    private func trimOldItems(maxItems: Int) {
        let keep = max(20, maxItems)
        do {
            let overflow = try db.inTransaction {
                let rows = try db.query("""
                    SELECT id, image_path, hash FROM clipboard_items WHERE is_pinned = 0
                    ORDER BY created_ts DESC, id DESC LIMIT -1 OFFSET ?;
                    """, params: [keep])
                for row in rows {
                    if let id = row.int64("id") {
                        try db.execute("DELETE FROM clipboard_items WHERE id = ?;", params: [id])
                    }
                }
                return rows
            }
            cleanupDeletedRows(overflow)
        } catch {
            fputs("[kkTool][Clipboard] Trim failed: \(error)\n", stderr)
        }
    }

    // MARK: - Queries & Mutations

    public func reloadCache() {
        recentItems = fetchRecent(limit: 100, type: nil, pinnedOnly: false)
        pinnedItems = fetchRecent(limit: 200, type: nil, pinnedOnly: true)
        totalCount = (try? db.queryOne("SELECT COUNT(*) AS cnt FROM clipboard_items;")?.int("cnt")) ?? recentItems.count
    }

    public func fetchItem(id: Int64) -> ClipboardItem? {
        guard let row = try? db.queryOne("SELECT * FROM clipboard_items WHERE id = ?;", params: [id]) else {
            return nil
        }
        return parseRow(row)
    }

    public func fetchRecent(
        limit: Int = 100,
        type: ClipboardContentType? = nil,
        pinnedOnly: Bool = false
    ) -> [ClipboardItem] {
        var clauses: [String] = []
        var params: [Any?] = []

        if pinnedOnly {
            clauses.append("is_pinned = 1")
        }
        if let type {
            clauses.append("content_type = ?")
            params.append(type.rawValue)
        }

        let whereSQL = clauses.isEmpty ? "" : "WHERE " + clauses.joined(separator: " AND ")
        let sql = "SELECT * FROM clipboard_items \(whereSQL) ORDER BY is_pinned DESC, created_ts DESC LIMIT ?;"
        params.append(limit)

        let rows = (try? db.query(sql, params: params)) ?? []
        return rows.compactMap(parseRow)
    }

    public func search(
        query: String,
        limit: Int = 100,
        type: ClipboardContentType? = nil
    ) -> [ClipboardItem] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return fetchRecent(limit: limit, type: type)
        }

        // 1. Try SQLite FTS5 MATCH first
        let ftsQuery = Self.buildFTS5Query(trimmed)
        if !ftsQuery.isEmpty {
            var sql = """
            SELECT ci.* FROM clipboard_items ci
            JOIN clipboard_fts fts ON ci.id = fts.rowid
            WHERE clipboard_fts MATCH ?
            """
            var params: [Any?] = [ftsQuery]
            if let type {
                sql += " AND ci.content_type = ?"
                params.append(type.rawValue)
            }
            sql += " ORDER BY ci.is_pinned DESC, ci.created_ts DESC LIMIT ?;"
            params.append(limit)

            if let rows = try? db.query(sql, params: params), !rows.isEmpty {
                return rows.compactMap(parseRow)
            }
        }

        // 2. Fallback to substring LIKE (ensures partial CJK / symbol queries always match)
        let likePattern = "%\(trimmed)%"
        var sql = """
        SELECT * FROM clipboard_items
        WHERE (text_content LIKE ? OR COALESCE(snippet_title, '') LIKE ? OR source_app LIKE ?)
        """
        var params: [Any?] = [likePattern, likePattern, likePattern]
        if let type {
            sql += " AND content_type = ?"
            params.append(type.rawValue)
        }
        sql += " ORDER BY is_pinned DESC, created_ts DESC LIMIT ?;"
        params.append(limit)

        let rows = (try? db.query(sql, params: params)) ?? []
        return rows.compactMap(parseRow)
    }

    @discardableResult
    public func togglePin(id: Int64, snippetTitle: String? = nil) -> Bool {
        guard let item = fetchItem(id: id) else { return false }
        let newPinned = !item.isPinned
        let newTitle = newPinned ? (snippetTitle ?? item.snippetTitle) : item.snippetTitle
        do {
            try db.execute(
                "UPDATE clipboard_items SET is_pinned = ?, snippet_title = ? WHERE id = ?;",
                params: [newPinned ? 1 : 0, newTitle, id]
            )
            reloadCache()
            return fetchItem(id: id)?.isPinned == newPinned
        } catch { return false }
    }

    public func updateSnippetTitle(id: Int64, title: String?) {
        let normalized = title?.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalTitle = (normalized?.isEmpty ?? true) ? nil : normalized
        _ = try? db.execute(
            "UPDATE clipboard_items SET snippet_title = ?, is_pinned = CASE WHEN ? IS NOT NULL THEN 1 ELSE is_pinned END WHERE id = ?;",
            params: [finalTitle, finalTitle, id]
        )
        reloadCache()
    }

    /// Updates both `snippet_title` and `text_content` (plus `hash` and `created_ts`) on an existing snippet,
    /// deduplicating safely if another history row already shares the new content hash.
    @discardableResult
    public func updateSnippet(id: Int64, title: String?, text: String) -> Bool {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        let normalizedTitle = title?.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalTitle = (normalizedTitle?.isEmpty ?? true) ? nil : normalizedTitle
        let newHash = Self.sha256("text:\(text)")
        do {
            let oldHash = try db.inTransaction { () -> String in
                guard let item = fetchItem(id: id), item.contentType == .text else {
                    throw KKError("原片段已不存在")
                }
                if let dup = try db.queryOne(
                    "SELECT id, is_pinned FROM clipboard_items WHERE hash = ? AND id != ?;",
                    params: [newHash, id]
                ), let dupID = dup.int64("id") {
                    guard dup.bool("is_pinned") == false else { throw KKError("已存在相同的置顶片段") }
                    try db.execute("DELETE FROM clipboard_items WHERE id = ?;", params: [dupID])
                }
                try db.execute("""
                    UPDATE clipboard_items SET text_content = ?, snippet_title = ?, hash = ?,
                        created_ts = ?, is_pinned = 1 WHERE id = ?;
                    """, params: [text, finalTitle, newHash, Date().timeIntervalSince1970, id])
                guard let saved = fetchItem(id: id), saved.hash == newHash, saved.snippetTitle == finalTitle,
                      saved.isPinned else { throw KKError("保存片段失败") }
                return item.hash
            }
            if oldHash != newHash { removeRichSidecars(forHash: oldHash) }
            reloadCache()
            return true
        } catch { return false }
    }

    @discardableResult
    public func createSnippet(title: String, text: String) -> ClipboardItem? {
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return recordTextItem(
            text,
            sourceApp: "kkTools 片段",
            isPinned: true,
            snippetTitle: cleanTitle.isEmpty ? nil : cleanTitle
        )
    }

    @discardableResult
    public func deleteItem(id: Int64) -> Bool {
        deleteRows(whereClause: "WHERE id = ?", parameters: [id])
    }

    @discardableResult
    public func clearHistory(keepPinned: Bool = true) -> Bool {
        deleteRows(whereClause: keepPinned ? "WHERE is_pinned = 0" : "", parameters: [])
    }

    private func deleteRows(whereClause: String, parameters: [Any?]) -> Bool {
        do {
            let deleted = try db.inTransaction {
                let rows = try db.query("SELECT image_path, hash FROM clipboard_items \(whereClause);", params: parameters)
                try db.execute("DELETE FROM clipboard_items \(whereClause);", params: parameters)
                return rows
            }
            cleanupDeletedRows(deleted)
            reloadCache()
            return true
        } catch { return false }
    }

    private func cleanupDeletedRows(_ rows: [SQLRow]) {
        for row in rows {
            if let path = row.string("image_path") { removeImageAndThumb(at: path) }
            if let hash = row.string("hash") { removeRichSidecars(forHash: hash) }
        }
    }

    // MARK: - Maccy Multi-Type / File-Object Copy & Modifier-Clean Paste

    @discardableResult
    public func copyText(_ text: String, record: Bool = true) -> Bool {
        let pb = NSPasteboard.general
        pb.clearContents()
        guard pb.setString(text, forType: .string) else { return false }
        pb.setString("", forType: Self.fromKKToolPasteboardType)
        pb.setString("kkTools", forType: Self.sourcePasteboardType)
        lastChangeCount = pb.changeCount
        if record {
            _ = recordTextItem(text, sourceApp: "kkTools")
        }
        return true
    }

    public func writeItemToPasteboard(_ item: ClipboardItem, plainTextOnly: Bool = false) {
        _ = copyItemToPasteboard(item, plainTextOnly: plainTextOnly)
    }

    /// Restores a `ClipboardItem` to `NSPasteboard.general` using `p0deje/Maccy`'s multi-representation rules:
    /// - `.file`: Writes real `[NSURL]` file objects via `pb.writeObjects(validURLs)` (NOT string paths!)
    ///   so pasting into Finder, WeChat, Telegram, Slack, Mail, or Edge pastes actual files/attachments.
    ///   (When `plainTextOnly == true`, writes clean newline-joined POSIX paths instead.)
    /// - `.image`: Validates disk image BEFORE `pb.clearContents()`, preserving 144-DPI Retina `logicalSize` in PNG + TIFF.
    /// - `.text`: Writes `.string` plus preserved `.rtf` / `.html` rich sidecars unless `plainTextOnly == true`.
    @discardableResult
    public func copyItemToPasteboard(_ item: ClipboardItem, plainTextOnly: Bool = false) -> Bool {
        let pb = NSPasteboard.general

        switch item.contentType {
        case .text:
            pb.clearContents()
            guard pb.setString(item.textContent, forType: .string) else {
                return false
            }
            if !plainTextOnly {
                let rtfURL = richDir.appendingPathComponent("\(item.hash).rtf")
                if let rtfData = try? Data(contentsOf: rtfURL), !rtfData.isEmpty {
                    pb.setData(rtfData, forType: .rtf)
                }
                let htmlURL = richDir.appendingPathComponent("\(item.hash).html")
                if let htmlData = try? Data(contentsOf: htmlURL), !htmlData.isEmpty {
                    pb.setData(htmlData, forType: .html)
                }
            }
            pb.setString("", forType: Self.fromKKToolPasteboardType)
            pb.setString(item.sourceApp, forType: Self.sourcePasteboardType)

        case .image:
            guard let path = item.imagePath,
                  !path.isEmpty,
                  let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
                  !data.isEmpty,
                  let rep = NSBitmapImageRep(data: data) else {
                return false
            }
            let logicalSize: NSSize
            if rep.size.width > 0, rep.size.height > 0 {
                logicalSize = rep.size
            } else {
                logicalSize = NSSize(width: rep.pixelsWide, height: rep.pixelsHigh)
                rep.size = logicalSize
            }
            let pngData = rep.representation(using: .png, properties: [:]) ?? data
            let img = NSImage(size: logicalSize)
            img.addRepresentation(rep)

            pb.clearContents()
            guard pb.setData(pngData, forType: .png) else { return false }
            if let tiff = img.tiffRepresentation {
                pb.setData(tiff, forType: .tiff)
            }
            pb.setString("", forType: Self.fromKKToolPasteboardType)
            pb.setString(item.sourceApp, forType: Self.sourcePasteboardType)

        case .file:
            let validURLs: [NSURL] = item.filePaths
                .filter { FileManager.default.fileExists(atPath: $0) }
                .map { URL(fileURLWithPath: $0).standardizedFileURL as NSURL }
            guard !validURLs.isEmpty else {
                return false
            }
            pb.clearContents()
            if plainTextOnly {
                let pathText = validURLs.compactMap(\.path).joined(separator: "\n")
                guard pb.setString(pathText, forType: .string) else { return false }
                pb.setString("", forType: Self.fromKKToolPasteboardType)
            } else {
                // Maccy `Clipboard.swift:100-110`: write pure `NSURL` objects via `writeObjects`
                // without mixing string items so multi-file Finder / WeChat / Edge paste works natively!
                guard pb.writeObjects(validURLs) else {
                    return false
                }
            }
        }

        lastChangeCount = pb.changeCount
        _ = try? db.execute(
            "UPDATE clipboard_items SET created_ts = ? WHERE id = ?;",
            params: [Date().timeIntervalSince1970, item.id]
        )
        reloadCache()
        return true
    }

    /// Writes item to pasteboard, dismisses the clipboard panel, restores the user's previous external app,
    /// and synthesizes modifier-clean `⌘V` using `p0deje/Maccy`'s `CGEventSource` suppression filter.
    public func pasteItem(_ item: ClipboardItem, autoPaste: Bool = true, plainTextOnly: Bool = false) {
        let copied = copyItemToPasteboard(item, plainTextOnly: plainTextOnly)
        guard copied else {
            NotificationCenter.default.post(
                name: .kkShowHUD,
                object: nil,
                userInfo: ["title": "原图片或文件已不存在，未覆盖当前剪贴板"]
            )
            return
        }

        if let onHidePanel {
            onHidePanel()
        } else {
            NotificationCenter.default.post(name: .kkClipboardHidePanel, object: self)
        }

        // Maccy `Clipboard.sync()` compatibility for remote desktop / Java AWT windows
        let targetApp = AppFocusTracker.shared.lastExternalApp
        _ = AppFocusTracker.shared.restoreLastExternalApp()
        if let app = targetApp,
           app.bundleURL?.lastPathComponent == "Chrome Remote Desktop.app"
            || app.localizedName?.contains("NetBeans") == true {
            NSApp.activate(ignoringOtherApps: true)
            NSApp.hide(self)
        }

        guard autoPaste else { return }

        guard PermissionHelper.checkAccessibility(prompt: false) else {
            NotificationCenter.default.post(
                name: .kkShowHUD,
                object: nil,
                userInfo: ["title": "已复制到剪贴板（开启辅助功能后可自动粘贴）"]
            )
            return
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) {
            Self.synthesizeCommandV()
        }
    }

    /// Resolves the virtual key code for `v` on the active keyboard layout, matching `p0deje/Maccy`
    /// (`KeyboardLayout.swift` + `Sauce`): forces QWERTY `kVK_ANSI_V` when layout name ends with `"⌘"`
    /// (e.g. `"Dvorak - QWERTY ⌘"`), and translates layout keycodes cleanly on non-QWERTY layouts.
    public nonisolated static func resolvePasteVirtualKeyCode() -> CGKeyCode {
        guard Thread.isMainThread,
              let sourceRef = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue() else {
            return CGKeyCode(kVK_ANSI_V)
        }

        if let namePtr = TISGetInputSourceProperty(sourceRef, kTISPropertyLocalizedName) {
            let localizedName = Unmanaged<CFString>.fromOpaque(namePtr).takeUnretainedValue() as String
            if localizedName.hasSuffix("⌘") {
                return CGKeyCode(kVK_ANSI_V)
            }
        }

        guard let layoutDataPtr = TISGetInputSourceProperty(sourceRef, kTISPropertyUnicodeKeyLayoutData) else {
            return CGKeyCode(kVK_ANSI_V)
        }
        let layoutData = Unmanaged<CFData>.fromOpaque(layoutDataPtr).takeUnretainedValue()
        guard let bytePtr = CFDataGetBytePtr(layoutData) else {
            return CGKeyCode(kVK_ANSI_V)
        }

        let keyboardLayout = UnsafeRawPointer(bytePtr).assumingMemoryBound(to: UCKeyboardLayout.self)
        let kbdType = UInt32(LMGetKbdType())

        let candidates = [UInt16(kVK_ANSI_V)] + (0..<128).map(UInt16.init).filter { $0 != UInt16(kVK_ANSI_V) }
        for keyCode in candidates {
            var deadKeyState: UInt32 = 0
            var chars = [UniChar](repeating: 0, count: 4)
            var actualLength: Int = 0
            let status = UCKeyTranslate(
                keyboardLayout,
                keyCode,
                UInt16(kUCKeyActionDown),
                0,
                kbdType,
                UInt32(kUCKeyTranslateNoDeadKeysBit),
                &deadKeyState,
                chars.count,
                &actualLength,
                &chars
            )
            if status == noErr && actualLength > 0 {
                let str = String(utf16CodeUnits: chars, count: actualLength).lowercased()
                if str == "v" {
                    return CGKeyCode(keyCode)
                }
            }
        }
        return CGKeyCode(kVK_ANSI_V)
    }

    /// Exact `p0deje/Maccy` `Clipboard.paste()` `CGEvent` synthesis (`Maccy/Clipboard.swift:123-149`):
    /// 1. Uses `CGEventSource(stateID: .combinedSessionState)`
    /// 2. Calls `setLocalEventsFilterDuringSuppressionState([.permitLocalMouseEvents, .permitSystemDefinedEvents], state: .eventSuppressionStateSuppressionInterval)`
    ///    so residual physical `Shift`/`Option` keys held from `⌘⇧V` are suppressed during paste
    /// 3. Applies explicit `pasteCommandEventFlags` (`.maskCommand | 0x000008`), clearing all other modifier bits
    /// 4. Posts keyDown + keyUp to `.cgSessionEventTap`
    public nonisolated static func synthesizeCommandV() {
        let cmdFlag = pasteCommandEventFlags
        let vCode = resolvePasteVirtualKeyCode()

        let source = CGEventSource(stateID: .combinedSessionState)
        source?.setLocalEventsFilterDuringSuppressionState(
            [.permitLocalMouseEvents, .permitSystemDefinedEvents],
            state: .eventSuppressionStateSuppressionInterval
        )

        guard let keyVDown = CGEvent(keyboardEventSource: source, virtualKey: vCode, keyDown: true),
              let keyVUp = CGEvent(keyboardEventSource: source, virtualKey: vCode, keyDown: false) else {
            return
        }
        keyVDown.flags = cmdFlag
        keyVUp.flags = cmdFlag
        keyVDown.post(tap: .cgSessionEventTap)
        keyVUp.post(tap: .cgSessionEventTap)
    }

    // MARK: - Rich Sidecar, Image & Crypto Helpers

    private func saveRichSidecars(forHash hash: String, rtfData: Data?, htmlData: Data?) {
        // A later copy may have identical text but different links or formatting.
        removeRichSidecars(forHash: hash)
        guard rtfData != nil || htmlData != nil else { return }
        try? FileManager.default.createDirectory(at: richDir, withIntermediateDirectories: true)

        if let rtfData, !rtfData.isEmpty, rtfData.count <= Self.maxRichSidecarBytes {
            let rtfURL = richDir.appendingPathComponent("\(hash).rtf")
            try? rtfData.write(to: rtfURL, options: .atomic)
        }
        if let htmlData, !htmlData.isEmpty, htmlData.count <= Self.maxRichSidecarBytes {
            let htmlURL = richDir.appendingPathComponent("\(hash).html")
            try? htmlData.write(to: htmlURL, options: .atomic)
        }
    }

    private func removeRichSidecars(forHash hash: String) {
        let fm = FileManager.default
        guard hash.count == 64, hash.allSatisfy({ $0.isHexDigit }) else { return }
        for ext in ["rtf", "html"] {
            let url = richDir.appendingPathComponent(hash).appendingPathExtension(ext)
            if (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true {
                try? fm.removeItem(at: url)
            }
        }
    }

    private struct SavedClipboardImage: Sendable {
        let imagePath: String
        let pngData: Data
        let width: Int
        let height: Int
    }

    private nonisolated static func saveCompressedImage(from rawData: Data, into imagesDir: URL) -> SavedClipboardImage? {
        guard let source = CGImageSourceCreateWithData(rawData as CFData, nil),
              let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            return nil
        }

        let pngBuffer = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(pngBuffer, UTType.png.identifier as CFString, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(dest, cgImage, nil)
        guard CGImageDestinationFinalize(dest) else {
            return nil
        }
        let pngData = pngBuffer as Data

        try? FileManager.default.createDirectory(at: imagesDir, withIntermediateDirectories: true)
        let uuid = UUID().uuidString.lowercased()
        let imgURL = imagesDir.appendingPathComponent("\(uuid).png")
        let thumbURL = imagesDir.appendingPathComponent("\(uuid)_thumb.png")

        do {
            try pngData.write(to: imgURL, options: .atomic)
            if let thumbData = makeThumbnailPNG(from: source, maxDimension: 240) {
                try? thumbData.write(to: thumbURL, options: .atomic)
            }
            return SavedClipboardImage(
                imagePath: imgURL.path,
                pngData: pngData,
                width: cgImage.width,
                height: cgImage.height
            )
        } catch {
            return nil
        }
    }

    private nonisolated static func makeThumbnailPNG(from source: CGImageSource, maxDimension: Int) -> Data? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(1, maxDimension)
        ]
        guard let thumbCG = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return nil
        }
        let thumbBuffer = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(thumbBuffer, UTType.png.identifier as CFString, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(dest, thumbCG, nil)
        guard CGImageDestinationFinalize(dest) else {
            return nil
        }
        return thumbBuffer as Data
    }

    private nonisolated static func removeImageAndThumbFiles(at path: String) {
        let url = URL(fileURLWithPath: path)
        let base = url.deletingPathExtension().lastPathComponent
        let thumb = url.deletingLastPathComponent().appendingPathComponent("\(base)_thumb.png")
        for file in [url, thumb] {
            if (try? file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true {
                try? FileManager.default.removeItem(at: file)
            }
        }
    }

    private func removeImageAndThumb(at path: String) {
        let url = URL(fileURLWithPath: path).standardizedFileURL
        guard url.pathExtension.lowercased() == "png",
              url.deletingLastPathComponent().resolvingSymlinksInPath().path == imagesDir.resolvingSymlinksInPath().path,
              let rows = try? db.query("SELECT id FROM clipboard_items WHERE image_path = ? LIMIT 1;", params: [path]),
              rows.isEmpty else { return }
        Self.removeImageAndThumbFiles(at: path)
    }

    private func parseRow(_ row: SQLRow) -> ClipboardItem? {
        guard let id = row.int64("id"),
              let rawType = row.string("content_type"),
              let type = ClipboardContentType(rawValue: rawType),
              let hash = row.string("hash") else {
            return nil
        }
        let text = row.string("text_content") ?? ""
        let imagePath = row.string("image_path")
        var filePaths: [String] = []
        if let jsonStr = row.string("file_paths"),
           let data = jsonStr.data(using: .utf8),
           let decoded = try? JSONDecoder().decode([String].self, from: data) {
            filePaths = decoded
        }
        let sourceApp = row.string("source_app") ?? ""
        let createdTs = row.double("created_ts") ?? 0
        let isPinned = (row.int("is_pinned") ?? 0) != 0
        let snippetTitle = row.string("snippet_title")

        return ClipboardItem(
            id: id,
            contentType: type,
            textContent: text,
            imagePath: imagePath,
            filePaths: filePaths,
            sourceApp: sourceApp,
            createdAt: Date(timeIntervalSince1970: createdTs),
            isPinned: isPinned,
            snippetTitle: snippetTitle,
            hash: hash
        )
    }

    public nonisolated static func sha256(_ string: String) -> String {
        sha256Data(Data(string.utf8))
    }

    public nonisolated static func sha256Data(_ data: Data) -> String {
        let digest = SHA256.hash(data: data)
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    public nonisolated static func buildFTS5Query(_ input: String) -> String {
        let tokens = input
            .components(separatedBy: .whitespacesAndNewlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard !tokens.isEmpty else { return "" }
        return tokens
            .map { token in
                let escaped = token.replacingOccurrences(of: "\"", with: "\"\"")
                return "\"\(escaped)\"*"
            }
            .joined(separator: " ")
    }
}
