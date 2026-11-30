import AppKit
import SwiftUI

/// Studio-grade Settings pane for KramaIsland's Left & Right Mouse Click Sound engine.
struct MouseSoundSettingsView: View {
    @ObservedObject private var settings = AppSettings.shared
    @ObservedObject private var controller = MouseSoundController.shared

    @State private var leftPulse = false
    @State private var rightPulse = false
    @State private var leftPulseWork: DispatchWorkItem?
    @State private var rightPulseWork: DispatchWorkItem?

    private var leftTone: MouseClickTone {
        MouseClickTone.resolve(settings.mouseLeftTone, fallback: .pebbleLeft)
    }

    private var rightTone: MouseClickTone {
        MouseClickTone.resolve(settings.mouseRightTone, fallback: .pebbleRight)
    }

    private var activePreset: MouseSoundPreset? {
        MouseSoundPreset.matching(left: leftTone, right: rightTone)
    }

    private var isQuietMuted: Bool {
        settings.mouseSoundEnabled
            && settings.mouseSoundMuteWhenQuiet
            && (IslandState.shared?.isQuiet == true)
    }

    private var pitchLabel: String {
        let p = settings.mouseSoundPitch
        if abs(p) < 0.25 { return "Natural" }
        let formatted = String(format: "%+.1f", p).replacingOccurrences(of: ".0", with: "")
        return p > 0 ? "Crisp \(formatted)" : "Warm \(formatted)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            heroStudioCard
            profilesSection
            buttonsSection
            soundControlSection
        }
        .onAppear {
            controller.isStudioVisible = true
            controller.syncWithSettings()
        }
        .onDisappear {
            controller.isStudioVisible = false
            controller.clearPreviewHover()
            leftPulseWork?.cancel()
            rightPulseWork?.cancel()
        }
        .onChange(of: controller.lastClickNonce) { _ in
            guard let side = controller.lastClickSide else { return }
            triggerVisualPulse(side)
        }
        .onChange(of: settings.mouseSoundEnabled) { _ in controller.syncWithSettings() }
        .onChange(of: settings.mouseReleaseSoundEnabled) { _ in controller.syncWithSettings() }
    }

    // MARK: - Interactive Mouse Studio Hero Card

    private var heroStudioCard: some View {
        HStack(spacing: 18) {
            InteractiveMousePad(
                enabled: settings.mouseSoundEnabled,
                leftEnabled: settings.mouseLeftSoundEnabled,
                rightEnabled: settings.mouseRightSoundEnabled,
                leftActive: leftPulse,
                rightActive: rightPulse,
                onTestLeft: { controller.preview(side: .left) },
                onTestRight: { controller.preview(side: .right) }
            )
            .onHover { controller.setPreviewHover($0) }

            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .center, spacing: 8) {
                    Text("Mouse Click Sounds")
                        .font(.system(size: 14, weight: .bold))
                    statusPill
                    Spacer(minLength: 6)
                    Toggle("", isOn: $settings.mouseSoundEnabled)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                }

                Text("Studio-synthesized 48 kHz acoustic feedback with distinct Left and Right click tones across macOS. Click either side of the mouse or test below.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: 8) {
                    quickTestButton(
                        side: .left,
                        badge: "L",
                        toneTitle: leftTone.title,
                        tint: .blue,
                        enabled: settings.mouseLeftSoundEnabled,
                        pulsing: leftPulse
                    ) {
                        controller.preview(side: .left)
                    }

                    quickTestButton(
                        side: .right,
                        badge: "R",
                        toneTitle: rightTone.title,
                        tint: .indigo,
                        enabled: settings.mouseRightSoundEnabled,
                        pulsing: rightPulse
                    ) {
                        controller.preview(side: .right)
                    }
                }
            }
        }
        .padding(16)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        )
    }

    @ViewBuilder
    private var statusPill: some View {
        let (label, tint): (String, Color) = {
            if !settings.mouseSoundEnabled { return ("Off", .secondary) }
            if isQuietMuted { return ("Quiet Mode", .orange) }
            if VolumeController.shared.isMuted { return ("System Muted", .orange) }
            return ("Active · 48 kHz", .green)
        }()
        HStack(spacing: 4) {
            Circle().fill(tint).frame(width: 5.5, height: 5.5)
            Text(label)
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(tint)
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 2.5)
        .background(tint.opacity(0.14), in: Capsule())
    }

    private func quickTestButton(
        side: MouseClickSide,
        badge: String,
        toneTitle: String,
        tint: Color,
        enabled: Bool,
        pulsing: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 7) {
                Text(badge)
                    .font(.system(size: 10, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                    .frame(width: 18, height: 18)
                    .background(enabled ? tint : Color.secondary.opacity(0.45), in: Circle())
                VStack(alignment: .leading, spacing: 0.5) {
                    Text(side == .left ? "Left Click" : "Right Click")
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundStyle(.secondary)
                    Text(enabled ? toneTitle : "Muted")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(enabled ? .primary : .secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                Image(systemName: "play.fill")
                    .font(.system(size: 8.5, weight: .bold))
                    .foregroundStyle(pulsing ? tint : .secondary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity)
            .background(
                pulsing ? tint.opacity(0.16) : Color.primary.opacity(0.05),
                in: RoundedRectangle(cornerRadius: 9, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(pulsing ? tint.opacity(0.55) : Color.primary.opacity(0.08), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .onHover { controller.setPreviewHover($0) }
        .help("Preview \(side == .left ? "Left" : "Right") Click sound (\(toneTitle))")
    }

    // MARK: - Studio Sound Profiles (2×2 Grid)

    private var profilesSection: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text("STUDIO SOUND PROFILES")
                    .font(.system(size: 10.5, weight: .semibold))
                    .tracking(0.6)
                    .foregroundStyle(.secondary)
                Spacer()
                if activePreset == nil {
                    Text("Custom Mix")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(Color.accentColor)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Color.accentColor.opacity(0.14), in: Capsule())
                }
            }
            .padding(.horizontal, 4)

            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                ForEach(MouseSoundPreset.allCases) { preset in
                    presetCard(preset)
                }
            }
        }
    }

    private func presetCard(_ preset: MouseSoundPreset) -> some View {
        let selected = activePreset == preset
        let tint: Color = {
            switch preset {
            case .pebble:     return .teal
            case .creamy:     return .purple
            case .raindrop:   return .cyan
            case .velvet:     return .indigo
            case .tactile:    return .blue
            case .mechanical: return Color(red: 0.44, green: 0.48, blue: 0.92)
            case .glass:      return .mint
            case .wood:       return .orange
            }
        }()

        return Button {
            settings.mouseSoundPreset = preset.rawValue
            settings.mouseLeftTone = preset.leftTone.rawValue
            settings.mouseRightTone = preset.rightTone.rawValue
            controller.previewPreset(preset)
        } label: {
            VStack(alignment: .leading, spacing: 5.5) {
                HStack(spacing: 7) {
                    Image(systemName: preset.symbol)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(selected ? .white : tint)
                        .frame(width: 22, height: 22)
                        .background(selected ? tint : tint.opacity(0.15), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    Text(preset.title)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    if let badge = preset.badge {
                        Text(badge)
                            .font(.system(size: 8.5, weight: .semibold))
                            .foregroundStyle(tint)
                            .padding(.horizontal, 5.5)
                            .padding(.vertical, 1.5)
                            .background(tint.opacity(0.13), in: Capsule())
                    }
                    Spacer(minLength: 2)
                    if selected {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(tint)
                    } else {
                        Image(systemName: "speaker.wave.2")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(.tertiary)
                    }
                }

                Text(preset.subtitle)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)

                HStack(spacing: 5) {
                    Text("L: \(preset.leftTone.title)")
                    Text("·").foregroundStyle(.tertiary)
                    Text("R: \(preset.rightTone.title)")
                }
                .font(.system(size: 9.5, weight: .medium, design: .rounded))
                .foregroundStyle(selected ? tint : .secondary)
                .lineLimit(1)
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                selected ? tint.opacity(0.10) : Color(nsColor: .controlBackgroundColor),
                in: RoundedRectangle(cornerRadius: 11, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(selected ? tint.opacity(0.55) : Color.primary.opacity(0.08), lineWidth: selected ? 1.25 : 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { controller.setPreviewHover($0) }
        .help("Select \(preset.title) and preview Left → Right clicks")
    }

    // MARK: - Independent Left & Right Button Controls

    private var buttonsSection: some View {
        SettingSection("Left & Right Buttons") {
            SettingRow(
                symbol: "cursorarrow.click.2", tint: .blue,
                title: "Left click sound",
                subtitle: leftTone.shortDetail
            ) {
                HStack(spacing: 8) {
                    Picker("", selection: Binding(
                        get: { settings.mouseLeftTone },
                        set: { newValue in
                            settings.mouseLeftTone = newValue
                            let tone = MouseClickTone.resolve(newValue, fallback: .pebbleLeft)
                            controller.preview(tone: tone, side: .left)
                        }
                    )) {
                        ForEach(MouseClickTone.allCases) { tone in
                            Text(tone.title).tag(tone.rawValue)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 132)
                    .disabled(!settings.mouseLeftSoundEnabled)

                    Button {
                        controller.preview(side: .left)
                    } label: {
                        Image(systemName: "play.fill")
                            .font(.system(size: 9, weight: .bold))
                            .frame(width: 22, height: 22)
                    }
                    .controlSize(.small)
                    .disabled(!settings.mouseLeftSoundEnabled)
                    .onHover { controller.setPreviewHover($0) }
                    .help("Play Left Click sound")

                    Toggle("", isOn: $settings.mouseLeftSoundEnabled)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                }
            }

            SettingDivider()

            SettingRow(
                symbol: "contextualmenu.and.cursorarrow", tint: .indigo,
                title: "Right click sound",
                subtitle: rightTone.shortDetail
            ) {
                HStack(spacing: 8) {
                    Picker("", selection: Binding(
                        get: { settings.mouseRightTone },
                        set: { newValue in
                            settings.mouseRightTone = newValue
                            let tone = MouseClickTone.resolve(newValue, fallback: .pebbleRight)
                            controller.preview(tone: tone, side: .right)
                        }
                    )) {
                        ForEach(MouseClickTone.allCases) { tone in
                            Text(tone.title).tag(tone.rawValue)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 132)
                    .disabled(!settings.mouseRightSoundEnabled)

                    Button {
                        controller.preview(side: .right)
                    } label: {
                        Image(systemName: "play.fill")
                            .font(.system(size: 9, weight: .bold))
                            .frame(width: 22, height: 22)
                    }
                    .controlSize(.small)
                    .disabled(!settings.mouseRightSoundEnabled)
                    .onHover { controller.setPreviewHover($0) }
                    .help("Play Right Click sound")

                    Toggle("", isOn: $settings.mouseRightSoundEnabled)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                }
            }

            SettingDivider()

            SettingToggleRow(
                symbol: "arrow.up.circle.fill", tint: .teal,
                title: "Subtle release (up-click) tick",
                subtitle: "Adds an ultra-soft spring lift micro-click when releasing the mouse button",
                isOn: $settings.mouseReleaseSoundEnabled
            )
        }
    }

    // MARK: - Sound Control & Acoustic Tuning

    private var soundControlSection: some View {
        SettingSection("Sound Control") {
            SettingRow(
                symbol: "speaker.wave.3.fill", tint: .blue,
                title: "Click volume",
                subtitle: "Master loudness for mouse click tones (follows macOS system output & mute)"
            ) {
                HStack(spacing: 8) {
                    Slider(value: $settings.mouseSoundVolume, in: 0.05...1.0, step: 0.05) { editing in
                        if !editing { controller.preview(side: .left) }
                    }
                    .frame(width: 145)
                    .onHover { controller.setPreviewHover($0) }
                    Text("\(Int((settings.mouseSoundVolume * 100).rounded()))%")
                        .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .frame(width: 42, alignment: .trailing)
                }
            }

            SettingDivider()

            SettingRow(
                symbol: "slider.horizontal.3", tint: .purple,
                title: "Tone warmth & crispness",
                subtitle: "Shift acoustic resonance deeper (Warm) or brighter (Crisp) without distortion"
            ) {
                HStack(spacing: 8) {
                    Slider(value: $settings.mouseSoundPitch, in: -4.0...4.0, step: 0.5) { editing in
                        if !editing { controller.preview(side: .left) }
                    }
                    .frame(width: 130)
                    .onHover { controller.setPreviewHover($0) }
                    Button {
                        settings.mouseSoundPitch = 0.0
                        controller.preview(side: .left)
                    } label: {
                        Text(pitchLabel)
                            .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(abs(settings.mouseSoundPitch) < 0.25 ? Color.secondary : Color.accentColor)
                            .frame(width: 64, alignment: .trailing)
                    }
                    .buttonStyle(.plain)
                    .onHover { controller.setPreviewHover($0) }
                    .help("Click to reset to Natural pitch")
                }
            }

            SettingDivider()

            SettingToggleRow(
                symbol: "sparkles", tint: .cyan,
                title: "Natural acoustic variation",
                subtitle: "Subtle ±2% organic pitch & dynamics nuance so rapid clicks never feel robotic",
                isOn: $settings.mouseSoundNaturalize
            )

            SettingDivider()

            SettingToggleRow(
                symbol: "bell.slash.fill", tint: .pink,
                title: "Silence in Quiet Mode",
                subtitle: "Automatically mutes mouse click sounds while Quiet Mode or macOS Focus is on",
                isOn: $settings.mouseSoundMuteWhenQuiet
            )
        }
    }

    private func triggerVisualPulse(_ side: MouseClickSide) {
        switch side {
        case .left:
            leftPulseWork?.cancel()
            withAnimation(.easeOut(duration: 0.08)) { leftPulse = true }
            let w = DispatchWorkItem {
                withAnimation(.easeOut(duration: 0.24)) { leftPulse = false }
            }
            leftPulseWork = w
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.14, execute: w)
        case .right:
            rightPulseWork?.cancel()
            withAnimation(.easeOut(duration: 0.08)) { rightPulse = true }
            let w = DispatchWorkItem {
                withAnimation(.easeOut(duration: 0.24)) { rightPulse = false }
            }
            rightPulseWork = w
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.14, execute: w)
        }
    }
}

// MARK: - Interactive Vector Mouse Diagram

private struct InteractiveMousePad: View {
    let enabled: Bool
    let leftEnabled: Bool
    let rightEnabled: Bool
    let leftActive: Bool
    let rightActive: Bool
    let onTestLeft: () -> Void
    let onTestRight: () -> Void

    var body: some View {
        ZStack {
            // Subtle concentric acoustic ripple when either button fires
            if leftActive || rightActive {
                Capsule(style: .continuous)
                    .stroke(
                        (leftActive ? Color.blue : Color.indigo).opacity(0.35),
                        lineWidth: 2
                    )
                    .frame(width: 84, height: 118)
                    .transition(.opacity.combined(with: .scale(scale: 0.92)))
            }

            // Sculpted studio mouse body
            ZStack(alignment: .top) {
                Capsule(style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [
                                Color.primary.opacity(0.08),
                                Color.primary.opacity(0.03),
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )

                // Top split Left & Right interactive pads
                HStack(spacing: 1) {
                    Rectangle()
                        .fill(leftActive ? Color.blue.opacity(0.42) : Color.blue.opacity(enabled && leftEnabled ? 0.08 : 0.02))
                        .overlay(alignment: .center) {
                            Text("L")
                                .font(.system(size: 10.5, weight: .bold, design: .rounded))
                                .foregroundStyle(leftActive ? .white : (enabled && leftEnabled ? Color.blue : .secondary.opacity(0.5)))
                                .padding(.top, 10)
                        }
                        .contentShape(Rectangle())
                        .onTapGesture { onTestLeft() }

                    Rectangle()
                        .fill(rightActive ? Color.indigo.opacity(0.42) : Color.indigo.opacity(enabled && rightEnabled ? 0.08 : 0.02))
                        .overlay(alignment: .center) {
                            Text("R")
                                .font(.system(size: 10.5, weight: .bold, design: .rounded))
                                .foregroundStyle(rightActive ? .white : (enabled && rightEnabled ? Color.indigo : .secondary.opacity(0.5)))
                                .padding(.top, 10)
                        }
                        .contentShape(Rectangle())
                        .overlay(RightClickCatcher(onRightClick: onTestRight))
                        .onTapGesture { onTestRight() }
                }
                .frame(height: 50)

                // Hairline center button seam & horizontal divider
                VStack(spacing: 0) {
                    Rectangle()
                        .fill(Color.primary.opacity(0.14))
                        .frame(width: 1, height: 50)
                    Rectangle()
                        .fill(Color.primary.opacity(0.10))
                        .frame(height: 1)
                }

                // Centered precision scroll wheel
                Capsule(style: .continuous)
                    .fill(Color.primary.opacity(0.32))
                    .frame(width: 5, height: 15)
                    .padding(.top, 16)
            }
            .frame(width: 72, height: 106)
            .clipShape(Capsule(style: .continuous))
            .overlay(
                Capsule(style: .continuous)
                    .strokeBorder(
                        leftActive ? Color.blue.opacity(0.65)
                            : rightActive ? Color.indigo.opacity(0.65)
                            : Color.primary.opacity(0.16),
                        lineWidth: (leftActive || rightActive) ? 1.5 : 1
                    )
            )
            .shadow(color: .black.opacity(0.12), radius: 6, y: 3)
        }
        .frame(width: 88, height: 118)
    }
}

/// Captures actual right-clicks directly on the Right Mouse visual pad without popping a context menu.
private struct RightClickCatcher: NSViewRepresentable {
    let onRightClick: () -> Void

    func makeNSView(context: Context) -> CatcherView {
        let view = CatcherView()
        view.onRightClick = onRightClick
        return view
    }

    func updateNSView(_ nsView: CatcherView, context: Context) {
        nsView.onRightClick = onRightClick
    }

    final class CatcherView: NSView {
        var onRightClick: (() -> Void)?
        override func rightMouseDown(with event: NSEvent) {
            onRightClick?()
        }
        override func hitTest(_ point: NSPoint) -> NSView? {
            // Only intercept right-clicks; let left-clicks pass through to SwiftUI's onTapGesture.
            if NSApp.currentEvent?.type == .rightMouseDown || NSApp.currentEvent?.type == .rightMouseUp {
                return super.hitTest(point)
            }
            return nil
        }
    }
}
