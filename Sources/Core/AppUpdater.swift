import AppKit
import CryptoKit
import Foundation

// MARK: - Update Models

public enum UpdateMirrorMode: String, CaseIterable, Identifiable, Codable, Sendable {
    case china
    case github

    public var id: String { rawValue }

    public var displayTitle: String {
        switch self {
        case .china: return "中国大陆镜像优先"
        case .github: return "GitHub 直连优先"
        }
    }

    public var subtitle: String {
        switch self {
        case .china:
            return "优先通过中国大陆 CDN / 加速镜像检查与下载，失败自动回退 GitHub 官方源，并强制 SHA-256 校验。"
        case .github:
            return "优先直连 GitHub Raw 与 Releases 官方源，不可达时自动回退至中国大陆加速镜像。"
        }
    }

    public static func resolved(from raw: String) -> UpdateMirrorMode {
        UpdateMirrorMode(rawValue: raw.lowercased()) ?? .china
    }
}

public struct UpdateReleaseInfo: Codable, Equatable, Sendable {
    public let version: String
    public let build: Int
    public let tag: String
    public let publishedAt: String
    public let minMacOS: String
    public let assetName: String
    public let downloadURL: String
    public let sha256: String
    public let sizeBytes: Int64
    public let releaseNotes: String

    public init(
        version: String,
        build: Int = 0,
        tag: String = "",
        publishedAt: String = "",
        minMacOS: String = "14.0",
        assetName: String = "",
        downloadURL: String,
        sha256: String = "",
        sizeBytes: Int64 = 0,
        releaseNotes: String = ""
    ) {
        self.version = version
        self.build = build
        self.tag = tag.isEmpty ? "v\(version)" : tag
        self.publishedAt = publishedAt
        self.minMacOS = minMacOS
        self.assetName = assetName
        self.downloadURL = downloadURL
        self.sha256 = sha256
        self.sizeBytes = sizeBytes
        self.releaseNotes = releaseNotes
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let rawVersion = try c.decode(String.self, forKey: .version)
        self.version = rawVersion.trimmingCharacters(in: CharacterSet(charactersIn: "vV \n\t"))
        self.build = try c.decodeIfPresent(Int.self, forKey: .build) ?? 0
        self.tag = try c.decodeIfPresent(String.self, forKey: .tag) ?? "v\(self.version)"
        self.publishedAt = try c.decodeIfPresent(String.self, forKey: .publishedAt) ?? ""
        self.minMacOS = try c.decodeIfPresent(String.self, forKey: .minMacOS) ?? "14.0"
        self.assetName = try c.decodeIfPresent(String.self, forKey: .assetName) ?? ""
        self.downloadURL = try c.decode(String.self, forKey: .downloadURL)
        self.sha256 = (try c.decodeIfPresent(String.self, forKey: .sha256) ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        self.sizeBytes = try c.decodeIfPresent(Int64.self, forKey: .sizeBytes) ?? 0
        self.releaseNotes = try c.decodeIfPresent(String.self, forKey: .releaseNotes) ?? ""
    }
}

public struct UpdateEndpoint: Equatable, Sendable {
    public let name: String
    public let url: URL
    public let isGitHubAPI: Bool
    public let isChinaMirror: Bool

    public init(name: String, url: URL, isGitHubAPI: Bool = false, isChinaMirror: Bool = false) {
        self.name = name
        self.url = url
        self.isGitHubAPI = isGitHubAPI
        self.isChinaMirror = isChinaMirror
    }
}

public enum UpdateState: Equatable {
    case idle
    case checking(sourceName: String)
    case upToDate(checkedAt: Date, sourceName: String)
    case available(UpdateReleaseInfo, sourceName: String)
    case downloading(UpdateReleaseInfo, progress: Double, sourceName: String)
    case verifying(UpdateReleaseInfo)
    case readyToInstall(UpdateReleaseInfo, extractedAppPath: String)
    case installing(UpdateReleaseInfo)
    case failed(message: String)
}

// MARK: - AppUpdater (Pure-Native China-Mirror-First Auto-Updater)

@MainActor
public final class AppUpdater: ObservableObject {
    public static let shared = AppUpdater()

    public nonisolated static let githubRepo = "intelKANG/kkTools"
    public nonisolated static let githubRepoURL = URL(string: "https://github.com/intelKANG/kkTools")!
    public nonisolated static let githubReleasesURL = URL(string: "https://github.com/intelKANG/kkTools/releases")!
    public nonisolated static let expectedBundleIdentifier = "com.kang.kktool"
    public nonisolated static let autoCheckIntervalSeconds: TimeInterval = 12 * 3600

    private nonisolated static let rawManifestURLString = "https://raw.githubusercontent.com/intelKANG/kkTools/main/updates/latest.json"
    private nonisolated static let githubLatestAPIURLString = "https://api.github.com/repos/intelKANG/kkTools/releases/latest"

    @Published public private(set) var state: UpdateState = .idle
    @Published public private(set) var lastUsedSourceName: String? = nil

    private var activeTask: Task<Void, Never>?
    private var periodicTimer: Timer?
    private var initialCheckScheduled = false

    public var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.7.2"
    }

    public var availableRelease: UpdateReleaseInfo? {
        switch state {
        case .available(let info, _),
             .downloading(let info, _, _),
             .verifying(let info),
             .readyToInstall(let info, _),
             .installing(let info):
            return info
        default:
            return nil
        }
    }

    public var isBusy: Bool {
        switch state {
        case .checking, .downloading, .verifying, .installing:
            return true
        default:
            return false
        }
    }

    public init() {}

    deinit {
        periodicTimer?.invalidate()
        activeTask?.cancel()
    }

    // MARK: - Mirror Endpoint Planning (China Mainland Primary + GitHub Secondary)

    public nonisolated static func manifestEndpoints(mode: UpdateMirrorMode) -> [UpdateEndpoint] {
        let chinaMirrors: [UpdateEndpoint] = [
            UpdateEndpoint(
                name: "中国镜像 · EdgeOne",
                url: URL(string: "https://edgeone.gh-proxy.org/\(rawManifestURLString)")!,
                isGitHubAPI: false,
                isChinaMirror: true
            ),
            UpdateEndpoint(
                name: "中国镜像 · gh-proxy CDN",
                url: URL(string: "https://cdn.gh-proxy.org/\(rawManifestURLString)")!,
                isGitHubAPI: false,
                isChinaMirror: true
            ),
            UpdateEndpoint(
                name: "中国镜像 · ghfast",
                url: URL(string: "https://ghfast.top/\(rawManifestURLString)")!,
                isGitHubAPI: false,
                isChinaMirror: true
            ),
            UpdateEndpoint(
                name: "中国镜像 · jsDelivr CN",
                url: URL(string: "https://jsd.onmicrosoft.cn/gh/\(githubRepo)@main/updates/latest.json")!,
                isGitHubAPI: false,
                isChinaMirror: true
            ),
            UpdateEndpoint(
                name: "CDN 镜像 · jsDelivr",
                url: URL(string: "https://cdn.jsdelivr.net/gh/\(githubRepo)@main/updates/latest.json")!,
                isGitHubAPI: false,
                isChinaMirror: true
            )
        ]

        let githubOfficial: [UpdateEndpoint] = [
            UpdateEndpoint(
                name: mode == .china ? "GitHub Raw (备用)" : "GitHub Raw",
                url: URL(string: rawManifestURLString)!,
                isGitHubAPI: false,
                isChinaMirror: false
            ),
            UpdateEndpoint(
                name: mode == .china ? "GitHub Releases API (备用)" : "GitHub Releases API",
                url: URL(string: githubLatestAPIURLString)!,
                isGitHubAPI: true,
                isChinaMirror: false
            )
        ]

        switch mode {
        case .china:
            return chinaMirrors + githubOfficial
        case .github:
            return githubOfficial + chinaMirrors
        }
    }

    public nonisolated static func downloadEndpoints(for githubAssetURL: URL, mode: UpdateMirrorMode) -> [UpdateEndpoint] {
        let raw = githubAssetURL.absoluteString
        let chinaMirrors: [UpdateEndpoint] = [
            ("中国镜像 · EdgeOne", "https://edgeone.gh-proxy.org/\(raw)"),
            ("中国镜像 · gh-proxy CDN", "https://cdn.gh-proxy.org/\(raw)"),
            ("中国镜像 · ghfast", "https://ghfast.top/\(raw)")
        ].compactMap { name, str in
            guard let u = URL(string: str) else { return nil }
            return UpdateEndpoint(name: name, url: u, isGitHubAPI: false, isChinaMirror: true)
        }

        let direct = UpdateEndpoint(
            name: mode == .china ? "GitHub 官方直连 (备用)" : "GitHub 官方直连",
            url: githubAssetURL,
            isGitHubAPI: false,
            isChinaMirror: false
        )

        switch mode {
        case .china:
            return chinaMirrors + [direct]
        case .github:
            return [direct] + chinaMirrors
        }
    }

    // MARK: - SemVer Comparison & Manifest Parsing (Pure Helpers)

    public nonisolated static func normalizedVersionComponents(_ version: String) -> [Int] {
        let cleaned = version
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "vV"))
            .split(separator: "-", maxSplits: 1)
            .first
            .map(String.init) ?? ""
        return cleaned.split(separator: ".").map { seg in
            let digits = seg.prefix(while: { $0.isNumber })
            return Int(digits) ?? 0
        }
    }

    public nonisolated static func compareVersions(_ lhs: String, _ rhs: String) -> ComparisonResult {
        let a = normalizedVersionComponents(lhs)
        let b = normalizedVersionComponents(rhs)
        let count = max(a.count, b.count)
        for idx in 0..<count {
            let av = idx < a.count ? a[idx] : 0
            let bv = idx < b.count ? b[idx] : 0
            if av < bv { return .orderedAscending }
            if av > bv { return .orderedDescending }
        }
        return .orderedSame
    }

    public nonisolated static func isNewerVersion(_ remote: String, than current: String) -> Bool {
        compareVersions(remote, current) == .orderedDescending
    }

    public nonisolated static func isValidSHA256Hex(_ value: String) -> Bool {
        value.count == 64 && value.allSatisfy { $0.isASCII && $0.isHexDigit }
    }

    public nonisolated static func validatedArchiveFilename(for downloadURL: URL) -> String? {
        switch downloadURL.pathExtension.lowercased() {
        case "dmg":
            return "update.dmg"
        case "zip":
            return "update.zip"
        default:
            return nil
        }
    }

    public nonisolated static func isAllowedDownloadURL(_ urlString: String) -> Bool {
        guard let url = URL(string: urlString),
              url.scheme?.lowercased() == "https",
              url.host?.lowercased() == "github.com",
              url.user == nil,
              url.password == nil,
              !url.pathComponents.contains(".."),
              url.standardized.path.lowercased().hasPrefix("/intelkang/kktools/"),
              validatedArchiveFilename(for: url) != nil else {
            return false
        }
        return true
    }

    public nonisolated static func parseTeamIdentifier(fromCodesignOutput output: String) -> String? {
        for rawLine in output.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard line.hasPrefix("TeamIdentifier=") else { continue }
            let value = String(line.dropFirst("TeamIdentifier=".count))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !value.isEmpty,
                  value.lowercased() != "not set",
                  value.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) else {
                return nil
            }
            return value
        }
        return nil
    }

    public nonisolated static func currentBundleTeamIdentifier(bundleURL: URL = Bundle.main.bundleURL) -> String? {
        let res = SubprocessRunner.run("/usr/bin/codesign", arguments: ["-dvv", bundleURL.path], timeout: 10)
        return parseTeamIdentifier(fromCodesignOutput: res.stderr + "\n" + res.stdout)
    }

    public nonisolated static func codesignVerifyArguments(forAppAt appPath: String, expectedTeamID: String?) -> [String] {
        if let teamID = expectedTeamID,
           !teamID.isEmpty,
           teamID.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) {
            let requirement = "anchor apple generic and identifier \"\(expectedBundleIdentifier)\" and certificate leaf[subject.OU] = \"\(teamID)\""
            return ["--verify", "--deep", "--strict", "-R", requirement, appPath]
        }
        return ["--verify", "--deep", "--strict", appPath]
    }

    public nonisolated static func parseManifestData(_ data: Data, isGitHubAPI: Bool) -> UpdateReleaseInfo? {
        if !isGitHubAPI {
            if let decoded = try? JSONDecoder().decode(UpdateReleaseInfo.self, from: data),
               !decoded.version.isEmpty,
               isAllowedDownloadURL(decoded.downloadURL),
               isValidSHA256Hex(decoded.sha256) {
                return decoded
            }
            return nil
        }

        // GitHub Releases API fallback payload parsing
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tagName = obj["tag_name"] as? String else {
            return nil
        }
        let version = tagName.trimmingCharacters(in: CharacterSet(charactersIn: "vV \n\t"))
        guard !version.isEmpty else { return nil }

        let assets = obj["assets"] as? [[String: Any]] ?? []
        let chosenAsset = assets.first(where: { asset in
            let name = (asset["name"] as? String ?? "").lowercased()
            return name.hasSuffix(".dmg") && name.contains("kktools")
        }) ?? assets.first(where: { asset in
            (asset["name"] as? String ?? "").lowercased().hasSuffix(".dmg")
        }) ?? assets.first(where: { asset in
            let name = (asset["name"] as? String ?? "").lowercased()
            return name.hasSuffix(".zip") && name.contains("kktools")
        }) ?? assets.first(where: { asset in
            (asset["name"] as? String ?? "").lowercased().hasSuffix(".zip")
        })

        guard let asset = chosenAsset,
              let downloadURL = asset["browser_download_url"] as? String,
              isAllowedDownloadURL(downloadURL) else {
            return nil
        }

        let assetName = asset["name"] as? String ?? "kkTools-\(tagName)-arm64.dmg"
        let sizeBytes = (asset["size"] as? NSNumber)?.int64Value ?? 0
        let publishedAt = obj["published_at"] as? String ?? ""
        let body = obj["body"] as? String ?? ""
        let digestField = (asset["digest"] as? String ?? "")
            .replacingOccurrences(of: "sha256:", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()

        return UpdateReleaseInfo(
            version: version,
            build: 0,
            tag: tagName,
            publishedAt: publishedAt,
            minMacOS: "14.0",
            assetName: assetName,
            downloadURL: downloadURL,
            sha256: isValidSHA256Hex(digestField) ? digestField : "",
            sizeBytes: sizeBytes,
            releaseNotes: body
        )
    }

    public nonisolated static func sha256Hex(ofFileAt url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while autoreleasepool(invoking: {
            let chunk = handle.readData(ofLength: 262_144)
            if chunk.isEmpty { return false }
            hasher.update(data: chunk)
            return true
        }) {}
        let digest = hasher.finalize()
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    // MARK: - Automatic Background Schedule

    public func startAutomaticChecksIfEnabled() {
        guard !initialCheckScheduled else { return }
        initialCheckScheduled = true

        // First-launch / periodic check after 8 seconds so startup remains instant
        DispatchQueue.main.asyncAfter(deadline: .now() + 8.0) { [weak self] in
            guard let self else { return }
            let settings = SettingsStore.shared
            guard settings.autoCheckUpdates else { return }
            let now = Date().timeIntervalSince1970
            let last = settings.lastUpdateCheckTimestamp
            if last <= 0 || (now - last) >= Self.autoCheckIntervalSeconds {
                self.checkForUpdates(manual: false)
            }
        }

        periodicTimer?.invalidate()
        let timer = Timer(timeInterval: Self.autoCheckIntervalSeconds, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, SettingsStore.shared.autoCheckUpdates, !self.isBusy else { return }
                self.checkForUpdates(manual: false)
            }
        }
        timer.tolerance = 300
        RunLoop.main.add(timer, forMode: .common)
        periodicTimer = timer
    }

    public func handleAutoUpdateToggleChanged(enabled: Bool) {
        if !enabled {
            if case .installing = state { return }
            activeTask?.cancel()
            activeTask = nil
            switch state {
            case .checking, .downloading, .verifying:
                state = .idle
            default:
                break
            }
            return
        }

        if case .idle = state {
            let now = Date().timeIntervalSince1970
            let last = SettingsStore.shared.lastUpdateCheckTimestamp
            if last <= 0 || (now - last) >= Self.autoCheckIntervalSeconds {
                checkForUpdates(manual: false)
            }
        }
    }

    // MARK: - Check For Updates

    public func checkForUpdates(manual: Bool) {
        if isBusy { return }
        let mode = UpdateMirrorMode.resolved(from: SettingsStore.shared.updateMirrorMode)
        let endpoints = Self.manifestEndpoints(mode: mode)
        let localVersion = currentVersion

        activeTask?.cancel()
        activeTask = Task { [weak self] in
            guard let self else { return }
            var lastErrorSummary = "所有更新源均无法连接，请检查网络或切换更新源"

            for ep in endpoints {
                if Task.isCancelled {
                    self.state = .idle
                    return
                }
                self.state = .checking(sourceName: ep.name)

                do {
                    let data = try await Self.fetchManifestBytes(from: ep)
                    if Task.isCancelled {
                        self.state = .idle
                        return
                    }
                    guard let info = Self.parseManifestData(data, isGitHubAPI: ep.isGitHubAPI) else {
                        lastErrorSummary = "\(ep.name) 返回的更新清单格式无效"
                        continue
                    }

                    let checkedAt = Date()
                    SettingsStore.shared.lastUpdateCheckTimestamp = checkedAt.timeIntervalSince1970
                    self.lastUsedSourceName = ep.name

                    if Self.isNewerVersion(info.version, than: localVersion) {
                        self.state = .available(info, sourceName: ep.name)
                        if !manual && info.version != SettingsStore.shared.skippedUpdateVersion {
                            if SettingsStore.shared.autoCheckUpdates {
                                await self.performDownloadAndPrepare(
                                    info,
                                    silent: true,
                                    fallbackSourceName: ep.name
                                )
                            } else {
                                NotificationCenter.default.post(
                                    name: .kkShowHUD,
                                    object: nil,
                                    userInfo: [
                                        "title": "发现新版本 kkTools v\(info.version)",
                                        "subtitle": "可在「设置」一键更新（\(ep.name)）",
                                        "icon": "arrow.down.circle.fill",
                                        "style": "info"
                                    ]
                                )
                            }
                        }
                    } else {
                        self.state = .upToDate(checkedAt: checkedAt, sourceName: ep.name)
                        if manual {
                            HUDToast.shared.show(
                                "当前已是最新版本 v\(localVersion)（\(ep.name)）",
                                style: .success
                            )
                        }
                    }
                    return
                } catch is CancellationError {
                    self.state = .idle
                    return
                } catch {
                    if Task.isCancelled {
                        self.state = .idle
                        return
                    }
                    lastErrorSummary = "\(ep.name)：\(error.localizedDescription)"
                    continue
                }
            }

            if Task.isCancelled {
                self.state = .idle
                return
            }

            if manual {
                self.state = .failed(message: lastErrorSummary)
                HUDToast.shared.show("检查更新失败：\(lastErrorSummary)", style: .warning)
            } else {
                // Silent background failure never disturbs the user with a scary error banner
                self.state = .idle
            }
        }
    }

    public func skipVersion(_ version: String) {
        SettingsStore.shared.skippedUpdateVersion = version
        state = .idle
        HUDToast.shared.show("已跳过版本 v\(version)", style: .info)
    }

    // MARK: - Download, Verify SHA-256 & Extract

    public func downloadAndPrepareUpdate(_ release: UpdateReleaseInfo) {
        if isBusy { return }
        activeTask?.cancel()
        activeTask = Task { [weak self] in
            guard let self else { return }
            await self.performDownloadAndPrepare(release, silent: false, fallbackSourceName: nil)
        }
    }

    private func performDownloadAndPrepare(
        _ release: UpdateReleaseInfo,
        silent: Bool,
        fallbackSourceName: String?
    ) async {
        guard Self.isAllowedDownloadURL(release.downloadURL),
              let canonicalURL = URL(string: release.downloadURL),
              let archiveFilename = Self.validatedArchiveFilename(for: canonicalURL) else {
            if silent, let src = fallbackSourceName {
                state = .available(release, sourceName: src)
            } else {
                state = .failed(message: "更新包下载地址无效或不受信任")
            }
            return
        }

        let mode = UpdateMirrorMode.resolved(from: SettingsStore.shared.updateMirrorMode)
        let endpoints = Self.downloadEndpoints(for: canonicalURL, mode: mode)

        let stagingRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("kktools-update-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: stagingRoot, withIntermediateDirectories: true)
        let archiveDest = stagingRoot.appendingPathComponent(archiveFilename)

        var downloadedOK = false
        var lastError = "所有镜像均下载失败"

        for ep in endpoints {
            if Task.isCancelled {
                try? FileManager.default.removeItem(at: stagingRoot)
                self.state = .idle
                return
            }
            try? FileManager.default.removeItem(at: archiveDest)
            self.state = .downloading(release, progress: 0, sourceName: ep.name)

            do {
                try await Self.downloadArchive(from: ep.url, to: archiveDest) { [weak self] progress in
                    Task { @MainActor [weak self] in
                        guard let self else { return }
                        if case .downloading(let rel, _, let src) = self.state {
                            self.state = .downloading(rel, progress: progress, sourceName: src)
                        }
                    }
                }

                if Task.isCancelled {
                    try? FileManager.default.removeItem(at: stagingRoot)
                    self.state = .idle
                    return
                }

                self.state = .verifying(release)
                if !release.sha256.isEmpty {
                    guard Self.isValidSHA256Hex(release.sha256) else {
                        try? FileManager.default.removeItem(at: archiveDest)
                        lastError = "更新清单 SHA-256 格式无效"
                        continue
                    }
                    let actualHash = try await Task.detached(priority: .userInitiated) {
                        try Self.sha256Hex(ofFileAt: archiveDest)
                    }.value
                    if Task.isCancelled {
                        try? FileManager.default.removeItem(at: stagingRoot)
                        self.state = .idle
                        return
                    }
                    if actualHash.lowercased() != release.sha256.lowercased() {
                        try? FileManager.default.removeItem(at: archiveDest)
                        lastError = "\(ep.name) 文件校验不匹配，已自动切换下一节点"
                        continue
                    }
                }

                self.lastUsedSourceName = ep.name
                downloadedOK = true
                break
            } catch is CancellationError {
                try? FileManager.default.removeItem(at: stagingRoot)
                self.state = .idle
                return
            } catch {
                try? FileManager.default.removeItem(at: archiveDest)
                if Task.isCancelled {
                    try? FileManager.default.removeItem(at: stagingRoot)
                    self.state = .idle
                    return
                }
                lastError = "\(ep.name)：\(error.localizedDescription)"
                continue
            }
        }

        if Task.isCancelled {
            try? FileManager.default.removeItem(at: stagingRoot)
            self.state = .idle
            return
        }

        guard downloadedOK else {
            try? FileManager.default.removeItem(at: stagingRoot)
            if silent, let src = fallbackSourceName {
                self.state = .available(release, sourceName: src)
            } else {
                self.state = .failed(message: lastError)
                HUDToast.shared.show("下载更新失败：\(lastError)", style: .error)
            }
            return
        }

        // Extract (.dmg or .zip) & verify code signature off the main thread
        self.state = .verifying(release)
        let extractDir = stagingRoot.appendingPathComponent("extracted", isDirectory: true)
        let expectedTeamID = Self.currentBundleTeamIdentifier()
        let verification = await Task.detached(priority: .userInitiated) { () -> Result<URL, Error> in
            do {
                if Task.isCancelled { return .failure(CancellationError()) }
                try FileManager.default.createDirectory(at: extractDir, withIntermediateDirectories: true)
                let appURL: URL
                if archiveDest.pathExtension.lowercased() == "dmg" {
                    let attachRes = SubprocessRunner.run(
                        "/usr/bin/hdiutil",
                        arguments: ["attach", "-nobrowse", "-readonly", "-noverify", "-plist", archiveDest.path],
                        timeout: 120
                    )
                    guard attachRes.exitCode == 0,
                          let plistData = attachRes.stdout.data(using: .utf8),
                          let plistObj = try? PropertyListSerialization.propertyList(from: plistData, format: nil) as? [String: Any],
                          let entities = plistObj["system-entities"] as? [[String: Any]],
                          let mountPoint = entities.compactMap({ $0["mount-point"] as? String }).first else {
                        return .failure(KKError("挂载 DMG 镜像失败：\(attachRes.stderr)"))
                    }
                    defer {
                        _ = SubprocessRunner.run("/usr/bin/hdiutil", arguments: ["detach", mountPoint, "-force"], timeout: 30)
                    }

                    if Task.isCancelled { return .failure(CancellationError()) }

                    let mountURL = URL(fileURLWithPath: mountPoint, isDirectory: true)
                    let mountedCandidate = mountURL.appendingPathComponent("kkTools.app", isDirectory: true)
                    let sourceAppURL: URL
                    if FileManager.default.fileExists(atPath: mountedCandidate.path) {
                        sourceAppURL = mountedCandidate
                    } else if let found = try FileManager.default.contentsOfDirectory(
                        at: mountURL,
                        includingPropertiesForKeys: nil
                    ).first(where: { $0.pathExtension == "app" }) {
                        sourceAppURL = found
                    } else {
                        return .failure(KKError("DMG 镜像内未找到 kkTools.app"))
                    }

                    let copiedAppURL = extractDir.appendingPathComponent("kkTools.app", isDirectory: true)
                    let copyRes = SubprocessRunner.run("/usr/bin/ditto", arguments: [sourceAppURL.path, copiedAppURL.path], timeout: 120)
                    guard copyRes.exitCode == 0 else {
                        return .failure(KKError("提取 kkTools.app 失败：\(copyRes.stderr)"))
                    }
                    appURL = copiedAppURL
                } else {
                    let dittoRes = SubprocessRunner.run("/usr/bin/ditto", arguments: ["-x", "-k", archiveDest.path, extractDir.path], timeout: 120)
                    guard dittoRes.exitCode == 0 else {
                        return .failure(KKError("解压更新包失败：\(dittoRes.stderr)"))
                    }

                    let candidate = extractDir.appendingPathComponent("kkTools.app", isDirectory: true)
                    if FileManager.default.fileExists(atPath: candidate.path) {
                        appURL = candidate
                    } else if let found = try FileManager.default.contentsOfDirectory(
                        at: extractDir,
                        includingPropertiesForKeys: nil
                    ).first(where: { $0.pathExtension == "app" }) {
                        appURL = found
                    } else {
                        return .failure(KKError("更新包内未找到 kkTools.app"))
                    }
                }

                if Task.isCancelled { return .failure(CancellationError()) }

                let plistURL = appURL.appendingPathComponent("Contents/Info.plist")
                guard let plistData = try? Data(contentsOf: plistURL),
                      let plistObj = try? PropertyListSerialization.propertyList(from: plistData, format: nil) as? [String: Any],
                      let bundleID = plistObj["CFBundleIdentifier"] as? String,
                      bundleID == Self.expectedBundleIdentifier else {
                    return .failure(KKError("更新包 Bundle ID 校验失败"))
                }

                guard let version = plistObj["CFBundleShortVersionString"] as? String,
                      version == release.version else {
                    return .failure(KKError("下载的更新包版本与发布版本不一致"))
                }
                let verifyArgs = Self.codesignVerifyArguments(forAppAt: appURL.path, expectedTeamID: expectedTeamID)
                let signRes = SubprocessRunner.run("/usr/bin/codesign", arguments: verifyArgs, timeout: 30)
                guard signRes.exitCode == 0 else {
                    return .failure(KKError("更新包签名校验失败：\(signRes.stderr)"))
                }

                return .success(appURL)
            } catch {
                return .failure(error)
            }
        }.value

        if Task.isCancelled {
            try? FileManager.default.removeItem(at: stagingRoot)
            self.state = .idle
            return
        }

        switch verification {
        case .success(let appURL):
            self.state = .readyToInstall(release, extractedAppPath: appURL.path)
            if silent {
                NotificationCenter.default.post(
                    name: .kkShowHUD,
                    object: nil,
                    userInfo: [
                        "title": "kkTools v\(release.version) 已下载就绪",
                        "subtitle": "可在「设置」重启安装，或退出时自动更新",
                        "icon": "arrow.down.circle.fill",
                        "style": "success"
                    ]
                )
            } else {
                HUDToast.shared.show("v\(release.version) 已就绪，点击「重启并安装」即可完成升级", style: .success)
            }
        case .failure(let err):
            try? FileManager.default.removeItem(at: stagingRoot)
            if silent, let src = fallbackSourceName {
                self.state = .available(release, sourceName: src)
            } else {
                self.state = .failed(message: err.localizedDescription)
                HUDToast.shared.show("更新包验证失败：\(err.localizedDescription)", style: .error)
            }
        }
    }

    // MARK: - Atomic Install & Relaunch

    public func installPreparedUpdateAndRelaunch() {
        guard case .readyToInstall(let release, let extractedAppPath) = state else { return }
        if spawnInstallScript(release: release, extractedAppPath: extractedAppPath, relaunch: true) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                NSApp.terminate(nil)
            }
        }
    }

    public func installPreparedUpdateOnQuitIfReady() {
        guard SettingsStore.shared.autoCheckUpdates else { return }
        guard case .readyToInstall(let release, let extractedAppPath) = state else { return }
        _ = spawnInstallScript(release: release, extractedAppPath: extractedAppPath, relaunch: false)
    }

    @discardableResult
    private func spawnInstallScript(
        release: UpdateReleaseInfo,
        extractedAppPath: String,
        relaunch: Bool
    ) -> Bool {
        let sourceURL = URL(fileURLWithPath: extractedAppPath, isDirectory: true)
        guard FileManager.default.fileExists(atPath: sourceURL.path) else {
            state = .failed(message: "临时更新文件已失效，请重新下载")
            return false
        }

        let targetURL = resolveInstallDestinationURL()
        let parentDir = targetURL.deletingLastPathComponent()
        guard FileManager.default.isWritableFile(atPath: parentDir.path) else {
            if relaunch {
                state = .failed(message: "目标目录 \(parentDir.path) 不可写，请手动移入 /Applications")
                NSWorkspace.shared.activateFileViewerSelecting([sourceURL])
            }
            return false
        }

        state = .installing(release)

        let scriptURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("kktools-apply-update-\(UUID().uuidString).sh")
        let stagingRoot = sourceURL.deletingLastPathComponent().deletingLastPathComponent()
        let pid = ProcessInfo.processInfo.processIdentifier
        let relaunchLine = relaunch ? "/usr/bin/open -a \"$DST_APP\" || true" : "# relaunch skipped on quit"

        let script = """
        #!/bin/sh
        set -eu
        OLD_PID=\(pid)
        SRC_APP=\(Self.shellQuote(sourceURL.path))
        DST_APP=\(Self.shellQuote(targetURL.path))
        BAK_APP="${DST_APP}.bak-\(UUID().uuidString)"
        STAGING_DIR=\(Self.shellQuote(stagingRoot.path))

        i=0
        while kill -0 "$OLD_PID" 2>/dev/null && [ "$i" -lt 40 ]; do
            sleep 0.25
            i=$((i + 1))
        done

        if kill -0 "$OLD_PID" 2>/dev/null || [ -e "$BAK_APP" ] || [ -L "$BAK_APP" ]; then
            exit 1
        fi
        if [ -d "$DST_APP" ]; then
            mv "$DST_APP" "$BAK_APP"
        fi

        if mv "$SRC_APP" "$DST_APP"; then
            rm -rf "$BAK_APP"
        else
            if [ -d "$BAK_APP" ]; then
                mv "$BAK_APP" "$DST_APP" || true
            fi
            exit 1
        fi

        /usr/bin/xattr -dr com.apple.quarantine "$DST_APP" 2>/dev/null || true

        APPEX="$DST_APP/Contents/PlugIns/kkToolsFinder.appex"
        if [ -d "$APPEX" ]; then
            /usr/bin/pluginkit -a "$APPEX" 2>/dev/null || true
            /usr/bin/pluginkit -e use -i com.kang.kktool.findersync 2>/dev/null || true
        fi

        \(relaunchLine)
        rm -rf "$STAGING_DIR" "$0" 2>/dev/null || true
        """

        do {
            try script.write(to: scriptURL, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: scriptURL.path)

            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/bin/sh")
            proc.arguments = [scriptURL.path]
            proc.standardOutput = FileHandle.nullDevice
            proc.standardError = FileHandle.nullDevice
            try proc.run()
            return true
        } catch {
            state = .failed(message: "启动安装脚本失败：\(error.localizedDescription)")
            return false
        }
    }

    private func resolveInstallDestinationURL() -> URL {
        let currentBundle = Bundle.main.bundleURL
        let path = currentBundle.path
        if path.hasSuffix(".app"),
           !path.contains("/AppTranslocation/"),
           !path.hasPrefix("/Volumes/"),
           FileManager.default.isWritableFile(atPath: currentBundle.deletingLastPathComponent().path) {
            return currentBundle
        }
        return URL(fileURLWithPath: "/Applications/kkTools.app", isDirectory: true)
    }

    // MARK: - Networking & Subprocess Helpers

    private nonisolated static func fetchManifestBytes(from endpoint: UpdateEndpoint) async throws -> Data {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 8
        config.timeoutIntervalForResource = 10
        config.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        let session = URLSession(configuration: config)
        defer { session.finishTasksAndInvalidate() }

        var req = URLRequest(url: endpoint.url)
        req.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        req.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
        req.setValue("kkTools-Updater/1.6", forHTTPHeaderField: "User-Agent")
        if endpoint.isGitHubAPI {
            req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        } else {
            req.setValue("application/json", forHTTPHeaderField: "Accept")
        }

        let (data, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            let code = (response as? HTTPURLResponse)?.statusCode ?? -1
            throw KKError("HTTP \(code)")
        }
        if let contentType = http.value(forHTTPHeaderField: "Content-Type")?.lowercased(),
           contentType.contains("text/html") {
            throw KKError("镜像返回了非 JSON 页面")
        }
        return data
    }

    private nonisolated static func downloadArchive(
        from url: URL,
        to destination: URL,
        onProgress: @escaping @Sendable (Double) -> Void
    ) async throws {
        try Task.checkCancellation()
        let taskBox = DownloadTaskBox()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                let delegate = ArchiveDownloadDelegate(
                    destination: destination,
                    onProgress: onProgress,
                    onFinish: { result in
                        continuation.resume(with: result)
                    }
                )
                let config = URLSessionConfiguration.ephemeral
                config.timeoutIntervalForRequest = 20
                config.timeoutIntervalForResource = 180
                config.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
                let session = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
                delegate.session = session

                var req = URLRequest(url: url)
                req.setValue("kkTools-Updater/1.6", forHTTPHeaderField: "User-Agent")
                let task = session.downloadTask(with: req)
                if taskBox.register(task: task, session: session) {
                    task.resume()
                } else {
                    task.cancel()
                    session.invalidateAndCancel()
                    delegate.cancelImmediately()
                }
            }
        } onCancel: {
            taskBox.cancel()
        }
    }

    private nonisolated static func shellQuote(_ value: String) -> String {
        "'\(value.replacingOccurrences(of: "'", with: "'\\''"))'"
    }
}

// MARK: - Download Delegate

private final class DownloadTaskBox: @unchecked Sendable {
    private let lock = NSLock()
    private var isCancelled = false
    private var task: URLSessionDownloadTask?
    private weak var session: URLSession?

    /// Returns `true` if registered and safe to start; `false` if already cancelled.
    func register(task: URLSessionDownloadTask, session: URLSession) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if isCancelled {
            return false
        }
        self.task = task
        self.session = session
        return true
    }

    func cancel() {
        lock.lock()
        isCancelled = true
        let activeTask = task
        let activeSession = session
        task = nil
        session = nil
        lock.unlock()
        activeTask?.cancel()
        activeSession?.invalidateAndCancel()
    }
}

private final class ArchiveDownloadDelegate: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let destination: URL
    private let onProgress: @Sendable (Double) -> Void
    private let lock = NSLock()
    private var onFinish: ((Result<Void, Error>) -> Void)?
    weak var session: URLSession?

    init(
        destination: URL,
        onProgress: @escaping @Sendable (Double) -> Void,
        onFinish: @escaping (Result<Void, Error>) -> Void
    ) {
        self.destination = destination
        self.onProgress = onProgress
        self.onFinish = onFinish
    }

    func cancelImmediately() {
        complete(.failure(CancellationError()))
    }

    private func complete(_ result: Result<Void, Error>) {
        lock.lock()
        let callback = onFinish
        onFinish = nil
        lock.unlock()
        session?.finishTasksAndInvalidate()
        callback?(result)
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        guard totalBytesExpectedToWrite > 0 else { return }
        let ratio = min(1.0, max(0.0, Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)))
        onProgress(ratio)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard let http = downloadTask.response as? HTTPURLResponse else {
            complete(.failure(KKError("无效响应")))
            return
        }
        guard (200...299).contains(http.statusCode) else {
            complete(.failure(KKError("HTTP \(http.statusCode)")))
            return
        }
        if let contentType = http.value(forHTTPHeaderField: "Content-Type")?.lowercased(),
           contentType.contains("text/html") {
            complete(.failure(KKError("镜像返回了网页而非更新包")))
            return
        }
        do {
            try? FileManager.default.removeItem(at: destination)
            try FileManager.default.moveItem(at: location, to: destination)
            onProgress(1.0)
            complete(.success(()))
        } catch {
            complete(.failure(error))
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error {
            complete(.failure(error))
        }
    }
}
