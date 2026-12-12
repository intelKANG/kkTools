import AppKit
import SwiftUI

// MARK: - CaptureView (Liquid Glass Settings, Quick Triggers & Toolbar Customization)

public struct CaptureView: View {
    @ObservedObject var module: CaptureModule
    @ObservedObject private var hotkeyManager = HotkeyManager.shared
    @ObservedObject private var permissions = PermissionHelper.shared

    let onHideForCapture: (@escaping () -> Void) -> Void
    var onOpenHotkeys: (() -> Void)?

    public init(
        module: CaptureModule,
        onHideForCapture: @escaping (@escaping () -> Void) -> Void,
        onOpenHotkeys: (() -> Void)? = nil
    ) {
        self.module = module
        self.onHideForCapture = onHideForCapture
        self.onOpenHotkeys = onOpenHotkeys
    }

    public var body: some View {
        KKFloatingPageShell("截图与识别") {
            if module.activePinCount > 0 {
                Button(module.arePinsHidden ? "显示钉图 (\(module.activePinCount))" : "隐藏钉图 (\(module.activePinCount))") {
                    module.toggleHideAllPins()
                }
                .buttonStyle(KKSecondaryButtonStyle())

                Button("关闭全部") {
                    module.closeAllPins()
                }
                .buttonStyle(KKSecondaryButtonStyle())
            } else if module.hasLastClosedPin {
                Button("恢复刚关闭的钉图") {
                    module.restoreLastClosedPin()
                }
                .buttonStyle(KKSecondaryButtonStyle())
            }

            if permissions.screenRecordingGranted {
                KKStateBadge("屏幕录制已授权", tone: .success, showDot: true)
            }

            KKHelpPopoverButton(
                title: "操作快捷键",
                tips: [
                    "悬停按 C 取色；框选后按快捷键标注，回车完成，空格保存，P 钉图到桌面。",
                    "钉图支持滚轮/双指缩放，⌘ + 滚轮调透明度，双击关闭。"
                ]
            )
        } content: {
            KKModuleDisabledBanner(moduleId: module.id, moduleName: module.name)

            if !permissions.screenRecordingGranted {
                permissionBanner
            }

            quickActionsSection
            behaviorSettingsSection
            outputAndPinSection
            toolbarCustomizationSection

            if hasRecentResults {
                recentResultsSection
            }
        }
        .onAppear {
            permissions.refreshAll()
        }
    }

    // MARK: - Permission Banner

    private var permissionBanner: some View {
        KKPlatter(padding: KKSpace.md) {
            HStack(spacing: KKSpace.md) {
                Image(systemName: "exclamationmark.shield")
                    .font(.system(size: 15, weight: .medium))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(KKTheme.statusWarning)
                Text("截图、文字识别与取色需要屏幕录制权限。")
                    .font(KKFont.body)
                    .foregroundStyle(KKTheme.textPrimary)
                Spacer(minLength: KKSpace.sm)
                Button("申请权限") {
                    permissions.requestScreenRecording()
                }
                .buttonStyle(KKPrimaryButtonStyle())
            }
        }
    }

    // MARK: - 1. Quick Triggers & Hotkeys

    private var quickActionsSection: some View {
        KKGroupedSection("快捷操作") {
            if let onOpenHotkeys {
                Button("快捷键…") {
                    onOpenHotkeys()
                }
                .buttonStyle(KKSecondaryButtonStyle())
            }
        } content: {
            VStack(spacing: 0) {
                actionRow(
                    title: "区域截图与标注",
                    icon: "crop",
                    actionId: "capture.region",
                    fallbackKey: "⌃⌥A",
                    buttonTitle: "截图",
                    isPrimary: true
                ) {
                    onHideForCapture { module.startRegionCapture() }
                }
                KKHairlineDivider(leadingInset: 32)
                actionRow(
                    title: "屏幕文字识别 (OCR)",
                    icon: "text.viewfinder",
                    actionId: "capture.ocr",
                    fallbackKey: "⌃⌥O",
                    buttonTitle: "识别"
                ) {
                    onHideForCapture { module.startOCRCapture() }
                }
                KKHairlineDivider(leadingInset: 32)
                actionRow(
                    title: "扫描屏幕二维码",
                    icon: "qrcode.viewfinder",
                    actionId: "capture.qr",
                    fallbackKey: "⌃⌥Q",
                    buttonTitle: "扫描"
                ) {
                    onHideForCapture { module.startQRCapture() }
                }
                KKHairlineDivider(leadingInset: 32)
                actionRow(
                    title: "屏幕取色器",
                    icon: "eyedropper",
                    actionId: "capture.color",
                    fallbackKey: "⌃⌥⇧C",
                    buttonTitle: "取色"
                ) {
                    onHideForCapture { module.startColorPicker() }
                }
                KKHairlineDivider(leadingInset: 32)
                actionRow(
                    title: "将剪贴板图片钉到桌面",
                    icon: "pin",
                    actionId: "capture.pin_clipboard",
                    fallbackKey: nil,
                    buttonTitle: "钉图"
                ) {
                    module.pinClipboardImage()
                }
            }
        }
    }

    // MARK: - 2. Capture Behavior & Display

    private var behaviorSettingsSection: some View {
        KKGroupedSection("截图行为") {
            VStack(spacing: 0) {
                toggleRow("显示十字线", isOn: configBinding(\.showCrosshair))
                KKHairlineDivider()
                toggleRow("显示放大镜", isOn: configBinding(\.showMagnifier))
                KKHairlineDivider()
                toggleRow("包含鼠标指针", isOn: configBinding(\.captureCursor))
                KKHairlineDivider()
                toggleRow("截图提示音", isOn: configBinding(\.playSound))
                KKHairlineDivider()
                toggleRow("单击右键取消截图", isOn: configBinding(\.rightClickToCancel))
                KKHairlineDivider()

                HStack {
                    Text("延时截图")
                        .font(KKFont.body)
                        .foregroundStyle(KKTheme.textPrimary)
                    Spacer()
                    Picker("", selection: configBinding(\.delaySeconds)) {
                        Text("关闭").tag(0)
                        Text("3 秒").tag(3)
                        Text("5 秒").tag(5)
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(width: 180)
                }
                .padding(.vertical, 8)

                KKHairlineDivider()

                HStack {
                    Text("双击选区")
                        .font(KKFont.body)
                        .foregroundStyle(KKTheme.textPrimary)
                    Spacer()
                    Picker("", selection: configBinding(\.doubleClickAction)) {
                        ForEach(CaptureFinishAction.allCases) { act in
                            Text(act.displayTitle).tag(act)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(width: 240)
                }
                .padding(.vertical, 8)

                KKHairlineDivider()

                HStack {
                    Text("按回车时的默认动作")
                        .font(KKFont.body)
                        .foregroundStyle(KKTheme.textPrimary)
                    Spacer()
                    Picker("", selection: configBinding(\.finishAction)) {
                        ForEach(CaptureFinishAction.allCases) { act in
                            Text(act.displayTitle).tag(act)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(width: 240)
                }
                .padding(.vertical, 8)
            }
        }
    }

    // MARK: - 3. Output Format, Save Location & Pin

    private var outputAndPinSection: some View {
        KKGroupedSection("保存与样式") {
            VStack(spacing: 0) {
                HStack {
                    Text("图像保存格式")
                        .font(KKFont.body)
                        .foregroundStyle(KKTheme.textPrimary)
                    Spacer()
                    Picker("", selection: configBinding(\.imageFormat)) {
                        ForEach(CaptureImageFormat.allCases) { fmt in
                            Text(fmt.displayTitle).tag(fmt)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(width: 140)
                }
                .padding(.vertical, 8)

                KKHairlineDivider()

                HStack(spacing: KKSpace.sm) {
                    Text("保存位置")
                        .font(KKFont.body)
                        .foregroundStyle(KKTheme.textPrimary)
                    Spacer()
                    Text(abbreviatedPath(module.config.saveDirectoryPath))
                        .font(KKFont.monoMeta)
                        .foregroundStyle(KKTheme.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Button("选择目录") {
                        module.chooseSaveDirectory()
                    }
                    .buttonStyle(KKSecondaryButtonStyle())
                }
                .padding(.vertical, 8)

                KKHairlineDivider()

                toggleRow("截图自动加 1px 细边框", isOn: configBinding(\.addBorder1px))

                KKHairlineDivider()

                HStack(spacing: KKSpace.md) {
                    Text("默认圆角")
                        .font(KKFont.body)
                        .foregroundStyle(KKTheme.textPrimary)
                    Spacer()
                    Slider(
                        value: Binding(
                            get: { Double(module.config.defaultCornerRadius) },
                            set: { val in
                                module.updateConfig { $0.defaultCornerRadius = CGFloat(val.rounded()) }
                            }
                        ),
                        in: 0...24
                    )
                    .frame(width: 140)
                    Text("\(Int(module.config.defaultCornerRadius)) pt")
                        .font(KKFont.metaNumeric)
                        .foregroundStyle(KKTheme.textSecondary)
                        .frame(width: 36, alignment: .trailing)
                }
                .padding(.vertical, 8)

                KKHairlineDivider()

                HStack {
                    Text("默认马赛克样式")
                        .font(KKFont.body)
                        .foregroundStyle(KKTheme.textPrimary)
                    Spacer()
                    Picker("", selection: configBinding(\.defaultMosaicStyle)) {
                        ForEach(CaptureMosaicStyle.allCases) { style in
                            Text(style.fullTitle).tag(style)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(width: 180)
                }
                .padding(.vertical, 8)
            }
        }
    }

    // MARK: - 4. Toolbar & Overflow Menu Customization

    private var toolbarCustomizationSection: some View {
        KKGroupedSection("工具栏显示项") {
            Button("恢复默认") {
                module.updateConfig { $0.resetToolPlacements() }
                HUDToast.shared.show("已恢复默认工具栏设置", style: .info)
            }
            .buttonStyle(KKSecondaryButtonStyle())
        } content: {
            VStack(spacing: 0) {
                let allItems = CaptureToolbarItemID.annotationItems + CaptureToolbarItemID.actionItems
                ForEach(Array(allItems.enumerated()), id: \.element.id) { idx, item in
                    HStack(spacing: KKSpace.md) {
                        Image(systemName: item.symbolName)
                            .font(.system(size: 13, weight: .medium))
                            .symbolRenderingMode(.hierarchical)
                            .foregroundStyle(KKTheme.textSecondary)
                            .frame(width: 18)

                        Text(item.displayTitle)
                            .font(KKFont.body)
                            .foregroundStyle(KKTheme.textPrimary)
                            .lineLimit(1)

                        Spacer(minLength: KKSpace.sm)

                        if !item.shortcutHint.isEmpty {
                            KKKeycap(item.shortcutHint)
                        }

                        Picker(
                            "",
                            selection: Binding(
                                get: { module.config.placement(for: item) },
                                set: { placement in
                                    module.updateConfig { $0.setPlacement(placement, for: item) }
                                }
                            )
                        ) {
                            ForEach(CaptureToolPlacement.allCases) { p in
                                Text(p.displayTitle).tag(p)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.segmented)
                        .frame(width: 124)
                    }
                    .padding(.vertical, 6)

                    if idx < allItems.count - 1 {
                        KKHairlineDivider(leadingInset: 30)
                    }
                }
            }
        }
    }

    // MARK: - 5. Recent Results

    private var hasRecentResults: Bool {
        module.lastOCRText != nil || module.lastQRPayload != nil || module.lastPickedColorHex != nil
    }

    private var recentResultsSection: some View {
        KKGroupedSection("最近识别结果") {
            VStack(alignment: .leading, spacing: 0) {
                if let hex = module.lastPickedColorHex {
                    HStack(spacing: KKSpace.sm) {
                        Text("取色")
                            .font(KKFont.metaMedium)
                            .foregroundStyle(KKTheme.textSecondary)
                            .frame(width: 52, alignment: .leading)
                        if let color = colorFromHex(hex) {
                            Circle()
                                .fill(color)
                                .frame(width: 14, height: 14)
                                .overlay(Circle().strokeBorder(KKTheme.border, lineWidth: 0.75))
                        }
                        Text(hex)
                            .font(KKFont.monoBodyNumeric)
                            .textSelection(.enabled)
                        Spacer(minLength: KKSpace.sm)
                        Button("复制") { copyToPasteboard(hex) }
                            .buttonStyle(KKSecondaryButtonStyle())
                    }
                    .padding(.vertical, 6)

                    if module.lastQRPayload != nil || module.lastOCRText != nil {
                        KKHairlineDivider()
                    }
                }

                if let qr = module.lastQRPayload {
                    HStack(alignment: .center, spacing: KKSpace.sm) {
                        Text("二维码")
                            .font(KKFont.metaMedium)
                            .foregroundStyle(KKTheme.textSecondary)
                            .frame(width: 52, alignment: .leading)
                        Text(qr)
                            .font(KKFont.body)
                            .textSelection(.enabled)
                            .lineLimit(3)
                            .truncationMode(.tail)
                        Spacer(minLength: KKSpace.sm)
                        Button("复制") { copyToPasteboard(qr) }
                            .buttonStyle(KKSecondaryButtonStyle())
                    }
                    .padding(.vertical, 6)

                    if module.lastOCRText != nil {
                        KKHairlineDivider()
                    }
                }

                if let ocr = module.lastOCRText {
                    VStack(alignment: .leading, spacing: KKSpace.sm) {
                        HStack(spacing: KKSpace.sm) {
                            Text("识别文字")
                                .font(KKFont.metaMedium)
                                .foregroundStyle(KKTheme.textSecondary)
                            Spacer(minLength: KKSpace.sm)
                            Button("复制") { copyToPasteboard(ocr) }
                                .buttonStyle(KKSecondaryButtonStyle())
                        }
                        Text(ocr)
                            .font(KKFont.body)
                            .textSelection(.enabled)
                            .padding(KKSpace.sm)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(
                                RoundedRectangle(
                                    cornerRadius: KKSpace.concentricRadius(outer: KKSpace.radiusGroup, inset: KKSpace.sm),
                                    style: .continuous
                                )
                                .fill(KKTheme.elevatedBackground)
                            )
                    }
                    .padding(.top, module.lastPickedColorHex != nil || module.lastQRPayload != nil ? 8 : 2)
                }
            }
        }
    }

    // MARK: - Helpers

    private func toggleRow(_ title: String, isOn: Binding<Bool>) -> some View {
        HStack {
            Text(title)
                .font(KKFont.body)
                .foregroundStyle(KKTheme.textPrimary)
            Spacer()
            Toggle("", isOn: isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
        }
        .padding(.vertical, 7)
    }

    private func actionRow(
        title: String,
        icon: String,
        actionId: String,
        fallbackKey: String?,
        buttonTitle: String,
        isPrimary: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        let isCleared = hotkeyManager.isExplicitlyCleared(actionId: actionId)
        let keyString: String? = isCleared
            ? nil
            : (hotkeyManager.binding(forActionId: actionId).map { HotkeyManager.format(binding: $0) } ?? fallbackKey)

        return HStack(spacing: KKSpace.md) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .medium))
                .symbolRenderingMode(.monochrome)
                .foregroundStyle(KKTheme.textSecondary)
                .frame(width: 20)

            Text(title)
                .font(KKFont.bodyMedium)
                .foregroundStyle(KKTheme.textPrimary)
                .lineLimit(1)

            Spacer(minLength: KKSpace.sm)

            if let keyString {
                KKKeycap(keyString)
            } else {
                KKStateBadge("未设置", tone: .neutral)
            }

            if isPrimary {
                Button(buttonTitle, action: action)
                    .buttonStyle(KKPrimaryButtonStyle())
            } else {
                Button(buttonTitle, action: action)
                    .buttonStyle(KKSecondaryButtonStyle())
            }
        }
        .padding(.vertical, 7)
    }

    private func configBinding<T>(_ keyPath: WritableKeyPath<CaptureConfig, T>) -> Binding<T> {
        Binding(
            get: { module.config[keyPath: keyPath] },
            set: { newValue in
                module.updateConfig { $0[keyPath: keyPath] = newValue }
            }
        )
    }

    private func abbreviatedPath(_ path: String) -> String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        if path.hasPrefix(home) {
            return "~" + path.dropFirst(home.count)
        }
        return path
    }

    private func copyToPasteboard(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        HUDToast.shared.show("已复制到剪贴板", style: .success)
    }

    private func colorFromHex(_ hex: String) -> Color? {
        let cleaned = hex.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "#", with: "")
        guard cleaned.count == 6, let value = UInt64(cleaned, radix: 16) else { return nil }
        return Color(
            red: Double((value >> 16) & 0xFF) / 255.0,
            green: Double((value >> 8) & 0xFF) / 255.0,
            blue: Double(value & 0xFF) / 255.0
        )
    }
}
