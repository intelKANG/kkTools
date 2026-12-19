import AppKit
import SwiftUI

public struct ThermalView: View {
    @ObservedObject private var module: ThermalFanModule

    private enum ControlTab: String, CaseIterable, Identifiable, Hashable {
        case smart = "智能静音"
        case auto = "系统自动"
        case curve = "温控曲线"
        case preset = "预设档位"
        case constant = "固定转速"

        var id: String { rawValue }
    }

    private enum CurveRightPaneMode: String, CaseIterable, Identifiable, Hashable {
        case summary = "常用参数"
        case points = "精确点位"

        var id: String { rawValue }
    }

    private struct FanTargetOption: Identifiable, Hashable {
        let index: Int?
        let title: String

        var id: Int { index ?? -1 }
    }

    private enum ScheduleFallbackOption: String, CaseIterable, Identifiable, Hashable {
        case smartSilent = "智能静音"
        case auto = "系统自动"
        case sensorCurve = "温控曲线"

        var id: String { rawValue }

        var mode: FanControlMode {
            switch self {
            case .smartSilent: return .smartSilent
            case .auto: return .auto
            case .sensorCurve: return .sensorCurve
            }
        }

        static func from(_ mode: FanControlMode) -> ScheduleFallbackOption {
            switch mode {
            case .smartSilent: return .smartSilent
            case .sensorCurve: return .sensorCurve
            default: return .auto
            }
        }
    }

    private func displayModeLabel(_ mode: FanControlMode) -> String {
        switch mode {
        case .smartSilent: return "智能静音"
        case .auto: return "系统自动"
        case .sensorCurve: return "温控曲线"
        case .constant: return "固定转速"
        case .scheduled: return "定时调速"
        }
    }

    private enum PendingFanToast {
        case smart
        case auto
        case curve
    }

    @State private var selectedFanIndex: Int? = nil // nil = all fans
    @State private var selectedControlTab: ControlTab = .smart
    @State private var curveRightPane: CurveRightPaneMode = .summary
    @State private var customRPM: Double = 2200
    @State private var isDraggingConstantSlider: Bool = false
    @State private var useSteppedManualRPM: Bool = false
    @State private var showConstantSavedCheck: Bool = false
    @State private var draftCurve: FanCurveConfig = .smartSilentPreset
    @State private var selectedSensorGroup: ThermalSensorGroup? = nil
    @State private var showAllSensors: Bool = false
    @State private var showingRuleEditor: Bool = false
    @State private var editingRule: FanScheduleRule?
    @State private var deletingRule: FanScheduleRule?
    @State private var renamingSlotIndex: Int?
    @State private var renameSlotDraft: String = ""
    @State private var pendingToast: PendingFanToast?

    public init(module: ThermalFanModule) {
        self.module = module
    }

    private var activeFanMinRPM: Int {
        if let idx = selectedFanIndex, let fan = module.fans.first(where: { $0.index == idx }) {
            return fan.minRPM
        }
        return module.fans.first?.minRPM ?? 1000
    }

    private var activeFanMaxRPM: Int {
        if let idx = selectedFanIndex, let fan = module.fans.first(where: { $0.index == idx }) {
            return fan.maxRPM
        }
        return module.fans.first?.maxRPM ?? 4900
    }

    private var isTargetInSystemAuto: Bool {
        guard module.activeMode == .auto else { return false }
        if let idx = selectedFanIndex, let fan = module.fans.first(where: { $0.index == idx }) {
            return fan.mode == .auto
        }
        return module.fans.allSatisfy { $0.mode == .auto }
    }

    private var liveRawControlTemp: Double? {
        module.curveRawSensorTempC
            ?? module.sensorTemperature(for: draftCurve.sensor, customKey: draftCurve.customSensorKey)
            ?? module.compositeTemp
            ?? module.cpuAvgTemp
    }

    private var liveSmoothedControlTemp: Double? {
        module.curveSmoothedTempC
            ?? module.compositeTemp
            ?? liveRawControlTemp
    }

    private var userControlTabBinding: Binding<ControlTab> {
        Binding(
            get: { selectedControlTab },
            set: { newTab in
                selectedControlTab = newTab
                if newTab == .smart && module.activeMode != .smartSilent {
                    requestActivateSmartSilent()
                } else if newTab == .auto && !isTargetInSystemAuto {
                    requestRestoreSystemAuto()
                }
            }
        )
    }

    public var body: some View {
        KKFloatingPageShell("温控与风扇", scrollable: false) {
            if let watts = module.systemPowerWatts ?? module.dcInPowerWatts {
                KKStateBadge(String(format: "%.1f W", watts), tone: .neutral)
                    .monospacedDigit()
            }

            if module.hasFans {
                if module.safetyOverrideActive {
                    KKStateBadge("高温保护接管", tone: .danger, showDot: true)
                } else if module.isApplyingFanChange {
                    KKStateBadge("写入中…", tone: .accent, showDot: true)
                } else {
                    KKStateBadge(
                        displayModeLabel(module.activeMode),
                        tone: (module.activeMode == .smartSilent || module.activeMode == .auto) ? .success : .accent,
                        showDot: true
                    )
                }
            }

            Button("刷新") {
                module.refreshNow()
            }
            .buttonStyle(KKSecondaryButtonStyle())
            .disabled(!ThermalFanModule.deviceSupportsFanControl)
        } content: {
            ScrollViewReader { scrollProxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        Color.clear
                            .frame(height: 1)
                            .id("thermal-scroll-top")

                        VStack(alignment: .leading, spacing: KKSpace.lg) {
                            if !ThermalFanModule.deviceSupportsFanControl {
                                let model = ThermalFanModule.currentHardwareModel()
                                let modelSuffix = model.isEmpty ? "" : "（\(model)）"
                                alertBanner(
                                    text: "已自动识别当前设备\(modelSuffix)无内置风扇，已禁用温控与风扇功能且不进行后台硬件轮询。",
                                    tone: KKTheme.textSecondary,
                                    icon: "fan.slash"
                                )
                            } else {
                                KKModuleDisabledBanner(moduleId: module.id, moduleName: module.name)
                            }

                            if module.safetyOverrideActive, let reason = module.safetyOverrideReason {
                                alertBanner(text: reason, tone: KKTheme.statusDanger, icon: "flame.fill")
                            }

                            if let err = module.lastError {
                                alertBanner(
                                    text: err,
                                    tone: KKTheme.statusWarning,
                                    icon: "exclamationmark.triangle.fill",
                                    actionTitle: "重试",
                                    action: { module.refreshNow() }
                                )
                            }

                            if let fallbackNote = module.curveSensorFallbackNote {
                                alertBanner(text: fallbackNote, tone: KKTheme.statusWarning, icon: "externaldrive.badge.exclamationmark")
                            }

                            kpiStripRow
                            fanControlCard
                            if module.hasFans {
                                curveConfigurationCard
                                safetyGuardCard
                                fanScheduleCard
                            }
                            externalDrivesCard
                            sensorsAndTrendCard
                        }
                        .padding(.top, KKSpace.sm)
                        .padding(.horizontal, KKSpace.workspacePadding)
                        .padding(.top, KKSpace.md)
                        .padding(.bottom, KKSpace.lg)
                    }
                }
                .clipped()
                .onAppear {
                    scrollProxy.scrollTo("thermal-scroll-top", anchor: .top)
                    DispatchQueue.main.async {
                        scrollProxy.scrollTo("thermal-scroll-top", anchor: .top)
                    }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                        scrollProxy.scrollTo("thermal-scroll-top", anchor: .top)
                    }
                }
                .onChange(of: module.hasFans) { _, _ in
                    scrollProxy.scrollTo("thermal-scroll-top", anchor: .top)
                    DispatchQueue.main.async {
                        scrollProxy.scrollTo("thermal-scroll-top", anchor: .top)
                    }
                }
            }
        }
        .onAppear {
            if ThermalFanModule.deviceSupportsFanControl {
                module.setUIActive(true)
            }
            syncStateFromModule()
        }
        .onDisappear {
            module.setUIActive(false)
        }
        .onChange(of: module.activeMode) { _, _ in
            syncControlTabFromModule()
        }
        .onChange(of: module.isApplyingFanChange) { _, applying in
            if !applying {
                deliverPendingToastIfSucceeded()
            }
        }
        .onChange(of: module.fans) { _, _ in
            if module.activeMode != .constant && !isDraggingConstantSlider {
                syncCustomRPMFromFan()
            }
        }
        .onChange(of: selectedFanIndex) { _, newIdx in
            if let idx = newIdx {
                draftCurve = module.fanCurveConfigs[idx] ?? module.curveConfig
            } else {
                draftCurve = module.curveConfig
            }
            syncCustomRPMFromFan()
        }
        .sheet(isPresented: $showingRuleEditor) {
            FanScheduleRuleSheet(
                existing: editingRule,
                minRPM: activeFanMinRPM,
                maxRPM: activeFanMaxRPM,
                defaultCurve: draftCurve,
                onSave: { rule in
                    if editingRule != nil {
                        module.updateScheduleRule(rule)
                        HUDToast.shared.show("已更新定时规则「\(rule.name)」", style: .success)
                    } else {
                        module.addScheduleRule(rule)
                        HUDToast.shared.show("已添加定时规则「\(rule.name)」", style: .success)
                    }
                }
            )
        }
        .alert("重命名曲线预设", isPresented: Binding(
            get: { renamingSlotIndex != nil },
            set: { if !$0 { renamingSlotIndex = nil } }
        )) {
            TextField("预设名称", text: $renameSlotDraft)
            Button("取消", role: .cancel) { renamingSlotIndex = nil }
            Button("保存") {
                if let idx = renamingSlotIndex {
                    module.renameCurvePresetSlot(idx, name: renameSlotDraft)
                }
                renamingSlotIndex = nil
            }
        } message: {
            Text("输入新的曲线预设名称")
        }
        .alert("删除定时规则", isPresented: Binding(
            get: { deletingRule != nil },
            set: { if !$0 { deletingRule = nil } }
        )) {
            Button("取消", role: .cancel) { deletingRule = nil }
            Button("删除", role: .destructive) {
                if let rule = deletingRule {
                    module.deleteScheduleRule(id: rule.id)
                    HUDToast.shared.show("已删除定时规则「\(rule.name)」", style: .info)
                }
                deletingRule = nil
            }
        } message: {
            Text("确定删除定时调速规则「\(deletingRule?.name ?? "")」？")
        }
    }

    private func requestActivateSmartSilent() {
        pendingToast = .smart
        module.activateSmartSilentMode(fanIndex: selectedFanIndex)
        scheduleFallbackToastCheck()
    }

    private func requestRestoreSystemAuto() {
        pendingToast = .auto
        module.setFanAuto(fanIndex: selectedFanIndex)
        scheduleFallbackToastCheck()
    }

    private func requestActivateCurve() {
        pendingToast = .curve
        module.activateCurveMode(config: draftCurve, fanIndex: selectedFanIndex)
        scheduleFallbackToastCheck()
    }

    private func scheduleFallbackToastCheck() {
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 160_000_000)
            if !module.isApplyingFanChange {
                deliverPendingToastIfSucceeded()
            }
        }
    }

    private func deliverPendingToastIfSucceeded() {
        guard let pending = pendingToast else { return }
        pendingToast = nil
        guard module.lastError == nil else {
            syncControlTabFromModule()
            return
        }
        switch pending {
        case .smart:
            if module.activeMode == .smartSilent {
                HUDToast.shared.show("已开启智能静音模式", style: .success)
            }
        case .auto:
            if module.activeMode == .auto {
                HUDToast.shared.show("已恢复系统自动调速", style: .success)
            }
        case .curve:
            if module.activeMode == .sensorCurve {
                HUDToast.shared.show("已启用温控曲线模式", style: .success)
            }
        }
    }

    // MARK: - Inline Alert Banner

    private func alertBanner(
        text: String,
        tone: Color,
        icon: String,
        actionTitle: String? = nil,
        action: (() -> Void)? = nil
    ) -> some View {
        HStack(spacing: KKSpace.sm) {
            Image(systemName: icon)
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(tone)
            Text(text)
                .font(KKFont.metaNumeric)
                .foregroundStyle(KKTheme.textPrimary)
            Spacer(minLength: KKSpace.sm)
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .buttonStyle(KKSecondaryButtonStyle())
            }
        }
        .padding(KKSpace.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: KKSpace.radiusGroup, style: .continuous)
                .fill(tone.opacity(0.10))
        )
        .overlay(
            RoundedRectangle(cornerRadius: KKSpace.radiusGroup, style: .continuous)
                .strokeBorder(tone.opacity(0.32), lineWidth: 1)
        )
    }

    // MARK: - 1. Top Live KPI Strip (Shows Both Raw & Smoothed Control Temperature)

    private var kpiStripRow: some View {
        let firstExt = module.externalDrives.first(where: { $0.temperatureC != nil }) ?? module.externalDrives.first
        let firstFan = module.fans.first
        let peakDetailColor: Color = {
            guard let peak = module.cpuMaxTemp else { return KKTheme.textTertiary }
            if peak >= 88 { return KKTheme.statusDanger }
            if peak >= 78 { return KKTheme.statusWarning }
            return KKTheme.textTertiary
        }()

        let hasExtTemp = (module.maxExternalDriveTemp != nil)
        let storageTitle = hasExtTemp ? "外置硬盘" : "内置 SSD"
        let storagePrimary = hasExtTemp ? module.maxExternalDriveTemp : module.ssdTemp
        let storageDetail: String = {
            if hasExtTemp {
                if let ssd = module.ssdTemp {
                    return "内置 \(KKFormat.temperature(ssd)) · \(firstExt?.displayName ?? "NVMe")"
                }
                return firstExt?.displayName ?? "NVMe SMART"
            }
            return module.batteryTemp.map { "电池 \(KKFormat.temperature($0))" } ?? "内置 NVMe"
        }()

        return HStack(spacing: KKSpace.sm) {
            kpiTile(
                label: "CPU 均温",
                valueText: module.cpuAvgTemp.map { KKFormat.temperature($0) } ?? "-- °C",
                valueColor: tempColor(module.cpuAvgTemp),
                detail: module.cpuMaxTemp.map { "峰值 \(KKFormat.temperature($0))" } ?? "AppleSMC",
                detailColor: peakDetailColor
            )
            kpiTile(
                label: "控速温度",
                valueText: liveSmoothedControlTemp.map { KKFormat.temperaturePrecise($0) } ?? "-- °C",
                valueColor: KKTheme.accent,
                detail: liveRawControlTemp.map { "实时 \(KKFormat.temperaturePrecise($0))" } ?? "控速参考"
            )
            kpiTile(
                label: "GPU 温度",
                valueText: module.gpuTemp.map { KKFormat.temperature($0) } ?? "-- °C",
                valueColor: tempColor(module.gpuTemp),
                detail: module.socTemp.map { "主板 \(KKFormat.temperature($0))" } ?? "AppleSMC"
            )
            kpiTile(
                label: storageTitle,
                valueText: storagePrimary.map { KKFormat.temperature($0) } ?? "-- °C",
                valueColor: tempColor(storagePrimary, warnAt: 55, dangerAt: 68),
                detail: storageDetail
            )
            kpiTile(
                label: "当前风扇",
                valueText: firstFan.map { KKFormat.rpm($0.actualRPM) } ?? "无风扇",
                valueColor: KKTheme.textPrimary,
                detail: firstFan.map { "\($0.rpmPercentage)% · \(displayModeLabel($0.controlMode))" } ?? "被动散热"
            )
        }
    }

    private func kpiTile(
        label: String,
        valueText: String,
        valueColor: Color,
        detail: String,
        detailColor: Color = KKTheme.textTertiary
    ) -> some View {
        KKCard(padding: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(label)
                    .font(KKFont.meta)
                    .foregroundStyle(KKTheme.textSecondary)
                    .lineLimit(1)
                Text(valueText)
                    .font(KKFont.titleNumeric)
                    .foregroundStyle(valueColor)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Text(detail)
                    .font(KKFont.metaNumeric)
                    .foregroundStyle(detailColor)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func tempColor(_ celsius: Double?, warnAt: Double = 72, dangerAt: Double = 85) -> Color {
        guard let c = celsius else { return KKTheme.textPrimary }
        if c >= dangerAt { return KKTheme.statusDanger }
        if c >= warnAt { return KKTheme.statusWarning }
        return KKTheme.textPrimary
    }

    // MARK: - 2. Multi-Fan Status & Mode Control Bar

    private var fanControlCard: some View {
        let isSmartActive = (module.activeMode == .smartSilent)
        let rawT = liveRawControlTemp
        let smoothT = liveSmoothedControlTemp
        let spikeSuppressed: Bool = {
            guard let r = rawT, let s = smoothT else { return false }
            return (r - s) >= 2.5
        }()
        let targetRPM: Int? = {
            if isSmartActive, let live = module.curveComputedTargetRPM {
                return live
            }
            return smoothT.map {
                FanCurveConfig.smartSilentPreset.evaluateTargetRPM(
                    temperatureC: $0,
                    hardwareMinRPM: activeFanMinRPM,
                    hardwareMaxRPM: activeFanMaxRPM
                )
            }
        }()

        return KKCard {
            VStack(alignment: .leading, spacing: KKSpace.md) {
                KKSectionHeader("风扇状态与模式") {
                    HStack(spacing: KKSpace.sm) {
                        if spikeSuppressed {
                            KKStateBadge("已过滤瞬时高温", tone: .warning)
                        }

                        if module.fans.count > 1 {
                            let fanOptions = [FanTargetOption(index: nil, title: "全部风扇")]
                                + module.fans.map { FanTargetOption(index: $0.index, title: $0.name) }
                            let currentSelection = fanOptions.first(where: { $0.index == selectedFanIndex })
                                ?? FanTargetOption(index: nil, title: "全部风扇")
                            KKSegmentedControl(
                                items: fanOptions,
                                selection: currentSelection,
                                onSelect: { selectedFanIndex = $0.index },
                                title: { $0.title }
                            )
                        } else if !module.hasFans {
                            KKStateBadge("无内置风扇", tone: .neutral)
                        }
                    }
                }

                if !module.hasFans {
                    Text("当前机型为无风扇被动散热，仅展示温度与外置硬盘传感数据。")
                        .font(KKFont.body)
                        .foregroundStyle(KKTheme.textSecondary)
                } else {
                    // Live per-fan RPM telemetry rows (zero thousand-comma formatting)
                    VStack(spacing: KKSpace.sm) {
                        ForEach(module.fans) { fan in
                            HStack(spacing: KKSpace.sm) {
                                Text(fan.name)
                                    .font(KKFont.bodyMedium)
                                    .foregroundStyle(KKTheme.textPrimary)
                                    .frame(width: 68, alignment: .leading)
                                    .lineLimit(1)

                                Text(KKFormat.rpm(fan.actualRPM))
                                    .font(KKFont.sectionNumeric)
                                    .foregroundStyle(KKTheme.textPrimary)
                                    .frame(width: 82, alignment: .leading)

                                GeometryReader { geo in
                                    let ratio = min(max(fan.percentage / 100.0, 0), 1)
                                    ZStack(alignment: .leading) {
                                        Capsule()
                                            .fill(KKTheme.border.opacity(0.45))
                                        Capsule()
                                            .fill(
                                                fan.controlMode == .auto
                                                    ? KKTheme.textSecondary.opacity(0.65)
                                                    : (fan.controlMode == .smartSilent ? KKTheme.statusOnline : KKTheme.accent)
                                            )
                                            .frame(width: max(4, geo.size.width * ratio))
                                    }
                                }
                                .frame(height: 6)

                                Text(verbatim: "\(fan.rpmPercentage)%")
                                    .font(KKFont.metaMediumNumeric)
                                    .foregroundStyle(KKTheme.textSecondary)
                                    .frame(width: 36, alignment: .trailing)

                                Text(verbatim: "目标 \(fan.targetRPM)")
                                    .font(KKFont.metaNumeric)
                                    .foregroundStyle(KKTheme.textSecondary)
                                    .frame(width: 74, alignment: .trailing)

                                Text(verbatim: "\(fan.minRPM)–\(fan.maxRPM)")
                                    .font(KKFont.metaNumeric)
                                    .foregroundStyle(KKTheme.textTertiary)
                                    .frame(width: 72, alignment: .trailing)
                            }
                        }
                    }

                    KKHairlineDivider()

                    // Mode selector bar
                    HStack(spacing: KKSpace.sm) {
                        Text("控制模式")
                            .font(KKFont.body)
                            .foregroundStyle(KKTheme.textSecondary)
                            .lineLimit(1)

                        KKSegmentedControl(
                            items: ControlTab.allCases,
                            selection: userControlTabBinding,
                            title: { $0.rawValue }
                        )

                        Spacer(minLength: KKSpace.xs)
                    }

                    // Contextual mode controls (fixed minHeight prevents vertical page jumping across tabs)
                    Group {
                        switch selectedControlTab {
                        case .smart:
                            HStack(spacing: KKSpace.md) {
                                HStack(spacing: 4) {
                                    Text("实时")
                                        .font(KKFont.meta)
                                        .foregroundStyle(KKTheme.textSecondary)
                                    Text(rawT.map { KKFormat.temperaturePrecise($0) } ?? "-- °C")
                                        .font(KKFont.metaMediumNumeric)
                                        .foregroundStyle(tempColor(rawT))
                                }

                                Image(systemName: "arrow.right")
                                    .font(.system(size: 10, weight: .medium))
                                    .foregroundStyle(KKTheme.textTertiary)

                                HStack(spacing: 4) {
                                    Text("控速温度")
                                        .font(KKFont.meta)
                                        .foregroundStyle(KKTheme.textSecondary)
                                    Text(smoothT.map { KKFormat.temperaturePrecise($0) } ?? "-- °C")
                                        .font(KKFont.metaMediumNumeric)
                                        .foregroundStyle(KKTheme.accent)
                                }

                                if let rpm = targetRPM, (isSmartActive || module.activeMode == .sensorCurve) {
                                    Image(systemName: "arrow.right")
                                        .font(.system(size: 10, weight: .medium))
                                        .foregroundStyle(KKTheme.textTertiary)

                                    Text("目标 \(KKFormat.rpm(rpm))")
                                        .font(KKFont.metaMediumNumeric)
                                        .foregroundStyle(KKTheme.textPrimary)
                                }

                                Spacer(minLength: KKSpace.xs)

                                if isSmartActive {
                                    Text(module.curveControlStatusText)
                                        .font(KKFont.metaNumeric)
                                        .foregroundStyle(KKTheme.textSecondary)
                                        .lineLimit(1)
                                }
                            }

                        case .auto:
                            HStack(spacing: KKSpace.sm) {
                                Image(systemName: "checkmark.circle.fill")
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(KKTheme.statusOnline)
                                Text("由 macOS 系统自动调节风扇转速")
                                    .font(KKFont.meta)
                                    .foregroundStyle(KKTheme.textSecondary)
                                    .lineLimit(1)
                                Spacer(minLength: 0)
                            }

                        case .preset:
                            HStack(spacing: KKSpace.xs) {
                                ForEach([FanPreset.quiet, .balanced, .cool, .max], id: \.self) { preset in
                                    let targetRPM = ThermalFanModule.presetRPM(
                                        for: preset,
                                        minRPM: activeFanMinRPM,
                                        maxRPM: activeFanMaxRPM
                                    )
                                    let title: String = {
                                        if let rpm = targetRPM {
                                            return "\(preset.displayName) · \(String(rpm))"
                                        }
                                        return preset.displayName
                                    }()
                                    let isHighlighted = (preset == .smartSilent && module.activeMode == .smartSilent)
                                        || (module.activeMode == .constant && module.activePreset == preset)
                                    Button {
                                        module.applyPreset(preset, fanIndex: selectedFanIndex)
                                    } label: {
                                        Text(title)
                                            .monospacedDigit()
                                            .lineLimit(1)
                                    }
                                    .buttonStyle(KKEqualWidthSecondaryButtonStyle(isHighlighted: isHighlighted))
                                    .disabled(module.isApplyingFanChange)
                                }
                            }

                        case .constant:
                            let low = Double(max(800, activeFanMinRPM))
                            let high = Double(max(low + 500, Double(activeFanMaxRPM)))
                            let stepVal: Double = useSteppedManualRPM ? 500 : 50
                            let sliderBinding = Binding<Double>(
                                get: { min(max(customRPM, low), high) },
                                set: { newVal in
                                    let snapped = (newVal / stepVal).rounded() * stepVal
                                    customRPM = min(max(snapped, low), high)
                                }
                            )
                            HStack(spacing: KKSpace.sm) {
                                Text("目标转速")
                                    .font(KKFont.body)
                                    .foregroundStyle(KKTheme.textSecondary)
                                    .lineLimit(1)
                                Slider(
                                    value: sliderBinding,
                                    in: low...high,
                                    onEditingChanged: { editing in
                                        isDraggingConstantSlider = editing
                                        if !editing {
                                            commitConstantSliderRPM()
                                        }
                                    }
                                )
                                .frame(maxWidth: 240)

                                Text(KKFormat.rpm(Int(customRPM.rounded())))
                                    .font(KKFont.bodyMediumNumeric)
                                    .foregroundStyle(isDraggingConstantSlider ? KKTheme.accent : KKTheme.textPrimary)
                                    .frame(width: 82, alignment: .trailing)

                                if isDraggingConstantSlider {
                                    Text("松手应用")
                                        .font(KKFont.meta)
                                        .foregroundStyle(KKTheme.accent)
                                        .lineLimit(1)
                                } else if showConstantSavedCheck {
                                    HStack(spacing: 3) {
                                        Image(systemName: "checkmark")
                                            .font(.system(size: 10, weight: .bold))
                                        Text("已应用")
                                            .font(KKFont.metaMedium)
                                            .lineLimit(1)
                                    }
                                    .foregroundStyle(KKTheme.statusOnline)
                                }

                                Spacer(minLength: KKSpace.xs)

                                Toggle("按 500 步进", isOn: $useSteppedManualRPM)
                                    .toggleStyle(.checkbox)
                                    .font(KKFont.metaNumeric)
                                    .foregroundStyle(KKTheme.textSecondary)

                                Button("应用") {
                                    commitConstantSliderRPM()
                                }
                                .buttonStyle(KKPrimaryButtonStyle())
                                .disabled(module.isApplyingFanChange)
                            }

                        case .curve:
                            HStack(spacing: KKSpace.sm) {
                                let computedRPM = smoothT.map {
                                    draftCurve.evaluateTargetRPM(
                                        temperatureC: $0,
                                        hardwareMinRPM: activeFanMinRPM,
                                        hardwareMaxRPM: activeFanMaxRPM
                                    )
                                }
                                Text("监测 \(draftCurve.sensor.displayName)")
                                    .font(KKFont.metaMedium)
                                    .foregroundStyle(KKTheme.textSecondary)
                                    .lineLimit(1)
                                if let r = rawT, let s = smoothT, let rpm = computedRPM {
                                    Text("实时 \(KKFormat.temperaturePrecise(r)) · 控速 \(KKFormat.temperaturePrecise(s)) → \(KKFormat.rpm(rpm))")
                                        .font(KKFont.bodyMediumNumeric)
                                        .foregroundStyle(KKTheme.accent)
                                        .lineLimit(1)
                                }
                                Spacer()
                            }
                        }
                    }
                    .frame(minHeight: 36, alignment: .center)
                }
            }
        }
    }

    private func commitConstantSliderRPM() {
        let low = max(800, activeFanMinRPM)
        let high = max(low + 500, activeFanMaxRPM)
        let stepSize = useSteppedManualRPM ? 500.0 : 50.0
        let snapped = min(max(Int((customRPM / stepSize).rounded() * stepSize), low), high)
        customRPM = Double(snapped)
        module.setFanManual(rpm: snapped, fanIndex: selectedFanIndex)
        showConstantSavedCheck = true
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_400_000_000)
            showConstantSavedCheck = false
        }
    }

    // MARK: - 3. iFanControl-Grade Interactive 5-Point Curve Editor Card

    private var curveConfigurationCard: some View {
        let minHW = activeFanMinRPM
        let maxHW = max(minHW + 400, activeFanMaxRPM)
        let rawTemp = module.sensorTemperature(for: draftCurve.sensor, customKey: draftCurve.customSensorKey)
        let smoothedTemp: Double? = {
            if draftCurve.sensor == module.curveConfig(for: selectedFanIndex ?? 0).sensor {
                return module.curveSmoothedTempC ?? rawTemp
            }
            return rawTemp
        }()
        let currentTarget = (smoothedTemp ?? rawTemp).map {
            draftCurve.evaluateTargetRPM(temperatureC: $0, hardwareMinRPM: minHW, hardwareMaxRPM: maxHW)
        }
        let effectivePts = draftCurve.effectivePoints(hardwareMinRPM: minHW, hardwareMaxRPM: maxHW)

        return KKCard {
            VStack(alignment: .leading, spacing: KKSpace.md) {
                // Header: 3 Renamable Preset Slots + Built-in Templates Menu + Activate Button
                HStack(spacing: KKSpace.xs) {
                    Text("温控曲线编辑器")
                        .font(KKFont.section)
                        .foregroundStyle(KKTheme.textPrimary)
                        .lineLimit(1)

                    if module.activeMode == .smartSilent {
                        KKStateBadge("草稿", tone: .neutral)
                    } else if module.activeMode == .sensorCurve,
                              let slot = module.curvePresetSlots.first(where: { $0.id == module.activeCurvePresetSlotIndex }) {
                        KKStateBadge("运行中 · \(slot.name)", tone: .success, showDot: true)
                    }

                    Spacer(minLength: KKSpace.xs)

                    // 3 Renamable Preset Slots + Built-in Templates Menu
                    HStack(spacing: KKSpace.xs) {
                        ForEach(module.curvePresetSlots) { slot in
                            let isSelected = (module.activeCurvePresetSlotIndex == slot.id)
                            Button {
                                module.selectCurvePresetSlot(slot.id, fanIndex: selectedFanIndex)
                                draftCurve = module.curvePresetSlots[slot.id].config
                            } label: {
                                Text(slot.name)
                                    .lineLimit(1)
                            }
                            .buttonStyle(KKGlassCapsuleButtonStyle(isSelected: isSelected, horizontalPadding: 10, verticalPadding: 4))
                            .contextMenu {
                                Button("重命名「\(slot.name)」…") {
                                    renameSlotDraft = slot.name
                                    renamingSlotIndex = slot.id
                                }
                                Button("重置此预设槽位") {
                                    module.resetCurvePresetSlot(slot.id)
                                    if module.activeCurvePresetSlotIndex == slot.id {
                                        draftCurve = module.curvePresetSlots[slot.id].config
                                    }
                                }
                            }
                            .help("点击切换预设槽位，右键可重命名或重置")
                        }

                        Menu {
                            Button("智能静音（64 °C 以下 1100 RPM）") {
                                applyCurveTemplate(.smartSilentPreset, suggestedSlotName: "智能静音")
                            }
                            Button("日常均衡（5 点平滑曲线）") {
                                applyCurveTemplate(.balancedPreset, suggestedSlotName: "均衡散热")
                            }
                            Button("性能散热（积极降温）") {
                                applyCurveTemplate(.coolingPreset, suggestedSlotName: "性能散热")
                            }
                            Button("外置硬盘温控（NVMe 控温）") {
                                applyCurveTemplate(.externalDrivePreset, suggestedSlotName: "外置盘联动")
                            }
                            Divider()
                            Button("iFanControl 默认曲线") {
                                applyCurveTemplate(.iFanDefaultPreset(maxRPM: maxHW), suggestedSlotName: "iFanControl")
                            }
                        } label: {
                            Text("模板")
                                .font(KKFont.metaMedium)
                                .foregroundStyle(KKTheme.textPrimary)
                                .lineLimit(1)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 4)
                                .background(
                                    RoundedRectangle(cornerRadius: KKSpace.radiusSmall, style: .continuous)
                                        .fill(Color.primary.opacity(0.06))
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: KKSpace.radiusSmall, style: .continuous)
                                        .strokeBorder(KKTheme.hairlineSeparator, lineWidth: 0.75)
                                )
                        }
                        .menuStyle(.borderlessButton)
                        .fixedSize()
                    }

                    Button(module.activeMode == .sensorCurve ? "更新曲线" : "启用曲线") {
                        selectedControlTab = .curve
                        requestActivateCurve()
                    }
                    .buttonStyle(KKPrimaryButtonStyle())
                    .disabled(module.isApplyingFanChange)
                }

                HStack(alignment: .top, spacing: KKSpace.md) {
                    // Left: Interactive Drag-Control-Point Curve Graph with Dual Temp Markers & Live Tooltip
                    VStack(alignment: .leading, spacing: KKSpace.xs) {
                        FanCurveChartView(
                            config: $draftCurve,
                            hardwareMinRPM: minHW,
                            hardwareMaxRPM: maxHW,
                            rawTempC: rawTemp,
                            smoothedTempC: smoothedTemp ?? rawTemp,
                            currentTargetRPM: currentTarget,
                            safetyTempC: module.safetyGuardEnabled ? module.safetyTempC : nil,
                            onCommit: {
                                commitCurveDraft()
                            }
                        )
                        .frame(height: 214)

                        // Bottom Graph Status & Action Bar
                        HStack(spacing: KKSpace.xs) {
                            if let s = smoothedTemp ?? rawTemp, let rpm = currentTarget {
                                if let r = rawTemp, abs(r - s) >= 0.8 {
                                    Text("实时 \(KKFormat.temperaturePrecise(r)) · 控速 \(KKFormat.temperaturePrecise(s)) → \(KKFormat.rpm(rpm))")
                                        .font(KKFont.metaMediumNumeric)
                                        .foregroundStyle(KKTheme.accent)
                                        .lineLimit(1)
                                } else {
                                    Text("控速 \(KKFormat.temperaturePrecise(s)) → \(KKFormat.rpm(rpm))")
                                        .font(KKFont.metaMediumNumeric)
                                        .foregroundStyle(KKTheme.accent)
                                        .lineLimit(1)
                                }
                            } else {
                                Text("等待传感器读数")
                                    .font(KKFont.meta)
                                    .foregroundStyle(KKTheme.textTertiary)
                                    .lineLimit(1)
                            }

                            Spacer(minLength: KKSpace.xs)

                            Toggle(
                                "平滑曲线",
                                isOn: Binding(
                                    get: { draftCurve.smoothCurve },
                                    set: { val in
                                        draftCurve.smoothCurve = val
                                        commitCurveDraft()
                                    }
                                )
                            )
                            .toggleStyle(.checkbox)
                            .font(KKFont.meta)
                            .foregroundStyle(KKTheme.textSecondary)

                            Text("·")
                                .font(KKFont.meta)
                                .foregroundStyle(KKTheme.textTertiary)

                            Button("+ 控制点") {
                                addIntermediateCurvePoint(minHW: minHW, maxHW: maxHW)
                            }
                            .buttonStyle(.plain)
                            .font(KKFont.metaMedium)
                            .foregroundStyle(effectivePts.count >= 7 ? KKTheme.textTertiary : KKTheme.accent)
                            .lineLimit(1)
                            .disabled(effectivePts.count >= 7)

                            if effectivePts.count > 2 {
                                Text("·")
                                    .font(KKFont.meta)
                                    .foregroundStyle(KKTheme.textTertiary)

                                Button("- 删点") {
                                    removeMiddleCurvePoint(minHW: minHW, maxHW: maxHW)
                                }
                                .buttonStyle(.plain)
                                .font(KKFont.meta)
                                .foregroundStyle(KKTheme.textSecondary)
                                .lineLimit(1)
                            }

                            Text("·")
                                .font(KKFont.meta)
                                .foregroundStyle(KKTheme.textTertiary)

                            Button("重置") {
                                applyCurveTemplate(.smartSilentPreset)
                            }
                            .buttonStyle(.plain)
                            .font(KKFont.meta)
                            .foregroundStyle(KKTheme.textSecondary)
                            .lineLimit(1)
                        }
                    }
                    .frame(maxWidth: .infinity)

                    // Right: Summary Parameters OR Exact Per-Point Numeric Editor (244pt width fits cleanly at 780pt min window)
                    VStack(alignment: .leading, spacing: 8) {
                        KKSegmentedControl(
                            items: CurveRightPaneMode.allCases,
                            selection: $curveRightPane,
                            title: { $0.rawValue }
                        )

                        if curveRightPane == .summary {
                            curveSummaryParametersPane(minHW: minHW, maxHW: maxHW)
                        } else {
                            curveNumericPointsPane(points: effectivePts, minHW: minHW, maxHW: maxHW)
                        }
                    }
                    .frame(width: 244, alignment: .topLeading)
                    .frame(minHeight: 244, alignment: .topLeading)
                }
            }
        }
    }

    @ViewBuilder
    private func curveSummaryParametersPane(minHW: Int, maxHW: Int) -> some View {
        HStack {
            Text("监测传感器")
                .font(KKFont.metaMedium)
                .foregroundStyle(KKTheme.textSecondary)
            Spacer()
            Picker(
                "",
                selection: Binding(
                    get: { draftCurve.sensor },
                    set: { newSensor in
                        draftCurve.sensor = newSensor
                        if newSensor == .customKey && draftCurve.customSensorKey == nil {
                            draftCurve.customSensorKey = module.sensors.first?.key
                        }
                        commitCurveDraft()
                    }
                )
            ) {
                ForEach(FanCurveSensor.allCases, id: \.self) { sensor in
                    Text(sensor.displayName).tag(sensor)
                }
            }
            .labelsHidden()
            .frame(width: 152)
        }

        if draftCurve.sensor == .customKey && !module.sensors.isEmpty {
            HStack {
                Text("传感器键")
                    .font(KKFont.metaMedium)
                    .foregroundStyle(KKTheme.textSecondary)
                Spacer()
                Picker(
                    "",
                    selection: Binding(
                        get: { draftCurve.customSensorKey ?? module.sensors.first?.key ?? "" },
                        set: { key in
                            draftCurve.customSensorKey = key
                            commitCurveDraft()
                        }
                    )
                ) {
                    ForEach(module.sensors.prefix(50)) { sensor in
                        Text("\(sensor.label)").tag(sensor.key)
                    }
                }
                .labelsHidden()
                .frame(width: 152)
            }
        }

        Divider()

        curveTempStepper(
            title: "起转温度",
            value: Binding(
                get: { Int(draftCurve.startTempC.rounded()) },
                set: { val in
                    updateStartTempPreservingCustomPoints(Double(val))
                }
            ),
            range: 20...90
        )

        curveTempStepper(
            title: "满速温度",
            value: Binding(
                get: { Int(draftCurve.maxTempC.rounded()) },
                set: { val in
                    updateMaxTempPreservingCustomPoints(Double(val))
                }
            ),
            range: 40...100
        )

        curveRPMStepper(
            title: "最低转速",
            value: Binding(
                get: { min(max(draftCurve.minRPM, minHW), maxHW) },
                set: { val in
                    updateMinRPMPreservingCustomPoints(val)
                }
            ),
            range: minHW...maxHW
        )

        curveRPMStepper(
            title: "最高转速",
            value: Binding(
                get: { min(max(draftCurve.maxRPM, draftCurve.minRPM), maxHW) },
                set: { val in
                    updateMaxRPMPreservingCustomPoints(val)
                }
            ),
            range: minHW...maxHW
        )

        // Safety Floor RPM (safetyFloorRPM)
        HStack(spacing: KKSpace.xs) {
            Text("保底转速")
                .font(KKFont.metaMedium)
                .foregroundStyle(KKTheme.textSecondary)
                .lineLimit(1)
            Spacer()
            if let floorRPM = draftCurve.safetyFloorRPM {
                Text(verbatim: "\(floorRPM)")
                    .font(KKFont.metaMediumNumeric)
                    .foregroundStyle(KKTheme.accent)
                Stepper(
                    "",
                    value: Binding(
                        get: { min(max(floorRPM, minHW), maxHW) },
                        set: { newVal in
                            draftCurve.safetyFloorRPM = newVal
                            commitCurveDraft()
                        }
                    ),
                    in: minHW...maxHW,
                    step: 100
                )
                .labelsHidden()
                .controlSize(.small)
            }
            Toggle(
                "",
                isOn: Binding(
                    get: { draftCurve.safetyFloorRPM != nil },
                    set: { enabled in
                        draftCurve.safetyFloorRPM = enabled
                            ? max(minHW, min(maxHW, max(draftCurve.minRPM, minHW + 200)))
                            : nil
                        commitCurveDraft()
                    }
                )
            )
            .labelsHidden()
            .toggleStyle(.switch)
            .controlSize(.mini)
        }

        HStack {
            Text("降温缓冲")
                .font(KKFont.metaMedium)
                .foregroundStyle(KKTheme.textSecondary)
            Spacer()
            Picker(
                "",
                selection: Binding(
                    get: { draftCurve.hysteresisC },
                    set: { val in
                        draftCurve.hysteresisC = val
                        commitCurveDraft()
                    }
                )
            ) {
                Text("1.5 °C").monospacedDigit().tag(1.5)
                Text("2.0 °C").monospacedDigit().tag(2.0)
                Text("2.5 °C").monospacedDigit().tag(2.5)
                Text("3.0 °C").monospacedDigit().tag(3.0)
                Text("4.0 °C").monospacedDigit().tag(4.0)
            }
            .labelsHidden()
            .frame(width: 92)
        }
    }

    @ViewBuilder
    private func curveNumericPointsPane(points: [FanCurvePoint], minHW: Int, maxHW: Int) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("节点")
                    .font(KKFont.meta)
                    .foregroundStyle(KKTheme.textTertiary)
                    .frame(width: 26, alignment: .leading)
                Text("温度")
                    .font(KKFont.meta)
                    .foregroundStyle(KKTheme.textTertiary)
                    .frame(width: 78, alignment: .leading)
                Text("目标转速")
                    .font(KKFont.meta)
                    .foregroundStyle(KKTheme.textTertiary)
                Spacer()
            }

            ForEach(Array(points.enumerated()), id: \.element.id) { idx, pt in
                let minAllowedT = idx > 0 ? Int(points[idx - 1].tempC.rounded()) + 2 : 20
                let maxAllowedT = idx < (points.count - 1) ? Int(points[idx + 1].tempC.rounded()) - 2 : 100
                let safeMinT = min(minAllowedT, maxAllowedT)
                let safeMaxT = max(minAllowedT, maxAllowedT)

                HStack(spacing: 4) {
                    Text(verbatim: "#\(idx + 1)")
                        .font(KKFont.monoMeta)
                        .foregroundStyle(KKTheme.textSecondary)
                        .frame(width: 22, alignment: .leading)

                    Text(verbatim: "\(Int(pt.tempC.rounded()))°")
                        .font(KKFont.metaMediumNumeric)
                        .frame(width: 30, alignment: .trailing)

                    Stepper(
                        "",
                        value: Binding(
                            get: { min(max(Int(pt.tempC.rounded()), safeMinT), safeMaxT) },
                            set: { newT in
                                updateNumericPoint(at: idx, tempC: Double(newT), rpm: pt.rpm, minHW: minHW, maxHW: maxHW)
                            }
                        ),
                        in: safeMinT...safeMaxT,
                        step: 1
                    )
                    .labelsHidden()
                    .controlSize(.mini)

                    Text(verbatim: "\(pt.rpm)")
                        .font(KKFont.metaMediumNumeric)
                        .foregroundStyle(KKTheme.accent)
                        .frame(width: 42, alignment: .trailing)

                    Stepper(
                        "",
                        value: Binding(
                            get: { min(max(pt.rpm, minHW), maxHW) },
                            set: { newRPM in
                                updateNumericPoint(at: idx, tempC: pt.tempC, rpm: newRPM, minHW: minHW, maxHW: maxHW)
                            }
                        ),
                        in: minHW...maxHW,
                        step: 50
                    )
                    .labelsHidden()
                    .controlSize(.mini)

                    if points.count > 2 && idx > 0 && idx < points.count - 1 {
                        Button {
                            deleteCurvePoint(at: idx, minHW: minHW, maxHW: maxHW)
                        } label: {
                            Image(systemName: "minus.circle")
                                .font(.system(size: 11))
                                .foregroundStyle(KKTheme.textTertiary)
                        }
                        .buttonStyle(.plain)
                        .help("删除此控制点")
                        .accessibilityLabel("删除控制点")
                    } else {
                        Spacer()
                            .frame(width: 12)
                    }
                }
            }
        }
    }

    private func updateNumericPoint(at index: Int, tempC: Double, rpm: Int, minHW: Int, maxHW: Int) {
        var pts = draftCurve.effectivePoints(hardwareMinRPM: minHW, hardwareMaxRPM: maxHW)
        guard pts.indices.contains(index) else { return }
        let minAllowedT = index > 0 ? (pts[index - 1].tempC + 2.0) : 20.0
        let maxAllowedT = index < (pts.count - 1) ? (pts[index + 1].tempC - 2.0) : 100.0
        pts[index].tempC = min(max(tempC, minAllowedT), max(minAllowedT, maxAllowedT))
        pts[index].rpm = min(max(rpm, minHW), maxHW)
        draftCurve.customPoints = pts
        if let first = pts.first, let last = pts.last {
            draftCurve.startTempC = first.tempC
            draftCurve.maxTempC = max(first.tempC + 5.0, last.tempC)
            draftCurve.minRPM = first.rpm
            draftCurve.maxRPM = max(first.rpm, last.rpm)
        }
        commitCurveDraft()
    }

    private func deleteCurvePoint(at index: Int, minHW: Int, maxHW: Int) {
        var pts = draftCurve.effectivePoints(hardwareMinRPM: minHW, hardwareMaxRPM: maxHW)
        guard pts.count > 2, index > 0, index < pts.count - 1 else { return }
        pts.remove(at: index)
        draftCurve.customPoints = pts
        commitCurveDraft()
    }

    private func removeMiddleCurvePoint(minHW: Int, maxHW: Int) {
        var pts = draftCurve.effectivePoints(hardwareMinRPM: minHW, hardwareMaxRPM: maxHW)
        guard pts.count > 2 else { return }
        pts.remove(at: pts.count / 2)
        draftCurve.customPoints = pts
        commitCurveDraft()
    }

    private func applyCurveTemplate(_ template: FanCurveConfig, suggestedSlotName: String? = nil) {
        var adjusted = template
        let minHW = activeFanMinRPM
        let maxHW = max(minHW + 400, activeFanMaxRPM)
        adjusted.minRPM = min(max(template.minRPM, minHW), maxHW)
        adjusted.maxRPM = min(max(template.maxRPM, adjusted.minRPM), maxHW)
        if !adjusted.customPoints.isEmpty {
            adjusted.customPoints = adjusted.customPoints.map { pt in
                FanCurvePoint(id: pt.id, tempC: pt.tempC, rpm: min(max(pt.rpm, minHW), maxHW))
            }
        }
        draftCurve = adjusted
        commitCurveDraft()
        // Keep built-in slot names aligned with the chosen template so e.g. "外置盘联动" never silently holds "性能散热".
        if let suggested = suggestedSlotName,
           let idx = module.activeCurvePresetSlotIndex {
            let builtInNames: Set<String> = ["日常省心", "智能静音", "均衡散热", "性能散热", "外置盘联动", "iFanControl"]
            if module.curvePresetSlots.indices.contains(idx),
               builtInNames.contains(module.curvePresetSlots[idx].name) {
                module.renameCurvePresetSlot(idx, name: suggested)
            }
        }
    }

    private func addIntermediateCurvePoint(minHW: Int, maxHW: Int) {
        var pts = draftCurve.effectivePoints(hardwareMinRPM: minHW, hardwareMaxRPM: maxHW)
        guard pts.count < 7 else { return }
        if pts.count < 2 {
            pts = [
                FanCurvePoint(tempC: draftCurve.startTempC, rpm: draftCurve.minRPM),
                FanCurvePoint(tempC: draftCurve.maxTempC, rpm: draftCurve.maxRPM)
            ]
        }

        var widestIndex = 0
        var widestSpan = -1.0
        for i in 0..<(pts.count - 1) {
            let span = pts[i + 1].tempC - pts[i].tempC
            if span > widestSpan {
                widestSpan = span
                widestIndex = i
            }
        }
        guard widestSpan >= 4.0 else { return }
        let p0 = pts[widestIndex]
        let p1 = pts[widestIndex + 1]
        let midTemp = ((p0.tempC + p1.tempC) / 2.0).rounded()
        let midSampled = draftCurve.sampleCurveRPM(temperatureC: midTemp, hardwareMinRPM: minHW, hardwareMaxRPM: maxHW)
        let midRPM = Int(((midSampled / 50.0).rounded()) * 50.0)
        pts.insert(FanCurvePoint(tempC: midTemp, rpm: midRPM), at: widestIndex + 1)
        draftCurve.customPoints = pts.sorted { $0.tempC < $1.tempC }
        commitCurveDraft()
    }

    private func updateStartTempPreservingCustomPoints(_ newStart: Double) {
        draftCurve.startTempC = newStart
        if draftCurve.maxTempC < newStart + 5 {
            draftCurve.maxTempC = min(105, newStart + 5)
        }
        if draftCurve.customPoints.count >= 2 {
            var sorted = draftCurve.customPoints.sorted { $0.tempC < $1.tempC }
            let upperLimit = sorted[1].tempC - 2.0
            sorted[0].tempC = min(newStart, upperLimit)
            draftCurve.startTempC = sorted[0].tempC
            draftCurve.customPoints = sorted
        }
        commitCurveDraft()
    }

    private func updateMaxTempPreservingCustomPoints(_ newMax: Double) {
        let clamped = max(newMax, draftCurve.startTempC + 5)
        draftCurve.maxTempC = clamped
        if draftCurve.customPoints.count >= 2 {
            var sorted = draftCurve.customPoints.sorted { $0.tempC < $1.tempC }
            let lastIdx = sorted.count - 1
            let lowerLimit = sorted[lastIdx - 1].tempC + 2.0
            sorted[lastIdx].tempC = max(clamped, lowerLimit)
            draftCurve.maxTempC = sorted[lastIdx].tempC
            draftCurve.customPoints = sorted
        }
        commitCurveDraft()
    }

    private func updateMinRPMPreservingCustomPoints(_ newMin: Int) {
        draftCurve.minRPM = newMin
        if draftCurve.maxRPM < newMin {
            draftCurve.maxRPM = newMin
        }
        if draftCurve.customPoints.count >= 2 {
            var sorted = draftCurve.customPoints.sorted { $0.tempC < $1.tempC }
            sorted[0].rpm = newMin
            draftCurve.customPoints = sorted
        }
        commitCurveDraft()
    }

    private func updateMaxRPMPreservingCustomPoints(_ newMax: Int) {
        let clamped = max(newMax, draftCurve.minRPM)
        draftCurve.maxRPM = clamped
        if draftCurve.customPoints.count >= 2 {
            var sorted = draftCurve.customPoints.sorted { $0.tempC < $1.tempC }
            sorted[sorted.count - 1].rpm = clamped
            draftCurve.customPoints = sorted
        }
        commitCurveDraft()
    }

    private func curveTempStepper(title: String, value: Binding<Int>, range: ClosedRange<Int>) -> some View {
        HStack {
            Text(title)
                .font(KKFont.metaMedium)
                .foregroundStyle(KKTheme.textSecondary)
            Spacer()
            Text(verbatim: "\(value.wrappedValue) °C")
                .font(KKFont.bodyMediumNumeric)
                .frame(width: 48, alignment: .trailing)
            Stepper("", value: value, in: range, step: 1)
                .labelsHidden()
                .controlSize(.small)
        }
    }

    private func curveRPMStepper(title: String, value: Binding<Int>, range: ClosedRange<Int>) -> some View {
        HStack {
            Text(title)
                .font(KKFont.metaMedium)
                .foregroundStyle(KKTheme.textSecondary)
            Spacer()
            Text(verbatim: "\(value.wrappedValue) RPM")
                .font(KKFont.metaMediumNumeric)
                .frame(width: 72, alignment: .trailing)
            Stepper("", value: value, in: range, step: 100)
                .labelsHidden()
                .controlSize(.small)
        }
    }

    private func commitCurveDraft() {
        module.updateCurveConfig(draftCurve, for: selectedFanIndex)
    }

    // MARK: - 4. High-Temperature Safety Guard Card

    private var safetyGuardCard: some View {
        KKCard {
            HStack(spacing: KKSpace.md) {
                HStack(spacing: KKSpace.xs) {
                    Text("高温安全保护")
                        .font(KKFont.section)
                        .foregroundStyle(KKTheme.textPrimary)
                    if module.safetyOverrideActive {
                        KKStateBadge("满速接管中", tone: .danger, showDot: true)
                    } else if module.safetyGuardEnabled {
                        KKStateBadge("≥ \(String(Int(module.safetyTempC.rounded()))) °C 触发", tone: .success, showDot: true)
                            .monospacedDigit()
                    }
                }

                Spacer()

                HStack(spacing: KKSpace.sm) {
                    Text(verbatim: "\(Int(module.safetyTempC.rounded())) °C")
                        .font(KKFont.bodyMediumNumeric)
                        .foregroundStyle(module.safetyGuardEnabled ? KKTheme.textPrimary : KKTheme.textTertiary)
                        .frame(width: 46, alignment: .trailing)

                    Stepper(
                        "",
                        value: Binding(
                            get: { Int(module.safetyTempC.rounded()) },
                            set: { module.safetyTempC = Double($0) }
                        ),
                        in: 85...100,
                        step: 1
                    )
                    .labelsHidden()
                    .controlSize(.small)
                    .disabled(!module.safetyGuardEnabled)

                    Toggle("", isOn: $module.safetyGuardEnabled)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                }
            }
        }
    }

    // MARK: - 5. Scheduled Time-Window Fan Speed Control

    private var fanScheduleCard: some View {
        KKCard {
            VStack(alignment: .leading, spacing: KKSpace.md) {
                KKSectionHeader("定时调速规则") {
                    HStack(spacing: KKSpace.sm) {
                        if module.scheduleEnabled {
                            if let activeID = module.activeScheduleRuleID,
                               let rule = module.scheduleRules.first(where: { $0.id == activeID }) {
                                KKStateBadge("生效中 · \(rule.name)", tone: .accent, showDot: true)
                            } else {
                                KKStateBadge("非定时段 · \(displayModeLabel(module.scheduleFallbackMode))", tone: .success, showDot: true)
                            }
                        }

                        Toggle("", isOn: $module.scheduleEnabled)
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .controlSize(.small)
                    }
                }

                // Unattended root privilege row
                HStack(spacing: KKSpace.md) {
                    HStack(spacing: KKSpace.xs) {
                        Text("后台免密授权")
                            .font(KKFont.bodyMedium)
                        KKStateBadge(
                            module.unattendedControlReady ? "已就绪" : "未开启",
                            tone: module.unattendedControlReady ? .success : .warning,
                            showDot: true
                        )
                    }

                    Spacer()

                    if module.sudoersFileInstalled {
                        Button("撤销授权") {
                            module.uninstallUnattendedFanControl()
                        }
                        .buttonStyle(KKSecondaryButtonStyle())
                    } else if !module.unattendedControlReady {
                        Button("开启免密授权") {
                            module.installUnattendedFanControl()
                        }
                        .buttonStyle(KKPrimaryButtonStyle())
                    }
                }

                KKHairlineDivider()

                // Schedule rules list
                if module.scheduleRules.isEmpty {
                    KKEmptyState(
                        icon: "clock",
                        title: "尚未配置定时调速规则",
                        detail: "在设定时段内自动切换风扇模式，其余时段恢复默认模式。",
                        actionTitle: "新建规则"
                    ) {
                        editingRule = nil
                        showingRuleEditor = true
                    }
                } else {
                    VStack(spacing: 0) {
                        ForEach(Array(module.scheduleRules.enumerated()), id: \.element.id) { idx, rule in
                            HStack(spacing: KKSpace.md) {
                                Toggle(
                                    "",
                                    isOn: Binding(
                                        get: { rule.enabled },
                                        set: { _ in module.toggleScheduleRule(id: rule.id) }
                                    )
                                )
                                .labelsHidden()
                                .toggleStyle(.checkbox)

                                VStack(alignment: .leading, spacing: 2) {
                                    HStack(spacing: KKSpace.xs) {
                                        Text(rule.name)
                                            .font(KKFont.bodyMedium)
                                            .foregroundStyle(KKTheme.textPrimary)
                                        if module.activeScheduleRuleID == rule.id && module.scheduleEnabled {
                                            KKStateBadge("当前命中", tone: .accent)
                                        }
                                    }
                                    Text(rule.timeRangeString)
                                        .font(KKFont.metaNumeric)
                                        .foregroundStyle(KKTheme.textSecondary)
                                }

                                Spacer()

                                Text(rule.modeDisplaySummary)
                                    .font(KKFont.bodyNumeric)
                                    .foregroundStyle(KKTheme.textPrimary)

                                Button {
                                    editingRule = rule
                                    showingRuleEditor = true
                                } label: {
                                    Image(systemName: "pencil")
                                        .frame(width: 24, height: 24)
                                }
                                .buttonStyle(.plain)
                                .foregroundStyle(KKTheme.textSecondary)
                                .help("编辑规则")
                                .accessibilityLabel("编辑规则")

                                Button {
                                    deletingRule = rule
                                } label: {
                                    Image(systemName: "trash")
                                        .frame(width: 24, height: 24)
                                }
                                .buttonStyle(.plain)
                                .foregroundStyle(KKTheme.textSecondary)
                                .help("删除规则")
                                .accessibilityLabel("删除规则")
                            }
                            .padding(.vertical, 7)

                            if idx < module.scheduleRules.count - 1 {
                                KKHairlineDivider()
                            }
                        }
                    }

                    HStack(spacing: KKSpace.md) {
                        Text("非定时段恢复")
                            .font(KKFont.meta)
                            .foregroundStyle(KKTheme.textSecondary)
                        KKSegmentedControl(
                            items: ScheduleFallbackOption.allCases,
                            selection: ScheduleFallbackOption.from(module.scheduleFallbackMode),
                            onSelect: { module.scheduleFallbackMode = $0.mode },
                            title: { $0.rawValue }
                        )

                        Spacer()

                        Button("添加规则") {
                            editingRule = nil
                            showingRuleEditor = true
                        }
                        .buttonStyle(KKSecondaryButtonStyle())
                    }
                }
            }
        }
    }

    // MARK: - 6. External Drive SMART Temperatures

    private var externalDrivesCard: some View {
        KKCard {
            VStack(alignment: .leading, spacing: KKSpace.md) {
                KKSectionHeader("外置硬盘温度") {
                    Button("刷新") {
                        module.refreshExternalDrives()
                    }
                    .buttonStyle(KKSecondaryButtonStyle())
                }

                if module.externalDrives.isEmpty {
                    KKEmptyState(
                        icon: "externaldrive",
                        title: "未检测到外置硬盘"
                    )
                } else {
                    VStack(spacing: 0) {
                        ForEach(Array(module.externalDrives.enumerated()), id: \.element.id) { idx, drive in
                            HStack(spacing: KKSpace.md) {
                                VStack(alignment: .leading, spacing: 3) {
                                    HStack(spacing: KKSpace.xs) {
                                        Text(drive.displayName)
                                            .font(KKFont.bodyMedium)
                                            .foregroundStyle(KKTheme.textPrimary)
                                        if !drive.busType.isEmpty {
                                            KKStateBadge(drive.busType, tone: .neutral)
                                        }
                                        if let source = drive.smartSource, !source.isEmpty {
                                            KKStateBadge(source, tone: .success)
                                        }
                                    }

                                    HStack(spacing: KKSpace.xs) {
                                        Text("/dev/\(drive.bsdName)")
                                            .font(KKFont.monoMeta)
                                            .foregroundStyle(KKTheme.textTertiary)
                                        if let spare = drive.availableSparePct {
                                            Text(verbatim: "· 备用块 \(spare)%")
                                                .font(KKFont.metaNumeric)
                                                .foregroundStyle(KKTheme.textSecondary)
                                        }
                                        if let used = drive.percentageUsed {
                                            Text(verbatim: "· 损耗 \(used)%")
                                                .font(KKFont.metaNumeric)
                                                .foregroundStyle(KKTheme.textSecondary)
                                        }
                                        if let note = drive.statusNote, !note.isEmpty {
                                            Text("· \(note)")
                                                .font(KKFont.meta)
                                                .foregroundStyle(KKTheme.textSecondary)
                                        }
                                    }
                                }

                                Spacer()

                                if let temp = drive.temperatureC {
                                    Text(KKFormat.temperaturePrecise(temp))
                                        .font(KKFont.sectionNumeric)
                                        .foregroundStyle(tempColor(temp, warnAt: 55, dangerAt: 68))
                                } else {
                                    Text("不可读")
                                        .font(KKFont.meta)
                                        .foregroundStyle(KKTheme.textTertiary)
                                }
                            }
                            .padding(.vertical, 8)

                            if idx < module.externalDrives.count - 1 {
                                KKHairlineDivider()
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: - 7. Live Sparkline Trend & Grouped Hardware Sensors

    private var sensorsAndTrendCard: some View {
        let filteredSensors: [ThermalSensorReading] = {
            if let group = selectedSensorGroup {
                return module.sensors.filter { $0.group == group }
            }
            return module.sensors
        }()
        let sensorPairs: [(ThermalSensorReading, ThermalSensorReading?)] = stride(from: 0, to: filteredSensors.count, by: 2).map { idx in
            let right = (idx + 1 < filteredSensors.count) ? filteredSensors[idx + 1] : nil
            return (filteredSensors[idx], right)
        }

        return KKCard {
            VStack(alignment: .leading, spacing: KKSpace.md) {
                KKSectionHeader("温度趋势与传感器") {
                    HStack(spacing: KKSpace.sm) {
                        Text(verbatim: "\(module.sensors.count) 个传感器")
                            .font(KKFont.metaNumeric)
                            .foregroundStyle(KKTheme.textSecondary)
                        Button(showAllSensors ? "收起列表" : "查看全部") {
                            showAllSensors.toggle()
                        }
                        .buttonStyle(KKSecondaryButtonStyle())
                    }
                }

                // Mini live trend sparkline (plots Smoothed Control Temp alongside Raw CPU / GPU / ExtDrive)
                ThermalSparklineView(samples: module.historySamples)
                    .frame(height: 62)

                if showAllSensors {
                    KKHairlineDivider()

                    // Group filter chips
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: KKSpace.xs) {
                            sensorGroupChip(title: "全部 (\(module.sensors.count))", group: nil)
                            ForEach(module.groupedSensors, id: \.group) { entry in
                                sensorGroupChip(
                                    title: "\(entry.group.displayName) (\(entry.sensors.count))",
                                    group: entry.group
                                )
                            }
                        }
                    }

                    if filteredSensors.isEmpty {
                        Text("当前分类暂无传感器读数")
                            .font(KKFont.meta)
                            .foregroundStyle(KKTheme.textSecondary)
                    } else {
                        VStack(spacing: 0) {
                            ForEach(Array(sensorPairs.enumerated()), id: \.offset) { rowIdx, pair in
                                HStack(spacing: KKSpace.lg) {
                                    sensorRowCell(pair.0)
                                    if let second = pair.1 {
                                        sensorRowCell(second)
                                    } else {
                                        Color.clear
                                            .frame(maxWidth: .infinity)
                                    }
                                }
                                .padding(.vertical, 6)

                                if rowIdx < sensorPairs.count - 1 {
                                    KKHairlineDivider()
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private func sensorRowCell(_ sensor: ThermalSensorReading) -> some View {
        HStack(spacing: KKSpace.xs) {
            Text(sensor.label)
                .font(KKFont.meta)
                .foregroundStyle(KKTheme.textPrimary)
                .lineLimit(1)
            Text(sensor.key)
                .font(KKFont.monoMeta)
                .foregroundStyle(KKTheme.textTertiary)
                .lineLimit(1)
            Spacer(minLength: 4)
            Text(KKFormat.temperaturePrecise(sensor.temperatureC))
                .font(KKFont.metaMediumNumeric)
                .foregroundStyle(tempColor(sensor.temperatureC))
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func sensorGroupChip(title: String, group: ThermalSensorGroup?) -> some View {
        let isSelected = selectedSensorGroup == group
        return Button {
            selectedSensorGroup = group
        } label: {
            Text(title)
                .font(KKFont.metaMediumNumeric)
                .lineLimit(1)
        }
        .buttonStyle(KKGlassCapsuleButtonStyle(isSelected: isSelected, horizontalPadding: 10, verticalPadding: 4))
    }

    // MARK: - State Sync Helpers

    private func syncStateFromModule() {
        if let idx = selectedFanIndex {
            draftCurve = module.fanCurveConfigs[idx] ?? module.curveConfig
        } else {
            draftCurve = module.curveConfig
        }
        syncControlTabFromModule()
        syncCustomRPMFromFan()
    }

    private func syncControlTabFromModule() {
        switch module.activeMode {
        case .smartSilent:
            selectedControlTab = .smart
        case .auto:
            selectedControlTab = .auto
        case .sensorCurve:
            selectedControlTab = .curve
        case .constant:
            if [.quiet, .balanced, .cool, .max].contains(module.activePreset) {
                selectedControlTab = .preset
            } else {
                selectedControlTab = .constant
            }
        case .scheduled:
            selectedControlTab = .smart
        }
    }

    private func syncCustomRPMFromFan() {
        let targetFan = selectedFanIndex.flatMap { idx in module.fans.first(where: { $0.index == idx }) } ?? module.fans.first
        if let fan = targetFan {
            let target = fan.targetRPM > 0 ? fan.targetRPM : fan.actualRPM
            let clamped = min(max(target, fan.minRPM), max(fan.minRPM, fan.maxRPM))
            customRPM = Double(clamped)
        }
    }
}

// MARK: - Interactive SwiftUI Canvas Curve Editor (5-Point PCHIP / Linear + Live Tooltip + Dual Temp Markers)

private struct FanCurveChartView: View {
    @Binding var config: FanCurveConfig
    let hardwareMinRPM: Int
    let hardwareMaxRPM: Int
    let rawTempC: Double?
    let smoothedTempC: Double?
    let currentTargetRPM: Int?
    let safetyTempC: Double?
    let onCommit: () -> Void

    @State private var draggingIndex: Int?
    @State private var hoveredIndex: Int?

    private let minTempAxis: Double = 20
    private let maxTempAxis: Double = 102
    private let insetLeft: CGFloat = 44
    private let insetRight: CGFloat = 14
    private let insetTop: CGFloat = 14
    private let insetBottom: CGFloat = 22

    var body: some View {
        let points = config.effectivePoints(hardwareMinRPM: hardwareMinRPM, hardwareMaxRPM: hardwareMaxRPM)
        let rpmLow = Double(max(0, hardwareMinRPM))
        let rpmHigh = Double(max(hardwareMinRPM + 400, hardwareMaxRPM))
        let floorMin = max(hardwareMinRPM, config.safetyFloorRPM ?? hardwareMinRPM)

        GeometryReader { geo in
            let size = geo.size
            let plotRect = CGRect(
                x: insetLeft,
                y: insetTop,
                width: max(40, size.width - insetLeft - insetRight),
                height: max(40, size.height - insetTop - insetBottom)
            )

            Canvas { context, _ in
                func xForTemp(_ temp: Double) -> CGFloat {
                    let norm = min(max((temp - minTempAxis) / (maxTempAxis - minTempAxis), 0), 1)
                    return plotRect.minX + CGFloat(norm) * plotRect.width
                }

                func yForRPM(_ rpm: Double) -> CGFloat {
                    let norm = min(max((rpm - rpmLow) / max(1, rpmHigh - rpmLow), 0), 1)
                    return plotRect.maxY - CGFloat(norm) * plotRect.height
                }

                // Plot background
                let bgPath = Path(roundedRect: plotRect, cornerSize: CGSize(width: 10, height: 10), style: .continuous)
                context.fill(bgPath, with: .color(KKTheme.elevatedBackground))
                context.stroke(bgPath, with: .color(KKTheme.hairlineSeparator), lineWidth: 1)

                // Horizontal gridlines (RPM — verbatim string so NEVER 4,900 with commas!)
                for step in 0...4 {
                    let frac = Double(step) / 4.0
                    let rpmVal = rpmLow + (rpmHigh - rpmLow) * frac
                    let y = yForRPM(rpmVal)
                    var line = Path()
                    line.move(to: CGPoint(x: plotRect.minX, y: y))
                    line.addLine(to: CGPoint(x: plotRect.maxX, y: y))
                    context.stroke(line, with: .color(KKTheme.border.opacity(0.32)), lineWidth: 0.75)

                    let roundedRPM = Int((rpmVal / 50.0).rounded() * 50)
                    let label = Text(verbatim: "\(roundedRPM)")
                        .font(.system(size: 10, weight: .regular).monospacedDigit())
                        .foregroundColor(KKTheme.textTertiary)
                    context.draw(label, at: CGPoint(x: insetLeft - 6, y: y), anchor: .trailing)
                }

                // Vertical gridlines (Temp)
                for tempTick in [20.0, 40.0, 60.0, 80.0, 100.0] {
                    let x = xForTemp(tempTick)
                    var line = Path()
                    line.move(to: CGPoint(x: x, y: plotRect.minY))
                    line.addLine(to: CGPoint(x: x, y: plotRect.maxY))
                    context.stroke(line, with: .color(KKTheme.border.opacity(0.32)), lineWidth: 0.75)

                    let label = Text(verbatim: "\(Int(tempTick))°")
                        .font(.system(size: 10, weight: .regular).monospacedDigit())
                        .foregroundColor(KKTheme.textTertiary)
                    context.draw(label, at: CGPoint(x: x, y: plotRect.maxY + 11), anchor: .center)
                }

                // Optional safety floor horizontal dashed line
                if let floor = config.safetyFloorRPM, Double(floor) > rpmLow {
                    let fy = yForRPM(Double(floor))
                    var floorLine = Path()
                    floorLine.move(to: CGPoint(x: plotRect.minX, y: fy))
                    floorLine.addLine(to: CGPoint(x: plotRect.maxX, y: fy))
                    context.stroke(
                        floorLine,
                        with: .color(KKTheme.statusWarning.opacity(0.55)),
                        style: StrokeStyle(lineWidth: 1, dash: [4, 3])
                    )
                }

                // High-temp safety vertical marker
                if let safetyT = safetyTempC, safetyT >= minTempAxis, safetyT <= maxTempAxis {
                    let sx = xForTemp(safetyT)
                    var safetyLine = Path()
                    safetyLine.move(to: CGPoint(x: sx, y: plotRect.minY))
                    safetyLine.addLine(to: CGPoint(x: sx, y: plotRect.maxY))
                    context.stroke(
                        safetyLine,
                        with: .color(KKTheme.statusDanger.opacity(0.50)),
                        style: StrokeStyle(lineWidth: 1, dash: [3, 3])
                    )
                }

                // Exact mathematical curve path (samples `sampleCurveRPM` so Smooth PCHIP & Linear BOTH match 100%!)
                if let first = points.first, let last = points.last {
                    var curvePath = Path()
                    let sampleCount = 84
                    for sIdx in 0...sampleCount {
                        let frac = Double(sIdx) / Double(sampleCount)
                        let t = minTempAxis + frac * (maxTempAxis - minTempAxis)
                        let rpm = config.sampleCurveRPM(
                            temperatureC: t,
                            hardwareMinRPM: hardwareMinRPM,
                            hardwareMaxRPM: hardwareMaxRPM
                        )
                        let pt = CGPoint(x: xForTemp(t), y: yForRPM(rpm))
                        if sIdx == 0 {
                            curvePath.move(to: pt)
                        } else {
                            curvePath.addLine(to: pt)
                        }
                    }
                    _ = first
                    _ = last

                    var fillPath = curvePath
                    fillPath.addLine(to: CGPoint(x: plotRect.maxX, y: plotRect.maxY))
                    fillPath.addLine(to: CGPoint(x: plotRect.minX, y: plotRect.maxY))
                    fillPath.closeSubpath()

                    context.fill(fillPath, with: .color(KKTheme.accent.opacity(0.10)))
                    context.stroke(
                        curvePath,
                        with: .color(KKTheme.accent),
                        style: StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round)
                    )
                }

                // Raw temperature transient spike marker (subtle dashed vertical line when raw != smoothed)
                if let rawT = rawTempC, let smoothT = smoothedTempC, abs(rawT - smoothT) >= 1.2 {
                    let rx = xForTemp(rawT)
                    var rawLine = Path()
                    rawLine.move(to: CGPoint(x: rx, y: plotRect.minY + 2))
                    rawLine.addLine(to: CGPoint(x: rx, y: plotRect.maxY))
                    context.stroke(
                        rawLine,
                        with: .color(KKTheme.statusWarning.opacity(0.55)),
                        style: StrokeStyle(lineWidth: 1, dash: [2, 3])
                    )
                    let rawBadge = Text(verbatim: "实时 \(Int(rawT.rounded()))°")
                        .font(.system(size: 9.5, weight: .medium).monospacedDigit())
                        .foregroundColor(KKTheme.statusWarning)
                    let clampedLabelX = min(max(rx, plotRect.minX + 26), plotRect.maxX - 26)
                    context.draw(rawBadge, at: CGPoint(x: clampedLabelX, y: plotRect.minY + 8), anchor: .center)
                }

                // Smoothed operating point crosshair & glowing dot
                if let curT = smoothedTempC, let curRPM = currentTargetRPM {
                    let cx = xForTemp(curT)
                    let cy = yForRPM(Double(curRPM))

                    var guide = Path()
                    guide.move(to: CGPoint(x: cx, y: plotRect.maxY))
                    guide.addLine(to: CGPoint(x: cx, y: cy))
                    guide.addLine(to: CGPoint(x: plotRect.minX, y: cy))
                    context.stroke(
                        guide,
                        with: .color(KKTheme.accent.opacity(0.45)),
                        style: StrokeStyle(lineWidth: 1, dash: [3, 2])
                    )

                    let halo = CGRect(x: cx - 7.5, y: cy - 7.5, width: 15, height: 15)
                    context.fill(Path(ellipseIn: halo), with: .color(KKTheme.accent.opacity(0.22)))
                    let dot = CGRect(x: cx - 4, y: cy - 4, width: 8, height: 8)
                    context.fill(Path(ellipseIn: dot), with: .color(KKTheme.accent))
                }

                // Interactive Control Point Handles
                let focusedIdx = draggingIndex ?? hoveredIndex
                for (idx, pt) in points.enumerated() {
                    let isDragging = (draggingIndex == idx)
                    let isHovered = (hoveredIndex == idx)
                    let radius: CGFloat = isDragging ? 6.5 : (isHovered ? 5.8 : 4.6)
                    let center = CGPoint(x: xForTemp(pt.tempC), y: yForRPM(Double(pt.rpm)))

                    if isDragging || isHovered {
                        let ringRect = CGRect(x: center.x - 10, y: center.y - 10, width: 20, height: 20)
                        context.fill(Path(ellipseIn: ringRect), with: .color(KKTheme.accent.opacity(0.16)))
                    }

                    let dotRect = CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
                    context.fill(
                        Path(ellipseIn: dotRect),
                        with: .color(isDragging ? KKTheme.accent : KKTheme.surfaceBackground)
                    )
                    context.stroke(Path(ellipseIn: dotRect), with: .color(KKTheme.accent), lineWidth: 2)
                }

                // Live Floating Pill Tooltip (`64 °C → 1100 RPM · 3%`) while dragging or hovering a point
                if let activeIdx = focusedIdx, points.indices.contains(activeIdx) {
                    let pt = points[activeIdx]
                    let span = max(1.0, rpmHigh - rpmLow)
                    let pct = Int(min(max(((Double(pt.rpm) - rpmLow) / span) * 100.0, 0), 100).rounded())
                    let tipString = "\(Int(pt.tempC.rounded())) °C → \(pt.rpm) RPM (\(pct)%)"

                    let center = CGPoint(x: xForTemp(pt.tempC), y: yForRPM(Double(pt.rpm)))
                    let pillW: CGFloat = 146
                    let pillH: CGFloat = 22
                    let preferAbove = (center.y - pillH - 10) >= plotRect.minY + 2
                    let pillY = preferAbove ? (center.y - pillH - 9) : min(plotRect.maxY - pillH - 2, center.y + 9)
                    let pillX = min(max(center.x - pillW / 2, plotRect.minX + 4), plotRect.maxX - pillW - 4)
                    let pillRect = CGRect(x: pillX, y: pillY, width: pillW, height: pillH)

                    let pillPath = Path(roundedRect: pillRect, cornerSize: CGSize(width: pillH / 2, height: pillH / 2), style: .continuous)
                    context.fill(pillPath, with: .color(KKTheme.surfaceBackground.opacity(0.96)))
                    context.stroke(pillPath, with: .color(KKTheme.accent.opacity(0.65)), lineWidth: 1)

                    let tipText = Text(verbatim: tipString)
                        .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                        .foregroundColor(KKTheme.textPrimary)
                    context.draw(tipText, at: CGPoint(x: pillRect.midX, y: pillRect.midY), anchor: .center)
                }
            }
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                switch phase {
                case .active(let loc):
                    if draggingIndex == nil {
                        hoveredIndex = nearestPointIndex(
                            to: loc,
                            points: points,
                            plotRect: plotRect,
                            rpmLow: rpmLow,
                            rpmHigh: rpmHigh,
                            maxDistance: 18
                        )
                    }
                case .ended:
                    hoveredIndex = nil
                }
            }
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { drag in
                        handleDragChanged(
                            drag: drag,
                            plotRect: plotRect,
                            rpmLow: rpmLow,
                            rpmHigh: rpmHigh,
                            floorMin: floorMin
                        )
                    }
                    .onEnded { _ in
                        if draggingIndex != nil {
                            draggingIndex = nil
                            onCommit()
                        }
                    }
            )
            .help("拖拽圆点可无级调整温度–转速节点，松手后自动保存并平滑生效")
        }
    }

    private func nearestPointIndex(
        to location: CGPoint,
        points: [FanCurvePoint],
        plotRect: CGRect,
        rpmLow: Double,
        rpmHigh: Double,
        maxDistance: CGFloat
    ) -> Int? {
        var nearestIdx: Int?
        var bestDist = CGFloat.greatestFiniteMagnitude
        for (idx, pt) in points.enumerated() {
            let normX = min(max((pt.tempC - minTempAxis) / (maxTempAxis - minTempAxis), 0), 1)
            let normY = min(max((Double(pt.rpm) - rpmLow) / max(1, rpmHigh - rpmLow), 0), 1)
            let loc = CGPoint(
                x: plotRect.minX + CGFloat(normX) * plotRect.width,
                y: plotRect.maxY - CGFloat(normY) * plotRect.height
            )
            let dist = hypot(loc.x - location.x, loc.y - location.y)
            if dist < bestDist && dist <= maxDistance {
                bestDist = dist
                nearestIdx = idx
            }
        }
        return nearestIdx
    }

    private func handleDragChanged(
        drag: DragGesture.Value,
        plotRect: CGRect,
        rpmLow: Double,
        rpmHigh: Double,
        floorMin: Int
    ) {
        var pts = config.effectivePoints(hardwareMinRPM: hardwareMinRPM, hardwareMaxRPM: hardwareMaxRPM)
        guard !pts.isEmpty else { return }

        if draggingIndex == nil {
            guard let found = nearestPointIndex(
                to: drag.startLocation,
                points: pts,
                plotRect: plotRect,
                rpmLow: rpmLow,
                rpmHigh: rpmHigh,
                maxDistance: 24
            ) else { return }
            draggingIndex = found
            hoveredIndex = found
        }

        guard let activeIdx = draggingIndex, pts.indices.contains(activeIdx) else { return }

        let normX = Double(min(max((drag.location.x - plotRect.minX) / max(1, plotRect.width), 0), 1))
        let normY = Double(min(max((plotRect.maxY - drag.location.y) / max(1, plotRect.height), 0), 1))

        let rawTemp = (minTempAxis + normX * (maxTempAxis - minTempAxis)).rounded()
        let rawRPM = Int((((rpmLow + normY * (rpmHigh - rpmLow)) / 50.0).rounded()) * 50.0)

        let minAllowedTemp = activeIdx > 0 ? (pts[activeIdx - 1].tempC + 2.0) : 20.0
        let maxAllowedTemp = activeIdx < (pts.count - 1) ? (pts[activeIdx + 1].tempC - 2.0) : 100.0
        let clampedTemp = min(max(rawTemp, minAllowedTemp), max(minAllowedTemp, maxAllowedTemp))
        let clampedRPM = min(max(rawRPM, floorMin), Int(rpmHigh))

        pts[activeIdx].tempC = clampedTemp
        pts[activeIdx].rpm = clampedRPM

        if config.customPoints.count >= 2 || pts.count > 2 {
            config.customPoints = pts
        }
        if let first = pts.first, let last = pts.last {
            config.startTempC = first.tempC
            config.maxTempC = max(first.tempC + 5.0, last.tempC)
            config.minRPM = first.rpm
            config.maxRPM = max(first.rpm, last.rpm)
        }
    }
}

// MARK: - Mini Live Temperature Trend Sparkline (Raw CPU vs Smoothed Control Temp)

private struct ThermalSparklineView: View {
    let samples: [ThermalHistorySample]

    var body: some View {
        HStack(spacing: KKSpace.md) {
            Canvas { context, size in
                let rect = CGRect(origin: .zero, size: size)
                let bgPath = Path(roundedRect: rect, cornerSize: CGSize(width: 10, height: 10), style: .continuous)
                context.fill(bgPath, with: .color(KKTheme.elevatedBackground))
                context.stroke(bgPath, with: .color(KKTheme.hairlineSeparator), lineWidth: 1)

                guard samples.count >= 2 else {
                    let msg = Text("采集实时趋势样本中…")
                        .font(.system(size: 11))
                        .foregroundColor(KKTheme.textTertiary)
                    context.draw(msg, at: CGPoint(x: size.width / 2, y: size.height / 2), anchor: .center)
                    return
                }

                let allTemps = samples.flatMap { [$0.cpuAvg, $0.smoothedControlTemp, $0.gpuTemp, $0.extDriveTemp].compactMap { $0 } }
                let minT = max(20, (allTemps.min() ?? 35) - 6)
                let maxT = min(105, max(minT + 15, (allTemps.max() ?? 75) + 6))

                func drawSeries(
                    _ extractor: (ThermalHistorySample) -> Double?,
                    color: Color,
                    lineWidth: CGFloat,
                    dashed: Bool = false
                ) {
                    var path = Path()
                    var started = false
                    for (idx, sample) in samples.enumerated() {
                        guard let val = extractor(sample) else { continue }
                        let x = 8 + (size.width - 16) * CGFloat(idx) / CGFloat(max(1, samples.count - 1))
                        let norm = min(max((val - minT) / max(1, maxT - minT), 0), 1)
                        let y = size.height - 8 - (size.height - 16) * CGFloat(norm)
                        if !started {
                            path.move(to: CGPoint(x: x, y: y))
                            started = true
                        } else {
                            path.addLine(to: CGPoint(x: x, y: y))
                        }
                    }
                    if started {
                        let style = dashed
                            ? StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round, dash: [3, 2])
                            : StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round)
                        context.stroke(path, with: .color(color), style: style)
                    }
                }

                drawSeries(\.gpuTemp, color: KKTheme.textSecondary.opacity(0.55), lineWidth: 1.15)
                drawSeries(\.extDriveTemp, color: KKTheme.statusOnline.opacity(0.80), lineWidth: 1.3)
                drawSeries(\.cpuAvg, color: KKTheme.statusWarning.opacity(0.65), lineWidth: 1.2, dashed: true)
                drawSeries(\.smoothedControlTemp, color: KKTheme.accent, lineWidth: 2.0)
            }

            VStack(alignment: .leading, spacing: 3) {
                legendDot("控速温度", color: KKTheme.accent)
                legendDot("CPU 实时", color: KKTheme.statusWarning)
                legendDot("外置盘", color: KKTheme.statusOnline)
                legendDot("GPU", color: KKTheme.textSecondary)
            }
            .frame(width: 68, alignment: .leading)
        }
    }

    private func legendDot(_ title: String, color: Color) -> some View {
        HStack(spacing: 5) {
            Circle()
                .fill(color)
                .frame(width: 6, height: 6)
            Text(title)
                .font(KKFont.meta)
                .foregroundStyle(KKTheme.textSecondary)
                .lineLimit(1)
        }
    }
}

// MARK: - Schedule Rule Editor Sheet (Supports Smart Quiet / Manual / Preset / Curve / Auto)

private struct FanScheduleRuleSheet: View {
    private enum RuleModeOption: String, CaseIterable, Identifiable, Hashable {
        case smart = "smart"
        case manual = "manual"
        case preset = "preset"
        case curve = "curve"
        case auto = "auto"

        var id: String { rawValue }

        var title: String {
            switch self {
            case .smart: return "智能静音"
            case .manual: return "固定转速"
            case .preset: return "预设"
            case .curve: return "曲线"
            case .auto: return "自动"
            }
        }
    }

    private enum RulePresetOption: String, CaseIterable, Identifiable, Hashable {
        case quiet = "静音"
        case balanced = "均衡"
        case cool = "强冷"
        case max = "满速"

        var id: String { rawValue }

        var preset: FanPreset {
            switch self {
            case .quiet: return .quiet
            case .balanced: return .balanced
            case .cool: return .cool
            case .max: return .max
            }
        }

        static func from(_ preset: FanPreset) -> RulePresetOption {
            switch preset {
            case .balanced: return .balanced
            case .cool: return .cool
            case .max: return .max
            default: return .quiet
            }
        }
    }

    @Environment(\.dismiss) private var dismiss

    let existing: FanScheduleRule?
    let minRPM: Int
    let maxRPM: Int
    let defaultCurve: FanCurveConfig
    let onSave: (FanScheduleRule) -> Void

    @State private var name: String = "夜间静音"
    @State private var startHour: Int = 2
    @State private var startMinute: Int = 0
    @State private var endHour: Int = 9
    @State private var endMinute: Int = 0
    @State private var mode: String = "smart"
    @State private var targetRPM: Double = 1400
    @State private var selectedPreset: FanPreset = .quiet
    @State private var curveStartTemp: Int = 55
    @State private var curveMaxTemp: Int = 88

    private var isFullDayWindow: Bool {
        startHour == endHour && startMinute == endMinute
    }

    var body: some View {
        VStack(alignment: .leading, spacing: KKSpace.lg) {
            KKEditorHeading(title: existing == nil ? "添加定时调速规则" : "编辑定时调速规则", symbol: "fan", tint: .orange)

            VStack(alignment: .leading, spacing: KKSpace.md) {
                VStack(alignment: .leading, spacing: KKSpace.xs) {
                    Text("规则名称")
                        .font(KKFont.metaMedium)
                        .foregroundStyle(KKTheme.textSecondary)
                    TextField("例如 夜间静音", text: $name)
                        .textFieldStyle(.roundedBorder)
                        .font(KKFont.body)
                }

                HStack(spacing: KKSpace.lg) {
                    timePicker("开始时间", hour: $startHour, minute: $startMinute)
                    timePicker("结束时间", hour: $endHour, minute: $endMinute)
                }

                if isFullDayWindow {
                    Text("起止时间相同时全天 24 小时生效")
                        .font(KKFont.metaNumeric)
                        .foregroundStyle(KKTheme.accent)
                } else {
                    Text("支持跨午夜时段，如 23:30 – 07:15")
                        .font(KKFont.metaNumeric)
                        .foregroundStyle(KKTheme.textSecondary)
                }

                HStack {
                    Text("目标模式")
                        .font(KKFont.body)
                    Spacer()
                    KKSegmentedControl(
                        items: RuleModeOption.allCases,
                        selection: RuleModeOption(rawValue: mode) ?? .smart,
                        onSelect: { mode = $0.rawValue },
                        title: { $0.title }
                    )
                }

                Group {
                    if mode == "smart" {
                        Text("该时段自动启用智能静音与高温保护")
                            .font(KKFont.meta)
                            .foregroundStyle(KKTheme.textSecondary)
                    } else if mode == "manual" {
                        VStack(alignment: .leading, spacing: KKSpace.xs) {
                            HStack {
                                Text("目标转速")
                                    .font(KKFont.body)
                                Spacer()
                                Text(KKFormat.rpm(Int(targetRPM.rounded())))
                                    .font(KKFont.bodyMediumNumeric)
                            }
                            let low = Double(max(800, minRPM))
                            let high = Double(max(low + 500, Double(maxRPM)))
                            let rpmBinding = Binding<Double>(
                                get: { min(max(targetRPM, low), high) },
                                set: { newVal in
                                    let snapped = (newVal / 100.0).rounded() * 100.0
                                    targetRPM = min(max(snapped, low), high)
                                }
                            )
                            Slider(value: rpmBinding, in: low...high)
                        }
                    } else if mode == "preset" {
                        HStack {
                            Text("预设档位")
                                .font(KKFont.body)
                            Spacer()
                            KKSegmentedControl(
                                items: RulePresetOption.allCases,
                                selection: RulePresetOption.from(selectedPreset),
                                onSelect: { selectedPreset = $0.preset },
                                title: { $0.rawValue }
                            )
                        }
                    } else if mode == "curve" {
                        HStack(spacing: KKSpace.lg) {
                            HStack {
                                Text("起转")
                                    .font(KKFont.metaMedium)
                                    .foregroundStyle(KKTheme.textSecondary)
                                Text(verbatim: "\(curveStartTemp) °C")
                                    .font(KKFont.bodyMediumNumeric)
                                Stepper("", value: $curveStartTemp, in: 25...85, step: 1)
                                    .labelsHidden()
                                    .controlSize(.small)
                            }
                            Spacer()
                            HStack {
                                Text("满速")
                                    .font(KKFont.metaMedium)
                                    .foregroundStyle(KKTheme.textSecondary)
                                Text(verbatim: "\(curveMaxTemp) °C")
                                    .font(KKFont.bodyMediumNumeric)
                                Stepper("", value: $curveMaxTemp, in: 45...100, step: 1)
                                    .labelsHidden()
                                    .controlSize(.small)
                            }
                        }
                    } else {
                        Text("该时段交由 macOS 系统自动调节风扇转速")
                            .font(KKFont.meta)
                            .foregroundStyle(KKTheme.textSecondary)
                    }
                }
                .frame(minHeight: 44, alignment: .leading)
            }

            HStack {
                Spacer()
                Button("取消") { dismiss() }
                    .buttonStyle(KKSecondaryButtonStyle())
                    .keyboardShortcut(.cancelAction)
                Button("保存") {
                    let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
                    let curve: FanCurveConfig? = (mode == "curve")
                        ? FanCurveConfig(
                            sensor: defaultCurve.sensor,
                            customSensorKey: defaultCurve.customSensorKey,
                            startTempC: Double(curveStartTemp),
                            maxTempC: Double(max(curveMaxTemp, curveStartTemp + 5)),
                            minRPM: minRPM,
                            maxRPM: maxRPM,
                            hysteresisC: defaultCurve.hysteresisC,
                            customPoints: existing?.curveConfig?.customPoints ?? [],
                            safetyFloorRPM: existing?.curveConfig?.safetyFloorRPM ?? defaultCurve.safetyFloorRPM,
                            smoothCurve: existing?.curveConfig?.smoothCurve ?? defaultCurve.smoothCurve
                        )
                        : nil

                    let rule = FanScheduleRule(
                        id: existing?.id ?? UUID(),
                        name: cleanName.isEmpty ? "定时规则" : cleanName,
                        enabled: existing?.enabled ?? true,
                        startHour: startHour,
                        startMinute: startMinute,
                        endHour: endHour,
                        endMinute: endMinute,
                        mode: mode,
                        targetRPM: Int(targetRPM),
                        preset: mode == "preset" ? selectedPreset : nil,
                        curveConfig: curve
                    )
                    onSave(rule)
                    dismiss()
                }
                .buttonStyle(KKPrimaryButtonStyle())
            }
        }
        .padding(KKSpace.xl)
        .frame(width: 470)
        .onAppear {
            if let existing {
                name = existing.name
                startHour = min(max(0, existing.startHour), 23)
                startMinute = min(max(0, existing.startMinute), 59)
                endHour = min(max(0, existing.endHour), 23)
                endMinute = min(max(0, existing.endMinute), 59)
                mode = existing.mode
                targetRPM = Double(existing.targetRPM)
                selectedPreset = existing.preset ?? .quiet
                if let cfg = existing.curveConfig {
                    curveStartTemp = Int(cfg.startTempC.rounded())
                    curveMaxTemp = Int(cfg.maxTempC.rounded())
                }
            } else {
                targetRPM = Double(min(max(1400, minRPM), max(minRPM, maxRPM)))
                curveStartTemp = Int(defaultCurve.startTempC.rounded())
                curveMaxTemp = Int(defaultCurve.maxTempC.rounded())
            }
        }
    }

    private func timePicker(_ label: String, hour: Binding<Int>, minute: Binding<Int>) -> some View {
        VStack(alignment: .leading, spacing: KKSpace.xs) {
            Text(label)
                .font(KKFont.metaMedium)
                .foregroundStyle(KKTheme.textSecondary)
            HStack(spacing: KKSpace.xs) {
                Picker("", selection: hour) {
                    ForEach(0..<24, id: \.self) { h in
                        Text(String(format: "%02d", h)).monospacedDigit().tag(h)
                    }
                }
                .labelsHidden()
                .frame(width: 64)

                Text(":")
                    .font(KKFont.bodyNumeric)

                Picker("", selection: minute) {
                    ForEach(0..<60, id: \.self) { m in
                        Text(String(format: "%02d", m)).monospacedDigit().tag(m)
                    }
                }
                .labelsHidden()
                .frame(width: 64)
            }
        }
    }
}
