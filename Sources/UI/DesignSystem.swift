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

/// Groups adjacent Liquid Glass buttons, capsules, or segmented controls inside `GlassEffectContainer(spacing:)`
/// on macOS 26+ for unified fluid merging and single-pass GPU rendering.
///
/// - Important: Use ONLY for floating toolbar controls, segmented glass pills, and floating panel action groups.
public struct KKGlassControlGroup<Content: View>: View {
    private let spacing: CGFloat?
    private let content: Content

    public init(spacing: CGFloat? = nil, @ViewBuilder content: () -> Content) {
        self.spacing = spacing
        self.content = content()
    }

    public var body: some View {
        if #available(macOS 26.0, *) {
            GlassEffectContainer(spacing: spacing) {
                content
            }
        } else {
            content
        }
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

    /// Pins a floating sub-bar (e.g. search bar or filter strip) at the top of a scrollable view using
    /// `.safeAreaInset(edge: .top)` so content smoothly scrolls underneath with native refraction on macOS 26+.
    @ViewBuilder
    func kkFloatingTopBar<Bar: View>(@ViewBuilder bar: () -> Bar) -> some View {
        if #available(macOS 26.0, *) {
            self
                .scrollEdgeEffectStyle(.soft, for: .top)
                .safeAreaInset(edge: .top, spacing: 0) {
                    GlassEffectContainer(spacing: KKSpace.sm) {
                        bar()
                    }
                    .padding(.horizontal, KKSpace.workspacePadding)
                    .padding(.vertical, KKSpace.sm)
                }
        } else {
            self
                .safeAreaInset(edge: .top, spacing: 0) {
                    VStack(spacing: 0) {
                        bar()
                            .padding(.horizontal, KKSpace.workspacePadding)
                            .padding(.vertical, KKSpace.sm)
                        Divider()
                    }
                    .background(.bar)
                }
        }
    }
}

// MARK: - Native Floating Page Shell (Aligned with Top-Left Liquid Glass Sidebar Toggle + Scroll-Under Refraction)

/// Unified detail page shell for `DashboardWindow` views.
///
/// Places the page title and trailing action group natively in the transparent unified toolbar (aligned horizontally
/// with macOS 26's native top-left Liquid Glass sidebar toggle button, with `.sharedBackgroundVisibility(.hidden)` so
/// controls render cleanly inside `GlassEffectContainer`), while `ScrollView` content glides smoothly underneath with
/// `.scrollEdgeEffectStyle(.soft, for: .top)`.
public struct KKFloatingPageShell<Trailing: View, Content: View>: View {
    private let title: String
    private let scrollable: Bool
    private let trailing: Trailing
    private let content: Content

    public init(
        _ title: String,
        scrollable: Bool = true,
        @ViewBuilder trailing: () -> Trailing,
        @ViewBuilder content: () -> Content
    ) {
        self.title = title
        self.scrollable = scrollable
        self.trailing = trailing()
        self.content = content()
    }

    public var body: some View {
        let baseContent = Group {
            if scrollable {
                ScrollView {
                    VStack(alignment: .leading, spacing: KKSpace.lg) {
                        content
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, KKSpace.workspacePadding)
                    .padding(.top, KKSpace.sm)
                    .padding(.bottom, KKSpace.lg)
                }
                .kkSoftScrollEdge(.top)
            } else {
                content
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

        if #available(macOS 26.0, *) {
            baseContent
                .toolbar {
                    ToolbarItem(placement: .navigation) {
                        Text(title)
                            .font(KKFont.title)
                            .foregroundStyle(KKTheme.textPrimary)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                    }
                    .sharedBackgroundVisibility(.hidden)

                    if Trailing.self != EmptyView.self {
                        ToolbarSpacer(.flexible)

                        ToolbarItem(placement: .primaryAction) {
                            GlassEffectContainer(spacing: KKSpace.sm) {
                                HStack(spacing: KKSpace.sm) {
                                    trailing
                                }
                                .controlSize(.regular)
                            }
                        }
                        .sharedBackgroundVisibility(.hidden)
                    }
                }
        } else {
            baseContent
                .toolbar {
                    ToolbarItem(placement: .navigation) {
                        Text(title)
                            .font(KKFont.title)
                            .foregroundStyle(KKTheme.textPrimary)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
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
                        }
                    }
                }
        }
    }
}

public extension KKFloatingPageShell where Trailing == EmptyView {
    init(
        _ title: String,
        scrollable: Bool = true,
        @ViewBuilder content: () -> Content
    ) {
        self.title = title
        self.scrollable = scrollable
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

/// Native capsule search field with leading magnifying glass and trailing clear button.
public struct KKSearchField: View {
    @Binding private var text: String
    private let placeholder: String

    public init(text: Binding<String>, placeholder: String = "搜索") {
        self._text = text
        self.placeholder = placeholder
    }

    public var body: some View {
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
        .background(
            Capsule()
                .fill(Color.primary.opacity(0.06))
        )
        .overlay(
            Capsule()
                .strokeBorder(KKTheme.hairlineSeparator, lineWidth: 0.75)
        )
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
        .padding(.horizontal, 9)
        .padding(.vertical, 3)
        .background(
            Capsule()
                .fill(tone.background)
        )
        .overlay(
            Capsule()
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

// MARK: - Native Liquid Glass Button Styles (macOS 26+ Native Glass + Clean macOS 14/15 Fallback)

public struct KKPrimaryButtonStyle: PrimitiveButtonStyle {
    public init() {}

    public func makeBody(configuration: Configuration) -> some View {
        if #available(macOS 26.0, *) {
            Button(role: configuration.role, action: configuration.trigger) {
                configuration.label
                    .font(KKFont.bodyMedium)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
            .buttonStyle(.glassProminent)
            .tint(KKTheme.accent)
        } else {
            Button(role: configuration.role, action: configuration.trigger) {
                configuration.label
            }
            .buttonStyle(KKLegacyPrimaryButtonStyle())
        }
    }
}

public struct KKSecondaryButtonStyle: PrimitiveButtonStyle {
    public init() {}

    public func makeBody(configuration: Configuration) -> some View {
        if #available(macOS 26.0, *) {
            Button(role: configuration.role, action: configuration.trigger) {
                configuration.label
                    .font(KKFont.bodyMedium)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
            .buttonStyle(.glass)
            .tint(nil)
        } else {
            Button(role: configuration.role, action: configuration.trigger) {
                configuration.label
            }
            .buttonStyle(KKLegacySecondaryButtonStyle())
        }
    }
}

public struct KKDestructiveButtonStyle: PrimitiveButtonStyle {
    public init() {}

    public func makeBody(configuration: Configuration) -> some View {
        if #available(macOS 26.0, *) {
            Button(role: configuration.role ?? .destructive, action: configuration.trigger) {
                configuration.label
                    .font(KKFont.bodyMedium)
                    .foregroundStyle(KKTheme.statusDanger)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
            .buttonStyle(.glass)
            .tint(nil)
        } else {
            Button(role: configuration.role ?? .destructive, action: configuration.trigger) {
                configuration.label
            }
            .buttonStyle(KKLegacyDestructiveButtonStyle())
        }
    }
}

/// Compact circular/capsule Liquid Glass icon button style (e.g. `?` help button or icon-only toolbar action).
public struct KKIconGlassButtonStyle: PrimitiveButtonStyle {
    public init() {}

    public func makeBody(configuration: Configuration) -> some View {
        if #available(macOS 26.0, *) {
            Button(role: configuration.role, action: configuration.trigger) {
                configuration.label
            }
            .buttonStyle(.glass)
            .buttonBorderShape(.circle)
            .tint(nil)
        } else {
            Button(role: configuration.role, action: configuration.trigger) {
                configuration.label
            }
            .buttonStyle(KKLegacyIconButtonStyle())
        }
    }
}

/// Equal-width flexible capsule button style for segmented/preset rows (e.g. MenuBar Caffeinate & Fan presets).
/// Uses native `.glassProminent` (high-contrast active state) and `.glass` on macOS 26+, with high-contrast
/// accent/translucent capsule fallback on macOS 14/15 (never opaque `controlBackgroundColor`).
public struct KKEqualWidthSecondaryButtonStyle: PrimitiveButtonStyle {
    public let isHighlighted: Bool
    public let verticalPadding: CGFloat

    public init(isHighlighted: Bool = false, verticalPadding: CGFloat = 6) {
        self.isHighlighted = isHighlighted
        self.verticalPadding = verticalPadding
    }

    public func makeBody(configuration: Configuration) -> some View {
        if #available(macOS 26.0, *) {
            let size: ControlSize = verticalPadding <= 4 ? .small : (verticalPadding >= 8 ? .large : .regular)
            if isHighlighted {
                Button(role: configuration.role, action: configuration.trigger) {
                    configuration.label
                        .font(KKFont.metaMedium)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.glassProminent)
                .tint(KKTheme.accent)
                .controlSize(size)
            } else {
                Button(role: configuration.role, action: configuration.trigger) {
                    configuration.label
                        .font(KKFont.metaMedium)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.glass)
                .tint(nil)
                .controlSize(size)
            }
        } else {
            Button(role: configuration.role, action: configuration.trigger) {
                configuration.label
            }
            .buttonStyle(KKLegacyEqualWidthButtonStyle(isHighlighted: isHighlighted, verticalPadding: verticalPadding))
        }
    }
}

/// Interactive Liquid Glass capsule button style using `.glassEffect(.regular.interactive(), in: .capsule)` for
/// custom-sized pills or segmented selectors inside `KKGlassControlGroup`.
public struct KKGlassCapsuleButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    public let isSelected: Bool
    public let horizontalPadding: CGFloat
    public let verticalPadding: CGFloat

    public init(isSelected: Bool = false, horizontalPadding: CGFloat = 10, verticalPadding: CGFloat = 5) {
        self.isSelected = isSelected
        self.horizontalPadding = horizontalPadding
        self.verticalPadding = verticalPadding
    }

    public func makeBody(configuration: Configuration) -> some View {
        let base = configuration.label
            .font(KKFont.metaMedium)
            .foregroundStyle(
                isSelected
                    ? Color.white
                    : KKTheme.textPrimary.opacity(isEnabled ? 1.0 : 0.45)
            )
            .lineLimit(1)
            .padding(.horizontal, horizontalPadding)
            .padding(.vertical, verticalPadding)
            .contentShape(Capsule())

        if #available(macOS 26.0, *), !reduceTransparency {
            if isSelected {
                base.glassEffect(.regular.tint(KKTheme.accent).interactive(), in: .capsule)
            } else {
                base.glassEffect(.regular.interactive(), in: .capsule)
            }
        } else {
            base
                .background(
                    Capsule()
                        .fill(
                            isSelected
                                ? KKTheme.accent.opacity(configuration.isPressed ? 0.82 : 1.0)
                                : Color.primary.opacity(configuration.isPressed ? 0.14 : 0.08)
                        )
                )
                .overlay(
                    Capsule()
                        .strokeBorder(
                            isSelected ? KKTheme.accent.opacity(0.6) : KKTheme.glassPlatterBorder,
                            lineWidth: 0.75
                        )
                )
        }
    }
}

// MARK: - macOS 14/15 Fallback Button Styles

private struct KKLegacyPrimaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(KKFont.bodyMedium)
            .foregroundStyle(Color.white)
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .padding(.horizontal, KKSpace.md)
            .padding(.vertical, 6)
            .background(
                Capsule()
                    .fill(KKTheme.accent.opacity(isEnabled ? (configuration.isPressed ? 0.82 : 1.0) : 0.4))
            )
    }
}

private struct KKLegacySecondaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(KKFont.bodyMedium)
            .foregroundStyle(KKTheme.textPrimary.opacity(isEnabled ? 1.0 : 0.45))
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .padding(.horizontal, KKSpace.md)
            .padding(.vertical, 6)
            .background(
                Capsule()
                    .fill(Color.primary.opacity(configuration.isPressed ? 0.14 : 0.07))
            )
            .overlay(
                Capsule()
                    .strokeBorder(KKTheme.hairlineSeparator, lineWidth: 0.75)
            )
    }
}

private struct KKLegacyDestructiveButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(KKFont.bodyMedium)
            .foregroundStyle(KKTheme.statusDanger.opacity(isEnabled ? 1.0 : 0.45))
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .padding(.horizontal, KKSpace.md)
            .padding(.vertical, 6)
            .background(
                Capsule()
                    .fill(KKTheme.statusDanger.opacity(configuration.isPressed ? 0.18 : 0.10))
            )
            .overlay(
                Capsule()
                    .strokeBorder(KKTheme.statusDanger.opacity(0.30), lineWidth: 0.75)
            )
    }
}

private struct KKLegacyIconButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(KKTheme.textSecondary.opacity(isEnabled ? 1.0 : 0.45))
            .padding(6)
            .background(
                Circle()
                    .fill(Color.primary.opacity(configuration.isPressed ? 0.14 : 0.07))
            )
            .overlay(
                Circle()
                    .strokeBorder(KKTheme.hairlineSeparator, lineWidth: 0.75)
            )
    }
}

private struct KKLegacyEqualWidthButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    let isHighlighted: Bool
    let verticalPadding: CGFloat

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(KKFont.metaMedium)
            .foregroundStyle(
                isHighlighted
                    ? Color.white
                    : KKTheme.textPrimary.opacity(isEnabled ? 1.0 : 0.45)
            )
            .lineLimit(1)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, KKSpace.sm)
            .padding(.vertical, verticalPadding)
            .background(
                Capsule()
                    .fill(
                        isHighlighted
                            ? KKTheme.accent.opacity(configuration.isPressed ? 0.82 : 1.0)
                            : Color.primary.opacity(configuration.isPressed ? 0.14 : 0.07)
                    )
            )
            .overlay(
                Capsule()
                    .strokeBorder(
                        isHighlighted ? KKTheme.accent.opacity(0.5) : KKTheme.hairlineSeparator,
                        lineWidth: 0.75
                    )
            )
            .contentShape(Capsule())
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
                Text("模块已停用，后台任务与快捷键已暂停")
                    .font(KKFont.bodyMedium)
                    .foregroundStyle(KKTheme.textPrimary)
                    .lineLimit(1)
                Spacer(minLength: KKSpace.sm)
                Button("启用") {
                    registry.setModuleEnabled(moduleId, enabled: true)
                    HUDToast.shared.show("已启用 \(moduleName)", style: .success)
                }
                .buttonStyle(KKPrimaryButtonStyle())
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
