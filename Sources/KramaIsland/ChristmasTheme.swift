import SwiftUI

enum ChristmasPalette {
    static let silver = Color(white: 0.84)
    static let cranberry = Color(red: 0.84, green: 0.20, blue: 0.26)
    static let pine = Color(red: 0.35, green: 0.64, blue: 0.49)
    static let brass = Color(red: 0.92, green: 0.74, blue: 0.48)
    static let burgundy = Color(red: 0.43, green: 0.09, blue: 0.17)
    static let lightSource = UnitPoint(x: 0.73, y: 0)
}

private struct ChristmasAccentKey: EnvironmentKey {
    static let defaultValue: Color? = nil
}

extension EnvironmentValues {
    var christmasAccent: Color? {
        get { self[ChristmasAccentKey.self] }
        set { self[ChristmasAccentKey.self] = newValue }
    }
}

/// Draw behind the controls so their labels, sliders and focus rings stay crisp.
struct ChristmasTrim: View {
    let notchWidth: CGFloat
    let notchHeight: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var opened = Date()

    var body: some View {
        Group {
            if reduceMotion || Motion.reduce {
                scene(elapsed: 0, still: true)
            } else {
                TimelineView(.animation(minimumInterval: 1.0 / 60)) { tick in
                    scene(elapsed: max(0, tick.date.timeIntervalSince(opened)), still: false)
                }
            }
        }
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }

    private func scene(elapsed: Double, still: Bool) -> some View {
        ZStack(alignment: .top) {
            Snowfall(elapsed: elapsed)
            SantaSleigh(notchWidth: notchWidth, elapsed: elapsed, still: still)
                .frame(height: notchHeight)
            ChristmasLetterpress(notchWidth: notchWidth, progress: still ? 1 : min(1, elapsed / 2.6))
                .frame(height: notchHeight)
        }
    }
}

private struct Snowfall: View {
    let elapsed: Double

    private struct Flake {
        let lane, phase, depth, breeze, speed: Double
    }

    private static let flakes: [Flake] = {
        var seed: UInt64 = 0xC0FFEE
        func sample() -> Double {
            seed = seed &* 6364136223846793005 &+ 1
            return Double(seed >> 11) / 9007199254740992
        }
        return (0..<200).map { _ in
            Flake(lane: sample(), phase: sample(), depth: sample(), breeze: sample(), speed: sample())
        }
    }()

    // Reuse one six-armed crystal; only its scale and orientation vary per flake.
    private static let crystal: Path = {
        var arm = Path()
        arm.move(to: .zero)
        arm.addLine(to: CGPoint(x: 0, y: -1))
        arm.move(to: CGPoint(x: -0.24, y: -0.76))
        arm.addLine(to: CGPoint(x: 0, y: -0.51))
        arm.addLine(to: CGPoint(x: 0.24, y: -0.76))

        var shape = Path()
        for index in 0..<6 {
            shape.addPath(arm, transform: CGAffineTransform(rotationAngle: Double(index) * .pi / 3))
        }
        return shape
    }()

    var body: some View {
        Canvas { context, size in
            let count = min(Self.flakes.count, Int(size.width * size.height / 820))
            let wind = 5 * sin(elapsed * 0.42)
            for flake in Self.flakes.prefix(count) {
                let speed = 12 + 20 * flake.depth + 7 * flake.speed
                let height = size.height + 12
                let phase = (flake.phase + elapsed * speed / height).truncatingRemainder(dividingBy: 1)
                let y = height * phase - 6
                let sway = sin(elapsed * (0.42 + flake.breeze * 0.5) + flake.phase * 2 * .pi)
                let width = size.width + 16
                let drift = elapsed * (2 + 3 * flake.depth) + wind + sway * (3 + 8 * flake.depth)
                let track = flake.lane * width + drift
                let x = track - floor(track / width) * width - 8
                let fade = min(1, phase * 20, (1 - phase) * 16)
                // A pool of light falls from the upper right. A flake brightens as it crosses it.
                let dx = (x / max(size.width, 1) - ChristmasPalette.lightSource.x) * 2.5
                let dy = y / height
                let light = max(0, 1 - dx * dx - dy * dy)
                let ink = Color.white.opacity((0.14 + 0.48 * flake.depth + 0.35 * light * light) * fade)

                if flake.depth > 0.76 {
                    let radius = 3.1 + 2.2 * flake.breeze
                    var flakeContext = context
                    flakeContext.translateBy(x: x, y: y)
                    flakeContext.rotate(by: .radians(flake.phase * 2 * .pi + elapsed * (flake.breeze - 0.5) * 0.55))
                    flakeContext.scaleBy(x: radius, y: radius)
                    flakeContext.stroke(Self.crystal, with: .color(ink),
                                        style: StrokeStyle(lineWidth: 0.8 / radius, lineCap: .round, lineJoin: .round))
                } else {
                    let radius = 0.55 + 0.9 * flake.depth
                    let fleck = CGRect(x: x - radius, y: y - radius, width: 2 * radius, height: 1.65 * radius)
                    context.fill(Path(ellipseIn: fleck), with: .color(ink))
                }
            }
        }
    }
}

struct ChristmasLetterpress: View {
    let notchWidth: CGFloat
    let progress: Double

    var body: some View {
        Canvas { ctx, size in
            let wing = (size.width - notchWidth) / 2
            guard wing >= 23 else { return }
            // Keep the sprig at its print size even on very wide displays.
            let scale = min(1, (wing - 7) / 48, size.height / 24)
            let y = size.height * 0.57
            var sprig = ctx
            sprig.translateBy(x: size.width - 12, y: y + 5 * scale)
            let breeze = sin(progress * 3.5 * .pi) * pow(1 - progress, 3)
            sprig.rotate(by: .degrees(6 * breeze))
            sprig.scaleBy(x: -scale, y: scale)
            var stem = Path()
            stem.move(to: .zero)
            stem.addQuadCurve(to: CGPoint(x: 40, y: -7), control: CGPoint(x: 23, y: -1))
            sprig.stroke(stem, with: .color(ChristmasPalette.brass.opacity(0.66)), lineWidth: 0.9)
            for i in 1...8 {
                let x = CGFloat(i) * 4
                let base = -0.08 * x - 0.002 * x * x
                let length = 8 - CGFloat(i) * 0.45
                var needles = Path()
                for side: CGFloat in [-1, 1] {
                    needles.move(to: CGPoint(x: x, y: base))
                    needles.addQuadCurve(to: CGPoint(x: x + 6, y: base + side * length),
                                         control: CGPoint(x: x + 4.5, y: base + side * 2))
                }
                sprig.stroke(needles, with: .color(ChristmasPalette.pine),
                             style: StrokeStyle(lineWidth: 1.15, lineCap: .round))
            }
            for p in [CGPoint(x: 3, y: -2), CGPoint(x: 7, y: -4), CGPoint(x: 7, y: 0)] {
                sprig.fill(Path(ellipseIn: CGRect(x: p.x - 1.8, y: p.y - 1.8, width: 3.6, height: 3.6)),
                           with: .color(ChristmasPalette.cranberry))
            }

            // A single glass bauble swings from the sprig, then comes to rest.
            var bauble = sprig
            bauble.translateBy(x: 38, y: -6.4)
            bauble.scaleBy(x: -1, y: 1)
            bauble.rotate(by: .radians(0.65 * sin(progress * 4.5 * .pi) * pow(1 - progress, 2)))
            var thread = Path()
            thread.move(to: .zero)
            thread.addLine(to: CGPoint(x: 0, y: 7))
            bauble.stroke(thread, with: .color(ChristmasPalette.brass), lineWidth: 0.7)
            let globe = Path(ellipseIn: CGRect(x: -3.8, y: 7, width: 7.6, height: 7.6))
            bauble.fill(globe, with: .linearGradient(
                Gradient(colors: [Color(red: 1, green: 0.62, blue: 0.54), ChristmasPalette.cranberry, ChristmasPalette.burgundy]),
                startPoint: CGPoint(x: -3, y: 8), endPoint: CGPoint(x: 3, y: 14)))
            let glint = pow(sin(.pi * progress), 8)
            bauble.fill(Path(ellipseIn: CGRect(x: -2.2 + glint, y: 8.7, width: 1.6 + glint, height: 1.6)),
                         with: .color(.white.opacity(0.75 + 0.25 * glint)))
        }
    }
}
