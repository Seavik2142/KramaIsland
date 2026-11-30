import AppKit
import AVFoundation
import Foundation

// MARK: - Studio Sound Catalog

/// 16 distinct studio-synthesized click tones (8 curated pairs) engineered for smooth,
/// clean, zero-fatigue everyday listening — pairable via presets or mixed independently
/// between Left Click and Right Click.
enum MouseClickTone: String, CaseIterable, Identifiable {
    // Ultra-smooth zero-fatigue studio series
    case pebbleLeft
    case pebbleRight
    case creamyLeft
    case creamyRight
    case raindropLeft
    case raindropRight
    case velvetLeft
    case velvetRight
    // Signature tactile & acoustic series
    case tactileLeft
    case tactileRight
    case mechLeft
    case mechRight
    case glassLeft
    case glassRight
    case woodLeft
    case woodRight

    var id: String { rawValue }

    var title: String {
        switch self {
        case .pebbleLeft:    return "Pebble Soft"
        case .pebbleRight:   return "Pebble Warm"
        case .creamyLeft:    return "Cream Tap"
        case .creamyRight:   return "Cream Thock"
        case .raindropLeft:  return "Dew Drop"
        case .raindropRight: return "Deep Drop"
        case .velvetLeft:    return "Velvet Touch"
        case .velvetRight:   return "Velvet Cushion"
        case .tactileLeft:   return "Taptic Crisp"
        case .tactileRight:  return "Taptic Deep"
        case .mechLeft:      return "Switch Snap"
        case .mechRight:     return "Switch Thock"
        case .glassLeft:     return "Glass Drop"
        case .glassRight:    return "Glass Chime"
        case .woodLeft:      return "Wood Tick"
        case .woodRight:     return "Wood Tock"
        }
    }

    var shortDetail: String {
        switch self {
        case .pebbleLeft:    return "Ultra-smooth matte river stone touch"
        case .pebbleRight:   return "Warm grounded lower stone resonance"
        case .creamyLeft:    return "Silky lubed creamy marbly switch tap"
        case .creamyRight:   return "Plush cushioned lower spacebar thock"
        case .raindropLeft:  return "Pure clean rising liquid dew droplet"
        case .raindropRight: return "Soft deeper meditative water drop"
        case .velvetLeft:    return "Whisper-quiet matte haptic touch"
        case .velvetRight:   return "Soft deeper pillow-warm low pulse"
        case .tactileLeft:   return "Dry Apple Taptic micro-impulse"
        case .tactileRight:  return "Warm dual-mode secondary tap"
        case .mechLeft:      return "Smooth lubricated tactile snap"
        case .mechRight:     return "Deep muted stabilizer thock"
        case .glassLeft:     return "Delicate crystalline UI droplet"
        case .glassRight:    return "Warm lower harmonic fifth chime"
        case .woodLeft:      return "Clean dry rosewood studio tick"
        case .woodRight:     return "Warm hollow marimba-like tock"
        }
    }

    static func resolve(_ raw: String, fallback: MouseClickTone) -> MouseClickTone {
        MouseClickTone(rawValue: raw) ?? fallback
    }
}

/// 8 curated matched Left + Right acoustic packs.
enum MouseSoundPreset: String, CaseIterable, Identifiable {
    case pebble
    case creamy
    case raindrop
    case velvet
    case tactile
    case mechanical
    case glass
    case wood

    var id: String { rawValue }

    var title: String {
        switch self {
        case .pebble:     return "Silk Pebble"
        case .creamy:     return "Creamy Thock"
        case .raindrop:   return "Raindrop"
        case .velvet:     return "Velvet Pulse"
        case .tactile:    return "Apple Tactile"
        case .mechanical: return "Studio Mechanical"
        case .glass:      return "Vision Glass"
        case .wood:       return "Opal Wood"
        }
    }

    var subtitle: String {
        switch self {
        case .pebble:     return "Smooth matte stone — ultra-clean all day"
        case .creamy:     return "Lubed creamy ASMR tap & plush thock"
        case .raindrop:   return "Pure liquid dew & warm deep droplet"
        case .velvet:     return "Whisper-soft matte haptic focus clicks"
        case .tactile:    return "Crisp Taptic snap & deep low resonance"
        case .mechanical: return "Lubricated tactile snap & warm thock"
        case .glass:      return "Delicate droplet & soft fifth chime"
        case .wood:       return "Dry rosewood tick & hollow low tock"
        }
    }

    var badge: String? {
        switch self {
        case .pebble:   return "Smooth"
        case .creamy:   return "ASMR"
        case .raindrop: return "Clean"
        case .velvet:   return "Focus"
        default:        return nil
        }
    }

    var symbol: String {
        switch self {
        case .pebble:     return "circle.hexagongrid.fill"
        case .creamy:     return "cloud.fill"
        case .raindrop:   return "drop.circle.fill"
        case .velvet:     return "moon.stars.fill"
        case .tactile:    return "hand.tap.fill"
        case .mechanical: return "keyboard.fill"
        case .glass:      return "sparkles"
        case .wood:       return "waveform"
        }
    }

    var leftTone: MouseClickTone {
        switch self {
        case .pebble:     return .pebbleLeft
        case .creamy:     return .creamyLeft
        case .raindrop:   return .raindropLeft
        case .velvet:     return .velvetLeft
        case .tactile:    return .tactileLeft
        case .mechanical: return .mechLeft
        case .glass:      return .glassLeft
        case .wood:       return .woodLeft
        }
    }

    var rightTone: MouseClickTone {
        switch self {
        case .pebble:     return .pebbleRight
        case .creamy:     return .creamyRight
        case .raindrop:   return .raindropRight
        case .velvet:     return .velvetRight
        case .tactile:    return .tactileRight
        case .mechanical: return .mechRight
        case .glass:      return .glassRight
        case .wood:       return .woodRight
        }
    }

    static func matching(left: MouseClickTone, right: MouseClickTone) -> MouseSoundPreset? {
        allCases.first { $0.leftTone == left && $0.rightTone == right }
    }
}

enum MouseClickSide: Equatable {
    case left
    case right
}

// MARK: - Studio Acoustic DSP Synthesizer (48 kHz Float32 PCM)

/// Synthesizes silky, zero-artifact, physically modeled acoustic click buffers in memory at 48 kHz.
/// Every tone uses velvety raised-cosine attacks, damped resonant body modes, a 2-pole Butterworth
/// analog warmth low-pass filter (removing harsh ear-fatiguing upper frequencies), DC removal, and
/// exact-zero boundary fades so rapid polyphonic clicks stay clean and soothing for hours.
enum MouseSoundSynthesizer {
    static let sampleRate: Double = 48_000

    static func makeBuffer(for tone: MouseClickTone, format: AVAudioFormat) -> AVAudioPCMBuffer? {
        let samples = renderSamples(for: tone)
        return packMonoToBuffer(samples, format: format)
    }

    static func makeReleaseBuffer(format: AVAudioFormat) -> AVAudioPCMBuffer? {
        let count = Int(sampleRate * 0.016)
        var out = [Float](repeating: 0, count: count)
        var lp: Double = 0
        var hpPrevX: Double = 0
        var hpPrevY: Double = 0
        var rng: UInt64 = 0x5EED_CAFE_1234_9901

        for i in 0..<count {
            let t = Double(i) / sampleRate
            let attack = smoothAttack(t, rise: 0.00055)
            // Whisper-soft warm spring release lift
            let body = sin(2.0 * .pi * 1180.0 * t) * exp(-t / 0.0024) * 0.45
            let overtone = sin(2.0 * .pi * 2150.0 * t) * exp(-t / 0.0012) * 0.22
            let noise = nextWhite(&rng)
            lp += 0.24 * (noise - lp)
            let hp = 0.68 * (hpPrevY + lp - hpPrevX)
            hpPrevX = lp
            hpPrevY = hp
            let burst = hp * exp(-t / 0.00085) * 0.24
            out[i] = Float((body + overtone + burst) * attack)
        }
        applyButterworthLowPass(&out, cutoffHz: 2200)
        finalize(&out, targetPeak: 0.28, fadeOutMs: 3.2)
        return packMonoToBuffer(out, format: format)
    }

    static func renderSamples(for tone: MouseClickTone) -> [Float] {
        switch tone {
        // MARK: Smooth Zero-Fatigue Series

        case .pebbleLeft:
            // Ultra-smooth matte river stone touch (~28 ms): velvety attack, warm body, zero hiss
            return renderAcoustic(
                duration: 0.028,
                attackMs: 0.90,
                modes: [
                    (freq: 295, pitchSweep: 0.16, pitchTau: 0.0024, decay: 0.0056, amp: 0.92),
                    (freq: 615, pitchSweep: 0.08, pitchTau: 0.0016, decay: 0.0030, amp: 0.34),
                    (freq: 1180, pitchSweep: 0.04, pitchTau: 0.0011, decay: 0.0014, amp: 0.12),
                ],
                transientGain: 0.09,
                transientDecay: 0.0009,
                transientCutoff: 0.22,
                transientHP: 0.60,
                warmthCutoffHz: 1850,
                seed: 0xE110_0001,
                targetPeak: 0.68
            )

        case .pebbleRight:
            // Grounded deeper matte pebble (~38 ms): warm fourth below left, soothing & rich
            return renderAcoustic(
                duration: 0.038,
                attackMs: 1.15,
                modes: [
                    (freq: 215, pitchSweep: 0.14, pitchTau: 0.0032, decay: 0.0082, amp: 0.96),
                    (freq: 435, pitchSweep: 0.06, pitchTau: 0.0020, decay: 0.0046, amp: 0.38),
                    (freq: 860, pitchSweep: 0.03, pitchTau: 0.0014, decay: 0.0020, amp: 0.12),
                ],
                transientGain: 0.07,
                transientDecay: 0.0010,
                transientCutoff: 0.18,
                transientHP: 0.56,
                warmthCutoffHz: 1450,
                seed: 0xE110_0002,
                targetPeak: 0.70
            )

        case .creamyLeft:
            // Silky lubed POM/PBT "creamy marbly" ASMR switch tap (~28 ms)
            return renderAcoustic(
                duration: 0.028,
                attackMs: 0.72,
                modes: [
                    (freq: 355, pitchSweep: 0.24, pitchTau: 0.0020, decay: 0.0052, amp: 0.88),
                    (freq: 785, pitchSweep: 0.12, pitchTau: 0.0014, decay: 0.0028, amp: 0.44),
                    (freq: 162, pitchSweep: 0.30, pitchTau: 0.0026, decay: 0.0044, amp: 0.38),
                ],
                transientGain: 0.16,
                transientDecay: 0.00085,
                transientCutoff: 0.28,
                transientHP: 0.64,
                warmthCutoffHz: 2150,
                seed: 0xE220_0001,
                targetPeak: 0.70
            )

        case .creamyRight:
            // Plush cushioned deep spacebar-style creamy thock (~36 ms)
            return renderAcoustic(
                duration: 0.036,
                attackMs: 0.95,
                modes: [
                    (freq: 192, pitchSweep: 0.26, pitchTau: 0.0030, decay: 0.0076, amp: 0.96),
                    (freq: 475, pitchSweep: 0.12, pitchTau: 0.0020, decay: 0.0044, amp: 0.46),
                    (freq: 940, pitchSweep: 0.06, pitchTau: 0.0013, decay: 0.0020, amp: 0.16),
                ],
                transientGain: 0.12,
                transientDecay: 0.0010,
                transientCutoff: 0.22,
                transientHP: 0.58,
                warmthCutoffHz: 1680,
                seed: 0xE220_0002,
                targetPeak: 0.72
            )

        case .raindropLeft:
            // Authentic Minnaert liquid dew droplet (~36 ms): clean upward bubble pitch glide, zero noise
            return renderAcoustic(
                duration: 0.036,
                attackMs: 1.15,
                modes: [
                    (freq: 920, pitchSweep: -0.34, pitchTau: 0.0058, decay: 0.0070, amp: 0.94),
                    (freq: 1840, pitchSweep: -0.34, pitchTau: 0.0042, decay: 0.0026, amp: 0.18),
                    (freq: 460, pitchSweep: -0.18, pitchTau: 0.0048, decay: 0.0040, amp: 0.14),
                ],
                transientGain: 0.0,
                transientDecay: 0.0008,
                transientCutoff: 0.20,
                transientHP: 0.60,
                warmthCutoffHz: 2400,
                seed: 0xE330_0001,
                targetPeak: 0.62
            )

        case .raindropRight:
            // Warmer deeper meditative raindrop (~44 ms): silky lower bubble glide, zero harshness
            return renderAcoustic(
                duration: 0.044,
                attackMs: 1.35,
                modes: [
                    (freq: 645, pitchSweep: -0.32, pitchTau: 0.0072, decay: 0.0094, amp: 0.96),
                    (freq: 1290, pitchSweep: -0.32, pitchTau: 0.0052, decay: 0.0036, amp: 0.18),
                    (freq: 325, pitchSweep: -0.14, pitchTau: 0.0055, decay: 0.0054, amp: 0.16),
                ],
                transientGain: 0.0,
                transientDecay: 0.0008,
                transientCutoff: 0.18,
                transientHP: 0.58,
                warmthCutoffHz: 1850,
                seed: 0xE330_0002,
                targetPeak: 0.64
            )

        case .velvetLeft:
            // Whisper-quiet matte haptic touch (~26 ms): effortless 8-hour focus smoothness
            return renderAcoustic(
                duration: 0.026,
                attackMs: 1.30,
                modes: [
                    (freq: 168, pitchSweep: 0.18, pitchTau: 0.0028, decay: 0.0058, amp: 0.94),
                    (freq: 342, pitchSweep: 0.10, pitchTau: 0.0018, decay: 0.0032, amp: 0.30),
                ],
                transientGain: 0.04,
                transientDecay: 0.0008,
                transientCutoff: 0.16,
                transientHP: 0.50,
                warmthCutoffHz: 1180,
                seed: 0xE440_0001,
                targetPeak: 0.66
            )

        case .velvetRight:
            // Soft pillow-warm deeper pulse (~34 ms): calm low-end contrast
            return renderAcoustic(
                duration: 0.034,
                attackMs: 1.55,
                modes: [
                    (freq: 122, pitchSweep: 0.16, pitchTau: 0.0036, decay: 0.0080, amp: 0.98),
                    (freq: 248, pitchSweep: 0.08, pitchTau: 0.0024, decay: 0.0048, amp: 0.34),
                ],
                transientGain: 0.03,
                transientDecay: 0.0009,
                transientCutoff: 0.14,
                transientHP: 0.48,
                warmthCutoffHz: 960,
                seed: 0xE440_0002,
                targetPeak: 0.68
            )

        // MARK: Signature Tactile & Acoustic Series (Analog-Smoothed)

        case .tactileLeft:
            // Refined Apple Taptic Engine impulse (~24 ms) with smooth warmth roll-off
            return renderAcoustic(
                duration: 0.024,
                attackMs: 0.42,
                modes: [
                    (freq: 192, pitchSweep: 0.36, pitchTau: 0.0022, decay: 0.0046, amp: 0.92),
                    (freq: 590, pitchSweep: 0.18, pitchTau: 0.0014, decay: 0.0024, amp: 0.32),
                    (freq: 2200, pitchSweep: 0.06, pitchTau: 0.0008, decay: 0.0010, amp: 0.16),
                ],
                transientGain: 0.22,
                transientDecay: 0.0008,
                transientCutoff: 0.34,
                transientHP: 0.70,
                warmthCutoffHz: 2600,
                seed: 0xA110_0001,
                targetPeak: 0.70
            )

        case .tactileRight:
            // Richer secondary resonant tap (~36 ms)
            return renderAcoustic(
                duration: 0.036,
                attackMs: 0.56,
                modes: [
                    (freq: 134, pitchSweep: 0.32, pitchTau: 0.0030, decay: 0.0072, amp: 0.96),
                    (freq: 392, pitchSweep: 0.14, pitchTau: 0.0020, decay: 0.0050, amp: 0.42),
                    (freq: 1580, pitchSweep: 0.05, pitchTau: 0.0010, decay: 0.0014, amp: 0.14),
                ],
                transientGain: 0.17,
                transientDecay: 0.0010,
                transientCutoff: 0.28,
                transientHP: 0.64,
                warmthCutoffHz: 2100,
                seed: 0xA110_0002,
                targetPeak: 0.72
            )

        case .mechLeft:
            // Smooth lubricated tactile switch snap (~24 ms) — crisp without harshness
            return renderAcoustic(
                duration: 0.024,
                attackMs: 0.32,
                modes: [
                    (freq: 255, pitchSweep: 0.40, pitchTau: 0.0018, decay: 0.0042, amp: 0.80),
                    (freq: 920, pitchSweep: 0.16, pitchTau: 0.0012, decay: 0.0022, amp: 0.42),
                    (freq: 2650, pitchSweep: 0.08, pitchTau: 0.0007, decay: 0.0011, amp: 0.28),
                ],
                transientGain: 0.38,
                transientDecay: 0.00075,
                transientCutoff: 0.42,
                transientHP: 0.74,
                warmthCutoffHz: 3100,
                seed: 0xB220_0001,
                targetPeak: 0.70
            )

        case .mechRight:
            // Deep muted stabilizer thock (~34 ms)
            return renderAcoustic(
                duration: 0.034,
                attackMs: 0.45,
                modes: [
                    (freq: 160, pitchSweep: 0.36, pitchTau: 0.0028, decay: 0.0068, amp: 0.96),
                    (freq: 500, pitchSweep: 0.14, pitchTau: 0.0018, decay: 0.0042, amp: 0.46),
                    (freq: 1550, pitchSweep: 0.06, pitchTau: 0.0010, decay: 0.0014, amp: 0.18),
                ],
                transientGain: 0.26,
                transientDecay: 0.0010,
                transientCutoff: 0.32,
                transientHP: 0.66,
                warmthCutoffHz: 2300,
                seed: 0xB220_0002,
                targetPeak: 0.72
            )

        case .glassLeft:
            // visionOS-inspired silky crystalline droplet (~40 ms)
            return renderAcoustic(
                duration: 0.040,
                attackMs: 0.65,
                modes: [
                    (freq: 1180, pitchSweep: 0.03, pitchTau: 0.0025, decay: 0.0076, amp: 0.88),
                    (freq: 2360, pitchSweep: 0.02, pitchTau: 0.0015, decay: 0.0034, amp: 0.28),
                ],
                transientGain: 0.06,
                transientDecay: 0.0007,
                transientCutoff: 0.34,
                transientHP: 0.74,
                warmthCutoffHz: 2900,
                seed: 0xC330_0001,
                targetPeak: 0.62
            )

        case .glassRight:
            // Warm lower perfect-fifth crystal chime (~52 ms)
            return renderAcoustic(
                duration: 0.052,
                attackMs: 0.85,
                modes: [
                    (freq: 820, pitchSweep: 0.02, pitchTau: 0.0030, decay: 0.0110, amp: 0.88),
                    (freq: 1230, pitchSweep: 0.02, pitchTau: 0.0024, decay: 0.0074, amp: 0.42),
                ],
                transientGain: 0.04,
                transientDecay: 0.0008,
                transientCutoff: 0.28,
                transientHP: 0.70,
                warmthCutoffHz: 2400,
                seed: 0xC330_0002,
                targetPeak: 0.64
            )

        case .woodLeft:
            // Minimalist dry rosewood studio tick (~30 ms)
            return renderAcoustic(
                duration: 0.030,
                attackMs: 0.52,
                modes: [
                    (freq: 710, pitchSweep: 0.10, pitchTau: 0.0018, decay: 0.0056, amp: 0.92),
                    (freq: 1480, pitchSweep: 0.06, pitchTau: 0.0012, decay: 0.0028, amp: 0.32),
                    (freq: 305, pitchSweep: 0.14, pitchTau: 0.0022, decay: 0.0040, amp: 0.24),
                ],
                transientGain: 0.18,
                transientDecay: 0.00085,
                transientCutoff: 0.30,
                transientHP: 0.66,
                warmthCutoffHz: 2400,
                seed: 0xD440_0001,
                targetPeak: 0.68
            )

        case .woodRight:
            // Warm hollow lower woodblock / marimba tock (~40 ms)
            return renderAcoustic(
                duration: 0.040,
                attackMs: 0.68,
                modes: [
                    (freq: 455, pitchSweep: 0.09, pitchTau: 0.0024, decay: 0.0082, amp: 0.94),
                    (freq: 920, pitchSweep: 0.04, pitchTau: 0.0016, decay: 0.0044, amp: 0.34),
                    (freq: 228, pitchSweep: 0.12, pitchTau: 0.0028, decay: 0.0056, amp: 0.26),
                ],
                transientGain: 0.13,
                transientDecay: 0.0010,
                transientCutoff: 0.24,
                transientHP: 0.60,
                warmthCutoffHz: 1850,
                seed: 0xD440_0002,
                targetPeak: 0.70
            )
        }
    }

    private typealias ModeSpec = (freq: Double, pitchSweep: Double, pitchTau: Double, decay: Double, amp: Double)

    private static func renderAcoustic(
        duration: Double,
        attackMs: Double,
        modes: [ModeSpec],
        transientGain: Double,
        transientDecay: Double,
        transientCutoff: Double,
        transientHP: Double,
        warmthCutoffHz: Double,
        seed: UInt64,
        targetPeak: Float
    ) -> [Float] {
        let count = Int(sampleRate * duration)
        var out = [Float](repeating: 0, count: count)
        var phases = [Double](repeating: 0, count: modes.count)
        let rise = attackMs / 1000.0
        var lp: Double = 0
        var hpPrevX: Double = 0
        var hpPrevY: Double = 0
        var rng = seed

        for i in 0..<count {
            let t = Double(i) / sampleRate
            let attack = smoothAttack(t, rise: rise)

            var sum: Double = 0
            for m in 0..<modes.count {
                let spec = modes[m]
                let instFreq = max(40.0, spec.freq * (1.0 + spec.pitchSweep * exp(-t / spec.pitchTau)))
                phases[m] += 2.0 * .pi * instFreq / sampleRate
                sum += sin(phases[m]) * exp(-t / spec.decay) * spec.amp
            }

            // Optional softly filtered tactile strike transient
            var transient: Double = 0
            if transientGain > 0.0001 {
                let white = nextWhite(&rng)
                lp += transientCutoff * (white - lp)
                let hp = transientHP * (hpPrevY + lp - hpPrevX)
                hpPrevX = lp
                hpPrevY = hp
                transient = hp * exp(-t / transientDecay) * transientGain
            }

            out[i] = Float((sum + transient) * attack)
        }

        // Smooth 2-pole Butterworth analog low-pass removes harsh high-frequency digital edge
        applyButterworthLowPass(&out, cutoffHz: warmthCutoffHz)
        finalize(&out, targetPeak: targetPeak, fadeOutMs: 3.8)
        return out
    }

    /// Maximally flat 2nd-order Butterworth low-pass (Q = 0.7071): silky -12 dB/oct roll-off
    /// with zero resonant ringing.
    private static func applyButterworthLowPass(_ samples: inout [Float], cutoffHz: Double) {
        guard samples.count > 4 else { return }
        let fc = min(max(cutoffHz, 200.0), sampleRate * 0.42)
        let omega = 2.0 * .pi * fc / sampleRate
        let sinW = sin(omega)
        let cosW = cos(omega)
        let alpha = sinW / (2.0 * 0.7071067811865476)

        let a0 = 1.0 + alpha
        let b0 = ((1.0 - cosW) * 0.5) / a0
        let b1 = (1.0 - cosW) / a0
        let b2 = b0
        let a1 = (-2.0 * cosW) / a0
        let a2 = (1.0 - alpha) / a0

        var x1: Double = 0
        var x2: Double = 0
        var y1: Double = 0
        var y2: Double = 0

        for i in samples.indices {
            let x0 = Double(samples[i])
            let y0 = b0 * x0 + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2
            x2 = x1; x1 = x0
            y2 = y1; y1 = y0
            samples[i] = Float(y0)
        }
    }

    private static func smoothAttack(_ t: Double, rise: Double) -> Double {
        guard rise > 0, t < rise else { return 1.0 }
        let u = t / rise
        // Squared raised-cosine for an extra-silky zero-edge onset
        let c = 0.5 - 0.5 * cos(.pi * u)
        return c * c
    }

    private static func nextWhite(_ state: inout UInt64) -> Double {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        let bits = Double((state >> 33) & 0x7FFFFFFF) / Double(0x7FFFFFFF)
        return bits * 2.0 - 1.0
    }

    private static func finalize(_ samples: inout [Float], targetPeak: Float, fadeOutMs: Double) {
        guard !samples.isEmpty else { return }
        // Remove any residual DC offset
        let mean = samples.reduce(0, +) / Float(samples.count)
        var peak: Float = 0
        for i in samples.indices {
            samples[i] -= mean
            peak = max(peak, abs(samples[i]))
        }
        // Soft-limit & peak-normalize cleanly
        if peak > 0.0001 {
            let gain = targetPeak / peak
            for i in samples.indices {
                let x = samples[i] * gain
                samples[i] = Float(tanh(Double(x) * 1.08)) / Float(tanh(1.08)) * targetPeak
            }
        }
        // Smooth raised-cosine micro fade-in so buffer starts at exact zero (zero start-click)
        let fadeInCount = min(samples.count / 4, max(12, Int(sampleRate * 0.00040)))
        if fadeInCount > 1 {
            for j in 0..<fadeInCount {
                let u = Double(j) / Double(fadeInCount - 1)
                let w = Float(0.5 * (1.0 - cos(.pi * u)))
                samples[j] *= w
            }
            samples[0] = 0
        }
        // Smooth raised-cosine fade-out so buffer ends cleanly at exact zero
        let fadeCount = min(samples.count, Int(sampleRate * (fadeOutMs / 1000.0)))
        if fadeCount > 1 {
            let start = samples.count - fadeCount
            for j in 0..<fadeCount {
                let u = Double(j) / Double(fadeCount - 1)
                let w = Float(0.5 * (1.0 + cos(.pi * u)))
                samples[start + j] *= w
            }
            samples[samples.count - 1] = 0
        }
    }

    private static func packMonoToBuffer(_ samples: [Float], format: AVAudioFormat) -> AVAudioPCMBuffer? {
        let count = AVAudioFrameCount(samples.count)
        guard let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: count) else { return nil }
        buf.frameLength = count
        guard let channels = buf.floatChannelData else { return nil }
        let chCount = Int(format.channelCount)
        for ch in 0..<chCount {
            samples.withUnsafeBufferPointer { src in
                guard let base = src.baseAddress else { return }
                channels[ch].update(from: base, count: samples.count)
            }
        }
        return buf
    }
}

// MARK: - Zero-Latency Polyphonic Mouse Click Audio Controller

/// Observes left and right mouse clicks across macOS passively (never blocking or altering clicks)
/// and plays distinct studio-crafted acoustic click sounds via a 4-voice polyphonic AVAudioEngine.
/// Automatically pauses the audio engine after 10 seconds of idle so background CPU stays at 0.0%.
final class MouseSoundController: ObservableObject {
    static let shared = MouseSoundController()

    @Published private(set) var isListening = false
    @Published private(set) var lastClickSide: MouseClickSide?
    @Published private(set) var lastClickNonce = 0

    /// Reference-counted hover flag for preview buttons & mouse studio pads in Settings
    /// so passive click monitoring yields cleanly to explicit previews with zero double clicks.
    private var previewHoverDepth = 0
    var isHoveringPreviewControl: Bool { previewHoverDepth > 0 }

    func setPreviewHover(_ hovering: Bool) {
        previewHoverDepth = max(0, previewHoverDepth + (hovering ? 1 : -1))
    }

    func clearPreviewHover() {
        previewHoverDepth = 0
    }

    /// Set true while the Mouse Sound Settings pane is visible so the interactive diagram reflects
    /// live system-wide left/right clicks without causing SwiftUI invalidations during normal use.
    var isStudioVisible = false

    private let audioQueue = DispatchQueue(label: "com.kramaisland.mousesound", qos: .userInteractive)
    private var engine = AVAudioEngine()
    private var voices: [(player: AVAudioPlayerNode, varispeed: AVAudioUnitVarispeed)] = []
    private var voiceIndex = 0
    private var engineReady = false
    private var buffers: [MouseClickTone: AVAudioPCMBuffer] = [:]
    private var releaseBuffer: AVAudioPCMBuffer?
    private var idlePauseWork: DispatchWorkItem?
    private var configObserver: NSObjectProtocol?

    private var globalMonitor: Any?
    private var localMonitor: Any?
    private var activeMask: NSEvent.EventTypeMask = []
    private var lastTriggerTime: CFTimeInterval = 0
    private var lastTriggerSide: MouseClickSide?

    private let voiceCount = 4
    private let pcmFormat = AVAudioFormat(standardFormatWithSampleRate: MouseSoundSynthesizer.sampleRate, channels: 2)!

    private init() {
        prebakeBuffers()
        configObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            self?.audioQueue.async {
                self?.rebuildEngineGraph()
            }
        }
    }

    private func prebakeBuffers() {
        for tone in MouseClickTone.allCases {
            if let buf = MouseSoundSynthesizer.makeBuffer(for: tone, format: pcmFormat) {
                buffers[tone] = buf
            }
        }
        releaseBuffer = MouseSoundSynthesizer.makeReleaseBuffer(format: pcmFormat)
    }

    private func ensureEngineGraph() {
        guard !engineReady else { return }
        rebuildEngineGraph()
    }

    private func rebuildEngineGraph() {
        idlePauseWork?.cancel()
        idlePauseWork = nil
        if engine.isRunning { engine.stop() }
        engine.reset()
        voices.removeAll()

        let mixer = engine.mainMixerNode
        for _ in 0..<voiceCount {
            let player = AVAudioPlayerNode()
            let varispeed = AVAudioUnitVarispeed()
            engine.attach(player)
            engine.attach(varispeed)
            engine.connect(player, to: varispeed, format: pcmFormat)
            engine.connect(varispeed, to: mixer, format: pcmFormat)
            voices.append((player, varispeed))
        }
        engine.prepare()
        engineReady = true
    }

    // MARK: - Lifecycle & Global Event Monitoring

    func syncWithSettings() {
        let s = AppSettings.shared
        guard s.mouseSoundEnabled else {
            stop()
            return
        }
        var mask: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown]
        if s.mouseReleaseSoundEnabled {
            mask.formUnion([.leftMouseUp, .rightMouseUp])
        }
        if isListening, activeMask == mask { return }
        installMonitors(mask: mask)
        audioQueue.async { [weak self] in
            self?.ensureEngineGraph()
        }
    }

    func stop() {
        removeMonitors()
        if isListening { isListening = false }
        audioQueue.async { [weak self] in
            guard let self else { return }
            self.idlePauseWork?.cancel()
            self.idlePauseWork = nil
            if self.engine.isRunning { self.engine.pause() }
        }
    }

    private func installMonitors(mask: NSEvent.EventTypeMask) {
        removeMonitors()
        activeMask = mask

        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: mask) { [weak self] event in
            self?.handleMouseEvent(event, isLocal: false)
        }
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: mask) { [weak self] event in
            self?.handleMouseEvent(event, isLocal: true)
            return event
        }
        isListening = (globalMonitor != nil || localMonitor != nil)
    }

    private func removeMonitors() {
        if let g = globalMonitor { NSEvent.removeMonitor(g); globalMonitor = nil }
        if let l = localMonitor { NSEvent.removeMonitor(l); localMonitor = nil }
        activeMask = []
    }

    private func handleMouseEvent(_ event: NSEvent, isLocal: Bool) {
        if isLocal && isHoveringPreviewControl { return }
        let s = AppSettings.shared
        guard s.mouseSoundEnabled else { return }
        if s.mouseSoundMuteWhenQuiet, IslandState.shared?.isQuiet == true { return }
        if VolumeController.shared.isMuted { return }

        switch event.type {
        case .leftMouseDown:
            guard s.mouseLeftSoundEnabled else { return }
            let tone = MouseClickTone.resolve(s.mouseLeftTone, fallback: .pebbleLeft)
            triggerClick(side: .left, tone: tone, volume: s.mouseSoundVolume, pitch: s.mouseSoundPitch, naturalize: s.mouseSoundNaturalize)

        case .rightMouseDown:
            guard s.mouseRightSoundEnabled else { return }
            let tone = MouseClickTone.resolve(s.mouseRightTone, fallback: .pebbleRight)
            triggerClick(side: .right, tone: tone, volume: s.mouseSoundVolume, pitch: s.mouseSoundPitch, naturalize: s.mouseSoundNaturalize)

        case .leftMouseUp:
            guard s.mouseReleaseSoundEnabled, s.mouseLeftSoundEnabled else { return }
            triggerRelease(volume: s.mouseSoundVolume, pitch: s.mouseSoundPitch, naturalize: s.mouseSoundNaturalize)

        case .rightMouseUp:
            guard s.mouseReleaseSoundEnabled, s.mouseRightSoundEnabled else { return }
            triggerRelease(volume: s.mouseSoundVolume, pitch: s.mouseSoundPitch - 1.5, naturalize: s.mouseSoundNaturalize)

        default:
            break
        }
    }

    // MARK: - Interactive Previews (Settings Studio)

    func preview(side: MouseClickSide) {
        let s = AppSettings.shared
        let tone: MouseClickTone = side == .left
            ? MouseClickTone.resolve(s.mouseLeftTone, fallback: .pebbleLeft)
            : MouseClickTone.resolve(s.mouseRightTone, fallback: .pebbleRight)
        triggerClick(side: side, tone: tone, volume: max(0.25, s.mouseSoundVolume), pitch: s.mouseSoundPitch, naturalize: false, forceVisual: true)
    }

    func preview(tone: MouseClickTone, side: MouseClickSide) {
        let s = AppSettings.shared
        triggerClick(side: side, tone: tone, volume: max(0.25, s.mouseSoundVolume), pitch: s.mouseSoundPitch, naturalize: false, forceVisual: true)
    }

    /// Plays a crisp Left → Right studio cadence so the user hears both distinct clicks of a preset.
    func previewPreset(_ preset: MouseSoundPreset) {
        let s = AppSettings.shared
        let vol = max(0.28, s.mouseSoundVolume)
        triggerClick(side: .left, tone: preset.leftTone, volume: vol, pitch: s.mouseSoundPitch, naturalize: false, forceVisual: true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.21) { [weak self] in
            guard let self else { return }
            self.triggerClick(side: .right, tone: preset.rightTone, volume: vol, pitch: s.mouseSoundPitch, naturalize: false, forceVisual: true)
        }
    }

    // MARK: - Low-Latency Polyphonic Playback

    private func triggerClick(
        side: MouseClickSide,
        tone: MouseClickTone,
        volume: Double,
        pitch: Double,
        naturalize: Bool,
        forceVisual: Bool = false
    ) {
        // De-bounce duplicate local+global deliveries for the exact same physical event (<12 ms)
        let now = CACurrentMediaTime()
        if !forceVisual, lastTriggerSide == side, (now - lastTriggerTime) < 0.012 { return }
        lastTriggerTime = now
        lastTriggerSide = side

        if forceVisual || isStudioVisible {
            if Thread.isMainThread {
                self.lastClickSide = side
                self.lastClickNonce += 1
            } else {
                DispatchQueue.main.async { [weak self] in
                    self?.lastClickSide = side
                    self?.lastClickNonce += 1
                }
            }
        }

        guard let buffer = buffers[tone] else { return }
        let clampedVol = Float(min(max(volume, 0.0), 1.0))
        guard clampedVol > 0.005 else { return }
        let semitones = min(max(pitch, -4.0), 4.0)
        var rate = Float(pow(2.0, semitones / 12.0))
        var gain = clampedVol
        if naturalize {
            rate *= Float.random(in: 0.978...1.022)
            gain *= Float.random(in: 0.94...1.03)
        }
        playBuffer(buffer, volume: min(gain, 1.0), rate: rate)
    }

    private func triggerRelease(volume: Double, pitch: Double, naturalize: Bool) {
        guard let buffer = releaseBuffer else { return }
        let clampedVol = Float(min(max(volume, 0.0), 1.0)) * 0.58
        guard clampedVol > 0.005 else { return }
        let semitones = min(max(pitch, -4.0), 4.0)
        var rate = Float(pow(2.0, semitones / 12.0))
        if naturalize { rate *= Float.random(in: 0.97...1.03) }
        playBuffer(buffer, volume: clampedVol, rate: rate)
    }

    private func playBuffer(_ buffer: AVAudioPCMBuffer, volume: Float, rate: Float) {
        audioQueue.async { [weak self] in
            guard let self else { return }
            self.ensureEngineGraph()
            guard !self.voices.isEmpty else { return }

            if !self.engine.isRunning {
                do {
                    try self.engine.start()
                } catch {
                    self.rebuildEngineGraph()
                    try? self.engine.start()
                }
            }
            guard self.engine.isRunning else { return }

            let voice = self.voices[self.voiceIndex % self.voices.count]
            self.voiceIndex = (self.voiceIndex + 1) % self.voices.count

            voice.varispeed.rate = rate
            voice.player.volume = volume
            voice.player.scheduleBuffer(buffer, at: nil, options: .interrupts)
            if !voice.player.isPlaying {
                voice.player.play()
            }

            // Auto-pause the audio engine after 10 s of silence so macOS audio HAL sleeps cleanly.
            self.idlePauseWork?.cancel()
            let pauseWork = DispatchWorkItem { [weak self] in
                guard let self, self.engine.isRunning else { return }
                self.engine.pause()
            }
            self.idlePauseWork = pauseWork
            self.audioQueue.asyncAfter(deadline: .now() + 10.0, execute: pauseWork)
        }
    }
}
