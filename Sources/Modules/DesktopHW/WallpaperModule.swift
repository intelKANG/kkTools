import Foundation
import AppKit
import Combine
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import CryptoKit

// MARK: - Models

public enum WallpaperCategory: String, CaseIterable, Codable, Hashable, Identifiable, Sendable {
    case newest
    case explore
    case vertical
    case bing
    case local
    case favorites

    public var id: String { rawValue }

    public var displayTitle: String {
        switch self {
        case .explore: return "精选"
        case .newest: return "最新"
        case .vertical: return "竖屏"
        case .bing: return "Bing"
        case .local: return "本地"
        case .favorites: return "收藏"
        }
    }

    public var iconName: String {
        switch self {
        case .explore: return "sparkles"
        case .newest: return "clock"
        case .vertical: return "rectangle.portrait"
        case .bing: return "globe.asia.australia"
        case .local: return "folder"
        case .favorites: return "heart"
        }
    }

    /// Verified `pap.er` GraphQL list IDs.
    public var paperListId: String? {
        switch self {
        case .explore: return "2244936390884196352"
        case .newest: return "2416408299759992832"
        case .vertical: return "2245081321414066176"
        case .bing, .local, .favorites: return nil
        }
    }
}

public enum WallpaperAutoSource: String, CaseIterable, Codable, Hashable, Identifiable, Sendable {
    case paperExplore
    case paperNewest
    case paperVertical
    case bing
    case localFolder

    public var id: String { rawValue }

    public var displayTitle: String {
        switch self {
        case .paperExplore: return "精选摄影"
        case .paperNewest: return "风景与极简"
        case .paperVertical: return "竖屏摄影"
        case .bing: return "Bing 每日 4K"
        case .localFolder: return "本地摄影目录"
        }
    }
}

public enum WallpaperRotateInterval: String, CaseIterable, Codable, Hashable, Identifiable, Sendable {
    case hourly
    case every3Hours
    case daily
    case onWake

    public var id: String { rawValue }

    public var displayTitle: String {
        switch self {
        case .hourly: return "每小时"
        case .every3Hours: return "每 3 小时"
        case .daily: return "每天"
        case .onWake: return "仅唤醒时"
        }
    }

    public var intervalSeconds: TimeInterval? {
        switch self {
        case .hourly: return 3600
        case .every3Hours: return 3 * 3600
        case .daily: return 24 * 3600
        case .onWake: return nil
        }
    }
}

public enum WallpaperTargetScope: Equatable, Hashable, Sendable {
    case allScreens
    case horizontalOnly
    case verticalOnly
    case screen(Int)

    public var displayTitle: String {
        switch self {
        case .allScreens: return "全部屏幕"
        case .horizontalOnly: return "仅横屏"
        case .verticalOnly: return "仅竖屏"
        case .screen(let idx): return "屏幕 \(idx + 1)"
        }
    }
}

public struct WallpaperScreenInfo: Identifiable, Equatable, Hashable, Sendable {
    public let index: Int
    public let name: String
    public let widthPx: Int
    public let heightPx: Int
    public let logicalWidth: Int
    public let logicalHeight: Int
    public let isVertical: Bool
    public let isMain: Bool

    public var id: Int { index }

    public var resolutionLabel: String {
        "\(widthPx)×\(heightPx)"
    }

    public var orientationLabel: String {
        isVertical ? "竖屏" : "横屏"
    }

    public init(
        index: Int,
        name: String,
        widthPx: Int,
        heightPx: Int,
        logicalWidth: Int,
        logicalHeight: Int,
        isVertical: Bool,
        isMain: Bool
    ) {
        self.index = index
        self.name = name
        self.widthPx = widthPx
        self.heightPx = heightPx
        self.logicalWidth = logicalWidth
        self.logicalHeight = logicalHeight
        self.isVertical = isVertical
        self.isMain = isMain
    }
}

public struct WallpaperItem: Identifiable, Codable, Equatable, Hashable, Sendable {
    public let id: String
    public let creator: String
    public let colorHex: String
    public let thumbURL: String?
    public let fullURL: String?
    public let localPath: String?
    public let isVertical: Bool
    public let title: String?
    public let source: String

    public init(
        id: String,
        creator: String,
        colorHex: String,
        thumbURL: String?,
        fullURL: String?,
        localPath: String?,
        isVertical: Bool,
        title: String? = nil,
        source: String = "paper"
    ) {
        self.id = id
        self.creator = creator
        self.colorHex = colorHex
        self.thumbURL = thumbURL
        self.fullURL = fullURL
        self.localPath = localPath
        self.isVertical = isVertical
        self.title = title
        self.source = source
    }

    public var displayName: String {
        if let title, !title.isEmpty {
            return title
        }
        return creator.isEmpty ? "精选壁纸" : creator
    }

    private enum CodingKeys: String, CodingKey {
        case id, creator, colorHex, thumbURL, fullURL, localPath, isVertical, title, source
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decode(String.self, forKey: .id)
        self.creator = try c.decodeIfPresent(String.self, forKey: .creator) ?? "精选壁纸"
        self.colorHex = try c.decodeIfPresent(String.self, forKey: .colorHex) ?? "#262626"
        self.thumbURL = try c.decodeIfPresent(String.self, forKey: .thumbURL)
        self.fullURL = try c.decodeIfPresent(String.self, forKey: .fullURL)
        self.localPath = try c.decodeIfPresent(String.self, forKey: .localPath)
        self.isVertical = try c.decodeIfPresent(Bool.self, forKey: .isVertical) ?? false
        self.title = try c.decodeIfPresent(String.self, forKey: .title)
        self.source = try c.decodeIfPresent(String.self, forKey: .source) ?? "paper"
    }
}

public enum WallpaperOnlineProvider: String, CaseIterable, Codable, Hashable, Identifiable, Sendable {
    case picsum
    case unsplash
    case pexels

    public var id: String { rawValue }

    public var displayTitle: String {
        switch self {
        case .picsum: return "Picsum 免 Key"
        case .unsplash: return "Unsplash 官方"
        case .pexels: return "Pexels 官方"
        }
    }
}

public struct WallpaperConfig: Codable, Equatable, Sendable {
    public var autoRotateEnabled: Bool
    public var rotateInterval: WallpaperRotateInterval
    public var activeSource: WallpaperAutoSource
    public var smartOrientationMatch: Bool
    public var localFolderPath: String?
    public var onlineProvider: WallpaperOnlineProvider
    public var unsplashAccessKey: String?
    public var pexelsApiKey: String?
    public var favorites: [WallpaperItem]
    public var recentAppliedIds: [String]

    public init(
        autoRotateEnabled: Bool = false,
        rotateInterval: WallpaperRotateInterval = .every3Hours,
        activeSource: WallpaperAutoSource = .paperExplore,
        smartOrientationMatch: Bool = true,
        localFolderPath: String? = nil,
        onlineProvider: WallpaperOnlineProvider = .picsum,
        unsplashAccessKey: String? = nil,
        pexelsApiKey: String? = nil,
        favorites: [WallpaperItem] = [],
        recentAppliedIds: [String] = []
    ) {
        self.autoRotateEnabled = autoRotateEnabled
        self.rotateInterval = rotateInterval
        self.activeSource = activeSource
        self.smartOrientationMatch = smartOrientationMatch
        self.localFolderPath = localFolderPath
        self.onlineProvider = onlineProvider
        self.unsplashAccessKey = unsplashAccessKey
        self.pexelsApiKey = pexelsApiKey
        self.favorites = favorites
        self.recentAppliedIds = recentAppliedIds
    }

    private enum CodingKeys: String, CodingKey {
        case autoRotateEnabled
        case rotateInterval
        case activeSource
        case smartOrientationMatch
        case localFolderPath
        case onlineProvider
        case unsplashAccessKey
        case pexelsApiKey
        case favorites
        case recentAppliedIds
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.autoRotateEnabled = try c.decodeIfPresent(Bool.self, forKey: .autoRotateEnabled) ?? false
        self.rotateInterval = try c.decodeIfPresent(WallpaperRotateInterval.self, forKey: .rotateInterval) ?? .every3Hours
        self.activeSource = try c.decodeIfPresent(WallpaperAutoSource.self, forKey: .activeSource) ?? .paperExplore
        self.smartOrientationMatch = try c.decodeIfPresent(Bool.self, forKey: .smartOrientationMatch) ?? true
        self.localFolderPath = try c.decodeIfPresent(String.self, forKey: .localFolderPath)
        self.unsplashAccessKey = try c.decodeIfPresent(String.self, forKey: .unsplashAccessKey)
        self.pexelsApiKey = try c.decodeIfPresent(String.self, forKey: .pexelsApiKey)
        if let explicit = try c.decodeIfPresent(WallpaperOnlineProvider.self, forKey: .onlineProvider) {
            self.onlineProvider = explicit
        } else if !(self.unsplashAccessKey?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true) {
            self.onlineProvider = .unsplash
        } else if !(self.pexelsApiKey?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true) {
            self.onlineProvider = .pexels
        } else {
            self.onlineProvider = .picsum
        }
        self.favorites = try c.decodeIfPresent([WallpaperItem].self, forKey: .favorites) ?? []
        self.recentAppliedIds = try c.decodeIfPresent([String].self, forKey: .recentAppliedIds) ?? []
    }
}

// MARK: - Wire DTOs (Unsplash, Pexels, Picsum, Bing & Legacy GraphQL Parser)

private struct PaperPhotosResponse: Decodable {
    struct DataBox: Decodable {
        let photos: PhotosPage?
    }
    struct PhotosPage: Decodable {
        let after: String?
        let before: String?
        let entries: [PaperPhotoEntry]
    }
    struct GraphQLError: Decodable {
        let message: String?
    }
    let data: DataBox?
    let errors: [GraphQLError]?
}

private struct PaperPhotoEntry: Decodable {
    struct URLs: Decodable {
        let wp: String?
        let thumb: String?
    }
    let id: String
    let type: String?
    let color: String?
    let creator: String?
    let urls: URLs?
}

private struct UnsplashPhotoDTO: Decodable {
    struct URLs: Decodable {
        let raw: String?
        let full: String?
        let regular: String?
        let small: String?
    }
    struct User: Decodable {
        let name: String?
    }
    let id: String
    let width: Int?
    let height: Int?
    let color: String?
    let description: String?
    let alt_description: String?
    let urls: URLs?
    let user: User?
}

private struct UnsplashSearchResponse: Decodable {
    let total_pages: Int?
    let results: [UnsplashPhotoDTO]?
}

private struct PexelsPhotosResponse: Decodable {
    struct Photo: Decodable {
        struct Src: Decodable {
            let original: String?
            let large2x: String?
            let large: String?
            let medium: String?
        }
        let id: Int
        let width: Int?
        let height: Int?
        let photographer: String?
        let avg_color: String?
        let alt: String?
        let src: Src?
    }
    let page: Int?
    let per_page: Int?
    let next_page: String?
    let photos: [Photo]?
}

private struct PicsumPhotoEntry: Decodable {
    let id: String
    let author: String?
    let width: Int
    let height: Int
    let download_url: String?
}

private struct BingArchiveResponse: Decodable {
    struct BingImage: Decodable {
        let startdate: String?
        let url: String?
        let urlbase: String?
        let copyright: String?
        let title: String?
        let hsh: String?
    }
    let images: [BingImage]?
}

// MARK: - WallpaperModule

@MainActor
public final class WallpaperModule: NSObject, ObservableObject, @preconcurrency KKModule {
    public let id: String = "wallpaper"
    public let name: String = "精选壁纸"
    public let icon: String = "photo.on.rectangle.angled"

    @Published public private(set) var isRunning: Bool = false
    @Published public var selectedCategory: WallpaperCategory = .newest
    @Published public private(set) var items: [WallpaperItem] = []
    @Published public private(set) var isLoading: Bool = false
    @Published public private(set) var isLoadingMore: Bool = false
    @Published public private(set) var canLoadMore: Bool = false
    @Published public private(set) var isApplyingId: String?
    @Published public private(set) var isRandomApplying: Bool = false
    @Published public private(set) var lastError: String?
    @Published public private(set) var currentWallpaperTitle: String?
    @Published public var searchQuery: String = ""
    @Published public var config: WallpaperConfig {
        didSet {
            guard !suppressConfigSideEffects, config != oldValue else { return }
            saveConfig()
            if config.autoRotateEnabled != oldValue.autoRotateEnabled
                || config.rotateInterval != oldValue.rotateInterval {
                reconcileAutoRotateSchedule()
            }
        }
    }
    @Published public private(set) var screens: [WallpaperScreenInfo] = []

    // MARK: - Constants & Storage Paths

    private nonisolated static let unsplashTopicBase = "https://api.unsplash.com/topics/wallpapers/photos"
    private nonisolated static let unsplashSearchBase = "https://api.unsplash.com/search/photos"
    private nonisolated static let pexelsCuratedBase = "https://api.pexels.com/v1/curated"
    private nonisolated static let pexelsSearchBase = "https://api.pexels.com/v1/search"
    private nonisolated static let picsumListBase = "https://picsum.photos/v2/list"
    private nonisolated static let bingEndpoint = URL(string: "https://www.bing.com/HPImageArchive.aspx?format=js&idx=0&n=8&mkt=zh-CN")!
    private nonisolated static let bingArchivePage2Endpoint = URL(string: "https://www.bing.com/HPImageArchive.aspx?format=js&idx=8&n=8&mkt=zh-CN")!
    private nonisolated static let hudNotificationName = Notification.Name("com.kang.kktool.ui.showHUD")

    private final class ThumbPruneCoordinator: @unchecked Sendable {
        private let queue = DispatchQueue(label: "com.kang.kktool.wallpaper.thumbprune", qos: .utility)
        private var writesSinceLastPrune: Int = 0
        private var lastPruneUptime: TimeInterval = 0

        func recordWriteAndPruneIfNeeded(
            thumbDir: URL,
            maxBytes: Int64,
            prune: @escaping @Sendable (URL, Int64) -> Void
        ) {
            queue.async { [weak self] in
                guard let self else { return }
                self.writesSinceLastPrune += 1
                let now = ProcessInfo.processInfo.systemUptime
                let shouldPrune = (self.writesSinceLastPrune >= 20) || (now - self.lastPruneUptime >= 30.0)
                guard shouldPrune else { return }
                self.writesSinceLastPrune = 0
                self.lastPruneUptime = now
                prune(thumbDir, maxBytes)
            }
        }
    }

    private nonisolated static let thumbPruneCoordinator = ThumbPruneCoordinator()
    private nonisolated static let maxCachedWallpapers = 30
    private nonisolated static let maxThumbCacheBytes: Int64 = 80 * 1024 * 1024 // 80 MB
    private nonisolated static let maxRecentIds = 50
    private nonisolated static let supportedLocalExtensions: Set<String> = [
        "jpg", "jpeg", "png", "heic", "webp", "tiff", "tif"
    ]

    private let kkRootDir: URL
    private let configFileURL: URL
    private let wallpaperCacheDir: URL
    private let thumbCacheDir: URL
    private let picturesSaveDir: URL

    private let session: URLSession
    private let thumbMemoryCache: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 64
        cache.totalCostLimit = 32 * 1024 * 1024 // ~32 MB max while Gallery UI is open
        return cache
    }()

    // Per-category pagination & in-session item cache
    private var categoryItemsCache: [WallpaperCategory: [WallpaperItem]] = [:]
    private var categoryNextCursor: [WallpaperCategory: String] = [:]
    private var categoryHasMore: [WallpaperCategory: Bool] = [:]

    // Active Tasks & Lifecycle Resources
    private var loadTask: Task<Void, Never>?
    private var loadMoreTask: Task<Void, Never>?
    private var autoRotateTimer: DispatchSourceTimer?
    private var wakeObserver: NSObjectProtocol?
    private var wakeDelayTask: Task<Void, Never>?
    private var screenParamsObserver: NSObjectProtocol?
    private var suppressConfigSideEffects: Bool = false

    private let timerQueue = DispatchQueue(label: "com.kang.kktool.wallpaper.timer", qos: .utility)

    // MARK: - Init

    public override init() {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let root = home.appendingPathComponent(".kktool", isDirectory: true)
        self.kkRootDir = root
        self.configFileURL = root.appendingPathComponent("wallpaper_config.json")
        self.wallpaperCacheDir = root.appendingPathComponent("wallpapers", isDirectory: true)
        self.thumbCacheDir = root.appendingPathComponent("wallpaper_thumbs", isDirectory: true)
        self.picturesSaveDir = home
            .appendingPathComponent("Pictures", isDirectory: true)
            .appendingPathComponent("kkTools Wallpapers", isDirectory: true)

        let urlConfig = URLSessionConfiguration.ephemeral
        urlConfig.timeoutIntervalForRequest = 15
        urlConfig.timeoutIntervalForResource = 45
        urlConfig.urlCache = nil // Disk/memory caching managed explicitly with strict caps
        urlConfig.httpAdditionalHeaders = [
            "User-Agent": "kkTools/1.5 (macOS)"
        ]
        self.session = URLSession(configuration: urlConfig)

        self.config = Self.loadConfigFromDisk(url: self.configFileURL)

        super.init()

        ensureDirectoriesExist()
        refreshScreens()
    }

    deinit {
        loadTask?.cancel()
        loadMoreTask?.cancel()
        wakeDelayTask?.cancel()
        autoRotateTimer?.cancel()
        if let obs = wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(obs)
        }
        if let obs = screenParamsObserver {
            NotificationCenter.default.removeObserver(obs)
        }
        session.invalidateAndCancel()
    }

    // MARK: - KKModule Lifecycle

    public func start() {
        guard !isRunning else { return }
        isRunning = true
        refreshScreens()
        installScreenObserver()
        reconcileAutoRotateSchedule()
    }

    public func stop() {
        guard isRunning else { return }
        isRunning = false

        loadTask?.cancel()
        loadTask = nil
        loadMoreTask?.cancel()
        loadMoreTask = nil
        wakeDelayTask?.cancel()
        wakeDelayTask = nil

        stopAutoRotateSchedule()
        removeScreenObserver()
        clearMemoryCache()
    }

    public func handleURL(_ url: URL) -> Bool {
        let scheme = url.scheme?.lowercased() ?? ""
        guard (scheme == "kktool" || scheme == "kktools"),
              url.host?.lowercased() == id else { return false }
        let action = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/")).lowercased()
        switch action {
        case "next", "random":
            applyRandomWallpaper()
            return true
        case "refresh":
            loadCategory(selectedCategory, forceRefresh: true)
            return true
        default:
            return false
        }
    }

    // MARK: - Hotkey & MCP Tools

    public var hotkeyActions: [KKHotkeyAction] {
        [
            KKHotkeyAction(
                id: "wallpaper.next",
                title: "随机更换壁纸",
                defaultKeyCode: nil,
                defaultModifiers: nil,
                handler: { [weak self] in
                    Task { @MainActor [weak self] in
                        self?.applyRandomWallpaper()
                    }
                }
            )
        ]
    }

    public var mcpTools: [KKMCPTool] {
        [
            KKMCPTool(
                name: "wallpaper_list",
                description: "查询精选壁纸列表（支持公开 4K 精选/最新/竖屏图库、Bing 每日 4K、本地目录、收藏夹）以及当前多显示器横竖屏信息。",
                inputSchema: [
                    "type": "object",
                    "properties": [
                        "category": [
                            "type": "string",
                            "enum": ["explore", "newest", "vertical", "bing", "local", "favorites"],
                            "description": "壁纸分类（默认 explore）"
                        ],
                        "limit": [
                            "type": "integer",
                            "description": "返回条目上限（默认 20，最大 50）"
                        ]
                    ]
                ],
                isWriteOperation: false,
                handler: { [weak self] args in
                    guard let self else { throw KKError("WallpaperModule 不可用") }
                    return try await self.handleMCPList(args)
                }
            ),
            KKMCPTool(
                name: "wallpaper_next",
                description: "随机更换一张壁纸；若开启横竖屏智能匹配，将自动为横屏匹配横屏壁纸、为竖屏匹配竖屏壁纸。",
                inputSchema: [
                    "type": "object",
                    "properties": [
                        "smart_orientation": [
                            "type": "boolean",
                            "description": "可选，覆盖横竖屏智能匹配开关"
                        ]
                    ]
                ],
                isWriteOperation: true,
                handler: { [weak self] args in
                    guard let self else { throw KKError("WallpaperModule 不可用") }
                    let overrideSmart = args["smart_orientation"] as? Bool
                    return try await self.applyRandomWallpaperAsync(smartOrientationOverride: overrideSmart, showHUD: true)
                }
            ),
            KKMCPTool(
                name: "wallpaper_set",
                description: "将指定壁纸（通过 id 或图片 URL / 本地路径）设置为桌面壁纸，可指定屏幕索引或全部屏幕。",
                inputSchema: [
                    "type": "object",
                    "properties": [
                        "id": [
                            "type": "string",
                            "description": "壁纸 ID（来自 wallpaper_list 或收藏夹）"
                        ],
                        "url": [
                            "type": "string",
                            "description": "远程图片 URL（https://...）或本地图片绝对路径"
                        ],
                        "screen_index": [
                            "type": "integer",
                            "description": "目标屏幕索引（从 0 开始，不填则应用到全部屏幕）"
                        ]
                    ]
                ],
                isWriteOperation: true,
                handler: { [weak self] args in
                    guard let self else { throw KKError("WallpaperModule 不可用") }
                    return try await self.handleMCPSet(args)
                }
            )
        ]
    }

    // MARK: - Public Screen & Config APIs

    public func refreshScreens() {
        let mainScreen = NSScreen.main
        screens = NSScreen.screens.enumerated().map { idx, screen in
            let frame = screen.frame
            let scale = max(screen.backingScaleFactor, 1.0)
            let wPx = Int((frame.width * scale).rounded())
            let hPx = Int((frame.height * scale).rounded())
            let localized = screen.localizedName.trimmingCharacters(in: .whitespacesAndNewlines)
            return WallpaperScreenInfo(
                index: idx,
                name: localized.isEmpty ? "显示器 \(idx + 1)" : localized,
                widthPx: wPx,
                heightPx: hPx,
                logicalWidth: Int(frame.width.rounded()),
                logicalHeight: Int(frame.height.rounded()),
                isVertical: frame.height > frame.width,
                isMain: screen == mainScreen
            )
        }
    }

    public func updateConfig(_ mutate: (inout WallpaperConfig) -> Void) {
        var next = config
        mutate(&next)
        config = next
    }

    public var hasUnsplashAccessKey: Bool {
        !(config.unsplashAccessKey?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
    }

    public var hasPexelsApiKey: Bool {
        !(config.pexelsApiKey?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
    }

    public var effectiveOnlineProvider: WallpaperOnlineProvider {
        switch config.onlineProvider {
        case .unsplash:
            return hasUnsplashAccessKey ? .unsplash : .picsum
        case .pexels:
            return hasPexelsApiKey ? .pexels : .picsum
        case .picsum:
            return .picsum
        }
    }

    public var supportsKeywordSearch: Bool {
        effectiveOnlineProvider == .unsplash || effectiveOnlineProvider == .pexels
    }

    public var activeProviderLabel: String {
        effectiveOnlineProvider.displayTitle
    }

    public func configureOnlineSource(
        provider: WallpaperOnlineProvider,
        unsplashKey: String?,
        pexelsKey: String?
    ) {
        let normUnsplash = unsplashKey?.trimmingCharacters(in: .whitespacesAndNewlines)
        let normPexels = pexelsKey?.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalUnsplash = (normUnsplash?.isEmpty == false) ? normUnsplash : nil
        let finalPexels = (normPexels?.isEmpty == false) ? normPexels : nil

        let resolvedProvider: WallpaperOnlineProvider
        switch provider {
        case .unsplash where finalUnsplash != nil: resolvedProvider = .unsplash
        case .pexels where finalPexels != nil: resolvedProvider = .pexels
        default: resolvedProvider = .picsum
        }

        config.onlineProvider = resolvedProvider
        config.unsplashAccessKey = finalUnsplash
        config.pexelsApiKey = finalPexels

        categoryItemsCache[.explore] = nil
        categoryItemsCache[.newest] = nil
        categoryItemsCache[.vertical] = nil
        categoryNextCursor[.explore] = nil
        categoryNextCursor[.newest] = nil
        categoryNextCursor[.vertical] = nil
        if !supportsKeywordSearch {
            searchQuery = ""
        }
        if selectedCategory == .explore || selectedCategory == .newest || selectedCategory == .vertical {
            loadCategory(selectedCategory, forceRefresh: true)
        }
        postHUD("已切换图源：\(resolvedProvider.displayTitle)", style: "success")
    }

    public func updatePexelsApiKey(_ rawKey: String?) {
        let trimmed = rawKey?.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalized = (trimmed?.isEmpty == false) ? trimmed : nil
        configureOnlineSource(
            provider: normalized != nil ? .pexels : (hasUnsplashAccessKey ? .unsplash : .picsum),
            unsplashKey: config.unsplashAccessKey,
            pexelsKey: normalized
        )
    }

    private func currentProviderCredentials() -> (provider: WallpaperOnlineProvider, apiKey: String?) {
        switch effectiveOnlineProvider {
        case .unsplash:
            return (.unsplash, config.unsplashAccessKey?.trimmingCharacters(in: .whitespacesAndNewlines))
        case .pexels:
            return (.pexels, config.pexelsApiKey?.trimmingCharacters(in: .whitespacesAndNewlines))
        case .picsum:
            return (.picsum, nil)
        }
    }

    public func submitSearch(_ rawQuery: String) {
        let trimmed = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        searchQuery = trimmed
        let target: WallpaperCategory
        switch selectedCategory {
        case .newest, .explore, .vertical:
            target = selectedCategory
        case .bing, .local, .favorites:
            target = .newest
        }
        categoryItemsCache[target] = nil
        categoryNextCursor[target] = nil
        loadCategory(target, forceRefresh: true)
    }

    public func clearMemoryCache() {
        thumbMemoryCache.removeAllObjects()
    }

    // MARK: - Public Gallery Loading & Pagination

    public func loadCategory(_ category: WallpaperCategory, forceRefresh: Bool = false) {
        selectedCategory = category
        lastError = nil
        loadTask?.cancel()
        loadMoreTask?.cancel()
        isLoadingMore = false

        if category == .favorites {
            isLoading = false
            items = config.favorites
            canLoadMore = false
            return
        }

        if !forceRefresh, let cached = categoryItemsCache[category], !cached.isEmpty {
            items = cached
            canLoadMore = categoryHasMore[category] ?? false
            isLoading = false
            return
        }

        isLoading = true
        if forceRefresh {
            categoryNextCursor[category] = nil
            categoryHasMore[category] = false
        }

        let currentLocalPath = config.localFolderPath
        let creds = currentProviderCredentials()
        let currentSearch = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let session = self.session

        loadTask = Task { [weak self] in
            guard let self else { return }
            do {
                let (fetched, nextCursor): ([WallpaperItem], String?)
                switch category {
                case .explore, .newest, .vertical:
                    let result = try await Self.fetchIndependentGalleryPage(
                        category: category,
                        page: 1,
                        provider: creds.provider,
                        apiKey: creds.apiKey,
                        searchQuery: currentSearch,
                        session: session
                    )
                    fetched = result.items
                    nextCursor = result.nextCursor
                case .bing:
                    fetched = try await Self.fetchBingWallpapers(session: session)
                    nextCursor = nil
                case .local:
                    if let folderPath = currentLocalPath, !folderPath.isEmpty {
                        fetched = await Self.scanLocalFolder(path: folderPath)
                    } else {
                        fetched = []
                    }
                    nextCursor = nil
                case .favorites:
                    fetched = self.config.favorites
                    nextCursor = nil
                }

                guard !Task.isCancelled else { return }
                self.categoryItemsCache[category] = fetched
                self.categoryNextCursor[category] = nextCursor
                self.categoryHasMore[category] = (nextCursor != nil && !fetched.isEmpty)

                if self.selectedCategory == category {
                    self.items = fetched
                    self.canLoadMore = self.categoryHasMore[category] ?? false
                    self.isLoading = false
                }
            } catch {
                guard !Task.isCancelled else { return }
                if self.selectedCategory == category {
                    self.isLoading = false
                    self.lastError = "加载「\(category.displayTitle)」失败：\(error.localizedDescription)"
                }
            }
        }
    }

    public func loadMore() {
        let category = selectedCategory
        guard !isLoading, !isLoadingMore else { return }
        guard (category == .explore || category == .newest || category == .vertical),
              let cursor = categoryNextCursor[category],
              let nextPage = Int(cursor),
              nextPage >= 2 else {
            canLoadMore = false
            return
        }

        isLoadingMore = true
        lastError = nil
        let creds = currentProviderCredentials()
        let currentSearch = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let session = self.session

        loadMoreTask?.cancel()
        loadMoreTask = Task { [weak self] in
            guard let self else { return }
            do {
                let result = try await Self.fetchIndependentGalleryPage(
                    category: category,
                    page: nextPage,
                    provider: creds.provider,
                    apiKey: creds.apiKey,
                    searchQuery: currentSearch,
                    session: session
                )
                guard !Task.isCancelled else { return }

                var merged = self.categoryItemsCache[category] ?? self.items
                var existingIds = Set(merged.map(\.id))
                for entry in result.items where !existingIds.contains(entry.id) {
                    merged.append(entry)
                    existingIds.insert(entry.id)
                }

                self.categoryItemsCache[category] = merged
                self.categoryNextCursor[category] = result.nextCursor
                let hasMore = result.nextCursor != nil && !result.items.isEmpty
                self.categoryHasMore[category] = hasMore

                if self.selectedCategory == category {
                    self.items = merged
                    self.canLoadMore = hasMore
                    self.isLoadingMore = false
                }
            } catch {
                guard !Task.isCancelled else { return }
                if self.selectedCategory == category {
                    self.isLoadingMore = false
                    self.lastError = "加载更多失败：\(error.localizedDescription)"
                }
            }
        }
    }

    // MARK: - Public Wallpaper Apply APIs

    /// Apply a specific wallpaper to a single screen (`targetScreenIndex`) or all screens (`nil`).
    public func applyWallpaper(_ item: WallpaperItem, targetScreenIndex: Int? = nil) {
        let scope: WallpaperTargetScope = targetScreenIndex.map { .screen($0) } ?? .allScreens
        applyWallpaper(item, scope: scope)
    }

    /// Apply a specific wallpaper to a screen scope (`.allScreens`, `.horizontalOnly`, `.verticalOnly`, `.screen(index)`).
    public func applyWallpaper(_ item: WallpaperItem, scope: WallpaperTargetScope) {
        Task { [weak self] in
            guard let self else { return }
            do {
                _ = try await self.applyWallpaperAsync(item, scope: scope, showHUD: true)
            } catch {
                self.lastError = error.localizedDescription
                self.postHUD("设置壁纸失败：\(error.localizedDescription)", style: "error")
            }
        }
    }

    /// Pick and apply a random wallpaper (with smart dual-monitor horizontal/vertical matching when enabled).
    public func applyRandomWallpaper() {
        guard !isRandomApplying else { return }
        Task { [weak self] in
            guard let self else { return }
            do {
                _ = try await self.applyRandomWallpaperAsync(smartOrientationOverride: nil, showHUD: true)
            } catch {
                self.lastError = error.localizedDescription
                self.postHUD("随机换图失败：\(error.localizedDescription)", style: "error")
            }
        }
    }

    /// Async core for applying a wallpaper to the given scope. Returns a JSON-serializable summary dictionary.
    @discardableResult
    public func applyWallpaperAsync(
        _ item: WallpaperItem,
        scope: WallpaperTargetScope = .allScreens,
        showHUD: Bool = false
    ) async throws -> [String: Any] {
        refreshScreens()
        let allScreens = NSScreen.screens
        guard !allScreens.isEmpty else {
            throw KKError("未检测到可用显示器")
        }

        let targetScreens = resolveTargetScreens(scope: scope, from: allScreens)
        guard !targetScreens.isEmpty else {
            throw KKError("没有符合「\(scope.displayTitle)」条件的显示器")
        }

        isApplyingId = item.id
        lastError = nil
        defer {
            if isApplyingId == item.id {
                isApplyingId = nil
            }
        }

        let jpegURL = try await Self.materializeWallpaperJPEG(
            for: item,
            cacheDir: wallpaperCacheDir,
            session: session
        )

        try applyImageURL(jpegURL, to: targetScreens)
        recordRecentApplied(ids: [item.id])
        currentWallpaperTitle = item.displayName

        let protected = Set(config.favorites.map { Self.sanitizedFileStem($0.id) })
        let cacheDir = wallpaperCacheDir
        Task.detached(priority: .utility) {
            Self.pruneWallpaperCache(
                cacheDir: cacheDir,
                protectedStems: protected,
                maxNonFavoriteCount: Self.maxCachedWallpapers
            )
        }

        let screenNames = targetScreens.map { $0.localizedName }
        if showHUD {
            let scopeText = scope == .allScreens ? "全部屏幕" : screenNames.joined(separator: "、")
            postHUD("已设为壁纸（\(scopeText)）", subtitle: item.displayName, style: "success")
        }

        return [
            "applied": true,
            "id": item.id,
            "creator": item.creator,
            "title": item.displayName,
            "filePath": jpegURL.path,
            "screens": screenNames
        ]
    }

    /// Smart dual-monitor orientation-aware auto-rotation:
    /// picks horizontal photos for horizontal displays and vertical photos from `pap.er` Vertical (or portrait local photos) for vertical displays.
    @discardableResult
    public func smartOrientationAutoRotate(showHUD: Bool = false) async throws -> [String: Any] {
        try await applyRandomWallpaperAsync(smartOrientationOverride: true, showHUD: showHUD)
    }

    @discardableResult
    public func applyRandomWallpaperAsync(
        smartOrientationOverride: Bool? = nil,
        showHUD: Bool = false
    ) async throws -> [String: Any] {
        refreshScreens()
        let allScreens = NSScreen.screens
        guard !allScreens.isEmpty else {
            throw KKError("未检测到可用显示器")
        }

        isRandomApplying = true
        lastError = nil
        defer { isRandomApplying = false }

        let useSmart = smartOrientationOverride ?? config.smartOrientationMatch
        let horizontalScreens = allScreens.filter { $0.frame.width >= $0.frame.height }
        let verticalScreens = allScreens.filter { $0.frame.height > $0.frame.width }

        if useSmart && !horizontalScreens.isEmpty && !verticalScreens.isEmpty {
            let hResolution = primaryResolutionString(for: horizontalScreens)
            async let hItemTask = nextRandomWallpaper(preferVertical: false, screenResolution: hResolution)
            async let vItemTask = nextRandomWallpaper(preferVertical: true, screenResolution: primaryResolutionString(for: verticalScreens))

            let hItem = try await hItemTask
            let vItem = try await vItemTask

            async let hFileTask = Self.materializeWallpaperJPEG(for: hItem, cacheDir: wallpaperCacheDir, session: session)
            async let vFileTask = Self.materializeWallpaperJPEG(for: vItem, cacheDir: wallpaperCacheDir, session: session)

            let hURL = try await hFileTask
            let vURL = try await vFileTask

            try applyImageURL(hURL, to: horizontalScreens)
            try applyImageURL(vURL, to: verticalScreens)

            recordRecentApplied(ids: [hItem.id, vItem.id])
            let summary = "横屏: \(hItem.displayName) · 竖屏: \(vItem.displayName)"
            currentWallpaperTitle = summary
            scheduleWallpaperCachePrune()

            if showHUD {
                postHUD("已智能匹配横竖屏壁纸", subtitle: summary, style: "success")
            }

            return [
                "applied": true,
                "smartOrientation": true,
                "summary": summary,
                "horizontal": [
                    "id": hItem.id,
                    "creator": hItem.creator,
                    "screens": horizontalScreens.map(\.localizedName)
                ],
                "vertical": [
                    "id": vItem.id,
                    "creator": vItem.creator,
                    "screens": verticalScreens.map(\.localizedName)
                ]
            ]
        } else {
            let onlyVertical = useSmart && horizontalScreens.isEmpty && !verticalScreens.isEmpty
            let preferVertical = onlyVertical || (!useSmart && config.activeSource == .paperVertical)
            let res = primaryResolutionString(for: allScreens)
            let picked = try await nextRandomWallpaper(preferVertical: preferVertical, screenResolution: res)
            let fileURL = try await Self.materializeWallpaperJPEG(for: picked, cacheDir: wallpaperCacheDir, session: session)
            try applyImageURL(fileURL, to: allScreens)

            recordRecentApplied(ids: [picked.id])
            currentWallpaperTitle = picked.displayName
            scheduleWallpaperCachePrune()

            if showHUD {
                postHUD("已更换壁纸", subtitle: picked.displayName, style: "success")
            }

            return [
                "applied": true,
                "smartOrientation": useSmart,
                "id": picked.id,
                "creator": picked.creator,
                "summary": picked.displayName,
                "screens": allScreens.map(\.localizedName)
            ]
        }
    }

    /// Fetch a fresh random wallpaper from the active source (or `pap.er` Vertical when `preferVertical == true`).
    public func nextRandomWallpaper(
        preferVertical: Bool? = nil,
        screenResolution: String = "5120x2880"
    ) async throws -> WallpaperItem {
        let recentSet = Set(config.recentAppliedIds)
        let creds = currentProviderCredentials()
        let session = self.session
        let wantVertical = preferVertical ?? (config.activeSource == .paperVertical)

        if wantVertical {
            // If user uses a local folder and has portrait photos, prefer those first
            if config.activeSource == .localFolder,
               let folder = config.localFolderPath, !folder.isEmpty {
                let localItems = await Self.scanLocalFolder(path: folder).filter { $0.isVertical }
                if let pick = Self.pickUnseenRandom(from: localItems, excluding: recentSet) {
                    return pick
                }
            }

            let randomPage = Int.random(in: 1...8)
            if let page = try? await Self.fetchIndependentGalleryPage(
                category: .vertical,
                page: randomPage,
                provider: creds.provider,
                apiKey: creds.apiKey,
                searchQuery: nil,
                session: session
            ), let pick = Self.pickUnseenRandom(from: page.items, excluding: recentSet) {
                return pick
            }
            let fallbackPage = try await Self.fetchIndependentGalleryPage(
                category: .vertical,
                page: 1,
                provider: creds.provider,
                apiKey: creds.apiKey,
                searchQuery: nil,
                session: session
            )
            if let pick = Self.pickUnseenRandom(from: fallbackPage.items, excluding: recentSet) {
                return pick
            }
            throw KKError("未能从竖屏图库获取到可用壁纸")
        }

        // Horizontal / General source selection
        switch config.activeSource {
        case .localFolder:
            if let folder = config.localFolderPath, !folder.isEmpty {
                let allLocal = await Self.scanLocalFolder(path: folder)
                let horizontalLocal = allLocal.filter { !$0.isVertical }
                if let pick = Self.pickUnseenRandom(from: horizontalLocal.isEmpty ? allLocal : horizontalLocal, excluding: recentSet) {
                    return pick
                }
            }
            return try await fetchRandomHorizontalFallback(recentSet: recentSet, provider: creds.provider, apiKey: creds.apiKey)

        case .bing:
            if let bingItems = try? await Self.fetchBingWallpapers(session: session),
               let pick = Self.pickUnseenRandom(from: bingItems, excluding: recentSet) {
                return pick
            }
            return try await fetchRandomHorizontalFallback(recentSet: recentSet, provider: creds.provider, apiKey: creds.apiKey)

        case .paperNewest:
            let randomPage = Int.random(in: 1...6)
            if let page = try? await Self.fetchIndependentGalleryPage(category: .newest, page: randomPage, provider: creds.provider, apiKey: creds.apiKey, searchQuery: nil, session: session),
               let pick = Self.pickUnseenRandom(from: page.items, excluding: recentSet) {
                return pick
            }
            return try await fetchRandomHorizontalFallback(recentSet: recentSet, provider: creds.provider, apiKey: creds.apiKey)

        case .paperExplore, .paperVertical:
            return try await fetchRandomHorizontalFallback(recentSet: recentSet, provider: creds.provider, apiKey: creds.apiKey)
        }
    }

    // MARK: - Public Favorites, Save & Local Folder APIs

    public func isFavorite(_ item: WallpaperItem) -> Bool {
        config.favorites.contains(where: { $0.id == item.id })
    }

    public func toggleFavorite(_ item: WallpaperItem) {
        if let idx = config.favorites.firstIndex(where: { $0.id == item.id }) {
            config.favorites.remove(at: idx)
            postHUD("已取消收藏", subtitle: item.displayName, style: "info")
        } else {
            config.favorites.insert(item, at: 0)
            postHUD("已添加到收藏", subtitle: item.displayName, style: "success")
        }
        if selectedCategory == .favorites {
            items = config.favorites
        }
    }

    public func saveToPictures(_ item: WallpaperItem) {
        let saveDir = picturesSaveDir
        let cacheDir = wallpaperCacheDir
        let session = self.session
        Task { [weak self] in
            guard let self else { return }
            do {
                let sourceJPEG = try await Self.materializeWallpaperJPEG(
                    for: item,
                    cacheDir: cacheDir,
                    session: session
                )
                let savedURL = try await Task.detached(priority: .userInitiated) { () throws -> URL in
                    let fm = FileManager.default
                    try fm.createDirectory(at: saveDir, withIntermediateDirectories: true)
                    let safeCreator = Self.sanitizedDisplayFilename(item.displayName)
                    let shortId = String(Self.sanitizedFileStem(item.id).prefix(10))
                    let fileName = "\(safeCreator)-\(shortId).jpg"
                    let destination = saveDir.appendingPathComponent(fileName)
                    if fm.contentsEqual(atPath: sourceJPEG.path, andPath: destination.path) { return destination }
                    return try PreservingFile.create(at: destination, numbered: true) {
                        try fm.copyItem(at: sourceJPEG, to: $0)
                    }
                }.value

                self.postHUD("已保存原图至图片目录", subtitle: savedURL.lastPathComponent, style: "success")
            } catch {
                self.lastError = "保存图片失败：\(error.localizedDescription)"
                self.postHUD("保存失败：\(error.localizedDescription)", style: "error")
            }
        }
    }

    public func chooseLocalFolder() {
        let panel = NSOpenPanel()
        panel.title = "选择本地壁纸目录"
        panel.message = "选择包含摄影作品或壁纸图片的文件夹，支持 JPG / PNG / HEIC / WebP。"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = false

        if let existing = config.localFolderPath, !existing.isEmpty {
            panel.directoryURL = URL(fileURLWithPath: existing, isDirectory: true)
        }

        let response = panel.runModal()
        guard response == .OK, let url = panel.url else { return }
        config.localFolderPath = url.path
        categoryItemsCache[.local] = nil
        loadCategory(.local, forceRefresh: true)
        postHUD("已设置本地壁纸目录", subtitle: url.lastPathComponent, style: "success")
    }

    // MARK: - Thumbnail Loading (Memory + 80MB Disk Cache)

    public func loadThumbnail(for item: WallpaperItem) async -> NSImage? {
        let key = item.id as NSString
        if let mem = thumbMemoryCache.object(forKey: key) {
            return mem
        }

        let thumbDir = thumbCacheDir
        let session = self.session
        let loaded = await Self.loadAndCacheThumbnail(
            for: item,
            thumbDir: thumbDir,
            session: session,
            maxPixelSize: item.isVertical ? 560 : 680
        )

        if let img = loaded {
            let cost = Int(img.size.width * img.size.height * 4)
            thumbMemoryCache.setObject(img, forKey: key, cost: max(cost, 1))
        }
        return loaded
    }

    // MARK: - Private Helpers: Auto-Rotation & Observers

    private func reconcileAutoRotateSchedule() {
        stopAutoRotateSchedule()
        guard isRunning, config.autoRotateEnabled else { return }

        // Always observe system wake when autoRotate is enabled
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.isRunning, self.config.autoRotateEnabled else { return }
                self.wakeDelayTask?.cancel()
                self.wakeDelayTask = Task { [weak self] in
                    try? await Task.sleep(nanoseconds: 2_500_000_000)
                    guard let self, !Task.isCancelled, self.isRunning, self.config.autoRotateEnabled else { return }
                    self.applyRandomWallpaper()
                }
            }
        }

        if let seconds = config.rotateInterval.intervalSeconds {
            let timer = DispatchSource.makeTimerSource(queue: timerQueue)
            timer.schedule(
                deadline: .now() + seconds,
                repeating: seconds,
                leeway: .seconds(60)
            )
            timer.setEventHandler { [weak self] in
                Task { @MainActor [weak self] in
                    guard let self, self.isRunning, self.config.autoRotateEnabled else { return }
                    self.applyRandomWallpaper()
                }
            }
            timer.resume()
            autoRotateTimer = timer
        }
    }

    private func stopAutoRotateSchedule() {
        autoRotateTimer?.cancel()
        autoRotateTimer = nil
        wakeDelayTask?.cancel()
        wakeDelayTask = nil
        if let obs = wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(obs)
            wakeObserver = nil
        }
    }

    private func installScreenObserver() {
        removeScreenObserver()
        screenParamsObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refreshScreens()
            }
        }
    }

    private func removeScreenObserver() {
        if let obs = screenParamsObserver {
            NotificationCenter.default.removeObserver(obs)
            screenParamsObserver = nil
        }
    }

    // MARK: - Private Helpers: Desktop Application & Resolution

    private func resolveTargetScreens(scope: WallpaperTargetScope, from allScreens: [NSScreen]) -> [NSScreen] {
        switch scope {
        case .allScreens:
            return allScreens
        case .horizontalOnly:
            return allScreens.filter { $0.frame.width >= $0.frame.height }
        case .verticalOnly:
            return allScreens.filter { $0.frame.height > $0.frame.width }
        case .screen(let index):
            guard allScreens.indices.contains(index) else { return [] }
            return [allScreens[index]]
        }
    }

    private func primaryResolutionString(for screens: [NSScreen]) -> String {
        guard let best = screens.max(by: {
            ($0.frame.width * $0.backingScaleFactor * $0.frame.height * $0.backingScaleFactor) <
            ($1.frame.width * $1.backingScaleFactor * $1.frame.height * $1.backingScaleFactor)
        }) else {
            return "5120x2880"
        }
        let scale = max(best.backingScaleFactor, 1.0)
        let w = Int((best.frame.width * scale).rounded())
        let h = Int((best.frame.height * scale).rounded())
        return "\(w)x\(h)"
    }

    private func applyImageURL(_ fileURL: URL, to targetScreens: [NSScreen]) throws {
        let options: [NSWorkspace.DesktopImageOptionKey: Any] = [
            .imageScaling: NSImageScaling.scaleProportionallyUpOrDown.rawValue,
            .allowClipping: true
        ]
        for screen in targetScreens {
            try NSWorkspace.shared.setDesktopImageURL(fileURL, for: screen, options: options)
        }
    }

    private func recordRecentApplied(ids: [String]) {
        var next = config.recentAppliedIds
        for id in ids {
            next.removeAll(where: { $0 == id })
            next.insert(id, at: 0)
        }
        if next.count > Self.maxRecentIds {
            next = Array(next.prefix(Self.maxRecentIds))
        }
        suppressConfigSideEffects = true
        config.recentAppliedIds = next
        suppressConfigSideEffects = false
        saveConfig()
    }

    private func scheduleWallpaperCachePrune() {
        let protected = Set(config.favorites.map { Self.sanitizedFileStem($0.id) })
        let cacheDir = wallpaperCacheDir
        Task.detached(priority: .utility) {
            Self.pruneWallpaperCache(
                cacheDir: cacheDir,
                protectedStems: protected,
                maxNonFavoriteCount: Self.maxCachedWallpapers
            )
        }
    }

    private func fetchRandomHorizontalFallback(
        recentSet: Set<String>,
        provider: WallpaperOnlineProvider,
        apiKey: String?
    ) async throws -> WallpaperItem {
        let randomPage = Int.random(in: 1...8)
        if let page = try? await Self.fetchIndependentGalleryPage(category: .explore, page: randomPage, provider: provider, apiKey: apiKey, searchQuery: nil, session: session),
           let pick = Self.pickUnseenRandom(from: page.items, excluding: recentSet) {
            return pick
        }
        if let page = try? await Self.fetchIndependentGalleryPage(category: .explore, page: 1, provider: provider, apiKey: apiKey, searchQuery: nil, session: session),
           let pick = Self.pickUnseenRandom(from: page.items, excluding: recentSet) {
            return pick
        }
        if let bingItems = try? await Self.fetchBingWallpapers(session: session),
           let pick = Self.pickUnseenRandom(from: bingItems, excluding: recentSet) {
            return pick
        }
        throw KKError("当前无可用在线壁纸，请检查网络连接")
    }

    private func postHUD(_ title: String, subtitle: String? = nil, style: String = "info") {
        var info: [String: Any] = [
            "title": title,
            "icon": icon,
            "style": style
        ]
        if let subtitle, !subtitle.isEmpty {
            info["subtitle"] = subtitle
        }
        NotificationCenter.default.post(name: Self.hudNotificationName, object: nil, userInfo: info)
    }

    // MARK: - MCP Handlers

    private func handleMCPList(_ args: [String: Any]) async throws -> [String: Any] {
        refreshScreens()
        let categoryRaw = (args["category"] as? String)?.lowercased() ?? selectedCategory.rawValue
        let category = WallpaperCategory(rawValue: categoryRaw) ?? .explore
        let limit = min(max((args["limit"] as? Int) ?? 20, 1), 50)

        let list: [WallpaperItem]
        switch category {
        case .favorites:
            list = config.favorites
        case .explore, .newest, .vertical:
            if let cached = categoryItemsCache[category], !cached.isEmpty {
                list = cached
            } else {
                let creds = currentProviderCredentials()
                let res = try await Self.fetchIndependentGalleryPage(
                    category: category,
                    page: 1,
                    provider: creds.provider,
                    apiKey: creds.apiKey,
                    searchQuery: nil,
                    session: session
                )
                categoryItemsCache[category] = res.items
                categoryNextCursor[category] = res.nextCursor
                categoryHasMore[category] = res.nextCursor != nil
                list = res.items
            }
        case .bing:
            if let cached = categoryItemsCache[.bing], !cached.isEmpty {
                list = cached
            } else {
                let res = try await Self.fetchBingWallpapers(session: session)
                categoryItemsCache[.bing] = res
                list = res
            }
        case .local:
            if let folder = config.localFolderPath, !folder.isEmpty {
                let res = await Self.scanLocalFolder(path: folder)
                categoryItemsCache[.local] = res
                list = res
            } else {
                list = []
            }
        }

        let sliced = Array(list.prefix(limit))
        let itemDicts: [[String: Any]] = sliced.map { item in
            var dict: [String: Any] = [
                "id": item.id,
                "creator": item.creator,
                "colorHex": item.colorHex,
                "isVertical": item.isVertical,
                "source": item.source,
                "isFavorite": isFavorite(item)
            ]
            if let title = item.title { dict["title"] = title }
            if let thumb = item.thumbURL { dict["thumbURL"] = thumb }
            if let full = item.fullURL { dict["fullURL"] = full }
            if let local = item.localPath { dict["localPath"] = local }
            return dict
        }

        let screenDicts: [[String: Any]] = screens.map { s in
            [
                "index": s.index,
                "name": s.name,
                "resolution": s.resolutionLabel,
                "isVertical": s.isVertical,
                "isMain": s.isMain
            ]
        }

        return [
            "category": category.rawValue,
            "count": itemDicts.count,
            "screens": screenDicts,
            "items": itemDicts
        ]
    }

    private func handleMCPSet(_ args: [String: Any]) async throws -> [String: Any] {
        let screenIndex = args["screen_index"] as? Int
        let scope: WallpaperTargetScope = screenIndex.map { .screen($0) } ?? .allScreens

        if let id = args["id"] as? String, !id.isEmpty {
            if let found = findKnownItem(byId: id) {
                return try await applyWallpaperAsync(found, scope: scope, showHUD: true)
            }
            throw KKError("未找到 ID 为「\(id)」的壁纸，请先调用 wallpaper_list 获取列表或直接传入 url。")
        }

        if let urlStr = args["url"] as? String, !urlStr.isEmpty {
            let trimmed = urlStr.trimmingCharacters(in: .whitespacesAndNewlines)
            let item: WallpaperItem
            if trimmed.hasPrefix("http://") || trimmed.hasPrefix("https://") {
                let hashId = "url-" + Self.sha256Prefix(trimmed)
                item = WallpaperItem(
                    id: hashId,
                    creator: URL(string: trimmed)?.host ?? "URL",
                    colorHex: "#262626",
                    thumbURL: trimmed,
                    fullURL: trimmed,
                    localPath: nil,
                    isVertical: false,
                    title: URL(string: trimmed)?.lastPathComponent,
                    source: "url"
                )
            } else {
                let expanded = NSString(string: trimmed).expandingTildeInPath
                guard FileManager.default.fileExists(atPath: expanded) else {
                    throw KKError("本地图片不存在：\(expanded)")
                }
                let hashId = "local-" + Self.sha256Prefix(expanded)
                let url = URL(fileURLWithPath: expanded)
                item = WallpaperItem(
                    id: hashId,
                    creator: url.deletingPathExtension().lastPathComponent,
                    colorHex: "#262626",
                    thumbURL: nil,
                    fullURL: nil,
                    localPath: expanded,
                    isVertical: Self.isLocalImageVertical(at: url),
                    title: url.deletingPathExtension().lastPathComponent,
                    source: "local"
                )
            }
            return try await applyWallpaperAsync(item, scope: scope, showHUD: true)
        }

        throw KKError("请提供 id 或 url 参数")
    }

    private func findKnownItem(byId id: String) -> WallpaperItem? {
        if let hit = items.first(where: { $0.id == id }) { return hit }
        if let hit = config.favorites.first(where: { $0.id == id }) { return hit }
        for cached in categoryItemsCache.values {
            if let hit = cached.first(where: { $0.id == id }) { return hit }
        }
        return nil
    }

    // MARK: - Persistence

    private func ensureDirectoriesExist() {
        let fm = FileManager.default
        try? fm.createDirectory(at: kkRootDir, withIntermediateDirectories: true)
        try? fm.createDirectory(at: wallpaperCacheDir, withIntermediateDirectories: true)
        try? fm.createDirectory(at: thumbCacheDir, withIntermediateDirectories: true)
    }

    private static func loadConfigFromDisk(url: URL) -> WallpaperConfig {
        guard let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode(WallpaperConfig.self, from: data) else {
            return WallpaperConfig()
        }
        return decoded
    }

    private func saveConfig() {
        ensureDirectoriesExist()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(config) else { return }
        try? data.write(to: configFileURL, options: .atomic)
    }

    /// Partition detected monitors into horizontal (`width >= height`) and vertical (`height > width`).
    public nonisolated static func partitionScreensByOrientation(
        _ screens: [WallpaperScreenInfo]
    ) -> (horizontal: [WallpaperScreenInfo], vertical: [WallpaperScreenInfo]) {
        (
            horizontal: screens.filter { !$0.isVertical },
            vertical: screens.filter { $0.isVertical }
        )
    }

    /// Parse a raw `pap.er` GraphQL `photos` response payload into `WallpaperItem` entries + next cursor.
    public nonisolated static func parsePaperPhotosResponse(
        _ data: Data,
        isVertical: Bool
    ) throws -> (items: [WallpaperItem], nextCursor: String?) {
        let decoded = try JSONDecoder().decode(PaperPhotosResponse.self, from: data)
        if let err = decoded.errors?.first?.message, !err.isEmpty {
            throw KKError("pap.er API 错误：\(err)")
        }

        let page = decoded.data?.photos
        let mapped: [WallpaperItem] = (page?.entries ?? []).compactMap { entry in
            guard let full = entry.urls?.wp ?? entry.urls?.thumb, !full.isEmpty else { return nil }
            let creator = (entry.creator ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return WallpaperItem(
                id: entry.id,
                creator: creator.isEmpty ? "pap.er" : creator,
                colorHex: entry.color ?? "#262626",
                thumbURL: entry.urls?.thumb ?? full,
                fullURL: full,
                localPath: nil,
                isVertical: isVertical,
                title: nil,
                source: "paper"
            )
        }
        return (mapped, page?.after)
    }

    /// Decode WebP/PNG/HEIC/JPEG bytes and encode to full-resolution JPEG bytes.
    public nonisolated static func convertImageDataToJPEG(_ data: Data, quality: Double = 0.94) throws -> Data {
        let cgImage = try decodeFullResolutionCGImage(from: data)
        let mutableData = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            mutableData,
            UTType.jpeg.identifier as CFString,
            1,
            nil
        ) else {
            throw KKError("无法创建 JPEG 内存写入目标")
        }
        let options: [CFString: Any] = [
            kCGImageDestinationLossyCompressionQuality: quality
        ]
        CGImageDestinationAddImage(destination, cgImage, options as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            throw KKError("JPEG 壁纸转码失败")
        }
        return mutableData as Data
    }

    /// Parse an Unsplash Official API v1 response (either `/topics/wallpapers/photos` array or `/search/photos` envelope).
    public nonisolated static func parseUnsplashPhotosResponse(
        _ data: Data,
        fallbackVertical: Bool,
        currentPage: Int
    ) throws -> (items: [WallpaperItem], nextCursor: String?) {
        let photos: [UnsplashPhotoDTO]
        let hasMorePages: Bool
        if let search = try? JSONDecoder().decode(UnsplashSearchResponse.self, from: data),
           let results = search.results {
            photos = results
            if let totalPages = search.total_pages {
                hasMorePages = currentPage < totalPages
            } else {
                hasMorePages = results.count >= 20
            }
        } else {
            let list = try JSONDecoder().decode([UnsplashPhotoDTO].self, from: data)
            photos = list
            hasMorePages = list.count >= 20
        }

        let mapped: [WallpaperItem] = photos.compactMap { photo in
            guard let full = photo.urls?.full ?? photo.urls?.raw ?? photo.urls?.regular, !full.isEmpty else {
                return nil
            }
            let thumb = photo.urls?.regular ?? photo.urls?.small ?? full
            let hex = (photo.color?.hasPrefix("#") == true && photo.color?.count == 7)
                ? photo.color!
                : "#1E293B"
            let author = (photo.user?.name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let rawTitle = (photo.alt_description ?? photo.description ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let isVert: Bool
            if let w = photo.width, let h = photo.height, w > 0, h > 0 {
                isVert = h > w
            } else {
                isVert = fallbackVertical
            }
            return WallpaperItem(
                id: "unsplash-\(photo.id)",
                creator: author.isEmpty ? "Unsplash" : author,
                colorHex: hex,
                thumbURL: thumb,
                fullURL: full,
                localPath: nil,
                isVertical: isVert,
                title: rawTitle.isEmpty ? nil : rawTitle,
                source: "unsplash"
            )
        }
        return (mapped, hasMorePages ? String(currentPage + 1) : nil)
    }

    /// Parse a Pexels Official API v1 (`curated` / `search`) response into `WallpaperItem` entries + next page cursor.
    public nonisolated static func parsePexelsPhotosResponse(
        _ data: Data,
        fallbackVertical: Bool
    ) throws -> (items: [WallpaperItem], nextCursor: String?) {
        let decoded = try JSONDecoder().decode(PexelsPhotosResponse.self, from: data)
        let mapped: [WallpaperItem] = (decoded.photos ?? []).compactMap { photo in
            guard let full = photo.src?.original ?? photo.src?.large2x ?? photo.src?.large, !full.isEmpty else {
                return nil
            }
            let thumb = photo.src?.large2x ?? photo.src?.large ?? photo.src?.medium ?? full
            let hex = (photo.avg_color?.hasPrefix("#") == true && photo.avg_color?.count == 7)
                ? photo.avg_color!
                : "#1E293B"
            let photographer = (photo.photographer ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let alt = (photo.alt ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let isVert: Bool
            if let w = photo.width, let h = photo.height, w > 0, h > 0 {
                isVert = h > w
            } else {
                isVert = fallbackVertical
            }
            return WallpaperItem(
                id: "pexels-\(photo.id)",
                creator: photographer.isEmpty ? "Pexels" : photographer,
                colorHex: hex,
                thumbURL: thumb,
                fullURL: full,
                localPath: nil,
                isVertical: isVert,
                title: alt.isEmpty ? nil : alt,
                source: "pexels"
            )
        }
        let nextCursor: String?
        if let nextURL = decoded.next_page, !nextURL.isEmpty {
            let cur = decoded.page ?? 1
            nextCursor = String(cur + 1)
        } else {
            nextCursor = nil
        }
        return (mapped, nextCursor)
    }

    /// Parse a Picsum (`picsum.photos/v2/list`, curated Unsplash photography) response into high-res `WallpaperItem` entries.
    public nonisolated static func parsePicsumListResponse(
        _ data: Data,
        forceVertical: Bool,
        currentPage: Int
    ) throws -> (items: [WallpaperItem], nextCursor: String?) {
        let entries = try JSONDecoder().decode([PicsumPhotoEntry].self, from: data)
        // Filter out tiny photos (< 1800px on long edge) to keep 4K/5K displays crisp.
        let highRes = entries.filter { max($0.width, $0.height) >= 1800 }
        let ordered: [PicsumPhotoEntry]
        if forceVertical {
            // Prefer native portrait shots first, then high-res shots cleanly server-cropped to 2:3 portrait.
            let nativePortrait = highRes.filter { $0.height > $0.width }
            let highResCroppable = highRes.filter { $0.height <= $0.width && $0.height >= 2000 }
            ordered = nativePortrait + highResCroppable
        } else {
            ordered = highRes.filter { $0.width >= $0.height }
        }

        let mapped: [WallpaperItem] = ordered.map { entry in
            let author = (entry.author ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let safeAuthor = author.isEmpty ? "Unsplash 精选" : author
            let thumbURL: String
            let fullURL: String
            if forceVertical {
                thumbURL = "https://picsum.photos/id/\(entry.id)/480/720"
                if entry.height > entry.width, let raw = entry.download_url, !raw.isEmpty {
                    fullURL = raw
                } else {
                    fullURL = "https://picsum.photos/id/\(entry.id)/2160/3240"
                }
            } else {
                thumbURL = "https://picsum.photos/id/\(entry.id)/720/450"
                if entry.width >= 3000 {
                    fullURL = "https://picsum.photos/id/\(entry.id)/3840/2160"
                } else if let raw = entry.download_url, !raw.isEmpty {
                    fullURL = raw
                } else {
                    fullURL = "https://picsum.photos/id/\(entry.id)/2560/1600"
                }
            }
            return WallpaperItem(
                id: "picsum-\(forceVertical ? "v-" : "")\(entry.id)",
                creator: safeAuthor,
                colorHex: "#1E293B",
                thumbURL: thumbURL,
                fullURL: fullURL,
                localPath: nil,
                isVertical: forceVertical,
                title: safeAuthor,
                source: "picsum"
            )
        }

        let nextCursor = (!entries.isEmpty && currentPage < 25) ? String(currentPage + 1) : nil
        return (mapped, nextCursor)
    }

    // MARK: - Network Clients (`nonisolated` — Unsplash Official + Pexels Official + Picsum Curated + Bing 4K)

    private nonisolated static func fetchIndependentGalleryPage(
        category: WallpaperCategory,
        page: Int,
        provider: WallpaperOnlineProvider,
        apiKey: String?,
        searchQuery: String?,
        session: URLSession
    ) async throws -> (items: [WallpaperItem], nextCursor: String?) {
        switch provider {
        case .unsplash:
            if let key = apiKey, !key.isEmpty {
                return try await fetchUnsplashPage(
                    category: category,
                    page: page,
                    accessKey: key,
                    searchQuery: searchQuery,
                    session: session
                )
            }
        case .pexels:
            if let key = apiKey, !key.isEmpty {
                return try await fetchPexelsPage(
                    category: category,
                    page: page,
                    apiKey: key,
                    searchQuery: searchQuery,
                    session: session
                )
            }
        case .picsum:
            break
        }

        // Zero-key default: Picsum (curated Unsplash editorial photography) with Bing 4K UHD automatic fallback
        do {
            let result = try await fetchPicsumPage(category: category, page: page, session: session)
            if !result.items.isEmpty {
                return result
            }
        } catch {
            if page == 1 && category != .vertical,
               let bingFallback = try? await fetchBingWallpapers(session: session),
               !bingFallback.isEmpty {
                return (bingFallback, nil)
            }
            throw error
        }

        if page == 1 && category != .vertical,
           let bingFallback = try? await fetchBingWallpapers(session: session),
           !bingFallback.isEmpty {
            return (bingFallback, nil)
        }
        return ([], nil)
    }

    private nonisolated static func fetchUnsplashPage(
        category: WallpaperCategory,
        page: Int,
        accessKey: String,
        searchQuery: String?,
        session: URLSession
    ) async throws -> (items: [WallpaperItem], nextCursor: String?) {
        let trimmedQuery = searchQuery?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let useSearch = !trimmedQuery.isEmpty
        var components = URLComponents(string: useSearch ? unsplashSearchBase : unsplashTopicBase)!
        var queryItems: [URLQueryItem] = [
            URLQueryItem(name: "page", value: String(max(1, page))),
            URLQueryItem(name: "per_page", value: "30"),
            URLQueryItem(name: "orientation", value: category == .vertical ? "portrait" : "landscape")
        ]
        if useSearch {
            queryItems.append(URLQueryItem(name: "query", value: trimmedQuery))
            queryItems.append(URLQueryItem(name: "content_filter", value: "high"))
        } else {
            queryItems.append(URLQueryItem(name: "order_by", value: category == .newest ? "latest" : "popular"))
        }
        components.queryItems = queryItems
        guard let url = components.url else {
            throw KKError("无效的 Unsplash 请求地址")
        }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("Client-ID \(accessKey)", forHTTPHeaderField: "Authorization")
        request.setValue("v1", forHTTPHeaderField: "Accept-Version")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw KKError("Unsplash 网络响应异常")
        }
        if http.statusCode == 401 {
            throw KKError("Unsplash Access Key 无效，请在右上角「图库来源」核对 Key")
        }
        if http.statusCode == 403 || http.statusCode == 429 {
            throw KKError("Unsplash 请求达到每小时额度上限（50 次/小时，约 1500 张），请稍后再试")
        }
        guard (200...299).contains(http.statusCode) else {
            throw KKError("Unsplash 服务异常 (HTTP \(http.statusCode))")
        }
        return try parseUnsplashPhotosResponse(data, fallbackVertical: category == .vertical, currentPage: page)
    }

    private nonisolated static func fetchPexelsPage(
        category: WallpaperCategory,
        page: Int,
        apiKey: String,
        searchQuery: String?,
        session: URLSession
    ) async throws -> (items: [WallpaperItem], nextCursor: String?) {
        let trimmedQuery = searchQuery?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let useSearch = !trimmedQuery.isEmpty || category == .newest || category == .vertical
        var components = URLComponents(string: useSearch ? pexelsSearchBase : pexelsCuratedBase)!
        var queryItems: [URLQueryItem] = [
            URLQueryItem(name: "per_page", value: "30"),
            URLQueryItem(name: "page", value: String(max(1, page)))
        ]
        if useSearch {
            let effectiveQuery: String
            if !trimmedQuery.isEmpty {
                effectiveQuery = trimmedQuery
            } else if category == .vertical {
                effectiveQuery = "minimal nature architecture aesthetic"
            } else {
                effectiveQuery = "minimal landscape architecture nature"
            }
            queryItems.append(URLQueryItem(name: "query", value: effectiveQuery))
            queryItems.append(URLQueryItem(name: "orientation", value: category == .vertical ? "portrait" : "landscape"))
            queryItems.append(URLQueryItem(name: "size", value: "large"))
        }
        components.queryItems = queryItems
        guard let url = components.url else {
            throw KKError("无效的 Pexels 请求地址")
        }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue(apiKey, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw KKError("Pexels 网络响应异常")
        }
        if http.statusCode == 401 || http.statusCode == 403 {
            throw KKError("Pexels API Key 无效或未授权，请在右上角「图源」中核对 Key")
        }
        if http.statusCode == 429 {
            throw KKError("Pexels 请求达到每小时配额上限，请稍后再试")
        }
        guard (200...299).contains(http.statusCode) else {
            throw KKError("Pexels 服务异常 (HTTP \(http.statusCode))")
        }
        let parsed = try parsePexelsPhotosResponse(data, fallbackVertical: category == .vertical)
        // On curated horizontal explore, keep landscape shots first so 16:10 grid stays clean.
        if category == .explore && trimmedQuery.isEmpty {
            let landscapes = parsed.items.filter { !$0.isVertical }
            if !landscapes.isEmpty {
                return (landscapes, parsed.nextCursor)
            }
        }
        return parsed
    }

    private nonisolated static func fetchPicsumPage(
        category: WallpaperCategory,
        page: Int,
        session: URLSession
    ) async throws -> (items: [WallpaperItem], nextCursor: String?) {
        // Offset pages per category so Explore / Newest / Vertical surface distinct editorial sets.
        let offset: Int
        switch category {
        case .explore: offset = 0
        case .newest: offset = 10
        case .vertical: offset = 4
        case .bing, .local, .favorites: return ([], nil)
        }
        let remotePage = max(1, page + offset)
        var components = URLComponents(string: picsumListBase)!
        components.queryItems = [
            URLQueryItem(name: "page", value: String(remotePage)),
            URLQueryItem(name: "limit", value: "30")
        ]
        guard let url = components.url else {
            throw KKError("无效的 Picsum 请求地址")
        }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            let code = (response as? HTTPURLResponse)?.statusCode ?? -1
            throw KKError("Picsum 图库服务异常 (HTTP \(code))")
        }
        return try parsePicsumListResponse(data, forceVertical: category == .vertical, currentPage: page)
    }

    private nonisolated static func fetchBingWallpapers(session: URLSession) async throws -> [WallpaperItem] {
        let page1 = try await fetchBingArchivePage(url: bingEndpoint, session: session)
        let page2 = (try? await fetchBingArchivePage(url: bingArchivePage2Endpoint, session: session)) ?? []
        var merged: [WallpaperItem] = []
        var seen = Set<String>()
        for item in (page1 + page2) where !seen.contains(item.id) {
            merged.append(item)
            seen.insert(item.id)
        }
        return merged
    }

    private nonisolated static func fetchBingArchivePage(url: URL, session: URLSession) async throws -> [WallpaperItem] {
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            let code = (response as? HTTPURLResponse)?.statusCode ?? -1
            throw KKError("Bing 壁纸服务异常 (HTTP \(code))")
        }

        let decoded = try JSONDecoder().decode(BingArchiveResponse.self, from: data)
        let baseHost = "https://www.bing.com"
        return (decoded.images ?? []).compactMap { img in
            guard let urlBase = img.urlbase, !urlBase.isEmpty else { return nil }
            let full = "\(baseHost)\(urlBase)_UHD.jpg"
            let thumb: String
            if let rel = img.url, !rel.isEmpty {
                thumb = rel.hasPrefix("http") ? rel : "\(baseHost)\(rel)"
            } else {
                thumb = "\(baseHost)\(urlBase)_1920x1080.jpg"
            }
            let dateTag = img.startdate ?? "daily"
            let hashSuffix = String((img.hsh ?? Self.sha256Prefix(urlBase)).prefix(8))
            let rawTitle = (img.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let copyright = (img.copyright ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let creatorText = copyright.isEmpty ? (rawTitle.isEmpty ? "Bing 每日壁纸" : rawTitle) : copyright

            return WallpaperItem(
                id: "bing-\(dateTag)-\(hashSuffix)",
                creator: creatorText,
                colorHex: "#1E293B",
                thumbURL: thumb,
                fullURL: full,
                localPath: nil,
                isVertical: false,
                title: rawTitle.isEmpty ? nil : rawTitle,
                source: "bing"
            )
        }
    }

    private nonisolated static func scanLocalFolder(path: String) async -> [WallpaperItem] {
        await Task.detached(priority: .userInitiated) {
            let folderURL = URL(fileURLWithPath: path, isDirectory: true)
            let fm = FileManager.default
            guard let urls = try? fm.contentsOfDirectory(
                at: folderURL,
                includingPropertiesForKeys: [.isRegularFileKey, .contentModificationDateKey],
                options: [.skipsHiddenFiles]
            ) else {
                return []
            }

            let candidates: [(url: URL, modDate: Date)] = urls.compactMap { url in
                let ext = url.pathExtension.lowercased()
                guard supportedLocalExtensions.contains(ext) else { return nil }
                let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .contentModificationDateKey])
                guard values?.isRegularFile == true else { return nil }
                return (url, values?.contentModificationDate ?? .distantPast)
            }.sorted { $0.modDate > $1.modDate }

            return candidates.map { entry in
                let url = entry.url
                let stem = url.deletingPathExtension().lastPathComponent
                let id = "local-" + sha256Prefix(url.path)
                let vertical = isLocalImageVertical(at: url)
                return WallpaperItem(
                    id: id,
                    creator: stem,
                    colorHex: "#1F2937",
                    thumbURL: nil,
                    fullURL: nil,
                    localPath: url.path,
                    isVertical: vertical,
                    title: stem,
                    source: "local"
                )
            }
        }.value
    }

    // MARK: - Image Decoding, WebP -> JPEG Materialization & Cache Management (`nonisolated`)

    /// Decodes downloaded WebP (or any image format) via `CGImageSource` / `NSImage` and persists a
    /// full-resolution high-quality JPEG under `~/.kktool/wallpapers/<id>.jpg` so macOS WallpaperAgent
    /// renders crisply across Spaces and restarts.
    private nonisolated static func materializeWallpaperJPEG(
        for item: WallpaperItem,
        cacheDir: URL,
        session: URLSession
    ) async throws -> URL {
        let stem = sanitizedFileStem(item.id)
        let targetURL = cacheDir.appendingPathComponent("\(stem).jpg")
        let fm = FileManager.default

        if fm.fileExists(atPath: targetURL.path),
           let attrs = try? fm.attributesOfItem(atPath: targetURL.path),
           let size = attrs[.size] as? Int64,
           size > 1024 {
            try? fm.setAttributes([.modificationDate: Date()], ofItemAtPath: targetURL.path)
            return targetURL
        }

        let rawData: Data
        if let localPath = item.localPath, !localPath.isEmpty {
            let localURL = URL(fileURLWithPath: localPath)
            rawData = try Data(contentsOf: localURL)
        } else if let fullStr = item.fullURL ?? item.thumbURL, let url = URL(string: fullStr) {
            let (data, response) = try await session.data(from: url)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                let code = (response as? HTTPURLResponse)?.statusCode ?? -1
                throw KKError("下载原图失败 (HTTP \(code))")
            }
            guard !data.isEmpty else {
                throw KKError("下载到的壁纸数据为空")
            }
            rawData = data
        } else {
            throw KKError("壁纸缺少有效的下载地址或本地路径")
        }

        return try await Task.detached(priority: .userInitiated) { () throws -> URL in
            try fm.createDirectory(at: cacheDir, withIntermediateDirectories: true)
            let cgImage = try decodeFullResolutionCGImage(from: rawData)
            let tmpURL = cacheDir.appendingPathComponent("\(stem).tmp-\(UUID().uuidString).jpg")

            guard let destination = CGImageDestinationCreateWithURL(
                tmpURL as CFURL,
                UTType.jpeg.identifier as CFString,
                1,
                nil
            ) else {
                throw KKError("无法创建 JPEG 图像写入目标")
            }

            let options: [CFString: Any] = [
                kCGImageDestinationLossyCompressionQuality: 0.94
            ]
            CGImageDestinationAddImage(destination, cgImage, options as CFDictionary)
            guard CGImageDestinationFinalize(destination) else {
                try? fm.removeItem(at: tmpURL)
                throw KKError("JPEG 壁纸转码写入失败")
            }

            do {
                _ = try fm.replaceItemAt(targetURL, withItemAt: tmpURL)
            } catch {
                if fm.fileExists(atPath: tmpURL.path) {
                    try fm.moveItem(at: tmpURL, to: targetURL)
                } else {
                    throw error
                }
            }
            return targetURL
        }.value
    }

    private nonisolated static func decodeFullResolutionCGImage(from data: Data) throws -> CGImage {
        if let source = CGImageSourceCreateWithData(data as CFData, nil) {
            let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
            let orientationRaw = (properties?[kCGImagePropertyOrientation] as? UInt32) ?? 1

            // When EXIF orientation != 1, CGImageSourceCreateThumbnailAtIndex with full pixel size applies the transform cleanly.
            if orientationRaw != 1,
               let w = properties?[kCGImagePropertyPixelWidth] as? Int,
               let h = properties?[kCGImagePropertyPixelHeight] as? Int,
               max(w, h) > 0 {
                let opts: [CFString: Any] = [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceShouldCacheImmediately: true,
                    kCGImageSourceThumbnailMaxPixelSize: max(w, h)
                ]
                if let oriented = CGImageSourceCreateThumbnailAtIndex(source, 0, opts as CFDictionary) {
                    return oriented
                }
            }

            if let image = CGImageSourceCreateImageAtIndex(source, 0, nil) {
                return image
            }
        }

        if let nsImage = NSImage(data: data),
           let cgImage = nsImage.cgImage(forProposedRect: nil, context: nil, hints: nil) {
            return cgImage
        }

        throw KKError("无法解码壁纸图像数据")
    }

    private nonisolated static func loadAndCacheThumbnail(
        for item: WallpaperItem,
        thumbDir: URL,
        session: URLSession,
        maxPixelSize: Int
    ) async -> NSImage? {
        let stem = sanitizedFileStem(item.id)
        let diskURL = thumbDir.appendingPathComponent("\(stem).jpg")
        let fm = FileManager.default

        if fm.fileExists(atPath: diskURL.path) {
            return await Task.detached(priority: .userInitiated) {
                try? fm.setAttributes([.modificationDate: Date()], ofItemAtPath: diskURL.path)
                guard let img = NSImage(contentsOf: diskURL) else { return nil }
                return img
            }.value
        }

        let rawData: Data?
        if let localPath = item.localPath, !localPath.isEmpty {
            let localURL = URL(fileURLWithPath: localPath)
            return await Task.detached(priority: .userInitiated) {
                guard let source = CGImageSourceCreateWithURL(localURL as CFURL, nil) else { return nil }
                return makeAndPersistThumbnail(source: source, diskURL: diskURL, thumbDir: thumbDir, maxPixelSize: maxPixelSize)
            }.value
        } else if let urlStr = (item.isVertical && item.source == "paper" ? (item.fullURL ?? item.thumbURL) : (item.thumbURL ?? item.fullURL)),
                  let url = URL(string: urlStr) {
            if let (data, response) = try? await session.data(from: url),
               let http = response as? HTTPURLResponse,
               (200...299).contains(http.statusCode) {
                rawData = data
            } else {
                rawData = nil
            }
        } else {
            rawData = nil
        }

        guard let data = rawData, !data.isEmpty else { return nil }
        return await Task.detached(priority: .userInitiated) {
            guard let source = CGImageSourceCreateWithData(data as CFData, nil) else {
                return NSImage(data: data)
            }
            return makeAndPersistThumbnail(source: source, diskURL: diskURL, thumbDir: thumbDir, maxPixelSize: maxPixelSize)
        }.value
    }

    private nonisolated static func makeAndPersistThumbnail(
        source: CGImageSource,
        diskURL: URL,
        thumbDir: URL,
        maxPixelSize: Int
    ) -> NSImage? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize
        ]
        guard let cgThumb = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return nil
        }

        let fm = FileManager.default
        try? fm.createDirectory(at: thumbDir, withIntermediateDirectories: true)
        let tmpURL = thumbDir.appendingPathComponent(".\(diskURL.lastPathComponent).tmp-\(UUID().uuidString)")
        if let dest = CGImageDestinationCreateWithURL(
            tmpURL as CFURL,
            UTType.jpeg.identifier as CFString,
            1,
            nil
        ) {
            let saveOpts: [CFString: Any] = [
                kCGImageDestinationLossyCompressionQuality: 0.82
            ]
            CGImageDestinationAddImage(dest, cgThumb, saveOpts as CFDictionary)
            if CGImageDestinationFinalize(dest) {
                do {
                    _ = try fm.replaceItemAt(diskURL, withItemAt: tmpURL)
                } catch {
                    if fm.fileExists(atPath: tmpURL.path) {
                        try? fm.moveItem(at: tmpURL, to: diskURL)
                    }
                    try? fm.removeItem(at: tmpURL)
                }
                thumbPruneCoordinator.recordWriteAndPruneIfNeeded(
                    thumbDir: thumbDir,
                    maxBytes: maxThumbCacheBytes
                ) { dir, budget in
                    pruneThumbCacheIfNeeded(thumbDir: dir, maxBytes: budget)
                }
            } else {
                try? fm.removeItem(at: tmpURL)
            }
        }

        return NSImage(cgImage: cgThumb, size: NSSize(width: cgThumb.width, height: cgThumb.height))
    }

    private nonisolated static func pruneWallpaperCache(
        cacheDir: URL,
        protectedStems: Set<String>,
        maxNonFavoriteCount: Int
    ) {
        let fm = FileManager.default
        guard let urls = try? fm.contentsOfDirectory(
            at: cacheDir,
            includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else { return }

        let deletable: [(url: URL, modDate: Date)] = urls.compactMap { url in
            guard url.pathExtension.lowercased() == "jpg" else { return nil }
            let stem = url.deletingPathExtension().lastPathComponent
            if protectedStems.contains(stem) { return nil }
            let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .isRegularFileKey])
            guard values?.isRegularFile == true else { return nil }
            return (url, values?.contentModificationDate ?? .distantPast)
        }.sorted { $0.modDate > $1.modDate }

        guard deletable.count > maxNonFavoriteCount else { return }
        for entry in deletable.dropFirst(maxNonFavoriteCount) {
            try? fm.removeItem(at: entry.url)
        }
    }

    private nonisolated static func pruneThumbCacheIfNeeded(thumbDir: URL, maxBytes: Int64) {
        let fm = FileManager.default
        guard let urls = try? fm.contentsOfDirectory(
            at: thumbDir,
            includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else { return }

        var entries: [(url: URL, size: Int64, modDate: Date)] = []
        var totalSize: Int64 = 0
        for url in urls {
            guard let vals = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey]),
                  vals.isRegularFile == true else { continue }
            let sz = Int64(vals.fileSize ?? 0)
            totalSize += sz
            entries.append((url, sz, vals.contentModificationDate ?? .distantPast))
        }

        guard totalSize > maxBytes else { return }
        // Evict oldest thumbnails down to 75% of budget to avoid pruning on every write
        let targetBytes = Int64(Double(maxBytes) * 0.75)
        entries.sort { $0.modDate < $1.modDate }
        for entry in entries {
            guard totalSize > targetBytes else { break }
            try? fm.removeItem(at: entry.url)
            totalSize -= entry.size
        }
    }

    private nonisolated static func isLocalImageVertical(at url: URL) -> Bool {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = props[kCGImagePropertyPixelWidth] as? Int,
              let height = props[kCGImagePropertyPixelHeight] as? Int else {
            return false
        }
        let orientation = (props[kCGImagePropertyOrientation] as? Int) ?? 1
        let swapped = (5...8).contains(orientation)
        return swapped ? (width > height) : (height > width)
    }

    private nonisolated static func pickUnseenRandom(
        from candidates: [WallpaperItem],
        excluding recentIds: Set<String>
    ) -> WallpaperItem? {
        guard !candidates.isEmpty else { return nil }
        let unseen = candidates.filter { !recentIds.contains($0.id) }
        if let pick = unseen.randomElement() {
            return pick
        }
        return candidates.randomElement()
    }

    private nonisolated static func sanitizedFileStem(_ raw: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        let cleaned = raw.unicodeScalars.map { allowed.contains($0) ? Character($0) : "_" }
        let str = String(cleaned)
        if str.isEmpty || str.count > 96 {
            return sha256Prefix(raw)
        }
        return str
    }

    private nonisolated static func sanitizedDisplayFilename(_ raw: String) -> String {
        let invalid = CharacterSet(charactersIn: "/:\\?%*|\"<>")
        let trimmed = raw
            .components(separatedBy: invalid)
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let clipped = String(trimmed.prefix(48)).trimmingCharacters(in: .whitespacesAndNewlines)
        return clipped.isEmpty ? "wallpaper" : clipped
    }

    private nonisolated static func sha256Prefix(_ input: String) -> String {
        let digest = SHA256.hash(data: Data(input.utf8))
        return digest.prefix(12).map { String(format: "%02x", $0) }.joined()
    }
}
