import AVFoundation
import SwiftUI

/// Settings ▸ Face Scan — Clean macOS Biometric Security Studio:
/// Owner Face profile card + Apple Face ID 360° live head-control setup stage,
/// organized into Unlock & Wake, Protection & Privacy, and Recent Activity.
struct FaceScanSettingsView: View {
    @ObservedObject private var settings = AppSettings.shared
    @ObservedObject private var engine = FaceScanEngine.shared

    private let emerald = Color(red: 0.19, green: 0.82, blue: 0.35)
    private let sky = Color(red: 0.32, green: 0.82, blue: 1.0)

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            heroProfileCard
            unlockWakeSection
            protectionSection
            recentActivitySection
        }
        .animation(.spring(response: 0.32, dampingFraction: 0.86), value: engine.isEnrolling)
        .onDisappear {
            if engine.isEnrolling { engine.cancelEnrollment() }
            MouseSoundController.shared.clearPreviewHover()
        }
        .onChange(of: settings.faceScanEnabled) { _ in engine.syncAwayGuard() }
        .onChange(of: settings.faceScanAwayAutoLock) { _ in engine.syncAwayGuard() }
        .onChange(of: settings.faceScanAwayDelay) { _ in engine.syncAwayGuard() }
    }

    // MARK: - Hero Owner Profile & Live Setup Stage

    private var heroProfileCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            if engine.isEnrolling {
                liveEnrollmentStage
                    .transition(.opacity.combined(with: .scale(scale: 0.985)))
            } else {
                ownerSummaryCard
                    .transition(.opacity)
            }
        }
        .padding(18)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(
                    engine.isEnrolling ? emerald.opacity(0.28) : Color.primary.opacity(0.08),
                    lineWidth: 1
                )
        )
    }

    /// Password-gated binding so disabling Face Scan or critical lock protections while a face is
    /// enrolled requires verifying the MacBook login password first.
    private func protectedToggleBinding(
        for keyPath: ReferenceWritableKeyPath<AppSettings, Bool>,
        disableReason: String,
        requireWhenEnrolledOnly: Bool = true
    ) -> Binding<Bool> {
        Binding(
            get: { settings[keyPath: keyPath] },
            set: { nextValue in
                let currentlyOn = settings[keyPath: keyPath]
                guard currentlyOn != nextValue else { return }
                let needsAuth = !nextValue && (!requireWhenEnrolledOnly || engine.isEnrolled)
                if needsAuth {
                    engine.verifyMacBookPassword(reason: disableReason) { ok, _ in
                        guard ok else { return }
                        settings[keyPath: keyPath] = false
                    }
                } else {
                    settings[keyPath: keyPath] = nextValue
                }
            }
        )
    }

    private var ownerSummaryCard: some View {
        HStack(alignment: .center, spacing: 18) {
            ownerDialEmblem

            VStack(alignment: .leading, spacing: 7) {
                HStack(alignment: .center, spacing: 10) {
                    Text("Face Scan")
                        .font(.system(size: 15, weight: .semibold))

                    HStack(spacing: 5) {
                        Circle()
                            .fill(statusDotColor)
                            .frame(width: 6, height: 6)
                        Text(statusSummaryLabel)
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(statusTextColor)
                    }

                    Spacer(minLength: 8)

                    Toggle(
                        "",
                        isOn: protectedToggleBinding(
                            for: \.faceScanEnabled,
                            disableReason: "turn off MacBook Face Scan protection"
                        )
                    )
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .disabled(engine.isAuthenticatingPassword)
                }

                Text(ownerCaptionText)
                    .font(.system(size: 12))
                    .foregroundStyle(ownerCaptionColor)
                    .lineSpacing(1.5)
                    .fixedSize(horizontal: false, vertical: true)

                if !engine.passwordAuthNotice.isEmpty {
                    HStack(spacing: 5) {
                        Image(systemName: "lock.fill")
                            .font(.system(size: 10, weight: .semibold))
                        Text(engine.passwordAuthNotice)
                            .font(.system(size: 11, weight: .medium))
                    }
                    .foregroundStyle(.orange)
                    .transition(.opacity)
                }

                HStack(spacing: 8) {
                    Button {
                        engine.startEnrollmentWithPasswordVerification()
                    } label: {
                        HStack(spacing: 6) {
                            if engine.isAuthenticatingPassword {
                                ProgressView()
                                    .controlSize(.mini)
                                Text("Verifying Password…")
                            } else {
                                Image(systemName: "lock.fill")
                                    .font(.system(size: 10.5, weight: .semibold))
                                Text(engine.isEnrolled ? "Update Face" : "Set Up Face Scan")
                            }
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.regular)
                    .disabled(engine.isAuthenticatingPassword)
                    .onHover { MouseSoundController.shared.setPreviewHover($0) }
                    .help("Verifies your MacBook password before starting Face Scan setup")

                    Button("Test Scan") {
                        engine.startScan(reason: .manual)
                    }
                    .controlSize(.regular)
                    .disabled(engine.isAuthenticatingPassword)
                    .onHover { MouseSoundController.shared.setPreviewHover($0) }
                    .help("Run a live Face Scan under your notch")

                    if engine.cameraPermissionDenied {
                        Button("Camera Settings…") {
                            PrivacyPane.open(PrivacyPane.camera)
                        }
                        .controlSize(.regular)
                        .tint(.orange)
                    }

                    Spacer(minLength: 4)

                    if engine.isEnrolled {
                        Button("Reset") {
                            engine.resetEnrolledFaceWithPasswordVerification()
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                        .disabled(engine.isAuthenticatingPassword)
                        .help("Verify MacBook password to erase enrolled biometrics from Keychain")
                    }
                }
                .padding(.top, 4)
            }
        }
    }

    private var statusDotColor: Color {
        if !settings.faceScanEnabled { return Color.secondary.opacity(0.45) }
        if engine.cameraPermissionDenied { return .orange }
        return engine.isEnrolled ? emerald : .orange
    }

    private var statusTextColor: Color {
        if !settings.faceScanEnabled { return .secondary }
        if engine.cameraPermissionDenied { return .orange }
        return engine.isEnrolled ? emerald : .secondary
    }

    private var statusSummaryLabel: String {
        if !settings.faceScanEnabled { return "Off" }
        if engine.cameraPermissionDenied { return "Camera Required" }
        if engine.isEnrolled { return "Active" }
        return "Not Set Up"
    }

    private var ownerCaptionText: String {
        if !engine.enrollStatusText.isEmpty {
            return engine.enrollStatusText
        }
        if engine.isEnrolled {
            let store = engine.storedInKeychain ? "Keychain encrypted" : "On-device"
            return "\(engine.ownerDisplayName) · \(engine.enrolledSampleCount) angles · \(store) · MacBook password protected"
        }
        return "Verify your MacBook password to enroll \(engine.ownerDisplayName) for sleep, lid-open, and wake Face Scan."
    }

    private var ownerCaptionColor: Color {
        if engine.cameraPermissionDenied { return .orange }
        if !engine.enrollStatusText.isEmpty, engine.isEnrolled { return emerald }
        return .secondary
    }

    private var ownerDialEmblem: some View {
        let activeTicks = engine.isEnrolled ? 48 : 0
        let iconTint = !settings.faceScanEnabled
            ? Color.white.opacity(0.35)
            : (engine.isEnrolled ? emerald : sky)

        return ZStack {
            Circle()
                .fill(
                    RadialGradient(
                        colors: [Color(white: 0.14), Color(white: 0.04)],
                        center: .center,
                        startRadius: 4,
                        endRadius: 40
                    )
                )
                .frame(width: 74, height: 74)
                .overlay(
                    Circle().strokeBorder(Color.white.opacity(0.08), lineWidth: 0.75)
                )

            Image(systemName: "faceid")
                .font(.system(size: 30, weight: .light))
                .foregroundStyle(iconTint)

            Canvas { ctx, size in
                let c = CGPoint(x: size.width / 2, y: size.height / 2)
                let count = 48
                for i in 0..<count {
                    let a = (Double(i) / Double(count)) * 2.0 * .pi - .pi / 2
                    let lit = settings.faceScanEnabled && i < activeTicks
                    let r0: CGFloat = 40.5
                    let r1: CGFloat = lit ? 45.5 : 44.0
                    var p = Path()
                    p.move(to: CGPoint(x: c.x + CGFloat(cos(a)) * r0, y: c.y + CGFloat(sin(a)) * r0))
                    p.addLine(to: CGPoint(x: c.x + CGFloat(cos(a)) * r1, y: c.y + CGFloat(sin(a)) * r1))
                    ctx.stroke(
                        p,
                        with: .color(lit ? emerald.opacity(0.92) : Color.primary.opacity(0.14)),
                        style: StrokeStyle(lineWidth: lit ? 1.8 : 1.15, lineCap: .round)
                    )
                }
            }
            .frame(width: 94, height: 94)
        }
        .frame(width: 94, height: 94)
    }

    /// Clean Apple Face ID-inspired 360° head-control camera setup stage.
    private var liveEnrollmentStage: some View {
        let doneCount = engine.enrollCompletedSectors.filter { $0 }.count
        let previewSize: CGFloat = 192
        let dialSize: CGFloat = 238

        return VStack(spacing: 16) {
            HStack(alignment: .center, spacing: 8) {
                Text("Set Up Face Scan")
                    .font(.system(size: 14, weight: .semibold))
                if !engine.activeCameraName.isEmpty {
                    Text("·  \(engine.activeCameraName)")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                Button("Cancel") {
                    engine.cancelEnrollment()
                }
                .controlSize(.small)
            }

            ZStack {
                Circle()
                    .fill(Color.black)
                    .frame(width: previewSize, height: previewSize)

                if let session = engine.enrollPreviewSession {
                    EnrollmentCameraPreview(session: session)
                        .frame(width: previewSize, height: previewSize)
                        .clipShape(Circle())
                } else {
                    VStack(spacing: 8) {
                        ProgressView()
                            .controlSize(.small)
                        Text("Starting camera…")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.white.opacity(0.65))
                    }
                    .frame(width: previewSize, height: previewSize)
                }

                // Minimalist hairline face tracking corners inside the mirrored circle
                Canvas { ctx, size in
                    if let box = engine.enrollFaceBox {
                        let rect = CGRect(
                            x: box.minX * size.width,
                            y: box.minY * size.height,
                            width: box.width * size.width,
                            height: box.height * size.height
                        )
                        let strokeTint = engine.enrollFaceLocked ? Color.white.opacity(0.82) : Color.orange.opacity(0.85)
                        let cornerLen = max(9, min(16, min(rect.width, rect.height) * 0.22))
                        let cr: CGFloat = 5.0

                        var brackets = Path()
                        brackets.move(to: CGPoint(x: rect.minX, y: rect.minY + cornerLen))
                        brackets.addLine(to: CGPoint(x: rect.minX, y: rect.minY + cr))
                        brackets.addQuadCurve(to: CGPoint(x: rect.minX + cr, y: rect.minY), control: CGPoint(x: rect.minX, y: rect.minY))
                        brackets.addLine(to: CGPoint(x: rect.minX + cornerLen, y: rect.minY))

                        brackets.move(to: CGPoint(x: rect.maxX - cornerLen, y: rect.minY))
                        brackets.addLine(to: CGPoint(x: rect.maxX - cr, y: rect.minY))
                        brackets.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.minY + cr), control: CGPoint(x: rect.maxX, y: rect.minY))
                        brackets.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + cornerLen))

                        brackets.move(to: CGPoint(x: rect.maxX, y: rect.maxY - cornerLen))
                        brackets.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - cr))
                        brackets.addQuadCurve(to: CGPoint(x: rect.maxX - cr, y: rect.maxY), control: CGPoint(x: rect.maxX, y: rect.maxY))
                        brackets.addLine(to: CGPoint(x: rect.maxX - cornerLen, y: rect.maxY))

                        brackets.move(to: CGPoint(x: rect.minX + cornerLen, y: rect.maxY))
                        brackets.addLine(to: CGPoint(x: rect.minX + cr, y: rect.maxY))
                        brackets.addQuadCurve(to: CGPoint(x: rect.minX, y: rect.maxY - cr), control: CGPoint(x: rect.minX, y: rect.maxY))
                        brackets.addLine(to: CGPoint(x: rect.minX, y: rect.maxY - cornerLen))

                        ctx.stroke(
                            brackets,
                            with: .color(strokeTint),
                            style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round)
                        )
                    }
                }
                .frame(width: previewSize, height: previewSize)
                .clipShape(Circle())
                .allowsHitTesting(false)

                Circle()
                    .strokeBorder(
                        engine.enrollFaceLocked ? emerald.opacity(0.65) : Color.white.opacity(0.18),
                        lineWidth: 1.25
                    )
                    .frame(width: previewSize, height: previewSize)
                    .animation(.easeOut(duration: 0.14), value: engine.enrollFaceLocked)

                // 64-tick Spatial 360° Apple Face ID Head-Control Ring
                Canvas { ctx, size in
                    let c = CGPoint(x: size.width / 2, y: size.height / 2)
                    let tickCount = 64
                    let sectors = engine.enrollCompletedSectors
                    let activeSec = engine.enrollActiveSector
                    let suggestedSec = engine.enrollSuggestedSector

                    for i in 0..<tickCount {
                        let a = (Double(i) / Double(tickCount)) * 2.0 * .pi - .pi / 2
                        let sector = ((i + 4) / 8) % 8
                        let isDone = sector < sectors.count && sectors[sector]
                        let isActive = (activeSec == sector)
                        let isSuggested = (!isDone && suggestedSec == sector)

                        let r0: CGFloat = 102.5
                        let r1: CGFloat = isDone ? 115.5 : (isActive ? 114.5 : (isSuggested ? 112.0 : 109.5))
                        let color: Color = isDone
                            ? emerald
                            : (isActive ? sky : (isSuggested ? sky.opacity(0.75) : Color.primary.opacity(0.15)))
                        let width: CGFloat = isDone ? 2.4 : (isActive ? 2.2 : (isSuggested ? 1.8 : 1.25))

                        var p = Path()
                        p.move(to: CGPoint(x: c.x + CGFloat(cos(a)) * r0, y: c.y + CGFloat(sin(a)) * r0))
                        p.addLine(to: CGPoint(x: c.x + CGFloat(cos(a)) * r1, y: c.y + CGFloat(sin(a)) * r1))
                        ctx.stroke(p, with: .color(color), style: StrokeStyle(lineWidth: width, lineCap: .round))
                    }

                    // Soft head-direction beacon along the ring rim
                    if engine.enrollCenterCaptured {
                        let hv = engine.enrollHeadVector
                        let mag = hypot(hv.x, hv.y)
                        if mag > 0.14 {
                            let angle = atan2(Double(hv.y), Double(hv.x))
                            let clampedR: CGFloat = 102.5 + min(1.0, mag) * 13.0
                            let pt = CGPoint(
                                x: c.x + CGFloat(cos(angle)) * clampedR,
                                y: c.y + CGFloat(sin(angle)) * clampedR
                            )
                            ctx.fill(
                                Path(ellipseIn: CGRect(x: pt.x - 6, y: pt.y - 6, width: 12, height: 12)),
                                with: .color(sky.opacity(0.28))
                            )
                            ctx.fill(
                                Path(ellipseIn: CGRect(x: pt.x - 3, y: pt.y - 3, width: 6, height: 6)),
                                with: .color(.white)
                            )
                        }
                    }
                }
                .frame(width: dialSize, height: dialSize)
                .allowsHitTesting(false)
            }
            .frame(width: dialSize, height: dialSize)

            VStack(spacing: 4) {
                Text(engine.enrollStatusText.isEmpty ? "Position your face in the frame" : engine.enrollStatusText)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.center)

                Text("\(doneCount) of 8 angles captured · Encrypted in macOS Keychain")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 6)
    }

    // MARK: - Section 1: Unlock & Wake

    private var unlockWakeSection: some View {
        SettingSection("Unlock & Wake") {
            SettingRow(
                symbol: "laptopcomputer", tint: .indigo,
                title: "Face-unlock on sleep, wake & lid open",
                subtitle: "Shields displays on sleep or lid close and unlocks hands-free with Face Scan when opened"
            ) {
                HStack(spacing: 8) {
                    Button("Lock Screen…") {
                        PrivacyPane.open(PrivacyPane.lockScreen)
                    }
                    .controlSize(.small)
                    .help("Set macOS password delay to 1 min+ for hands-free Face Scan right when you open your lid")
                    Toggle(
                        "",
                        isOn: protectedToggleBinding(
                            for: \.faceScanShieldOnSleep,
                            disableReason: "turn off Sleep & Lid-Open Face Scan"
                        )
                    )
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .disabled(engine.isAuthenticatingPassword)
                }
            }
            if settings.faceScanShieldOnSleep {
                HStack(alignment: .top, spacing: 7) {
                    Image(systemName: "info.circle")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .padding(.top, 1.5)
                    Text("macOS does not allow third-party apps to draw or scan on Apple’s native Password/Touch ID Lock Screen. To unlock with KramaIsland Face Scan on every sleep or lid open, click Lock Screen… and set \"Require password after screen saver begins or display is turned off\" to 1 hour or Never (KramaIsland will still lock macOS natively after 3 unrecognized face attempts).")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineSpacing(1.5)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 4)
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 10)
            }
            SettingDivider()
            SettingToggleRow(
                symbol: "lock.open.fill", tint: .blue,
                title: "Verify after macOS unlock",
                subtitle: "Runs Face Scan immediately after waking or unlocking the macOS Lock Screen",
                isOn: $settings.faceScanOnWake
            )
            SettingDivider()
            SettingToggleRow(
                symbol: "touchid", tint: .pink,
                title: "Touch ID & MacBook password fallback",
                subtitle: "Offers Touch ID or MacBook password after 3 failed Face Scan attempts",
                isOn: $settings.faceScanTouchIDFallback
            )
        }
    }

    // MARK: - Section 2: Protection & Privacy

    private var protectionSection: some View {
        SettingSection("Protection & Privacy") {
            SettingToggleRow(
                symbol: "figure.walk.departure", tint: .orange,
                title: "Away Auto-Lock",
                subtitle: "Locks automatically when you step away with zero camera use while typing",
                isOn: $settings.faceScanAwayAutoLock
            )
            if settings.faceScanAwayAutoLock {
                SettingDivider()
                SettingRow(
                    symbol: "timer", tint: .secondary,
                    title: "Lock delay",
                    subtitle: "Shows a 3-second cancelable countdown in the island before locking"
                ) {
                    Picker("", selection: $settings.faceScanAwayDelay) {
                        Text("15 seconds").tag(15.0)
                        Text("30 seconds").tag(30.0)
                        Text("1 minute").tag(60.0)
                        Text("2 minutes").tag(120.0)
                        Text("5 minutes").tag(300.0)
                    }
                    .labelsHidden()
                    .frame(width: 118)
                }
                SettingDivider()
                SettingRow(
                    symbol: "lock.shield", tint: .secondary,
                    title: "Lock action",
                    subtitle: settings.faceScanAwayLockMode == "shield"
                        ? "Uses Privacy Shield so Face Scan unlocks hands-free when you return"
                        : "Locks macOS natively requiring Touch ID or password"
                ) {
                    Picker("", selection: $settings.faceScanAwayLockMode) {
                        Text("Privacy Shield").tag("shield")
                        Text("macOS Lock").tag("system")
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(width: 196)
                }
            }
            SettingDivider()
            SettingRow(
                symbol: "lock.shield.fill", tint: emerald,
                title: "MacBook Privacy Shield (⌃⌥L)",
                subtitle: "Press ⌃⌥L anytime to lock all displays with Dynamic Island + Face Scan or Touch ID"
            ) {
                Button("Lock Now") {
                    engine.activatePrivacyShield()
                }
                .controlSize(.small)
                .onHover { MouseSoundController.shared.setPreviewHover($0) }
            }
            SettingDivider()
            SettingRow(
                symbol: "eye.slash.fill", tint: .teal,
                title: "Protect private Shade content",
                subtitle: "Hides Clipboard and Notifications until verified"
            ) {
                HStack(spacing: 8) {
                    if settings.faceScanPrivacyLock, engine.isPrivacyUnlocked {
                        Button("Lock") { engine.lockPrivacyNow() }
                            .controlSize(.small)
                    }
                    Toggle(
                        "",
                        isOn: protectedToggleBinding(
                            for: \.faceScanPrivacyLock,
                            disableReason: "turn off Shade privacy protection"
                        )
                    )
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .disabled(engine.isAuthenticatingPassword)
                }
            }
            SettingDivider()
            SettingToggleRow(
                symbol: "exclamationmark.shield.fill", tint: .red,
                title: "Auto-lock on unrecognized face",
                subtitle: engine.isEnrolled
                    ? "Locks macOS after 3 failed attempts if an unauthorized person tries to unlock"
                    : "Set up Face Scan above to enable owner matching",
                isOn: protectedToggleBinding(
                    for: \.faceScanLockOnIntruder,
                    disableReason: "turn off Intruder Auto-Lock"
                )
            )
            SettingDivider()
            SettingToggleRow(
                symbol: "checkmark.shield.fill", tint: .indigo,
                title: "Anti-spoof liveness",
                subtitle: "Checks live 3D micro-motion to block photos and screens",
                isOn: $settings.faceScanLivenessEnabled
            )
            SettingDivider()
            SettingToggleRow(
                symbol: "person.2.fill", tint: .orange,
                title: "Shoulder-surfer alert",
                subtitle: "Alerts in the island when multiple faces are in view",
                isOn: $settings.faceScanShoulderAlert
            )
            SettingDivider()
            SettingRow(
                symbol: "slider.horizontal.3", tint: .blue,
                title: "Match strictness",
                subtitle: "Controls biometric neural and geometric tolerance"
            ) {
                Picker("", selection: $settings.faceScanStrictness) {
                    ForEach(FaceMatchStrictness.allCases) { mode in
                        Text(mode.title).tag(mode.rawValue)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(width: 196)
                .disabled(!engine.isEnrolled)
            }
            SettingDivider()
            SettingToggleRow(
                symbol: "speaker.wave.2.fill", tint: .blue,
                title: "Sound & haptics",
                subtitle: "Subtle confirmation chime and haptic feedback on verification",
                isOn: $settings.faceScanSoundEnabled
            )
        }
    }

    // MARK: - Section 3: Recent Activity

    private var recentActivitySection: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text("RECENT ACTIVITY")
                    .font(.system(size: 10.5, weight: .semibold))
                    .tracking(0.6)
                    .foregroundStyle(.secondary)
                Spacer()
                if !engine.auditLog.isEmpty {
                    Button("Clear") { engine.clearAuditLog() }
                        .font(.system(size: 11, weight: .medium))
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 4)

            VStack(spacing: 0) {
                if engine.auditLog.isEmpty {
                    HStack(spacing: 10) {
                        Image(systemName: "checkmark.shield")
                            .font(.system(size: 13))
                            .foregroundStyle(.tertiary)
                        Text("No verification events yet.")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                        Spacer()
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 13)
                } else {
                    ForEach(Array(engine.auditLog.prefix(5).enumerated()), id: \.element.id) { idx, item in
                        if idx > 0 { Divider().padding(.leading, 32) }
                        activityRow(item)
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

    private func activityRow(_ item: FaceSecurityEvent) -> some View {
        let dotColor: Color = {
            switch item.outcome {
            case .verified:       return emerald
            case .touchID:        return .blue
            case .denied:         return .red
            case .intruderLocked: return .red
            case .shoulderAlert:  return .orange
            case .awayLocked:     return .orange
            }
        }()

        return HStack(spacing: 10) {
            Circle()
                .fill(dotColor)
                .frame(width: 7, height: 7)
            Text(item.detail)
                .font(.system(size: 12, weight: .medium))
                .lineLimit(1)
            Text("· \(item.reason)")
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Spacer(minLength: 8)
            Text(item.date, format: .dateTime.month(.abbreviated).day().hour().minute())
                .font(.system(size: 11, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9.5)
    }
}

/// Live mirrored circular MacBook camera view shown strictly during active Owner Face setup.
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

    static func dismantleNSView(_ nsView: PreviewHost, coordinator: ()) {
        nsView.detach()
    }

    final class PreviewHost: NSView {
        private var previewLayer: AVCaptureVideoPreviewLayer?
        private var startObserver: NSObjectProtocol?

        override init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
            wantsLayer = true
            layer?.backgroundColor = NSColor.black.cgColor
            layer?.masksToBounds = true
        }

        required init?(coder: NSCoder) { fatalError() }

        deinit { detach() }

        func attach(session: AVCaptureSession) {
            if previewLayer?.session === session {
                syncLayerGeometry()
                applyMirroring()
                return
            }
            detach()
            wantsLayer = true
            let p = AVCaptureVideoPreviewLayer(session: session)
            p.videoGravity = .resizeAspectFill
            p.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
            p.frame = bounds
            layer?.addSublayer(p)
            previewLayer = p
            applyMirroring()
            syncLayerGeometry()

            startObserver = NotificationCenter.default.addObserver(
                forName: .AVCaptureSessionDidStartRunning,
                object: session,
                queue: .main
            ) { [weak self] _ in
                self?.syncLayerGeometry()
                self?.applyMirroring()
            }
        }

        func detach() {
            if let obs = startObserver {
                NotificationCenter.default.removeObserver(obs)
                startObserver = nil
            }
            previewLayer?.session = nil
            previewLayer?.removeFromSuperlayer()
            previewLayer = nil
        }

        private func applyMirroring() {
            guard let conn = previewLayer?.connection, conn.isVideoMirroringSupported else { return }
            conn.automaticallyAdjustsVideoMirroring = false
            conn.isVideoMirrored = true
        }

        private func syncLayerGeometry() {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            previewLayer?.frame = bounds
            layer?.masksToBounds = true
            layer?.cornerRadius = min(bounds.width, bounds.height) * 0.5
            CATransaction.commit()
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            syncLayerGeometry()
            applyMirroring()
        }

        override func setFrameSize(_ newSize: NSSize) {
            super.setFrameSize(newSize)
            syncLayerGeometry()
        }

        override func layout() {
            super.layout()
            syncLayerGeometry()
            applyMirroring()
        }
    }
}
