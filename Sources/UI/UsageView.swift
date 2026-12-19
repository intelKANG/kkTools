import SwiftUI

public struct UsageView: View {
    public enum RangeOption: Int, CaseIterable, Identifiable {
        case today = 1
        case sevenDays = 7

        public var id: Int { rawValue }
        public var title: String {
            switch self {
            case .today: return "今日"
            case .sevenDays: return "近 7 天"
            }
        }
    }

    @ObservedObject private var module: UsageTrackerModule
    @ObservedObject private var settings = SettingsStore.shared

    @State private var selectedRange: RangeOption = .today
    @State private var inspectedDayKey: String? = nil
    @State private var report: UsageSummaryReport?
    @State private var dailyTotals: [UsageDailyTotal] = []
    @State private var hourlyBuckets: [UsageHourlyBucket] = []
    @State private var timelineRecords: [UsageSessionRecord] = []

    public init(module: UsageTrackerModule) {
        self.module = module
    }

    private var isViewingToday: Bool {
        if selectedRange == .today { return true }
        return inspectedDayKey == module.currentDayKey()
    }

    public var body: some View {
        KKFloatingPageShell(scrollable: true) {
            KKSegmentedControl(
                items: RangeOption.allCases,
                selection: $selectedRange,
                title: { $0.title }
            )
        } trailing: {
            if module.isRunning {
                modeBadge
            }

            Button("刷新") {
                reloadData()
            }
            .buttonStyle(KKSecondaryButtonStyle())
        } content: {
            KKModuleDisabledBanner(moduleId: module.id, moduleName: module.name)
            KKPlatter(padding: 18) {
                VStack(alignment: .leading, spacing: 18) {
                    summaryCards
                    KKHairlineDivider()
                    chartCard
                }
            }
            if selectedRange == .sevenDays, let dayKey = inspectedDayKey {
                inspectedDayHourlyCard(dayKey: dayKey)
            }
            breakdownColumns
            timelineCard
        }
        .onChange(of: selectedRange) { _, newRange in
            if newRange == .today {
                inspectedDayKey = nil
            }
            reloadData()
        }
        .onChange(of: inspectedDayKey) { _, _ in
            reloadData()
        }
        .task {
            reloadData()
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 15_000_000_000)
                if !Task.isCancelled && module.isRunning {
                    reloadData()
                }
            }
        }
    }

    // MARK: - Live Mode Badge

    private var modeBadge: some View {
        Group {
            if !module.isRunning {
                KKStateBadge("已停用", tone: .neutral, showDot: false)
            } else if module.currentMode == "active" {
                KKStateBadge("正在使用", tone: .success, showDot: true)
            } else if module.currentMode == "media" {
                KKStateBadge("媒体观看", tone: .accent, showDot: true)
            } else {
                KKStateBadge("当前空闲", tone: .neutral, showDot: true)
            }
        }
    }

    // MARK: - Top Summary Row (Live 5s Today Sync + Zero Widow Wraps)

    private var summaryCards: some View {
        let activeSec: Int = {
            if isViewingToday {
                return Int(max(report?.activeSeconds ?? 0, module.todayActiveSeconds))
            }
            return Int(report?.activeSeconds ?? 0)
        }()

        let mediaSec: Int = {
            if isViewingToday {
                return Int(max(report?.mediaSeconds ?? 0, module.todayMediaSeconds))
            }
            return Int(report?.mediaSeconds ?? 0)
        }()

        let scopeTitle: String = {
            if selectedRange == .today {
                return "今日"
            }
            if let dk = inspectedDayKey {
                return shortDayLabel(dk)
            }
            return "近 7 天"
        }()

        let total = activeSec + mediaSec
        let fraction = total > 0 ? Double(activeSec) / Double(total) : 0

        return HStack(spacing: 16) {
            ZStack {
                Circle().stroke(KKTheme.border.opacity(0.4), lineWidth: 7)
                if total > 0 {
                    Circle().trim(from: 0, to: fraction)
                        .stroke(KKTheme.accent.gradient, lineWidth: 7)
                    Circle().trim(from: fraction, to: 1)
                        .stroke(KKTheme.media.gradient, lineWidth: 7)
                }
                Image(systemName: "desktopcomputer")
                    .font(.system(size: 19, weight: .medium))
                    .foregroundStyle(.secondary)
                    .rotationEffect(.degrees(90))
            }
            .rotationEffect(.degrees(-90))
            .frame(width: 52, height: 52)
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 4) {
                Text("\(scopeTitle)用机")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Text(KKFormat.durationZH(total))
                    .font(.system(size: 25, weight: .semibold, design: .rounded).monospacedDigit())
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)

            usageMetric("活跃使用", value: KKFormat.durationZH(activeSec), color: KKTheme.accent)
            usageMetric("媒体观看", value: KKFormat.durationZH(mediaSec), color: KKTheme.media)
            usageMetric("活跃时段", value: activeWindowText, color: nil)
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 6)
    }

    private func usageMetric(_ label: String, value: String, color: Color?) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                if let color {
                    Circle().fill(color).frame(width: 8, height: 8)
                }
                Text(label).font(.subheadline).foregroundStyle(.secondary)
            }
            Text(value)
                .font(.system(size: 16, weight: .medium, design: .rounded).monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        return formatter
    }()

    private var activeWindowText: String {
        guard let first = report?.firstActiveTs, let last = report?.lastActiveTs else {
            return "--:-- – --:--"
        }
        return "\(Self.timeFormatter.string(from: Date(timeIntervalSince1970: first))) – \(Self.timeFormatter.string(from: Date(timeIntervalSince1970: last)))"
    }

    // MARK: - Chart Card

    private var chartCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(selectedRange == .today ? "24 小时分布" : "近 7 天趋势")
                .font(KKFont.section)
                .accessibilityAddTraits(.isHeader)
            if selectedRange == .today {
                hourlyBarChart
            } else {
                sevenDayBarChart
            }
        }
    }

    private func inspectedDayHourlyCard(dayKey: String) -> some View {
        KKGroupedSection("\(dayKey) 24 小时分布") {
            Button("关闭") {
                inspectedDayKey = nil
            }
            .buttonStyle(KKSecondaryButtonStyle())
            .controlSize(.small)
        } content: {
            hourlyBarChart
        }
    }

    /// 24-hour bar chart with explicit Y-axis scale (`60m` / `30m` / `0m`) and reference gridlines
    private var hourlyBarChart: some View {
        let bucketPeak = hourlyBuckets.map { $0.activeSeconds + $0.mediaSeconds }.max() ?? 0
        let yAxisMaxSec = max(3600.0, ceil(bucketPeak / 900.0) * 900.0)
        let topMinutes = Int((yAxisMaxSec / 60.0).rounded())
        let midMinutes = topMinutes / 2
        let chartHeight: CGFloat = 130

        return HStack(alignment: .top, spacing: KKSpace.xs) {
            // Y-axis labels
            VStack(alignment: .trailing, spacing: 0) {
                Text(verbatim: "\(topMinutes) m")
                Spacer()
                Text(verbatim: "\(midMinutes) m")
                Spacer()
                Text("0 m")
            }
            .font(.system(size: 10, weight: .regular).monospacedDigit())
            .foregroundStyle(KKTheme.textSecondary)
            .frame(width: 34, height: chartHeight)

            VStack(spacing: KKSpace.xs) {
                ZStack(alignment: .bottom) {
                    // Subtle 100% and 50% horizontal guide lines
                    VStack(spacing: 0) {
                        Divider().opacity(0.45)
                        Spacer()
                        Divider().opacity(0.35)
                        Spacer()
                        Divider().opacity(0.55)
                    }
                    .frame(height: chartHeight)

                    HStack(alignment: .bottom, spacing: 6) {
                        ForEach(hourlyBuckets) { bucket in
                            let total = bucket.activeSeconds + bucket.mediaSeconds
                            let activeHeight = min(chartHeight, CGFloat(bucket.activeSeconds / yAxisMaxSec) * chartHeight)
                            let mediaHeight = min(chartHeight - activeHeight, CGFloat(bucket.mediaSeconds / yAxisMaxSec) * chartHeight)
                            VStack(spacing: 0) {
                                if mediaHeight > 0.5 {
                                    Rectangle()
                                        .fill(KKTheme.media)
                                        .frame(height: max(2, mediaHeight))
                                }
                                if activeHeight > 0.5 {
                                    Rectangle()
                                        .fill(KKTheme.accent)
                                        .frame(height: max(2, activeHeight))
                                }
                                if total <= 0.5 {
                                    Rectangle()
                                        .fill(KKTheme.border.opacity(0.35))
                                        .frame(height: 2)
                                }
                            }
                            .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                            .frame(maxWidth: .infinity, minHeight: chartHeight, maxHeight: chartHeight, alignment: .bottom)
                            .help(
                                String(
                                    format: "%02d:00  活跃 %@ · 媒体 %@",
                                    bucket.hour,
                                    KKFormat.durationZH(Int(bucket.activeSeconds)),
                                    KKFormat.durationZH(Int(bucket.mediaSeconds))
                                )
                            )
                        }
                    }
                }

                HStack(spacing: 6) {
                    ForEach(Array(hourlyBuckets.enumerated()), id: \.element.id) { idx, bucket in
                        Text(idx % 3 == 0 ? String(format: "%02d", bucket.hour) : "")
                            .font(KKFont.metaNumeric)
                            .foregroundStyle(KKTheme.textSecondary)
                            .frame(maxWidth: .infinity)
                    }
                }
            }
        }
    }

    /// Clickable 7-day bar chart allowing inspection of any day's apps, domains & timeline
    private var sevenDayBarChart: some View {
        let maxTotal = max(300.0, dailyTotals.map { $0.totalSeconds }.max() ?? 300.0)
        return HStack(alignment: .bottom, spacing: KKSpace.sm) {
            ForEach(dailyTotals) { day in
                let isSelected = (inspectedDayKey == day.dayKey)
                let activeHeight = CGFloat(day.activeSeconds / maxTotal) * 108
                let mediaHeight = CGFloat(day.mediaSeconds / maxTotal) * 108

                Button {
                    if inspectedDayKey == day.dayKey {
                        inspectedDayKey = nil
                    } else {
                        inspectedDayKey = day.dayKey
                    }
                } label: {
                    VStack(spacing: KKSpace.xs) {
                        Text(compactDurationWithSpace(Int(day.totalSeconds)))
                            .font(KKFont.metaNumeric)
                            .foregroundStyle(isSelected ? KKTheme.accent : KKTheme.textSecondary)
                            .lineLimit(1)

                        VStack(spacing: 0) {
                            Spacer(minLength: 0)
                            if mediaHeight > 0.5 {
                                Rectangle()
                                    .fill(KKTheme.media)
                                    .frame(height: max(2, mediaHeight))
                            }
                            if activeHeight > 0.5 {
                                Rectangle()
                                    .fill(KKTheme.accent)
                                    .frame(height: max(2, activeHeight))
                            }
                            if day.totalSeconds <= 0.5 {
                                Rectangle()
                                    .fill(KKTheme.border.opacity(0.45))
                                    .frame(height: 2)
                            }
                        }
                        .frame(width: 34, height: 110, alignment: .bottom)
                        .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))

                        Text(shortDayLabel(day.dayKey))
                            .font(isSelected ? KKFont.metaMediumNumeric : KKFont.metaNumeric)
                            .foregroundStyle(isSelected ? KKTheme.accent : KKTheme.textSecondary)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(isSelected ? KKTheme.accentSubtle : Color.clear)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(isSelected ? KKTheme.accent.opacity(0.4) : Color.clear, lineWidth: 1)
                    )
                    .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .buttonStyle(.plain)
                .help("查看 \(day.dayKey) 明细")
                .accessibilityLabel("查看 \(day.dayKey) 明细")
            }
        }
    }

    private func compactDurationWithSpace(_ seconds: Int) -> String {
        let clamped = max(0, seconds)
        let hours = clamped / 3600
        let minutes = (clamped % 3600) / 60
        if hours > 0 {
            return "\(hours) h \(minutes) m"
        }
        if minutes > 0 {
            return "\(minutes) m"
        }
        if clamped > 0 {
            return "\(clamped) s"
        }
        return "0 m"
    }

    private func shortDayLabel(_ dayKey: String) -> String {
        let parts = dayKey.split(separator: "-")
        if parts.count == 3 {
            return "\(parts[1])-\(parts[2])"
        }
        return dayKey
    }

    // MARK: - Bottom App & Domain Breakdown

    private var breakdownColumns: some View {
        HStack(alignment: .top, spacing: KKSpace.md) {
            appListCard
            domainListCard
        }
    }

    private var appListCard: some View {
        let apps = report?.topApps ?? []
        let maxSec = max(1.0, apps.first?.totalSeconds ?? 1.0)
        let headerTitle = inspectedDayKey.map { "\(shortDayLabel($0)) 应用时长" } ?? "应用时长"

        return KKGroupedSection(headerTitle) {
            Text(verbatim: "\(apps.count) 项")
                .font(KKFont.metaNumeric)
                .foregroundStyle(KKTheme.textSecondary)
        } content: {
            if apps.isEmpty {
                KKEmptyState(
                    icon: "app.dashed",
                    title: "暂无应用记录",
                    detail: "正常使用电脑后将自动统计。"
                )
            } else {
                let topSlice = Array(apps.prefix(12))
                VStack(spacing: 0) {
                    ForEach(Array(topSlice.enumerated()), id: \.element.id) { idx, app in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 7) {
                                UsageApplicationIcon(bundleID: app.bundleId)
                                Text(app.appName)
                                    .font(KKFont.body)
                                    .foregroundStyle(KKTheme.textPrimary)
                                    .lineLimit(1)
                                Text(categoryLabel(app.category))
                                    .font(KKFont.meta)
                                    .foregroundStyle(KKTheme.textSecondary)
                                    .lineLimit(1)
                                Spacer()
                                Text(KKFormat.durationZH(Int(app.totalSeconds)))
                                    .font(KKFont.bodyNumeric)
                                    .foregroundStyle(KKTheme.textSecondary)
                                    .lineLimit(1)
                            }
                            proportionBar(
                                active: app.activeSeconds / maxSec,
                                media: app.mediaSeconds / maxSec
                            )
                        }
                        .padding(.vertical, 6)

                        if idx < topSlice.count - 1 {
                            KKHairlineDivider()
                        }
                    }
                }
            }
        }
    }

    private var domainListCard: some View {
        let domains = report?.topDomains ?? []
        let maxSec = max(1.0, domains.first?.totalSeconds ?? 1.0)
        let headerTitle = inspectedDayKey.map { "\(shortDayLabel($0)) 浏览器域名" } ?? "浏览器域名"

        return KKGroupedSection(headerTitle) {
            Text(verbatim: "\(domains.count) 项")
                .font(KKFont.metaNumeric)
                .foregroundStyle(KKTheme.textSecondary)
        } content: {
            if domains.isEmpty {
                KKEmptyState(
                    icon: "globe",
                    title: "暂无域名记录",
                    detail: "自动统计主流浏览器，跳过无痕窗口。"
                )
            } else {
                let topSlice = Array(domains.prefix(12))
                VStack(spacing: 0) {
                    ForEach(Array(topSlice.enumerated()), id: \.element.id) { idx, item in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 7) {
                                Image(systemName: "globe")
                                    .font(.system(size: 15))
                                    .foregroundStyle(.secondary)
                                    .frame(width: 20, height: 20)
                                    .accessibilityHidden(true)
                                Text(item.domain)
                                    .font(KKFont.body)
                                    .foregroundStyle(KKTheme.textPrimary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                Spacer()
                                Text(KKFormat.durationZH(Int(item.totalSeconds)))
                                    .font(KKFont.bodyNumeric)
                                    .foregroundStyle(KKTheme.textSecondary)
                                    .lineLimit(1)
                            }
                            proportionBar(
                                active: item.activeSeconds / maxSec,
                                media: item.mediaSeconds / maxSec
                            )
                        }
                        .padding(.vertical, 6)

                        if idx < topSlice.count - 1 {
                            KKHairlineDivider()
                        }
                    }
                }
            }
        }
    }

    // MARK: - Day Session Timeline Card

    @ViewBuilder
    private var timelineCard: some View {
        let showTimeline = (selectedRange == .today || inspectedDayKey != nil) && !timelineRecords.isEmpty
        if showTimeline {
            let dayTitle = inspectedDayKey.map { "\(shortDayLabel($0)) 时段明细" } ?? "今日时段明细"
            let recentSlice = Array(timelineRecords.suffix(15).reversed())

            KKGroupedSection(dayTitle) {
                Text(verbatim: "共 \(timelineRecords.count) 段")
                    .font(KKFont.metaNumeric)
                    .foregroundStyle(KKTheme.textSecondary)
            } content: {
                VStack(spacing: 0) {
                    ForEach(Array(recentSlice.enumerated()), id: \.element.id) { idx, rec in
                        HStack(spacing: KKSpace.md) {
                            Text(formatTimeSpan(start: rec.startTs, end: rec.endTs))
                                .font(KKFont.monoMetaNumeric)
                                .foregroundStyle(KKTheme.textSecondary)
                                .frame(width: 96, alignment: .leading)

                            Text(rec.appName)
                                .font(KKFont.bodyMedium)
                                .foregroundStyle(KKTheme.textPrimary)
                                .lineLimit(1)

                            if !rec.domain.isEmpty {
                                Text(rec.domain)
                                    .font(KKFont.meta)
                                    .foregroundStyle(KKTheme.textSecondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }

                            Spacer()

                            if rec.mode == "media" {
                                KKStateBadge("媒体", tone: .accent)
                            }

                            Text(KKFormat.durationZH(Int(rec.duration)))
                                .font(KKFont.metaMediumNumeric)
                                .foregroundStyle(KKTheme.textSecondary)
                                .frame(width: 72, alignment: .trailing)
                        }
                        .padding(.vertical, 6)

                        if idx < recentSlice.count - 1 {
                            KKHairlineDivider()
                        }
                    }
                }
            }
        }
    }

    private func formatTimeSpan(start: TimeInterval, end: TimeInterval) -> String {
        "\(Self.timeFormatter.string(from: Date(timeIntervalSince1970: start)))–\(Self.timeFormatter.string(from: Date(timeIntervalSince1970: end)))"
    }

    private func proportionBar(active: Double, media: Double) -> some View {
        GeometryReader { geo in
            let w = geo.size.width
            let activeW = max(0, min(w, CGFloat(active) * w))
            let mediaW = max(0, min(w - activeW, CGFloat(media) * w))
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(KKTheme.border.opacity(0.35))
                HStack(spacing: 0) {
                    if activeW > 0 {
                        Rectangle()
                            .fill(KKTheme.accent)
                            .frame(width: activeW)
                    }
                    if mediaW > 0 {
                        Rectangle()
                            .fill(KKTheme.media)
                            .frame(width: mediaW)
                    }
                }
                .clipShape(Capsule())
            }
        }
        .frame(height: 4)
        .padding(.leading, 27)
    }

    private func categoryLabel(_ raw: String) -> String {
        switch raw {
        case "dev": return "开发"
        case "docs": return "文档"
        case "video": return "视频"
        case "chat": return "通讯"
        case "browser": return "浏览"
        default: return "其他"
        }
    }

    // MARK: - Data Loading

    private func noonDate(for dayKey: String) -> Date? {
        let parts = dayKey.split(separator: "-")
        guard parts.count == 3,
              let y = Int(parts[0]),
              let m = Int(parts[1]),
              let d = Int(parts[2]) else { return nil }
        var comps = DateComponents()
        comps.year = y
        comps.month = m
        comps.day = d
        comps.hour = 12 // Always >= usageDayBoundaryHour (0..6), guaranteeing exact dayKey match
        comps.minute = 0
        return Calendar.current.date(from: comps)
    }

    private func reloadData() {
        let daily = module.queryDailyTotals(days: 7)
        let todayKey = module.currentDayKey()

        let summary: UsageSummaryReport
        let targetDayKey: String
        if selectedRange == .sevenDays, let dk = inspectedDayKey, let targetDate = noonDate(for: dk) {
            summary = module.querySummary(days: 1, endDate: targetDate)
            targetDayKey = dk
        } else {
            summary = module.querySummary(days: selectedRange.rawValue)
            targetDayKey = todayKey
        }

        let hourly = module.queryHourlyBreakdown(dayKey: targetDayKey)
        let timeline = (selectedRange == .today || inspectedDayKey != nil)
            ? module.queryTimeline(dayKey: targetDayKey)
            : []

        // Order 24 hourly buckets starting from dayBoundaryHour
        let startHour = settings.usageDayBoundaryHour
        let byHour = Dictionary(uniqueKeysWithValues: hourly.map { ($0.hour, $0) })
        let orderedHourly = (0..<24).map { offset -> UsageHourlyBucket in
            let hour = (startHour + offset) % 24
            return byHour[hour] ?? UsageHourlyBucket(hour: hour, activeSeconds: 0, mediaSeconds: 0)
        }

        report = summary
        dailyTotals = daily
        hourlyBuckets = orderedHourly
        timelineRecords = timeline
    }
}

/// Resolve the local icon only when the row changes, never on a timer tick.
private struct UsageApplicationIcon: View {
    let bundleID: String
    @State private var image: NSImage?

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image).resizable().scaledToFit()
            } else {
                Image(systemName: "app").foregroundStyle(.secondary)
            }
        }
        .frame(width: 20, height: 20)
        .accessibilityHidden(true)
        .task(id: bundleID) {
            image = nil
            if !bundleID.isEmpty, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
                image = NSWorkspace.shared.icon(forFile: url.path)
            }
        }
    }
}
