import AppKit
import SwiftUI

// MARK: - Design System Tokens

public enum KKTheme {
    /// Restrained Slate/Blue primary accent (#2563EB light / #3B82F6 dark)
    public static let accentNSColor = NSColor(name: nil) { appearance in
        if appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua {
            return NSColor(srgbRed: 0.231, green: 0.510, blue: 0.965, alpha: 1.0) // #3B82F6
        } else {
            return NSColor(srgbRed: 0.145, green: 0.388, blue: 0.922, alpha: 1.0) // #2563EB
        }
    }

    public static let accent = Color(nsColor: accentNSColor)
    public static let accentSubtle = Color(nsColor: accentNSColor).opacity(0.10)

    // Neutral macOS system surfaces (main window content layer — NEVER Liquid Glass)
    public static let windowBackground = Color(nsColor: .windowBackgroundColor)
    public static let surfaceBackground = Color(nsColor: .controlBackgroundColor)
    public static let elevatedBackground = Color(nsColor: .textBackgroundColor)
    public static let sidebarBackground = Color(nsColor: .windowBackgroundColor)
    public static let border = Color(nsColor: .separatorColor)
    public static let hairlineSeparator = Color(nsColor: .separatorColor).opacity(0.55)

    // Adaptive translucent platters for inside floating Liquid Glass panels (e.g. Control Center / Spotlight).
    // NEVER use opaque controlBackgroundColor inside a floating Liquid Glass panel.
    public static let glassPlatterFill = Color.primary.opacity(0.07)
    public static let glassPlatterHover = Color.primary.opacity(0.11)
    public static let glassPlatterBorder = Color.primary.opacity(0.09)

    // Typography colors
    public static let textPrimary = Color(nsColor: .labelColor)
    public static let textSecondary = Color(nsColor: .secondaryLabelColor)
    public static let textTertiary = Color(nsColor: .tertiaryLabelColor)

    // Semantic state colors (used strictly for real live states)
    public static let statusOnline = Color(nsColor: .systemGreen)
    public static let statusWarning = Color(nsColor: .systemOrange)
    public static let statusDanger = Color(nsColor: .systemRed)
    public static let statusOffline = Color(nsColor: .tertiaryLabelColor)
}

// MARK: - Typography (Max 4 Sizes: 18/13/13/11, Max 3 Weights: 400/500/600, Zero Negative Chinese Tracking)

public enum KKFont {
    /// Page / Main Title — 18pt Semibold (600)
    public static let title = Font.system(size: 18, weight: .semibold)
    /// Section Heading — 13pt Semibold (600)
    public static let section = Font.system(size: 13, weight: .semibold)
    /// Body Emphasized — 13pt Medium (500)
    public static let bodyMedium = Font.system(size: 13, weight: .medium)
    /// Body Default — 13pt Regular (400)
    public static let body = Font.system(size: 13, weight: .regular)
    /// Meta / Label Emphasized — 11pt Medium (500)
    public static let metaMedium = Font.system(size: 11, weight: .medium)
    /// Meta / Helper — 11pt Regular (400)
    public static let meta = Font.system(size: 11, weight: .regular)

    // Tabular-nums variants for all live metrics, timers, temps, RPMs, speeds, ports
    public static let titleNumeric = Font.system(size: 18, weight: .semibold).monospacedDigit()
    public static let sectionNumeric = Font.system(size: 13, weight: .semibold).monospacedDigit()
    public static let bodyNumeric = Font.system(size: 13, weight: .regular).monospacedDigit()
    public static let bodyMediumNumeric = Font.system(size: 13, weight: .medium).monospacedDigit()
    public static let metaNumeric = Font.system(size: 11, weight: .regular).monospacedDigit()
    public static let metaMediumNumeric = Font.system(size: 11, weight: .medium).monospacedDigit()

    // Monospaced for MAC addresses, ports, shortcuts, code/JSON snippets
    public static let monoBody = Font.system(size: 13, weight: .regular, design: .monospaced)
    public static let monoMeta = Font.system(size: 11, weight: .regular, design: .monospaced)
    public static let monoBodyNumeric = Font.system(size: 13, weight: .regular, design: .monospaced).monospacedDigit()
    public static let monoMetaNumeric = Font.system(size: 11, weight: .regular, design: .monospaced).monospacedDigit()
}

// MARK: - Spacing & Concentric Corner Geometry (4px Grid)

public enum KKSpace {
    public static let xs: CGFloat = 4
    public static let sm: CGFloat = 8
    public static let md: CGFloat = 12
    public static let lg: CGFloat = 16
    public static let xl: CGFloat = 20
    public static let xxl: CGFloat = 24

    public static let workspacePadding: CGFloat = 16
    public static let formMaxWidth: CGFloat = 400

    /// Concentric continuous corner tokens:
    /// - Floating panels / popovers / Spotlight: 16–20pt (`radiusFloatingPanel`)
    /// - Grouped containers / Control Center platters: 12–14pt (`radiusGroup`, `radiusMedium`)
    /// - Nested inner elements: `concentricRadius(outer:inset:)` -> `max(6, R_outer - padding)`
    public static let radiusSmall: CGFloat = 8
    public static let radiusMedium: CGFloat = 12
    public static let radiusLarge: CGFloat = 16
    public static let radiusFloatingPanel: CGFloat = 18
    public static let radiusGroup: CGFloat = 12
    public static let radiusInner: CGFloat = 8
    public static let platterSpacing: CGFloat = 10

    /// Concentric inner corner radius helper: `max(6, outer - inset)`.
    public static func concentricRadius(outer: CGFloat, inset: CGFloat) -> CGFloat {
        max(6, outer - inset)
    }
}

// MARK: - Native Liquid Glass Style

public enum KKGlassStyle: Equatable, Sendable {
    case regular
    case clear

    @available(macOS 26.0, *)
    public var swiftUIGlass: Glass {
        switch self {
        case .regular: return .regular
        case .clear: return .clear
        }
    }

    @available(macOS 26.0, *)
    public var appKitStyle: NSGlassEffectView.Style {
        switch self {
        case .regular: return .regular
        case .clear: return .clear
        }
    }
}

// MARK: - AppKit Native Liquid Glass Host (Floating Overlays ONLY)

/// AppKit factory for macOS 26+ `NSGlassEffectView` and `NSGlassEffectContainerView` with smooth macOS 14/15
/// `NSVisualEffectView` fallback.
///
/// - Important: Always assigns `glassView.contentView = ...` and NEVER calls `addSubview` on `NSGlassEffectView`.
/// - Important: Use ONLY for floating desktop overlays (`MenuBarController`, `ClipboardPanel`, `HUDToast`, Leader HUD).
@MainActor
public enum KKAppKitGlassHost {
    /// Wraps an AppKit `contentView` inside a native `NSGlassEffectView` on macOS 26+ (or rounded `NSVisualEffectView`
    /// on macOS 14/15). Strictly assigns `glassView.contentView = contentView`.
    public static func makeGlassView(
        contentView: NSView,
        cornerRadius: CGFloat = KKSpace.radiusFloatingPanel,
        style: KKGlassStyle = .regular,
        isInteractive: Bool = false,
        tintColor: NSColor? = nil,
        fallbackMaterial: NSVisualEffectView.Material = .hudWindow
    ) -> NSView {
        if #available(macOS 26.0, *) {
            let glassView = NSGlassEffectView()
            glassView.style = style.appKitStyle
            glassView.cornerRadius = cornerRadius
            glassView.tintColor = tintColor
            if #available(macOS 27.0, *) {
                glassView.effectIsInteractive = isInteractive
            }
            if cornerRadius > 0 {
                glassView.wantsLayer = true
                glassView.layer?.cornerRadius = cornerRadius
                glassView.layer?.cornerCurve = .continuous
                glassView.layer?.masksToBounds = true
            }
            contentView.wantsLayer = true
            contentView.layer?.backgroundColor = NSColor.clear.cgColor
            if cornerRadius > 0 {
                contentView.layer?.cornerRadius = cornerRadius
                contentView.layer?.cornerCurve = .continuous
                contentView.layer?.masksToBounds = true
            }
            contentView.translatesAutoresizingMaskIntoConstraints = true
            contentView.autoresizingMask = [.width, .height]
            contentView.frame = glassView.bounds
            glassView.contentView = contentView
            return glassView
        } else {
            return makeFallbackVisualEffectView(
                contentView: contentView,
                cornerRadius: cornerRadius,
                material: fallbackMaterial
            )
        }
    }

    /// Wraps an AppKit `contentView` inside `NSGlassEffectContainerView` on macOS 26+ to merge adjacent glass
    /// descendants into a single render pass.
    public static func makeGlassContainer(
        spacing: CGFloat = KKSpace.sm,
        contentView: NSView
    ) -> NSView {
        if #available(macOS 26.0, *) {
            let container = NSGlassEffectContainerView()
            container.spacing = spacing
            contentView.translatesAutoresizingMaskIntoConstraints = true
            contentView.autoresizingMask = [.width, .height]
            contentView.frame = container.bounds
            container.contentView = contentView
            return container
        } else {
            return contentView
        }
    }

    /// Creates a rounded `NSVisualEffectView` container for macOS 14/15 fallback.
    private static func makeFallbackVisualEffectView(
        contentView: NSView,
        cornerRadius: CGFloat,
        material: NSVisualEffectView.Material
    ) -> NSVisualEffectView {
        let effectView = NSVisualEffectView()
        effectView.material = material
        effectView.blendingMode = .behindWindow
        effectView.state = .active
        if cornerRadius > 0 {
            effectView.wantsLayer = true
            effectView.layer?.cornerRadius = cornerRadius
            effectView.layer?.cornerCurve = .continuous
            effectView.layer?.masksToBounds = true
            effectView.maskImage = KKVisualEffectView.roundedMaskImage(cornerRadius: cornerRadius)
        }
        contentView.translatesAutoresizingMaskIntoConstraints = false
        effectView.addSubview(contentView)
        NSLayoutConstraint.activate([
            contentView.leadingAnchor.constraint(equalTo: effectView.leadingAnchor),
            contentView.trailingAnchor.constraint(equalTo: effectView.trailingAnchor),
            contentView.topAnchor.constraint(equalTo: effectView.topAnchor),
            contentView.bottomAnchor.constraint(equalTo: effectView.bottomAnchor)
        ])
        return effectView
    }
}

/// AppKit `NSView` wrapper hosting a SwiftUI view inside native macOS 26+ `NSGlassEffectView` (via `contentView`,
/// never `addSubview`) with macOS 14/15 `NSVisualEffectView` fallback.
///
/// Use for borderless floating panels (`HUDToast`, `LeaderKey` overlay, floating popups).
@MainActor
public final class KKGlassHostingView<Content: View>: NSView {
    public let hostingView: NSHostingView<Content>
    private let glassContainerView: NSView

    public var rootView: Content {
        get { hostingView.rootView }
        set { hostingView.rootView = newValue }
    }

    public init(
        rootView: Content,
        cornerRadius: CGFloat = KKSpace.radiusFloatingPanel,
        style: KKGlassStyle = .regular,
        isInteractive: Bool = false,
        tintColor: NSColor? = nil,
        fallbackMaterial: NSVisualEffectView.Material = .hudWindow
    ) {
        let hosting = NSHostingView(rootView: rootView)
        hosting.wantsLayer = true
        hosting.layer?.backgroundColor = NSColor.clear.cgColor
        self.hostingView = hosting
        self.glassContainerView = KKAppKitGlassHost.makeGlassView(
            contentView: hosting,
            cornerRadius: cornerRadius,
            style: style,
            isInteractive: isInteractive,
            tintColor: tintColor,
            fallbackMaterial: fallbackMaterial
        )
        super.init(frame: .zero)

        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
        if cornerRadius > 0 {
            layer?.cornerRadius = cornerRadius
            layer?.cornerCurve = .continuous
            layer?.masksToBounds = true
        }
        glassContainerView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(glassContainerView)
        NSLayoutConstraint.activate([
            glassContainerView.leadingAnchor.constraint(equalTo: leadingAnchor),
            glassContainerView.trailingAnchor.constraint(equalTo: trailingAnchor),
            glassContainerView.topAnchor.constraint(equalTo: topAnchor),
            glassContainerView.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public override var fittingSize: NSSize {
        hostingView.fittingSize
    }

    public override var intrinsicContentSize: NSSize {
        hostingView.intrinsicContentSize
    }

    public func updateGlass(
        cornerRadius: CGFloat? = nil,
        style: KKGlassStyle? = nil,
        isInteractive: Bool? = nil,
        tintColor: NSColor?? = nil
    ) {
        if #available(macOS 26.0, *), let glassView = glassContainerView as? NSGlassEffectView {
            if let cornerRadius {
                glassView.cornerRadius = cornerRadius
                glassView.wantsLayer = true
                glassView.layer?.cornerRadius = cornerRadius
                glassView.layer?.cornerCurve = .continuous
                glassView.layer?.masksToBounds = cornerRadius > 0
                hostingView.wantsLayer = true
                hostingView.layer?.cornerRadius = cornerRadius
                hostingView.layer?.cornerCurve = .continuous
                hostingView.layer?.masksToBounds = cornerRadius > 0
                layer?.cornerRadius = cornerRadius
                layer?.cornerCurve = .continuous
                layer?.masksToBounds = cornerRadius > 0
            }
            if let style { glassView.style = style.appKitStyle }
            if let tintColor { glassView.tintColor = tintColor }
            if #available(macOS 27.0, *), let isInteractive {
                glassView.effectIsInteractive = isInteractive
            }
        } else if let effectView = glassContainerView as? NSVisualEffectView, let cornerRadius {
            effectView.wantsLayer = true
            effectView.layer?.cornerRadius = cornerRadius
            effectView.layer?.cornerCurve = .continuous
            effectView.layer?.masksToBounds = cornerRadius > 0
            effectView.maskImage = cornerRadius > 0
                ? KKVisualEffectView.roundedMaskImage(cornerRadius: cornerRadius)
                : nil
            layer?.cornerRadius = cornerRadius
            layer?.cornerCurve = .continuous
            layer?.masksToBounds = cornerRadius > 0
        }
    }
}

/// AppKit `NSViewController` hosting a SwiftUI view inside native macOS 26+ `NSGlassEffectView` (via `contentView`,
/// never `addSubview`) with macOS 14/15 `NSVisualEffectView` fallback.
///
/// Ideal for `NSPanel.contentViewController` (`ClipboardPanel`) and `NSPopover.contentViewController` (`MenuBarController`).
@MainActor
public final class KKGlassHostingController<Content: View>: NSViewController {
    public let hostingView: NSHostingView<Content>
    private let cornerRadius: CGFloat
    private let style: KKGlassStyle
    private let isInteractive: Bool
    private let tintColor: NSColor?
    private let fallbackMaterial: NSVisualEffectView.Material
    private var glassRootView: NSView?

    public var rootView: Content {
        get { hostingView.rootView }
        set { hostingView.rootView = newValue }
    }

    public var fittingSize: NSSize {
        hostingView.fittingSize
    }

    public init(
        rootView: Content,
        cornerRadius: CGFloat = KKSpace.radiusFloatingPanel,
        style: KKGlassStyle = .regular,
        isInteractive: Bool = false,
        tintColor: NSColor? = nil,
        fallbackMaterial: NSVisualEffectView.Material = .popover
    ) {
        let hosting = NSHostingView(rootView: rootView)
        hosting.wantsLayer = true
        hosting.layer?.backgroundColor = NSColor.clear.cgColor
        self.hostingView = hosting
        self.cornerRadius = cornerRadius
        self.style = style
        self.isInteractive = isInteractive
        self.tintColor = tintColor
        self.fallbackMaterial = fallbackMaterial
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public override func loadView() {
        let root = KKAppKitGlassHost.makeGlassView(
            contentView: hostingView,
            cornerRadius: cornerRadius,
            style: style,
            isInteractive: isInteractive,
            tintColor: tintColor,
            fallbackMaterial: fallbackMaterial
        )
        self.glassRootView = root
        self.view = root
    }

    public func updateGlass(
        cornerRadius: CGFloat? = nil,
        style: KKGlassStyle? = nil,
        isInteractive: Bool? = nil,
        tintColor: NSColor?? = nil
    ) {
        if #available(macOS 26.0, *), let glassView = glassRootView as? NSGlassEffectView {
            if let cornerRadius {
                glassView.cornerRadius = cornerRadius
                glassView.wantsLayer = true
                glassView.layer?.cornerRadius = cornerRadius
                glassView.layer?.cornerCurve = .continuous
                glassView.layer?.masksToBounds = cornerRadius > 0
                hostingView.wantsLayer = true
                hostingView.layer?.cornerRadius = cornerRadius
                hostingView.layer?.cornerCurve = .continuous
                hostingView.layer?.masksToBounds = cornerRadius > 0
            }
            if let style { glassView.style = style.appKitStyle }
            if let tintColor { glassView.tintColor = tintColor }
            if #available(macOS 27.0, *), let isInteractive {
                glassView.effectIsInteractive = isInteractive
            }
        }
    }
}

// MARK: - Legacy Floating Overlay Backdrop (Preserved for macOS 14/15 & Backward Compatibility)

public struct KKVisualEffectView: NSViewRepresentable {
    public let material: NSVisualEffectView.Material
    public let blendingMode: NSVisualEffectView.BlendingMode
    public let state: NSVisualEffectView.State
    public let cornerRadius: CGFloat?

    public init(
        material: NSVisualEffectView.Material = .hudWindow,
        blendingMode: NSVisualEffectView.BlendingMode = .behindWindow,
        state: NSVisualEffectView.State = .active,
        cornerRadius: CGFloat? = nil
    ) {
        self.material = material
        self.blendingMode = blendingMode
        self.state = state
        self.cornerRadius = cornerRadius
    }

    public static func roundedMaskImage(cornerRadius: CGFloat) -> NSImage {
        let radius = max(1, cornerRadius)
        let edge = radius * 2.0 + 2.0
        let image = NSImage(size: NSSize(width: edge, height: edge), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            return true
        }
        image.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
        image.resizingMode = .stretch
        return image
    }

    public func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        configure(view)
        return view
    }

    public func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        configure(nsView)
    }

    private func configure(_ view: NSVisualEffectView) {
        view.material = material
        view.blendingMode = blendingMode
        view.state = state
        if let radius = cornerRadius, radius > 0 {
            view.wantsLayer = true
            view.layer?.cornerRadius = radius
            view.layer?.cornerCurve = .continuous
            view.layer?.masksToBounds = true
            view.maskImage = Self.roundedMaskImage(cornerRadius: radius)
        } else {
            view.maskImage = nil
        }
    }
}

// MARK: - SwiftUI Liquid Glass Primitives (Floating Panels & Controls ONLY — No Glass-on-Glass!)

/// Lightweight layout wrapper retained for call-site compatibility.
/// Deliberately avoids macOS 26 `GlassEffectContainer` morphing so adjacent controls stay crisp and never merge into blobs.
public struct KKGlassControlGroup<Content: View>: View {
    private let content: Content

    public init(spacing: CGFloat? = nil, @ViewBuilder content: () -> Content) {
        _ = spacing
        self.content = content()
    }

    public var body: some View {
        content
    }
}

/// Floating Liquid Glass container for standalone overlays (`HUDToast`, floating pills, floating panels).
///
/// - Important: NEVER use on main window data cards, tables, or list rows. No Glass-on-Glass!
public struct KKGlassSurface<Content: View>: View {
    public enum ShapeKind {
        case capsule
        case roundedRect(CGFloat)
    }

    private let shape: ShapeKind
    private let interactive: Bool
    private let style: KKGlassStyle
    private let tint: Color?
    private let content: Content

    public init(
        shape: ShapeKind = .roundedRect(KKSpace.radiusFloatingPanel),
        interactive: Bool = false,
        style: KKGlassStyle = .regular,
        tint: Color? = nil,
        @ViewBuilder content: () -> Content
    ) {
        self.shape = shape
        self.interactive = interactive
        self.style = style
        self.tint = tint
        self.content = content()
    }

    public var body: some View {
        switch shape {
        case .capsule:
            content.kkGlassCapsule(interactive: interactive, style: style, tint: tint)
        case .roundedRect(let radius):
            content.kkGlassCard(cornerRadius: radius, interactive: interactive, style: style, tint: tint)
        }
    }
}

private struct KKGlassCapsuleModifier: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    let interactive: Bool
    let style: KKGlassStyle
    let tint: Color?

    func body(content: Content) -> some View {
        if #available(macOS 26.0, *), !reduceTransparency {
            content.glassEffect(resolvedGlass, in: .capsule)
        } else {
            content
                .background(
                    Capsule()
                        .fill(tint?.opacity(0.18) ?? KKTheme.surfaceBackground)
                )
                .overlay(
                    Capsule()
                        .strokeBorder(tint?.opacity(0.35) ?? KKTheme.border, lineWidth: 1)
                )
        }
    }

    @available(macOS 26.0, *)
    private var resolvedGlass: Glass {
        var glass = style.swiftUIGlass
        if let tint {
            glass = glass.tint(tint)
        }
        if interactive {
            glass = glass.interactive()
        }
        return glass
    }
}

private struct KKGlassCardModifier: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    let cornerRadius: CGFloat
    let interactive: Bool
    let style: KKGlassStyle
    let tint: Color?

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        if #available(macOS 26.0, *), !reduceTransparency {
            content.glassEffect(resolvedGlass, in: shape)
        } else {
            content
                .background(
                    shape.fill(tint?.opacity(0.16) ?? KKTheme.surfaceBackground)
                )
                .overlay(
                    shape.strokeBorder(tint?.opacity(0.32) ?? KKTheme.border, lineWidth: 1)
                )
        }
    }

    @available(macOS 26.0, *)
    private var resolvedGlass: Glass {
        var glass = style.swiftUIGlass
        if let tint {
            glass = glass.tint(tint)
        }
        if interactive {
            glass = glass.interactive()
        }
        return glass
    }
}

public extension View {
    /// Applies native macOS 26+ capsule Liquid Glass (`Glass.regular`/`.clear`, optional interactive & tint)
    /// with automatic Reduce Transparency and macOS 14/15 fallback.
    ///
    /// - Important: ONLY for floating panels, HUD pills, and floating controls — NEVER on main window data cards/rows (No Glass-on-Glass!).
    func kkGlassCapsule(
        interactive: Bool = false,
        style: KKGlassStyle = .regular,
        tint: Color? = nil
    ) -> some View {
        modifier(KKGlassCapsuleModifier(interactive: interactive, style: style, tint: tint))
    }

    /// Applies native macOS 26+ continuous rounded-rectangle Liquid Glass with automatic Reduce Transparency and
    /// macOS 14/15 fallback.
    ///
    /// - Important: ONLY for floating panels and overlays — NEVER on main window data cards, tables, or list rows (No Glass-on-Glass!).
    func kkGlassCard(
        cornerRadius: CGFloat = KKSpace.radiusFloatingPanel,
        interactive: Bool = false,
        style: KKGlassStyle = .regular,
        tint: Color? = nil
    ) -> some View {
        modifier(KKGlassCardModifier(cornerRadius: cornerRadius, interactive: interactive, style: style, tint: tint))
    }

    /// Applies macOS 26+ soft scroll-edge refraction along the specified edges (no-op on macOS 14/15).
    @ViewBuilder
    func kkSoftScrollEdge(_ edges: Edge.Set = .top) -> some View {
        if #available(macOS 26.0, *) {
            self.scrollEdgeEffectStyle(.soft, for: edges)
        } else {
            self
        }
    }

    /// Pins a clean non-overlapping sub-bar (e.g. category/search strip) above a scrollable view
    /// so scrolled cards clip cleanly at the hairline divider and never bleed behind floating buttons.
    @ViewBuilder
    func kkFloatingTopBar<Bar: View>(@ViewBuilder bar: () -> Bar) -> some View {
        VStack(spacing: 0) {
            bar()
                .padding(.horizontal, KKSpace.workspacePadding)
                .padding(.top, KKSpace.xs)
                .padding(.bottom, KKSpace.sm)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(KKTheme.windowBackground)

            KKHairlineDivider()

            self
                .clipped()
        }
    }
}

// MARK: - Native Unified Page Shell (Clean Toolbar + Clipped Scroll Region)

/// Unified detail page shell for `DashboardWindow` views.
///
/// Omits the redundant top-left page title (already highlighted in the left sidebar) and instead allows
/// pages with sub-tabs to host their switcher cleanly in the leading toolbar slot, with primary actions
/// on the trailing side. Content is clipped cleanly below the toolbar so scrolling never overlaps controls.
public struct KKFloatingPageShell<Leading: View, Trailing: View, Content: View>: View {
    private let scrollable: Bool
    private let leading: Leading
    private let trailing: Trailing
    private let content: Content

    public init(
        scrollable: Bool = true,
        @ViewBuilder leading: () -> Leading,
        @ViewBuilder trailing: () -> Trailing,
        @ViewBuilder content: () -> Content
    ) {
        self.scrollable = scrollable
        self.leading = leading()
        self.trailing = trailing()
        self.content = content()
    }

    public var body: some View {
        let baseContent = VStack(spacing: 0) {
            // Prevents macOS ScrollView from bleeding behind the transparent unified toolbar.
            KKHairlineDivider()
                .opacity(0.65)

            if scrollable {
                ScrollView {
                    VStack(alignment: .leading, spacing: KKSpace.lg) {
                        content
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, KKSpace.workspacePadding)
                    .padding(.top, KKSpace.md)
                    .padding(.bottom, KKSpace.lg)
                }
                .clipped()
            } else {
                content
                    .clipped()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

        if #available(macOS 26.0, *) {
            baseContent
                .toolbar {
                    if Leading.self != EmptyView.self {
                        ToolbarItem(placement: .navigation) {
                            HStack(spacing: KKSpace.sm) {
                                leading
                            }
                            .controlSize(.regular)
                            .fixedSize(horizontal: true, vertical: false)
                        }
                        .sharedBackgroundVisibility(.hidden)
                    }

                    if Trailing.self != EmptyView.self {
                        ToolbarSpacer(.flexible)

                        ToolbarItem(placement: .primaryAction) {
                            HStack(spacing: KKSpace.sm) {
                                trailing
                            }
                            .controlSize(.regular)
                            .fixedSize(horizontal: true, vertical: false)
                        }
                        .sharedBackgroundVisibility(.hidden)
                    }
                }
        } else {
            baseContent
                .toolbar {
                    if Leading.self != EmptyView.self {
                        ToolbarItem(placement: .navigation) {
                            HStack(spacing: KKSpace.sm) {
                                leading
                            }
                            .controlSize(.regular)
                            .fixedSize(horizontal: true, vertical: false)
                        }
                    }

                    if Trailing.self != EmptyView.self {
                        ToolbarItem(placement: .automatic) {
                            Spacer()
                        }

                        ToolbarItem(placement: .primaryAction) {
                            HStack(spacing: KKSpace.sm) {
                                trailing
                            }
                            .controlSize(.regular)
                            .fixedSize(horizontal: true, vertical: false)
                        }
                    }
                }
        }
    }
}

public extension KKFloatingPageShell where Leading == EmptyView {
    init(
        _ title: String,
        scrollable: Bool = true,
        @ViewBuilder trailing: () -> Trailing,
        @ViewBuilder content: () -> Content
    ) {
        _ = title
        self.scrollable = scrollable
        self.leading = EmptyView()
        self.trailing = trailing()
        self.content = content()
    }
}

public extension KKFloatingPageShell where Leading == EmptyView, Trailing == EmptyView {
    init(
        _ title: String = "",
        scrollable: Bool = true,
        @ViewBuilder content: () -> Content
    ) {
        _ = title
        self.scrollable = scrollable
        self.leading = EmptyView()
        self.trailing = EmptyView()
        self.content = content()
    }
}

public extension KKFloatingPageShell where Trailing == EmptyView {
    init(
        scrollable: Bool = true,
        @ViewBuilder leading: () -> Leading,
        @ViewBuilder content: () -> Content
    ) {
        self.scrollable = scrollable
        self.leading = leading()
        self.trailing = EmptyView()
        self.content = content()
    }
}

// MARK: - Core Surface & Structural Components (Content Layer)

/// Subtle inset hairline separator for grouped rows inside a single container.
public struct KKHairlineDivider: View {
    private let leadingInset: CGFloat

    public init(leadingInset: CGFloat = 0) {
        self.leadingInset = leadingInset
    }

    public var body: some View {
        Rectangle()
            .fill(KKTheme.hairlineSeparator)
            .frame(height: 0.5)
            .padding(.leading, leadingInset)
    }
}

/// Flat, hairline-bordered single-surface grouped container for main window content.
/// Never nest `KKCard` inside `KKCard`, and never apply Liquid Glass to data cards.
public struct KKCard<Content: View>: View {
    private let padding: CGFloat
    private let content: Content

    public init(padding: CGFloat = KKSpace.md, @ViewBuilder content: () -> Content) {
        self.padding = padding
        self.content = content()
    }

    public var body: some View {
        content
            .padding(padding)
            .background(
                RoundedRectangle(cornerRadius: KKSpace.radiusGroup, style: .continuous)
                    .fill(KKTheme.surfaceBackground)
            )
            .overlay(
                RoundedRectangle(cornerRadius: KKSpace.radiusGroup, style: .continuous)
                    .strokeBorder(KKTheme.hairlineSeparator, lineWidth: 1)
            )
    }
}

/// Clean single-surface grouped section for main window settings and lists (no box-in-box).
/// Renders an optional section header directly above a single continuous-corner container.
public struct KKGroupedSection<HeaderTrailing: View, Content: View>: View {
    private let title: String?
    private let padding: CGFloat
    private let headerTrailing: HeaderTrailing
    private let content: Content

    public init(
        _ title: String? = nil,
        padding: CGFloat = KKSpace.md,
        @ViewBuilder trailing: () -> HeaderTrailing,
        @ViewBuilder content: () -> Content
    ) {
        self.title = title
        self.padding = padding
        self.headerTrailing = trailing()
        self.content = content()
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: KKSpace.sm) {
            if let title, !title.isEmpty {
                HStack(alignment: .center, spacing: KKSpace.sm) {
                    Text(title)
                        .font(KKFont.section)
                        .foregroundStyle(KKTheme.textPrimary)
                        .lineLimit(1)
                    Spacer(minLength: KKSpace.sm)
                    headerTrailing
                }
                .padding(.horizontal, KKSpace.xs)
            }

            VStack(alignment: .leading, spacing: 0) {
                content
            }
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: KKSpace.radiusGroup, style: .continuous)
                    .fill(KKTheme.surfaceBackground)
            )
            .overlay(
                RoundedRectangle(cornerRadius: KKSpace.radiusGroup, style: .continuous)
                    .strokeBorder(KKTheme.hairlineSeparator, lineWidth: 1)
            )
        }
    }
}

public extension KKGroupedSection where HeaderTrailing == EmptyView {
    init(
        _ title: String? = nil,
        padding: CGFloat = KKSpace.md,
        @ViewBuilder content: () -> Content
    ) {
        self.title = title
        self.padding = padding
        self.headerTrailing = EmptyView()
        self.content = content()
    }
}

/// Clean flat single-surface platter for main window content groups.
public struct KKPlatter<Content: View>: View {
    private let cornerRadius: CGFloat
    private let padding: CGFloat
    private let bordered: Bool
    private let content: Content

    public init(
        cornerRadius: CGFloat = KKSpace.radiusGroup,
        padding: CGFloat = KKSpace.md,
        bordered: Bool = true,
        @ViewBuilder content: () -> Content
    ) {
        self.cornerRadius = cornerRadius
        self.padding = padding
        self.bordered = bordered
        self.content = content()
    }

    public var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(shape.fill(KKTheme.surfaceBackground))
            .overlay(
                shape.strokeBorder(bordered ? KKTheme.hairlineSeparator : Color.clear, lineWidth: 1)
            )
    }
}

/// Adaptive translucent Control Center platter for use INSIDE floating Liquid Glass panels
/// (`MenuBarController`, `ClipboardPanel`, `LeaderKey` HUD).
///
/// Uses `Color.primary.opacity(0.07)` instead of opaque `controlBackgroundColor` so platters blend naturally over
/// both pure-white and pure-black wallpapers behind the outer `NSGlassEffectView`, with automatic Reduce Transparency fallback.
public struct KKGlassPlatter<Content: View>: View {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    private let cornerRadius: CGFloat
    private let padding: CGFloat
    private let content: Content

    public init(
        cornerRadius: CGFloat = KKSpace.radiusGroup,
        padding: CGFloat = KKSpace.sm,
        @ViewBuilder content: () -> Content
    ) {
        self.cornerRadius = cornerRadius
        self.padding = padding
        self.content = content()
    }

    public var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                shape.fill(reduceTransparency ? KKTheme.surfaceBackground : KKTheme.glassPlatterFill)
            )
            .overlay(
                shape.strokeBorder(
                    reduceTransparency ? KKTheme.border : KKTheme.glassPlatterBorder,
                    lineWidth: 0.75
                )
            )
    }
}

/// Top page header: 18pt Semibold title + optional right-side controls (grouped in `KKGlassControlGroup`).
/// Prefer `KKFloatingPageShell` for Dashboard detail views so titles align with the native sidebar toggle and scroll under.
public struct KKPageHeader<Trailing: View>: View {
    private let title: String
    private let trailing: Trailing

    public init(_ title: String, @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.trailing = trailing()
    }

    public var body: some View {
        HStack(alignment: .center, spacing: KKSpace.md) {
            Text(title)
                .font(KKFont.title)
                .foregroundStyle(KKTheme.textPrimary)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
            Spacer(minLength: KKSpace.sm)
            KKGlassControlGroup(spacing: KKSpace.sm) {
                trailing
            }
        }
    }
}

public extension KKPageHeader where Trailing == EmptyView {
    init(_ title: String) {
        self.title = title
        self.trailing = EmptyView()
    }
}

/// Section header with optional trailing control.
public struct KKSectionHeader<Trailing: View>: View {
    private let title: String
    private let trailing: Trailing

    public init(_ title: String, @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.trailing = trailing()
    }

    public var body: some View {
        HStack(alignment: .center, spacing: KKSpace.sm) {
            Text(title)
                .font(KKFont.section)
                .foregroundStyle(KKTheme.textPrimary)
                .lineLimit(1)
            Spacer(minLength: KKSpace.sm)
            trailing
        }
    }
}

public extension KKSectionHeader where Trailing == EmptyView {
    init(_ title: String) {
        self.title = title
        self.trailing = EmptyView()
    }
}

/// Lightweight `?` glass help button that opens a concise Popover for folded instructions and gestures.
public struct KKHelpPopoverButton<Content: View>: View {
    @State private var isPresented = false
    private let title: String
    private let helpText: String
    private let width: CGFloat
    private let content: Content

    public init(
        title: String = "使用说明",
        helpText: String = "查看使用说明",
        width: CGFloat = 300,
        @ViewBuilder content: () -> Content
    ) {
        self.title = title
        self.helpText = helpText
        self.width = width
        self.content = content()
    }

    public var body: some View {
        Button {
            isPresented.toggle()
        } label: {
            Image(systemName: "questionmark")
                .font(.system(size: 11, weight: .semibold))
                .frame(width: 14, height: 14)
        }
        .buttonStyle(KKIconGlassButtonStyle())
        .help(helpText)
        .accessibilityLabel(helpText)
        .popover(isPresented: $isPresented, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: KKSpace.sm) {
                Text(title)
                    .font(KKFont.section)
                    .foregroundStyle(KKTheme.textPrimary)
                content
            }
            .padding(KKSpace.md)
            .frame(width: width, alignment: .leading)
        }
    }
}

public extension KKHelpPopoverButton where Content == KKHelpTipsList {
    init(
        title: String = "使用说明",
        tips: [String],
        helpText: String = "查看使用说明",
        width: CGFloat = 300
    ) {
        self.title = title
        self.helpText = helpText
        self.width = width
        self.content = KKHelpTipsList(tips: tips)
    }
}

public struct KKHelpTipsList: View {
    public let tips: [String]

    public init(tips: [String]) {
        self.tips = tips
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: KKSpace.xs + 2) {
            ForEach(Array(tips.enumerated()), id: \.offset) { _, tip in
                HStack(alignment: .top, spacing: KKSpace.xs + 2) {
                    Text("•")
                        .font(KKFont.metaMedium)
                        .foregroundStyle(KKTheme.textTertiary)
                    Text(tip)
                        .font(KKFont.meta)
                        .foregroundStyle(KKTheme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

/// Crisp rounded-rect search field with leading magnifying glass and trailing clear button.
public struct KKSearchField: View {
    @Binding private var text: String
    private let placeholder: String

    public init(text: Binding<String>, placeholder: String = "搜索") {
        self._text = text
        self.placeholder = placeholder
    }

    public var body: some View {
        let shape = RoundedRectangle(cornerRadius: KKSpace.radiusSmall, style: .continuous)
        HStack(spacing: KKSpace.xs + 2) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(KKTheme.textSecondary)
            TextField(placeholder, text: $text)
                .textFieldStyle(.plain)
                .font(KKFont.body)
            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 12, weight: .regular))
                        .foregroundStyle(KKTheme.textTertiary)
                }
                .buttonStyle(.plain)
                .help("清除搜索")
                .accessibilityLabel("清除搜索")
            }
        }
        .padding(.horizontal, KKSpace.sm + 2)
        .padding(.vertical, 6)
        .background(shape.fill(Color.primary.opacity(0.06)))
        .overlay(shape.strokeBorder(KKTheme.hairlineSeparator, lineWidth: 0.75))
    }
}

// MARK: - Unified Segmented Control

/// Unified crisp segmented control for toolbar mode switchers, sub-tabs, and compact popovers.
/// Uses a single continuous rounded track with clean non-merging inner pills (zero Liquid Glass blob distortion).
public struct KKSegmentedControl<Item: Identifiable & Hashable>: View {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.controlSize) private var controlSize
    @Environment(\.colorScheme) private var colorScheme
    @State private var hoveredID: Item.ID?

    private let items: [Item]
    private let selection: Item?
    private let onSelect: (Item) -> Void
    private let title: (Item) -> String
    private let icon: ((Item) -> String?)?
    private let equalWidth: Bool

    public init(
        items: [Item],
        selection: Binding<Item>,
        equalWidth: Bool = false,
        title: @escaping (Item) -> String,
        icon: ((Item) -> String?)? = nil
    ) {
        self.items = items
        self.selection = selection.wrappedValue
        self.onSelect = { newValue in
            selection.wrappedValue = newValue
        }
        self.equalWidth = equalWidth
        self.title = title
        self.icon = icon
    }

    public init(
        items: [Item],
        selection: Item?,
        equalWidth: Bool = false,
        onSelect: @escaping (Item) -> Void,
        title: @escaping (Item) -> String,
        icon: ((Item) -> String?)? = nil
    ) {
        self.items = items
        self.selection = selection
        self.equalWidth = equalWidth
        self.onSelect = onSelect
        self.title = title
        self.icon = icon
    }

    private var isCompact: Bool {
        controlSize == .small || controlSize == .mini
    }

    public var body: some View {
        let trackShape = RoundedRectangle(cornerRadius: 9, style: .continuous)
        let pillShape = RoundedRectangle(cornerRadius: 6.5, style: .continuous)

        HStack(spacing: 2) {
            ForEach(items) { item in
                let isSelected = item == selection
                let isHovered = hoveredID == item.id && !isSelected && isEnabled
                let symbolName = icon?(item)

                Button {
                    guard item != selection else { return }
                    withAnimation(.easeOut(duration: 0.16)) {
                        onSelect(item)
                    }
                } label: {
                    HStack(spacing: isCompact ? 4 : 5) {
                        if let symbolName, !symbolName.isEmpty {
                            Image(systemName: symbolName)
                                .font(.system(size: isCompact ? 10.5 : 11.5, weight: isSelected ? .semibold : .medium))
                        }
                        Text(title(item))
                            .font(isCompact ? KKFont.metaMedium : KKFont.bodyMedium)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                    }
                    .frame(maxWidth: equalWidth ? .infinity : nil)
                    .foregroundStyle(segmentForeground(isSelected: isSelected, isHovered: isHovered))
                    .padding(.horizontal, isCompact ? 8 : 10)
                    .padding(.vertical, isCompact ? 3.5 : 4.5)
                    .background(
                        pillShape.fill(segmentBackground(isSelected: isSelected, isHovered: isHovered))
                            .shadow(
                                color: isSelected
                                    ? Color.black.opacity(colorScheme == .dark ? 0.28 : 0.10)
                                    : .clear,
                                radius: 1.5,
                                x: 0,
                                y: 0.5
                            )
                    )
                    .overlay(
                        pillShape.strokeBorder(
                            segmentBorder(isSelected: isSelected),
                            lineWidth: 0.5
                        )
                    )
                    .contentShape(pillShape)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
                .onHover { hovering in
                    withAnimation(.easeOut(duration: 0.12)) {
                        if hovering {
                            hoveredID = item.id
                        } else if hoveredID == item.id {
                            hoveredID = nil
                        }
                    }
                }
            }
        }
        .padding(2.5)
        .frame(maxWidth: equalWidth ? .infinity : nil)
        .background(
            trackShape.fill(
                colorScheme == .dark
                    ? Color.black.opacity(0.24)
                    : Color.black.opacity(0.055)
            )
        )
        .overlay(trackShape.strokeBorder(KKTheme.hairlineSeparator.opacity(0.85), lineWidth: 0.75))
        .fixedSize(horizontal: !equalWidth, vertical: false)
        .animation(.easeOut(duration: 0.16), value: selection)
    }

    private func segmentForeground(isSelected: Bool, isHovered: Bool) -> Color {
        if isSelected {
            return KKTheme.textPrimary.opacity(isEnabled ? 1.0 : 0.5)
        }
        let base = isHovered ? KKTheme.textPrimary : KKTheme.textSecondary
        return base.opacity(isEnabled ? 1.0 : 0.45)
    }

    private func segmentBackground(isSelected: Bool, isHovered: Bool) -> Color {
        if isSelected {
            if colorScheme == .dark {
                return Color.white.opacity(isEnabled ? 0.16 : 0.08)
            }
            return Color.white.opacity(isEnabled ? 1.0 : 0.72)
        }
        return isHovered ? Color.primary.opacity(0.055) : Color.clear
    }

    private func segmentBorder(isSelected: Bool) -> Color {
        guard isSelected else { return .clear }
        return colorScheme == .dark
            ? Color.white.opacity(isEnabled ? 0.14 : 0.06)
            : Color.black.opacity(isEnabled ? 0.08 : 0.04)
    }
}

/// Compact live state indicator dot. Use ONLY for real live states.
public struct KKStatusDot: View {
    public enum State {
        case online
        case warning
        case error
        case inactive

        var color: Color {
            switch self {
            case .online: return KKTheme.statusOnline
            case .warning: return KKTheme.statusWarning
            case .error: return KKTheme.statusDanger
            case .inactive: return KKTheme.statusOffline
            }
        }
    }

    private let state: State
    private let size: CGFloat

    public init(_ state: State, size: CGFloat = 7) {
        self.state = state
        self.size = size
    }

    public var body: some View {
        Circle()
            .fill(state.color)
            .frame(width: size, height: size)
    }
}

/// Restrained capsule live-state badge (never decorative). Uses `.monospacedDigit()` automatically.
public struct KKStateBadge: View {
    public enum Tone {
        case neutral
        case accent
        case success
        case warning
        case danger

        var foreground: Color {
            switch self {
            case .neutral: return KKTheme.textSecondary
            case .accent: return KKTheme.accent
            case .success: return KKTheme.statusOnline
            case .warning: return KKTheme.statusWarning
            case .danger: return KKTheme.statusDanger
            }
        }

        var background: Color {
            switch self {
            case .neutral: return Color.primary.opacity(0.07)
            case .accent: return KKTheme.accent.opacity(0.13)
            case .success: return KKTheme.statusOnline.opacity(0.13)
            case .warning: return KKTheme.statusWarning.opacity(0.13)
            case .danger: return KKTheme.statusDanger.opacity(0.13)
            }
        }

        var border: Color {
            switch self {
            case .neutral: return Color.primary.opacity(0.10)
            case .accent: return KKTheme.accent.opacity(0.24)
            case .success: return KKTheme.statusOnline.opacity(0.24)
            case .warning: return KKTheme.statusWarning.opacity(0.26)
            case .danger: return KKTheme.statusDanger.opacity(0.26)
            }
        }
    }

    private let text: String
    private let tone: Tone
    private let showDot: Bool

    public init(_ text: String, tone: Tone = .neutral, showDot: Bool = false) {
        self.text = text
        self.tone = tone
        self.showDot = showDot
    }

    public var body: some View {
        HStack(spacing: KKSpace.xs + 1) {
            if showDot {
                Circle()
                    .fill(tone.foreground)
                    .frame(width: 6, height: 6)
            }
            Text(text)
                .font(KKFont.metaMediumNumeric)
                .foregroundStyle(tone.foreground)
                .lineLimit(1)
        }
        .fixedSize(horizontal: true, vertical: false)
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(tone.background)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .strokeBorder(tone.border, lineWidth: 0.75)
        )
    }
}

/// Crisp keyboard shortcut display chip (e.g. `⌘⇧V`). Uses concentric 6pt continuous corners and adaptive translucent fill.
public struct KKKeycap: View {
    private let shortcut: String

    public init(_ shortcut: String) {
        self.shortcut = shortcut
    }

    public var body: some View {
        Text(shortcut)
            .font(KKFont.monoMetaNumeric)
            .foregroundStyle(KKTheme.textPrimary)
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color.primary.opacity(0.06))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.14), lineWidth: 0.75)
            )
    }
}

/// Clean empty state with concrete action.
public struct KKEmptyState: View {
    private let icon: String
    private let title: String
    private let detail: String?
    private let actionTitle: String?
    private let action: (() -> Void)?

    public init(
        icon: String,
        title: String,
        detail: String? = nil,
        actionTitle: String? = nil,
        action: (() -> Void)? = nil
    ) {
        self.icon = icon
        self.title = title
        self.detail = detail
        self.actionTitle = actionTitle
        self.action = action
    }

    public var body: some View {
        VStack(spacing: KKSpace.sm) {
            Image(systemName: icon)
                .font(.system(size: 24, weight: .regular))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(KKTheme.textTertiary)
                .padding(.bottom, 2)
            Text(title)
                .font(KKFont.section)
                .foregroundStyle(KKTheme.textPrimary)
            if let detail, !detail.isEmpty {
                Text(detail)
                    .font(KKFont.meta)
                    .foregroundStyle(KKTheme.textSecondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 320)
            }
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .buttonStyle(KKPrimaryButtonStyle())
                    .padding(.top, KKSpace.xs)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, KKSpace.xxl)
    }
}

// MARK: - Unified Button Styles (Consistent Continuous Rounded-Rect Geometry — Zero Gooey Glass)

private struct KKStandardButtonChrome<Label: View>: View {
    enum Variant {
        case primary
        case secondary
        case destructive
    }

    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.controlSize) private var controlSize
    @State private var isHovered = false

    let variant: Variant
    let isPressed: Bool
    let label: Label

    private var isCompact: Bool {
        controlSize == .small || controlSize == .mini
    }

    private var isLarge: Bool {
        controlSize == .large || controlSize == .extraLarge
    }

    private var cornerRadius: CGFloat {
        isCompact ? 7 : 8
    }

    private var horizontalPadding: CGFloat {
        if isCompact { return 10 }
        if isLarge { return 16 }
        return 12
    }

    private var verticalPadding: CGFloat {
        if isCompact { return 4 }
        if isLarge { return 8 }
        return 6
    }

    private var minHeight: CGFloat {
        if isCompact { return 24 }
        if isLarge { return 34 }
        return 28
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)

        label
            .font(isCompact ? KKFont.metaMedium : KKFont.bodyMedium)
            .foregroundStyle(foregroundColor)
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .padding(.horizontal, horizontalPadding)
            .padding(.vertical, verticalPadding)
            .frame(minHeight: minHeight)
            .background(shape.fill(backgroundColor))
            .overlay(
                shape.strokeBorder(borderColor, lineWidth: variant == .primary ? 0.5 : 0.75)
            )
            .contentShape(shape)
            .scaleEffect(isPressed && isEnabled ? 0.985 : 1.0)
            .animation(.easeOut(duration: 0.10), value: isPressed)
            .animation(.easeOut(duration: 0.12), value: isHovered)
            .onHover { hovering in
                isHovered = hovering
            }
    }

    private var foregroundColor: Color {
        switch variant {
        case .primary:
            return Color.white.opacity(isEnabled ? 1.0 : 0.72)
        case .secondary:
            return KKTheme.textPrimary.opacity(isEnabled ? 1.0 : 0.42)
        case .destructive:
            return KKTheme.statusDanger.opacity(isEnabled ? 1.0 : 0.42)
        }
    }

    private var backgroundColor: Color {
        switch variant {
        case .primary:
            if !isEnabled { return KKTheme.accent.opacity(0.42) }
            if isPressed { return KKTheme.accent.opacity(0.82) }
            if isHovered { return KKTheme.accent.opacity(0.92) }
            return KKTheme.accent
        case .secondary:
            if !isEnabled { return Color.primary.opacity(0.035) }
            if isPressed { return Color.primary.opacity(0.15) }
            if isHovered { return Color.primary.opacity(0.11) }
            return Color.primary.opacity(0.07)
        case .destructive:
            if !isEnabled { return KKTheme.statusDanger.opacity(0.05) }
            if isPressed { return KKTheme.statusDanger.opacity(0.18) }
            if isHovered { return KKTheme.statusDanger.opacity(0.13) }
            return KKTheme.statusDanger.opacity(0.085)
        }
    }

    private var borderColor: Color {
        switch variant {
        case .primary:
            return Color.white.opacity(isEnabled ? 0.12 : 0.0)
        case .secondary:
            if !isEnabled { return KKTheme.hairlineSeparator.opacity(0.6) }
            return isHovered ? Color.primary.opacity(0.18) : KKTheme.hairlineSeparator
        case .destructive:
            if !isEnabled { return KKTheme.statusDanger.opacity(0.14) }
            return KKTheme.statusDanger.opacity(isHovered ? 0.36 : 0.24)
        }
    }
}

public struct KKPrimaryButtonStyle: ButtonStyle {
    public init() {}

    public func makeBody(configuration: Configuration) -> some View {
        KKStandardButtonChrome(
            variant: .primary,
            isPressed: configuration.isPressed,
            label: configuration.label
        )
    }
}

public struct KKSecondaryButtonStyle: ButtonStyle {
    public init() {}

    public func makeBody(configuration: Configuration) -> some View {
        KKStandardButtonChrome(
            variant: .secondary,
            isPressed: configuration.isPressed,
            label: configuration.label
        )
    }
}

public struct KKDestructiveButtonStyle: ButtonStyle {
    public init() {}

    public func makeBody(configuration: Configuration) -> some View {
        KKStandardButtonChrome(
            variant: .destructive,
            isPressed: configuration.isPressed,
            label: configuration.label
        )
    }
}

private struct KKIconButtonChrome<Label: View>: View {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.controlSize) private var controlSize
    @State private var isHovered = false

    let isPressed: Bool
    let label: Label

    private var isCompact: Bool {
        controlSize == .small || controlSize == .mini
    }

    private var isLarge: Bool {
        controlSize == .large || controlSize == .extraLarge
    }

    private var cornerRadius: CGFloat {
        if isCompact { return 6 }
        if isLarge { return 8 }
        return 7
    }

    private var padding: CGFloat {
        if isCompact { return 4.5 }
        if isLarge { return 8 }
        return 6
    }

    private var minEdge: CGFloat {
        if isCompact { return 22 }
        if isLarge { return 32 }
        return 28
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)

        label
            .foregroundStyle(
                (isHovered && isEnabled ? KKTheme.textPrimary : KKTheme.textSecondary)
                    .opacity(isEnabled ? 1.0 : 0.38)
            )
            .padding(padding)
            .frame(minWidth: minEdge, minHeight: minEdge)
            .background(
                shape.fill(
                    Color.primary.opacity(
                        isEnabled ? (isPressed ? 0.15 : (isHovered ? 0.11 : 0.07)) : 0.035
                    )
                )
            )
            .overlay(
                shape.strokeBorder(
                    isEnabled
                        ? (isHovered ? Color.primary.opacity(0.18) : KKTheme.hairlineSeparator)
                        : KKTheme.hairlineSeparator.opacity(0.55),
                    lineWidth: 0.75
                )
            )
            .contentShape(shape)
            .scaleEffect(isPressed && isEnabled ? 0.96 : 1.0)
            .animation(.easeOut(duration: 0.10), value: isPressed)
            .animation(.easeOut(duration: 0.12), value: isHovered)
            .onHover { hovering in
                isHovered = hovering
            }
    }
}

/// Crisp continuous rounded-rect icon button style for steppers (`-`/`+`), `?` help triggers, and icon-only toolbar actions.
public struct KKIconGlassButtonStyle: ButtonStyle {
    public init() {}

    public func makeBody(configuration: Configuration) -> some View {
        KKIconButtonChrome(isPressed: configuration.isPressed, label: configuration.label)
    }
}

private struct KKEqualWidthButtonChrome<Label: View>: View {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovered = false

    let isHighlighted: Bool
    let verticalPadding: CGFloat
    let isPressed: Bool
    let label: Label

    private var cornerRadius: CGFloat {
        verticalPadding <= 4 ? 8 : 10
    }

    private var fillColor: Color {
        if isHighlighted {
            if colorScheme == .dark {
                let alpha: Double = isEnabled ? (isPressed ? 0.22 : (isHovered ? 0.19 : 0.16)) : 0.08
                return Color.white.opacity(alpha)
            }
            return Color.white.opacity(isEnabled ? (isPressed ? 0.88 : 1.0) : 0.72)
        }
        return Color.primary.opacity(
            isEnabled ? (isPressed ? 0.15 : (isHovered ? 0.11 : 0.07)) : 0.035
        )
    }

    private var borderColor: Color {
        if isHighlighted {
            return colorScheme == .dark
                ? Color.white.opacity(isEnabled ? 0.22 : 0.08)
                : Color.black.opacity(isEnabled ? 0.14 : 0.06)
        }
        return isHovered && isEnabled ? Color.primary.opacity(0.18) : KKTheme.hairlineSeparator
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)

        label
            .font(KKFont.metaMedium)
            .foregroundStyle(
                KKTheme.textPrimary.opacity(
                    isEnabled ? (isHighlighted ? 1.0 : 0.92) : 0.45
                )
            )
            .lineLimit(1)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, KKSpace.sm + 2)
            .padding(.vertical, verticalPadding)
            .background(
                shape.fill(fillColor)
                    .shadow(
                        color: isHighlighted
                            ? Color.black.opacity(colorScheme == .dark ? 0.24 : 0.09)
                            : .clear,
                        radius: 2,
                        x: 0,
                        y: 0.75
                    )
            )
            .overlay(
                shape.strokeBorder(borderColor, lineWidth: 0.75)
            )
            .contentShape(shape)
            .scaleEffect(isPressed && isEnabled ? 0.985 : 1.0)
            .animation(.easeOut(duration: 0.10), value: isPressed)
            .animation(.easeOut(duration: 0.12), value: isHovered)
            .onHover { hovering in
                isHovered = hovering
            }
    }
}

/// Equal-width continuous rounded-rect card/button style for preset selector rows and multi-line preset cards.
public struct KKEqualWidthSecondaryButtonStyle: ButtonStyle {
    public let isHighlighted: Bool
    public let verticalPadding: CGFloat

    public init(isHighlighted: Bool = false, verticalPadding: CGFloat = 6) {
        self.isHighlighted = isHighlighted
        self.verticalPadding = verticalPadding
    }

    public func makeBody(configuration: Configuration) -> some View {
        KKEqualWidthButtonChrome(
            isHighlighted: isHighlighted,
            verticalPadding: verticalPadding,
            isPressed: configuration.isPressed,
            label: configuration.label
        )
    }
}

private struct KKCompactPillButtonChrome<Label: View>: View {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovered = false

    let isSelected: Bool
    let horizontalPadding: CGFloat
    let verticalPadding: CGFloat
    let isPressed: Bool
    let label: Label

    private var cornerRadius: CGFloat {
        verticalPadding <= 3 ? 7 : 8
    }

    private var fillColor: Color {
        if isSelected {
            if colorScheme == .dark {
                let alpha: Double = isEnabled ? (isPressed ? 0.22 : (isHovered ? 0.19 : 0.15)) : 0.08
                return Color.white.opacity(alpha)
            }
            return Color.white.opacity(isEnabled ? (isPressed ? 0.88 : 1.0) : 0.72)
        }
        return Color.primary.opacity(
            isEnabled ? (isPressed ? 0.15 : (isHovered ? 0.11 : 0.07)) : 0.035
        )
    }

    private var borderColor: Color {
        if isSelected {
            return colorScheme == .dark
                ? Color.white.opacity(isEnabled ? 0.20 : 0.08)
                : Color.black.opacity(isEnabled ? 0.13 : 0.06)
        }
        return isHovered && isEnabled ? Color.primary.opacity(0.18) : KKTheme.hairlineSeparator
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)

        label
            .font(KKFont.metaMedium)
            .foregroundStyle(
                KKTheme.textPrimary.opacity(isEnabled ? 1.0 : 0.45)
            )
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .padding(.horizontal, horizontalPadding)
            .padding(.vertical, verticalPadding)
            .background(shape.fill(fillColor))
            .overlay(shape.strokeBorder(borderColor, lineWidth: 0.75))
            .contentShape(shape)
            .scaleEffect(isPressed && isEnabled ? 0.98 : 1.0)
            .animation(.easeOut(duration: 0.10), value: isPressed)
            .animation(.easeOut(duration: 0.12), value: isHovered)
            .onHover { hovering in
                isHovered = hovering
            }
    }
}

/// Compact continuous rounded-rect toggle/action button style (kept under `KKGlassCapsuleButtonStyle` for compatibility,
/// without aggressive Liquid Glass merging or capsule shape clashing).
public struct KKGlassCapsuleButtonStyle: ButtonStyle {
    public let isSelected: Bool
    public let horizontalPadding: CGFloat
    public let verticalPadding: CGFloat

    public init(isSelected: Bool = false, horizontalPadding: CGFloat = 10, verticalPadding: CGFloat = 5) {
        self.isSelected = isSelected
        self.horizontalPadding = horizontalPadding
        self.verticalPadding = verticalPadding
    }

    public func makeBody(configuration: Configuration) -> some View {
        KKCompactPillButtonChrome(
            isSelected: isSelected,
            horizontalPadding: horizontalPadding,
            verticalPadding: verticalPadding,
            isPressed: configuration.isPressed,
            label: configuration.label
        )
    }
}

// MARK: - Compact Module Disabled Banner

/// Compact single-line inline banner shown at the top of any Dashboard module view when that module is disabled.
public struct KKModuleDisabledBanner: View {
    @ObservedObject private var registry = ModuleRegistry.shared
    public let moduleId: String
    public let moduleName: String

    public init(moduleId: String, moduleName: String) {
        self.moduleId = moduleId
        self.moduleName = moduleName
    }

    public var body: some View {
        if !registry.isModuleEnabled(moduleId) {
            HStack(spacing: KKSpace.sm) {
                Image(systemName: "pause.circle.fill")
                    .font(.system(size: 14, weight: .semibold))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(KKTheme.statusWarning)
                Text("当前模块已停用，后台运行与快捷键已暂停")
                    .font(KKFont.bodyMedium)
                    .foregroundStyle(KKTheme.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: KKSpace.sm)
                Button("启用") {
                    withAnimation(.easeOut(duration: 0.16)) {
                        registry.setModuleEnabled(moduleId, enabled: true)
                    }
                    HUDToast.shared.show("已启用 \(moduleName)", style: .success)
                }
                .buttonStyle(KKPrimaryButtonStyle())
                .controlSize(.small)
            }
            .padding(.horizontal, KKSpace.md)
            .padding(.vertical, KKSpace.sm)
            .background(
                RoundedRectangle(cornerRadius: KKSpace.radiusGroup, style: .continuous)
                    .fill(KKTheme.statusWarning.opacity(0.09))
            )
            .overlay(
                RoundedRectangle(cornerRadius: KKSpace.radiusGroup, style: .continuous)
                    .strokeBorder(KKTheme.statusWarning.opacity(0.28), lineWidth: 0.75)
            )
        }
    }
}

// MARK: - Formatting Helpers (Space between numbers and English units)

public enum KKFormat {
    /// Compact duration for menu bar and metric tiles, e.g. `3h 12m`, `45m`, `0m`
    public static func durationCompact(_ seconds: Int) -> String {
        let clamped = max(0, seconds)
        let hours = clamped / 3600
        let minutes = (clamped % 3600) / 60
        if hours > 0 {
            return "\(hours)h \(minutes)m"
        }
        if minutes > 0 {
            return "\(minutes)m"
        }
        if clamped > 0 {
            return "\(clamped) s"
        }
        return "0m"
    }

    /// Readable Chinese duration, e.g. `3 小时 12 分`, `28 分`, `0 分`
    public static func durationZH(_ seconds: Int) -> String {
        let clamped = max(0, seconds)
        let hours = clamped / 3600
        let minutes = (clamped % 3600) / 60
        if hours > 0 && minutes > 0 {
            return "\(hours) 小时 \(minutes) 分"
        }
        if hours > 0 {
            return "\(hours) 小时"
        }
        if minutes > 0 {
            return "\(minutes) 分"
        }
        if clamped > 0 {
            return "\(clamped) 秒"
        }
        return "0 分"
    }

    /// Countdown format `MM:SS` or `HH:MM:SS`
    public static func countdown(_ seconds: Int) -> String {
        let clamped = max(0, seconds)
        let h = clamped / 3600
        let m = (clamped % 3600) / 60
        let s = clamped % 60
        if h > 0 {
            return String(format: "%d:%02d:%02d", h, m, s)
        }
        return String(format: "%02d:%02d", m, s)
    }

    /// Byte count with space before English unit (`1.24 GB`, `340 MB`, `12 KB`)
    public static func bytes(_ bytes: Int64) -> String {
        let value = Double(max(0, bytes))
        if value >= 1_073_741_824 {
            return String(format: "%.2f GB", value / 1_073_741_824)
        }
        if value >= 1_048_576 {
            return String(format: "%.1f MB", value / 1_048_576)
        }
        if value >= 1_024 {
            return String(format: "%.0f KB", value / 1_024)
        }
        return "\(max(0, bytes)) B"
    }

    public static func bytes(_ bytes: UInt64) -> String {
        Self.bytes(Int64(min(bytes, UInt64(Int64.max))))
    }

    /// Transfer speed with space before unit (`12.4 MB/s`, `320 KB/s`, `0 B/s`)
    public static func speed(_ bytesPerSecond: Double) -> String {
        let value = max(0, bytesPerSecond)
        if value >= 1_048_576 {
            return String(format: "%.1f MB/s", value / 1_048_576)
        }
        if value >= 1_024 {
            return String(format: "%.0f KB/s", value / 1_024)
        }
        return String(format: "%.0f B/s", value)
    }

    /// Temperature with space before °C (`48 °C`)
    public static func temperature(_ celsius: Double) -> String {
        String(format: "%.0f °C", celsius)
    }

    /// Temperature with one decimal (`48.5 °C`)
    public static func temperaturePrecise(_ celsius: Double) -> String {
        String(format: "%.1f °C", celsius)
    }

    /// Fan RPM with space before unit (`2400 RPM`)
    public static func rpm(_ value: Int) -> String {
        "\(max(0, value)) RPM"
    }

    /// Relative timestamp in Chinese (`刚刚`, `3 分钟前`, `04-12 14:22`)
    public static func relativeTime(_ timestamp: TimeInterval) -> String {
        let now = Date().timeIntervalSince1970
        let diff = Int(now - timestamp)
        if diff < 60 { return "刚刚" }
        if diff < 3600 { return "\(diff / 60) 分钟前" }
        if diff < 86_400 { return "\(diff / 3600) 小时前" }
        let formatter = DateFormatter()
        formatter.dateFormat = "MM-dd HH:mm"
        return formatter.string(from: Date(timeIntervalSince1970: timestamp))
    }
}
