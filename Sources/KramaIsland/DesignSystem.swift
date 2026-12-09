import AppKit
import SwiftUI

/// Centralized Apple Native Monochrome Design System for KramaIsland.
///
/// Defines all surface fills, monochrome typography scale, spacing/dimension tokens,
/// corner radii, subtle interactive states, and reusable controls so the Dynamic Island,
/// horizontal Control Center, Shelf, Inbox, and Launcher share one restrained macOS language.
enum UI {
    // MARK: - Corner Radii
    static let cardRadius: CGFloat = 14
    static let tileRadius: CGFloat = 10
    static let pillRadius: CGFloat = 7

    // MARK: - Spacing & Density
    static let cardPadding: CGFloat = 11
    static let stack: CGFloat = 8           // vertical spacing between grouped surfaces
    static let columnGap: CGFloat = 10      // horizontal spacing between columns
    static let gridGap: CGFloat = 7         // spacing between controls inside a shared surface

    // MARK: - Component Dimensions
    static let headerButtonSize: CGFloat = 22
    static let compactButtonSize: CGFloat = 19
    static let toggleHeight: CGFloat = 36
    static let presetHeight: CGFloat = 26

    // MARK: - Icon Sizes
    static let iconSmall: CGFloat = 9.5
    static let iconRegular: CGFloat = 10.5
    static let iconMedium: CGFloat = 12

    // MARK: - Monochrome Surfaces (Graphite / Charcoal / Deep Gray / Native Dark Material)
    static var cardFill: Color { .white.opacity(AppSettings.shared.translucentShade ? 0.065 : 0.05) }
    static let cardHoverFill = Color.white.opacity(0.095)
    static let cardStroke = Color.white.opacity(0.085)
    /// Crisp top-lit monochrome hairline rim matching native dark macOS glass.
    static let cardEdge = LinearGradient(
        colors: [.white.opacity(0.10), .white.opacity(0.035)],
        startPoint: .top,
        endPoint: .bottom
    )
    static let tileFill = Color.white.opacity(0.045)
    static let tileHoverFill = Color.white.opacity(0.09)
    static let tileActiveFill = Color.white.opacity(0.13)
    static let tileActiveHoverFill = Color.white.opacity(0.17)
    static let tileStroke = Color.white.opacity(0.065)
    static let tileActiveStroke = Color.white.opacity(0.20)

    static let controlFill = Color.white.opacity(0.09)
    static let controlHoverFill = Color.white.opacity(0.15)
    static let controlPressedFill = Color.white.opacity(0.065)
    static let activeSurface = Color.white.opacity(0.92)
    static let activeSurfaceHover = Color.white.opacity(0.98)
    static let onActiveSurface = Color(white: 0.08)

    static let track = Color.white.opacity(0.14)
    static let trackFill = Color.white.opacity(0.90)
    static let divider = Color.white.opacity(0.075)

    // MARK: - Monochrome Text Hierarchy
    static let primaryText = Color.white.opacity(0.95)
    static let secondaryText = Color.white.opacity(0.68)
    static let tertiaryText = Color.white.opacity(0.50)
    static let muted = Color.white.opacity(0.50)

    // MARK: - Minimal Semantic Status Colors
    // Used strictly for meaningful states (errors, warnings, critical battery, active hardware indicators).
    static let semanticCritical = Color(red: 0.96, green: 0.38, blue: 0.36)
    static let semanticWarning = Color(red: 0.96, green: 0.76, blue: 0.28)
    static let semanticPositive = Color(red: 0.36, green: 0.82, blue: 0.48)

    // Legacy semantic aliases preserved for compact LiveActivity / Launcher / Battery status badges.
    static let focus = Color(red: 0.71, green: 0.57, blue: 1.00)
    static let mic = Color(red: 1.00, green: 0.63, blue: 0.24)
    static let camera = Color(red: 0.33, green: 0.86, blue: 0.47)
    static let success = semanticPositive
    static let warning = semanticWarning
    static let danger = semanticCritical
    static let info = Color(red: 0.42, green: 0.70, blue: 1.00)
    static let timer = Color(red: 1.00, green: 0.62, blue: 0.04)

    // MARK: - Typography Scale
    static let windowTitle: Font = .system(size: 13, weight: .semibold, design: .rounded)
    static let sectionTitle: Font = .system(size: 10, weight: .semibold)
    static let controlLabel: Font = .system(size: 11.5, weight: .medium)
    static let controlSubLabel: Font = .system(size: 10, weight: .regular)
    static let metaFont: Font = .system(size: 9.5, weight: .medium)

    static func title(_ size: CGFloat = 11.5) -> Font { .system(size: size, weight: .semibold) }
    static func body(_ size: CGFloat = 10.5) -> Font { .system(size: size, weight: .regular) }
    static func caption(_ size: CGFloat = 9) -> Font { .system(size: size, weight: .medium) }
    static func numeral(_ size: CGFloat) -> Font { .system(size: size, weight: .semibold, design: .rounded) }
    static let eyebrow: Font = sectionTitle

    // MARK: - Reduced-Motion Safe Transitions
    static var smoothTransition: Animation {
        Motion.reduce ? .easeInOut(duration: 0.10) : .easeOut(duration: 0.16)
    }
}

// MARK: - Interactive Button Style (Subtle Press Without Bouncing)

/// Native macOS subtle tactile press style: crisp opacity feedback on press with zero scaling gimmicks.
struct MonoPressableButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.88 : 1.0)
            .scaleEffect(configuration.isPressed && !Motion.reduce ? 0.985 : 1)
            .animation(Motion.reduce ? .easeOut(duration: 0.10) : .easeOut(duration: 0.14), value: configuration.isPressed)
    }
}

// MARK: - Surfaces

/// Unified dark monochrome surface container with top-lit hairline stroke and continuous corners.
/// Optional `tint` is preserved for hover-readout compatibility; Shade surfaces omit `tint` to stay
/// strictly monochrome.
struct IslandCard: ViewModifier {
    var padding: CGFloat = UI.cardPadding
    var tint: Color? = nil

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: UI.cardRadius, style: .continuous)
        content
            .padding(padding)
            .background {
                ZStack {
                    shape.fill(UI.cardFill)
                    if let tint {
                        shape.fill(
                            LinearGradient(
                                colors: [tint.opacity(0.18), tint.opacity(0.04)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .transition(.opacity)
                    }
                }
                .animation(.easeInOut(duration: Motion.reduce ? 0.12 : 0.30), value: tint)
            }
            .overlay(shape.strokeBorder(UI.cardEdge, lineWidth: 0.85))
    }
}

extension View {
    func islandCard(padding: CGFloat = UI.cardPadding, tint: Color? = nil) -> some View {
        modifier(IslandCard(padding: padding, tint: tint))
    }
}

struct HairlineDivider: View {
    var body: some View {
        Rectangle()
            .fill(UI.divider)
            .frame(height: 1)
    }
}

// MARK: - Icons & Buttons

/// Compact glyph badge on a rounded square surface.
struct IconBadge: View {
    let symbol: String
    var tint: Color = .white
    var size: CGFloat = 28
    var filled = false

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.44, weight: .semibold))
            .foregroundStyle(filled ? Theme.on(tint) : tint)
            .frame(width: size, height: size)
            .background(
                filled ? tint : tint.opacity(0.12),
                in: RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
            )
    }
}

/// Circular monochrome icon button with crisp hover & pressed states and accessibility label.
struct IconButton: View {
    let symbol: String
    var size: CGFloat = UI.headerButtonSize
    var tint: Color? = nil
    var active: Bool = false
    var help = ""
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size * 0.42, weight: .semibold))
                .foregroundStyle(foreground)
                .frame(width: size, height: size)
                .background(fill, in: Circle())
                .overlay(
                    Circle().strokeBorder(
                        active ? Color.clear : Color.white.opacity(hovering ? 0.14 : 0.06),
                        lineWidth: 0.6
                    )
                )
                .contentShape(Circle())
        }
        .buttonStyle(MonoPressableButtonStyle())
        .onHover { hovering = $0 }
        .animation(UI.smoothTransition, value: hovering)
        .help(help)
        .accessibilityLabel(help.isEmpty ? symbol : help)
    }

    private var foreground: Color {
        if active { return UI.onActiveSurface }
        if let tint { return tint }
        return hovering ? UI.primaryText : Color.white.opacity(0.84)
    }

    private var fill: Color {
        if active { return hovering ? UI.activeSurfaceHover : UI.activeSurface }
        if let tint { return tint.opacity(hovering ? 0.24 : 0.15) }
        return hovering ? UI.controlHoverFill : UI.controlFill
    }
}

/// Compact capsule text button in Apple Native monochrome: `prominent` uses crisp white fill with
/// charcoal text; default uses elevated graphite with subtle hover lift.
struct PillButton: View {
    let title: String
    var symbol: String? = nil
    var prominent = false
    var small = false
    var help = ""
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4.5) {
                if let symbol {
                    Image(systemName: symbol)
                        .font(.system(size: small ? 9 : 10, weight: .semibold))
                }
                Text(title)
                    .font(.system(size: small ? 10 : 11, weight: .semibold))
                    .lineLimit(1)
                    .fixedSize()
            }
            .foregroundStyle(prominent ? UI.onActiveSurface : (hovering ? UI.primaryText : Color.white.opacity(0.86)))
            .padding(.horizontal, small ? 8.5 : 11)
            .frame(height: small ? 22 : 26)
            .background(fill, in: Capsule())
            .overlay(
                Capsule().strokeBorder(
                    prominent ? Color.clear : Color.white.opacity(hovering ? 0.16 : 0.07),
                    lineWidth: 0.65
                )
            )
            .contentShape(Capsule())
        }
        .buttonStyle(MonoPressableButtonStyle())
        .onHover { hovering = $0 }
        .animation(UI.smoothTransition, value: hovering)
        .help(help.isEmpty ? title : help)
        .accessibilityLabel(help.isEmpty ? title : help)
    }

    private var fill: Color {
        if prominent { return hovering ? UI.activeSurfaceHover : UI.activeSurface }
        return hovering ? UI.controlHoverFill : UI.controlFill
    }
}

/// Keyboard shortcut badge (`⌥ Space`, `↩`).
struct KeyCap: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 10, weight: .medium, design: .rounded))
            .foregroundStyle(UI.secondaryText)
            .padding(.horizontal, 6)
            .padding(.vertical, 2.5)
            .background(UI.controlFill, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
    }
}

/// Compact status chip used in hover / live status readouts.
struct StatusPill: View {
    let symbol: String
    let text: String
    let tint: Color
    var iconOnly = false

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: symbol).font(.system(size: 9, weight: .bold))
            if !iconOnly {
                Text(text).font(.system(size: 9.5, weight: .semibold)).lineLimit(1).fixedSize()
            }
        }
        .foregroundStyle(tint)
        .padding(.horizontal, iconOnly ? 7 : 8)
        .frame(height: 22)
        .background(tint.opacity(0.16), in: Capsule())
        .help(text)
    }
}

/// Compact monochrome status indicator pill with optional dot (defaults to monochrome; semantic tint
/// only when expressing warning/error/active connection status).
struct CompactStatusPill: View {
    var symbol: String? = nil
    let text: String
    var dotColor: Color? = nil
    var emphasized: Bool = false

    var body: some View {
        HStack(spacing: 3.5) {
            if let dotColor {
                Circle()
                    .fill(dotColor)
                    .frame(width: 4.5, height: 4.5)
            }
            if let symbol {
                Image(systemName: symbol)
                    .font(.system(size: 8.5, weight: .semibold))
            }
            Text(text)
                .font(.system(size: 9, weight: .semibold))
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
        }
        .foregroundStyle(emphasized ? UI.primaryText : UI.secondaryText)
        .padding(.horizontal, 6.5)
        .frame(height: 18)
        .background(emphasized ? UI.tileActiveFill : UI.controlFill, in: Capsule())
        .overlay(
            Capsule().strokeBorder(Color.white.opacity(emphasized ? 0.16 : 0.06), lineWidth: 0.6)
        )
    }
}

/// Consistent section header row: 14 pt mark, tracked uppercase label, optional count badge, and trailing actions.
struct Eyebrow<Trailing: View>: View {
    enum Mark { case symbol(String), image(NSImage) }

    let mark: Mark
    let title: String
    var count: Int? = nil
    @ViewBuilder let trailing: () -> Trailing

    init(symbol: String, _ title: String, count: Int? = nil, @ViewBuilder trailing: @escaping () -> Trailing) {
        self.mark = .symbol(symbol); self.title = title; self.count = count; self.trailing = trailing
    }
    init(image: NSImage, _ title: String, count: Int? = nil, @ViewBuilder trailing: @escaping () -> Trailing) {
        self.mark = .image(image); self.title = title; self.count = count; self.trailing = trailing
    }

    var body: some View {
            HStack(spacing: 5) {
                switch mark {
                case .symbol(let s):
                    Image(systemName: s)
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(UI.secondaryText)
                        .frame(width: 12, height: 12)
                case .image(let i):
                    Image(nsImage: i)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: 13, height: 13)
                }
                Text(title.uppercased())
                    .font(UI.sectionTitle)
                    .tracking(0.6)
                    .foregroundStyle(UI.secondaryText)
                    .lineLimit(1)
            if let count, count > 1 {
                Text("\(count)")
                    .font(.system(size: 9, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(UI.secondaryText)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .background(UI.controlFill, in: Capsule())
            }
            Spacer(minLength: 4)
            HStack(spacing: 5) { trailing() }
        }
    }
}

extension Eyebrow where Trailing == EmptyView {
    init(symbol: String, _ title: String, count: Int? = nil) {
        self.init(symbol: symbol, title, count: count) { EmptyView() }
    }
}

// MARK: - Reusable Expandable Disclosure Trigger

/// Clean native disclosure trigger row for revealing secondary controls or detailed views inside a
/// shared monochrome surface.
struct ExpandableDisclosureRow: View {
    let symbol: String
    let title: String
    var summary: String? = nil
    let isExpanded: Bool
    var help: String = ""
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button {
            Feedback.tap()
            action()
        } label: {
            HStack(spacing: 5) {
                Image(systemName: symbol)
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(isExpanded ? UI.primaryText : UI.secondaryText)
                    .frame(width: 12)
                Text(title)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(isExpanded ? UI.primaryText : Color.white.opacity(0.78))
                    .lineLimit(1)
                if let summary, !summary.isEmpty, !isExpanded {
                    Text("· \(summary)")
                        .font(.system(size: 9.5, weight: .regular))
                        .foregroundStyle(UI.tertiaryText)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                Spacer(minLength: 4)
                Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(isExpanded ? UI.primaryText : UI.secondaryText)
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 3.5)
            .background(
                hovering || isExpanded ? UI.tileFill : Color.clear,
                in: RoundedRectangle(cornerRadius: UI.pillRadius, style: .continuous)
            )
            .contentShape(RoundedRectangle(cornerRadius: UI.pillRadius, style: .continuous))
        }
        .buttonStyle(MonoPressableButtonStyle())
        .onHover { hovering = $0 }
        .animation(UI.smoothTransition, value: hovering)
        .help(help.isEmpty ? title : help)
        .accessibilityLabel(title)
        .accessibilityValue(isExpanded ? "Expanded" : "Collapsed")
    }
}

// MARK: - Controls

/// Horizontal monochrome progress track shared by scrubbers, battery bar, and HUD bars.
struct TrackBar: View {
    let fraction: Double
    var tint: Color = UI.trackFill
    var height: CGFloat = 4

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(UI.track)
                Capsule()
                    .fill(tint)
                    .frame(width: geo.size.width * CGFloat(max(0, min(1, fraction))))
            }
        }
        .frame(height: height)
    }
}

/// Dense Apple Native monochrome slider with hover/drag thumb reveal, smooth scrubbing, and numeric readout.
struct MonoSliderRow: View {
    let lowSymbol: String
    let highSymbol: String
    let title: String
    let value: Double
    var disabled: Bool = false
    let onChange: (Double) -> Void
    @State private var hovering = false
    @State private var dragging = false

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 5) {
                Text(title.uppercased())
                    .font(UI.sectionTitle)
                    .tracking(0.55)
                    .foregroundStyle(UI.secondaryText)
                Spacer()
                Text("\(Int((min(max(value, 0), 1) * 100).rounded()))%")
                    .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(UI.primaryText.opacity(0.84))
            }

            HStack(spacing: 6) {
                Image(systemName: lowSymbol)
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(UI.secondaryText)
                    .frame(width: 11)

                GeometryReader { geo in
                    let w = max(1, geo.size.width)
                    let clamped = min(max(value, 0), 1)
                    let x = w * CGFloat(clamped)
                    let barH: CGFloat = (hovering || dragging) && !disabled ? 5.5 : 4
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(UI.track)
                            .overlay(Capsule().strokeBorder(Color.white.opacity(0.06), lineWidth: 0.5))
                            .frame(height: barH)
                        Capsule().fill(UI.trackFill).frame(width: max(0, x), height: barH)
                        Circle()
                            .fill(Color.white)
                            .frame(width: 10, height: 10)
                            .offset(x: min(max(0, x - 5), w - 10))
                            .shadow(color: .black.opacity(0.35), radius: 2, y: 1)
                            .opacity((hovering || dragging) && !disabled ? 1 : 0)
                    }
                    .frame(maxHeight: .infinity)
                    .contentShape(Rectangle().inset(by: -5))
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { drag in
                                guard !disabled else { return }
                                dragging = true
                                onChange(Double(drag.location.x / w))
                            }
                            .onEnded { _ in dragging = false }
                    )
                }
                .frame(height: 12)
                .onHover { hovering = $0 }
                .animation(UI.smoothTransition, value: hovering)

                Image(systemName: highSymbol)
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(UI.secondaryText)
                    .frame(width: 11)
            }
        }
        .opacity(disabled ? 0.42 : 1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue("\(Int((min(max(value, 0), 1) * 100).rounded())) percent")
    }
}

/// Dense Apple Native monochrome toggle tile designed to sit cleanly inside a shared Control Center
/// surface. Enabled state uses a crisp white icon disc with obsidian glyph and elevated graphite tile;
/// disabled/off state uses neutral charcoal and secondary gray typography.
struct ControlModule: View {
    let symbol: String
    let title: String
    let status: String
    let on: Bool
    var semanticTint: Color? = nil
    var disabled: Bool = false
    var help = ""
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button {
            guard !disabled else { return }
            Feedback.tap()
            action()
        } label: {
            let showTrailingDetail = status != "On" && status != "Off" && !status.isEmpty
            HStack(spacing: 5.5) {
                Image(systemName: symbol)
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(iconForeground)
                    .frame(width: 20, height: 20)
                    .background(iconBackground, in: Circle())
                Text(title)
                    .font(UI.controlLabel)
                    .foregroundStyle(on ? UI.primaryText : Color.white.opacity(0.80))
                    .lineLimit(1)
                    .minimumScaleFactor(0.88)
                    .layoutPriority(1)
                Spacer(minLength: 2)
                if showTrailingDetail {
                    Text(status)
                        .font(UI.controlSubLabel)
                        .foregroundStyle(statusForeground)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
            .padding(.horizontal, 6)
            .frame(maxWidth: .infinity)
            .frame(height: UI.toggleHeight)
            .background(tileBackground, in: RoundedRectangle(cornerRadius: UI.tileRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: UI.tileRadius, style: .continuous)
                    .strokeBorder(tileBorder, lineWidth: 0.65)
            )
            .contentShape(RoundedRectangle(cornerRadius: UI.tileRadius, style: .continuous))
        }
        .buttonStyle(MonoPressableButtonStyle())
        .disabled(disabled)
        .opacity(disabled ? 0.44 : 1)
        .onHover { hovering = $0 }
        .animation(UI.smoothTransition, value: hovering)
        .animation(UI.smoothTransition, value: on)
        .help(help.isEmpty ? "\(title): \(status)" : help)
        .accessibilityLabel(title)
        .accessibilityValue(status)
    }

    private var iconBackground: Color {
        if on {
            if let semanticTint { return semanticTint }
            return UI.activeSurface
        }
        return hovering ? UI.controlHoverFill : UI.controlFill
    }

    private var iconForeground: Color {
        if on {
            if let semanticTint { return Theme.on(semanticTint) }
            return UI.onActiveSurface
        }
        return Color.white.opacity(hovering ? 0.92 : 0.78)
    }

    private var statusForeground: Color {
        if on {
            if let semanticTint { return semanticTint }
            return Color.white.opacity(0.76)
        }
        return UI.secondaryText
    }

    private var tileBackground: Color {
        if on { return hovering ? UI.tileActiveHoverFill : UI.tileActiveFill }
        return hovering ? UI.tileHoverFill : UI.tileFill
    }

    private var tileBorder: Color {
        if on { return UI.tileActiveStroke }
        return hovering ? Color.white.opacity(0.11) : UI.tileStroke
    }
}
