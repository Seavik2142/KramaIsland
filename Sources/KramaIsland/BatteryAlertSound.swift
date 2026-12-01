import AVFoundation
import Foundation

/// Bespoke 48 kHz studio harmonic chimes for MacBook battery & charger events.
/// Synthesized purely in memory with electric-celesta / Rhodes partials, 2-pole Butterworth
/// analog warmth filtering, exact-zero boundaries, and automatic engine sleep (0% idle CPU).
enum BatteryChimeKind: CaseIterable {
    case batteryFull
    case batteryLow
    case batteryCritical
    case chargerConnected
}

final class BatteryAlertSound {
    static let shared = BatteryAlertSound()
    static let sampleRate: Double = 48_000

    private let audioQueue = DispatchQueue(label: "com.kramaisland.batterychime", qos: .userInitiated)
    private var engine = AVAudioEngine()
    private var player = AVAudioPlayerNode()
    private var engineReady = false
    private var buffers: [BatteryChimeKind: AVAudioPCMBuffer] = [:]
    private var idlePauseWork: DispatchWorkItem?
    private var configObserver: NSObjectProtocol?
    private let pcmFormat = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 2)!

    private init() {
        for kind in BatteryChimeKind.allCases {
            let samples = Self.renderSamples(for: kind)
            if let buf = Self.packStereoBuffer(samples, format: pcmFormat) {
                buffers[kind] = buf
            }
        }
        configObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            self?.audioQueue.async { self?.rebuildGraph() }
        }
    }

    func play(_ kind: BatteryChimeKind, ignoreMuteSetting: Bool = false) {
        let s = AppSettings.shared
        if !ignoreMuteSetting, !s.batteryAlertSoundEnabled { return }
        if VolumeController.shared.isMuted { return }
        let vol = Float(min(max(s.batteryAlertVolume, 0.05), 1.0))
        guard let buffer = buffers[kind] else { return }

        audioQueue.async { [weak self] in
            guard let self else { return }
            if !self.engineReady { self.rebuildGraph() }
            if !self.engine.isRunning {
                do {
                    try self.engine.start()
                } catch {
                    self.rebuildGraph()
                    try? self.engine.start()
                }
            }
            guard self.engine.isRunning else { return }

            self.player.volume = vol
            self.player.scheduleBuffer(buffer, at: nil, options: .interrupts)
            if !self.player.isPlaying {
                self.player.play()
            }

            // Sleep audio engine shortly after the chime rings out so idle CPU stays at 0.0%.
            self.idlePauseWork?.cancel()
            let pauseWork = DispatchWorkItem { [weak self] in
                guard let self, self.engine.isRunning else { return }
                self.engine.pause()
            }
            self.idlePauseWork = pauseWork
            self.audioQueue.asyncAfter(deadline: .now() + 2.4, execute: pauseWork)
        }
    }

    private func rebuildGraph() {
        idlePauseWork?.cancel()
        idlePauseWork = nil
        if engine.isRunning { engine.stop() }
        engine.reset()
        player = AVAudioPlayerNode()
        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: pcmFormat)
        engine.prepare()
        engineReady = true
    }

    // MARK: - 48 kHz Harmonic Synthesis

    private struct NoteSpec {
        let freq: Double
        let startSec: Double
        let decaySec: Double
        let attackMs: Double
        let amp: Double
        let h2: Double
        let h3: Double
        let pan: Double // -1...1 gentle stereo width
    }

    static func renderSamples(for kind: BatteryChimeKind) -> (left: [Float], right: [Float]) {
        switch kind {
        case .batteryFull:
            // Luminous ascending Cmaj9 Apple-style completion arpeggio (~1.18 s)
            return synthesize(
                duration: 1.18,
                warmthCutoffHz: 3400,
                targetPeak: 0.72,
                notes: [
                    NoteSpec(freq: 523.25, startSec: 0.000, decaySec: 0.28, attackMs: 6.0, amp: 0.52, h2: 0.22, h3: 0.05, pan: -0.22), // C5
                    NoteSpec(freq: 659.25, startSec: 0.105, decaySec: 0.30, attackMs: 6.0, amp: 0.56, h2: 0.20, h3: 0.05, pan: -0.08), // E5
                    NoteSpec(freq: 783.99, startSec: 0.210, decaySec: 0.34, attackMs: 6.0, amp: 0.62, h2: 0.18, h3: 0.04, pan:  0.10), // G5
                    NoteSpec(freq: 1174.66, startSec: 0.315, decaySec: 0.44, attackMs: 7.5, amp: 0.56, h2: 0.12, h3: 0.02, pan: 0.22), // D6
                    NoteSpec(freq: 261.63, startSec: 0.305, decaySec: 0.42, attackMs: 14.0, amp: 0.28, h2: 0.10, h3: 0.00, pan: 0.00), // warm C4 pad
                ]
            )

        case .batteryLow:
            // Calm, unmistakable warm descending major-third attention chime (~0.92 s)
            return synthesize(
                duration: 0.92,
                warmthCutoffHz: 2300,
                targetPeak: 0.74,
                notes: [
                    NoteSpec(freq: 440.00, startSec: 0.000, decaySec: 0.24, attackMs: 8.0, amp: 0.68, h2: 0.18, h3: 0.03, pan: -0.14), // A4
                    NoteSpec(freq: 349.23, startSec: 0.205, decaySec: 0.36, attackMs: 9.0, amp: 0.74, h2: 0.16, h3: 0.02, pan:  0.14), // F4
                    NoteSpec(freq: 174.61, startSec: 0.205, decaySec: 0.34, attackMs: 14.0, amp: 0.24, h2: 0.06, h3: 0.00, pan: 0.00), // soft F3 depth
                ]
            )

        case .batteryCritical:
            // Refined yet clear three-note descending minor cadence (~1.14 s) for <= 10%
            return synthesize(
                duration: 1.14,
                warmthCutoffHz: 2450,
                targetPeak: 0.76,
                notes: [
                    NoteSpec(freq: 440.00, startSec: 0.000, decaySec: 0.20, attackMs: 7.0, amp: 0.68, h2: 0.20, h3: 0.04, pan: -0.18), // A4
                    NoteSpec(freq: 349.23, startSec: 0.175, decaySec: 0.22, attackMs: 7.0, amp: 0.70, h2: 0.18, h3: 0.03, pan:  0.00), // F4
                    NoteSpec(freq: 293.66, startSec: 0.355, decaySec: 0.42, attackMs: 9.0, amp: 0.76, h2: 0.16, h3: 0.02, pan:  0.18), // D4
                    NoteSpec(freq: 146.83, startSec: 0.355, decaySec: 0.40, attackMs: 14.0, amp: 0.26, h2: 0.06, h3: 0.00, pan:  0.00), // soft D3 depth
                ]
            )

        case .chargerConnected:
            // Silky Apple-inspired rising fifth power bloom (~0.74 s)
            return synthesize(
                duration: 0.74,
                warmthCutoffHz: 3000,
                targetPeak: 0.66,
                notes: [
                    NoteSpec(freq: 392.00, startSec: 0.000, decaySec: 0.22, attackMs: 6.5, amp: 0.56, h2: 0.18, h3: 0.04, pan: -0.14), // G4
                    NoteSpec(freq: 587.33, startSec: 0.088, decaySec: 0.32, attackMs: 7.0, amp: 0.66, h2: 0.16, h3: 0.03, pan:  0.14), // D5
                    NoteSpec(freq: 1174.66, startSec: 0.095, decaySec: 0.22, attackMs: 10.0, amp: 0.16, h2: 0.04, h3: 0.00, pan: 0.08), // airy D6 shimmer
                ]
            )
        }
    }

    private static func synthesize(
        duration: Double,
        warmthCutoffHz: Double,
        targetPeak: Float,
        notes: [NoteSpec]
    ) -> (left: [Float], right: [Float]) {
        let count = Int(sampleRate * duration)
        var left = [Float](repeating: 0, count: count)
        var right = [Float](repeating: 0, count: count)

        for note in notes {
            let startIdx = max(0, Int(note.startSec * sampleRate))
            let rise = note.attackMs / 1000.0
            let panAngle = (note.pan + 1.0) * 0.25 * .pi
            let gainL = cos(panAngle)
            let gainR = sin(panAngle)

            for i in startIdx..<count {
                let dt = Double(i - startIdx) / sampleRate
                let attack: Double
                if dt < rise {
                    let u = dt / rise
                    let c = 0.5 - 0.5 * cos(.pi * u)
                    attack = c * c
                } else {
                    attack = 1.0
                }
                let env1 = exp(-dt / note.decaySec)
                let env2 = exp(-dt / (note.decaySec * 0.52))
                let env3 = exp(-dt / (note.decaySec * 0.26))

                let w = 2.0 * .pi * note.freq * dt
                let sample = (sin(w) * env1
                              + sin(2.0 * w) * note.h2 * env2
                              + sin(3.0 * w) * note.h3 * env3) * attack * note.amp
                left[i] += Float(sample * gainL)
                right[i] += Float(sample * gainR)
            }
        }

        applyButterworthLowPass(&left, cutoffHz: warmthCutoffHz)
        applyButterworthLowPass(&right, cutoffHz: warmthCutoffHz)
        finalizeStereo(&left, &right, targetPeak: targetPeak)
        return (left, right)
    }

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

        var x1 = 0.0, x2 = 0.0, y1 = 0.0, y2 = 0.0
        for i in samples.indices {
            let x0 = Double(samples[i])
            let y0 = b0 * x0 + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2
            x2 = x1; x1 = x0
            y2 = y1; y1 = y0
            samples[i] = Float(y0)
        }
    }

    private static func finalizeStereo(_ left: inout [Float], _ right: inout [Float], targetPeak: Float) {
        guard !left.isEmpty, left.count == right.count else { return }
        let meanL = left.reduce(0, +) / Float(left.count)
        let meanR = right.reduce(0, +) / Float(right.count)
        var peak: Float = 0
        for i in left.indices {
            left[i] -= meanL
            right[i] -= meanR
            peak = max(peak, max(abs(left[i]), abs(right[i])))
        }
        if peak > 0.0001 {
            let gain = targetPeak / peak
            for i in left.indices {
                left[i] = Float(tanh(Double(left[i] * gain) * 1.06)) / Float(tanh(1.06)) * targetPeak
                right[i] = Float(tanh(Double(right[i] * gain) * 1.06)) / Float(tanh(1.06)) * targetPeak
            }
        }
        // Clean raised-cosine fade-in & fade-out to exact 0.0000
        let fadeIn = min(left.count / 8, Int(sampleRate * 0.002))
        for j in 0..<fadeIn {
            let w = Float(0.5 * (1.0 - cos(.pi * Double(j) / Double(max(1, fadeIn - 1)))))
            left[j] *= w; right[j] *= w
        }
        left[0] = 0; right[0] = 0

        let fadeOut = min(left.count / 4, Int(sampleRate * 0.025))
        let start = left.count - fadeOut
        for j in 0..<fadeOut {
            let w = Float(0.5 * (1.0 + cos(.pi * Double(j) / Double(max(1, fadeOut - 1)))))
            left[start + j] *= w; right[start + j] *= w
        }
        left[left.count - 1] = 0; right[right.count - 1] = 0
    }

    private static func packStereoBuffer(_ samples: (left: [Float], right: [Float]), format: AVAudioFormat) -> AVAudioPCMBuffer? {
        let count = AVAudioFrameCount(samples.left.count)
        guard let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: count),
              let channels = buf.floatChannelData,
              format.channelCount >= 2 else { return nil }
        buf.frameLength = count
        samples.left.withUnsafeBufferPointer { src in
            if let base = src.baseAddress { channels[0].update(from: base, count: samples.left.count) }
        }
        samples.right.withUnsafeBufferPointer { src in
            if let base = src.baseAddress { channels[1].update(from: base, count: samples.right.count) }
        }
        return buf
    }
}
