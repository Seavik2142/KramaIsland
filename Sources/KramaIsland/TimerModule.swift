import SwiftUI

/// Countdown / Pomodoro timer with a ring.
final class TimerEngine: ObservableObject {
    @Published private(set) var total: TimeInterval = 0
    @Published private(set) var remaining: TimeInterval = 0
    @Published private(set) var isRunning = false

    var onFinished: (() -> Void)?
    let presets = [5, 10, 15, 25, 45]

    private var endDate: Date?
    private var ticker: Timer?

    var isActive: Bool { total > 0 }
    var progress: Double { total > 0 ? max(0, min(1, 1 - remaining / total)) : 0 }

    var display: String {
        let s = max(0, Int(remaining.rounded(.up)))
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60)
                         : String(format: "%d:%02d", s / 60, s % 60)
    }

    func start(minutes: Int, alreadyElapsed: TimeInterval = 0) {
        ticker?.invalidate()
        total = TimeInterval(minutes * 60)
        remaining = max(1, total - alreadyElapsed)
        resume()
    }

    func resume() {
        guard remaining > 0 else { return }
        endDate = Date().addingTimeInterval(remaining)
        isRunning = true
        ticker?.invalidate()
        let t = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common)
        ticker = t
        Feedback.tap()
    }

    func pause() {
        ticker?.invalidate()
        if let endDate { remaining = max(0, endDate.timeIntervalSinceNow) }
        isRunning = false
        Feedback.tap()
    }

    func toggle() { isRunning ? pause() : resume() }

    func reset() {
        ticker?.invalidate()
        isRunning = false
        total = 0
        remaining = 0
        endDate = nil
    }

    private func tick() {
        guard let endDate else { return }
        let left = max(0, endDate.timeIntervalSinceNow)
        if left != remaining { remaining = left }
        if left <= 0 {
            ticker?.invalidate()
            isRunning = false
            Feedback.chime()
            onFinished?()
        }
    }
}

struct TimerRing: View {
    let progress: Double
    var size: CGFloat = 20
    var lineWidth: CGFloat = 3
    var tint: Color = UI.timer

    var body: some View {
        ZStack {
            Circle().stroke(.white.opacity(0.16), lineWidth: lineWidth)
            Circle().trim(from: 0, to: progress)
                .stroke(tint, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.linear(duration: 0.5), value: progress)
        }
        .frame(width: size, height: size)
    }
}

/// Compact Apple Native monochrome Timer card: quick preset buttons when idle; clean monochrome
/// progress ring, countdown numeral, and Pause/Resume/Stop controls while active.
struct TimerCard: View {
    @ObservedObject var engine: TimerEngine

    var body: some View {
        Group {
            if engine.isActive {
                HStack(spacing: 8) {
                    ZStack {
                        TimerRing(progress: engine.progress, size: 26, lineWidth: 2.5, tint: UI.trackFill)
                        Image(systemName: "timer")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(UI.primaryText)
                    }
                    VStack(alignment: .leading, spacing: 0.5) {
                        Text(engine.display)
                            .font(UI.numeral(14.5))
                            .foregroundStyle(UI.primaryText)
                            .monospacedDigit()
                        Text(engine.isRunning ? "Running" : "Paused")
                            .font(UI.metaFont)
                            .foregroundStyle(UI.secondaryText)
                    }
                    Spacer(minLength: 4)
                    IconButton(
                        symbol: engine.isRunning ? "pause.fill" : "play.fill",
                        size: 22,
                        active: engine.isRunning,
                        help: engine.isRunning ? "Pause timer" : "Resume timer"
                    ) { engine.toggle() }
                    IconButton(
                        symbol: "stop.fill",
                        size: 22,
                        help: "Stop and reset timer"
                    ) { engine.reset() }
                }
            } else {
                HStack(spacing: 5) {
                    Image(systemName: "timer")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(UI.secondaryText)
                        .frame(width: 14)
                        .help("Start a quick timer")
                    ForEach(engine.presets, id: \.self) { m in
                        TimerPresetButton(minutes: m) {
                            engine.start(minutes: m)
                        }
                    }
                }
            }
        }
        .foregroundStyle(UI.primaryText)
        .islandCard(padding: UI.cardPadding)
    }
}

private struct TimerPresetButton: View {
    let minutes: Int
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Text("\(minutes)m")
                .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(hovering ? UI.primaryText : Color.white.opacity(0.84))
                .frame(maxWidth: .infinity)
                .frame(height: UI.presetHeight)
                .background(
                    hovering ? UI.controlHoverFill : UI.tileFill,
                    in: RoundedRectangle(cornerRadius: UI.pillRadius, style: .continuous)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: UI.pillRadius, style: .continuous)
                        .strokeBorder(hovering ? Color.white.opacity(0.16) : UI.tileStroke, lineWidth: 0.65)
                )
                .contentShape(RoundedRectangle(cornerRadius: UI.pillRadius, style: .continuous))
        }
        .buttonStyle(MonoPressableButtonStyle())
        .onHover { hovering = $0 }
        .animation(UI.smoothTransition, value: hovering)
        .help("Start a \(minutes)-minute timer")
        .accessibilityLabel("Start \(minutes) minute timer")
    }
}
