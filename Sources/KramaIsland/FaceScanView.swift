import AppKit
import Combine
import SwiftUI

/// The scan capsule shares its state icon with Settings and the Privacy Shield.
struct FaceScanView: View {
    @ObservedObject var engine: FaceScanEngine

    var body: some View {
        VStack(spacing: 5) {
            HStack(spacing: 9) {
                Image(systemName: lockSymbol)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(lockTint)
                    .frame(width: 24, height: 24)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 1) {
                    Text("Face Scan")
                        .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white.opacity(0.93))
                    statusFooter
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                scanIndicator
            }

            if engine.showTouchIDFallback {
                Button {
                    engine.authenticateWithTouchID()
                } label: {
                    Label("Use Touch ID or Password", systemImage: "touchid")
                        .font(.system(size: 9.5, weight: .medium, design: .rounded))
                        .foregroundStyle(.white.opacity(0.90))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 3)
                        .background(Color.white.opacity(0.10), in: Capsule())
                }
                .buttonStyle(.plain)
                .transition(.opacity)
            }
        }
        .padding(.horizontal, 13)
        .padding(.top, 7)
        .padding(.bottom, 8)
        .frame(maxWidth: .infinity)
        .animation(Motion.spring, value: engine.phase)
        .animation(.easeOut(duration: 0.22), value: engine.faceDetectedInFrame)
    }

    private var scanIndicator: some View {
        FaceScanGlyph(engine: engine, size: 34)
    }

    private var lockSymbol: String {
        switch engine.phase {
        case .verified: return "lock.open.fill"
        default: return "lock.fill"
        }
    }

    private var lockTint: Color {
        switch engine.phase {
        case .verified: return Color(red: 0.34, green: 0.84, blue: 0.48)
        case .notRecognized: return Color(red: 1.0, green: 0.36, blue: 0.32)
        case .permissionNeeded: return .orange
        default: return .white.opacity(0.92)
        }
    }

    @ViewBuilder
    private var statusFooter: some View {
        switch engine.phase {
        case .scanning(let text):
            Text(text)
                .font(.system(size: 9.5, weight: .medium, design: .rounded))
                .foregroundStyle(engine.faceDetectedInFrame ? Color(red: 0.42, green: 0.88, blue: 1.0) : Color.white.opacity(0.72))
                .lineLimit(1)

        case .verified(let detail, let confidence):
            HStack(spacing: 6) {
                Text(detail)
                    .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                    .foregroundStyle(Color(red: 0.22, green: 0.85, blue: 0.42))
                if let pct = confidence {
                    Text("\(pct)%")
                        .font(.system(size: 9, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(Color(red: 0.22, green: 0.85, blue: 0.42).opacity(0.92))
                        .padding(.horizontal, 5.5)
                        .padding(.vertical, 1.5)
                        .background(Color(red: 0.22, green: 0.85, blue: 0.42).opacity(0.14), in: Capsule())
                }
            }

        case .notRecognized(let detail, let lockingMac):
            HStack(spacing: 4) {
                Text(detail)
                    .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                    .foregroundStyle(Color(red: 1.0, green: 0.34, blue: 0.30))
                    .lineLimit(1)
                if lockingMac {
                    Text("Locking…")
                        .font(.system(size: 8.5, weight: .medium, design: .rounded))
                        .foregroundStyle(Color.white.opacity(0.45))
                } else if engine.scanAttempt < FaceScanEngine.maxScanAttempts {
                    Text("Scanning again…")
                        .font(.system(size: 8.5, weight: .medium, design: .rounded))
                        .foregroundStyle(Color.white.opacity(0.45))
                }
            }

        case .multipleFaces(let count):
            Text("\(count) Faces Detected")
                .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                .foregroundStyle(.orange)

        case .noFace:
            Text(engine.scanAttempt < FaceScanEngine.maxScanAttempts
                 ? "Face Not Found (\(engine.scanAttempt)/\(FaceScanEngine.maxScanAttempts))"
                 : "Face Not Found")
                .font(.system(size: 9.5, weight: .medium, design: .rounded))
                .foregroundStyle(Color.white.opacity(0.55))

        case .permissionNeeded:
            Button {
                PrivacyPane.open(PrivacyPane.camera)
                engine.cancelScan(immediate: true)
            } label: {
                Text("Allow Camera…")
                    .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                    .foregroundStyle(.orange)
            }
            .buttonStyle(.plain)

        case .idle:
            EmptyView()
        }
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
