import AppKit
import Combine
import SwiftUI

/// Pro MacBook Biometric Security Dynamic Island HUD rendered at 120 Hz via SwiftUI `Canvas`:
/// 60-tick radial Apple Face ID calibration dial, live face-tracking glyph with landmark lock
/// dots, luminous radar beam, emerald checkmark morph with match %, crimson shake alert,
/// multi-face shoulder-surfer warning, and Touch ID fallback.
struct FaceScanView: View {
    @ObservedObject var engine: FaceScanEngine

    var body: some View {
        TimelineView(.animation(minimumInterval: nil, paused: false)) { timeline in
            let now = timeline.date
            let scanElapsed = max(0, now.timeIntervalSince(engine.scanStartedAt))
            let phaseElapsed = max(0, now.timeIntervalSince(engine.phaseStartedAt))

            VStack(spacing: 8) {
                Canvas(opaque: false, colorMode: .linear, rendersAsynchronously: false) { context, size in
                    drawBiometricScanner(
                        in: &context,
                        size: size,
                        phase: engine.phase,
                        scanElapsed: scanElapsed,
                        phaseElapsed: phaseElapsed,
                        progress: engine.scanProgress,
                        faceOffset: engine.faceOffset,
                        faceDetected: engine.faceDetectedInFrame,
                        livenessPassed: engine.livenessPassed
                    )
                }
                .frame(width: 102, height: 102)

                statusFooter

                if engine.showTouchIDFallback {
                    Button {
                        engine.authenticateWithTouchID()
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "touchid")
                                .font(.system(size: 10, weight: .semibold))
                            Text("Touch ID / Password")
                                .font(.system(size: 10.5, weight: .medium, design: .rounded))
                        }
                        .foregroundStyle(.white.opacity(0.92))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 4.5)
                        .background(Color.white.opacity(0.13), in: Capsule())
                        .overlay(Capsule().strokeBorder(Color.white.opacity(0.16), lineWidth: 0.5))
                    }
                    .buttonStyle(.plain)
                    .transition(.opacity)
                }
            }
            .padding(.horizontal, 22)
            .padding(.top, 12)
            .padding(.bottom, 15)
        }
    }

    @ViewBuilder
    private var statusFooter: some View {
        switch engine.phase {
        case .scanning(let text):
            Text(text)
                .font(.system(size: 11.5, weight: .medium, design: .rounded))
                .foregroundStyle(engine.faceDetectedInFrame ? Color(red: 0.42, green: 0.88, blue: 1.0) : Color.white.opacity(0.72))
                .lineLimit(1)

        case .verified(let detail, let confidence):
            HStack(spacing: 6) {
                Text(detail)
                    .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                    .foregroundStyle(Color(red: 0.22, green: 0.85, blue: 0.42))
                if let pct = confidence {
                    Text("\(pct)%")
                        .font(.system(size: 10, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(Color(red: 0.22, green: 0.85, blue: 0.42).opacity(0.92))
                        .padding(.horizontal, 5.5)
                        .padding(.vertical, 1.5)
                        .background(Color(red: 0.22, green: 0.85, blue: 0.42).opacity(0.14), in: Capsule())
                }
            }

        case .notRecognized(let detail, let lockingMac):
            VStack(spacing: 2) {
                Text(detail)
                    .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                    .foregroundStyle(Color(red: 1.0, green: 0.34, blue: 0.30))
                    .lineLimit(1)
                if lockingMac {
                    Text("Locking MacBook…")
                        .font(.system(size: 9.5, weight: .medium, design: .rounded))
                        .foregroundStyle(Color.white.opacity(0.45))
                } else if engine.scanAttempt < FaceScanEngine.maxScanAttempts {
                    Text("Scanning again…")
                        .font(.system(size: 9.5, weight: .medium, design: .rounded))
                        .foregroundStyle(Color.white.opacity(0.45))
                }
            }

        case .multipleFaces(let count):
            Text("\(count) Faces Detected")
                .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                .foregroundStyle(.orange)

        case .noFace:
            Text(engine.scanAttempt < FaceScanEngine.maxScanAttempts
                 ? "Face Not Found (\(engine.scanAttempt)/\(FaceScanEngine.maxScanAttempts))"
                 : "Face Not Found")
                .font(.system(size: 11, weight: .medium, design: .rounded))
                .foregroundStyle(Color.white.opacity(0.55))

        case .permissionNeeded:
            Button {
                PrivacyPane.open(PrivacyPane.camera)
                engine.cancelScan(immediate: true)
            } label: {
                Text("Allow Camera…")
                    .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                    .foregroundStyle(.black)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 4.5)
                    .background(Color.orange, in: Capsule())
            }
            .buttonStyle(.plain)

        case .idle:
            EmptyView()
        }
    }

    // MARK: - 120 Hz Biometric Dial & Face ID Canvas

    private func drawBiometricScanner(
        in context: inout GraphicsContext,
        size: CGSize,
        phase: FaceScanPhase,
        scanElapsed: TimeInterval,
        phaseElapsed: TimeInterval,
        progress: Double,
        faceOffset: CGSize,
        faceDetected: Bool,
        livenessPassed: Bool
    ) {
        let center = CGPoint(x: size.width / 2, y: size.height / 2)
        let boxSize: CGFloat = 50
        let dialRadius: CGFloat = 44

        switch phase {
        case .scanning, .noFace:
            let alpha = phase == .noFace ? max(0.25, 1.0 - phaseElapsed * 0.9) : min(1.0, scanElapsed / 0.20)
            let accent = faceDetected
                ? (livenessPassed ? Color(red: 0.28, green: 0.90, blue: 0.72) : Color(red: 0.36, green: 0.86, blue: 1.0))
                : Color.white.opacity(0.88)

            // 1. 60-tick precision Apple Face ID calibration dial
            let tickCount = 60
            let sweepIdx = Int((scanElapsed * 44).truncatingRemainder(dividingBy: Double(tickCount)))
            let litTicks = Int(round(min(1.0, max(0.08, progress)) * Double(tickCount)))

            for i in 0..<tickCount {
                let angle = (Double(i) / Double(tickCount)) * 2.0 * .pi - .pi / 2
                let cosA = CGFloat(cos(angle))
                let sinA = CGFloat(sin(angle))
                let isMajor = (i % 5 == 0)
                let distFromSweep = min((i - sweepIdx + tickCount) % tickCount, (sweepIdx - i + tickCount) % tickCount)
                let isLit = i < litTicks
                let innerR: CGFloat = dialRadius - (isMajor ? 6.5 : 4.5)
                let outerR: CGFloat = dialRadius + (distFromSweep <= 2 ? 1.5 : 0)

                var tick = Path()
                tick.move(to: CGPoint(x: center.x + cosA * innerR, y: center.y + sinA * innerR))
                tick.addLine(to: CGPoint(x: center.x + cosA * outerR, y: center.y + sinA * outerR))

                let tickAlpha: Double
                let tickColor: Color
                if distFromSweep <= 3 {
                    tickAlpha = alpha * (0.95 - Double(distFromSweep) * 0.16)
                    tickColor = accent
                } else if isLit {
                    tickAlpha = alpha * 0.62
                    tickColor = accent
                } else {
                    tickAlpha = alpha * (isMajor ? 0.22 : 0.12)
                    tickColor = .white
                }
                context.stroke(tick, with: .color(tickColor.opacity(tickAlpha)),
                               style: StrokeStyle(lineWidth: isMajor ? 1.5 : 1.1, lineCap: .round))
            }

            // 2. Crisp 4-corner optical viewfinder brackets
            let pulse: CGFloat = 1.0 + 0.022 * CGFloat(sin(scanElapsed * 3.8))
            let half = (boxSize * pulse) / 2
            let frameRect = CGRect(x: center.x - half, y: center.y - half, width: half * 2, height: half * 2)
            let brackets = cornerBracketsPath(in: frameRect, arm: 11.5, cornerRadius: 9.5)

            context.drawLayer { halo in
                halo.opacity = alpha * (faceDetected ? 0.34 : 0.15)
                halo.addFilter(.blur(radius: 4))
                halo.stroke(brackets, with: .color(accent),
                            style: StrokeStyle(lineWidth: 4.5, lineCap: .round, lineJoin: .round))
            }
            context.drawLayer { layer in
                layer.opacity = alpha
                layer.stroke(brackets, with: .color(accent),
                             style: StrokeStyle(lineWidth: 2.7, lineCap: .round, lineJoin: .round))
            }

            // 3. Expressive Apple Face ID glyph tracking real head offset + biometric lock dots
            let lookX = faceOffset.width * 3.8
            let lookY = faceOffset.height * 2.8
            let glyphCenter = CGPoint(x: center.x + lookX, y: center.y + lookY)
            let faceGlyph = faceGlyphPath(center: glyphCenter, smiling: true)

            context.drawLayer { faceLayer in
                faceLayer.opacity = alpha * 0.92
                faceLayer.stroke(faceGlyph, with: .color(accent),
                                 style: StrokeStyle(lineWidth: 2.4, lineCap: .round, lineJoin: .round))
            }

            // Subtle landmark alignment lock points when a live face enters frame
            if faceDetected {
                let lockAlpha = alpha * (0.45 + 0.35 * sin(scanElapsed * 7.0))
                let pts: [CGPoint] = [
                    CGPoint(x: glyphCenter.x - 9, y: glyphCenter.y - 5.5),
                    CGPoint(x: glyphCenter.x + 9, y: glyphCenter.y - 5.5),
                    CGPoint(x: glyphCenter.x + 0.6, y: glyphCenter.y + 0.5),
                    CGPoint(x: glyphCenter.x - 7, y: glyphCenter.y + 9),
                    CGPoint(x: glyphCenter.x + 7, y: glyphCenter.y + 9),
                ]
                for pt in pts {
                    let dot = Path(ellipseIn: CGRect(x: pt.x - 1.6, y: pt.y - 1.6, width: 3.2, height: 3.2))
                    context.fill(dot, with: .color(accent.opacity(lockAlpha)))
                }
            }

            // 4. Luminous vertical biometric scan plane
            if case .scanning = phase {
                let sweep = 0.5 - 0.5 * cos(scanElapsed * 3.2)
                let beamY = frameRect.minY + 6 + (frameRect.height - 12) * CGFloat(sweep)
                let beamRect = CGRect(x: frameRect.minX + 4, y: beamY - 1.8, width: frameRect.width - 8, height: 3.6)
                let grad = Gradient(stops: [
                    .init(color: .clear, location: 0.0),
                    .init(color: accent.opacity(0.90), location: 0.5),
                    .init(color: .clear, location: 1.0),
                ])
                context.drawLayer { beam in
                    beam.opacity = alpha * 0.80
                    beam.blendMode = .plusLighter
                    beam.addFilter(.blur(radius: 2.2))
                    beam.fill(Path(roundedRect: beamRect, cornerRadius: 1.8),
                              with: .linearGradient(grad,
                                                    startPoint: CGPoint(x: beamRect.minX, y: beamY),
                                                    endPoint: CGPoint(x: beamRect.maxX, y: beamY)))
                }
            }

        case .verified:
            let emerald = Color(red: 0.22, green: 0.85, blue: 0.42)
            let ringU = min(1.0, phaseElapsed / 0.26)
            let ringEase = 1.0 - pow(1.0 - ringU, 3)
            let checkU = max(0.0, min(1.0, (phaseElapsed - 0.14) / 0.28))
            let checkEase = 1.0 - pow(1.0 - checkU, 3)
            let pop: CGFloat = 0.92 + 0.08 * CGFloat(ringEase) + 0.025 * CGFloat(sin(min(1.0, phaseElapsed / 0.42) * .pi))

            // Completed radiant emerald calibration ticks
            let tickCount = 60
            for i in 0..<tickCount {
                let angle = (Double(i) / Double(tickCount)) * 2.0 * .pi - .pi / 2
                let cosA = CGFloat(cos(angle)), sinA = CGFloat(sin(angle))
                let innerR: CGFloat = (dialRadius - 5.0) * pop
                let outerR: CGFloat = dialRadius * pop
                var tick = Path()
                tick.move(to: CGPoint(x: center.x + cosA * innerR, y: center.y + sinA * innerR))
                tick.addLine(to: CGPoint(x: center.x + cosA * outerR, y: center.y + sinA * outerR))
                context.stroke(tick, with: .color(emerald.opacity(0.45 * ringEase)),
                               style: StrokeStyle(lineWidth: 1.2, lineCap: .round))
            }

            let r: CGFloat = 30 * pop
            let ringRect = CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2)
            let ringPath = Path(ellipseIn: ringRect)

            context.drawLayer { bloom in
                bloom.opacity = 0.36 * ringEase
                bloom.addFilter(.blur(radius: 9))
                bloom.stroke(ringPath, with: .color(emerald), style: StrokeStyle(lineWidth: 6.5))
            }
            context.fill(ringPath, with: .color(emerald.opacity(0.15 * ringEase)))
            context.stroke(ringPath.trimmedPath(from: 0, to: CGFloat(max(0.05, ringEase))),
                           with: .color(emerald), style: StrokeStyle(lineWidth: 3.3, lineCap: .round))

            if checkEase > 0.01 {
                var check = Path()
                check.move(to: CGPoint(x: center.x - 11.5 * pop, y: center.y + 0.8 * pop))
                check.addLine(to: CGPoint(x: center.x - 3.2 * pop, y: center.y + 9.2 * pop))
                check.addLine(to: CGPoint(x: center.x + 12.5 * pop, y: center.y - 8.5 * pop))
                let trimmed = check.trimmedPath(from: 0, to: CGFloat(checkEase))
                context.drawLayer { glow in
                    glow.opacity = 0.45
                    glow.addFilter(.blur(radius: 3))
                    glow.stroke(trimmed, with: .color(emerald),
                                style: StrokeStyle(lineWidth: 5.5, lineCap: .round, lineJoin: .round))
                }
                context.stroke(trimmed, with: .color(.white),
                               style: StrokeStyle(lineWidth: 3.4, lineCap: .round, lineJoin: .round))
            }

        case .notRecognized:
            let coral = Color(red: 1.0, green: 0.30, blue: 0.27)
            let shake = CGFloat(sin(phaseElapsed * 30.0) * exp(-phaseElapsed * 4.0) * 8.5)
            let shifted = CGPoint(x: center.x + shake, y: center.y)

            let ringPath = Path(ellipseIn: CGRect(x: shifted.x - 42, y: shifted.y - 42, width: 84, height: 84))
            context.stroke(ringPath, with: .color(coral.opacity(0.32)), style: StrokeStyle(lineWidth: 1.5, dash: [3, 4]))

            let half = boxSize / 2
            let frameRect = CGRect(x: shifted.x - half, y: shifted.y - half, width: boxSize, height: boxSize)
            let brackets = cornerBracketsPath(in: frameRect, arm: 11.5, cornerRadius: 9.5)
            let faceGlyph = faceGlyphPath(center: shifted, smiling: false)

            context.drawLayer { halo in
                halo.opacity = 0.32
                halo.addFilter(.blur(radius: 5.5))
                halo.stroke(brackets, with: .color(coral), style: StrokeStyle(lineWidth: 5.2, lineCap: .round))
            }
            context.stroke(brackets, with: .color(coral), style: StrokeStyle(lineWidth: 3.0, lineCap: .round))
            context.stroke(faceGlyph, with: .color(coral), style: StrokeStyle(lineWidth: 2.5, lineCap: .round))

        case .multipleFaces, .permissionNeeded:
            let amber = Color.orange
            let ringPath = Path(ellipseIn: CGRect(x: center.x - 42, y: center.y - 42, width: 84, height: 84))
            context.stroke(ringPath, with: .color(amber.opacity(0.35)), style: StrokeStyle(lineWidth: 1.8, dash: [4, 4]))
            let half = boxSize / 2
            let frameRect = CGRect(x: center.x - half, y: center.y - half, width: boxSize, height: boxSize)
            let brackets = cornerBracketsPath(in: frameRect, arm: 11.5, cornerRadius: 9.5)
            context.stroke(brackets, with: .color(amber.opacity(0.9)), style: StrokeStyle(lineWidth: 2.8, lineCap: .round))
            var exclaim = Path()
            exclaim.move(to: CGPoint(x: center.x, y: center.y - 9))
            exclaim.addLine(to: CGPoint(x: center.x, y: center.y + 3))
            context.stroke(exclaim, with: .color(amber), style: StrokeStyle(lineWidth: 3.0, lineCap: .round))
            context.fill(Path(ellipseIn: CGRect(x: center.x - 2, y: center.y + 8.5, width: 4, height: 4)), with: .color(amber))

        case .idle:
            break
        }
    }

    private func cornerBracketsPath(in rect: CGRect, arm: CGFloat, cornerRadius r: CGFloat) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.minY + arm))
        p.addLine(to: CGPoint(x: rect.minX, y: rect.minY + r))
        p.addQuadCurve(to: CGPoint(x: rect.minX + r, y: rect.minY), control: CGPoint(x: rect.minX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.minX + arm, y: rect.minY))
        p.move(to: CGPoint(x: rect.maxX - arm, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX - r, y: rect.minY))
        p.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.minY + r), control: CGPoint(x: rect.maxX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + arm))
        p.move(to: CGPoint(x: rect.maxX, y: rect.maxY - arm))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - r))
        p.addQuadCurve(to: CGPoint(x: rect.maxX - r, y: rect.maxY), control: CGPoint(x: rect.maxX, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.maxX - arm, y: rect.maxY))
        p.move(to: CGPoint(x: rect.minX + arm, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.minX + r, y: rect.maxY))
        p.addQuadCurve(to: CGPoint(x: rect.minX, y: rect.maxY - r), control: CGPoint(x: rect.minX, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.minX, y: rect.maxY - arm))
        return p
    }

    private func faceGlyphPath(center c: CGPoint, smiling: Bool) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: c.x - 9, y: c.y - 8.5))
        p.addLine(to: CGPoint(x: c.x - 9, y: c.y - 3))
        p.move(to: CGPoint(x: c.x + 9, y: c.y - 8.5))
        p.addLine(to: CGPoint(x: c.x + 9, y: c.y - 3))
        p.move(to: CGPoint(x: c.x + 0.6, y: c.y - 7.5))
        p.addLine(to: CGPoint(x: c.x + 0.6, y: c.y + 1.4))
        p.addQuadCurve(to: CGPoint(x: c.x - 2.8, y: c.y + 3.6), control: CGPoint(x: c.x + 0.6, y: c.y + 3.8))
        if smiling {
            p.move(to: CGPoint(x: c.x - 7.6, y: c.y + 9.0))
            p.addQuadCurve(to: CGPoint(x: c.x + 7.6, y: c.y + 9.0), control: CGPoint(x: c.x, y: c.y + 14.2))
        } else {
            p.move(to: CGPoint(x: c.x - 6.8, y: c.y + 10.5))
            p.addLine(to: CGPoint(x: c.x + 6.8, y: c.y + 10.5))
        }
        return p
    }
}

// MARK: - Full-Screen MacBook Privacy Shield (Unlocked via Face Scan or Touch ID)

/// Covers all connected displays with a refined Apple frosted obsidian security shield, sitting
/// cleanly just below KramaIsland's Dynamic Island so the Face Scan animation remains front & center.
final class FacePrivacyShieldController {
    static let shared = FacePrivacyShieldController()
    private var windows: [NSWindow] = []

    func show(engine: FaceScanEngine) {
        let screens = NSScreen.screens
        guard !screens.isEmpty else { return }
        for w in windows {
            w.orderOut(nil)
            w.close()
        }
        windows.removeAll()

        let primaryID = screens.first?.displayID
        for screen in screens {
            let w = NSWindow(
                contentRect: screen.frame,
                styleMask: [.borderless, .fullSizeContentView],
                backing: .buffered,
                defer: false
            )
            // Sit just below NotchPanel (.statusWindow + 1) so the Dynamic Island Face Scan renders above it!
            w.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.statusWindow)))
            w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
            w.isOpaque = false
            w.backgroundColor = .clear
            w.hasShadow = false
            w.appearance = NSAppearance(named: .darkAqua)
            w.isReleasedWhenClosed = false
            w.contentView = NSHostingView(
                rootView: PrivacyShieldOverlayView(engine: engine, showControls: screen.displayID == primaryID)
            )
            w.orderFrontRegardless()
            if screen.displayID == primaryID {
                w.makeKeyAndOrderFront(nil)
                NSApp.activate(ignoringOtherApps: true)
            }
            windows.append(w)
        }
        NotificationCenter.default.post(name: .notchRecoverPanels, object: nil)
    }

    func hide() {
        for w in windows {
            w.orderOut(nil)
            w.close()
        }
        windows.removeAll()
        NotificationCenter.default.post(name: .notchRecoverPanels, object: nil)
    }
}

private struct PrivacyShieldOverlayView: View {
    @ObservedObject var engine: FaceScanEngine
    let showControls: Bool
    @State private var now = Date()
    private let clock = Timer.publish(every: 15, on: .main, in: .common).autoconnect()

    private let emerald = Color(red: 0.20, green: 0.84, blue: 0.40)
    private let sky = Color(red: 0.36, green: 0.86, blue: 1.0)

    var body: some View {
        ZStack {
            ShieldBackdrop()
            RadialGradient(
                colors: [Color.black.opacity(0.44), Color.black.opacity(0.76)],
                center: .center,
                startRadius: 120,
                endRadius: 900
            )

            if showControls {
                VStack(spacing: 0) {
                    // Upper third: authentic macOS Lock Screen clock composition
                    VStack(spacing: 4) {
                        Text(now, format: .dateTime.weekday(.wide).month(.wide).day())
                            .font(.system(size: 18, weight: .medium, design: .rounded))
                            .foregroundStyle(.white.opacity(0.72))
                        Text(now, format: .dateTime.hour().minute())
                            .font(.system(size: 86, weight: .semibold, design: .rounded))
                            .tracking(-1.8)
                            .monospacedDigit()
                            .foregroundStyle(.white.opacity(0.95))
                            .shadow(color: .black.opacity(0.28), radius: 18, y: 6)
                    }
                    .padding(.top, 96)

                    Spacer()

                    // Lower third: calm owner emblem, live status, and unified translucent control bar
                    VStack(spacing: 14) {
                        let (iconSymbol, iconTint, statusLabel): (String, Color, String) = {
                            switch engine.phase {
                            case .scanning(let t):
                                return ("faceid", sky, t)
                            case .verified(let detail, _):
                                return ("checkmark", emerald, "\(detail) · Unlocking")
                            case .notRecognized(let detail, _):
                                return ("xmark", Color(red: 1.0, green: 0.34, blue: 0.30), detail)
                            case .noFace:
                                let label = engine.scanAttempt < FaceScanEngine.maxScanAttempts
                                    ? "Face Not Found (\(engine.scanAttempt)/\(FaceScanEngine.maxScanAttempts)) · Retrying…"
                                    : "Face Not Found · Use Touch ID or Password"
                                return ("faceid", .orange, label)
                            case .multipleFaces(let count):
                                return ("person.2.fill", .orange, "\(count) Faces Detected")
                            default:
                                return ("faceid", .white.opacity(0.86), "Look at camera or press any key to unlock")
                            }
                        }()

                        ZStack {
                            Circle()
                                .fill(Color.white.opacity(0.10))
                                .frame(width: 48, height: 48)
                                .overlay(
                                    Circle()
                                        .strokeBorder(iconTint.opacity(0.35), lineWidth: 1)
                                )
                            Image(systemName: iconSymbol)
                                .font(.system(size: 20, weight: .light))
                                .foregroundStyle(iconTint)
                        }

                        VStack(spacing: 3) {
                            Text(engine.ownerDisplayName)
                                .font(.system(size: 14.5, weight: .semibold))
                                .foregroundStyle(.white.opacity(0.94))
                            Text(statusLabel)
                                .font(.system(size: 12, weight: .regular))
                                .foregroundStyle(.white.opacity(0.56))
                        }

                        HStack(spacing: 2) {
                            shieldBarButton(title: "Scan Face", symbol: "faceid", emphasized: true) {
                                engine.startScan(reason: .unlockShield)
                            }
                            shieldBarDivider
                            shieldBarButton(title: "Touch ID / Password", symbol: "touchid", emphasized: false) {
                                engine.authenticateWithTouchID(reason: "Unlock MacBook Privacy Shield")
                            }
                            shieldBarDivider
                            shieldBarButton(title: "Lock Mac", symbol: "lock.fill", emphasized: false) {
                                engine.dismissPrivacyShield()
                                QuickSystem.lockScreen()
                            }
                        }
                        .padding(4)
                        .background(Color.white.opacity(0.10), in: Capsule())
                        .overlay(Capsule().strokeBorder(Color.white.opacity(0.16), lineWidth: 0.75))
                        .padding(.top, 4)
                    }
                    .padding(.bottom, 64)
                }
            }
        }
        .ignoresSafeArea()
        .onReceive(clock) { now = $0 }
    }

    private var shieldBarDivider: some View {
        Rectangle()
            .fill(Color.white.opacity(0.14))
            .frame(width: 0.75, height: 16)
            .padding(.horizontal, 2)
    }

    private func shieldBarButton(title: String, symbol: String, emphasized: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: symbol)
                    .font(.system(size: 11.5, weight: .medium))
                Text(title)
                    .font(.system(size: 12, weight: .medium))
            }
            .foregroundStyle(emphasized ? Color.black : Color.white.opacity(0.88))
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .background(emphasized ? Color.white.opacity(0.94) : Color.clear, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

private struct ShieldBackdrop: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = .hudWindow
        v.blendingMode = .behindWindow
        v.state = .active
        return v
    }
    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}
