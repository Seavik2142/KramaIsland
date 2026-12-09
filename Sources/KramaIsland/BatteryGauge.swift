import SwiftUI

extension Battery.Info {
    func gaugeTint(neutral: Color = UI.primaryText) -> Color {
        if !onAC && percent <= 10 { return UI.semanticCritical }
        let lowThreshold = min(max(AppSettings.shared.batteryLowThreshold, 10), 35)
        if !onAC && percent <= lowThreshold { return UI.semanticWarning }
        if powerState == .charging || powerState == .full { return UI.semanticPositive }
        if isLowPowerMode { return UI.semanticWarning }
        return neutral
    }
}

private enum GaugeMotion: Equatable {
    case charge, confirm, warn, rest

    var duration: Double {
        switch self {
        case .charge: return 3.6
        case .confirm: return 0.6
        case .warn: return 1.6
        case .rest: return 0
        }
    }
}

struct BatteryGauge: View {
    let percent: Int
    let state: Battery.PowerState
    let tint: Color
    let width: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var motion: GaugeMotion {
        switch state {
        case .charging: return .charge
        case .full: return .confirm
        case .battery, .lowPower:
            let threshold = min(35, max(10, AppSettings.shared.batteryLowThreshold))
            return percent <= threshold ? .warn : .rest
        default: return .rest
        }
    }

    var body: some View {
        GaugeSequence(percent: percent, state: state, tint: tint, width: width,
                      motion: motion, still: reduceMotion || Motion.reduce)
            .id(motion)
            .accessibilityHidden(true)
    }
}

private struct GaugeSequence: View {
    let percent: Int
    let state: Battery.PowerState
    let tint: Color
    let width: CGFloat
    let motion: GaugeMotion
    let still: Bool
    @State private var start = Date()

    var body: some View {
        Group {
            if still || motion == .rest {
                frame(motion.duration)
            } else {
                // A finite schedule leaves no display timer running in an idle Settings window.
                let frames = (0...Int(ceil(motion.duration * 60))).lazy.map { start.addingTimeInterval(Double($0) / 60) }
                TimelineView(.explicit(frames)) { tick in
                    frame(max(0, tick.date.timeIntervalSince(start)))
                }
            }
        }
        .frame(width: width + 3, height: width * 0.50)
    }

    private func frame(_ elapsed: Double) -> some View {
        BatteryIconFrame(percent: percent, state: state, tint: tint, elapsed: elapsed, warning: motion == .warn)
    }
}

/// Artwork in a 35 × 16 coordinate space, including the terminal on the right.
struct BatteryIconFrame: View {
    let percent: Int
    let state: Battery.PowerState
    let tint: Color
    let elapsed: Double
    let warning: Bool

    var body: some View {
        Canvas { ctx, size in
            ctx.scaleBy(x: size.width / 35, y: size.height / 16)
            let shell = Path(roundedRect: CGRect(x: 0.7, y: 0.8, width: 30.6, height: 14.4), cornerRadius: 3.6)
            let pulse = warning && elapsed < 1.6 ? pow(sin(.pi * elapsed / 0.8), 2) : 0
            ctx.stroke(shell, with: .color(tint.opacity(0.66 + 0.34 * pulse)), lineWidth: 1.15 + pulse * 0.65)
            ctx.fill(Path(roundedRect: CGRect(x: 32.5, y: 5.5, width: 2, height: 5), cornerRadius: 1),
                     with: .color(tint.opacity(0.75)))
            let length = 27 * CGFloat(min(100, max(0, percent))) / 100
            let fill = Path(roundedRect: CGRect(x: 2.5, y: 2.6, width: length, height: 10.8),
                            cornerRadius: min(2, length / 2))
            ctx.fill(fill, with: .color(tint))
            if state == .charging && elapsed < 3.6 {
                let phase = elapsed.truncatingRemainder(dividingBy: 1.2) / 1.2
                let x = -8 + (length + 17) * phase
                ctx.fill(fill, with: .linearGradient(Gradient(colors: [.clear, .white.opacity(0.85), .clear]),
                         startPoint: CGPoint(x: x, y: 0), endPoint: CGPoint(x: x + 9, y: 0)))
            }
            var path = Path()
            if state == .full {
                path.move(to: CGPoint(x: 10.5, y: 8))
                path.addLine(to: CGPoint(x: 14.2, y: 11.5))
                path.addLine(to: CGPoint(x: 21.5, y: 4.3))
                path = path.trimmedPath(from: 0, to: min(1, elapsed / 0.52))
                ctx.stroke(path, with: .color(.black.opacity(0.88)), style: StrokeStyle(lineWidth: 2.1, lineCap: .round, lineJoin: .round))
            } else {
                let symbol: String?
                switch state {
                case .charging: symbol = "bolt.fill"
                case .hold: symbol = "pause.fill"
                case .connected: symbol = "powerplug.fill"
                case .lowPower: symbol = warning ? "exclamationmark" : "leaf.fill"
                default: symbol = warning ? "exclamationmark" : nil
                }
                if let symbol {
                    var glyph = ctx.resolve(Image(systemName: symbol))
                    glyph.shading = .color(percent >= 65 ? .black : .white)
                    let h = 9.5 + pulse * 2
                    let w = min(12, h * glyph.size.width / max(1, glyph.size.height))
                    ctx.draw(glyph, in: CGRect(x: 16 - w/2, y: 8 - h/2, width: w, height: h))
                }
            }
        }
    }
}
