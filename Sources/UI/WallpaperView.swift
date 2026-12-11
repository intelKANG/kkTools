import AppKit
import SwiftUI

public struct WallpaperView: View {
    @ObservedObject private var module: WallpaperModule

    @State private var showingAutoRotatePopover = false
    @State private var showingSourcePopover = false
    @State private var providerDraft: WallpaperOnlineProvider = .picsum
    @State private var unsplashKeyDraft: String = ""
    @State private var pexelsKeyDraft: String = ""
    @State private var searchDraft: String = ""

    public init(module: WallpaperModule) {
        self.module = module
    }

    private var gridColumns: [GridItem] {
        let minWidth: CGFloat = module.selectedCategory == .vertical ? 185 : 220
        return [GridItem(.adaptive(minimum: minWidth), spacing: KKSpace.md)]
    }

    private var hasHorizontalScreen: Bool {
        module.screens.contains(where: { !$0.isVertical })
    }

    private var hasVerticalScreen: Bool {
        module.screens.contains(where: { $0.isVertical })
    }

    public var body: some View {
        KKFloatingPageShell("精选壁纸", scrollable: false) {
            if module.config.autoRotateEnabled {
                KKStateBadge(
                    "自动换图 · \(module.config.rotateInterval.displayTitle)",
                    tone: .accent,
                    showDot: true
                )
            }

            Button {
                providerDraft = module.effectiveOnlineProvider
                unsplashKeyDraft = module.config.unsplashAccessKey ?? ""
                pexelsKeyDraft = module.config.pexelsApiKey ?? ""
                showingSourcePopover.toggle()
            } label: {
                HStack(spacing: 5) {
                    KKStatusDot(module.effectiveOnlineProvider == .picsum ? .inactive : .online, size: 6)
                    Text(module.activeProviderLabel)
                        .lineLimit(1)
                }
            }
            .buttonStyle(KKSecondaryButtonStyle())
            .help("切换图源或配置 Unsplash / Pexels 官方 API Key")
            .popover(isPresented: $showingSourcePopover, arrowEdge: .bottom) {
                sourceConfigPopoverContent
            }

            Button {
                showingAutoRotatePopover.toggle()
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "clock.arrow.2.circlepath")
                        .font(.system(size: 12, weight: .medium))
                    Text("自动换图")
                        .lineLimit(1)
                }
            }
            .buttonStyle(KKSecondaryButtonStyle())
            .popover(isPresented: $showingAutoRotatePopover, arrowEdge: .bottom) {
                autoRotatePopoverContent
            }

            Button {
                module.applyRandomWallpaper()
            } label: {
                HStack(spacing: 6) {
                    if module.isRandomApplying {
                        ProgressView()
                            .controlSize(.small)
                            .scaleEffect(0.75)
                    } else {
                        Image(systemName: "shuffle")
                            .font(.system(size: 12, weight: .semibold))
                    }
                    Text(module.isRandomApplying ? "换图中…" : "随机换图")
                        .lineLimit(1)
                }
            }
            .buttonStyle(KKPrimaryButtonStyle())
            .disabled(module.isRandomApplying)
        } content: {
            ScrollView {
                VStack(alignment: .leading, spacing: KKSpace.md) {
                    KKModuleDisabledBanner(moduleId: module.id, moduleName: module.name)

                    if module.selectedCategory == .local {
                        localFolderBar
                    }

                    if !module.screens.isEmpty {
                        screensInfoStrip
                    }

                    if let error = module.lastError, !error.isEmpty {
                        errorBanner(error)
                    }

                    galleryBody
                }
                .padding(.horizontal, KKSpace.workspacePadding)
                .padding(.top, KKSpace.xs)
                .padding(.bottom, KKSpace.xl)
            }
            .kkFloatingTopBar {
                categoryBar
            }
        }
        .onAppear {
            module.refreshScreens()
            if module.items.isEmpty {
                module.loadCategory(module.selectedCategory)
            }
        }
        .onDisappear {
            module.clearMemoryCache()
        }
    }

    // MARK: - Source / Unsplash & Pexels API Key Popover

    private var sourceConfigPopoverContent: some View {
        VStack(alignment: .leading, spacing: KKSpace.md) {
            HStack {
                Text("图库来源")
                    .font(KKFont.section)
                    .foregroundStyle(KKTheme.textPrimary)
                Spacer()
                KKStateBadge(
                    module.activeProviderLabel,
                    tone: module.effectiveOnlineProvider == .picsum ? .neutral : .success,
                    showDot: module.effectiveOnlineProvider != .picsum
                )
            }

            Picker("图库来源", selection: $providerDraft) {
                ForEach(WallpaperOnlineProvider.allCases) { provider in
                    Text(provider.displayTitle).tag(provider)
                }
            }
            .labelsHidden()
            .pickerStyle(.segmented)

            KKHairlineDivider()

            switch providerDraft {
            case .picsum:
                Text("免 Key 开箱即用，精选 Unsplash 摄影作品并支持 Bing 每日 4K 自动兜底。")
                    .font(KKFont.meta)
                    .foregroundStyle(KKTheme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)

            case .unsplash:
                VStack(alignment: .leading, spacing: KKSpace.xs) {
                    HStack {
                        Text("Unsplash Access Key")
                            .font(KKFont.metaMedium)
                            .foregroundStyle(KKTheme.textSecondary)
                        Spacer()
                        Button("免费申请") {
                            if let url = URL(string: "https://unsplash.com/developers") {
                                NSWorkspace.shared.open(url)
                            }
                        }
                        .buttonStyle(.plain)
                        .font(KKFont.metaMedium)
                        .foregroundStyle(KKTheme.accent)
                        .lineLimit(1)
                    }

                    SecureField("粘贴 Unsplash Access Key", text: $unsplashKeyDraft)
                        .textFieldStyle(.roundedBorder)
                        .font(KKFont.body)
                        .onSubmit { saveSourceConfig() }

                    Text("单次拉取 30 张 5K 原图，仅列表请求计入 50 次/小时（约 1500 张/小时），看图与下载不扣额度。")
                        .font(KKFont.meta)
                        .foregroundStyle(KKTheme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

            case .pexels:
                VStack(alignment: .leading, spacing: KKSpace.xs) {
                    HStack {
                        Text("Pexels API Key")
                            .font(KKFont.metaMedium)
                            .foregroundStyle(KKTheme.textSecondary)
                        Spacer()
                        Button("Pexels API") {
                            if let url = URL(string: "https://www.pexels.com/api/") {
                                NSWorkspace.shared.open(url)
                            }
                        }
                        .buttonStyle(.plain)
                        .font(KKFont.metaMedium)
                        .foregroundStyle(KKTheme.accent)
                        .lineLimit(1)
                    }

                    SecureField("粘贴已有 Pexels API Key", text: $pexelsKeyDraft)
                        .textFieldStyle(.roundedBorder)
                        .font(KKFont.body)
                        .onSubmit { saveSourceConfig() }

                    Text("适用于已有 Pexels Key 的用户（200 次/小时）；官方暂停新 Key 发放时建议改用 Unsplash 或免 Key Picsum。")
                        .font(KKFont.meta)
                        .foregroundStyle(KKTheme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            HStack(spacing: KKSpace.sm) {
                if providerDraft == .unsplash && !unsplashKeyDraft.isEmpty {
                    Button("清除 Key") {
                        unsplashKeyDraft = ""
                        providerDraft = .picsum
                        saveSourceConfig()
                    }
                    .buttonStyle(KKDestructiveButtonStyle())
                } else if providerDraft == .pexels && !pexelsKeyDraft.isEmpty {
                    Button("清除 Key") {
                        pexelsKeyDraft = ""
                        providerDraft = .picsum
                        saveSourceConfig()
                    }
                    .buttonStyle(KKDestructiveButtonStyle())
                }
                Spacer()
                Button("应用") {
                    saveSourceConfig()
                }
                .buttonStyle(KKPrimaryButtonStyle())
            }
        }
        .padding(KKSpace.lg)
        .frame(width: 340)
    }

    private func saveSourceConfig() {
        module.configureOnlineSource(
            provider: providerDraft,
            unsplashKey: unsplashKeyDraft,
            pexelsKey: pexelsKeyDraft
        )
        showingSourcePopover = false
    }

    // MARK: - Auto-Rotate Popover

    private var autoRotatePopoverContent: some View {
        VStack(alignment: .leading, spacing: KKSpace.md) {
            HStack {
                Text("定时自动换图")
                    .font(KKFont.section)
                    .foregroundStyle(KKTheme.textPrimary)
                Spacer()
                Toggle("", isOn: Binding(
                    get: { module.config.autoRotateEnabled },
                    set: { enabled in
                        module.updateConfig { $0.autoRotateEnabled = enabled }
                    }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
                .accessibilityLabel("定时自动换图")
            }

            KKHairlineDivider()

            VStack(alignment: .leading, spacing: KKSpace.xs) {
                Text("更换频率")
                    .font(KKFont.metaMedium)
                    .foregroundStyle(KKTheme.textSecondary)
                Picker("更换频率", selection: Binding(
                    get: { module.config.rotateInterval },
                    set: { interval in
                        module.updateConfig { $0.rotateInterval = interval }
                    }
                )) {
                    ForEach(WallpaperRotateInterval.allCases) { interval in
                        Text(interval.displayTitle).tag(interval)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
            }

            VStack(alignment: .leading, spacing: KKSpace.xs) {
                Text("默认图源")
                    .font(KKFont.metaMedium)
                    .foregroundStyle(KKTheme.textSecondary)
                Picker("默认图源", selection: Binding(
                    get: { module.config.activeSource },
                    set: { source in
                        module.updateConfig { $0.activeSource = source }
                    }
                )) {
                    ForEach(WallpaperAutoSource.allCases) { source in
                        Text(source.displayTitle).tag(source)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            KKHairlineDivider()

            HStack(alignment: .center, spacing: KKSpace.sm) {
                Text("横竖屏智能匹配")
                    .font(KKFont.bodyMedium)
                    .foregroundStyle(KKTheme.textPrimary)
                Spacer(minLength: KKSpace.sm)
                Toggle("", isOn: Binding(
                    get: { module.config.smartOrientationMatch },
                    set: { enabled in
                        module.updateConfig { $0.smartOrientationMatch = enabled }
                    }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
                .accessibilityLabel("横竖屏智能匹配")
            }

            if !module.screens.isEmpty {
                KKHairlineDivider()

                VStack(alignment: .leading, spacing: 5) {
                    Text("已检测显示器")
                        .font(KKFont.metaMedium)
                        .foregroundStyle(KKTheme.textSecondary)
                    ForEach(module.screens) { screen in
                        HStack(spacing: 6) {
                            Image(systemName: screen.isVertical ? "rectangle.portrait" : "display")
                                .font(.system(size: 11))
                                .symbolRenderingMode(.hierarchical)
                                .foregroundStyle(KKTheme.textSecondary)
                            Text(screen.name)
                                .font(KKFont.meta)
                                .foregroundStyle(KKTheme.textPrimary)
                                .lineLimit(1)
                            Spacer()
                            Text("\(screen.resolutionLabel) · \(screen.orientationLabel)")
                                .font(KKFont.metaNumeric)
                                .foregroundStyle(KKTheme.textSecondary)
                                .lineLimit(1)
                        }
                    }
                }
            }
        }
        .padding(KKSpace.lg)
        .frame(width: 310)
    }

    // MARK: - Floating Category Filter Bar & Auxiliary Strips

    private var categoryBar: some View {
        HStack(spacing: KKSpace.xs) {
            KKGlassControlGroup(spacing: KKSpace.xs) {
                HStack(spacing: KKSpace.xs) {
                    ForEach(WallpaperCategory.allCases) { category in
                        let selected = module.selectedCategory == category
                        Button {
                            module.loadCategory(category)
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: category.iconName)
                                    .font(.system(size: 11, weight: .medium))
                                Text(category.displayTitle)
                                    .lineLimit(1)
                                if category == .favorites && !module.config.favorites.isEmpty {
                                    Text("\(module.config.favorites.count)")
                                        .font(KKFont.metaNumeric)
                                        .opacity(0.8)
                                }
                            }
                        }
                        .buttonStyle(
                            KKGlassCapsuleButtonStyle(
                                isSelected: selected,
                                horizontalPadding: 11,
                                verticalPadding: 5
                            )
                        )
                    }
                }
            }

            Spacer(minLength: KKSpace.xs)

            if module.supportsKeywordSearch && (module.selectedCategory == .explore || module.selectedCategory == .newest || module.selectedCategory == .vertical) {
                KKSearchField(
                    text: $searchDraft,
                    placeholder: module.effectiveOnlineProvider == .unsplash ? "搜索 Unsplash 5K…" : "搜索 Pexels 摄影…"
                )
                    .frame(width: 176)
                    .onSubmit {
                        module.submitSearch(searchDraft)
                    }
                    .onChange(of: searchDraft) { _, newValue in
                        if newValue.isEmpty && !module.searchQuery.isEmpty {
                            module.submitSearch("")
                        }
                    }
            }

            Button {
                module.loadCategory(module.selectedCategory, forceRefresh: true)
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 12, weight: .medium))
                    .frame(width: 14, height: 14)
            }
            .buttonStyle(KKIconGlassButtonStyle())
            .help("刷新")
            .accessibilityLabel("刷新图库")
            .disabled(module.isLoading || module.selectedCategory == .favorites)
        }
    }

    private var screensInfoStrip: some View {
        HStack(spacing: KKSpace.sm) {
            ForEach(module.screens) { screen in
                HStack(spacing: 5) {
                    Image(systemName: screen.isVertical ? "rectangle.portrait" : "display")
                        .font(.system(size: 11, weight: .medium))
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(screen.isVertical ? KKTheme.accent : KKTheme.textSecondary)
                    Text(screen.name)
                        .font(KKFont.metaMedium)
                        .foregroundStyle(KKTheme.textPrimary)
                        .lineLimit(1)
                    Text("\(screen.resolutionLabel) \(screen.orientationLabel)")
                        .font(KKFont.metaNumeric)
                        .foregroundStyle(KKTheme.textSecondary)
                        .lineLimit(1)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(
                    Capsule()
                        .fill(Color.primary.opacity(0.05))
                )
                .overlay(
                    Capsule()
                        .strokeBorder(KKTheme.hairlineSeparator, lineWidth: 0.75)
                )
            }

            Spacer(minLength: KKSpace.sm)

            if let title = module.currentWallpaperTitle, !title.isEmpty {
                HStack(spacing: 4) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(KKTheme.statusOnline)
                    Text(title)
                        .font(KKFont.meta)
                        .foregroundStyle(KKTheme.textSecondary)
                        .lineLimit(1)
                }
            }
        }
    }

    private var localFolderBar: some View {
        KKPlatter(padding: KKSpace.md) {
            HStack(spacing: KKSpace.md) {
                Image(systemName: "folder.fill")
                    .font(.system(size: 16))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(KKTheme.accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text("本地图库目录")
                        .font(KKFont.bodyMedium)
                        .foregroundStyle(KKTheme.textPrimary)
                    if let path = module.config.localFolderPath, !path.isEmpty {
                        Text(path)
                            .font(KKFont.monoMeta)
                            .foregroundStyle(KKTheme.textSecondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    } else {
                        Text("支持 JPG / PNG / HEIC / WebP 自动识别横竖屏")
                            .font(KKFont.meta)
                            .foregroundStyle(KKTheme.textSecondary)
                    }
                }
                Spacer(minLength: KKSpace.sm)
                Button(module.config.localFolderPath == nil ? "选择目录" : "更换目录") {
                    module.chooseLocalFolder()
                }
                .buttonStyle(KKSecondaryButtonStyle())
            }
        }
    }

    private func errorBanner(_ message: String) -> some View {
        HStack(spacing: KKSpace.sm) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 13))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(KKTheme.statusDanger)
            Text(message)
                .font(KKFont.meta)
                .foregroundStyle(KKTheme.textPrimary)
                .lineLimit(2)
            Spacer()
            if message.contains("Pexels") || message.contains("Unsplash") {
                Button("配置 Key") {
                    providerDraft = module.effectiveOnlineProvider
                    unsplashKeyDraft = module.config.unsplashAccessKey ?? ""
                    pexelsKeyDraft = module.config.pexelsApiKey ?? ""
                    showingSourcePopover = true
                }
                .buttonStyle(KKSecondaryButtonStyle())
            }
            Button("重试") {
                module.loadCategory(module.selectedCategory, forceRefresh: true)
            }
            .buttonStyle(KKSecondaryButtonStyle())
        }
        .padding(.horizontal, KKSpace.md)
        .padding(.vertical, KKSpace.sm)
        .background(
            RoundedRectangle(cornerRadius: KKSpace.radiusGroup, style: .continuous)
                .fill(KKTheme.statusDanger.opacity(0.08))
        )
        .overlay(
            RoundedRectangle(cornerRadius: KKSpace.radiusGroup, style: .continuous)
                .strokeBorder(KKTheme.statusDanger.opacity(0.28), lineWidth: 0.75)
        )
    }

    // MARK: - Gallery Grid & Empty / Loading States

    @ViewBuilder
    private var galleryBody: some View {
        if module.isLoading && module.items.isEmpty {
            LazyVGrid(columns: gridColumns, spacing: KKSpace.md) {
                ForEach(0..<(module.selectedCategory == .vertical ? 8 : 6), id: \.self) { _ in
                    RoundedRectangle(cornerRadius: KKSpace.radiusGroup, style: .continuous)
                        .fill(KKTheme.surfaceBackground)
                        .overlay(
                            RoundedRectangle(cornerRadius: KKSpace.radiusGroup, style: .continuous)
                                .strokeBorder(KKTheme.hairlineSeparator, lineWidth: 1)
                        )
                        .aspectRatio(module.selectedCategory == .vertical ? 2.0 / 3.0 : 16.0 / 10.0, contentMode: .fit)
                        .overlay(ProgressView().controlSize(.small))
                }
            }
        } else if module.items.isEmpty {
            KKPlatter {
                emptyStateView
            }
        } else {
            LazyVGrid(columns: gridColumns, spacing: KKSpace.md) {
                ForEach(module.items) { item in
                    WallpaperThumbnailCard(
                        item: item,
                        aspectRatio: module.selectedCategory == .vertical ? (2.0 / 3.0) : (16.0 / 10.0),
                        isFavorite: module.isFavorite(item),
                        isApplying: module.isApplyingId == item.id,
                        screens: module.screens,
                        hasHorizontalScreen: hasHorizontalScreen,
                        hasVerticalScreen: hasVerticalScreen,
                        showOrientationTag: module.selectedCategory == .favorites || module.selectedCategory == .local,
                        loadImage: { await module.loadThumbnail(for: item) },
                        onApplyDefault: { module.applyWallpaper(item, targetScreenIndex: nil) },
                        onApplyScope: { scope in module.applyWallpaper(item, scope: scope) },
                        onToggleFavorite: { module.toggleFavorite(item) },
                        onSave: { module.saveToPictures(item) }
                    )
                }
            }

            if module.canLoadMore {
                HStack {
                    Spacer()
                    Button {
                        module.loadMore()
                    } label: {
                        HStack(spacing: 6) {
                            if module.isLoadingMore {
                                ProgressView()
                                    .controlSize(.small)
                                    .scaleEffect(0.8)
                            }
                            Text(module.isLoadingMore ? "加载中…" : "加载更多")
                                .lineLimit(1)
                        }
                    }
                    .buttonStyle(KKSecondaryButtonStyle())
                    .disabled(module.isLoadingMore)
                    Spacer()
                }
                .padding(.top, KKSpace.sm)
            }
        }
    }

    @ViewBuilder
    private var emptyStateView: some View {
        switch module.selectedCategory {
        case .favorites:
            KKEmptyState(
                icon: "heart",
                title: "还没有收藏壁纸",
                detail: "悬停壁纸卡片点击心形即可收藏",
                actionTitle: "浏览精选"
            ) {
                module.loadCategory(.explore)
            }
        case .local:
            KKEmptyState(
                icon: "folder.badge.plus",
                title: module.config.localFolderPath == nil ? "尚未选择本地壁纸目录" : "目录中未找到图片",
                detail: "支持自动识别横屏与竖屏图片",
                actionTitle: "选择目录"
            ) {
                module.chooseLocalFolder()
            }
        default:
            KKEmptyState(
                icon: "photo.on.rectangle.angled",
                title: "暂无可展示的壁纸",
                detail: "请检查网络连接后重试",
                actionTitle: "刷新"
            ) {
                module.loadCategory(module.selectedCategory, forceRefresh: true)
            }
        }
    }
}

// MARK: - WallpaperThumbnailCard

private struct WallpaperThumbnailCard: View {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    let item: WallpaperItem
    let aspectRatio: CGFloat
    let isFavorite: Bool
    let isApplying: Bool
    let screens: [WallpaperScreenInfo]
    let hasHorizontalScreen: Bool
    let hasVerticalScreen: Bool
    let showOrientationTag: Bool
    let loadImage: () async -> NSImage?
    let onApplyDefault: () -> Void
    let onApplyScope: (WallpaperTargetScope) -> Void
    let onToggleFavorite: () -> Void
    let onSave: () -> Void

    @State private var thumbnail: NSImage?
    @State private var isHovered = false

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Color(kkWallpaperHex: item.colorHex)

                if let thumbnail {
                    Image(nsImage: thumbnail)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(width: geo.size.width, height: geo.size.height)
                        .clipped()
                        .transition(.opacity.animation(.easeOut(duration: 0.16)))
                }

                topBadges

                if isApplying {
                    applyingOverlay
                } else if isHovered {
                    hoverOverlay
                        .transition(.opacity.animation(.easeInOut(duration: 0.14)))
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .clipShape(RoundedRectangle(cornerRadius: KKSpace.radiusGroup, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: KKSpace.radiusGroup, style: .continuous)
                    .strokeBorder(isHovered ? KKTheme.accent.opacity(0.65) : KKTheme.hairlineSeparator, lineWidth: 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: KKSpace.radiusGroup, style: .continuous))
            .onHover { hovering in
                isHovered = hovering
            }
            .task(id: item.id) {
                if thumbnail == nil {
                    thumbnail = await loadImage()
                }
            }
        }
        .aspectRatio(aspectRatio, contentMode: .fit)
    }

    private var topBadges: some View {
        VStack {
            HStack {
                if showOrientationTag {
                    Text(item.isVertical ? "竖屏" : "横屏")
                        .font(KKFont.metaMedium)
                        .foregroundStyle(Color.white)
                        .lineLimit(1)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2)
                        .background(
                            Capsule().fill(Color.black.opacity(0.55))
                        )
                }
                Spacer()
                if isFavorite && !isHovered {
                    Image(systemName: "heart.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Color(nsColor: .systemPink))
                        .padding(5)
                        .background(Circle().fill(Color.black.opacity(0.45)))
                }
            }
            .padding(KKSpace.sm)
            Spacer()
        }
    }

    private var applyingOverlay: some View {
        ZStack {
            Color.black.opacity(0.48)
            VStack(spacing: 6) {
                ProgressView()
                    .controlSize(.small)
                    .colorScheme(.dark)
                Text("正在设置壁纸…")
                    .font(KKFont.metaMedium)
                    .foregroundStyle(Color.white)
            }
        }
    }

    private var hoverOverlay: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Top-right quick icon actions: Favorite + Save
            HStack(spacing: 6) {
                Spacer()

                KKGlassControlGroup(spacing: 6) {
                    HStack(spacing: 6) {
                        Button(action: onToggleFavorite) {
                            overlayCircleIcon(
                                systemName: isFavorite ? "heart.fill" : "heart",
                                foreground: isFavorite ? Color(nsColor: .systemPink) : Color.white
                            )
                        }
                        .buttonStyle(.plain)
                        .help(isFavorite ? "取消收藏" : "收藏壁纸")
                        .accessibilityLabel(isFavorite ? "取消收藏" : "收藏壁纸")

                        Button(action: onSave) {
                            overlayCircleIcon(
                                systemName: "arrow.down.to.line",
                                foreground: Color.white
                            )
                        }
                        .buttonStyle(.plain)
                        .help("保存原图")
                        .accessibilityLabel("保存原图")
                    }
                }
            }
            .padding(KKSpace.sm)

            Spacer()

            // Bottom gradient with creator + Apply & Screen selector
            VStack(alignment: .leading, spacing: 6) {
                Text(item.displayName)
                    .font(KKFont.metaMedium)
                    .foregroundStyle(Color.white)
                    .lineLimit(1)
                    .shadow(color: .black.opacity(0.5), radius: 2, y: 1)

                HStack(spacing: 6) {
                    Button(action: onApplyDefault) {
                        Text("设为壁纸")
                            .font(KKFont.metaMedium)
                            .foregroundStyle(Color.white)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(
                                Capsule()
                                    .fill(KKTheme.accent)
                            )
                    }
                    .buttonStyle(.plain)
                    .fixedSize()

                    Menu {
                        Button("全部屏幕") {
                            onApplyScope(.allScreens)
                        }
                        if hasHorizontalScreen && hasVerticalScreen {
                            Button("仅横屏") {
                                onApplyScope(.horizontalOnly)
                            }
                            Button("仅竖屏") {
                                onApplyScope(.verticalOnly)
                            }
                        }
                        if !screens.isEmpty {
                            Divider()
                            ForEach(screens) { screen in
                                Button("\(screen.name)（\(screen.orientationLabel) \(screen.resolutionLabel)）") {
                                    onApplyScope(.screen(screen.index))
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 3) {
                            Text("按屏幕")
                                .font(KKFont.metaMedium)
                                .lineLimit(1)
                            Image(systemName: "chevron.down")
                                .font(.system(size: 9, weight: .semibold))
                        }
                        .foregroundStyle(Color.white)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(
                            Capsule()
                                .fill(Color.white.opacity(0.22))
                        )
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                }
            }
            .padding(KKSpace.sm)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                LinearGradient(
                    colors: [Color.black.opacity(0.0), Color.black.opacity(0.76)],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )
        }
    }

    @ViewBuilder
    private func overlayCircleIcon(systemName: String, foreground: Color) -> some View {
        let icon = Image(systemName: systemName)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(foreground)
            .frame(width: 26, height: 26)

        if #available(macOS 26.0, *), !reduceTransparency {
            icon.glassEffect(.regular.interactive(), in: .circle)
        } else {
            icon.background(Circle().fill(Color.black.opacity(0.55)))
        }
    }
}

// MARK: - Hex Color Helper

private extension Color {
    init(kkWallpaperHex hex: String) {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var value: UInt64 = 0
        guard Scanner(string: cleaned).scanHexInt64(&value) else {
            self = Color(nsColor: .controlBackgroundColor)
            return
        }
        let r, g, b: Double
        if cleaned.count == 6 {
            r = Double((value & 0xFF0000) >> 16) / 255.0
            g = Double((value & 0x00FF00) >> 8) / 255.0
            b = Double(value & 0x0000FF) / 255.0
        } else {
            r = 0.16
            g = 0.16
            b = 0.18
        }
        self = Color(red: r, green: g, blue: b)
    }
}
