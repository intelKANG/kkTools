import Foundation
import AppKit
import CoreGraphics
import CoreImage
import QuartzCore
import ScreenCaptureKit
import Vision
import Combine
import UniformTypeIdentifiers

// MARK: - CaptureModule (Fullscreen In-Place Overlay + Vision OCR/QR + Enhanced Pin Manager)

@MainActor
public final class CaptureModule: ObservableObject, @preconcurrency KKModule {
    public let id: String = KKModuleID.capture
    public let name: String = "截图与识别"
    public let icon: String = "viewfinder"

    @Published public private(set) var isRunning: Bool = false
    @Published public private(set) var activePinCount: Int = 0
    @Published public private(set) var arePinsHidden: Bool = false
    @Published public private(set) var hasLastClosedPin: Bool = false
    @Published public private(set) var lastPickedColorHex: String?
    @Published public private(set) var lastOCRText: String?
    @Published public private(set) var lastQRPayload: String?
    @Published public var config: CaptureConfig {
        didSet {
            guard !isBootstrapping, config != oldValue else { return }
            saveConfig()
        }
    }

    private nonisolated static let visionQueue = DispatchQueue(
        label: "com.kang.kktool.capture.vision",
        qos: .userInitiated
    )

    private let configFileURL: URL
    private var isBootstrapping: Bool = true

    private var activeOverlayCoordinator: CaptureOverlayCoordinator?
    private var activeOverlayTask: Task<Void, Never>?
    private var delayCaptureTask: Task<Void, Never>?

    private var pinControllers: [UUID: PinWindowController] = [:]
    private var lastClosedPinSnapshot: (image: CGImage, scaleFactor: CGFloat, frame: CGRect)?
    private var activeColorSampler: NSColorSampler?
    private var pendingLaunchWorkItem: DispatchWorkItem?

    public var hasActiveOverlay: Bool {
        activeOverlayCoordinator != nil || activeOverlayTask != nil || delayCaptureTask != nil
    }

    public convenience init() {
        let dir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".kktool", isDirectory: true)
        self.init(storageDirectory: dir)
    }

    public init(storageDirectory: URL?) {
        let dir = storageDirectory ?? FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".kktool", isDirectory: true)
        self.configFileURL = dir.appendingPathComponent("capture_config.json")
        self.config = Self.loadConfig(from: self.configFileURL)
        self.isBootstrapping = false
    }

    deinit {
        pendingLaunchWorkItem?.cancel()
        pendingLaunchWorkItem = nil
        activeOverlayTask?.cancel()
        activeOverlayTask = nil
        delayCaptureTask?.cancel()
        delayCaptureTask = nil
        activeColorSampler = nil
    }

    // MARK: - Lifecycle

    public func start() {
        guard !isRunning else { return }
        isRunning = true
    }

    public func stop() {
        guard isRunning else { return }
        isRunning = false
        pendingLaunchWorkItem?.cancel()
        pendingLaunchWorkItem = nil
        activeColorSampler = nil
        dismissOverlays(restoreFocus: false)
        closeAllPins()
    }

    // MARK: - Hotkeys & MCP Tools

    public var hotkeyActions: [KKHotkeyAction] {
        [
            KKHotkeyAction(
                id: "capture.region",
                title: "区域截图与标注",
                defaultKeyCode: KKKeyCode.a,
                defaultModifiers: KKModifiers.control | KKModifiers.option,
                handler: { [weak self] in
                    Task { @MainActor in self?.startRegionCapture() }
                }
            ),
            KKHotkeyAction(
                id: "capture.ocr",
                title: "截屏文字识别 (OCR)",
                defaultKeyCode: KKKeyCode.o,
                defaultModifiers: KKModifiers.control | KKModifiers.option,
                handler: { [weak self] in
                    Task { @MainActor in self?.startOCRCapture() }
                }
            ),
            KKHotkeyAction(
                id: "capture.qr",
                title: "扫描屏幕二维码",
                defaultKeyCode: KKKeyCode.q,
                defaultModifiers: KKModifiers.control | KKModifiers.option,
                handler: { [weak self] in
                    Task { @MainActor in self?.startQRCapture() }
                }
            ),
            KKHotkeyAction(
                id: "capture.color",
                title: "屏幕取色器",
                defaultKeyCode: KKKeyCode.c,
                defaultModifiers: KKModifiers.control | KKModifiers.option | KKModifiers.shift,
                handler: { [weak self] in
                    Task { @MainActor in self?.startColorPicker() }
                }
            ),
            KKHotkeyAction(
                id: "capture.pin_clipboard",
                title: "剪贴板钉图至桌面",
                defaultKeyCode: nil,
                defaultModifiers: nil,
                handler: { [weak self] in
                    Task { @MainActor in self?.pinClipboardImage() }
                }
            ),
            KKHotkeyAction(
                id: "capture.restore_last_pin",
                title: "显示上次关闭的钉图",
                defaultKeyCode: nil,
                defaultModifiers: nil,
                handler: { [weak self] in
                    Task { @MainActor in self?.restoreLastClosedPin() }
                }
            ),
            KKHotkeyAction(
                id: "capture.toggle_pins",
                title: "隐藏 / 显示全部钉图",
                defaultKeyCode: nil,
                defaultModifiers: nil,
                handler: { [weak self] in
                    Task { @MainActor in self?.toggleHideAllPins() }
                }
            )
        ]
    }

    public var mcpTools: [KKMCPTool] {
        [
            KKMCPTool(
                name: "screen_ocr",
                description: "Capture the active window (or main screen) and run offline Apple Vision OCR (Chinese/English/Japanese).",
                inputSchema: [
                    "type": "object",
                    "properties": [
                        "target": [
                            "type": "string",
                            "enum": ["active_window", "main_screen"],
                            "description": "Capture target (default: active_window)"
                        ]
                    ]
                ],
                isWriteOperation: false,
                handler: { [weak self] args in
                    guard let self else { throw KKError("CaptureModule unavailable") }
                    let target = (args["target"] as? String) ?? "active_window"
                    let captured = try await self.captureActiveOrMain(preferScreen: target == "main_screen")
                    let text = try await Self.recognizeText(in: captured.image)
                    await MainActor.run { self.lastOCRText = text }
                    return [
                        "text": text,
                        "width": captured.image.width,
                        "height": captured.image.height,
                        "source": captured.sourceName
                    ]
                }
            ),
            KKMCPTool(
                name: "screen_capture_active",
                description: "Capture the active window (or main screen fallback) and save PNG to /tmp/kktool_capture_<ts>.png.",
                inputSchema: [
                    "type": "object",
                    "properties": [
                        "target": [
                            "type": "string",
                            "enum": ["active_window", "main_screen"],
                            "description": "Capture target (default: active_window)"
                        ]
                    ]
                ],
                isWriteOperation: false,
                handler: { [weak self] args in
                    guard let self else { throw KKError("CaptureModule unavailable") }
                    let target = (args["target"] as? String) ?? "active_window"
                    let captured = try await self.captureActiveOrMain(preferScreen: target == "main_screen")
                    let ts = Int(Date().timeIntervalSince1970)
                    let preferred = URL(fileURLWithPath: "/tmp/kktool_capture_\(ts).png")
                    let outURL = try PreservingFile.create(at: preferred, numbered: true) {
                        try Self.writePNG(captured.image, to: $0, scaleFactor: captured.scaleFactor)
                    }
                    return [
                        "path": outURL.path,
                        "width": captured.image.width,
                        "height": captured.image.height,
                        "source": captured.sourceName
                    ]
                }
            )
        ]
    }

    // MARK: - Public Trigger Actions

    public func startRegionCapture(delayOverride: Int? = nil) {
        scheduleInteractiveCapture(mode: .region, delaySeconds: delayOverride ?? config.delaySeconds)
    }

    public func startOCRCapture() {
        scheduleInteractiveCapture(mode: .ocr, delaySeconds: 0)
    }

    public func startQRCapture() {
        scheduleInteractiveCapture(mode: .qr, delaySeconds: 0)
    }

    public func startColorPicker() {
        pendingLaunchWorkItem?.cancel()
        pendingLaunchWorkItem = nil
        dismissOverlays(restoreFocus: false)

        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.pendingLaunchWorkItem = nil
            guard self.activeColorSampler == nil else { return }

            NSApp.activate(ignoringOtherApps: true)
            let sampler = NSColorSampler()
            self.activeColorSampler = sampler
            sampler.show { [weak self] selectedColor in
                let hex = selectedColor.map { Self.hexString(from: $0) }
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    self.activeColorSampler = nil
                    if let hex {
                        self.lastPickedColorHex = hex
                        Self.writeTextToPasteboard(hex)
                        Self.postHUD(title: "已复制颜色 \(hex)", subtitle: nil)
                    }
                    _ = AppFocusTracker.shared.restoreLastExternalApp()
                }
            }
        }
        pendingLaunchWorkItem = work
        DispatchQueue.main.async(execute: work)
    }

    public func chooseSaveDirectory() {
        let panel = NSOpenPanel()
        panel.title = "选择截图默认保存目录"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        panel.directoryURL = URL(fileURLWithPath: config.saveDirectoryPath, isDirectory: true)
        if panel.runModal() == .OK, let url = panel.url {
            var next = config
            next.saveDirectoryPath = url.path
            config = next
        }
    }

    public func updateConfig(_ mutate: (inout CaptureConfig) -> Void) {
        var next = config
        mutate(&next)
        config = next
    }

    // MARK: - Enhanced Pin Management (Clipboard Pin, Restore Last, Hide/Show All)

    public func pinClipboardImage() {
        let pb = NSPasteboard.general
        var cgImg: CGImage?
        var scale: CGFloat = NSScreen.main?.backingScaleFactor ?? 2.0

        if let data = pb.data(forType: .png) ?? pb.data(forType: .tiff),
           let rep = NSBitmapImageRep(data: data),
           let cg = rep.cgImage {
            cgImg = cg
            if rep.size.width > 0 {
                scale = max(1.0, round((CGFloat(rep.pixelsWide) / rep.size.width) * 100) / 100)
            }
        } else if let img = NSImage(pasteboard: pb),
                  let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil) {
            cgImg = cg
        }

        guard let cgImg else {
            Self.postHUD(title: "剪贴板中没有图片", subtitle: nil)
            return
        }
        pinImage(cgImg, near: nil, scaleFactor: scale)
        Self.postHUD(title: "已将剪贴板图片钉至桌面", subtitle: "\(cgImg.width) × \(cgImg.height)")
    }

    public func restoreLastClosedPin() {
        guard let snap = lastClosedPinSnapshot else {
            Self.postHUD(title: "暂无可恢复的钉图", subtitle: nil)
            return
        }
        lastClosedPinSnapshot = nil
        hasLastClosedPin = false
        pinImage(snap.image, near: snap.frame, scaleFactor: snap.scaleFactor)
    }

    public func toggleHideAllPins() {
        guard !pinControllers.isEmpty else {
            arePinsHidden = false
            return
        }
        arePinsHidden.toggle()
        for controller in pinControllers.values {
            if arePinsHidden {
                controller.window?.orderOut(nil)
            } else {
                controller.window?.orderFrontRegardless()
            }
        }
        Self.postHUD(title: arePinsHidden ? "已隐藏全部钉图" : "已显示全部钉图", subtitle: nil)
    }

    public func closeAllPins() {
        let controllers = Array(pinControllers.values)
        if let last = controllers.last {
            lastClosedPinSnapshot = last.snapshotForRestore()
            hasLastClosedPin = true
        }
        pinControllers.removeAll()
        activePinCount = 0
        arePinsHidden = false
        for controller in controllers {
            controller.safeDismiss(notifyModule: false)
        }
    }

    // MARK: - Fullscreen In-Place Interactive Capture Lifecycle

    private func scheduleInteractiveCapture(mode: CaptureOverlayMode, delaySeconds: Int) {
        pendingLaunchWorkItem?.cancel()
        pendingLaunchWorkItem = nil
        dismissOverlays(restoreFocus: false)

        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.pendingLaunchWorkItem = nil
            self.beginInteractiveScreenCapture(mode: mode, delaySeconds: delaySeconds)
        }
        pendingLaunchWorkItem = work
        DispatchQueue.main.async(execute: work)
    }

    private func beginInteractiveScreenCapture(mode: CaptureOverlayMode, delaySeconds: Int) {
        if !CGPreflightScreenCaptureAccess() {
            PermissionHelper.shared.requestScreenRecording()
            Self.postHUD(title: "需要「屏幕录制」权限", subtitle: "请在系统设置中授权 kkTools 后重试")
            return
        }

        if delaySeconds > 0 {
            delayCaptureTask?.cancel()
            delayCaptureTask = Task { @MainActor [weak self] in
                guard let self else { return }
                for remaining in stride(from: delaySeconds, through: 1, by: -1) {
                    guard !Task.isCancelled else { return }
                    Self.postHUD(title: "将在 \(remaining) 秒后截图", subtitle: nil)
                    try? await Task.sleep(nanoseconds: 1_000_000_000)
                }
                guard !Task.isCancelled else { return }
                self.delayCaptureTask = nil
                self.launchOverlayNow(mode: mode)
            }
            return
        }

        launchOverlayNow(mode: mode)
    }

    private func launchOverlayNow(mode: CaptureOverlayMode) {
        let coordinator = CaptureOverlayCoordinator(
            mode: mode,
            config: config,
            onMosaicStyleChanged: { [weak self] style in
                self?.updateConfig { $0.defaultMosaicStyle = style }
            }
        ) { [weak self] outcome in
            guard let self else { return }
            self.handleOverlayOutcome(outcome)
        }
        activeOverlayCoordinator = coordinator

        activeOverlayTask?.cancel()
        activeOverlayTask = Task { @MainActor [weak self, weak coordinator] in
            guard let self, let coordinator else { return }
            await coordinator.startCapture()
            if self.activeOverlayCoordinator === coordinator {
                self.activeOverlayTask = nil
            }
        }
    }

    public func dismissOverlays(restoreFocus: Bool = false) {
        pendingLaunchWorkItem?.cancel()
        pendingLaunchWorkItem = nil
        delayCaptureTask?.cancel()
        delayCaptureTask = nil
        activeOverlayTask?.cancel()
        activeOverlayTask = nil

        if let coordinator = activeOverlayCoordinator {
            activeOverlayCoordinator = nil
            coordinator.dismiss()
        }
        if restoreFocus {
            _ = AppFocusTracker.shared.restoreLastExternalApp()
        }
    }

    private func handleOverlayOutcome(_ outcome: CaptureOverlayOutcome) {
        switch outcome {
        case .cancelled:
            activeOverlayCoordinator = nil
            activeOverlayTask = nil
            _ = AppFocusTracker.shared.restoreLastExternalApp()

        case .copiedColor(let hex):
            activeOverlayCoordinator = nil
            activeOverlayTask = nil
            lastPickedColorHex = hex
            Self.writeTextToPasteboard(hex)
            playFeedbackSoundIfEnabled()
            Self.postHUD(title: "已复制颜色 \(hex)", subtitle: nil)
            _ = AppFocusTracker.shared.restoreLastExternalApp()

        case .completed(let image, let scaleFactor, let screenRect, let action):
            if case .copyAndKeep = action {
                Self.copyCGImageToPasteboard(image, scaleFactor: scaleFactor)
                playFeedbackSoundIfEnabled()
                Self.postHUD(title: "已复制到剪贴板", subtitle: "\(image.width) × \(image.height)")
                return
            }

            activeOverlayCoordinator = nil
            activeOverlayTask = nil

            switch action {
            case .copyAndClose:
                Self.copyCGImageToPasteboard(image, scaleFactor: scaleFactor)
                playFeedbackSoundIfEnabled()
                Self.postHUD(title: "截图已复制", subtitle: "\(image.width) × \(image.height)")
                _ = AppFocusTracker.shared.restoreLastExternalApp()

            case .copyAndKeep:
                break

            case .saveDefault:
                Self.copyCGImageToPasteboard(image, scaleFactor: scaleFactor)
                saveImageToDefaultDirectory(image, scaleFactor: scaleFactor)
                _ = AppFocusTracker.shared.restoreLastExternalApp()

            case .saveAs:
                Self.copyCGImageToPasteboard(image, scaleFactor: scaleFactor)
                saveImageWithPanel(image, scaleFactor: scaleFactor)

            case .pin:
                Self.copyCGImageToPasteboard(image, scaleFactor: scaleFactor)
                playFeedbackSoundIfEnabled()
                pinImage(image, near: screenRect, scaleFactor: scaleFactor)

            case .ocr:
                Task { @MainActor [weak self] in
                    await self?.performOCRAndCopy(on: image, restoreFocus: true)
                }

            case .qr:
                Task { @MainActor [weak self] in
                    await self?.performQRAndCopy(on: image, restoreFocus: true)
                }

            case .ocrOrQR:
                Task { @MainActor [weak self] in
                    await self?.performOCROrQRAndCopy(on: image, restoreFocus: true)
                }

            case .airDrop:
                Self.copyCGImageToPasteboard(image, scaleFactor: scaleFactor)
                shareViaAirDrop(image, scaleFactor: scaleFactor)
            }
        }
    }

    private func playFeedbackSoundIfEnabled() {
        guard config.playSound else { return }
        NSSound(named: NSSound.Name("Pop"))?.play()
    }

    private func performOCROrQRAndCopy(on cgImage: CGImage, restoreFocus: Bool) async {
        // Try QR/Barcode first; if present copy payload immediately, otherwise run Vision OCR
        if let codes = try? await Self.detectBarcodes(in: cgImage),
           let first = codes.first, !first.isEmpty {
            lastQRPayload = first
            Self.writeTextToPasteboard(first)
            playFeedbackSoundIfEnabled()
            Self.postHUD(title: "二维码已复制", subtitle: String(first.prefix(64)))
            if restoreFocus { _ = AppFocusTracker.shared.restoreLastExternalApp() }
            return
        }
        await performOCRAndCopy(on: cgImage, restoreFocus: restoreFocus)
    }

    private func performOCRAndCopy(on cgImage: CGImage, restoreFocus: Bool) async {
        do {
            let text = try await Self.recognizeText(in: cgImage)
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            lastOCRText = trimmed.isEmpty ? nil : text
            if trimmed.isEmpty {
                Self.postHUD(title: "未识别到文字", subtitle: nil)
            } else {
                Self.writeTextToPasteboard(text)
                playFeedbackSoundIfEnabled()
                let preview = text.replacingOccurrences(of: "\n", with: " ").prefix(48)
                Self.postHUD(title: "OCR 已复制", subtitle: String(preview))
            }
        } catch {
            Self.postHUD(title: "OCR 失败", subtitle: error.localizedDescription)
        }
        if restoreFocus {
            _ = AppFocusTracker.shared.restoreLastExternalApp()
        }
    }

    private func performQRAndCopy(on cgImage: CGImage, restoreFocus: Bool) async {
        do {
            let payloads = try await Self.detectBarcodes(in: cgImage)
            if let first = payloads.first, !first.isEmpty {
                lastQRPayload = first
                Self.writeTextToPasteboard(first)
                playFeedbackSoundIfEnabled()
                Self.postHUD(title: "二维码已复制", subtitle: String(first.prefix(64)))
            } else {
                Self.postHUD(title: "未检测到二维码或条形码", subtitle: nil)
            }
        } catch {
            Self.postHUD(title: "二维码识别失败", subtitle: error.localizedDescription)
        }
        if restoreFocus {
            _ = AppFocusTracker.shared.restoreLastExternalApp()
        }
    }

    // MARK: - Pin Window

    public func pinImage(_ cgImage: CGImage, near rect: CGRect? = nil, scaleFactor: CGFloat? = nil) {
        let pinID = UUID()
        let matchedScreen: NSScreen? = {
            if let rect {
                let center = CGPoint(x: rect.midX, y: rect.midY)
                return NSScreen.screens.first { $0.frame.contains(center) }
            }
            let mouse = NSEvent.mouseLocation
            return NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        }()
        let scale = max(1.0, scaleFactor ?? matchedScreen?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2.0)

        let rawW = max(1.0, CGFloat(cgImage.width) / scale)
        let rawH = max(1.0, CGFloat(cgImage.height) / scale)

        let screenVisible = matchedScreen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let maxPinW = max(240.0, screenVisible.width * 0.80)
        let maxPinH = max(180.0, screenVisible.height * 0.80)
        let downscale = min(1.0, min(maxPinW / rawW, maxPinH / rawH))

        let minThumbDim: CGFloat = 36.0
        let uniformBoost: CGFloat = (rawW < minThumbDim && rawH < minThumbDim)
            ? (minThumbDim / max(rawW, rawH))
            : downscale

        let logicalSize = CGSize(
            width: max(16.0, round(rawW * uniformBoost)),
            height: max(12.0, round(rawH * uniformBoost))
        )

        let origin: CGPoint
        if let rect {
            // Place pin cleanly in-place at the exact captured screen rectangle!
            let clampedX = max(screenVisible.minX + 4, min(screenVisible.maxX - logicalSize.width - 4, rect.minX))
            let clampedY = max(screenVisible.minY + 4, min(screenVisible.maxY - logicalSize.height - 4, rect.minY))
            origin = CGPoint(x: round(clampedX), y: round(clampedY))
        } else {
            origin = CGPoint(
                x: round(screenVisible.midX - logicalSize.width / 2),
                y: round(screenVisible.midY - logicalSize.height / 2)
            )
        }

        let controller = PinWindowController(
            id: pinID,
            cgImage: cgImage,
            scaleFactor: scale,
            initialFrame: CGRect(origin: origin, size: logicalSize),
            onOCR: { [weak self] img in
                Task { @MainActor in
                    await self?.performOCRAndCopy(on: img, restoreFocus: false)
                }
            },
            onQR: { [weak self] img in
                Task { @MainActor in
                    await self?.performQRAndCopy(on: img, restoreFocus: false)
                }
            },
            onSave: { [weak self] img in
                self?.saveImageWithPanel(img, scaleFactor: scale)
            },
            onClose: { [weak self] closedID, snapshot in
                Task { @MainActor in
                    guard let self else { return }
                    if let snapshot {
                        self.lastClosedPinSnapshot = snapshot
                        self.hasLastClosedPin = true
                    }
                    self.pinControllers.removeValue(forKey: closedID)
                    self.activePinCount = self.pinControllers.count
                    if self.pinControllers.isEmpty {
                        self.arePinsHidden = false
                    }
                }
            }
        )
        pinControllers[pinID] = controller
        activePinCount = pinControllers.count
        arePinsHidden = false
        NSApp.activate(ignoringOtherApps: true)
        controller.presentImmediatelyKey()
    }

    private func defaultFileName(format: CaptureImageFormat) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd_HH.mm.ss"
        return "kkTools_\(formatter.string(from: Date())).\(format.fileExtension)"
    }

    private func saveImageToDefaultDirectory(_ cgImage: CGImage, scaleFactor: CGFloat) {
        let dirURL = URL(fileURLWithPath: config.saveDirectoryPath, isDirectory: true)
        try? FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
        let preferred = dirURL.appendingPathComponent(defaultFileName(format: config.imageFormat))
        do {
            let targetURL = try PreservingFile.create(at: preferred, numbered: true) {
                try CaptureRenderer.writeImage(cgImage, to: $0, format: config.imageFormat, scaleFactor: scaleFactor)
            }
            playFeedbackSoundIfEnabled()
            Self.postHUD(title: "截图已保存", subtitle: targetURL.lastPathComponent)
        } catch {
            Self.postHUD(title: "保存失败", subtitle: error.localizedDescription)
        }
    }

    private func saveImageWithPanel(_ cgImage: CGImage, scaleFactor: CGFloat = 2.0) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [config.imageFormat.utType]
        panel.directoryURL = URL(fileURLWithPath: config.saveDirectoryPath, isDirectory: true)
        panel.nameFieldStringValue = defaultFileName(format: config.imageFormat)
        panel.canCreateDirectories = true

        NSApp.activate(ignoringOtherApps: true)
        if panel.runModal() == .OK, let url = panel.url {
            do {
                let format: CaptureImageFormat = (url.pathExtension.lowercased() == "jpg" || url.pathExtension.lowercased() == "jpeg")
                    ? .jpeg
                    : config.imageFormat
                try CaptureRenderer.writeImage(cgImage, to: url, format: format, scaleFactor: scaleFactor)
                playFeedbackSoundIfEnabled()
                Self.postHUD(title: "截图已保存", subtitle: url.lastPathComponent)
            } catch {
                Self.postHUD(title: "保存失败", subtitle: error.localizedDescription)
            }
        }
    }

    private func shareViaAirDrop(_ cgImage: CGImage, scaleFactor: CGFloat) {
        let preferred = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent(defaultFileName(format: config.imageFormat))
        do {
            let tmpURL = try PreservingFile.create(at: preferred, numbered: true) {
                try CaptureRenderer.writeImage(cgImage, to: $0, format: config.imageFormat, scaleFactor: scaleFactor)
            }
            guard let service = NSSharingService(named: .sendViaAirDrop) else {
                Self.postHUD(title: "隔空投送不可用", subtitle: nil)
                return
            }
            NSApp.activate(ignoringOtherApps: true)
            service.perform(withItems: [tmpURL])
        } catch {
            Self.postHUD(title: "准备隔空投送失败", subtitle: error.localizedDescription)
        }
    }

    // MARK: - Headless MCP ScreenCaptureKit Engine

    private func captureActiveOrMain(preferScreen: Bool) async throws -> (image: CGImage, sourceName: String, scaleFactor: CGFloat) {
        guard CGPreflightScreenCaptureAccess() else {
            throw KKError("Screen Recording permission not granted. Please authorize kkTools in System Settings > Privacy & Security > Screen Recording.")
        }

        let shareable = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)

        if !preferScreen {
            let frontPID = NSWorkspace.shared.frontmostApplication?.processIdentifier
            let myPID = ProcessInfo.processInfo.processIdentifier
            if let window = shareable.windows.first(where: { win in
                guard win.isOnScreen, win.frame.width >= 100, win.frame.height >= 80 else { return false }
                if let pid = frontPID, pid != myPID {
                    return win.owningApplication?.processID == pid && win.windowLayer == 0
                }
                return win.owningApplication?.processID != myPID && win.windowLayer == 0
            }) {
                let filter = SCContentFilter(desktopIndependentWindow: window)
                let scale = Self.backingScaleFactor(forCGWindowFrame: window.frame)
                let config = SCStreamConfiguration()
                config.width = max(1, Int(round(window.frame.width * scale)))
                config.height = max(1, Int(round(window.frame.height * scale)))
                config.showsCursor = false
                let img = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
                let title = window.title ?? window.owningApplication?.applicationName ?? "active_window"
                return (img, title, scale)
            }
        }

        guard let display = shareable.displays.first(where: { $0.displayID == CGMainDisplayID() }) ?? shareable.displays.first else {
            throw KKError("No display available for screen capture")
        }
        let filter = SCContentFilter(display: display, excludingWindows: [])
        let matchingScreen = NSScreen.screens.first {
            (($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value) == display.displayID
        }
        let scale = matchingScreen?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2.0
        let config = SCStreamConfiguration()
        config.width = max(1, Int(round(CGFloat(display.width) * scale)))
        config.height = max(1, Int(round(CGFloat(display.height) * scale)))
        config.showsCursor = false
        let img = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        return (img, "main_screen", scale)
    }

    private static func backingScaleFactor(forCGWindowFrame windowFrame: CGRect) -> CGFloat {
        var bestScreen: NSScreen?
        var bestArea: CGFloat = 0
        for screen in NSScreen.screens {
            guard let displayID = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value else {
                continue
            }
            let displayBounds = CGDisplayBounds(displayID)
            let overlap = displayBounds.intersection(windowFrame)
            if !overlap.isNull && !overlap.isEmpty {
                let area = overlap.width * overlap.height
                if area > bestArea {
                    bestArea = area
                    bestScreen = screen
                }
            }
        }
        return bestScreen?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2.0
    }

    // MARK: - Vision OCR & Dual-Engine QR/Barcode Detection

    public nonisolated static func recognizeText(in cgImage: CGImage) async throws -> String {
        try await withCheckedThrowingContinuation { continuation in
            visionQueue.async {
                do {
                    var lines = try performVisionTextRecognition(on: cgImage, level: .accurate)
                    if lines.isEmpty, let boosted = enhanceImageContrast(cgImage) {
                        lines = (try? performVisionTextRecognition(on: boosted, level: .accurate)) ?? []
                    }
                    continuation.resume(returning: joinRecognizedLines(lines))
                } catch {
                    do {
                        let fallbackLines = try performVisionTextRecognition(on: cgImage, level: .fast)
                        continuation.resume(returning: joinRecognizedLines(fallbackLines))
                    } catch {
                        continuation.resume(throwing: error)
                    }
                }
            }
        }
    }

    private nonisolated static func performVisionTextRecognition(
        on cgImage: CGImage,
        level: VNRequestTextRecognitionLevel
    ) throws -> [String] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = level
        request.usesLanguageCorrection = true
        request.minimumTextHeight = 0.0
        request.recognitionLanguages = ["zh-Hans", "zh-Hant", "en-US", "ja-JP"]
        if level == .accurate {
            request.automaticallyDetectsLanguage = true
        }

        let handler = VNImageRequestHandler(cgImage: cgImage, orientation: .up, options: [:])
        try handler.perform([request])
        return (request.results ?? []).compactMap { obs in
            obs.topCandidates(1).first?.string
        }
    }

    public nonisolated static func joinRecognizedLines(_ lines: [String]) -> String {
        guard !lines.isEmpty else { return "" }
        var merged: [String] = []
        merged.reserveCapacity(lines.count)

        for rawLine in lines {
            let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }

            if let prev = merged.last, shouldStitchWrappedURL(previous: prev, next: trimmed) {
                merged[merged.count - 1] = prev + trimmed
            } else {
                merged.append(rawLine)
            }
        }
        return merged.joined(separator: "\n")
    }

    private nonisolated static func shouldStitchWrappedURL(previous: String, next: String) -> Bool {
        let prevTrim = previous.trimmingCharacters(in: .whitespaces)
        let lowerPrev = prevTrim.lowercased()
        guard lowerPrev.hasPrefix("http://") || lowerPrev.hasPrefix("https://") else { return false }
        guard !prevTrim.contains(" ") && !next.contains(" ") else { return false }

        let lowerNext = next.lowercased()
        if lowerNext.hasPrefix("http://") || lowerNext.hasPrefix("https://") {
            return false
        }
        let urlContinuationEndings: Set<Character> = ["/", "-", "_", ".", "?", "&", "=", "%", ":"]
        guard let lastChar = prevTrim.last, urlContinuationEndings.contains(lastChar) else {
            return false
        }
        return next.unicodeScalars.allSatisfy { $0.isASCII }
    }

    public nonisolated static func detectBarcodes(in cgImage: CGImage) async throws -> [String] {
        try await withCheckedThrowingContinuation { continuation in
            visionQueue.async {
                var collected: [String] = []
                var seen = Set<String>()

                func appendUnique(_ items: [String]) {
                    for item in items {
                        let clean = item.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !clean.isEmpty && seen.insert(clean).inserted {
                            collected.append(clean)
                        }
                    }
                }

                var visionError: Error?
                do {
                    let request = VNDetectBarcodesRequest()
                    let handler = VNImageRequestHandler(cgImage: cgImage, orientation: .up, options: [:])
                    try handler.perform([request])
                    appendUnique((request.results ?? []).compactMap(\.payloadStringValue))
                } catch {
                    visionError = error
                }

                if collected.isEmpty {
                    appendUnique(detectQRViaCoreImage(cgImage))
                }

                if collected.isEmpty, let boosted = enhanceImageContrast(cgImage) {
                    if let reqResults = try? ({ () throws -> [String] in
                        let req = VNDetectBarcodesRequest()
                        let handler = VNImageRequestHandler(cgImage: boosted, orientation: .up, options: [:])
                        try handler.perform([req])
                        return (req.results ?? []).compactMap(\.payloadStringValue)
                    }()) {
                        appendUnique(reqResults)
                    }
                    if collected.isEmpty {
                        appendUnique(detectQRViaCoreImage(boosted))
                    }
                }

                if collected.isEmpty, let err = visionError {
                    continuation.resume(throwing: err)
                } else {
                    continuation.resume(returning: collected)
                }
            }
        }
    }

    private nonisolated static func detectQRViaCoreImage(_ cgImage: CGImage) -> [String] {
        let ciImage = CIImage(cgImage: cgImage)
        let detector = CIDetector(
            ofType: CIDetectorTypeQRCode,
            context: nil,
            options: [CIDetectorAccuracy: CIDetectorAccuracyHigh]
        )
        let features = detector?.features(in: ciImage) ?? []
        return features.compactMap { ($0 as? CIQRCodeFeature)?.messageString }
    }

    private nonisolated static func enhanceImageContrast(_ image: CGImage) -> CGImage? {
        let ciImage = CIImage(cgImage: image)
        guard let filter = CIFilter(name: "CIColorControls") else { return nil }
        filter.setValue(ciImage, forKey: kCIInputImageKey)
        filter.setValue(1.3, forKey: kCIInputContrastKey)
        filter.setValue(0.06, forKey: kCIInputBrightnessKey)
        filter.setValue(1.08, forKey: kCIInputSaturationKey)
        guard let outputImage = filter.outputImage else { return nil }
        let context = CIContext(options: nil)
        return context.createCGImage(outputImage, from: outputImage.extent)
    }

    // MARK: - Image & Utility Helpers (Backward-Compatible Unit Test Contracts)

    public nonisolated static func compositeAnnotations(
        _ annotations: [CaptureAnnotation],
        onto cgImage: CGImage,
        pixelScale: CGFloat = 2.0
    ) -> CGImage {
        CaptureRenderer.composite(
            annotations: annotations,
            onto: cgImage,
            pixelScale: pixelScale,
            cornerRadius: 0,
            addBorder1px: false
        )
    }

    public nonisolated static func makeScaledBitmapRep(for cgImage: CGImage, scaleFactor: CGFloat = 2.0) -> NSBitmapImageRep {
        let rep = NSBitmapImageRep(cgImage: cgImage)
        let s = max(1.0, scaleFactor)
        rep.size = NSSize(
            width: CGFloat(cgImage.width) / s,
            height: CGFloat(cgImage.height) / s
        )
        return rep
    }

    public nonisolated static func writePNG(_ cgImage: CGImage, to url: URL, scaleFactor: CGFloat = 2.0) throws {
        try CaptureRenderer.writeImage(cgImage, to: url, format: .png, scaleFactor: scaleFactor)
    }

    public nonisolated static func copyCGImageToPasteboard(_ cgImage: CGImage, scaleFactor: CGFloat = 2.0) {
        let rep = makeScaledBitmapRep(for: cgImage, scaleFactor: scaleFactor)
        guard let png = rep.representation(using: .png, properties: [:]) else { return }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setData(png, forType: .png)
        if let tiff = rep.tiffRepresentation {
            pb.setData(tiff, forType: .tiff)
        }
    }

    private nonisolated static func writeTextToPasteboard(_ text: String) {
        guard !text.isEmpty else { return }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
    }

    public nonisolated static func hexString(from color: NSColor) -> String {
        if let rgb = color.usingColorSpace(.sRGB)
            ?? color.usingColorSpace(.extendedSRGB)
            ?? color.usingColorSpace(.deviceRGB) {
            let r = Int(round(rgb.redComponent * 255))
            let g = Int(round(rgb.greenComponent * 255))
            let b = Int(round(rgb.blueComponent * 255))
            return String(format: "#%02X%02X%02X", max(0, min(255, r)), max(0, min(255, g)), max(0, min(255, b)))
        }
        if let components = color.cgColor.components, components.count >= 3 {
            let r = Int(round(components[0] * 255))
            let g = Int(round(components[1] * 255))
            let b = Int(round(components[2] * 255))
            return String(format: "#%02X%02X%02X", max(0, min(255, r)), max(0, min(255, g)), max(0, min(255, b)))
        }
        return "#000000"
    }

    private static func postHUD(title: String, subtitle: String?) {
        var info: [String: Any] = ["title": title]
        if let subtitle { info["subtitle"] = subtitle }
        NotificationCenter.default.post(name: .kkShowHUD, object: nil, userInfo: info)
    }

    // MARK: - Persistence

    private static func loadConfig(from url: URL) -> CaptureConfig {
        guard let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode(CaptureConfig.self, from: data) else {
            return CaptureConfig()
        }
        return decoded
    }

    private func saveConfig() {
        let dir = configFileURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(config) {
            try? data.write(to: configFileURL, options: .atomic)
        }
    }
}

// MARK: - Floating Always-on-Top Pin Window (8-Way Edge/Corner Resize + Pinch/Scroll Zoom + Hover Close)

private enum PinResizeEdge {
    case topLeft, top, topRight
    case left, right
    case bottomLeft, bottom, bottomRight
}

@MainActor
private final class PinWindowController: NSWindowController, NSWindowDelegate {
    private let pinID: UUID
    private let cgImage: CGImage
    private let scaleFactor: CGFloat
    private let baseSize: CGSize
    private var zoomScale: CGFloat = 1.0
    private let imageView: PinImageView
    private let onOCR: (CGImage) -> Void
    private let onQR: (CGImage) -> Void
    private let onSave: (CGImage) -> Void
    private let onCloseCallback: (UUID, (image: CGImage, scaleFactor: CGFloat, frame: CGRect)?) -> Void

    init(
        id: UUID,
        cgImage: CGImage,
        scaleFactor: CGFloat,
        initialFrame: CGRect,
        onOCR: @escaping (CGImage) -> Void,
        onQR: @escaping (CGImage) -> Void,
        onSave: @escaping (CGImage) -> Void,
        onClose: @escaping (UUID, (image: CGImage, scaleFactor: CGFloat, frame: CGRect)?) -> Void
    ) {
        self.pinID = id
        self.cgImage = cgImage
        self.scaleFactor = max(1.0, scaleFactor)
        self.baseSize = initialFrame.size
        self.onOCR = onOCR
        self.onQR = onQR
        self.onSave = onSave
        self.onCloseCallback = onClose

        let panel = PinPanel(
            contentRect: initialFrame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isReleasedWhenClosed = false
        panel.level = .floating
        panel.isFloatingPanel = true
        panel.becomesKeyOnlyIfNeeded = false
        panel.hidesOnDeactivate = false
        panel.isMovableByWindowBackground = false
        panel.acceptsMouseMovedEvents = true
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

        let view = PinImageView(cgImage: cgImage, logicalSize: initialFrame.size)
        view.frame = CGRect(origin: .zero, size: initialFrame.size)
        view.autoresizingMask = [.width, .height]
        panel.contentView = view
        panel.initialFirstResponder = view
        self.imageView = view

        super.init(window: panel)
        panel.delegate = self

        view.onZoom = { [weak self] delta in
            self?.adjustZoom(delta: delta)
        }
        view.onMagnify = { [weak self] magnification in
            self?.adjustZoom(magnification: magnification)
        }
        view.onDragResize = { [weak self] edge, startFrame, dx, dy in
            self?.applyDragResize(edge: edge, startFrame: startFrame, dx: dx, dy: dy)
        }
        view.onAdjustOpacityDelta = { [weak self] delta in
            guard let win = self?.window else { return }
            let next = max(0.20, min(1.0, win.alphaValue + delta))
            win.alphaValue = next
        }
        view.onCopy = { [weak self] in
            self?.copyPinnedImage()
        }
        view.onClose = { [weak self] in
            self?.safeDismiss(notifyModule: true)
        }
        view.onOCR = { [weak self] in
            guard let self else { return }
            self.onOCR(self.cgImage)
        }
        view.onQR = { [weak self] in
            guard let self else { return }
            self.onQR(self.cgImage)
        }
        view.onSave = { [weak self] in
            guard let self else { return }
            self.onSave(self.cgImage)
        }
        view.onSetOpacity = { [weak self] alpha in
            self?.window?.alphaValue = alpha
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func snapshotForRestore() -> (image: CGImage, scaleFactor: CGFloat, frame: CGRect) {
        (cgImage, scaleFactor, window?.frame ?? CGRect(origin: .zero, size: baseSize))
    }

    func presentImmediatelyKey() {
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        window?.makeFirstResponder(imageView)
    }

    private func allowedScaleBounds(for screen: NSScreen?) -> (min: CGFloat, max: CGFloat) {
        let baseW = max(1.0, baseSize.width)
        let baseH = max(1.0, baseSize.height)
        let targetMin = max(48.0 / baseW, 48.0 / baseH)
        let minScale: CGFloat
        if targetMin <= 0.85 {
            minScale = targetMin
        } else {
            let maxDim = max(baseW, baseH)
            let minDim = min(baseW, baseH)
            minScale = min(1.0, max(48.0 / maxDim, 20.0 / minDim))
        }

        let screenSize = (screen ?? NSScreen.main)?.frame.size ?? CGSize(width: 1440, height: 900)
        let screenLimitScale = min((screenSize.width * 1.5) / baseW, (screenSize.height * 1.5) / baseH)
        let maxScale = max(6.0, screenLimitScale)
        return (minScale, maxScale)
    }

    private func applyCenteredScale(_ targetScale: CGFloat) {
        guard let window else { return }
        let limits = allowedScaleBounds(for: window.screen)
        let next = min(limits.max, max(limits.min, targetScale))
        guard abs(next - zoomScale) > 0.0005 else { return }
        zoomScale = next

        let newSize = CGSize(
            width: max(16.0, round(baseSize.width * zoomScale)),
            height: max(12.0, round(baseSize.height * zoomScale))
        )
        let oldFrame = window.frame
        let newOrigin = CGPoint(
            x: round(oldFrame.midX - newSize.width / 2),
            y: round(oldFrame.midY - newSize.height / 2)
        )
        window.setFrame(CGRect(origin: newOrigin, size: newSize), display: true, animate: false)
    }

    private func adjustZoom(delta: CGFloat) {
        applyCenteredScale(zoomScale + delta)
    }

    private func adjustZoom(magnification: CGFloat) {
        applyCenteredScale(zoomScale * (1.0 + magnification))
    }

    private func applyDragResize(edge: PinResizeEdge, startFrame: CGRect, dx: CGFloat, dy: CGFloat) {
        guard let window else { return }
        let baseW = max(1.0, baseSize.width)
        let baseH = max(1.0, baseSize.height)
        let startScale = startFrame.width / baseW

        let rawScale: CGFloat
        switch edge {
        case .right:
            rawScale = (startFrame.width + dx) / baseW
        case .left:
            rawScale = (startFrame.width - dx) / baseW
        case .top:
            rawScale = (startFrame.height + dy) / baseH
        case .bottom:
            rawScale = (startFrame.height - dy) / baseH
        case .topRight:
            let sw = (startFrame.width + dx) / baseW
            let sh = (startFrame.height + dy) / baseH
            rawScale = abs(sw - startScale) >= abs(sh - startScale) ? sw : sh
        case .topLeft:
            let sw = (startFrame.width - dx) / baseW
            let sh = (startFrame.height + dy) / baseH
            rawScale = abs(sw - startScale) >= abs(sh - startScale) ? sw : sh
        case .bottomRight:
            let sw = (startFrame.width + dx) / baseW
            let sh = (startFrame.height - dy) / baseH
            rawScale = abs(sw - startScale) >= abs(sh - startScale) ? sw : sh
        case .bottomLeft:
            let sw = (startFrame.width - dx) / baseW
            let sh = (startFrame.height - dy) / baseH
            rawScale = abs(sw - startScale) >= abs(sh - startScale) ? sw : sh
        }

        let limits = allowedScaleBounds(for: window.screen)
        let clampedScale = min(limits.max, max(limits.min, rawScale))
        zoomScale = clampedScale

        let newW = max(16.0, round(baseW * clampedScale))
        let newH = max(12.0, round(baseH * clampedScale))

        let newX: CGFloat
        switch edge {
        case .left, .topLeft, .bottomLeft:
            newX = startFrame.maxX - newW
        case .right, .topRight, .bottomRight:
            newX = startFrame.minX
        case .top, .bottom:
            newX = round(startFrame.midX - newW / 2)
        }

        let newY: CGFloat
        switch edge {
        case .bottom, .bottomLeft, .bottomRight:
            newY = startFrame.maxY - newH
        case .top, .topLeft, .topRight:
            newY = startFrame.minY
        case .left, .right:
            newY = round(startFrame.midY - newH / 2)
        }

        window.setFrame(CGRect(x: newX, y: newY, width: newW, height: newH), display: true, animate: false)
    }

    private func copyPinnedImage() {
        CaptureModule.copyCGImageToPasteboard(cgImage, scaleFactor: scaleFactor)
        NotificationCenter.default.post(
            name: .kkShowHUD,
            object: nil,
            userInfo: ["title": "已复制贴图"]
        )
    }

    private var isClosing: Bool = false

    func safeDismiss(notifyModule: Bool = true) {
        guard !isClosing else { return }
        isClosing = true
        let snap = snapshotForRestore()
        window?.orderOut(nil)
        NSCursor.arrow.set()
        DispatchQueue.main.async {
            self.window?.delegate = nil
            self.window?.contentView = nil
            self.close()
            if notifyModule {
                self.onCloseCallback(self.pinID, snap)
            }
        }
    }

    func windowWillClose(_ notification: Notification) {
        guard !isClosing else { return }
        isClosing = true
        let snap = snapshotForRestore()
        let win = window
        DispatchQueue.main.async { [weak self] in
            win?.delegate = nil
            win?.contentView = nil
            if let self {
                self.onCloseCallback(self.pinID, snap)
            }
        }
    }
}

private final class PinPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

private final class PinCloseButton: NSButton {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .pointingHand)
    }
}

private final class PinResizeCueView: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        let offsets: [CGFloat] = [4, 8, 12]
        for offset in offsets {
            let p1 = CGPoint(x: bounds.maxX - 2 - offset, y: 2)
            let p2 = CGPoint(x: bounds.maxX - 2, y: 2 + offset)

            let shadowPath = NSBezierPath()
            shadowPath.move(to: p1)
            shadowPath.line(to: p2)
            shadowPath.lineWidth = 2.0
            shadowPath.lineCapStyle = .round
            NSColor.black.withAlphaComponent(0.22).setStroke()
            shadowPath.stroke()

            let lightPath = NSBezierPath()
            lightPath.move(to: p1)
            lightPath.line(to: p2)
            lightPath.lineWidth = 1.0
            lightPath.lineCapStyle = .round
            NSColor.white.withAlphaComponent(0.55).setStroke()
            lightPath.stroke()
        }
    }
}

private final class PinImageView: NSView {
    private enum DragMode {
        case none
        case moving(startMouseScreen: CGPoint, startOrigin: CGPoint)
        case resizing(edge: PinResizeEdge, startMouseScreen: CGPoint, startFrame: CGRect)
    }

    private let nsImage: NSImage
    private let closeButton: PinCloseButton
    private let resizeCueView: PinResizeCueView
    private var trackingArea: NSTrackingArea?
    private var dragMode: DragMode = .none
    private var isHoverVisible: Bool = false
    private var isHoveringCloseButton: Bool = false

    var onZoom: ((CGFloat) -> Void)?
    var onMagnify: ((CGFloat) -> Void)?
    var onDragResize: ((PinResizeEdge, CGRect, CGFloat, CGFloat) -> Void)?
    var onAdjustOpacityDelta: ((CGFloat) -> Void)?
    var onCopy: (() -> Void)?
    var onClose: (() -> Void)?
    var onOCR: (() -> Void)?
    var onQR: (() -> Void)?
    var onSave: (() -> Void)?
    var onSetOpacity: ((CGFloat) -> Void)?

    init(cgImage: CGImage, logicalSize: CGSize) {
        self.nsImage = NSImage(cgImage: cgImage, size: logicalSize)

        let btn = PinCloseButton(frame: NSRect(
            x: logicalSize.width - 8 - 24,
            y: logicalSize.height - 8 - 24,
            width: 24,
            height: 24
        ))
        btn.title = ""
        btn.isBordered = false
        btn.bezelStyle = .recessed
        let symCfg = NSImage.SymbolConfiguration(pointSize: 10, weight: .bold)
        btn.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: "关闭贴图")?.withSymbolConfiguration(symCfg)
        btn.imagePosition = .imageOnly
        btn.contentTintColor = .white
        btn.wantsLayer = true
        btn.layer?.cornerRadius = 12
        btn.layer?.backgroundColor = NSColor(white: 0.08, alpha: 0.72).cgColor
        btn.layer?.borderWidth = 0.75
        btn.layer?.borderColor = NSColor.white.withAlphaComponent(0.25).cgColor
        btn.autoresizingMask = [.minXMargin, .minYMargin]
        btn.alphaValue = 0.0
        btn.toolTip = "关闭贴图 (ESC / 双击)"
        self.closeButton = btn

        let cue = PinResizeCueView(frame: NSRect(
            x: logicalSize.width - 16 - 3,
            y: 3,
            width: 16,
            height: 16
        ))
        cue.wantsLayer = true
        cue.autoresizingMask = [.minXMargin, .maxYMargin]
        cue.alphaValue = 0.0
        self.resizeCueView = cue

        super.init(frame: NSRect(origin: .zero, size: logicalSize))
        wantsLayer = true
        layer?.cornerRadius = 6
        layer?.masksToBounds = true
        layer?.borderWidth = 1
        layer?.borderColor = NSColor.black.withAlphaComponent(0.22).cgColor

        btn.target = self
        btn.action = #selector(handleClose)
        addSubview(cue)
        addSubview(btn)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let ta = trackingArea {
            removeTrackingArea(ta)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.activeAlways, .mouseEnteredAndExited, .mouseMoved, .cursorUpdate, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func draw(_ dirtyRect: NSRect) {
        NSGraphicsContext.current?.imageInterpolation = .high
        nsImage.draw(in: bounds, from: .zero, operation: .copy, fraction: 1.0)
    }

    private func hitTestResizeEdge(at pt: CGPoint) -> PinResizeEdge? {
        if closeButton.frame.insetBy(dx: -2, dy: -2).contains(pt) {
            return nil
        }

        let cornerHit: CGFloat = 12.0
        let edgeHit: CGFloat = 8.0
        let nearLeft = pt.x <= cornerHit
        let nearRight = pt.x >= bounds.width - cornerHit
        let nearBottom = pt.y <= cornerHit
        let nearTop = pt.y >= bounds.height - cornerHit

        if nearLeft && nearTop { return .topLeft }
        if nearRight && nearTop { return .topRight }
        if nearLeft && nearBottom { return .bottomLeft }
        if nearRight && nearBottom { return .bottomRight }

        if pt.x <= edgeHit { return .left }
        if pt.x >= bounds.width - edgeHit { return .right }
        if pt.y <= edgeHit { return .bottom }
        if pt.y >= bounds.height - edgeHit { return .top }
        return nil
    }

    private func cursor(for edge: PinResizeEdge) -> NSCursor {
        switch edge {
        case .left, .right:
            return .resizeLeftRight
        case .top, .bottom:
            return .resizeUpDown
        case .topLeft:
            if #available(macOS 15.0, *) {
                return .frameResize(position: .topLeft, directions: .all)
            }
            return .crosshair
        case .topRight:
            if #available(macOS 15.0, *) {
                return .frameResize(position: .topRight, directions: .all)
            }
            return .crosshair
        case .bottomLeft:
            if #available(macOS 15.0, *) {
                return .frameResize(position: .bottomLeft, directions: .all)
            }
            return .crosshair
        case .bottomRight:
            if #available(macOS 15.0, *) {
                return .frameResize(position: .bottomRight, directions: .all)
            }
            return .crosshair
        }
    }

    private func cursorForPoint(_ pt: CGPoint) -> NSCursor {
        switch dragMode {
        case .resizing(let edge, _, _):
            return cursor(for: edge)
        case .moving:
            return .closedHand
        case .none:
            break
        }
        if closeButton.frame.contains(pt) {
            return .pointingHand
        }
        if let edge = hitTestResizeEdge(at: pt) {
            return cursor(for: edge)
        }
        return .openHand
    }

    private func updateCursor(at pt: CGPoint) {
        cursorForPoint(pt).set()
    }

    private func setHoverOverlayVisible(_ visible: Bool) {
        guard isHoverVisible != visible else { return }
        isHoverVisible = visible
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.14
            ctx.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            closeButton.animator().alphaValue = visible ? 1.0 : 0.0
            resizeCueView.animator().alphaValue = visible ? 1.0 : 0.0
        }
    }

    private func setCloseButtonHovered(_ hovered: Bool) {
        guard isHoveringCloseButton != hovered else { return }
        isHoveringCloseButton = hovered
        closeButton.layer?.backgroundColor = hovered
            ? NSColor(srgbRed: 0.90, green: 0.24, blue: 0.24, alpha: 0.92).cgColor
            : NSColor(white: 0.08, alpha: 0.72).cgColor
    }

    override func mouseEntered(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        setHoverOverlayVisible(true)
        setCloseButtonHovered(closeButton.frame.contains(pt))
        updateCursor(at: pt)
    }

    override func mouseMoved(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        setHoverOverlayVisible(true)
        setCloseButtonHovered(closeButton.frame.contains(pt))
        updateCursor(at: pt)
    }

    override func mouseExited(with event: NSEvent) {
        if case .none = dragMode {
            setHoverOverlayVisible(false)
            setCloseButtonHovered(false)
            NSCursor.arrow.set()
        }
    }

    override func cursorUpdate(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        updateCursor(at: pt)
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeKey()
        window?.makeFirstResponder(self)
        let pt = convert(event.locationInWindow, from: nil)
        if event.clickCount == 2 {
            onClose?()
            return
        }
        guard let win = window else { return }
        if let edge = hitTestResizeEdge(at: pt) {
            dragMode = .resizing(edge: edge, startMouseScreen: NSEvent.mouseLocation, startFrame: win.frame)
            updateCursor(at: pt)
            return
        }
        dragMode = .moving(startMouseScreen: NSEvent.mouseLocation, startOrigin: win.frame.origin)
        updateCursor(at: pt)
    }

    override func mouseDragged(with event: NSEvent) {
        let currentScreen = NSEvent.mouseLocation
        switch dragMode {
        case .resizing(let edge, let startMouse, let startFrame):
            let dx = currentScreen.x - startMouse.x
            let dy = currentScreen.y - startMouse.y
            onDragResize?(edge, startFrame, dx, dy)
        case .moving(let startMouse, let startOrigin):
            let dx = currentScreen.x - startMouse.x
            let dy = currentScreen.y - startMouse.y
            window?.setFrameOrigin(CGPoint(
                x: round(startOrigin.x + dx),
                y: round(startOrigin.y + dy)
            ))
        case .none:
            break
        }
    }

    override func mouseUp(with event: NSEvent) {
        dragMode = .none
        let pt = convert(event.locationInWindow, from: nil)
        if bounds.contains(pt) {
            setHoverOverlayVisible(true)
            setCloseButtonHovered(closeButton.frame.contains(pt))
            updateCursor(at: pt)
        } else {
            setHoverOverlayVisible(false)
            setCloseButtonHovered(false)
            NSCursor.arrow.set()
        }
    }

    override func magnify(with event: NSEvent) {
        guard abs(event.magnification) > 0.0005 else { return }
        onMagnify?(event.magnification)
    }

    override func scrollWheel(with event: NSEvent) {
        let isCommand = event.modifierFlags.contains(.command)
        let delta: CGFloat
        if event.hasPreciseScrollingDeltas {
            delta = event.scrollingDeltaY * 0.004
        } else if abs(event.scrollingDeltaY) > 0.1 {
            delta = event.scrollingDeltaY > 0 ? 0.08 : -0.08
        } else {
            return
        }
        guard abs(delta) > 0.0005 else { return }
        if isCommand {
            onAdjustOpacityDelta?(delta)
        } else {
            onZoom?(delta)
        }
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if flags == .command, let ch = event.charactersIgnoringModifiers?.lowercased() {
            if ch == "c" {
                onCopy?()
                return true
            }
            if ch == "w" {
                onClose?()
                return true
            }
        }
        return super.performKeyEquivalent(with: event)
    }

    override func cancelOperation(_ sender: Any?) {
        onClose?()
    }

    @objc func copy(_ sender: Any?) {
        onCopy?()
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { // ESC
            onClose?()
            return
        }
        if event.modifierFlags.contains(.command), event.charactersIgnoringModifiers?.lowercased() == "c" {
            onCopy?()
            return
        }
        super.keyDown(with: event)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = NSMenu(title: "贴图操作")

        let copyItem = NSMenuItem(title: "复制图片 (⌘C)", action: #selector(handleCopy), keyEquivalent: "")
        copyItem.target = self
        menu.addItem(copyItem)

        let ocrItem = NSMenuItem(title: "识别文字 (OCR)", action: #selector(handleOCR), keyEquivalent: "")
        ocrItem.target = self
        menu.addItem(ocrItem)

        let qrItem = NSMenuItem(title: "识别二维码", action: #selector(handleQR), keyEquivalent: "")
        qrItem.target = self
        menu.addItem(qrItem)

        menu.addItem(.separator())

        let opacityItem = NSMenuItem(title: "透明度（⌘ + 滚轮微调）", action: nil, keyEquivalent: "")
        let opacityMenu = NSMenu(title: "透明度")
        for (title, val) in [("100%", 100), ("75%", 75), ("50%", 50), ("30%", 30)] {
            let item = NSMenuItem(title: title, action: #selector(handleOpacity(_:)), keyEquivalent: "")
            item.target = self
            item.tag = val
            opacityMenu.addItem(item)
        }
        opacityItem.submenu = opacityMenu
        menu.addItem(opacityItem)

        let saveItem = NSMenuItem(title: "保存图片…", action: #selector(handleSave), keyEquivalent: "")
        saveItem.target = self
        menu.addItem(saveItem)

        menu.addItem(.separator())

        let closeItem = NSMenuItem(title: "关闭贴图 (ESC)", action: #selector(handleClose), keyEquivalent: "")
        closeItem.target = self
        menu.addItem(closeItem)

        return menu
    }

    @objc private func handleCopy() { onCopy?() }
    @objc private func handleOCR() { onOCR?() }
    @objc private func handleQR() { onQR?() }
    @objc private func handleSave() { onSave?() }
    @objc private func handleClose() { onClose?() }
    @objc private func handleOpacity(_ sender: NSMenuItem) {
        onSetOpacity?(CGFloat(sender.tag) / 100.0)
    }
}
