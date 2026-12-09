import AppKit
import Combine
import SwiftUI

/// The scan capsule shares its state icon with Settings and the Privacy Shield.
struct FaceScanView: View {
    @ObservedObject var engine: FaceScanEngine

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 5) {
            FaceScanHeader(status: status, progress: visibleProgress, verified: verified) {
                FaceScanGlyph(engine: engine, size: 29)
            }

            if engine.phase == .permissionNeeded {
                PillButton(title: "Allow camera access", small: true) {
                    PrivacyPane.open(PrivacyPane.camera)
                    engine.cancelScan(immediate: true)
                }
            }
            if engine.showTouchIDFallback {
                PillButton(title: "Use Touch ID or password", symbol: "touchid", small: true) {
                    engine.authenticateWithTouchID()
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 3)
        .animation(reduceMotion ? nil : Motion.quick, value: engine.showTouchIDFallback)
    }

    private var visibleProgress: Double? {
        if case .scanning = engine.phase { return engine.scanProgress }
        return nil
    }

    private var verified: Bool {
        if case .verified = engine.phase { return true }
        return false
    }

    private var status: String {
        switch engine.phase {
        case .scanning(let message):
            // The engine can detect a face before it finishes verification.
            if message == "Face Verified" { return "Checking face…" }
            if message == "Scanning Face…" { return "Looking for your face…" }
            return message
        case .verified(let detail, _): return detail
        case .notRecognized(let detail, let locking): return locking ? "Locking Mac…" : detail
        case .multipleFaces(let count): return "\(count) faces detected"
        case .noFace: return "No face detected"
        case .permissionNeeded: return "Camera access needed"
        case .idle: return "Face Scan"
        }
    }
}

struct FaceScanHeader<Glyph: View>: View {
    let status: String
    let progress: Double?
    let verified: Bool
    @ViewBuilder var glyph: Glyph
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 10) {
            glyph
            VStack(alignment: .leading, spacing: 3) {
                Text(status)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(UI.primaryText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.88)
                if let progress {
                    GeometryReader { proxy in
                        Capsule().fill(Color.white.opacity(0.14))
                            .overlay(alignment: .leading) {
                                Capsule().fill(FaceScanArtwork.scanTint)
                                    .frame(width: proxy.size.width * min(1, max(0, progress)))
                            }
                    }
                    .frame(width: 52, height: 2)
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.22), value: progress)
                    .accessibilityHidden(true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: verified ? "lock.open" : "lock")
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(verified ? UI.success : UI.secondaryText)
                .accessibilityHidden(true)
        }
        .frame(height: 33)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Face Scan. " + status)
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
                        let statusLabel: String = {
                            switch engine.phase {
                            case .scanning(let t):
                                return t
                            case .verified(let detail, _):
                                return "\(detail) · Unlocking"
                            case .notRecognized(let detail, _):
                                return detail
                            case .noFace:
                                return engine.scanAttempt < FaceScanEngine.maxScanAttempts
                                    ? "Face Not Found (\(engine.scanAttempt)/\(FaceScanEngine.maxScanAttempts)) · Retrying…"
                                    : "Face Not Found · Use Touch ID or Password"
                            case .multipleFaces(let count):
                                return "\(count) Faces Detected"
                            default:
                                return "Look at camera or press any key to unlock"
                            }
                        }()

                        FaceScanGlyph(engine: engine, size: 48)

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
                    .animation(Motion.spring, value: engine.phase)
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
