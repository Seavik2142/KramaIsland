import SwiftUI

/// Studio-refined continuous cursive "hello" calligraphy path inspired by Apple's iconic
/// iOS / macOS welcome screen. Single flowing monoline stroke with uniform italic slant,
/// balanced baseline rhythm, crisp open counter loops, and Apple's signature upward exit tail.
struct HelloScriptShape: Shape {
    func path(in rect: CGRect) -> Path {
        var raw = Path()
        // Soft entry tail into 'h'
        raw.move(to: CGPoint(x: 18, y: 74))
        // Upstroke into tall graceful 'h' ascender loop
        raw.addCurve(to: CGPoint(x: 60, y: 12),
                     control1: CGPoint(x: 40, y: 58),
                     control2: CGPoint(x: 65, y: 26))
        // Rounded crown of 'h' descending cleanly to baseline
        raw.addCurve(to: CGPoint(x: 34, y: 84),
                     control1: CGPoint(x: 52, y: 5),
                     control2: CGPoint(x: 42, y: 40))
        // Smooth retrace up stem into balanced 'h' arch
        raw.addCurve(to: CGPoint(x: 64, y: 54),
                     control1: CGPoint(x: 39, y: 63),
                     control2: CGPoint(x: 52, y: 47))
        // Downstroke of 'h' arch into soft baseline curve
        raw.addCurve(to: CGPoint(x: 78, y: 83),
                     control1: CGPoint(x: 72, y: 59),
                     control2: CGPoint(x: 66, y: 83))
        // Flowing connector sweeping smoothly up into italic 'e'
        raw.addCurve(to: CGPoint(x: 115, y: 56),
                     control1: CGPoint(x: 94, y: 83),
                     control2: CGPoint(x: 116, y: 68))
        // Slanted crown of 'e' matching the italic angle of 'h' and 'l'
        raw.addCurve(to: CGPoint(x: 103, y: 47),
                     control1: CGPoint(x: 115, y: 48),
                     control2: CGPoint(x: 109, y: 45))
        // Left spine of 'e' curving down to open bowl
        raw.addCurve(to: CGPoint(x: 94, y: 66),
                     control1: CGPoint(x: 96, y: 49),
                     control2: CGPoint(x: 93, y: 57))
        // Lower bowl of 'e' lifting cleanly toward first 'l'
        raw.addCurve(to: CGPoint(x: 128, y: 76),
                     control1: CGPoint(x: 95, y: 84),
                     control2: CGPoint(x: 113, y: 85))
        // Tall first 'l' upstroke
        raw.addCurve(to: CGPoint(x: 156, y: 13),
                     control1: CGPoint(x: 146, y: 63),
                     control2: CGPoint(x: 164, y: 25))
        // First 'l' downstroke to baseline
        raw.addCurve(to: CGPoint(x: 141, y: 83),
                     control1: CGPoint(x: 146, y: 6),
                     control2: CGPoint(x: 133, y: 56))
        // Smooth connector to second 'l'
        raw.addCurve(to: CGPoint(x: 171, y: 75),
                     control1: CGPoint(x: 150, y: 88),
                     control2: CGPoint(x: 161, y: 83))
        // Tall second 'l' upstroke (harmonized height & slant with first 'l')
        raw.addCurve(to: CGPoint(x: 199, y: 14),
                     control1: CGPoint(x: 188, y: 62),
                     control2: CGPoint(x: 207, y: 26))
        // Second 'l' downstroke to baseline
        raw.addCurve(to: CGPoint(x: 184, y: 83),
                     control1: CGPoint(x: 189, y: 7),
                     control2: CGPoint(x: 176, y: 57))
        // Graceful lead-in curve to upper-left shoulder of 'o'
        raw.addCurve(to: CGPoint(x: 223, y: 52),
                     control1: CGPoint(x: 195, y: 88),
                     control2: CGPoint(x: 209, y: 67))
        // Full round counter-clockwise bowl of 'o'
        raw.addCurve(to: CGPoint(x: 235, y: 84),
                     control1: CGPoint(x: 212, y: 63),
                     control2: CGPoint(x: 217, y: 84))
        // Right curve of 'o' rising to top-right crown
        raw.addCurve(to: CGPoint(x: 250, y: 56),
                     control1: CGPoint(x: 251, y: 84),
                     control2: CGPoint(x: 257, y: 68))
        // Upper crown of 'o' tucking lightly into Apple's signature high exit knot
        raw.addCurve(to: CGPoint(x: 233, y: 47),
                     control1: CGPoint(x: 246, y: 48),
                     control2: CGPoint(x: 239, y: 45))
        // High inner loop turning gracefully outward
        raw.addCurve(to: CGPoint(x: 228, y: 55),
                     control1: CGPoint(x: 226, y: 49),
                     control2: CGPoint(x: 224, y: 53))
        // Effortless sweeping finish tail
        raw.addCurve(to: CGPoint(x: 276, y: 51),
                     control1: CGPoint(x: 241, y: 61),
                     control2: CGPoint(x: 262, y: 58))

        let bounds = raw.boundingRect
        guard bounds.width > 0, bounds.height > 0 else { return raw }
        let scale = min(rect.width / bounds.width, rect.height / bounds.height)
        let dx = rect.midX - bounds.midX * scale
        let dy = rect.midY - bounds.midY * scale
        let transform = CGAffineTransform(translationX: dx, y: dy).scaledBy(x: scale, y: scale)
        return raw.applying(transform)
    }
}

/// Pure mathematical frame state for the Apple-style "hello" calligraphy sequence so every
/// display refresh (60–120 Hz ProMotion) renders deterministically inside SwiftUI Canvas.
struct HelloAnimationFrame {
    static let totalDuration: TimeInterval = 4.85

    let trimStart: CGFloat
    let trimEnd: CGFloat
    let inkOpacity: Double
    let scriptScale: CGFloat
    let scriptYOffset: CGFloat
    let nibOpacity: Double
    let trailOpacity: Double
    let sheenCenter: CGFloat   // -0.45 ... 1.45 across the stroke width
    let sheenIntensity: Double
    let captionOpacity: Double
    let captionYOffset: CGFloat
    let captionBlur: CGFloat
    let captionTracking: CGFloat

    static func evaluate(at elapsed: TimeInterval, reduceMotion: Bool) -> HelloAnimationFrame {
        let t = max(0, elapsed)
        if reduceMotion {
            let fadeIn = smoothstep(0.0, 0.35, t)
            let fadeOut = 1.0 - smoothstep(4.25, 4.75, t)
            let alpha = fadeIn * fadeOut
            return HelloAnimationFrame(
                trimStart: 0,
                trimEnd: 1,
                inkOpacity: alpha,
                scriptScale: 1,
                scriptYOffset: 0,
                nibOpacity: 0,
                trailOpacity: 0,
                sheenCenter: 1.5,
                sheenIntensity: 0,
                captionOpacity: alpha * 0.56,
                captionYOffset: 0,
                captionBlur: 0,
                captionTracking: 0.30
            )
        }

        // Phase 1 (0.16 s → 2.26 s): Velvety continuous calligraphic stroke from 'h' through 'o'
        let drawU = clamp((t - 0.16) / 2.10, 0, 1)
        let trimEnd = CGFloat(calligraphyEase(drawU))

        // Phase 5 (4.12 s → 4.72 s): Apple's signature silky un-write from 'h' through 'o'
        let eraseU = clamp((t - 4.12) / 0.60, 0, 1)
        let trimStart = CGFloat(easeInOutCubic(eraseU))

        // Subtle optical depth scale as the word materializes and exits
        let enterScale = 0.94 + 0.06 * CGFloat(easeOutCubic(clamp((t - 0.12) / 1.50, 0, 1)))
        let exitScale = 1.0 - 0.03 * CGFloat(easeInCubic(eraseU))
        let scriptScale = enterScale * exitScale
        let scriptYOffset = CGFloat(-3.0 * easeInCubic(eraseU))

        // Ink opacity: clean fade-in on entry, silky fade-out on final erase
        let entryAlpha = smoothstep(0.14, 0.24, t)
        let exitAlpha = 1.0 - smoothstep(4.42, 4.74, t)
        let inkOpacity = entryAlpha * exitAlpha

        // Luminous pen-nib spark + leading hot-ink trail while actively writing
        let nibIn = smoothstep(0.01, 0.07, drawU)
        let nibOut = 1.0 - smoothstep(0.87, 1.00, drawU)
        let nibOpacity = (drawU > 0.002 && drawU < 0.998) ? (nibIn * nibOut) : 0
        let trailOpacity = nibOpacity

        // Phase 2 (2.05 s → 3.40 s): Diagonal titanium-platinum specular shimmer across the completed script
        let sheenU = clamp((t - 2.05) / 1.35, 0, 1)
        let sheenEased = easeInOutSine(sheenU)
        let sheenCenter = CGFloat(-0.40 + 1.80 * sheenEased)
        let sheenEnv = smoothstep(0.0, 0.15, sheenU) * (1.0 - smoothstep(0.82, 1.0, sheenU))

        // Phase 3 (1.88 s → 2.62 s): Crisp editorial de-blur & rise for greeting + live time
        let capInU = clamp((t - 1.88) / 0.74, 0, 1)
        let capIn = easeOutCubic(capInU)
        let capOut = 1.0 - smoothstep(4.02, 4.46, t)
        let captionOpacity = capIn * capOut * 0.56
        let captionYOffset = CGFloat(6.0 * (1.0 - capIn) - 2.5 * smoothstep(4.02, 4.46, t))
        let captionBlur = CGFloat(2.8 * (1.0 - capIn) + 1.4 * smoothstep(4.08, 4.46, t))
        let captionTracking = CGFloat(1.40 - 1.08 * capIn)

        return HelloAnimationFrame(
            trimStart: trimStart,
            trimEnd: trimEnd,
            inkOpacity: inkOpacity,
            scriptScale: scriptScale,
            scriptYOffset: scriptYOffset,
            nibOpacity: nibOpacity,
            trailOpacity: trailOpacity,
            sheenCenter: sheenCenter,
            sheenIntensity: sheenEnv,
            captionOpacity: captionOpacity,
            captionYOffset: captionYOffset,
            captionBlur: captionBlur,
            captionTracking: captionTracking
        )
    }

    private static func clamp(_ x: Double, _ lo: Double, _ hi: Double) -> Double {
        min(max(x, lo), hi)
    }

    private static func smoothstep(_ edge0: Double, _ edge1: Double, _ x: Double) -> Double {
        guard edge1 > edge0 else { return x >= edge1 ? 1 : 0 }
        let u = clamp((x - edge0) / (edge1 - edge0), 0, 1)
        return u * u * (3 - 2 * u)
    }

    private static func easeInCubic(_ x: Double) -> Double { x * x * x }

    private static func easeOutCubic(_ x: Double) -> Double {
        let inv = 1 - x
        return 1 - inv * inv * inv
    }

    private static func easeInOutCubic(_ x: Double) -> Double {
        x < 0.5 ? 4 * x * x * x : 1 - pow(-2 * x + 2, 3) / 2
    }

    private static func easeInOutSine(_ x: Double) -> Double {
        -(cos(.pi * x) - 1) / 2
    }

    /// Graceful calligraphic velocity curve: unhurried entry into 'h', fluent glide through the
    /// middle loops, and a velvety deceleration onto the upward exit tail of 'o'.
    private static func calligraphyEase(_ x: Double) -> Double {
        let s = easeInOutSine(x)
        let o = easeOutCubic(x)
        return 0.68 * s + 0.32 * o
    }
}

/// Minimal, Apple-authentic iOS / macOS "hello" Dynamic Island greeting shown on MacBook start
/// or restart. Driven by a 120 Hz `TimelineView` + `Canvas` engine for silky calligraphic writing,
/// a luminous traveling pen nib, diagonal platinum shimmer, and a graceful un-draw exit on pure
/// OLED black.
struct HelloGreetingView: View {
    let startedAt: Date
    let nonce: Int

    private static func greetingLine(for date: Date) -> String {
        let hour = Calendar.current.component(.hour, from: date)
        let period: String
        switch hour {
        case 5..<12: period = "Good morning"
        case 12..<17: period = "Good afternoon"
        case 17..<22: period = "Good evening"
        default: period = "Welcome back"
        }
        let time = date.formatted(date: .omitted, time: .shortened)
        return "\(period)  ·  \(time)"
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: nil, paused: false)) { timeline in
            let elapsed = timeline.date.timeIntervalSince(startedAt)
            let frame = HelloAnimationFrame.evaluate(at: elapsed, reduceMotion: Motion.reduce)

            VStack(spacing: 8) {
                Canvas(opaque: false, colorMode: .linear, rendersAsynchronously: false) { context, size in
                    drawCalligraphy(in: &context, size: size, frame: frame)
                }
                .frame(width: 226, height: 64)
                .scaleEffect(frame.scriptScale, anchor: .center)
                .offset(y: frame.scriptYOffset)

                Text(Self.greetingLine(for: startedAt))
                    .font(.system(size: 10.5, weight: .medium, design: .rounded))
                    .monospacedDigit()
                    .tracking(frame.captionTracking)
                    .foregroundStyle(Color.white.opacity(frame.captionOpacity))
                    .blur(radius: frame.captionBlur)
                    .offset(y: frame.captionYOffset)
            }
            .padding(.horizontal, 22)
            .padding(.top, 10)
            .padding(.bottom, 15)
        }
        .id(nonce)
    }

    private func drawCalligraphy(in context: inout GraphicsContext, size: CGSize, frame: HelloAnimationFrame) {
        guard frame.inkOpacity > 0.002, frame.trimEnd > frame.trimStart + 0.001 else { return }

        // Generous inner margin so optical bloom and the moving pen-tip glow never clip.
        let scriptRect = CGRect(x: 11, y: 7, width: size.width - 22, height: size.height - 14)
        let fullPath = HelloScriptShape().path(in: scriptRect)
        let drawnPath = fullPath.trimmedPath(from: frame.trimStart, to: frame.trimEnd)
        let strokeStyle = StrokeStyle(lineWidth: 3.7, lineCap: .round, lineJoin: .round)

        // 1. Subtle pure-white OLED optical halo tracing only the currently visible ink.
        context.drawLayer { halo in
            halo.opacity = frame.inkOpacity
            halo.addFilter(.blur(radius: 3.6))
            halo.stroke(
                drawnPath,
                with: .color(Color.white.opacity(0.24)),
                style: StrokeStyle(lineWidth: 7.0, lineCap: .round, lineJoin: .round)
            )
        }

        // 2. Primary crisp satin-white calligraphic ink stroke.
        let baseGradient = Gradient(colors: [
            Color(red: 0.94, green: 0.96, blue: 1.00).opacity(0.96),
            Color.white,
            Color(red: 0.96, green: 0.97, blue: 1.00).opacity(0.95),
        ])
        context.drawLayer { main in
            main.opacity = frame.inkOpacity
            main.stroke(
                drawnPath,
                with: .linearGradient(
                    baseGradient,
                    startPoint: CGPoint(x: scriptRect.minX, y: scriptRect.minY),
                    endPoint: CGPoint(x: scriptRect.maxX, y: scriptRect.maxY)
                ),
                style: strokeStyle
            )
        }

        // 3. Diagonal titanium-platinum specular light sweep inside the completed stroke.
        if frame.sheenIntensity > 0.005 {
            let bandX = scriptRect.minX + scriptRect.width * frame.sheenCenter
            let halfSpan = scriptRect.width * 0.24
            let sheenStart = CGPoint(x: bandX - halfSpan, y: scriptRect.minY)
            let sheenEnd = CGPoint(x: bandX + halfSpan, y: scriptRect.maxY)
            let sheenGradient = Gradient(stops: [
                .init(color: .clear, location: 0.00),
                .init(color: Color(red: 0.72, green: 0.90, blue: 1.00).opacity(0.55), location: 0.30),
                .init(color: .white.opacity(0.95), location: 0.50),
                .init(color: Color(red: 0.88, green: 0.84, blue: 1.00).opacity(0.45), location: 0.70),
                .init(color: .clear, location: 1.00),
            ])
            context.drawLayer { shimmer in
                shimmer.opacity = frame.inkOpacity * frame.sheenIntensity
                shimmer.blendMode = .plusLighter
                shimmer.addFilter(.blur(radius: 1.6))
                shimmer.stroke(
                    drawnPath,
                    with: .linearGradient(sheenGradient, startPoint: sheenStart, endPoint: sheenEnd),
                    style: StrokeStyle(lineWidth: 4.8, lineCap: .round, lineJoin: .round)
                )
            }
            context.drawLayer { shimmerCore in
                shimmerCore.opacity = frame.inkOpacity * frame.sheenIntensity * 0.85
                shimmerCore.blendMode = .plusLighter
                shimmerCore.stroke(
                    drawnPath,
                    with: .linearGradient(sheenGradient, startPoint: sheenStart, endPoint: sheenEnd),
                    style: StrokeStyle(lineWidth: 3.7, lineCap: .round, lineJoin: .round)
                )
            }
        }

        // 4. Luminous liquid-light leading trail & glowing calligraphic pen nib while writing.
        if frame.trailOpacity > 0.005 {
            let trailFrom = max(frame.trimStart, frame.trimEnd - 0.13)
            if frame.trimEnd > trailFrom + 0.001 {
                let trailPath = fullPath.trimmedPath(from: trailFrom, to: frame.trimEnd)
                context.drawLayer { trail in
                    trail.opacity = frame.inkOpacity * frame.trailOpacity
                    trail.blendMode = .plusLighter
                    trail.addFilter(.blur(radius: 2.6))
                    trail.stroke(
                        trailPath,
                        with: .color(Color(red: 0.82, green: 0.93, blue: 1.00).opacity(0.68)),
                        style: StrokeStyle(lineWidth: 5.4, lineCap: .round, lineJoin: .round)
                    )
                }
            }

            if frame.nibOpacity > 0.005, let tip = drawnPath.currentPoint {
                let outerRadius: CGFloat = 11.5
                let outerRect = CGRect(
                    x: tip.x - outerRadius,
                    y: tip.y - outerRadius,
                    width: outerRadius * 2,
                    height: outerRadius * 2
                )
                let nibGradient = Gradient(stops: [
                    .init(color: Color.white.opacity(0.95), location: 0.00),
                    .init(color: Color(red: 0.78, green: 0.92, blue: 1.00).opacity(0.50), location: 0.28),
                    .init(color: Color(red: 0.75, green: 0.88, blue: 1.00).opacity(0.00), location: 1.00),
                ])
                context.drawLayer { nib in
                    nib.opacity = frame.inkOpacity * frame.nibOpacity
                    nib.blendMode = .plusLighter
                    nib.fill(
                        Path(ellipseIn: outerRect),
                        with: .radialGradient(nibGradient, center: tip, startRadius: 0, endRadius: outerRadius)
                    )
                    let coreRadius: CGFloat = 2.3
                    let coreRect = CGRect(
                        x: tip.x - coreRadius,
                        y: tip.y - coreRadius,
                        width: coreRadius * 2,
                        height: coreRadius * 2
                    )
                    nib.fill(Path(ellipseIn: coreRect), with: .color(.white))
                }
            }
        }
    }
}
