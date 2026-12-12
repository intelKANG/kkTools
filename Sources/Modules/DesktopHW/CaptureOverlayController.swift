import AppKit
import CoreGraphics
import CoreImage
import Foundation
import ScreenCaptureKit

// MARK: - CaptureOverlayOutcome

public enum CaptureOverlayOutcome {
    case cancelled
    case copiedColor(String)
    case completed(
        image: CGImage,
        scaleFactor: CGFloat,
        screenRect: CGRect,
        action: CaptureOverlayCompletionAction
    )
}

public enum CaptureOverlayCompletionAction {
    case copyAndClose
    case copyAndKeep
    case saveDefault
    case saveAs
    case pin
    case ocr
    case qr
    case ocrOrQR
    case airDrop
}

// MARK: - Multi-Monitor Fullscreen In-Place Capture Coordinator

@MainActor
final class CaptureOverlayCoordinator: NSObject {
    private let mode: CaptureOverlayMode
    private let config: CaptureConfig
    private let onMosaicStyleChanged: ((CaptureMosaicStyle) -> Void)?
    private let onComplete: (CaptureOverlayOutcome) -> Void

    private var screenSessions: [ScreenSession] = []
    private var activeSessionIndex: Int?
    private var isDismissed: Bool = false

    private struct ScreenSession {
        let screen: NSScreen
        let scaleFactor: CGFloat
        let cgImage: CGImage
        let panel: CaptureOverlayPanel
        let canvas: CaptureOverlayCanvasView
    }

    init(
        mode: CaptureOverlayMode,
        config: CaptureConfig,
        onMosaicStyleChanged: ((CaptureMosaicStyle) -> Void)? = nil,
        onComplete: @escaping (CaptureOverlayOutcome) -> Void
    ) {
        self.mode = mode
        self.config = config
        self.onMosaicStyleChanged = onMosaicStyleChanged
        self.onComplete = onComplete
        super.init()
    }

    func startCapture() async {
        guard !isDismissed else { return }

        let allScreens = NSScreen.screens
        guard !allScreens.isEmpty else {
            finish(.cancelled)
            return
        }

        // Capture visible window rectangles BEFORE presenting our overlay windows
        let globalWindowRects = Self.captureOnScreenWindowRects()

        // Capture frozen native-Retina CGImage for every display via ScreenCaptureKit
        let capturedDisplays = await Self.captureAllDisplays(
            screens: allScreens,
            showsCursor: config.captureCursor
        )

        guard !isDismissed else { return }
        guard !capturedDisplays.isEmpty else {
            finish(.cancelled)
            return
        }

        let mouseLoc = NSEvent.mouseLocation
        var sessions: [ScreenSession] = []

        for (index, entry) in capturedDisplays.enumerated() {
            let screen = entry.screen
            let localWindows = Self.windowRectsLocal(to: screen, from: globalWindowRects)

            let panel = CaptureOverlayPanel(
                contentRect: screen.frame,
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            panel.animationBehavior = .none
            panel.isReleasedWhenClosed = false
            panel.level = .screenSaver
            panel.setFrame(screen.frame, display: false)
            panel.isOpaque = true
            panel.backgroundColor = .black
            panel.hasShadow = false
            panel.hidesOnDeactivate = false
            panel.isMovable = false
            panel.isMovableByWindowBackground = false
            panel.ignoresMouseEvents = false
            panel.acceptsMouseMovedEvents = true
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]

            let canvas = CaptureOverlayCanvasView(
                frame: NSRect(origin: .zero, size: screen.frame.size),
                screen: screen,
                cgImage: entry.cgImage,
                scaleFactor: entry.scaleFactor,
                windowRects: localWindows,
                mode: mode,
                config: config
            )
            canvas.autoresizingMask = [.width, .height]
            panel.contentView = canvas
            canvas.frame = NSRect(origin: .zero, size: screen.frame.size)
            panel.initialFirstResponder = canvas

            canvas.onBecameActiveScreen = { [weak self] in
                self?.activateScreen(at: index)
            }
            canvas.onCancel = { [weak self] in
                self?.finish(.cancelled)
            }
            canvas.onCopiedColor = { [weak self] hex in
                self?.finish(.copiedColor(hex))
            }
            canvas.onMosaicStyleChanged = { [weak self] style in
                guard let self else { return }
                for session in self.screenSessions {
                    session.canvas.syncMosaicStyle(style)
                }
                self.onMosaicStyleChanged?(style)
            }
            canvas.onAction = { [weak self] image, scale, screenRect, action in
                guard let self else { return }
                if case .copyAndKeep = action {
                    // Copy immediately to pasteboard and show HUD without dismissing overlay
                    self.onComplete(.completed(image: image, scaleFactor: scale, screenRect: screenRect, action: .copyAndKeep))
                    return
                }
                self.finish(.completed(image: image, scaleFactor: scale, screenRect: screenRect, action: action))
            }

            sessions.append(ScreenSession(
                screen: screen,
                scaleFactor: entry.scaleFactor,
                cgImage: entry.cgImage,
                panel: panel,
                canvas: canvas
            ))
        }

        self.screenSessions = sessions

        NSApp.activate(ignoringOtherApps: true)
        var initialIdx = 0
        for (idx, session) in sessions.enumerated() {
            if NSMouseInRect(mouseLoc, session.screen.frame, false) {
                initialIdx = idx
                let localPoint = CGPoint(
                    x: mouseLoc.x - session.screen.frame.minX,
                    y: mouseLoc.y - session.screen.frame.minY
                )
                session.canvas.seedInitialMouseLocation(localPoint)
            }
            session.panel.display()
            session.panel.orderFrontRegardless()
        }
        activateScreen(at: initialIdx)
    }

    private func activateScreen(at index: Int) {
        guard screenSessions.indices.contains(index) else { return }
        if activeSessionIndex == index { return }
        // Clear idle hover/selection on other screens when switching display before locking a selection
        for (idx, session) in screenSessions.enumerated() where idx != index {
            if !session.canvas.hasLockedSelection {
                session.canvas.clearHoverState()
            }
        }
        activeSessionIndex = index
        let target = screenSessions[index]
        target.panel.makeKeyAndOrderFront(nil)
        target.panel.makeFirstResponder(target.canvas)
    }

    func dismiss() {
        guard !isDismissed else { return }
        isDismissed = true
        let sessions = screenSessions
        screenSessions.removeAll()
        activeSessionIndex = nil
        for session in sessions {
            session.canvas.teardown()
            session.panel.orderOut(nil)
            let panel = session.panel
            DispatchQueue.main.async {
                panel.contentView = nil
                panel.close()
            }
        }
        NSCursor.arrow.set()
    }

    private func finish(_ outcome: CaptureOverlayOutcome) {
        guard !isDismissed else { return }
        dismiss()
        onComplete(outcome)
    }

    // MARK: - Multi-Display ScreenCaptureKit Snapshot

    private struct CapturedDisplay {
        let screen: NSScreen
        let cgImage: CGImage
        let scaleFactor: CGFloat
    }

    private static func captureAllDisplays(
        screens: [NSScreen],
        showsCursor: Bool
    ) async -> [CapturedDisplay] {
        guard let shareable = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true) else {
            return []
        }

        var displayByID: [CGDirectDisplayID: SCDisplay] = [:]
        for d in shareable.displays {
            displayByID[d.displayID] = d
        }

        var results: [(Int, CapturedDisplay)] = []
        await withTaskGroup(of: (Int, CapturedDisplay)?.self) { group in
            for (idx, screen) in screens.enumerated() {
                guard let screenNum = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value,
                      let scDisplay = displayByID[screenNum] else {
                    continue
                }
                let scale = max(1.0, screen.backingScaleFactor)
                let pxW = max(1, Int(round(screen.frame.width * scale)))
                let pxH = max(1, Int(round(screen.frame.height * scale)))

                group.addTask {
                    let filter = SCContentFilter(display: scDisplay, excludingWindows: [])
                    let cfg = SCStreamConfiguration()
                    cfg.width = pxW
                    cfg.height = pxH
                    cfg.showsCursor = showsCursor
                    cfg.scalesToFit = true
                    cfg.captureResolution = .best
                    guard let img = try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: cfg) else {
                        return nil
                    }
                    return (idx, CapturedDisplay(screen: screen, cgImage: img, scaleFactor: scale))
                }
            }
            for await item in group {
                if let item { results.append(item) }
            }
        }

        return results.sorted { $0.0 < $1.0 }.map(\.1)
    }

    /// Reads visible layer-0 window frames in AppKit global bottom-left coordinates (front-to-back order).
    private static func captureOnScreenWindowRects() -> [CGRect] {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]],
              let primaryHeight = NSScreen.screens.first?.frame.height else {
            return []
        }
        var out: [CGRect] = []
        for info in list {
            guard let layer = info[kCGWindowLayer as String] as? Int, layer == 0,
                  let alpha = info[kCGWindowAlpha as String] as? Double, alpha > 0.01,
                  let b = info[kCGWindowBounds as String] as? [String: Any],
                  let cgX = b["X"] as? Double,
                  let cgY = b["Y"] as? Double,
                  let w = b["Width"] as? Double,
                  let h = b["Height"] as? Double,
                  w >= 48, h >= 40 else {
                continue
            }
            // Convert Quartz global (top-left of primary screen) to AppKit global (bottom-left of primary screen)
            let appKitY = Double(primaryHeight) - cgY - h
            out.append(CGRect(x: cgX, y: appKitY, width: w, height: h))
        }
        return out
    }

    private static func windowRectsLocal(to screen: NSScreen, from globalRects: [CGRect]) -> [CGRect] {
        let sf = screen.frame
        var local: [CGRect] = []
        for r in globalRects {
            let inter = r.intersection(sf)
            if !inter.isNull && inter.width >= 40 && inter.height >= 36 {
                local.append(CGRect(
                    x: inter.minX - sf.minX,
                    y: inter.minY - sf.minY,
                    width: inter.width,
                    height: inter.height
                ))
            }
        }
        return local
    }
}

// MARK: - Overlay Panel

private final class CaptureOverlayPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }
}

private final class ToolbarContainerView: NSView {
    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .arrow)
    }
}

// MARK: - Fullscreen Interactive Selection, Annotation & Liquid Glass Toolbar Canvas

@MainActor
private final class CaptureOverlayCanvasView: NSView, NSTextFieldDelegate {
    private enum InteractionState {
        case idle
        case draggingNewSelection(anchor: CGPoint)
        case resizing(handle: ResizeHandle, opposite: CGPoint, initialRect: CGRect)
        case movingSelection(startMouse: CGPoint, initialRect: CGRect)
        case drawingAnnotation
    }

    private enum ResizeHandle: CaseIterable {
        case topLeft, topCenter, topRight
        case middleLeft, middleRight
        case bottomLeft, bottomCenter, bottomRight
    }

    private let screen: NSScreen
    private let cgImage: CGImage
    private let nsImage: NSImage
    private let scaleFactor: CGFloat
    private let windowRects: [CGRect]
    private let mode: CaptureOverlayMode
    private let config: CaptureConfig

    private var trackingArea: NSTrackingArea?
    private var hoverPoint: CGPoint?
    private var hoveredWindowRect: CGRect?

    private var selectionRect: CGRect?
    private var interaction: InteractionState = .idle

    // Live style & parameter state
    private var activeTool: CaptureAnnotationTool = .none
    private var selectedColorHex: String = "#EF4444"
    private var selectedLineWidth: CGFloat = 3.0
    private var selectedMosaicStyle: CaptureMosaicStyle
    private var cornerRadius: CGFloat
    private var addBorder1px: Bool

    // Annotation stacks (Undo + Redo!)
    private var annotations: [CaptureAnnotation] = []
    private var redoStack: [CaptureAnnotation] = []
    private var draftAnnotation: CaptureAnnotation?
    private var nextNumberIndex: Int = 1
    private var mosaicPreviewCache: [String: NSImage] = [:]

    // Inline text editor
    private var inlineTextField: NSTextField?
    private var inlineTextAnchorNorm: CGPoint?

    // Two-row Floating Liquid Glass Toolbar
    private let toolbarWrapper = ToolbarContainerView(frame: .zero)
    private var mainBarGlassView: NSView?
    private var auxBarGlassView: NSView?
    private var styleBarGlassView: NSView?
    private var mosaicStyleBarGlassView: NSView?

    private var toolButtons: [CaptureAnnotationTool: NSButton] = [:]
    private var undoButton: NSButton?
    private var redoButton: NSButton?
    private var moreMenuButton: NSButton?
    private var dimensionLabel = NSTextField(labelWithString: "")
    private var borderToggleButton: NSButton?
    private var cornerSlider: NSSlider?
    private var colorSwatchButtons: [String: NSButton] = [:]
    private var widthDotButtons: [CGFloat: NSButton] = [:]
    private var mosaicStyleButtons: [CaptureMosaicStyle: NSButton] = [:]
    private var mosaicWidthDotButtons: [CGFloat: NSButton] = [:]

    private var userDraggedToolbarOffset: CGPoint?
    private var toolbarDragStartMouse: CGPoint?
    private var toolbarDragStartOrigin: CGPoint?

    var hasLockedSelection: Bool { selectionRect != nil }

    var onBecameActiveScreen: (() -> Void)?
    var onCancel: (() -> Void)?
    var onCopiedColor: ((String) -> Void)?
    var onMosaicStyleChanged: ((CaptureMosaicStyle) -> Void)?
    var onAction: ((CGImage, CGFloat, CGRect, CaptureOverlayCompletionAction) -> Void)?

    init(
        frame: NSRect,
        screen: NSScreen,
        cgImage: CGImage,
        scaleFactor: CGFloat,
        windowRects: [CGRect],
        mode: CaptureOverlayMode,
        config: CaptureConfig
    ) {
        self.screen = screen
        self.cgImage = cgImage
        self.scaleFactor = max(1.0, scaleFactor)
        self.nsImage = NSImage(cgImage: cgImage, size: frame.size)
        self.windowRects = windowRects
        self.mode = mode
        self.config = config
        self.selectedMosaicStyle = config.defaultMosaicStyle
        self.cornerRadius = config.defaultCornerRadius
        self.addBorder1px = config.addBorder1px
        super.init(frame: frame)
        wantsLayer = true
        buildFloatingToolbars()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    func teardown() {
        commitInlineTextIfNeeded()
        if let ta = trackingArea {
            removeTrackingArea(ta)
            trackingArea = nil
        }
        mosaicPreviewCache.removeAll()
        NSCursor.arrow.set()
    }

    func seedInitialMouseLocation(_ pt: CGPoint) {
        guard selectionRect == nil else { return }
        let clamped = clampToBounds(pt)
        hoverPoint = clamped
        hoveredWindowRect = windowRects.first(where: { $0.contains(clamped) })
        needsDisplay = true
    }

    func syncMosaicStyle(_ style: CaptureMosaicStyle) {
        guard selectedMosaicStyle != style else { return }
        selectedMosaicStyle = style
        refreshToolbarStyles()
    }

    func clearHoverState() {
        hoverPoint = nil
        hoveredWindowRect = nil
        needsDisplay = true
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let ta = trackingArea {
            removeTrackingArea(ta)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.activeAlways, .mouseMoved, .mouseEnteredAndExited, .cursorUpdate, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    // MARK: - Two-Row Dark Liquid Glass Floating Toolbar (Reference `08_ref_photo_IMG_7833.jpg`)

    private func buildFloatingToolbars() {
        toolbarWrapper.isHidden = true
        toolbarWrapper.wantsLayer = true
        addSubview(toolbarWrapper)

        // Row 1: Primary Tools & Actions Bar
        let mainContent = NSStackView()
        mainContent.orientation = .horizontal
        mainContent.alignment = .centerY
        mainContent.spacing = 2
        mainContent.edgeInsets = NSEdgeInsets(top: 4, left: 6, bottom: 4, right: 6)

        for item in CaptureToolbarItemID.annotationItems where config.placement(for: item) == .toolbar {
            if let tool = item.annotationTool {
                let tooltip = tool.defaultKeyHint.isEmpty ? tool.displayTitle : "\(tool.displayTitle) (\(tool.defaultKeyHint))"
                let btn: NSButton
                if tool == .text {
                    // Use crisp non-localized "T" glyph (SF Symbol `textformat` localizes to "格式" on zh-CN macOS)
                    btn = makeTextGlyphButton(
                        glyph: "T",
                        tooltip: tooltip,
                        action: #selector(handleToolButtonClick(_:))
                    )
                } else {
                    btn = makeIconButton(
                        symbol: tool.symbolName,
                        tooltip: tooltip,
                        action: #selector(handleToolButtonClick(_:))
                    )
                }
                btn.identifier = NSUserInterfaceItemIdentifier(tool.rawValue)
                toolButtons[tool] = btn
                mainContent.addArrangedSubview(btn)
            }
        }

        mainContent.addArrangedSubview(makeToolbarSeparator())

        // Action buttons configured for `.toolbar`
        for item in CaptureToolbarItemID.actionItems where config.placement(for: item) == .toolbar {
            let btn = makeIconButton(
                symbol: item.symbolName,
                tooltip: item.shortcutHint.isEmpty ? item.displayTitle : "\(item.displayTitle) (\(item.shortcutHint))",
                action: #selector(handleToolbarActionClick(_:))
            )
            btn.identifier = NSUserInterfaceItemIdentifier(item.rawValue)
            if item == .undo { undoButton = btn; btn.isEnabled = false }
            if item == .redo { redoButton = btn; btn.isEnabled = false }
            mainContent.addArrangedSubview(btn)
        }

        // More (`···`) overflow menu button
        let moreBtn = makeIconButton(
            symbol: "ellipsis",
            tooltip: "更多工具与操作",
            action: #selector(handleMoreMenuClick(_:))
        )
        moreMenuButton = moreBtn
        mainContent.addArrangedSubview(moreBtn)

        mainContent.addArrangedSubview(makeToolbarSeparator())

        // Red Cancel (`✕`)
        let cancelBtn = makeIconButton(
            symbol: "xmark",
            tooltip: config.rightClickToCancel ? "取消 (ESC / 右键)" : "取消 (ESC)",
            tint: NSColor(srgbRed: 1.0, green: 0.34, blue: 0.34, alpha: 1.0),
            action: #selector(handleCancelClick)
        )
        mainContent.addArrangedSubview(cancelBtn)

        // White Complete (`✓`)
        let doneBtn = makeIconButton(
            symbol: "checkmark",
            tooltip: "完成：\(config.finishAction.displayTitle) (回车)",
            tint: NSColor.white,
            action: #selector(handleFinishClick)
        )
        mainContent.addArrangedSubview(doneBtn)

        // Right-end drag grip (`⋮⋮`)
        let grip = ToolbarDragGripView(frame: NSRect(x: 0, y: 0, width: 16, height: 28))
        grip.translatesAutoresizingMaskIntoConstraints = false
        grip.widthAnchor.constraint(equalToConstant: 16).isActive = true
        grip.heightAnchor.constraint(equalToConstant: 28).isActive = true
        grip.toolTip = "拖动工具栏位置"
        grip.onDragBegan = { [weak self] mouse in
            guard let self else { return }
            self.toolbarDragStartMouse = mouse
            self.toolbarDragStartOrigin = self.toolbarWrapper.frame.origin
        }
        grip.onDragChanged = { [weak self] mouse in
            guard let self,
                  let startMouse = self.toolbarDragStartMouse,
                  let startOrigin = self.toolbarDragStartOrigin else { return }
            let rawX = startOrigin.x + (mouse.x - startMouse.x)
            let rawY = startOrigin.y + (mouse.y - startMouse.y)
            let clampedX = max(8, min(self.bounds.width - self.toolbarWrapper.frame.width - 8, rawX))
            let clampedY = max(8, min(self.bounds.height - self.toolbarWrapper.frame.height - 8, rawY))
            self.toolbarWrapper.setFrameOrigin(CGPoint(x: round(clampedX), y: round(clampedY)))
            self.userDraggedToolbarOffset = self.toolbarWrapper.frame.origin
        }
        mainContent.addArrangedSubview(grip)

        mainContent.layoutSubtreeIfNeeded()
        let mainSize = mainContent.fittingSize
        let mainTargetSize = NSSize(width: max(220, ceil(mainSize.width) + 2), height: 36)
        mainContent.frame = NSRect(origin: .zero, size: mainTargetSize)
        let mainGlass = makeDarkGlassContainer(content: mainContent, size: mainTargetSize, cornerRadius: 10)
        self.mainBarGlassView = mainGlass
        toolbarWrapper.addSubview(mainGlass)

        // Row 2: Auxiliary Parameter Pill Bar (Dimensions + 1px Border + Corner Radius Slider)
        let auxContent = NSStackView()
        auxContent.orientation = .horizontal
        auxContent.alignment = .centerY
        auxContent.spacing = 8
        auxContent.edgeInsets = NSEdgeInsets(top: 4, left: 10, bottom: 4, right: 10)

        let winIcon = NSImageView(image: NSImage(systemSymbolName: "macwindow", accessibilityDescription: "尺寸") ?? NSImage())
        winIcon.contentTintColor = NSColor.white.withAlphaComponent(0.75)
        winIcon.translatesAutoresizingMaskIntoConstraints = false
        winIcon.widthAnchor.constraint(equalToConstant: 13).isActive = true
        winIcon.heightAnchor.constraint(equalToConstant: 13).isActive = true

        dimensionLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .medium)
        dimensionLabel.textColor = NSColor.white.withAlphaComponent(0.92)
        dimensionLabel.stringValue = "1920 × 1080"
        dimensionLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        dimensionLabel.translatesAutoresizingMaskIntoConstraints = false
        dimensionLabel.widthAnchor.constraint(greaterThanOrEqualToConstant: 78).isActive = true

        let dimStack = NSStackView(views: [winIcon, dimensionLabel])
        dimStack.orientation = .horizontal
        dimStack.spacing = 5
        auxContent.addArrangedSubview(dimStack)
        auxContent.addArrangedSubview(makeToolbarSeparator(height: 14))

        let borderBtn = NSButton(title: "边框", target: self, action: #selector(handleToggleBorderClick))
        borderBtn.bezelStyle = .recessed
        borderBtn.isBordered = false
        borderBtn.font = NSFont.systemFont(ofSize: 11, weight: .medium)
        borderBtn.image = NSImage(systemSymbolName: "square", accessibilityDescription: "边框")
        borderBtn.imagePosition = .imageLeading
        borderBtn.contentTintColor = .white
        borderBtn.wantsLayer = true
        borderBtn.layer?.cornerRadius = 6
        borderBtn.translatesAutoresizingMaskIntoConstraints = false
        borderBtn.heightAnchor.constraint(equalToConstant: 22).isActive = true
        borderBtn.widthAnchor.constraint(equalToConstant: 56).isActive = true
        borderBtn.toolTip = "切换 1px 描边边框"
        borderToggleButton = borderBtn
        auxContent.addArrangedSubview(borderBtn)

        auxContent.addArrangedSubview(makeToolbarSeparator(height: 14))

        let cornerIcon = NSImageView(image: NSImage(systemSymbolName: "viewfinder", accessibilityDescription: "圆角") ?? NSImage())
        cornerIcon.contentTintColor = NSColor.white.withAlphaComponent(0.75)
        cornerIcon.translatesAutoresizingMaskIntoConstraints = false
        cornerIcon.widthAnchor.constraint(equalToConstant: 12).isActive = true
        cornerIcon.heightAnchor.constraint(equalToConstant: 12).isActive = true

        let slider = NSSlider(value: Double(cornerRadius), minValue: 0, maxValue: 24, target: self, action: #selector(handleCornerSliderChanged(_:)))
        slider.controlSize = .mini
        slider.isContinuous = true
        slider.translatesAutoresizingMaskIntoConstraints = false
        slider.widthAnchor.constraint(equalToConstant: 76).isActive = true
        slider.toolTip = "拖动调节截图圆角半径 (0–24 pt)"
        cornerSlider = slider

        let cornerStack = NSStackView(views: [cornerIcon, slider])
        cornerStack.orientation = .horizontal
        cornerStack.spacing = 5
        auxContent.addArrangedSubview(cornerStack)

        auxContent.layoutSubtreeIfNeeded()
        let auxSize = auxContent.fittingSize
        let auxTargetSize = NSSize(width: max(284, ceil(auxSize.width) + 8), height: 30)
        auxContent.frame = NSRect(origin: .zero, size: auxTargetSize)
        let auxGlass = makeDarkGlassContainer(content: auxContent, size: auxTargetSize, cornerRadius: 9)
        self.auxBarGlassView = auxGlass
        toolbarWrapper.addSubview(auxGlass)

        // Row 2 Right (Contextual Style Bar — visible when an annotation tool is active)
        let styleContent = NSStackView()
        styleContent.orientation = .horizontal
        styleContent.alignment = .centerY
        styleContent.spacing = 6
        styleContent.edgeInsets = NSEdgeInsets(top: 4, left: 10, bottom: 4, right: 10)

        for width in CaptureAnnotation.strokeWidths {
            let dotBtn = makeWidthDotButton(lineWidth: width)
            widthDotButtons[width] = dotBtn
            styleContent.addArrangedSubview(dotBtn)
        }
        styleContent.addArrangedSubview(makeToolbarSeparator(height: 14))
        for hex in CaptureAnnotation.paletteHexes {
            let swatchBtn = makeColorSwatchButton(hex: hex)
            colorSwatchButtons[hex] = swatchBtn
            styleContent.addArrangedSubview(swatchBtn)
        }

        styleContent.layoutSubtreeIfNeeded()
        let styleSize = styleContent.fittingSize
        let styleTargetSize = NSSize(width: max(196, ceil(styleSize.width) + 4), height: 30)
        styleContent.frame = NSRect(origin: .zero, size: styleTargetSize)
        let styleGlass = makeDarkGlassContainer(content: styleContent, size: styleTargetSize, cornerRadius: 9)
        styleGlass.isHidden = true
        self.styleBarGlassView = styleGlass
        toolbarWrapper.addSubview(styleGlass)

        // Row 2 Right (Contextual Mosaic Style Bar — visible when `.mosaic` tool is active)
        let mosaicContent = NSStackView()
        mosaicContent.orientation = .horizontal
        mosaicContent.alignment = .centerY
        mosaicContent.spacing = 6
        mosaicContent.edgeInsets = NSEdgeInsets(top: 4, left: 8, bottom: 4, right: 8)

        for style in CaptureMosaicStyle.allCases {
            let btn = makeMosaicStyleButton(style: style)
            mosaicStyleButtons[style] = btn
            mosaicContent.addArrangedSubview(btn)
        }
        mosaicContent.addArrangedSubview(makeToolbarSeparator(height: 14))
        for width in CaptureAnnotation.strokeWidths {
            let dotBtn = makeWidthDotButton(
                lineWidth: width,
                tooltip: width <= 2.1 ? "弱" : (width <= 3.5 ? "中" : "强")
            )
            mosaicWidthDotButtons[width] = dotBtn
            mosaicContent.addArrangedSubview(dotBtn)
        }

        mosaicContent.layoutSubtreeIfNeeded()
        let mosaicSize = mosaicContent.fittingSize
        let mosaicTargetSize = NSSize(width: max(214, ceil(mosaicSize.width) + 8), height: 30)
        mosaicContent.frame = NSRect(origin: .zero, size: mosaicTargetSize)
        let mosaicGlass = makeDarkGlassContainer(content: mosaicContent, size: mosaicTargetSize, cornerRadius: 9)
        mosaicGlass.isHidden = true
        self.mosaicStyleBarGlassView = mosaicGlass
        toolbarWrapper.addSubview(mosaicGlass)

        layoutToolbarSubbars()
        refreshToolbarStyles()
    }

    private func makeDarkGlassContainer(content: NSView, size: NSSize, cornerRadius: CGFloat) -> NSView {
        let host = KKAppKitGlassHost.makeGlassView(
            contentView: content,
            cornerRadius: cornerRadius,
            style: .regular,
            isInteractive: false,
            tintColor: NSColor(white: 0.11, alpha: 0.72),
            fallbackMaterial: .hudWindow
        )
        host.appearance = NSAppearance(named: .darkAqua)
        host.frame = NSRect(origin: .zero, size: size)
        content.frame = host.bounds
        host.wantsLayer = true
        host.layer?.backgroundColor = NSColor(white: 0.10, alpha: 0.58).cgColor
        host.layer?.borderWidth = 0.75
        host.layer?.borderColor = NSColor.white.withAlphaComponent(0.18).cgColor
        return host
    }

    private func makeTextGlyphButton(
        glyph: String,
        tooltip: String,
        action: Selector
    ) -> NSButton {
        let btn = NSButton(title: "", target: self, action: action)
        btn.bezelStyle = .recessed
        btn.isBordered = false
        btn.attributedTitle = NSAttributedString(
            string: glyph,
            attributes: [
                .font: NSFont.systemFont(ofSize: 14, weight: .semibold),
                .foregroundColor: NSColor.white
            ]
        )
        btn.toolTip = tooltip
        btn.wantsLayer = true
        btn.layer?.cornerRadius = 6
        btn.translatesAutoresizingMaskIntoConstraints = false
        btn.widthAnchor.constraint(equalToConstant: 28).isActive = true
        btn.heightAnchor.constraint(equalToConstant: 28).isActive = true
        return btn
    }

    private func makeIconButton(
        symbol: String,
        tooltip: String,
        tint: NSColor = .white,
        action: Selector
    ) -> NSButton {
        let btn = NSButton(title: "", target: self, action: action)
        btn.bezelStyle = .recessed
        btn.isBordered = false
        let cfg = NSImage.SymbolConfiguration(pointSize: 13, weight: .medium)
        btn.image = NSImage(systemSymbolName: symbol, accessibilityDescription: tooltip)?.withSymbolConfiguration(cfg)
        btn.imagePosition = .imageOnly
        btn.contentTintColor = tint
        btn.toolTip = tooltip
        btn.wantsLayer = true
        btn.layer?.cornerRadius = 6
        btn.translatesAutoresizingMaskIntoConstraints = false
        btn.widthAnchor.constraint(equalToConstant: 28).isActive = true
        btn.heightAnchor.constraint(equalToConstant: 28).isActive = true
        return btn
    }

    private func makeToolbarSeparator(height: CGFloat = 18) -> NSView {
        let sep = NSView(frame: NSRect(x: 0, y: 0, width: 1, height: height))
        sep.wantsLayer = true
        sep.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.18).cgColor
        sep.translatesAutoresizingMaskIntoConstraints = false
        sep.widthAnchor.constraint(equalToConstant: 1).isActive = true
        sep.heightAnchor.constraint(equalToConstant: height).isActive = true
        return sep
    }

    private func makeColorSwatchButton(hex: String) -> NSButton {
        let btn = NSButton(title: "", target: self, action: #selector(handleColorSwatchClick(_:)))
        btn.isBordered = false
        btn.identifier = NSUserInterfaceItemIdentifier(hex)
        btn.wantsLayer = true
        btn.layer?.cornerRadius = 7
        btn.layer?.backgroundColor = CaptureRenderer.cgColor(fromHex: hex)
        btn.translatesAutoresizingMaskIntoConstraints = false
        btn.widthAnchor.constraint(equalToConstant: 14).isActive = true
        btn.heightAnchor.constraint(equalToConstant: 14).isActive = true
        btn.toolTip = hex
        return btn
    }

    private func makeMosaicStyleButton(style: CaptureMosaicStyle) -> NSButton {
        let btn = NSButton(title: "", target: self, action: #selector(handleMosaicStyleClick(_:)))
        btn.bezelStyle = .recessed
        btn.isBordered = false
        btn.identifier = NSUserInterfaceItemIdentifier(style.rawValue)
        btn.attributedTitle = NSAttributedString(
            string: style.displayTitle,
            attributes: [
                .font: NSFont.systemFont(ofSize: 11, weight: .medium),
                .foregroundColor: NSColor.white
            ]
        )
        let cfg = NSImage.SymbolConfiguration(pointSize: 11, weight: .medium)
        btn.image = NSImage(systemSymbolName: style.symbolName, accessibilityDescription: style.fullTitle)?.withSymbolConfiguration(cfg)
        btn.imagePosition = .imageLeading
        btn.contentTintColor = .white
        btn.wantsLayer = true
        btn.layer?.cornerRadius = 6
        btn.translatesAutoresizingMaskIntoConstraints = false
        btn.heightAnchor.constraint(equalToConstant: 22).isActive = true
        btn.widthAnchor.constraint(equalToConstant: 58).isActive = true
        btn.toolTip = style.fullTitle
        return btn
    }

    private func makeWidthDotButton(lineWidth: CGFloat, tooltip: String? = nil) -> NSButton {
        let btn = NSButton(title: "", target: self, action: #selector(handleWidthDotClick(_:)))
        btn.isBordered = false
        btn.tag = Int(round(lineWidth * 10))
        btn.wantsLayer = true
        btn.layer?.cornerRadius = 10
        let dotSize: CGFloat = lineWidth <= 2.1 ? 4.5 : (lineWidth <= 3.5 ? 8.0 : 11.5)
        let dot = NSView(frame: NSRect(x: (20 - dotSize) / 2, y: (20 - dotSize) / 2, width: dotSize, height: dotSize))
        dot.wantsLayer = true
        dot.layer?.cornerRadius = dotSize / 2
        dot.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.95).cgColor
        btn.addSubview(dot)
        btn.translatesAutoresizingMaskIntoConstraints = false
        btn.widthAnchor.constraint(equalToConstant: 20).isActive = true
        btn.heightAnchor.constraint(equalToConstant: 20).isActive = true
        btn.toolTip = tooltip ?? (lineWidth <= 2.1 ? "细" : (lineWidth <= 3.5 ? "中" : "粗"))
        return btn
    }

    private func layoutToolbarSubbars() {
        guard let mainBar = mainBarGlassView,
              let auxBar = auxBarGlassView,
              let styleBar = styleBarGlassView,
              let mosaicBar = mosaicStyleBarGlassView else { return }
        let showMosaic = activeTool == .mosaic
        let showStyle = activeTool != .none && !showMosaic
        styleBar.isHidden = !showStyle
        mosaicBar.isHidden = !showMosaic

        let activeRightBar: NSView? = showMosaic ? mosaicBar : (showStyle ? styleBar : nil)
        let gap: CGFloat = 6
        let row2Width = activeRightBar.map { auxBar.frame.width + gap + $0.frame.width } ?? auxBar.frame.width
        let totalW = max(mainBar.frame.width, row2Width)
        let totalH = mainBar.frame.height + gap + auxBar.frame.height

        toolbarWrapper.frame.size = NSSize(width: totalW, height: totalH)
        // Row 1 & Row 2 both align flush to the right edge (`totalW`) directly below the selection's bottom-right corner
        mainBar.frame.origin = CGPoint(x: totalW - mainBar.frame.width, y: auxBar.frame.height + gap)
        let row2StartX = totalW - row2Width
        auxBar.frame.origin = CGPoint(x: row2StartX, y: 0)
        styleBar.frame.origin = CGPoint(x: row2StartX + auxBar.frame.width + gap, y: 0)
        mosaicBar.frame.origin = CGPoint(x: row2StartX + auxBar.frame.width + gap, y: 0)
    }

    private func repositionToolbarForSelection() {
        guard let rect = selectionRect, rect.width >= 6, rect.height >= 6 else {
            toolbarWrapper.isHidden = true
            return
        }

        layoutToolbarSubbars()
        let pixelW = Int(round(rect.width * scaleFactor))
        let pixelH = Int(round(rect.height * scaleFactor))
        dimensionLabel.stringValue = "\(pixelW) × \(pixelH)"

        // For pure OCR / QR quick modes, skip floating toolbar (auto-runs immediately on mouseUp!)
        if mode != .region {
            toolbarWrapper.isHidden = true
            return
        }

        toolbarWrapper.isHidden = false
        if let customOrigin = userDraggedToolbarOffset {
            let cx = max(8, min(bounds.width - toolbarWrapper.frame.width - 8, customOrigin.x))
            let cy = max(8, min(bounds.height - toolbarWrapper.frame.height - 8, customOrigin.y))
            toolbarWrapper.setFrameOrigin(CGPoint(x: round(cx), y: round(cy)))
            return
        }

        let tw = toolbarWrapper.frame.width
        let th = toolbarWrapper.frame.height
        let margin: CGFloat = 10

        // Prefer right-aligned directly below selection (matching `08_ref_photo_IMG_7833.jpg`)
        var x = rect.maxX - tw
        var y = rect.minY - th - margin

        // If too close to bottom, place above selection; if still tight, place inside bottom-right
        if y < 10 {
            let aboveY = rect.maxY + margin
            if aboveY + th <= bounds.height - 10 {
                y = aboveY
            } else {
                y = max(12, rect.minY + 12)
            }
        }
        x = max(10, min(bounds.width - tw - 10, x))
        toolbarWrapper.setFrameOrigin(CGPoint(x: round(x), y: round(y)))
    }

    private func refreshToolbarStyles() {
        for (tool, btn) in toolButtons {
            let isSelected = (activeTool == tool)
            btn.layer?.backgroundColor = isSelected
                ? NSColor(srgbRed: 0.23, green: 0.51, blue: 0.97, alpha: 0.85).cgColor
                : NSColor.clear.cgColor
        }
        undoButton?.isEnabled = !annotations.isEmpty
        redoButton?.isEnabled = !redoStack.isEmpty
        if let b = borderToggleButton {
            b.layer?.backgroundColor = addBorder1px
                ? NSColor(srgbRed: 0.23, green: 0.51, blue: 0.97, alpha: 0.65).cgColor
                : NSColor.white.withAlphaComponent(0.08).cgColor
        }
        for (hex, btn) in colorSwatchButtons {
            let active = (hex.uppercased() == selectedColorHex.uppercased())
            btn.layer?.borderWidth = active ? 2.0 : 1.0
            btn.layer?.borderColor = active
                ? NSColor.white.cgColor
                : NSColor.white.withAlphaComponent(0.28).cgColor
        }
        for (w, btn) in widthDotButtons {
            let active = abs(w - selectedLineWidth) < 0.25
            btn.layer?.backgroundColor = active
                ? NSColor(srgbRed: 0.23, green: 0.51, blue: 0.97, alpha: 0.78).cgColor
                : NSColor.clear.cgColor
        }
        for (style, btn) in mosaicStyleButtons {
            let active = (style == selectedMosaicStyle)
            btn.layer?.backgroundColor = active
                ? NSColor(srgbRed: 0.23, green: 0.51, blue: 0.97, alpha: 0.85).cgColor
                : NSColor.white.withAlphaComponent(0.08).cgColor
        }
        for (w, btn) in mosaicWidthDotButtons {
            let active = abs(w - selectedLineWidth) < 0.25
            btn.layer?.backgroundColor = active
                ? NSColor(srgbRed: 0.23, green: 0.51, blue: 0.97, alpha: 0.78).cgColor
                : NSColor.clear.cgColor
        }
        layoutToolbarSubbars()
        if selectionRect != nil {
            repositionToolbarForSelection()
        }
        window?.invalidateCursorRects(for: self)
        updateCursorForCurrentMouse()
    }

    // MARK: - Drawing (Direct Frozen CGImage — Zero Blank Screen Possibility!)

    override func draw(_ dirtyRect: NSRect) {
        // 1. Draw the frozen Retina desktop image directly across full screen bounds
        NSGraphicsContext.current?.imageInterpolation = .high
        nsImage.draw(in: bounds, from: .zero, operation: .copy, fraction: 1.0)

        // 2. Dim overlay + bright cutout
        if let sel = selectionRect, sel.width >= 1, sel.height >= 1 {
            drawDimmedMask(excluding: sel, cornerRadius: cornerRadius, alpha: 0.42)

            // Clip annotations inside selection rect
            NSGraphicsContext.saveGraphicsState()
            let clipPath = cornerRadius > 0.5
                ? NSBezierPath(roundedRect: sel, xRadius: cornerRadius, yRadius: cornerRadius)
                : NSBezierPath(rect: sel)
            clipPath.addClip()

            for ann in annotations {
                drawLiveAnnotation(ann, in: sel)
            }
            if let draft = draftAnnotation {
                drawLiveAnnotation(draft, in: sel)
            }
            NSGraphicsContext.restoreGraphicsState()

            // Optional 1px preview border
            if addBorder1px {
                NSColor.white.withAlphaComponent(0.55).setStroke()
                let borderPreview = cornerRadius > 0.5
                    ? NSBezierPath(roundedRect: sel.insetBy(dx: 0.5, dy: 0.5), xRadius: max(0, cornerRadius - 0.5), yRadius: max(0, cornerRadius - 0.5))
                    : NSBezierPath(rect: sel.insetBy(dx: 0.5, dy: 0.5))
                borderPreview.lineWidth = 1.0
                borderPreview.stroke()
            }

            // Bright blue 1.5pt selection border (`08_ref_photo_IMG_7833.jpg`)
            let accentBlue = NSColor(srgbRed: 0.23, green: 0.51, blue: 0.97, alpha: 1.0)
            accentBlue.setStroke()
            let framePath = cornerRadius > 0.5
                ? NSBezierPath(roundedRect: sel, xRadius: cornerRadius, yRadius: cornerRadius)
                : NSBezierPath(rect: sel)
            framePath.lineWidth = 1.6
            framePath.stroke()

            // 8 white-filled, blue-stroked circular resize handles
            if case .region = mode {
                for handle in ResizeHandle.allCases {
                    let pt = point(for: handle, in: sel)
                    let dot = NSRect(x: pt.x - 4.25, y: pt.y - 4.25, width: 8.5, height: 8.5)
                    NSColor.white.setFill()
                    NSBezierPath(ovalIn: dot).fill()
                    accentBlue.setStroke()
                    let ring = NSBezierPath(ovalIn: dot)
                    ring.lineWidth = 1.5
                    ring.stroke()
                }
            }
        } else {
            // Pre-selection phase: light dim mask + hovered window highlight + crosshair + magnifier
            if let winRect = hoveredWindowRect {
                drawDimmedMask(excluding: winRect, cornerRadius: 6, alpha: 0.24)
                NSColor(srgbRed: 0.23, green: 0.51, blue: 0.97, alpha: 0.95).setStroke()
                let p = NSBezierPath(roundedRect: winRect.insetBy(dx: 1, dy: 1), xRadius: 6, yRadius: 6)
                p.lineWidth = 2.0
                p.stroke()
            } else {
                NSColor.black.withAlphaComponent(0.20).setFill()
                bounds.fill()
            }

            if let pt = hoverPoint {
                if config.showCrosshair {
                    drawCrosshair(at: pt)
                }
                if config.showMagnifier {
                    drawMagnifierLoupe(at: pt)
                }
            }
        }
    }

    private func drawDimmedMask(excluding cutout: CGRect, cornerRadius: CGFloat, alpha: CGFloat = 0.42) {
        let maskPath = NSBezierPath(rect: bounds)
        let hole = cornerRadius > 0.5
            ? NSBezierPath(roundedRect: cutout, xRadius: cornerRadius, yRadius: cornerRadius)
            : NSBezierPath(rect: cutout)
        maskPath.append(hole)
        maskPath.windingRule = .evenOdd
        NSColor.black.withAlphaComponent(alpha).setFill()
        maskPath.fill()
    }

    private func drawCrosshair(at pt: CGPoint) {
        NSColor(srgbRed: 0.35, green: 0.68, blue: 1.0, alpha: 0.65).setStroke()
        let hLine = NSBezierPath()
        hLine.move(to: CGPoint(x: 0, y: round(pt.y) + 0.5))
        hLine.line(to: CGPoint(x: bounds.width, y: round(pt.y) + 0.5))
        hLine.lineWidth = 1.0
        hLine.stroke()

        let vLine = NSBezierPath()
        vLine.move(to: CGPoint(x: round(pt.x) + 0.5, y: 0))
        vLine.line(to: CGPoint(x: round(pt.x) + 0.5, y: bounds.height))
        vLine.lineWidth = 1.0
        vLine.stroke()
    }

    private func drawMagnifierLoupe(at pt: CGPoint) {
        let loupeW: CGFloat = 136
        let previewH: CGFloat = 96
        let footerH: CGFloat = 44
        let loupeH = previewH + footerH

        var lx = pt.x + 20
        var ly = pt.y - loupeH - 20
        if lx + loupeW > bounds.width - 10 { lx = pt.x - loupeW - 20 }
        if ly < 10 { ly = pt.y + 20 }
        let loupeRect = CGRect(x: round(lx), y: round(ly), width: loupeW, height: loupeH)

        // Outer dark glass-like loupe container
        NSGraphicsContext.saveGraphicsState()
        let containerPath = NSBezierPath(roundedRect: loupeRect, xRadius: 10, yRadius: 10)
        NSColor(white: 0.10, alpha: 0.92).setFill()
        containerPath.fill()
        containerPath.addClip()

        // Crop 15×11 logical pixels around cursor from cgImage
        let pxX = Int(round(pt.x * CGFloat(cgImage.width) / max(1, bounds.width)))
        let pxYTop = Int(round((bounds.height - pt.y) * CGFloat(cgImage.height) / max(1, bounds.height)))
        let sampleHalfW = Int(round(7 * scaleFactor))
        let sampleHalfH = Int(round(5 * scaleFactor))
        let cropRect = CGRect(
            x: max(0, min(cgImage.width - 1, pxX - sampleHalfW)),
            y: max(0, min(cgImage.height - 1, pxYTop - sampleHalfH)),
            width: max(1, min(cgImage.width - max(0, pxX - sampleHalfW), sampleHalfW * 2 + 1)),
            height: max(1, min(cgImage.height - max(0, pxYTop - sampleHalfH), sampleHalfH * 2 + 1))
        )
        let previewRect = CGRect(x: loupeRect.minX, y: loupeRect.minY + footerH, width: loupeW, height: previewH)
        if let zoomed = cgImage.cropping(to: cropRect) {
            NSGraphicsContext.current?.imageInterpolation = .none
            NSImage(cgImage: zoomed, size: previewRect.size).draw(in: previewRect)
        }

        // Center pixel highlight crosshair inside magnifier
        let centerBox = CGRect(x: previewRect.midX - 5, y: previewRect.midY - 5, width: 10, height: 10)
        NSColor(srgbRed: 0.23, green: 0.51, blue: 0.97, alpha: 0.95).setStroke()
        let cbPath = NSBezierPath(rect: centerBox)
        cbPath.lineWidth = 1.5
        cbPath.stroke()

        // Sample exact center pixel hex color
        let hex = sampleHexColor(atPixelX: pxX, pixelYTop: pxYTop)
        let swatchRect = CGRect(x: loupeRect.minX + 10, y: loupeRect.minY + 22, width: 12, height: 12)
        CaptureRenderer.nsColor(fromHex: hex).setFill()
        NSBezierPath(roundedRect: swatchRect, xRadius: 3, yRadius: 3).fill()
        NSColor.white.withAlphaComponent(0.35).setStroke()
        NSBezierPath(roundedRect: swatchRect, xRadius: 3, yRadius: 3).stroke()

        let hexAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedSystemFont(ofSize: 11, weight: .semibold),
            .foregroundColor: NSColor.white
        ]
        NSAttributedString(string: hex, attributes: hexAttrs).draw(at: CGPoint(x: swatchRect.maxX + 6, y: loupeRect.minY + 21))

        let coordText: String
        if let win = hoveredWindowRect {
            coordText = "\(Int(round(win.width * scaleFactor))) × \(Int(round(win.height * scaleFactor))) · C 复制色值"
        } else {
            coordText = "(\(pxX), \(pxYTop)) · C 复制色值"
        }
        let subAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 9.5, weight: .regular),
            .foregroundColor: NSColor.white.withAlphaComponent(0.68)
        ]
        NSAttributedString(string: coordText, attributes: subAttrs).draw(at: CGPoint(x: loupeRect.minX + 10, y: loupeRect.minY + 6))

        NSGraphicsContext.restoreGraphicsState()

        NSColor.white.withAlphaComponent(0.24).setStroke()
        let outline = NSBezierPath(roundedRect: loupeRect, xRadius: 10, yRadius: 10)
        outline.lineWidth = 1.0
        outline.stroke()
    }

    private func sampleHexColor(atPixelX x: Int, pixelYTop y: Int) -> String {
        let cx = max(0, min(cgImage.width - 1, x))
        let cy = max(0, min(cgImage.height - 1, y))
        guard let onePx = cgImage.cropping(to: CGRect(x: cx, y: cy, width: 1, height: 1)) else {
            return "#000000"
        }
        var pixel: [UInt8] = [0, 0, 0, 0]
        let cs = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: &pixel,
            width: 1,
            height: 1,
            bitsPerComponent: 8,
            bytesPerRow: 4,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return "#000000"
        }
        ctx.draw(onePx, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return String(format: "#%02X%02X%02X", pixel[0], pixel[1], pixel[2])
    }

    private func drawLiveAnnotation(_ ann: CaptureAnnotation, in rect: CGRect) {
        let p1 = CGPoint(x: rect.minX + ann.start.x * rect.width, y: rect.minY + ann.start.y * rect.height)
        let p2 = CGPoint(x: rect.minX + ann.end.x * rect.width, y: rect.minY + ann.end.y * rect.height)
        let lineW = max(1.5, ann.lineWidth)
        let headLen = max(10.0, ann.lineWidth * 4.8)

        switch ann.tool {
        case .none:
            break

        case .rect:
            let r = CGRect(x: min(p1.x, p2.x), y: min(p1.y, p2.y), width: abs(p2.x - p1.x), height: abs(p2.y - p1.y))
            CaptureRenderer.nsColor(fromHex: ann.colorHex).setStroke()
            let path = NSBezierPath(rect: r)
            path.lineWidth = lineW
            path.lineJoinStyle = .round
            path.stroke()

        case .ellipse:
            let r = CGRect(x: min(p1.x, p2.x), y: min(p1.y, p2.y), width: abs(p2.x - p1.x), height: abs(p2.y - p1.y))
            CaptureRenderer.nsColor(fromHex: ann.colorHex).setStroke()
            let path = NSBezierPath(ovalIn: r)
            path.lineWidth = lineW
            path.stroke()

        case .line:
            CaptureRenderer.nsColor(fromHex: ann.colorHex).setStroke()
            let path = NSBezierPath()
            path.lineWidth = lineW
            path.lineCapStyle = .round
            path.move(to: p1)
            path.line(to: p2)
            path.stroke()

        case .arrow:
            let col = CaptureRenderer.nsColor(fromHex: ann.colorHex)
            col.setStroke()
            col.setFill()
            let line = NSBezierPath()
            line.lineWidth = lineW
            line.lineCapStyle = .round
            line.move(to: p1)
            line.line(to: p2)
            line.stroke()

            let angle = atan2(p2.y - p1.y, p2.x - p1.x)
            let headAngle: CGFloat = .pi / 6
            let head = NSBezierPath()
            head.move(to: p2)
            head.line(to: CGPoint(x: p2.x - headLen * cos(angle - headAngle), y: p2.y - headLen * sin(angle - headAngle)))
            head.line(to: CGPoint(x: p2.x - headLen * cos(angle + headAngle), y: p2.y - headLen * sin(angle + headAngle)))
            head.close()
            head.fill()

        case .brush:
            let pts = ann.points.isEmpty ? [ann.start, ann.end] : ann.points
            guard pts.count >= 2 else { return }
            CaptureRenderer.nsColor(fromHex: ann.colorHex).setStroke()
            let path = NSBezierPath()
            path.lineWidth = lineW
            path.lineCapStyle = .round
            path.lineJoinStyle = .round
            path.move(to: CGPoint(x: rect.minX + pts[0].x * rect.width, y: rect.minY + pts[0].y * rect.height))
            for pt in pts.dropFirst() {
                path.line(to: CGPoint(x: rect.minX + pt.x * rect.width, y: rect.minY + pt.y * rect.height))
            }
            path.stroke()

        case .highlight:
            let hiHex = ann.colorHex == "#EF4444" ? "#FACC15" : ann.colorHex
            if ann.points.count >= 2 {
                CaptureRenderer.nsColor(fromHex: hiHex, alpha: 0.36).setStroke()
                let path = NSBezierPath()
                path.lineWidth = max(12.0, ann.lineWidth * 5.0)
                path.lineCapStyle = .round
                path.lineJoinStyle = .round
                path.move(to: CGPoint(x: rect.minX + ann.points[0].x * rect.width, y: rect.minY + ann.points[0].y * rect.height))
                for pt in ann.points.dropFirst() {
                    path.line(to: CGPoint(x: rect.minX + pt.x * rect.width, y: rect.minY + pt.y * rect.height))
                }
                path.stroke()
            } else {
                let r = CGRect(x: min(p1.x, p2.x), y: min(p1.y, p2.y), width: abs(p2.x - p1.x), height: abs(p2.y - p1.y))
                CaptureRenderer.nsColor(fromHex: hiHex, alpha: 0.36).setFill()
                NSBezierPath(rect: r).fill()
            }

        case .mosaic:
            let r = CGRect(x: min(p1.x, p2.x), y: min(p1.y, p2.y), width: abs(p2.x - p1.x), height: abs(p2.y - p1.y))
            guard r.width >= 2, r.height >= 2 else { return }
            if let mosaic = mosaicPreviewImage(style: ann.mosaicStyle, lineWidth: ann.lineWidth) {
                NSGraphicsContext.saveGraphicsState()
                NSBezierPath(rect: r).addClip()
                mosaic.draw(in: bounds, from: .zero, operation: .sourceOver, fraction: 1.0)
                if ann.mosaicStyle == .frostedGlass {
                    NSColor.white.withAlphaComponent(0.08).setFill()
                    NSBezierPath(rect: r).fill()
                }
                NSGraphicsContext.restoreGraphicsState()
            }

        case .number:
            let num = ann.number ?? 1
            let diameter = max(24.0, ann.lineWidth * 8.5)
            let badgeRect = CGRect(x: p1.x - diameter / 2, y: p1.y - diameter / 2, width: diameter, height: diameter)
            CaptureRenderer.nsColor(fromHex: ann.colorHex).setFill()
            NSBezierPath(ovalIn: badgeRect).fill()
            NSColor.white.withAlphaComponent(0.92).setStroke()
            let ring = NSBezierPath(ovalIn: badgeRect.insetBy(dx: 0.75, dy: 0.75))
            ring.lineWidth = 1.5
            ring.stroke()
            let textColor: NSColor = (ann.colorHex.uppercased() == "#FFFFFF" || ann.colorHex.uppercased() == "#FACC15")
                ? .black
                : .white
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.monospacedDigitSystemFont(ofSize: diameter * 0.54, weight: .bold),
                .foregroundColor: textColor
            ]
            let str = NSAttributedString(string: "\(num)", attributes: attrs)
            let sz = str.size()
            str.draw(at: CGPoint(x: badgeRect.midX - sz.width / 2, y: badgeRect.midY - sz.height / 2))

        case .text:
            guard let rawText = ann.text, !rawText.isEmpty else { return }
            let fontSize = max(14.0, ann.lineWidth * 6.0)
            let shadow = NSShadow()
            shadow.shadowOffset = NSSize(width: 0, height: -1)
            shadow.shadowBlurRadius = 2.5
            shadow.shadowColor = NSColor.black.withAlphaComponent(0.55)
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: fontSize, weight: .semibold),
                .foregroundColor: CaptureRenderer.nsColor(fromHex: ann.colorHex),
                .shadow: shadow
            ]
            NSAttributedString(string: rawText, attributes: attrs).draw(at: p1)
        }
    }

    private func mosaicPreviewImage(style: CaptureMosaicStyle, lineWidth: CGFloat) -> NSImage? {
        let key = "\(style.rawValue)-\(Int(round(lineWidth * 10)))"
        if let hit = mosaicPreviewCache[key] {
            return hit
        }
        let ci = CIImage(cgImage: cgImage)
        let clamped = ci.clampedToExtent()
        let filterName: String
        let filterKey: String
        let filterVal: CGFloat
        switch style {
        case .pixelate:
            filterName = "CIPixellate"
            filterKey = kCIInputScaleKey
            filterVal = CGFloat(max(8.0, lineWidth * 4.0) * scaleFactor)
        case .frostedGlass:
            filterName = "CIGaussianBlur"
            filterKey = kCIInputRadiusKey
            filterVal = max(8.0, lineWidth * 4.5) * scaleFactor
        }
        guard let filter = CIFilter(name: filterName) else { return nil }
        filter.setValue(clamped, forKey: kCIInputImageKey)
        filter.setValue(filterVal, forKey: filterKey)
        guard let out = filter.outputImage?.cropped(to: ci.extent) else { return nil }
        guard let cg = CaptureRenderer.sharedCIContext.createCGImage(out, from: ci.extent) else { return nil }
        let img = NSImage(cgImage: cg, size: bounds.size)
        mosaicPreviewCache[key] = img
        return img
    }

    // MARK: - Resize Handle Geometry

    private func point(for handle: ResizeHandle, in r: CGRect) -> CGPoint {
        switch handle {
        case .topLeft: return CGPoint(x: r.minX, y: r.maxY)
        case .topCenter: return CGPoint(x: r.midX, y: r.maxY)
        case .topRight: return CGPoint(x: r.maxX, y: r.maxY)
        case .middleLeft: return CGPoint(x: r.minX, y: r.midY)
        case .middleRight: return CGPoint(x: r.maxX, y: r.midY)
        case .bottomLeft: return CGPoint(x: r.minX, y: r.minY)
        case .bottomCenter: return CGPoint(x: r.midX, y: r.minY)
        case .bottomRight: return CGPoint(x: r.maxX, y: r.minY)
        }
    }

    private func oppositePoint(for handle: ResizeHandle, in r: CGRect) -> CGPoint {
        switch handle {
        case .topLeft: return CGPoint(x: r.maxX, y: r.minY)
        case .topCenter: return CGPoint(x: r.midX, y: r.minY)
        case .topRight: return CGPoint(x: r.minX, y: r.minY)
        case .middleLeft: return CGPoint(x: r.maxX, y: r.midY)
        case .middleRight: return CGPoint(x: r.minX, y: r.midY)
        case .bottomLeft: return CGPoint(x: r.maxX, y: r.maxY)
        case .bottomCenter: return CGPoint(x: r.midX, y: r.maxY)
        case .bottomRight: return CGPoint(x: r.minX, y: r.maxY)
        }
    }

    private func hitTestHandle(at pt: CGPoint, in r: CGRect) -> ResizeHandle? {
        for h in ResizeHandle.allCases {
            let hp = point(for: h, in: r)
            if hypot(pt.x - hp.x, pt.y - hp.y) <= 8.5 {
                return h
            }
        }
        return nil
    }

    override func resetCursorRects() {
        if selectionRect == nil {
            addCursorRect(bounds, cursor: .crosshair)
        }
    }

    private func cursor(for handle: ResizeHandle) -> NSCursor {
        switch handle {
        case .middleLeft, .middleRight:
            return .resizeLeftRight
        case .topCenter, .bottomCenter:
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
        // 1. Floating toolbar hit-testing (drag grip -> openHand, button -> pointingHand, rest -> arrow)
        if !toolbarWrapper.isHidden, toolbarWrapper.frame.contains(pt) {
            var cur = toolbarWrapper.hitTest(pt)
            while let v = cur {
                if v is ToolbarDragGripView {
                    return .openHand
                }
                if v is NSButton {
                    return .pointingHand
                }
                if v === toolbarWrapper {
                    break
                }
                cur = v.superview
            }
            return .arrow
        }

        // 2. Active inline text field
        if let field = inlineTextField, !field.isHidden, field.frame.contains(pt) {
            return .iBeam
        }

        // 3. Pre-selection phase
        guard let sel = selectionRect else {
            return .crosshair
        }

        // 4. Active drag states
        if case .resizing(let handle, _, _) = interaction {
            return cursor(for: handle)
        }
        if case .movingSelection = interaction {
            return .closedHand
        }

        // 5. Locked selection phase
        if activeTool == .text, sel.contains(pt) {
            return .iBeam
        }
        if activeTool != .none, activeTool != .text, sel.insetBy(dx: -4, dy: -4).contains(pt) {
            return .crosshair
        }
        if mode == .region, let handle = hitTestHandle(at: pt, in: sel) {
            return cursor(for: handle)
        }
        if activeTool == .none, sel.contains(pt) {
            return .openHand
        }
        return .arrow
    }

    private func updateCursor(at pt: CGPoint) {
        cursorForPoint(pt).set()
    }

    private func updateCursorForCurrentMouse() {
        guard let win = window else { return }
        let pt = convert(win.mouseLocationOutsideOfEventStream, from: nil)
        updateCursor(at: pt)
    }

    // MARK: - Mouse & Keyboard Handling

    override func cursorUpdate(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        updateCursor(at: pt)
    }

    override func mouseMoved(with event: NSEvent) {
        onBecameActiveScreen?()
        let pt = convert(event.locationInWindow, from: nil)
        if selectionRect == nil {
            hoverPoint = pt
            hoveredWindowRect = windowRects.first(where: { $0.contains(pt) })
            needsDisplay = true
        }
        updateCursor(at: pt)
    }

    override func mouseEntered(with event: NSEvent) {
        onBecameActiveScreen?()
        let pt = convert(event.locationInWindow, from: nil)
        updateCursor(at: pt)
    }

    override func rightMouseDown(with event: NSEvent) {
        commitInlineTextIfNeeded()
        if config.rightClickToCancel {
            onCancel?()
        } else if selectionRect != nil {
            // Deselect to pick another region
            selectionRect = nil
            annotations.removeAll()
            redoStack.removeAll()
            activeTool = .none
            toolbarWrapper.isHidden = true
            refreshToolbarStyles()
            needsDisplay = true
        } else {
            onCancel?()
        }
    }

    override func mouseDown(with event: NSEvent) {
        onBecameActiveScreen?()
        let pt = convert(event.locationInWindow, from: nil)

        // Ignore clicks inside our floating toolbar
        if !toolbarWrapper.isHidden && toolbarWrapper.frame.contains(pt) {
            return
        }

        // Commit any open inline text editor first
        if inlineTextField != nil {
            commitInlineTextIfNeeded()
            if activeTool == .text, let sel = selectionRect, sel.contains(pt) {
                beginInlineTextEditor(at: pt, in: sel)
            }
            return
        }

        if let sel = selectionRect {
            // 1. Active annotation tool inside selection
            if activeTool != .none, sel.insetBy(dx: -4, dy: -4).contains(pt) {
                let norm = normalizedPoint(pt, in: sel)
                if activeTool == .text {
                    beginInlineTextEditor(at: pt, in: sel)
                    return
                }
                if activeTool == .number {
                    let ann = CaptureAnnotation(
                        tool: .number,
                        start: norm,
                        end: norm,
                        number: nextNumberIndex,
                        colorHex: selectedColorHex,
                        lineWidth: selectedLineWidth
                    )
                    nextNumberIndex += 1
                    annotations.append(ann)
                    redoStack.removeAll()
                    refreshToolbarStyles()
                    needsDisplay = true
                    return
                }
                let startPts: [CGPoint] = (activeTool == .brush || activeTool == .highlight) ? [norm] : []
                draftAnnotation = CaptureAnnotation(
                    tool: activeTool,
                    start: norm,
                    end: norm,
                    points: startPts,
                    colorHex: selectedColorHex,
                    lineWidth: selectedLineWidth,
                    mosaicStyle: selectedMosaicStyle
                )
                interaction = .drawingAnnotation
                needsDisplay = true
                return
            }

            // 2. Resize handles (only in region mode when no tool is blocking or on edges)
            if mode == .region, let handle = hitTestHandle(at: pt, in: sel) {
                interaction = .resizing(handle: handle, opposite: oppositePoint(for: handle, in: sel), initialRect: sel)
                updateCursor(at: pt)
                return
            }

            // 3. Double-click inside selection -> execute configured doubleClickAction
            if event.clickCount == 2, activeTool == .none, sel.contains(pt) {
                triggerFinishAction(config.doubleClickAction)
                return
            }

            // 4. Drag inside selection to move it
            if activeTool == .none, sel.contains(pt) {
                interaction = .movingSelection(startMouse: pt, initialRect: sel)
                updateCursor(at: pt)
                return
            }

            // 5. Clicking outside selection starts a brand-new selection
            selectionRect = nil
            annotations.removeAll()
            redoStack.removeAll()
            nextNumberIndex = 1
            activeTool = .none
            userDraggedToolbarOffset = nil
            toolbarWrapper.isHidden = true
            refreshToolbarStyles()
        }

        // Start dragging a new selection (or snap hovered window on quick click)
        interaction = .draggingNewSelection(anchor: pt)
        hoverPoint = pt
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        let pt = clampToBounds(convert(event.locationInWindow, from: nil))

        switch interaction {
        case .idle:
            break

        case .draggingNewSelection(let anchor):
            let r = CGRect(
                x: min(anchor.x, pt.x),
                y: min(anchor.y, pt.y),
                width: abs(pt.x - anchor.x),
                height: abs(pt.y - anchor.y)
            )
            if r.width >= 4 || r.height >= 4 {
                selectionRect = r
                hoveredWindowRect = nil
                toolbarWrapper.isHidden = true
            }
            hoverPoint = pt
            needsDisplay = true

        case .resizing(let handle, let opp, let initial):
            let newRect: CGRect
            switch handle {
            case .topLeft, .topRight, .bottomLeft, .bottomRight:
                newRect = CGRect(
                    x: min(opp.x, pt.x),
                    y: min(opp.y, pt.y),
                    width: max(12, abs(pt.x - opp.x)),
                    height: max(12, abs(pt.y - opp.y))
                )
            case .middleLeft, .middleRight:
                newRect = CGRect(
                    x: min(opp.x, pt.x),
                    y: initial.minY,
                    width: max(12, abs(pt.x - opp.x)),
                    height: initial.height
                )
            case .topCenter, .bottomCenter:
                newRect = CGRect(
                    x: initial.minX,
                    y: min(opp.y, pt.y),
                    width: initial.width,
                    height: max(12, abs(pt.y - opp.y))
                )
            }
            selectionRect = newRect.intersection(bounds)
            repositionToolbarForSelection()
            needsDisplay = true

        case .movingSelection(let startMouse, let initial):
            let dx = pt.x - startMouse.x
            let dy = pt.y - startMouse.y
            let nx = max(0, min(bounds.width - initial.width, initial.minX + dx))
            let ny = max(0, min(bounds.height - initial.height, initial.minY + dy))
            selectionRect = CGRect(x: round(nx), y: round(ny), width: initial.width, height: initial.height)
            repositionToolbarForSelection()
            needsDisplay = true

        case .drawingAnnotation:
            guard let sel = selectionRect, var draft = draftAnnotation else { return }
            let norm = normalizedPoint(pt, in: sel)
            draft.end = norm
            if draft.tool == .brush || draft.tool == .highlight {
                if let last = draft.points.last {
                    let dist = hypot((norm.x - last.x) * sel.width, (norm.y - last.y) * sel.height)
                    if dist >= 2.0 {
                        draft.points.append(norm)
                    }
                } else {
                    draft.points.append(norm)
                }
            }
            draftAnnotation = draft
            needsDisplay = true
        }
    }

    override func mouseUp(with event: NSEvent) {
        let upPoint = convert(event.locationInWindow, from: nil)
        let prevInteraction = interaction
        interaction = .idle

        switch prevInteraction {
        case .draggingNewSelection(let anchor):
            let pt = clampToBounds(upPoint)
            let dragDist = hypot(pt.x - anchor.x, pt.y - anchor.y)
            if dragDist < 5.0, let snapped = hoveredWindowRect, snapped.width >= 20, snapped.height >= 20 {
                selectionRect = snapped
            }
            guard let sel = selectionRect, sel.width >= 6, sel.height >= 6 else {
                selectionRect = nil
                window?.invalidateCursorRects(for: self)
                updateCursor(at: upPoint)
                needsDisplay = true
                return
            }
            // For direct OCR / QR capture modes, finish immediately upon selection release!
            if mode == .ocr {
                deliverAction(.ocr)
                return
            }
            if mode == .qr {
                deliverAction(.qr)
                return
            }
            repositionToolbarForSelection()
            window?.invalidateCursorRects(for: self)
            updateCursor(at: upPoint)
            needsDisplay = true

        case .drawingAnnotation:
            guard let sel = selectionRect, let draft = draftAnnotation else {
                updateCursor(at: upPoint)
                return
            }
            draftAnnotation = nil
            let dx = abs(draft.end.x - draft.start.x) * sel.width
            let dy = abs(draft.end.y - draft.start.y) * sel.height
            let minDrag: CGFloat = (draft.tool == .brush || draft.tool == .highlight) ? 2.0 : 4.0
            if hypot(dx, dy) >= minDrag || draft.points.count >= 3 {
                annotations.append(draft)
                redoStack.removeAll()
                refreshToolbarStyles()
            }
            updateCursor(at: upPoint)
            needsDisplay = true

        case .resizing, .movingSelection:
            repositionToolbarForSelection()
            window?.invalidateCursorRects(for: self)
            updateCursor(at: upPoint)
            needsDisplay = true

        case .idle:
            updateCursor(at: upPoint)
        }
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        // When typing inside inline text editor, let IME / NSTextField handle keys cleanly
        if inlineTextField != nil {
            return super.performKeyEquivalent(with: event)
        }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if flags == .command, let ch = event.charactersIgnoringModifiers?.lowercased() {
            switch ch {
            case "z": handleUndo(); return true
            case "c": deliverAction(.copyAndClose); return true
            case "s": deliverAction(.saveDefault); return true
            case "w": onCancel?(); return true
            default: break
            }
        }
        if flags == [.command, .shift], let ch = event.charactersIgnoringModifiers?.lowercased() {
            switch ch {
            case "z": handleRedo(); return true
            case "s": deliverAction(.saveAs); return true
            default: break
            }
        }
        return super.performKeyEquivalent(with: event)
    }

    override func keyDown(with event: NSEvent) {
        if inlineTextField != nil {
            super.keyDown(with: event)
            return
        }
        let code = event.keyCode
        if code == 53 { // ESC
            onCancel?()
            return
        }
        if (code == 36 || code == 76) && selectionRect != nil { // Return / Enter
            triggerFinishAction(config.finishAction)
            return
        }
        if code == 49 && selectionRect != nil { // Space -> quick save (matching ref `06_ref_settings_5.jpg`)
            deliverAction(.saveDefault)
            return
        }

        if let ch = event.charactersIgnoringModifiers?.lowercased() {
            // Pre-selection: press `C` to copy hovered pixel HEX color from magnifier!
            if selectionRect == nil, ch == "c", let pt = hoverPoint {
                let pxX = Int(round(pt.x * CGFloat(cgImage.width) / max(1, bounds.width)))
                let pxYTop = Int(round((bounds.height - pt.y) * CGFloat(cgImage.height) / max(1, bounds.height)))
                onCopiedColor?(sampleHexColor(atPixelX: pxX, pixelYTop: pxYTop))
                return
            }

            if selectionRect != nil {
                switch ch {
                case "r": toggleTool(.rect); return
                case "o": toggleTool(.ellipse); return
                case "l": toggleTool(.line); return
                case "a": toggleTool(.arrow); return
                case "b": toggleTool(.brush); return
                case "h": toggleTool(.highlight); return
                case "t": toggleTool(.text); return
                case "1": toggleTool(.number); return
                case "m": toggleTool(.mosaic); return
                case "p": deliverAction(.pin); return
                default: break
                }
            }
        }
        super.keyDown(with: event)
    }

    // MARK: - Inline Text Field (IME-Safe)

    private func beginInlineTextEditor(at pt: CGPoint, in sel: CGRect) {
        commitInlineTextIfNeeded()
        let fontSize = max(14.0, selectedLineWidth * 6.0)
        let field = NSTextField(frame: NSRect(x: pt.x, y: pt.y - 4, width: max(140, min(320, sel.maxX - pt.x - 6)), height: fontSize + 10))
        field.isBordered = false
        field.isBezeled = false
        field.drawsBackground = true
        field.backgroundColor = NSColor.black.withAlphaComponent(0.32)
        field.textColor = CaptureRenderer.nsColor(fromHex: selectedColorHex)
        field.font = NSFont.systemFont(ofSize: fontSize, weight: .semibold)
        field.focusRingType = .none
        field.placeholderString = "输入文字，回车确认"
        field.wantsLayer = true
        field.layer?.cornerRadius = 4
        field.delegate = self
        addSubview(field)
        inlineTextField = field
        inlineTextAnchorNorm = normalizedPoint(pt, in: sel)
        window?.makeFirstResponder(field)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        // Respect Chinese IME composition state!
        if textView.hasMarkedText() {
            return false
        }
        if commandSelector == #selector(insertNewline(_:)) {
            commitInlineTextIfNeeded()
            return true
        }
        if commandSelector == #selector(cancelOperation(_:)) {
            discardInlineText()
            return true
        }
        return false
    }

    private func commitInlineTextIfNeeded() {
        guard let field = inlineTextField else { return }
        let text = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let anchor = inlineTextAnchorNorm
        discardInlineText()
        if !text.isEmpty, let anchor {
            let ann = CaptureAnnotation(
                tool: .text,
                start: anchor,
                end: anchor,
                text: text,
                colorHex: selectedColorHex,
                lineWidth: selectedLineWidth
            )
            annotations.append(ann)
            redoStack.removeAll()
            refreshToolbarStyles()
            needsDisplay = true
        }
    }

    private func discardInlineText() {
        inlineTextField?.removeFromSuperview()
        inlineTextField = nil
        inlineTextAnchorNorm = nil
        window?.makeFirstResponder(self)
    }

    // MARK: - Toolbar Actions & Overflow Menu

    private func toggleTool(_ tool: CaptureAnnotationTool) {
        commitInlineTextIfNeeded()
        activeTool = (activeTool == tool) ? .none : tool
        refreshToolbarStyles()
    }

    @objc private func handleToolButtonClick(_ sender: NSButton) {
        guard let raw = sender.identifier?.rawValue,
              let tool = CaptureAnnotationTool(rawValue: raw) else { return }
        toggleTool(tool)
        window?.makeFirstResponder(self)
    }

    @objc private func handleToolbarActionClick(_ sender: NSButton) {
        guard let raw = sender.identifier?.rawValue,
              let item = CaptureToolbarItemID(rawValue: raw) else { return }
        executeToolbarItem(item)
    }

    private func executeToolbarItem(_ item: CaptureToolbarItemID) {
        commitInlineTextIfNeeded()
        if let tool = item.annotationTool {
            toggleTool(tool)
            return
        }
        switch item {
        case .ocr: deliverAction(.ocr)
        case .qr: deliverAction(.qr)
        case .undo: handleUndo()
        case .redo: handleRedo()
        case .pin: deliverAction(.pin)
        case .airDrop: deliverAction(.airDrop)
        case .copyKeep: deliverAction(.copyAndKeep)
        case .save: deliverAction(.saveDefault)
        case .saveAs: deliverAction(.saveAs)
        default: break
        }
    }

    @objc private func handleMoreMenuClick(_ sender: NSButton) {
        commitInlineTextIfNeeded()
        let menu = NSMenu(title: "更多")
        menu.appearance = NSAppearance(named: .darkAqua)

        // Hidden annotation tools
        let menuTools = CaptureToolbarItemID.annotationItems.filter { config.placement(for: $0) == .menu }
        for item in menuTools {
            let mi = NSMenuItem(title: item.displayTitle, action: #selector(handleOverflowMenuItem(_:)), keyEquivalent: "")
            mi.target = self
            mi.representedObject = item.rawValue
            mi.image = NSImage(systemSymbolName: item.symbolName, accessibilityDescription: item.displayTitle)
            if item.annotationTool == activeTool { mi.state = .on }
            menu.addItem(mi)
        }
        if !menuTools.isEmpty {
            menu.addItem(.separator())
        }

        // Always expose key actions inside `···` menu (prioritizing `.menu` items first)
        let menuActions = CaptureToolbarItemID.actionItems.filter { config.placement(for: $0) == .menu }
        for item in menuActions {
            let title = item.shortcutHint.isEmpty ? item.displayTitle : "\(item.displayTitle)  \(item.shortcutHint)"
            let mi = NSMenuItem(title: title, action: #selector(handleOverflowMenuItem(_:)), keyEquivalent: "")
            mi.target = self
            mi.representedObject = item.rawValue
            mi.image = NSImage(systemSymbolName: item.symbolName, accessibilityDescription: item.displayTitle)
            if item == .undo && annotations.isEmpty { mi.isEnabled = false }
            if item == .redo && redoStack.isEmpty { mi.isEnabled = false }
            menu.addItem(mi)
        }

        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.height + 4), in: sender)
    }

    @objc private func handleOverflowMenuItem(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let item = CaptureToolbarItemID(rawValue: raw) else { return }
        executeToolbarItem(item)
    }

    @objc private func handleUndo() {
        guard let last = annotations.popLast() else { return }
        redoStack.append(last)
        if last.tool == .number, nextNumberIndex > 1 {
            nextNumberIndex -= 1
        }
        refreshToolbarStyles()
        needsDisplay = true
    }

    @objc private func handleRedo() {
        guard let next = redoStack.popLast() else { return }
        annotations.append(next)
        if next.tool == .number {
            nextNumberIndex = max(nextNumberIndex, (next.number ?? 0) + 1)
        }
        refreshToolbarStyles()
        needsDisplay = true
    }

    @objc private func handleToggleBorderClick() {
        addBorder1px.toggle()
        refreshToolbarStyles()
        needsDisplay = true
    }

    @objc private func handleCornerSliderChanged(_ sender: NSSlider) {
        cornerRadius = CGFloat(round(sender.doubleValue))
        needsDisplay = true
    }

    @objc private func handleColorSwatchClick(_ sender: NSButton) {
        if let hex = sender.identifier?.rawValue {
            selectedColorHex = hex
            refreshToolbarStyles()
            window?.makeFirstResponder(self)
        }
    }

    @objc private func handleWidthDotClick(_ sender: NSButton) {
        selectedLineWidth = CGFloat(sender.tag) / 10.0
        refreshToolbarStyles()
        window?.makeFirstResponder(self)
    }

    @objc private func handleMosaicStyleClick(_ sender: NSButton) {
        guard let raw = sender.identifier?.rawValue,
              let style = CaptureMosaicStyle(rawValue: raw) else { return }
        selectedMosaicStyle = style
        onMosaicStyleChanged?(style)
        refreshToolbarStyles()
        window?.makeFirstResponder(self)
    }

    @objc private func handleCancelClick() {
        commitInlineTextIfNeeded()
        onCancel?()
    }

    @objc private func handleFinishClick() {
        commitInlineTextIfNeeded()
        triggerFinishAction(config.finishAction)
    }

    private func triggerFinishAction(_ finishAction: CaptureFinishAction) {
        switch finishAction {
        case .copy: deliverAction(.copyAndClose)
        case .save: deliverAction(.saveDefault)
        case .pin: deliverAction(.pin)
        }
    }

    // MARK: - Crop & Bake Final Image

    private func deliverAction(_ action: CaptureOverlayCompletionAction) {
        commitInlineTextIfNeeded()
        guard let sel = selectionRect, sel.width >= 2, sel.height >= 2 else {
            onCancel?()
            return
        }

        let pxScaleX = CGFloat(cgImage.width) / max(1, bounds.width)
        let pxScaleY = CGFloat(cgImage.height) / max(1, bounds.height)
        let cropX = max(0, min(CGFloat(cgImage.width - 1), round(sel.minX * pxScaleX)))
        let cropY = max(0, min(CGFloat(cgImage.height - 1), round((bounds.height - sel.maxY) * pxScaleY)))
        let cropW = max(1, min(CGFloat(cgImage.width) - cropX, round(sel.width * pxScaleX)))
        let cropH = max(1, min(CGFloat(cgImage.height) - cropY, round(sel.height * pxScaleY)))

        guard let cropped = cgImage.cropping(to: CGRect(x: cropX, y: cropY, width: cropW, height: cropH)) else {
            onCancel?()
            return
        }

        let needsBake = !annotations.isEmpty || cornerRadius > 0.5 || addBorder1px
        let finalImage: CGImage = needsBake
            ? CaptureRenderer.composite(
                annotations: annotations,
                onto: cropped,
                pixelScale: scaleFactor,
                cornerRadius: cornerRadius,
                addBorder1px: addBorder1px
            )
            : Self.detachCroppedImage(cropped)

        let globalSelectionRect = CGRect(
            x: screen.frame.minX + sel.minX,
            y: screen.frame.minY + sel.minY,
            width: sel.width,
            height: sel.height
        )
        onAction?(finalImage, scaleFactor, globalSelectionRect, action)
    }

    /// Redraws a `CGImage.cropping(to:)` sub-image into a fresh tightly-sized bitmap context
    /// so the backing 5K/6K full-screen `IOSurface` (60–75 MB) can be released immediately.
    private static func detachCroppedImage(_ cropped: CGImage) -> CGImage {
        let width = cropped.width
        let height = cropped.height
        guard width > 0, height > 0 else { return cropped }
        let colorSpace = cropped.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return cropped
        }
        ctx.draw(cropped, in: CGRect(x: 0, y: 0, width: width, height: height))
        return ctx.makeImage() ?? cropped
    }

    private func normalizedPoint(_ pt: CGPoint, in rect: CGRect) -> CGPoint {
        let nx = max(0, min(1, (pt.x - rect.minX) / max(1, rect.width)))
        let ny = max(0, min(1, (pt.y - rect.minY) / max(1, rect.height)))
        return CGPoint(x: nx, y: ny)
    }

    private func clampToBounds(_ pt: CGPoint) -> CGPoint {
        CGPoint(
            x: max(0, min(bounds.width, pt.x)),
            y: max(0, min(bounds.height, pt.y))
        )
    }
}

// MARK: - Draggable Toolbar Grip (`⋮⋮` 2×4 dots matching `08_ref_photo_IMG_7833.jpg`)

private final class ToolbarDragGripView: NSView {
    var onDragBegan: ((CGPoint) -> Void)?
    var onDragChanged: ((CGPoint) -> Void)?

    override func draw(_ dirtyRect: NSRect) {
        NSColor.white.withAlphaComponent(0.36).setFill()
        let cols: [CGFloat] = [5, 10]
        let rows: [CGFloat] = [7, 11.5, 16, 20.5]
        for x in cols {
            for y in rows {
                NSBezierPath(ovalIn: NSRect(x: x - 1, y: y - 1, width: 2, height: 2)).fill()
            }
        }
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .openHand)
    }

    override func mouseDown(with event: NSEvent) {
        onDragBegan?(NSEvent.mouseLocation)
    }

    override func mouseDragged(with event: NSEvent) {
        onDragChanged?(NSEvent.mouseLocation)
    }
}
