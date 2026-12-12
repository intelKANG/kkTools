import AppKit
import CoreGraphics
import CoreImage
import Foundation
import UniformTypeIdentifiers

// MARK: - Capture Modes, Tools & Config Models

public enum CaptureOverlayMode: Sendable {
    case region
    case ocr
    case qr
}

public enum CaptureAnnotationTool: String, CaseIterable, Codable, Hashable, Identifiable, Sendable {
    case none
    case rect
    case ellipse
    case line
    case arrow
    case brush
    case highlight
    case text
    case number
    case mosaic

    public var id: String { rawValue }

    /// All 9 interactive drawing/redaction tools (excluding `.none`).
    public static var drawableTools: [CaptureAnnotationTool] {
        [.rect, .ellipse, .line, .arrow, .brush, .highlight, .text, .number, .mosaic]
    }

    public var displayTitle: String {
        switch self {
        case .none: return "选择"
        case .rect: return "矩形"
        case .ellipse: return "圆形"
        case .line: return "直线"
        case .arrow: return "箭头"
        case .brush: return "绘画"
        case .highlight: return "荧光笔"
        case .text: return "文本"
        case .number: return "数字点"
        case .mosaic: return "马赛克"
        }
    }

    public var symbolName: String {
        switch self {
        case .none: return "cursorarrow"
        case .rect: return "rectangle"
        case .ellipse: return "circle"
        case .line: return "line.diagonal"
        case .arrow: return "arrow.up.right"
        case .brush: return "scribble.variable"
        case .highlight: return "highlighter"
        case .text: return "text.cursor"
        case .number: return "1.circle"
        case .mosaic: return "checkerboard.rectangle"
        }
    }

    public var defaultKeyHint: String {
        switch self {
        case .none: return ""
        case .rect: return "R"
        case .ellipse: return "O"
        case .line: return "L"
        case .arrow: return "A"
        case .brush: return "B"
        case .highlight: return "H"
        case .text: return "T"
        case .number: return "1"
        case .mosaic: return "M"
        }
    }
}

public enum CaptureMosaicStyle: String, CaseIterable, Codable, Hashable, Identifiable, Sendable {
    case pixelate
    case frostedGlass

    public var id: String { rawValue }

    public var displayTitle: String {
        switch self {
        case .pixelate: return "方块"
        case .frostedGlass: return "磨砂"
        }
    }

    public var fullTitle: String {
        switch self {
        case .pixelate: return "方块模糊"
        case .frostedGlass: return "磨砂玻璃"
        }
    }

    public var symbolName: String {
        switch self {
        case .pixelate: return "squareshape.split.3x3"
        case .frostedGlass: return "drop.halffull"
        }
    }
}

public enum CaptureImageFormat: String, CaseIterable, Codable, Hashable, Identifiable, Sendable {
    case png
    case jpeg

    public var id: String { rawValue }

    public var displayTitle: String {
        switch self {
        case .png: return "PNG"
        case .jpeg: return "JPEG"
        }
    }

    public var fileExtension: String {
        switch self {
        case .png: return "png"
        case .jpeg: return "jpg"
        }
    }

    public var utType: UTType {
        switch self {
        case .png: return .png
        case .jpeg: return .jpeg
        }
    }
}

public enum CaptureFinishAction: String, CaseIterable, Codable, Hashable, Identifiable, Sendable {
    case copy
    case save
    case pin

    public var id: String { rawValue }

    public var displayTitle: String {
        switch self {
        case .copy: return "拷贝"
        case .save: return "保存"
        case .pin: return "钉图至桌面"
        }
    }
}

public enum CaptureToolPlacement: String, CaseIterable, Codable, Hashable, Identifiable, Sendable {
    case toolbar
    case menu

    public var id: String { rawValue }

    public var displayTitle: String {
        switch self {
        case .toolbar: return "工具栏"
        case .menu: return "菜单"
        }
    }
}

public enum CaptureToolbarItemID: String, CaseIterable, Codable, Hashable, Identifiable, Sendable {
    case rect
    case ellipse
    case line
    case arrow
    case brush
    case highlight
    case text
    case number
    case mosaic
    case ocr
    case qr
    case undo
    case redo
    case pin
    case airDrop
    case copyKeep
    case save
    case saveAs

    public var id: String { rawValue }

    public var isAnnotationTool: Bool {
        annotationTool != nil
    }

    public var annotationTool: CaptureAnnotationTool? {
        switch self {
        case .rect: return .rect
        case .ellipse: return .ellipse
        case .line: return .line
        case .arrow: return .arrow
        case .brush: return .brush
        case .highlight: return .highlight
        case .text: return .text
        case .number: return .number
        case .mosaic: return .mosaic
        default: return nil
        }
    }

    public var displayTitle: String {
        if let tool = annotationTool { return tool.displayTitle }
        switch self {
        case .ocr: return "识别文字 (OCR)"
        case .qr: return "识别二维码"
        case .undo: return "撤销"
        case .redo: return "重做"
        case .pin: return "钉至桌面"
        case .airDrop: return "隔空投送"
        case .copyKeep: return "拷贝并保留"
        case .save: return "保存截图"
        case .saveAs: return "保存到…"
        default: return rawValue
        }
    }

    public var symbolName: String {
        if let tool = annotationTool { return tool.symbolName }
        switch self {
        case .ocr: return "text.viewfinder"
        case .qr: return "qrcode.viewfinder"
        case .undo: return "arrow.uturn.backward"
        case .redo: return "arrow.uturn.forward"
        case .pin: return "pin"
        case .airDrop: return "airplayaudio"
        case .copyKeep: return "doc.on.doc"
        case .save: return "square.and.arrow.down"
        case .saveAs: return "folder.badge.plus"
        default: return "circle"
        }
    }

    public var shortcutHint: String {
        if let tool = annotationTool { return tool.defaultKeyHint }
        switch self {
        case .ocr: return ""
        case .qr: return ""
        case .undo: return "⌘Z"
        case .redo: return "⇧⌘Z"
        case .pin: return "P"
        case .airDrop: return ""
        case .copyKeep: return ""
        case .save: return "⌘S"
        case .saveAs: return "⇧⌘S"
        default: return ""
        }
    }

    public var defaultPlacement: CaptureToolPlacement {
        switch self {
        case .rect, .ellipse, .line, .arrow, .brush, .highlight, .text, .number, .mosaic, .ocr, .qr, .undo, .redo, .pin:
            return .toolbar
        case .airDrop, .copyKeep, .save, .saveAs:
            return .menu
        }
    }

    public static var annotationItems: [CaptureToolbarItemID] {
        [.rect, .ellipse, .line, .arrow, .brush, .highlight, .text, .number, .mosaic]
    }

    public static var actionItems: [CaptureToolbarItemID] {
        [.ocr, .qr, .undo, .redo, .pin, .airDrop, .copyKeep, .save, .saveAs]
    }
}

public struct CaptureConfig: Codable, Equatable, Sendable {
    public var showCrosshair: Bool
    public var showMagnifier: Bool
    public var captureCursor: Bool
    public var playSound: Bool
    public var rightClickToCancel: Bool
    public var addBorder1px: Bool
    public var defaultCornerRadius: CGFloat
    public var defaultMosaicStyle: CaptureMosaicStyle
    public var imageFormat: CaptureImageFormat
    public var saveDirectoryPath: String
    public var doubleClickAction: CaptureFinishAction
    public var finishAction: CaptureFinishAction
    public var delaySeconds: Int
    public var toolPlacements: [String: CaptureToolPlacement]

    public static let validDelayOptions: [Int] = [0, 3, 5]

    public static var defaultSaveDirectoryPath: String {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Desktop", isDirectory: true).path
    }

    public static func defaultPlacements() -> [String: CaptureToolPlacement] {
        var map: [String: CaptureToolPlacement] = [:]
        for item in CaptureToolbarItemID.allCases {
            map[item.rawValue] = item.defaultPlacement
        }
        return map
    }

    public init(
        showCrosshair: Bool = true,
        showMagnifier: Bool = true,
        captureCursor: Bool = false,
        playSound: Bool = true,
        rightClickToCancel: Bool = true,
        addBorder1px: Bool = false,
        defaultCornerRadius: CGFloat = 0,
        defaultMosaicStyle: CaptureMosaicStyle = .pixelate,
        imageFormat: CaptureImageFormat = .png,
        saveDirectoryPath: String = CaptureConfig.defaultSaveDirectoryPath,
        doubleClickAction: CaptureFinishAction = .copy,
        finishAction: CaptureFinishAction = .copy,
        delaySeconds: Int = 0,
        toolPlacements: [String: CaptureToolPlacement] = CaptureConfig.defaultPlacements()
    ) {
        self.showCrosshair = showCrosshair
        self.showMagnifier = showMagnifier
        self.captureCursor = captureCursor
        self.playSound = playSound
        self.rightClickToCancel = rightClickToCancel
        self.addBorder1px = addBorder1px
        self.defaultCornerRadius = max(0, min(28, defaultCornerRadius))
        self.defaultMosaicStyle = defaultMosaicStyle
        self.imageFormat = imageFormat
        self.saveDirectoryPath = saveDirectoryPath.isEmpty ? Self.defaultSaveDirectoryPath : saveDirectoryPath
        self.doubleClickAction = doubleClickAction
        self.finishAction = finishAction
        self.delaySeconds = Self.validDelayOptions.contains(delaySeconds) ? delaySeconds : 0
        var merged = Self.defaultPlacements()
        if let legacyOCR = toolPlacements["ocrQR"], toolPlacements[CaptureToolbarItemID.ocr.rawValue] == nil {
            merged[CaptureToolbarItemID.ocr.rawValue] = legacyOCR
        }
        for (k, v) in toolPlacements where k != "ocrQR" {
            merged[k] = v
        }
        if merged[CaptureToolbarItemID.qr.rawValue] == nil {
            merged[CaptureToolbarItemID.qr.rawValue] = .toolbar
        }
        self.toolPlacements = merged
    }

    public func placement(for item: CaptureToolbarItemID) -> CaptureToolPlacement {
        toolPlacements[item.rawValue] ?? item.defaultPlacement
    }

    public mutating func setPlacement(_ placement: CaptureToolPlacement, for item: CaptureToolbarItemID) {
        toolPlacements[item.rawValue] = placement
    }

    public mutating func resetToolPlacements() {
        toolPlacements = Self.defaultPlacements()
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.showCrosshair = try c.decodeIfPresent(Bool.self, forKey: .showCrosshair) ?? true
        self.showMagnifier = try c.decodeIfPresent(Bool.self, forKey: .showMagnifier) ?? true
        self.captureCursor = try c.decodeIfPresent(Bool.self, forKey: .captureCursor) ?? false
        self.playSound = try c.decodeIfPresent(Bool.self, forKey: .playSound) ?? true
        self.rightClickToCancel = try c.decodeIfPresent(Bool.self, forKey: .rightClickToCancel) ?? true
        self.addBorder1px = try c.decodeIfPresent(Bool.self, forKey: .addBorder1px) ?? false
        self.defaultCornerRadius = max(0, min(28, try c.decodeIfPresent(CGFloat.self, forKey: .defaultCornerRadius) ?? 0))
        self.defaultMosaicStyle = try c.decodeIfPresent(CaptureMosaicStyle.self, forKey: .defaultMosaicStyle) ?? .pixelate
        self.imageFormat = try c.decodeIfPresent(CaptureImageFormat.self, forKey: .imageFormat) ?? .png
        let savedPath = try c.decodeIfPresent(String.self, forKey: .saveDirectoryPath) ?? Self.defaultSaveDirectoryPath
        self.saveDirectoryPath = savedPath.isEmpty ? Self.defaultSaveDirectoryPath : savedPath
        self.doubleClickAction = try c.decodeIfPresent(CaptureFinishAction.self, forKey: .doubleClickAction) ?? .copy
        self.finishAction = try c.decodeIfPresent(CaptureFinishAction.self, forKey: .finishAction) ?? .copy
        let rawDelay = try c.decodeIfPresent(Int.self, forKey: .delaySeconds) ?? 0
        self.delaySeconds = Self.validDelayOptions.contains(rawDelay) ? rawDelay : 0
        var merged = Self.defaultPlacements()
        if let saved = try c.decodeIfPresent([String: CaptureToolPlacement].self, forKey: .toolPlacements) {
            if let legacyOCR = saved["ocrQR"], saved[CaptureToolbarItemID.ocr.rawValue] == nil {
                merged[CaptureToolbarItemID.ocr.rawValue] = legacyOCR
            }
            for (k, v) in saved where k != "ocrQR" {
                merged[k] = v
            }
        }
        if merged[CaptureToolbarItemID.qr.rawValue] == nil {
            merged[CaptureToolbarItemID.qr.rawValue] = .toolbar
        }
        self.toolPlacements = merged
    }
}

// MARK: - Annotation Model (Backward-Compatible + Rich Vector / Text / Number / Mosaic)

public struct CaptureAnnotation: Equatable, Sendable {
    public let tool: CaptureAnnotationTool
    public var start: CGPoint // normalized in image rect (0...1, Quartz bottom-left origin)
    public var end: CGPoint
    public var points: [CGPoint] // normalized points for `.brush` / `.highlight` freehand
    public var text: String?
    public var number: Int?
    public var colorHex: String
    public var lineWidth: CGFloat
    public var mosaicStyle: CaptureMosaicStyle = .pixelate

    public static let paletteHexes: [String] = [
        "#EF4444", // Red
        "#F97316", // Orange
        "#FACC15", // Yellow
        "#22C55E", // Green
        "#3B82F6", // Blue
        "#FFFFFF"  // White
    ]

    public static let strokeWidths: [CGFloat] = [2.0, 3.0, 5.0]

    /// Backward-compatible initializer preserving existing unit test contract (`2.5pt` red stroke).
    public init(
        tool: CaptureAnnotationTool,
        start: CGPoint,
        end: CGPoint,
        points: [CGPoint] = [],
        text: String? = nil,
        number: Int? = nil,
        colorHex: String = "#EF4444",
        lineWidth: CGFloat = 2.5,
        mosaicStyle: CaptureMosaicStyle = .pixelate
    ) {
        self.tool = tool
        self.start = start
        self.end = end
        self.points = points
        self.text = text
        self.number = number
        self.colorHex = colorHex
        self.lineWidth = lineWidth
        self.mosaicStyle = mosaicStyle
    }
}

// MARK: - Pure Retina Renderer (9 Annotation Tools + Mosaic + Rounded Corners + 1px Border)

public enum CaptureRenderer {
    public nonisolated static func cgColor(fromHex hex: String, alpha: CGFloat = 1.0) -> CGColor {
        let cleaned = hex.trimmingCharacters(in: CharacterSet(charactersIn: "# "))
        guard cleaned.count == 6, let value = UInt32(cleaned, radix: 16) else {
            return CGColor(red: 0.94, green: 0.27, blue: 0.27, alpha: alpha)
        }
        let r = CGFloat((value >> 16) & 0xFF) / 255.0
        let g = CGFloat((value >> 8) & 0xFF) / 255.0
        let b = CGFloat(value & 0xFF) / 255.0
        return CGColor(red: r, green: g, blue: b, alpha: alpha)
    }

    public nonisolated static func nsColor(fromHex hex: String, alpha: CGFloat = 1.0) -> NSColor {
        NSColor(cgColor: cgColor(fromHex: hex, alpha: alpha)) ?? NSColor.systemRed.withAlphaComponent(alpha)
    }

    /// Composites all annotations, optional rounded corner clipping, and optional 1px border
    /// onto `cgImage` at exact native Retina `pixelScale`.
    public nonisolated static func composite(
        annotations: [CaptureAnnotation],
        onto cgImage: CGImage,
        pixelScale: CGFloat = 2.0,
        cornerRadius: CGFloat = 0,
        addBorder1px: Bool = false
    ) -> CGImage {
        let width = cgImage.width
        let height = cgImage.height
        guard width > 0, height > 0 else { return cgImage }

        let colorSpace = cgImage.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return cgImage
        }

        let bounds = CGRect(x: 0, y: 0, width: width, height: height)
        let scale = max(1.0, pixelScale)
        let clampedCornerPx = min(CGFloat(min(width, height)) * 0.45, max(0, cornerRadius) * scale)

        // Optional outer rounded-corner clipping
        if clampedCornerPx > 0.5 {
            let clipPath = CGPath(
                roundedRect: bounds,
                cornerWidth: clampedCornerPx,
                cornerHeight: clampedCornerPx,
                transform: nil
            )
            ctx.addPath(clipPath)
            ctx.clip()
        }

        ctx.draw(cgImage, in: bounds)

        // Lazy mosaic source images (computed once per parameter only if `.mosaic` annotations exist)
        var pixellatedCache: [Int: CGImage] = [:]
        func pixellatedImage(blockPx: Int) -> CGImage? {
            if let hit = pixellatedCache[blockPx] { return hit }
            let ciInput = CIImage(cgImage: cgImage)
            let clamped = ciInput.clampedToExtent()
            guard let filter = CIFilter(name: "CIPixellate") else { return nil }
            filter.setValue(clamped, forKey: kCIInputImageKey)
            filter.setValue(CGFloat(max(6, blockPx)), forKey: kCIInputScaleKey)
            guard let out = filter.outputImage?.cropped(to: ciInput.extent) else { return nil }
            let ciCtx = CIContext(options: [.useSoftwareRenderer: false])
            if let rendered = ciCtx.createCGImage(out, from: ciInput.extent) {
                pixellatedCache[blockPx] = rendered
                return rendered
            }
            return nil
        }

        var frostedCache: [Int: CGImage] = [:]
        func frostedImage(radiusPx: CGFloat) -> CGImage? {
            let key = max(1, Int(round(radiusPx * 10)))
            if let hit = frostedCache[key] { return hit }
            let ciInput = CIImage(cgImage: cgImage)
            let clamped = ciInput.clampedToExtent()
            guard let filter = CIFilter(name: "CIGaussianBlur") else { return nil }
            filter.setValue(clamped, forKey: kCIInputImageKey)
            filter.setValue(radiusPx, forKey: kCIInputRadiusKey)
            guard let out = filter.outputImage?.cropped(to: ciInput.extent) else { return nil }
            let ciCtx = CIContext(options: [.useSoftwareRenderer: false])
            if let rendered = ciCtx.createCGImage(out, from: ciInput.extent) {
                frostedCache[key] = rendered
                return rendered
            }
            return nil
        }

        for ann in annotations {
            let p1 = CGPoint(x: ann.start.x * CGFloat(width), y: ann.start.y * CGFloat(height))
            let p2 = CGPoint(x: ann.end.x * CGFloat(width), y: ann.end.y * CGFloat(height))
            let strokeWidth = max(1.5, ann.lineWidth) * scale
            let arrowHeadLength = max(10.0, ann.lineWidth * 4.8) * scale

            switch ann.tool {
            case .none:
                break

            case .rect:
                let r = CGRect(
                    x: min(p1.x, p2.x),
                    y: min(p1.y, p2.y),
                    width: abs(p2.x - p1.x),
                    height: abs(p2.y - p1.y)
                )
                ctx.setStrokeColor(cgColor(fromHex: ann.colorHex))
                ctx.setLineWidth(strokeWidth)
                ctx.setLineJoin(.round)
                ctx.stroke(r)

            case .ellipse:
                let r = CGRect(
                    x: min(p1.x, p2.x),
                    y: min(p1.y, p2.y),
                    width: abs(p2.x - p1.x),
                    height: abs(p2.y - p1.y)
                )
                ctx.setStrokeColor(cgColor(fromHex: ann.colorHex))
                ctx.setLineWidth(strokeWidth)
                ctx.strokeEllipse(in: r)

            case .line:
                ctx.setStrokeColor(cgColor(fromHex: ann.colorHex))
                ctx.setLineWidth(strokeWidth)
                ctx.setLineCap(.round)
                ctx.move(to: p1)
                ctx.addLine(to: p2)
                ctx.strokePath()

            case .arrow:
                let col = cgColor(fromHex: ann.colorHex)
                ctx.setStrokeColor(col)
                ctx.setFillColor(col)
                ctx.setLineWidth(strokeWidth)
                ctx.setLineCap(.round)
                ctx.move(to: p1)
                ctx.addLine(to: p2)
                ctx.strokePath()

                let angle = atan2(p2.y - p1.y, p2.x - p1.x)
                let headAngle: CGFloat = .pi / 6
                let a1 = CGPoint(
                    x: p2.x - arrowHeadLength * cos(angle - headAngle),
                    y: p2.y - arrowHeadLength * sin(angle - headAngle)
                )
                let a2 = CGPoint(
                    x: p2.x - arrowHeadLength * cos(angle + headAngle),
                    y: p2.y - arrowHeadLength * sin(angle + headAngle)
                )
                ctx.move(to: p2)
                ctx.addLine(to: a1)
                ctx.addLine(to: a2)
                ctx.closePath()
                ctx.fillPath()

            case .brush:
                let pts = ann.points.isEmpty ? [ann.start, ann.end] : ann.points
                guard pts.count >= 2 else { continue }
                ctx.setStrokeColor(cgColor(fromHex: ann.colorHex))
                ctx.setLineWidth(strokeWidth)
                ctx.setLineCap(.round)
                ctx.setLineJoin(.round)
                ctx.beginPath()
                ctx.move(to: CGPoint(x: pts[0].x * CGFloat(width), y: pts[0].y * CGFloat(height)))
                for pt in pts.dropFirst() {
                    ctx.addLine(to: CGPoint(x: pt.x * CGFloat(width), y: pt.y * CGFloat(height)))
                }
                ctx.strokePath()

            case .highlight:
                if ann.points.count >= 2 {
                    ctx.setStrokeColor(cgColor(fromHex: ann.colorHex == "#EF4444" ? "#FACC15" : ann.colorHex, alpha: 0.36))
                    ctx.setLineWidth(max(12.0, ann.lineWidth * 5.0) * scale)
                    ctx.setLineCap(.round)
                    ctx.setLineJoin(.round)
                    ctx.beginPath()
                    ctx.move(to: CGPoint(x: ann.points[0].x * CGFloat(width), y: ann.points[0].y * CGFloat(height)))
                    for pt in ann.points.dropFirst() {
                        ctx.addLine(to: CGPoint(x: pt.x * CGFloat(width), y: pt.y * CGFloat(height)))
                    }
                    ctx.strokePath()
                } else {
                    let r = CGRect(
                        x: min(p1.x, p2.x),
                        y: min(p1.y, p2.y),
                        width: abs(p2.x - p1.x),
                        height: abs(p2.y - p1.y)
                    )
                    ctx.setFillColor(cgColor(fromHex: ann.colorHex == "#EF4444" ? "#FACC15" : ann.colorHex, alpha: 0.36))
                    ctx.fill(r)
                }

            case .mosaic:
                let r = CGRect(
                    x: min(p1.x, p2.x),
                    y: min(p1.y, p2.y),
                    width: abs(p2.x - p1.x),
                    height: abs(p2.y - p1.y)
                )
                guard r.width >= 2, r.height >= 2 else { continue }
                switch ann.mosaicStyle {
                case .pixelate:
                    let blockPx = Int(round(max(8.0, ann.lineWidth * 4.0) * scale))
                    if let mosaicImg = pixellatedImage(blockPx: blockPx) {
                        ctx.saveGState()
                        ctx.clip(to: r)
                        ctx.draw(mosaicImg, in: bounds)
                        ctx.restoreGState()
                    }
                case .frostedGlass:
                    let radiusPx = max(8.0, ann.lineWidth * 4.5) * scale
                    if let blurImg = frostedImage(radiusPx: radiusPx) {
                        ctx.saveGState()
                        ctx.clip(to: r)
                        ctx.draw(blurImg, in: bounds)
                        ctx.setFillColor(CGColor(gray: 1.0, alpha: 0.08))
                        ctx.fill(r)
                        ctx.restoreGState()
                    }
                }

            case .number:
                let num = ann.number ?? 1
                let diameter = max(24.0, ann.lineWidth * 8.5) * scale
                let badgeRect = CGRect(
                    x: p1.x - diameter / 2,
                    y: p1.y - diameter / 2,
                    width: diameter,
                    height: diameter
                )
                ctx.saveGState()
                ctx.setShadow(offset: CGSize(width: 0, height: -1 * scale), blur: 3 * scale, color: CGColor(gray: 0, alpha: 0.35))
                ctx.setFillColor(cgColor(fromHex: ann.colorHex))
                ctx.fillEllipse(in: badgeRect)
                ctx.restoreGState()

                ctx.setStrokeColor(CGColor(gray: 1, alpha: 0.92))
                ctx.setLineWidth(1.5 * scale)
                ctx.strokeEllipse(in: badgeRect.insetBy(dx: 0.75 * scale, dy: 0.75 * scale))

                let textColor: NSColor = (ann.colorHex.uppercased() == "#FFFFFF" || ann.colorHex.uppercased() == "#FACC15")
                    ? NSColor.black
                    : NSColor.white
                let fontSize = diameter * 0.54
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: NSFont.monospacedDigitSystemFont(ofSize: fontSize, weight: .bold),
                    .foregroundColor: textColor
                ]
                let attrStr = NSAttributedString(string: "\(num)", attributes: attrs)
                let strSize = attrStr.size()
                let drawPt = CGPoint(
                    x: badgeRect.midX - strSize.width / 2,
                    y: badgeRect.midY - strSize.height / 2
                )
                let prev = NSGraphicsContext.current
                NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
                attrStr.draw(at: drawPt)
                NSGraphicsContext.current = prev

            case .text:
                guard let rawText = ann.text, !rawText.isEmpty else { continue }
                let fontSize = max(14.0, ann.lineWidth * 6.0) * scale
                let shadow = NSShadow()
                shadow.shadowOffset = NSSize(width: 0, height: -1 * scale)
                shadow.shadowBlurRadius = 2.5 * scale
                shadow.shadowColor = NSColor.black.withAlphaComponent(0.55)
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: NSFont.systemFont(ofSize: fontSize, weight: .semibold),
                    .foregroundColor: nsColor(fromHex: ann.colorHex),
                    .shadow: shadow
                ]
                let attrStr = NSAttributedString(string: rawText, attributes: attrs)
                let prev = NSGraphicsContext.current
                NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
                attrStr.draw(at: p1)
                NSGraphicsContext.current = prev
            }
        }

        // Optional crisp 1px outer border
        if addBorder1px {
            let lineW = max(1.0, scale)
            let insetRect = bounds.insetBy(dx: lineW / 2, dy: lineW / 2)
            ctx.setStrokeColor(CGColor(gray: 0.5, alpha: 0.45))
            ctx.setLineWidth(lineW)
            if clampedCornerPx > 0.5 {
                let borderPath = CGPath(
                    roundedRect: insetRect,
                    cornerWidth: max(0, clampedCornerPx - lineW / 2),
                    cornerHeight: max(0, clampedCornerPx - lineW / 2),
                    transform: nil
                )
                ctx.addPath(borderPath)
                ctx.strokePath()
            } else {
                ctx.stroke(insetRect)
            }
        }

        return ctx.makeImage() ?? cgImage
    }

    public nonisolated static func writeImage(
        _ cgImage: CGImage,
        to url: URL,
        format: CaptureImageFormat,
        scaleFactor: CGFloat = 2.0
    ) throws {
        let rep = CaptureModule.makeScaledBitmapRep(for: cgImage, scaleFactor: scaleFactor)
        let data: Data?
        switch format {
        case .png:
            data = rep.representation(using: .png, properties: [:])
        case .jpeg:
            data = rep.representation(using: .jpeg, properties: [.compressionFactor: 0.92])
        }
        guard let bytes = data else {
            throw KKError("\(format.displayTitle) 编码失败")
        }
        try bytes.write(to: url, options: .atomic)
    }
}
