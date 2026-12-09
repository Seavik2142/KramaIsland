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
                        progress: engine.scanProgress, still: still,
                        offset: engine.faceDetectedInFrame ? engine.faceOffset : .zero)
    }
}

/// Paths use a 32-point coordinate system so the corners and face retain the same proportions.
struct FaceScanArtwork: View {
    let phase: FaceScanPhase
    let elapsed: TimeInterval
    let progress: Double
    let still: Bool
    var offset: CGSize = .zero
    static let scanTint = Color(red: 0.47, green: 0.86, blue: 0.99)

    var body: some View {
        Canvas { context, size in
            let scale = min(size.width, size.height) / 32
            context.scaleBy(x: scale, y: scale)
            let stroke = StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round)
            let white = Color(white: 0.93)
            let blue = Self.scanTint
            var frameTint = white.opacity(0.62)
            var faceOpacity = 1.0
            var scanY: CGFloat?
            var focusInset: CGFloat = 0
            var check = 0.0
            var symbol: String?

            switch phase {
            case .scanning:
                let wave = still ? 0.5 : (1 - cos(elapsed * 2 * .pi / 1.55)) / 2
                scanY = 5 + 22 * wave
                let acquire = still ? 1 : min(1, elapsed / 0.32)
                focusInset = -1.4 * pow(1 - acquire, 3)
                frameTint = blue.opacity(0.65 + 0.35 * min(1, max(0, progress)))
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
            corners.translateBy(x: focusInset, y: focusInset)
            corners.scaleBy(x: (32 - 2 * focusInset) / 32, y: (32 - 2 * focusInset) / 32)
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
                if scanY != nil && !still {
                    face.translateBy(x: offset.width * 1.35, y: offset.height * 1.1)
                }
                let outline = Self.faceOutline
                face.fill(outline, with: .color(blue.opacity(0.09 * faceOpacity)))
                face.stroke(outline, with: .color(white.opacity(0.83 * faceOpacity)),
                            style: StrokeStyle(lineWidth: 1.25, lineCap: .round))
                var contours = Path()
                for y in [11.5, 16.0, 20.5] {
                    contours.move(to: CGPoint(x: 6, y: y))
                    contours.addQuadCurve(to: CGPoint(x: 26, y: y), control: CGPoint(x: 16, y: y + 4))
                }
                contours.move(to: CGPoint(x: 15, y: 5))
                contours.addQuadCurve(to: CGPoint(x: 16, y: 27), control: CGPoint(x: 21, y: 16))
                face.clip(to: outline)
                face.stroke(contours, with: .color(white.opacity(0.38 * faceOpacity)), lineWidth: 0.9)
                if let y = scanY {
                    let band = CGRect(x: 5, y: y - 6, width: 22, height: 6)
                    face.fill(Path(band), with: .linearGradient(Gradient(colors: [.clear, blue.opacity(0.66)]),
                              startPoint: CGPoint(x: 16, y: band.minY), endPoint: CGPoint(x: 16, y: y)))
                    face.fill(Path(CGRect(x: 5, y: y - 0.8, width: 22, height: 1.6)), with: .color(blue))
                }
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

    private static let faceOutline: Path = {
        var path = Path()
        path.move(to: CGPoint(x: 16, y: 5.5))
        path.addCurve(to: CGPoint(x: 24, y: 14), control1: CGPoint(x: 21, y: 5.5), control2: CGPoint(x: 24, y: 8))
        path.addCurve(to: CGPoint(x: 16, y: 26.5), control1: CGPoint(x: 24, y: 21), control2: CGPoint(x: 19.7, y: 26.5))
        path.addCurve(to: CGPoint(x: 8, y: 14), control1: CGPoint(x: 12.3, y: 26.5), control2: CGPoint(x: 8, y: 21))
        path.addCurve(to: CGPoint(x: 16, y: 5.5), control1: CGPoint(x: 8, y: 8), control2: CGPoint(x: 11, y: 5.5))
        path.closeSubpath()
        return path
    }()

}
