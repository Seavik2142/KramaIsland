import AppKit
import SwiftUI

/// A transient "live activity" shown in the island: volume HUD, charger plugged in, download
/// progress, AirPods connected, timer done, a custom one pushed from Shortcuts, etc.
struct LiveActivity: Identifiable, Equatable {
    enum Kind: Equatable { case volume, battery, download, bluetooth, timer, calendar, focus, custom, update }

    let id: String
    var kind: Kind
    var symbol: String
    var title: String
    var subtitle: String
    var progress: Double?        // 0...1 draws a bar/ring; nil draws none
    var tint: Color
    var image: NSImage? = nil
    /// Seconds before it auto-dismisses. 0 = long-running: shown as a HUD briefly, then as a
    /// small progress ring in the island's ears until it is dismissed or replaced.
    var duration: TimeInterval

    static func == (a: LiveActivity, b: LiveActivity) -> Bool {
        a.id == b.id && a.title == b.title && a.subtitle == b.subtitle &&
        a.progress == b.progress && a.symbol == b.symbol
    }
}

final class ActivityCenter: ObservableObject {
    static let shared = ActivityCenter()

    /// What the HUD under the notch shows right now.
    @Published private(set) var current: LiveActivity?
    /// The most recently updated long-running activity (download…), shown in the compact ears.
    @Published private(set) var sticky: LiveActivity?

    private var stickies: [String: LiveActivity] = [:]
    private var announced: Set<String> = []      // long-running ids that already had their HUD moment
    private var muted: Set<String> = []          // ids the user dismissed; don't re-post those
    private var dismissWork: DispatchWorkItem?
    private static let stickyHUDSeconds: TimeInterval = 4

    /// Asked on the main queue for every activity; false drops it (Quiet Mode, see IslandState).
    var allows: ((LiveActivity) -> Bool)?

    func show(_ activity: LiveActivity, bypassQuiet: Bool = false) {
        DispatchQueue.main.async {
            guard !self.muted.contains(activity.id) else { return }
            guard bypassQuiet || (self.allows?(activity) ?? true) else { return }
            if activity.duration == 0 {
                self.stickies[activity.id] = activity
                let first = !self.announced.contains(activity.id)
                self.announced.insert(activity.id)
                withAnimation(first ? Motion.spring : nil) { self.sticky = activity }
                if first {
                    self.present(activity, for: Self.stickyHUDSeconds)
                } else if self.current?.id == activity.id {
                    self.current = activity            // live update while the HUD is still up
                }
                return
            }
            self.present(activity, for: activity.duration)
        }
    }

    private func present(_ activity: LiveActivity, for seconds: TimeInterval) {
        let replacing = current?.id != activity.id
        withAnimation(replacing ? Motion.spring : nil) { current = activity }
        dismissWork?.cancel()
        guard seconds > 0 else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.current?.id == activity.id else { return }
            withAnimation(Motion.quick) { self.current = nil }
        }
        dismissWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }

    /// Programmatic dismissal (e.g. a download finished). Pass nil to clear the HUD.
    func dismiss(id: String? = nil) {
        DispatchQueue.main.async {
            guard let id else {
                self.dismissWork?.cancel()
                withAnimation(Motion.quick) { self.current = nil }
                return
            }
            self.stickies[id] = nil
            self.announced.remove(id)
            withAnimation(Motion.quick) {
                if self.current?.id == id { self.dismissWork?.cancel(); self.current = nil }
                if self.sticky?.id == id { self.sticky = self.stickies.values.first }
            }
        }
    }

    /// Quiet Mode came on: drop the HUD and every long-running ring. One that is still going
    /// (a download) comes back with its next update once quiet ends.
    func silence() {
        DispatchQueue.main.async {
            self.dismissWork?.cancel()
            self.stickies.removeAll()
            self.announced.removeAll()
            withAnimation(Motion.quick) { self.current = nil; self.sticky = nil }
        }
    }

    /// The user tapped the HUD: hide it. Only mute long-running sticky activities (`duration == 0`)
    /// so dismissing a transient alert (battery, timer, charger) never silences future alerts.
    func dismissByUser() {
        DispatchQueue.main.async {
            guard let current = self.current else { return }
            let id = current.id
            if current.duration == 0 {
                self.muted.insert(id)
                if self.muted.count > 50 { self.muted.removeAll() }
            }
            self.stickies[id] = nil
            self.dismissWork?.cancel()
            withAnimation(Motion.quick) {
                self.current = nil
                if self.sticky?.id == id { self.sticky = self.stickies.values.first }
            }
        }
    }
}

/// The compact HUD drawn under the notch for a live activity.
struct ActivityHUD: View {
    let activity: LiveActivity

    private var isUpdateAlert: Bool {
        activity.kind == .update && activity.id == "update"
    }

    var body: some View {
        HStack(spacing: 11) {
            if let image = activity.image {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 30, height: 30)
                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            } else if activity.kind == .battery {
                Image(systemName: activity.symbol)
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(activity.tint == UI.semanticPositive ? Color.black : .white)
                    .frame(width: 38, height: 26)
                    .background(activity.tint, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .overlay(alignment: .trailing) {
                        RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                            .fill(activity.tint.opacity(0.85))
                            .frame(width: 2.5, height: 7)
                            .offset(x: 3)
                    }
            } else {
                IconBadge(symbol: activity.symbol, tint: activity.tint, size: 30)
            }
            if activity.kind == .battery || activity.kind == .bluetooth, let p = activity.progress {
                if activity.kind == .bluetooth {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(activity.title).font(UI.title(11.5)).lineLimit(1)
                        Text(activity.subtitle).font(UI.body(9.5)).foregroundStyle(UI.secondaryText).lineLimit(1)
                    }
                } else {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(activity.title).font(UI.title(11.5)).lineLimit(1)
                        TrackBar(fraction: p, tint: activity.tint, height: 4).frame(width: 92)
                    }
                }
                Spacer(minLength: 6)
                if activity.kind == .bluetooth {
                    HStack(spacing: 6) {
                        TrackBar(fraction: p, tint: .white, height: 5).frame(width: 64)
                        Text("\(Int((p * 100).rounded()))")
                            .font(.system(size: 15, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(UI.primaryText)
                        Text("%")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(UI.secondaryText)
                    }
                } else {
                    Text("\(Int((p * 100).rounded()))%")
                        .font(.system(size: 18, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(activity.tint)
                }
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    Text(activity.title).font(UI.title(12.5)).lineLimit(1)
                    if !activity.subtitle.isEmpty {
                        Text(activity.subtitle).font(UI.body(10.5)).foregroundStyle(UI.secondaryText).lineLimit(1)
                    }
                }
                Spacer(minLength: 6)
            }
            if isUpdateAlert {
                HStack(spacing: 6) {
                    PillButton(title: "Update", symbol: "arrow.down.circle.fill", prominent: true, small: true,
                               help: "Download and install the latest KramaIsland update") {
                        Updater.shared.triggerPrimaryUpdateAction()
                    }
                    IconButton(symbol: "xmark", size: 22, help: "Dismiss") {
                        ActivityCenter.shared.dismiss(id: "update")
                    }
                }
            } else if let p = activity.progress, activity.kind != .battery && activity.kind != .bluetooth {
                if activity.kind == .volume {
                    TrackBar(fraction: p, tint: activity.tint, height: 6).frame(width: 72)
                } else {
                    ActivityRing(progress: p, tint: activity.tint, size: 24)
                }
            } else if activity.duration == 0 {
                ActivityRing(progress: nil, tint: activity.tint, size: 24)
            }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }
}

/// Small progress ring; indeterminate (progress nil) spins.
struct ActivityRing: View {
    let progress: Double?
    var tint: Color = .white
    var size: CGFloat = 16

    var body: some View {
        ZStack {
            Circle().stroke(UI.track, lineWidth: size / 8)
            if let p = progress {
                Circle().trim(from: 0, to: max(0.02, min(1, p)))
                    .stroke(tint, style: StrokeStyle(lineWidth: size / 8, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(.linear(duration: 0.4), value: p)
            } else {
                TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { ctx in
                    Circle().trim(from: 0, to: 0.3)
                        .stroke(tint, style: StrokeStyle(lineWidth: size / 8, lineCap: .round))
                        .rotationEffect(.degrees(ctx.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1) * 360))
                }
            }
        }
        .frame(width: size, height: size)
    }
}
