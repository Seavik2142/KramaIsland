import SwiftUI

/// All surfaces use the engine's timestamps, including views mounted partway through a scan.
struct FaceScanGlyph: View {
    @ObservedObject var engine: FaceScanEngine
    let size: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            switch engine.phase {
            case .scanning where !reduceMotion && !Motion.reduce:
                TimelineView(.animation(minimumInterval: 1 / 60)) { frame in
                    artwork(elapsed: frame.date.timeIntervalSince(engine.scanStartedAt))
                }
            case .verified where !reduceMotion && !Motion.reduce:
                let start = engine.phaseStartedAt
                let frames = (0...24).map { start.addingTimeInterval(Double($0) / 60) }
                TimelineView(.explicit(frames)) { frame in
                    artwork(elapsed: frame.date.timeIntervalSince(start))
                }
            default:
                artwork(elapsed: 0, still: true)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    private func artwork(elapsed: TimeInterval, still: Bool = false) -> some View {
        FaceScanArtwork(phase: engine.phase, elapsed: max(0, elapsed),
                        progress: engine.scanProgress, still: still)
    }
}

/// Paths use a 32-point coordinate system so the corners and face retain the same proportions.
struct FaceScanArtwork: View {
    let phase: FaceScanPhase
    let elapsed: TimeInterval
    let progress: Double
    let still: Bool

    var body: some View {
        Canvas { context, size in
            let scale = min(size.width, size.height) / 32
            context.scaleBy(x: scale, y: scale)
            let stroke = StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round)
            let white = Color(white: 0.93)
            let blue = Color(red: 0.55, green: 0.82, blue: 1)
            var frameTint = white.opacity(0.62)
            var faceOpacity = 1.0
            var travel = 0.0
            var check = 0.0
            var symbol: String?

            switch phase {
            case .scanning:
                let wave = still ? 0.5 : (1 - cos(elapsed * 2 * .pi / 1.65)) / 2
                travel = still ? 0 : sin(elapsed * 2 * .pi / 1.65) * 0.9
                frameTint = blue.opacity(0.65 + 0.35 * min(1, max(0, progress)))
                let y = 5 + 22 * wave
                var beam = Path()
                beam.move(to: CGPoint(x: 4, y: y))
                beam.addLine(to: CGPoint(x: 28, y: y))
                context.stroke(beam, with: .linearGradient(Gradient(colors: [.clear, blue.opacity(0.72), .clear]),
                    startPoint: CGPoint(x: 4, y: y), endPoint: CGPoint(x: 28, y: y)), lineWidth: 1.25)
            case .verified:
                let t = still ? 1 : min(1, elapsed / 0.38)
                check = t * t * (3 - 2 * t)
                frameTint = UI.semanticPositive.opacity(0.72)
                faceOpacity = max(0, 1 - check * 3)
            case .multipleFaces:
                frameTint = UI.semanticWarning
                symbol = "person.2.fill"
            case .permissionNeeded:
                frameTint = UI.semanticWarning
                symbol = "camera"
            case .notRecognized:
                frameTint = UI.semanticCritical
                symbol = "xmark"
            case .noFace:
                faceOpacity = 0.42
            case .idle: break
            }

            // Four identical corner curves rotated around the centre form an open viewfinder.
            var corner = Path()
            corner.move(to: CGPoint(x: 3, y: 10))
            corner.addLine(to: CGPoint(x: 3, y: 7))
            corner.addQuadCurve(to: CGPoint(x: 7, y: 3), control: CGPoint(x: 3, y: 3))
            corner.addLine(to: CGPoint(x: 10, y: 3))
            var corners = context
            for _ in 0..<4 {
                corners.stroke(corner, with: .color(frameTint), style: stroke)
                corners.translateBy(x: 32, y: 0)
                corners.rotate(by: .degrees(90))
            }

            if let symbol {
                context.draw(Image(systemName: symbol).resizable().renderingMode(.template),
                             in: CGRect(x: 9, y: 10, width: 14, height: 12), style: .init())
            } else if faceOpacity > 0 {
                var face = context
                face.translateBy(x: travel, y: 0)
                var features = Path()
                for x in [10.5, 21.5] {
                    features.move(to: CGPoint(x: x, y: 11.5))
                    features.addLine(to: CGPoint(x: x, y: 14))
                }
                features.move(to: CGPoint(x: 16.5, y: 12))
                features.addLine(to: CGPoint(x: 16.5, y: 17))
                features.addQuadCurve(to: CGPoint(x: 14.5, y: 18.5), control: CGPoint(x: 16.5, y: 18.5))
                features.move(to: CGPoint(x: 11, y: 21))
                features.addQuadCurve(to: CGPoint(x: 21, y: 21), control: CGPoint(x: 16, y: 26))
                face.stroke(features, with: .color(white.opacity(faceOpacity)), style: stroke)
            }

            if check > 0 {
                var path = Path()
                path.move(to: CGPoint(x: 9, y: 16))
                path.addLine(to: CGPoint(x: 14, y: 21))
                path.addLine(to: CGPoint(x: 23, y: 11))
                context.stroke(path.trimmedPath(from: 0, to: check), with: .color(UI.semanticPositive),
                               style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
            }
        }
        .foregroundStyle(.white)
    }
}
