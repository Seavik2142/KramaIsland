import AVFoundation
import SwiftUI

/// Dedicated Settings ▸ Face Scan MacBook Security Studio:
/// 7-angle circular Keychain biometric enrollment, anti-spoof liveness, Intruder Auto-Lock,
/// Shoulder-Surfer protection, Touch ID fallback, Full-Screen Privacy Shield, Away Auto-Lock,
/// and an on-device Security Activity Log.
struct FaceScanSettingsView: View {
    @ObservedObject private var settings = AppSettings.shared
    @ObservedObject private var engine = FaceScanEngine.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            heroEnrollmentCard
            securityPoliciesSection
            privacyShieldSection
            auditLogSection
        }
        .onDisappear {
            if engine.isEnrolling { engine.cancelEnrollment() }
            MouseSoundController.shared.clearPreviewHover()
        }
        .onChange(of: settings.faceScanEnabled) { _ in engine.syncAwayGuard() }
        .onChange(of: settings.faceScanAwayAutoLock) { _ in engine.syncAwayGuard() }
    }

    // MARK: - Hero Biometric Enrollment Card

    private var heroEnrollmentCard: some View {
        HStack(spacing: 18) {
            enrollmentDialBubble

            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .center, spacing: 8) {
                    Text("MacBook Face Security")
                        .font(.system(size: 14, weight: .bold))
                    statusBadge
                    Spacer(minLength: 6)
                    Toggle("", isOn: $settings.faceScanEnabled)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                }

                if !engine.enrollStatusText.isEmpty {
                    Text(engine.enrollStatusText)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(engine.isEnrolling ? Color.cyan : Color.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Text("Dual Neural + Craniofacial Geometry verification encrypted inside macOS Keychain. Zero photos are ever stored or sent off-device.")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                HStack(spacing: 6) {
                    securityChip(
                        engine.storedInKeychain ? "Keychain Encrypted" : "On-Device Only",
                        symbol: "key.fill",
                        tint: engine.storedInKeychain ? .green : .blue
                    )
                    securityChip("Neural + Geometry", symbol: "cpu", tint: .cyan)
                    if settings.faceScanLivenessEnabled {
                        securityChip("Anti-Spoof", symbol: "checkmark.shield.fill", tint: .indigo)
                    }
                }

                HStack(spacing: 8) {
                    if engine.isEnrolling {
                        Button("Cancel") { engine.cancelEnrollment() }
                            .controlSize(.small)
                    } else {
                        Button(engine.isEnrolled ? "Re-Enroll Face" : "Enroll My Face") {
                            engine.startEnrollment()
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .onHover { MouseSoundController.shared.setPreviewHover($0) }
                    }

                    Button("Test Security Scan") {
                        engine.startScan(reason: .manual)
                    }
                    .controlSize(.small)
                    .disabled(engine.isEnrolling)
                    .onHover { MouseSoundController.shared.setPreviewHover($0) }
                    .help("Run the 120 Hz MacBook Security Face Scan under your notch right now")

                    if engine.isEnrolled, !engine.isEnrolling {
                        Button("Reset") { engine.resetEnrolledFace() }
                            .controlSize(.small)
                            .help("Erase biometric prints from macOS Keychain")
                    }
                }
                .padding(.top, 2)
            }
        }
        .padding(16)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        )
    }

    private var enrollmentDialBubble: some View {
        let emerald = Color(red: 0.22, green: 0.85, blue: 0.42)
        let activeTicks = engine.isEnrolling
            ? Int(round(engine.enrollProgress * 48))
            : (engine.isEnrolled ? 48 : 0)

        return ZStack {
            Circle()
                .fill(Color.black.opacity(0.94))
                .frame(width: 86, height: 86)

            if engine.isEnrolling, let session = engine.enrollPreviewSession {
                EnrollmentCameraPreview(session: session)
                    .frame(width: 82, height: 82)
                    .clipShape(Circle())
            } else {
                Image(systemName: "faceid")
                    .font(.system(size: 34, weight: .light))
                    .foregroundStyle(engine.isEnrolled ? emerald : Color(red: 0.36, green: 0.84, blue: 1.0))
            }

            // 48-tick Apple Face ID precision radial dial
            Canvas { ctx, size in
                let c = CGPoint(x: size.width / 2, y: size.height / 2)
                let count = 48
                for i in 0..<count {
                    let a = (Double(i) / Double(count)) * 2.0 * .pi - .pi / 2
                    let lit = i < activeTicks
                    let r0: CGFloat = 45.5
                    let r1: CGFloat = lit ? 51.5 : 49.5
                    var p = Path()
                    p.move(to: CGPoint(x: c.x + CGFloat(cos(a)) * r0, y: c.y + CGFloat(sin(a)) * r0))
                    p.addLine(to: CGPoint(x: c.x + CGFloat(cos(a)) * r1, y: c.y + CGFloat(sin(a)) * r1))
                    ctx.stroke(
                        p,
                        with: .color(lit ? emerald : Color.primary.opacity(0.18)),
                        style: StrokeStyle(lineWidth: lit ? 2.0 : 1.3, lineCap: .round)
                    )
                }
            }
            .frame(width: 106, height: 106)
        }
        .frame(width: 106, height: 106)
    }

    private func securityChip(_ label: String, symbol: String, tint: Color) -> some View {
        HStack(spacing: 4) {
            Image(systemName: symbol)
                .font(.system(size: 8.5, weight: .semibold))
            Text(label)
                .font(.system(size: 9.5, weight: .semibold))
        }
        .foregroundStyle(tint)
        .padding(.horizontal, 7)
        .padding(.vertical, 2.5)
        .background(tint.opacity(0.12), in: Capsule())
    }

    @ViewBuilder
    private var statusBadge: some View {
        let (text, tint): (String, Color) = {
            if !settings.faceScanEnabled { return ("Off", .secondary) }
            if engine.isEnrolling { return ("Enrolling \(Int((engine.enrollProgress * 100).rounded()))%", .cyan) }
            if engine.isEnrolled { return ("Protected · \(engine.enrolledSampleCount) angles", .green) }
            return ("Setup Recommended", .orange)
        }()
        HStack(spacing: 4) {
            Circle().fill(tint).frame(width: 5.5, height: 5.5)
            Text(text)
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(tint)
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 2.5)
        .background(tint.opacity(0.14), in: Capsule())
    }

    // MARK: - MacBook Security Policies

    private var securityPoliciesSection: some View {
        SettingSection("MacBook Security Policies") {
            SettingToggleRow(
                symbol: "sunrise.fill", tint: .cyan,
                title: "Verify on MacBook wake & unlock",
                subtitle: "Runs biometric Face Scan automatically whenever your MacBook wakes from sleep or unlocks",
                isOn: $settings.faceScanOnWake
            )
            SettingDivider()
            SettingToggleRow(
                symbol: "eye.trianglebadge.exclamationmark", tint: .indigo,
                title: "Anti-spoof liveness verification",
                subtitle: "Checks live micro-motion, head parallax, and eye landmarks to block photo/screen spoofing",
                isOn: $settings.faceScanLivenessEnabled
            )
            SettingDivider()
            SettingToggleRow(
                symbol: "exclamationmark.lock.fill", tint: .red,
                title: "Auto-lock Mac on unauthorized face",
                subtitle: engine.isEnrolled
                    ? "Immediately locks your MacBook screen if an unrecognized face wakes or unlocks it"
                    : "Enroll your face above first so KramaIsland knows your biometric owner identity",
                isOn: $settings.faceScanLockOnIntruder
            )
            SettingDivider()
            SettingToggleRow(
                symbol: "person.2.fill", tint: .orange,
                title: "Shoulder-surfer alert (multiple faces)",
                subtitle: "Warns in the Dynamic Island and keeps private content hidden when 2+ faces are detected",
                isOn: $settings.faceScanShoulderAlert
            )
            SettingDivider()
            SettingToggleRow(
                symbol: "touchid", tint: .pink,
                title: "Touch ID / Password fallback",
                subtitle: "Offers native macOS Touch ID or password unlock via LocalAuthentication in dark rooms",
                isOn: $settings.faceScanTouchIDFallback
            )
            SettingDivider()
            SettingRow(
                symbol: "slider.horizontal.3", tint: .blue,
                title: "Biometric match security level",
                subtitle: engine.isEnrolled
                    ? "Higher security tightens both neural feature-print and craniofacial geometry tolerances"
                    : "Enroll your face above to activate dual neural + geometric owner matching"
            ) {
                Picker("", selection: $settings.faceScanStrictness) {
                    ForEach(FaceMatchStrictness.allCases) { mode in
                        Text(mode.title).tag(mode.rawValue)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(width: 204)
                .disabled(!engine.isEnrolled)
            }
        }
    }

    // MARK: - Privacy Shield & Away Auto-Lock

    private var privacyShieldSection: some View {
        SettingSection("Privacy Shield & Away Auto-Lock") {
            SettingRow(
                symbol: "rectangle.inset.filled.and.person.filled", tint: .green,
                title: "MacBook Privacy Shield",
                subtitle: "Covers all displays with a frosted security overlay until unlocked by Face Scan or Touch ID"
            ) {
                Button("Activate Shield") {
                    engine.activatePrivacyShield()
                }
                .controlSize(.small)
                .onHover { MouseSoundController.shared.setPreviewHover($0) }
                .help("Test the full-screen frosted Privacy Shield (unlocks with Face Scan or Touch ID)")
            }
            SettingDivider()
            SettingRow(
                symbol: "lock.shield.fill", tint: .teal,
                title: "Face-lock private Shade content",
                subtitle: "Hides Clipboard history and Notifications in Shade until verified by Face Scan or Touch ID"
            ) {
                HStack(spacing: 8) {
                    if settings.faceScanPrivacyLock, engine.isPrivacyUnlocked {
                        Button("Lock Now") { engine.lockPrivacyNow() }
                            .controlSize(.small)
                    }
                    Toggle("", isOn: $settings.faceScanPrivacyLock)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                }
            }
            SettingDivider()
            SettingToggleRow(
                symbol: "figure.walk.departure", tint: .orange,
                title: "Away Auto-Lock (Presence Guard)",
                subtitle: "Locks your MacBook if you step away — only pulses camera after 15 s of keyboard/mouse idle",
                isOn: $settings.faceScanAwayAutoLock
            )
            if settings.faceScanAwayAutoLock {
                SettingDivider()
                SettingRow(
                    symbol: "timer", tint: .orange,
                    title: "Lock after stepping away for",
                    subtitle: "Displays a 3-second cancelable Dynamic Island countdown before locking"
                ) {
                    Picker("", selection: $settings.faceScanAwayDelay) {
                        Text("30 seconds").tag(30.0)
                        Text("1 minute").tag(60.0)
                        Text("2 minutes").tag(120.0)
                        Text("5 minutes").tag(300.0)
                    }
                    .labelsHidden()
                    .frame(width: 120)
                }
            }
            SettingDivider()
            SettingToggleRow(
                symbol: "speaker.wave.2.fill", tint: .blue,
                title: "Security chime & haptics",
                subtitle: "Plays studio biometric verification chimes and Force Touch haptic confirmation",
                isOn: $settings.faceScanSoundEnabled
            )
        }
    }

    // MARK: - On-Device Security Activity Log

    private var auditLogSection: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text("SECURITY ACTIVITY LOG")
                    .font(.system(size: 10.5, weight: .semibold))
                    .tracking(0.6)
                    .foregroundStyle(.secondary)
                Spacer()
                if !engine.auditLog.isEmpty {
                    Button("Clear") { engine.clearAuditLog() }
                        .font(.system(size: 10.5, weight: .medium))
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 4)

            VStack(spacing: 0) {
                if engine.auditLog.isEmpty {
                    HStack(spacing: 10) {
                        Image(systemName: "checkmark.shield")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(.secondary)
                        Text("No security events yet. Click Test Security Scan above to verify your MacBook.")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                        Spacer()
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                } else {
                    ForEach(Array(engine.auditLog.prefix(6).enumerated()), id: \.element.id) { idx, item in
                        if idx > 0 { Divider().padding(.leading, 44) }
                        auditRow(item)
                    }
                }
            }
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
            )
        }
    }

    private func auditRow(_ item: FaceSecurityEvent) -> some View {
        let (symbol, tint): (String, Color) = {
            switch item.outcome {
            case .verified:       return ("checkmark.circle.fill", .green)
            case .touchID:        return ("touchid", .cyan)
            case .denied:         return ("xmark.circle.fill", .red)
            case .intruderLocked: return ("lock.fill", .red)
            case .shoulderAlert:  return ("person.2.fill", .orange)
            case .awayLocked:     return ("figure.walk.departure", .orange)
            }
        }()

        return HStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 24, height: 24)
                .background(tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            VStack(alignment: .leading, spacing: 1) {
                Text(item.detail)
                    .font(.system(size: 12, weight: .medium))
                    .lineLimit(1)
                Text(item.reason)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            Text(item.date, format: .dateTime.month(.abbreviated).day().hour().minute())
                .font(.system(size: 10.5, weight: .medium, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8.5)
    }
}

/// Live mirrored circular camera view shown strictly during active Settings enrollment.
private struct EnrollmentCameraPreview: NSViewRepresentable {
    let session: AVCaptureSession

    func makeNSView(context: Context) -> PreviewHost {
        let v = PreviewHost()
        v.attach(session: session)
        return v
    }

    func updateNSView(_ nsView: PreviewHost, context: Context) {
        nsView.attach(session: session)
    }

    final class PreviewHost: NSView {
        private var previewLayer: AVCaptureVideoPreviewLayer?

        override init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
            wantsLayer = true
            layer?.backgroundColor = NSColor.black.cgColor
        }

        required init?(coder: NSCoder) { fatalError() }

        func attach(session: AVCaptureSession) {
            if previewLayer?.session === session { return }
            previewLayer?.removeFromSuperlayer()
            let p = AVCaptureVideoPreviewLayer(session: session)
            p.videoGravity = .resizeAspectFill
            p.frame = bounds
            if let c = p.connection, c.isVideoMirroringSupported {
                c.automaticallyAdjustsVideoMirroring = false
                c.isVideoMirrored = true
            }
            layer?.addSublayer(p)
            previewLayer = p
        }

        override func layout() {
            super.layout()
            previewLayer?.frame = bounds
        }
    }
}
