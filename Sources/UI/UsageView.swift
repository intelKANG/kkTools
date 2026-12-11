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
        KKFloatingPageShell("用机时长") {
            modeBadge

            Picker("", selection: $selectedRange) {
                ForEach(RangeOption.allCases) { option in
                    Text(option.title).tag(option)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 156)

            Button("刷新") {
                reloadData()
            }
            .buttonStyle(KKSecondaryButtonStyle())
        } content: {
            KKModuleDisabledBanner(moduleId: module.id, moduleName: module.name)
            summaryCards
            chartCard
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
                if !Task.isCancelled {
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
                KKStateBadge("主动操作", tone: .success, showDot: true)
            } else if module.currentMode == "media" {
                KKStateBadge("媒体观看", tone: .accent, showDot: true)
            } else {
                KKStateBadge("当前闲置", tone: .neutral, showDot: true)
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

        let boundaryHour = settings.usageDayBoundaryHour
        let scopeTitle: String = {
            if selectedRange == .today {
                return "今日"
            }
            if let dk = inspectedDayKey {
                return shortDayLabel(dk)
            }
            return "近 7 天"
        }()

        return HStack(alignment: .top, spacing: KKSpace.md) {
            KKPlatter {
                VStack(alignment: .leading, spacing: KKSpace.xs) {
                    Text("\(scopeTitle)净活跃时长")
                        .font(KKFont.meta)
                        .foregroundStyle(KKTheme.textSecondary)
                        .lineLimit(1)
                    Text(KKFormat.durationZH(activeSec))
                        .font(KKFont.titleNumeric)
                        .foregroundStyle(KKTheme.textPrimary)
                        .lineLimit(1)
                    Text(verbatim: "闲置 > \(settings.usageIdleThresholdSec) s 自动扣减")
                        .font(KKFont.metaNumeric)
                        .foregroundStyle(KKTheme.textTertiary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }

            KKPlatter {
                VStack(alignment: .leading, spacing: KKSpace.xs) {
                    Text("\(scopeTitle)媒体观看")
                        .font(KKFont.meta)
                        .foregroundStyle(KKTheme.textSecondary)
                        .lineLimit(1)
                    Text(KKFormat.durationZH(mediaSec))
                        .font(KKFont.titleNumeric)
                        .foregroundStyle(KKTheme.textPrimary)
                        .lineLimit(1)
                    Text("无输入播放时长")
                        .font(KKFont.meta)
                        .foregroundStyle(KKTheme.textTertiary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }

            KKPlatter {
                VStack(alignment: .leading, spacing: KKSpace.xs) {
                    Text("活跃时段")
                        .font(KKFont.meta)
                        .foregroundStyle(KKTheme.textSecondary)
                        .lineLimit(1)
                    Text(activeWindowText)
                        .font(KKFont.titleNumeric)
                        .foregroundStyle(KKTheme.textPrimary)
                        .lineLimit(1)
                    Text(String(format: "每日 %02d:00 切日", boundaryHour))
                        .font(KKFont.metaNumeric)
                        .foregroundStyle(KKTheme.textTertiary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private var activeWindowText: String {
        guard let first = report?.firstActiveTs, let last = report?.lastActiveTs else {
            return "--:-- – --:--"
        }
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        return "\(formatter.string(from: Date(timeIntervalSince1970: first))) – \(formatter.string(from: Date(timeIntervalSince1970: last)))"
    }

    // MARK: - Chart Card

    private var chartCard: some View {
        KKGroupedSection(selectedRange == .today ? "24 小时分时段分布" : "近 7 天趋势") {
            HStack(spacing: KKSpace.md) {
                if selectedRange == .sevenDays, inspectedDayKey != nil {
                    Button("返回汇总") {
                        inspectedDayKey = nil
                    }
                    .buttonStyle(.plain)
                    .font(KKFont.metaMedium)
                    .foregroundStyle(KKTheme.accent)
                    .lineLimit(1)
                }
                legendItem(label: "主动操作", color: KKTheme.accent)
                legendItem(label: "媒体观看", color: KKTheme.accent.opacity(0.32))
            }
        } content: {
            if selectedRange == .today {
                hourlyBarChart
            } else {
                sevenDayBarChart
            }
        }
    }

    private func inspectedDayHourlyCard(dayKey: String) -> some View {
        KKGroupedSection("\(dayKey) 24 小时分时段分布") {
            Button("关闭") {
                inspectedDayKey = nil
            }
            .buttonStyle(.plain)
            .font(KKFont.metaMedium)
            .foregroundStyle(KKTheme.accent)
            .lineLimit(1)
        } content: {
            hourlyBarChart
        }
    }

    private func legendItem(label: String, color: Color) -> some View {
        HStack(spacing: KKSpace.xs) {
            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .fill(color)
                .frame(width: 10, height: 10)
            Text(label)
                .font(KKFont.meta)
                .foregroundStyle(KKTheme.textSecondary)
        }
    }

    /// 24-hour bar chart with explicit Y-axis scale (`60m` / `30m` / `0m`) and reference gridlines
    private var hourlyBarChart: some View {
        let bucketPeak = hourlyBuckets.map { $0.activeSeconds + $0.mediaSeconds }.max() ?? 0
        let yAxisMaxSec = max(3600.0, ceil(bucketPeak / 900.0) * 900.0)
        let topMinutes = Int((yAxisMaxSec / 60.0).rounded())
        let midMinutes = topMinutes / 2
        let chartHeight: CGFloat = 112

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
            .foregroundStyle(KKTheme.textTertiary)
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

                    HStack(alignment: .bottom, spacing: 4) {
                        ForEach(hourlyBuckets) { bucket in
                            let total = bucket.activeSeconds + bucket.mediaSeconds
                            let activeHeight = min(chartHeight, CGFloat(bucket.activeSeconds / yAxisMaxSec) * chartHeight)
                            let mediaHeight = min(chartHeight - activeHeight, CGFloat(bucket.mediaSeconds / yAxisMaxSec) * chartHeight)
                            VStack(spacing: 0) {
                                Spacer(minLength: 0)
                                if mediaHeight > 0.5 {
                                    Rectangle()
                                        .fill(KKTheme.accent.opacity(0.32))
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
                            .frame(maxWidth: .infinity, minHeight: chartHeight, maxHeight: chartHeight, alignment: .bottom)
                            .clipShape(RoundedRectangle(cornerRadius: 2, style: .continuous))
                            .help(
                                String(
                                    format: "%02d:00  主动 %@ · 媒体 %@",
                                    bucket.hour,
                                    KKFormat.durationZH(Int(bucket.activeSeconds)),
                                    KKFormat.durationZH(Int(bucket.mediaSeconds))
                                )
                            )
                        }
                    }
                }

                HStack(spacing: 4) {
                    ForEach(Array(hourlyBuckets.enumerated()), id: \.element.id) { idx, bucket in
                        Text(idx % 3 == 0 ? String(format: "%02d", bucket.hour) : "")
                            .font(KKFont.metaNumeric)
                            .foregroundStyle(KKTheme.textTertiary)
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
                                    .fill(KKTheme.accent.opacity(0.35))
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
                .foregroundStyle(KKTheme.textTertiary)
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
                            HStack {
                                Text(app.appName)
                                    .font(KKFont.body)
                                    .foregroundStyle(KKTheme.textPrimary)
                                    .lineLimit(1)
                                Text(categoryLabel(app.category))
                                    .font(KKFont.meta)
                                    .foregroundStyle(KKTheme.textTertiary)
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
                .foregroundStyle(KKTheme.textTertiary)
        } content: {
            if domains.isEmpty {
                KKEmptyState(
                    icon: "globe",
                    title: "暂无域名记录",
                    detail: "支持主流浏览器，自动跳过隐私窗口。"
                )
            } else {
                let topSlice = Array(domains.prefix(12))
                VStack(spacing: 0) {
                    ForEach(Array(topSlice.enumerated()), id: \.element.id) { idx, item in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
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
                    .foregroundStyle(KKTheme.textTertiary)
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
        let fmt = DateFormatter()
        fmt.dateFormat = "HH:mm"
        return "\(fmt.string(from: Date(timeIntervalSince1970: start)))–\(fmt.string(from: Date(timeIntervalSince1970: end)))"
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
                            .fill(KKTheme.accent.opacity(0.32))
                            .frame(width: mediaW)
                    }
                }
                .clipShape(Capsule())
            }
        }
        .frame(height: 5)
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
