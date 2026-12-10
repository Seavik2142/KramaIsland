import SwiftUI

/// A miniature side-view illustration in the clear space to the left of the camera.
struct SantaSleigh: View {
    let notchWidth: CGFloat
    let elapsed: Double
    let still: Bool

    var body: some View {
        Canvas { context, size in
            let lane = (size.width - notchWidth) / 2
            let scale = min(1.12, (size.height - 2) / 29, (lane - 10) / 78)
            guard scale >= 0.50 else { return }
            let duration = 7.0
            let time = elapsed.truncatingRemainder(dividingBy: 16)
            guard still || time < duration else { return }
            let t = still ? 0.42 : time / duration
            let gait = still ? 0.4 : sin(time * 5)
            let width = 78 * scale
            var ink = context
            ink.clip(to: Path(CGRect(x: 0, y: 0, width: lane, height: size.height)))
            // Fade near each end to keep the hardware boundary quiet.
            let fade = min(1, t * 8, (1 - t) * 9)
            ink.opacity = fade * fade * (3 - 2 * fade)
            ink.translateBy(x: 4 + (lane - width - 8) * t,
                            y: (size.height - 29 * scale) / 2 + scale * (1 - sin(.pi * t)))
            ink.scaleBy(x: scale, y: scale)
            drawSleigh(in: ink)
            var deer = ink
            let lift = 0.75 * gait
            deer.translateBy(x: 0, y: lift)
            drawReindeer(in: deer, stride: gait)
            var reins = Path()
            reins.move(to: CGPoint(x: 25, y: 16))
            reins.addQuadCurve(to: CGPoint(x: 65, y: 12 + lift), control: CGPoint(x: 45, y: 24 - lift))
            ink.stroke(reins, with: .color(ChristmasPalette.gold.opacity(0.88)), lineWidth: 0.65)
        }
    }

    private func drawSleigh(in ctx: GraphicsContext) {
        let red = Color(red: 0.79, green: 0.19, blue: 0.21)
        let ivory = Color(red: 1, green: 0.96, blue: 0.86)
        let gold = ChristmasPalette.gold
        let rounded = StrokeStyle(lineWidth: 1.25, lineCap: .round, lineJoin: .round)

        // Runner, supports and the gift sack sit behind Santa and the lacquered body.
        var runner = Path()
        runner.move(to: CGPoint(x: 3, y: 26))
        runner.addQuadCurve(to: CGPoint(x: 29, y: 26), control: CGPoint(x: 15, y: 27))
        runner.addQuadCurve(to: CGPoint(x: 37, y: 22), control: CGPoint(x: 35, y: 26))
        runner.move(to: CGPoint(x: 9, y: 22))
        runner.addLine(to: CGPoint(x: 11, y: 26))
        runner.move(to: CGPoint(x: 25, y: 22))
        runner.addLine(to: CGPoint(x: 27, y: 26))
        ctx.stroke(runner, with: .color(gold), style: rounded)
        ctx.fill(Path(ellipseIn: CGRect(x: 4, y: 10, width: 11, height: 11)), with: .color(Color(red: 0.32, green: 0.56, blue: 0.41)))
        ctx.fill(Path(ellipseIn: CGRect(x: 7, y: 8, width: 4, height: 3)), with: .color(gold))
        ctx.fill(Path(ellipseIn: CGRect(x: 13, y: 11, width: 12, height: 12)), with: .color(red))
        ctx.fill(Path(ellipseIn: CGRect(x: 16, y: 5, width: 8, height: 8)), with: .color(Color(red: 0.99, green: 0.76, blue: 0.59)))
        var hat = Path()
        hat.move(to: CGPoint(x: 11, y: 7))
        hat.addQuadCurve(to: CGPoint(x: 23, y: 6), control: CGPoint(x: 18, y: -5))
        hat.addLine(to: CGPoint(x: 16, y: 6))
        hat.addLine(to: CGPoint(x: 11, y: 8))
        hat.closeSubpath()
        ctx.fill(hat, with: .color(red))
        ctx.fill(Path(ellipseIn: CGRect(x: 9.5, y: 6, width: 3.3, height: 3.3)), with: .color(ivory))
        ctx.fill(Path(roundedRect: CGRect(x: 15, y: 5, width: 9, height: 2.4), cornerRadius: 1), with: .color(ivory))
        var beard = Path()
        beard.move(to: CGPoint(x: 16, y: 8.5))
        beard.addQuadCurve(to: CGPoint(x: 24, y: 10), control: CGPoint(x: 20, y: 12))
        beard.addQuadCurve(to: CGPoint(x: 18, y: 16), control: CGPoint(x: 24, y: 14))
        beard.addQuadCurve(to: CGPoint(x: 16, y: 8.5), control: CGPoint(x: 15, y: 14))
        ctx.fill(beard, with: .color(ivory))
        ctx.fill(Path(ellipseIn: CGRect(x: 21.2, y: 8, width: 1.1, height: 1.1)), with: .color(.black))
        ctx.fill(Path(ellipseIn: CGRect(x: 23, y: 14, width: 4, height: 3)), with: .color(ivory))

        var body = Path()
        body.move(to: CGPoint(x: 2, y: 13))
        body.addQuadCurve(to: CGPoint(x: 25, y: 19), control: CGPoint(x: 9, y: 20))
        body.addQuadCurve(to: CGPoint(x: 34, y: 14), control: CGPoint(x: 31, y: 19))
        body.addQuadCurve(to: CGPoint(x: 27, y: 23), control: CGPoint(x: 34, y: 21))
        body.addQuadCurve(to: CGPoint(x: 6, y: 22), control: CGPoint(x: 14, y: 24))
        body.closeSubpath()
        ctx.fill(body, with: .linearGradient(Gradient(colors: [red, Color(red: 0.52, green: 0.10, blue: 0.16)]),
                                             startPoint: CGPoint(x: 0, y: 16), endPoint: CGPoint(x: 0, y: 24)))
        ctx.stroke(body.trimmedPath(from: 0, to: 0.43), with: .color(gold), style: rounded)
    }

    private func drawReindeer(in ctx: GraphicsContext, stride: Double) {
        let coat = Color(red: 0.83, green: 0.60, blue: 0.39)
        let leg = StrokeStyle(lineWidth: 1.65, lineCap: .round, lineJoin: .round)
        for index in 0..<4 {
            let front = index >= 2
            let far = index.isMultiple(of: 2)
            let step = (far == front ? 1.0 : -1.0) * stride
            let hip: CGFloat = front ? 63 : 54
            let knee = CGPoint(x: hip + (front ? 4 : -3) + step * 2.4, y: 19 - step)
            var limb = Path()
            limb.move(to: CGPoint(x: hip, y: 15))
            limb.addLine(to: knee)
            limb.addLine(to: CGPoint(x: knee.x - 2 + step * 3.3, y: 22 - step * 1.6))
            ctx.stroke(limb, with: .color(far ? Color(red: 0.50, green: 0.34, blue: 0.26) : coat), style: leg)
        }
        var silhouette = Path()
        silhouette.move(to: CGPoint(x: 50, y: 13))
        silhouette.addQuadCurve(to: CGPoint(x: 60, y: 11), control: CGPoint(x: 54, y: 9))
        silhouette.addQuadCurve(to: CGPoint(x: 66, y: 6), control: CGPoint(x: 64, y: 11))
        silhouette.addLine(to: CGPoint(x: 64, y: 4))
        silhouette.addQuadCurve(to: CGPoint(x: 69, y: 6), control: CGPoint(x: 68, y: 3))
        silhouette.addLine(to: CGPoint(x: 75, y: 8))
        silhouette.addQuadCurve(to: CGPoint(x: 69, y: 10), control: CGPoint(x: 76, y: 11))
        silhouette.addQuadCurve(to: CGPoint(x: 62, y: 17), control: CGPoint(x: 67, y: 17))
        silhouette.addQuadCurve(to: CGPoint(x: 51, y: 15), control: CGPoint(x: 55, y: 19))
        silhouette.addQuadCurve(to: CGPoint(x: 48, y: 10), control: CGPoint(x: 48, y: 14))
        silhouette.closeSubpath()
        ctx.fill(silhouette, with: .color(coat))
        var antlers = Path()
        antlers.move(to: CGPoint(x: 69, y: 6))
        antlers.addQuadCurve(to: CGPoint(x: 63, y: 1), control: CGPoint(x: 64, y: 5))
        antlers.move(to: CGPoint(x: 66, y: 4))
        antlers.addLine(to: CGPoint(x: 66, y: 0.5))
        antlers.move(to: CGPoint(x: 68, y: 5))
        antlers.addLine(to: CGPoint(x: 70, y: 1.5))
        ctx.stroke(antlers, with: .color(ChristmasPalette.gold), style: StrokeStyle(lineWidth: 1, lineCap: .round))
        ctx.fill(Path(ellipseIn: CGRect(x: 73.3, y: 7.6, width: 2.7, height: 2.7)), with: .color(ChristmasPalette.berry))
    }
}
