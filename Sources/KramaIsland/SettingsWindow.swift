import AppKit
import ApplicationServices
import EventKit
import SwiftUI

extension Notification.Name {
    static let notchHotkeyChanged = Notification.Name("KramaIsland.hotkeyChanged")
    static let notchModulesChanged = Notification.Name("KramaIsland.modulesChanged")
    static let notchRecoverPanels = Notification.Name("KramaIsland.recoverPanels")
}

/// Which Settings pane is showing; shared so the menu bar, the island and the updater can pick one.
final class SettingsRouter: ObservableObject {
    static let shared = SettingsRouter()
    @Published var tab = ProcessInfo.processInfo.environment["KRAMAISLAND_SETTINGS_TAB"] ?? "general"
}

enum BrandIcon {
    /// Loads AppIcon.icns directly from the bundle so Settings, Updates, About, and alerts always
    /// display the latest icon rather than a stale LaunchServices cache.
    static let image: NSImage = {
        if let url = Bundle.main.url(forResource: "AppIcon", withExtension: "icns"),
           let img = NSImage(contentsOf: url) {
            return img
        }
        return NSApp.applicationIconImage
    }()
}

final class SettingsWindowController {
    static let shared = SettingsWindowController()
    private var window: NSWindow?

    func show(tab: String? = nil) {
        if let tab { SettingsRouter.shared.tab = tab }
        if window == nil {
            let w = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 880, height: 660),
                styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                backing: .buffered,
                defer: false
            )
            w.minSize = NSSize(width: 760, height: 560)
            w.title = "KramaIsland Settings"
            w.titleVisibility = .hidden
            w.titlebarAppearsTransparent = true
            w.isMovableByWindowBackground = true
            w.contentView = NSHostingView(rootView: SettingsView())
            w.isReleasedWhenClosed = false
            w.center()
            NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: w, queue: .main) { _ in
                IslandState.shared?.setSizePreview(false)
            }
            window = w
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}

// MARK: - Sidebar model

private enum SettingsPane: String, CaseIterable, Identifiable {
    case general, mouseSound, faceScan, security, modules, visibility, permissions, updates, about

    var id: String { rawValue }

    var sidebarTitle: String {
        switch self {
        case .mouseSound: return "Mouse Sound"
        case .faceScan: return "Face Scan"
        case .security: return "Security"
        case .permissions: return "Privacy"
        default: return title
        }
    }

    var title: String {
        switch self {
        case .general: return "General"
        case .mouseSound: return "Mouse Click Sounds"
        case .faceScan: return "Face Scan"
        case .security: return "Security Guard"
        case .modules: return "Modules"
        case .visibility: return "Visibility"
        case .permissions: return "Privacy & Permissions"
        case .updates: return "Updates"
        case .about: return "About"
        }
    }

    var subtitle: String {
        switch self {
        case .general: return "Island sizing, startup behavior, global shortcut, window tiling, and appearance."
        case .mouseSound: return "Studio-crafted acoustic feedback for left and right clicks with independent tone control."
        case .faceScan: return "On-device face verification, Privacy Shield, and Touch ID or password fallback."
        case .security: return "On-device file threat scanning, persistence guard, remote intrusion monitor, and macOS posture."
        case .modules: return "Live activities, notification capture, volume & battery alerts, and shade widgets."
        case .visibility: return "Display placement, Quiet Mode, breakthrough alerts, and full-screen auto-hide."
        case .permissions: return "On-device privacy controls, macOS permission grants, and local data."
        case .updates: return "Check GitHub Releases and install signed updates in place."
        case .about: return "Version details, signing certificate, and open-source links."
        }
    }

    var symbol: String {
        switch self {
        case .general: return "gearshape.fill"
        case .mouseSound: return "computermouse.fill"
        case .faceScan: return "faceid"
        case .security: return "checkmark.shield.fill"
        case .modules: return "square.grid.2x2.fill"
        case .visibility: return "eye.fill"
        case .permissions: return "lock.shield.fill"
        case .updates: return "arrow.down.circle.fill"
        case .about: return "sparkles"
        }
    }

    var tint: Color {
        switch self {
        case .general: return Color(red: 0.45, green: 0.52, blue: 0.62)
        case .mouseSound: return Color(red: 0.18, green: 0.66, blue: 0.88)
        case .faceScan: return Color(red: 0.16, green: 0.78, blue: 0.54)
        case .security: return Color(red: 0.92, green: 0.30, blue: 0.32)
        case .modules: return Color(red: 0.38, green: 0.48, blue: 0.98)
        case .visibility: return Color(red: 0.68, green: 0.44, blue: 0.98)
        case .permissions: return Color(red: 0.22, green: 0.78, blue: 0.46)
        case .updates: return Color(red: 0.16, green: 0.60, blue: 1.00)
        case .about: return Color(red: 0.95, green: 0.56, blue: 0.18)
        }
    }
}

// MARK: - Root Settings view

struct SettingsView: View {
    @ObservedObject private var settings = AppSettings.shared
    @ObservedObject private var router = SettingsRouter.shared
    @ObservedObject private var updater = Updater.shared
    @ObservedObject private var volume = VolumeController.shared
    @ObservedObject private var security = SecurityShieldEngine.shared
    @State private var launchAtLogin = LaunchAtLogin.isEnabled
    @State private var recording = false
    @State private var accent: Color = Theme.accent
    @State private var perms: [Permission: Permissions.Status] = [:]
    @State private var permissionNote: String?
    @State private var copiedShortcutsPath = false
    @State private var clearedLocalData = false
    @State private var showAdvancedIntegrations = false
    @State private var liveSizePreview = false
    @State private var selectedSizeDisplayKey: String = AppSettings.allDisplaysSizeKey
    @State private var screenRefreshTick: Int = 0

    private static let accentSwatches: [(name: String, hex: String, color: Color)] = [
        ("White", "#FFFFFF", .white),
        ("Sky", "#5AC8FA", Color(hex: "#5AC8FA") ?? .cyan),
        ("Blue", "#0A84FF", Color(hex: "#0A84FF") ?? .blue),
        ("Indigo", "#6E7BFF", Color(hex: "#6E7BFF") ?? .indigo),
        ("Purple", "#B591FF", Color(hex: "#B591FF") ?? .purple),
        ("Pink", "#FF6482", Color(hex: "#FF6482") ?? .pink),
        ("Orange", "#FF9F0A", Color(hex: "#FF9F0A") ?? .orange),
        ("Green", "#30D158", Color(hex: "#30D158") ?? .green),
    ]

    private var activePane: SettingsPane {
        SettingsPane(rawValue: router.tab) ?? .general
    }

    private var hasPermissionIssue: Bool {
        guard !perms.isEmpty else { return false }
        return !(perms[.accessibility]?.isGranted ?? true) || !(perms[.fullDiskAccess]?.isGranted ?? true)
    }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Divider()
            detailCanvas
        }
        .frame(minWidth: 760, minHeight: 560)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear {
            accent = Theme.accent
            launchAtLogin = LaunchAtLogin.isEnabled
            liveSizePreview = IslandState.shared?.isSizePreviewActive ?? false
            refreshPermissions()
        }
        .onChange(of: router.tab) { newTab in
            if newTab != "general", liveSizePreview {
                liveSizePreview = false
                IslandState.shared?.setSizePreview(false)
            }
        }
        .onReceive(Timer.publish(every: 2, on: .main, in: .common).autoconnect()) { _ in refreshPermissions() }
        .onReceive(NotificationCenter.default.publisher(for: .notchPermissionsReset)) { _ in refreshPermissions() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)) { _ in
            screenRefreshTick += 1
            if selectedSizeDisplayKey != AppSettings.allDisplaysSizeKey,
               !NSScreen.screens.contains(where: { $0.localizedName == selectedSizeDisplayKey }) {
                selectedSizeDisplayKey = AppSettings.allDisplaysSizeKey
            }
        }
    }

    // MARK: - Sidebar

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            // App brand header below the traffic lights
            HStack(spacing: 10) {
                Image(nsImage: BrandIcon.image)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 36, height: 36)
                VStack(alignment: .leading, spacing: 1) {
                    Text("KramaIsland")
                        .font(.system(size: 13.5, weight: .bold))
                    HStack(spacing: 5) {
                        Text("v\(Updater.currentVersion)")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.top, 38)
            .padding(.bottom, 16)

            VStack(spacing: 3) {
                ForEach(SettingsPane.allCases) { pane in
                    sidebarRow(pane)
                }
            }
            .padding(.horizontal, 10)

            Spacer()

            Divider().padding(.horizontal, 12)

            HStack(spacing: 6) {
                SidebarFooterButton(symbol: "arrow.clockwise", title: "Restart", helpText: "Restart KramaIsland") {
                    QuickSystem.relaunch()
                }
                SidebarFooterButton(symbol: "power", title: "Quit", helpText: "Quit KramaIsland") {
                    NSApp.terminate(nil)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
        }
        .frame(width: 216)
        .frame(maxHeight: .infinity)
        .background(SidebarBackdrop())
    }

    private func sidebarRow(_ pane: SettingsPane) -> some View {
        let selected = activePane == pane
        return Button {
            router.tab = pane.rawValue
        } label: {
            HStack(spacing: 9) {
                Image(systemName: pane.symbol)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(selected ? pane.tint : .secondary)
                    .frame(width: 22, height: 22)
                    .background(selected ? pane.tint.opacity(0.14) : Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                Text(pane.sidebarTitle)
                    .font(.system(size: 12.5, weight: selected ? .semibold : .medium))
                    .foregroundStyle(selected ? .primary : .secondary)
                Spacer()
                if pane == .security, security.unacknowledgedThreatCount > 0 {
                    Circle().fill(security.highestActiveSeverity.tint).frame(width: 7, height: 7)
                } else if pane == .permissions, hasPermissionIssue {
                    Circle().fill(Color.orange).frame(width: 7, height: 7)
                } else if pane == .updates, updater.available != nil {
                    Circle().fill(Color.accentColor).frame(width: 7, height: 7)
                }
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .background(
                selected ? Color.primary.opacity(0.07) : Color.clear,
                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
            )
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    // MARK: - Detail canvas

    private var detailCanvas: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack(alignment: .center, spacing: 12) {
                    Image(systemName: activePane.symbol)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(activePane.tint)
                        .frame(width: 38, height: 38)
                        .background(activePane.tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                    VStack(alignment: .leading, spacing: 3) {
                        Text(activePane.title)
                            .font(.system(size: 21, weight: .semibold))
                        Text(activePane.subtitle)
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.top, 2)

                switch activePane {
                case .general: generalPane
                case .mouseSound: MouseSoundSettingsView()
                case .faceScan: FaceScanSettingsView()
                case .security: SecuritySettingsView()
                case .modules: modulesPane
                case .visibility: visibilityPane
                case .permissions: permissionsPane
                case .updates: UpdatesSettingsView()
                case .about: aboutPane
                }
            }
            .padding(.horizontal, 28)
            .padding(.top, 24)
            .padding(.bottom, 28)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    // MARK: - General

    private var generalPane: some View {
        VStack(alignment: .leading, spacing: 18) {
            islandSizeStudioCard
            startupAndShortcutSection
            windowTilingSection
            appearanceAndFeelSection
        }
    }

    private var startupAndShortcutSection: some View {
        SettingSection("Startup & Shortcut") {
            SettingToggleRow(
                symbol: "arrow.up.forward.app.fill", tint: .blue,
                title: "Launch at login",
                subtitle: "Start KramaIsland automatically when your Mac starts",
                isOn: Binding(get: { launchAtLogin }, set: { launchAtLogin = $0; LaunchAtLogin.set($0) })
            )
            SettingDivider()
            SettingToggleRow(
                symbol: "menubar.rectangle", tint: .indigo,
                title: "Show menu bar icon",
                subtitle: "Quick access to Shade, AirDrop, Quiet Mode, and Settings",
                isOn: $settings.showMenuBarIcon
            )
            SettingDivider()
            SettingRow(
                symbol: "hand.wave.fill", tint: .cyan,
                title: "Startup \"hello\" greeting",
                subtitle: "Play the 120 Hz cursive greeting under the notch on launch"
            ) {
                HStack(spacing: 8) {
                    Button("Preview") {
                        IslandState.shared?.showHelloGreeting(force: true)
                    }
                    .controlSize(.small)
                    .help("Play the cursive \"hello\" greeting right under your notch")
                    Toggle("", isOn: $settings.helloGreetingEnabled)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                }
            }
            if settings.helloGreetingEnabled {
                SettingDivider()
                SettingRow(
                    symbol: "sparkles", tint: .secondary,
                    title: "Greeting frequency",
                    subtitle: "Play on every start and restart, or once per MacBook reboot"
                ) {
                    Picker("", selection: $settings.helloGreetingMode) {
                        Text("Every Start").tag("always")
                        Text("Reboot Only").tag("boot")
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(width: 184)
                }
            }
            SettingDivider()
            SettingRow(
                symbol: "command", tint: .purple,
                title: "Command Launcher shortcut",
                subtitle: AXIsProcessTrusted()
                    ? "Global hotkey active across all apps"
                    : "Grant Accessibility permission to intercept shortcut cleanly"
            ) {
                HStack(spacing: 8) {
                    Text(settings.hotkeyDescription.replacingOccurrences(of: "Space", with: " Space").trimmingCharacters(in: .whitespaces))
                        .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                        .foregroundStyle(.primary)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.75)
                        )
                    Button(recording ? "Press keys…" : "Change…") { recording.toggle() }
                        .controlSize(.small)
                        .background(KeyRecorder(active: $recording) { code, flags in
                            settings.hotkeyKeyCode = code
                            settings.hotkeyModifiers = Int(flags.rawValue)
                            NotificationCenter.default.post(name: .notchHotkeyChanged, object: nil)
                        })
                }
            }
        }
    }

    private var windowTilingSection: some View {
        SettingSection("Window Tiling & Grid") {
            SettingToggleRow(
                symbol: "macwindow.on.rectangle", tint: .blue,
                title: "Global ⌃⌥ snap shortcuts",
                subtitle: "Arrows for halves · ⌃⌥↩ fill · ⌃⌥C center · ⌃⌥G custom grid · ⌃⌥⌫ restore",
                isOn: $settings.windowSnapShortcuts
            )
            SettingDivider()
            projectGridStudioRow
            SettingDivider()
            SettingRow(
                symbol: "square.split.2x2", tint: .secondary,
                title: "Window gap",
                subtitle: "Spacing around and between tiled windows"
            ) {
                Picker("", selection: $settings.windowSnapGap) {
                    Text("None").tag(0.0)
                    Text("6 pt").tag(6.0)
                    Text("12 pt").tag(12.0)
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(width: 168)
            }
        }
    }

    private var appearanceAndFeelSection: some View {
        SettingSection("Appearance & Feel") {
            SettingRow(
                symbol: "paintpalette.fill", tint: .pink,
                title: "Accent color",
                subtitle: "Highlights, active controls, and progress rings"
            ) {
                HStack(spacing: 8) {
                    ForEach(Self.accentSwatches, id: \.hex) { swatch in
                        let isCurrent = settings.accentHex.uppercased() == swatch.hex
                        Button {
                            accent = swatch.color
                            settings.accentHex = swatch.hex
                        } label: {
                            ZStack {
                                Circle()
                                    .fill(swatch.color)
                                    .frame(width: 17, height: 17)
                                    .overlay(Circle().strokeBorder(Color.black.opacity(0.14), lineWidth: 0.75))
                                if isCurrent {
                                    Circle()
                                        .fill(Color.white)
                                        .frame(width: 6, height: 6)
                                        .shadow(color: .black.opacity(0.25), radius: 1)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                        .help(swatch.name)
                    }
                    ColorPicker("", selection: $accent, supportsOpacity: false)
                        .labelsHidden()
                        .frame(width: 24)
                        .onChange(of: accent) { newValue in settings.accentHex = NSColor(newValue).hexString }
                }
            }
            SettingDivider()
            SettingRow(
                symbol: "cursorarrow.motionlines", tint: .teal,
                title: "Hover delay",
                subtitle: "Time before hovering the notch expands the island"
            ) {
                HStack(spacing: 8) {
                    Slider(value: $settings.hoverDelay, in: 0...0.5, step: 0.01)
                        .frame(width: 132)
                    Text(settings.hoverDelay < 0.005 ? "Instant" : "\(Int((settings.hoverDelay * 1000).rounded())) ms")
                        .font(.system(size: 11.5, weight: .medium, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .frame(width: 50, alignment: .trailing)
                }
            }
            SettingDivider()
            SettingToggleRow(
                symbol: "rectangle.on.rectangle.angled", tint: .secondary,
                title: "Translucent shade cards",
                subtitle: "Subtle glass surfaces inside the true-black island",
                isOn: $settings.translucentShade
            )
            SettingDivider()
            SettingToggleRow(
                symbol: "shadow", tint: .secondary,
                title: "Drop shadow when open",
                subtitle: "Soft ambient shadow when expanded; flat while resting",
                isOn: $settings.islandShadow
            )
            SettingDivider()
            SettingToggleRow(
                symbol: "hand.tap.fill", tint: .orange,
                title: "Haptic feedback",
                subtitle: "Subtle Force Touch trackpad clicks on toggles and alerts",
                isOn: $settings.haptics
            )
            SettingDivider()
            SettingToggleRow(
                symbol: "speaker.wave.2.fill", tint: .blue,
                title: "System sound effects",
                subtitle: "Soft macOS audio cues for interactions and notifications",
                isOn: $settings.sounds
            )
        }
    }

    // MARK: - Modules

    private var modulesPane: some View {
        VStack(alignment: .leading, spacing: 18) {
            notificationsModuleSection
            volumeAndBatterySection
            liveMonitorsSection
            shadeWidgetsSection
        }
        .onChange(of: settings.mediaEnabled) { _ in NotificationCenter.default.post(name: .notchModulesChanged, object: nil) }
        .onChange(of: settings.notificationsEnabled) { _ in NotificationCenter.default.post(name: .notchModulesChanged, object: nil) }
        .onChange(of: settings.clipboardEnabled) { _ in NotificationCenter.default.post(name: .notchModulesChanged, object: nil) }
        .onChange(of: settings.downloadsEnabled) { _ in NotificationCenter.default.post(name: .notchModulesChanged, object: nil) }
        .onChange(of: settings.bluetoothEnabled) { _ in NotificationCenter.default.post(name: .notchModulesChanged, object: nil) }
        .onChange(of: settings.batteryAlertsEnabled) { _ in NotificationCenter.default.post(name: .notchModulesChanged, object: nil) }
        .onChange(of: settings.calendarEnabled) { _ in NotificationCenter.default.post(name: .notchModulesChanged, object: nil) }
        .onChange(of: settings.weatherEnabled) { _ in NotificationCenter.default.post(name: .notchModulesChanged, object: nil) }
        .onChange(of: settings.indicatorsEnabled) { _ in NotificationCenter.default.post(name: .notchModulesChanged, object: nil) }
        .onDisappear { MouseSoundController.shared.clearPreviewHover() }
    }

    private var notificationsModuleSection: some View {
        let fdaOK = perms[.fullDiskAccess]?.isGranted ?? false
        let axOK = perms[.accessibility]?.isGranted ?? false
        let (engineLabel, engineTint, engineDetail): (String, Color, String) = {
            switch (fdaOK, axOK) {
            case (true, true):  return ("Full + Live", .green, "Live banners and real macOS Notification Center history active")
            case (true, false): return ("Full History", .green, "Notification Center active · grant Accessibility for instant banners")
            case (false, true): return ("Live Active", .blue, "Capturing live banners · add Full Disk Access for history")
            case (false, false): return ("Setup Needed", .orange, "Grant Accessibility or Full Disk Access in Privacy to mirror alerts")
            }
        }()

        return SettingSection("Notifications") {
            SettingRow(
                symbol: "bell.badge.fill", tint: .red,
                title: "Mirror macOS notifications",
                subtitle: settings.notificationsEnabled ? engineDetail : "Mirror app alerts into the island with OTP copy and grouped shade"
            ) {
                HStack(spacing: 10) {
                    if settings.notificationsEnabled {
                        statusIndicator(engineLabel, tint: engineTint)
                        Button("Preview") {
                            IslandState.shared?.sendTestNotification()
                        }
                        .controlSize(.small)
                        .help("Preview your latest notification banner under the notch")
                    }
                    Toggle("", isOn: $settings.notificationsEnabled)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                }
            }
            if settings.notificationsEnabled {
                SettingDivider()
                SettingRow(
                    symbol: "eye.slash.fill", tint: .purple,
                    title: "Replace native banners",
                    subtitle: axOK
                        ? "Dismisses top-right macOS banners so only KramaIsland shows"
                        : "Requires Accessibility permission to dismiss original macOS banners"
                ) {
                    HStack(spacing: 8) {
                        if settings.replaceSystemNotificationBanner {
                            if axOK {
                                statusIndicator("Active", tint: .green)
                            } else {
                                Button("Allow…") { Permissions.ask(.accessibility) }
                                    .controlSize(.small)
                            }
                        }
                        Toggle("", isOn: $settings.replaceSystemNotificationBanner)
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .controlSize(.small)
                    }
                }
                SettingDivider()
                SettingRow(
                    symbol: "timer", tint: .secondary,
                    title: "Banner duration",
                    subtitle: "Time drop-in banners stay visible before collapsing (hover pauses)"
                ) {
                    Picker("", selection: $settings.notificationBannerDuration) {
                        Text("3s").tag(3.0)
                        Text("6s").tag(6.0)
                        Text("9s").tag(9.0)
                        Text("12s").tag(12.0)
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(width: 172)
                }
                SettingDivider()
                SettingToggleRow(
                    symbol: "key.fill", tint: .cyan,
                    title: "Smart 2FA / OTP copy",
                    subtitle: "Shows a one-click Copy button when a verification code arrives",
                    isOn: $settings.notificationDetectOTP
                )
                SettingDivider()
                SettingToggleRow(
                    symbol: "circle.badge.fill", tint: .red,
                    title: "Unread dot in compact notch",
                    subtitle: "Subtle indicator in the notch ears while alerts wait in Shade",
                    isOn: $settings.notificationUnreadDot
                )
                SettingDivider()
                SettingToggleRow(
                    symbol: "speaker.wave.2.fill", tint: .pink,
                    title: "Subtle alert chime",
                    subtitle: "Soft pop sound when mirrored notifications drop in",
                    isOn: $settings.notificationSound
                )
                if !settings.mutedNotificationAppIDs.isEmpty {
                    SettingDivider()
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("Muted Apps")
                                .font(.system(size: 12, weight: .medium))
                            Spacer()
                            Button("Unmute All") { settings.mutedNotificationApps = "" }
                                .buttonStyle(.plain)
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(.secondary)
                        }
                        FlowLayout(spacing: 6) {
                            ForEach(Array(settings.mutedNotificationAppIDs).sorted(), id: \.self) { id in
                                Button {
                                    settings.setNotificationAppMuted(id, muted: false)
                                } label: {
                                    HStack(spacing: 5) {
                                        Text(AppIconCache.name(for: id))
                                            .font(.system(size: 11, weight: .medium))
                                        Image(systemName: "xmark")
                                            .font(.system(size: 8.5, weight: .semibold))
                                            .foregroundStyle(.secondary)
                                    }
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 4)
                                    .background(Color.primary.opacity(0.06), in: Capsule())
                                    .overlay(Capsule().strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.75))
                                }
                                .buttonStyle(.plain)
                                .help("Unmute \(AppIconCache.name(for: id))")
                            }
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                }
            }
        }
    }

    private var volumeAndBatterySection: some View {
        SettingSection("Volume & Battery") {
            SettingToggleRow(
                symbol: "speaker.wave.3.fill", tint: .blue,
                title: "Volume HUD",
                subtitle: "Interactive 120 fps volume bar with click-and-drag scrubbing",
                isOn: $settings.volumeHUDEnabled
            )
            if settings.volumeHUDEnabled {
                SettingDivider()
                SettingRow(
                    symbol: "eye.slash.fill", tint: .secondary,
                    title: "Replace native volume popup",
                    subtitle: volume.isInterceptingKeys
                        ? "Hardware volume keys show KramaIsland instead of macOS OSD"
                        : "Requires Accessibility permission to hide the default overlay"
                ) {
                    HStack(spacing: 8) {
                        if settings.replaceSystemVolumeHUD {
                            if volume.isInterceptingKeys {
                                statusIndicator("Active", tint: .green)
                            } else {
                                Button("Allow…") { Permissions.ask(.accessibility) }
                                    .controlSize(.small)
                            }
                        }
                        Toggle("", isOn: $settings.replaceSystemVolumeHUD)
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .controlSize(.small)
                    }
                }
                SettingDivider()
                SettingToggleRow(
                    symbol: "waveform", tint: .secondary,
                    title: "Volume key feedback sound",
                    subtitle: "Play the soft macOS pop on volume steps (hold ⇧ to invert)",
                    isOn: $settings.volumeFeedbackSound
                )
            }
            SettingDivider()
            SettingToggleRow(
                symbol: "battery.100percent.bolt", tint: .green,
                title: "Battery & charger alerts",
                subtitle: "Full charge, low-battery, and power alerts with 48 kHz studio chimes",
                isOn: $settings.batteryAlertsEnabled
            )
            if settings.batteryAlertsEnabled {
                if let liveStatus = IslandState.shared?.status {
                    SettingDivider()
                    LiveBatteryStatusRow(status: liveStatus)
                }
                SettingDivider()
                SettingRow(
                    symbol: "checkmark.circle.fill", tint: .green,
                    title: "Full battery alert",
                    subtitle: "Harmonic completion chime when your Mac reaches target charge"
                ) {
                    HStack(spacing: 8) {
                        Picker("", selection: $settings.batteryFullThreshold) {
                            Text("100%").tag(100)
                            Text("95%").tag(95)
                            Text("90%").tag(90)
                            Text("80%").tag(80)
                        }
                        .labelsHidden()
                        .frame(width: 78)
                        .disabled(!settings.batteryFullAlertEnabled)
                        Button("Test") {
                            IslandState.shared?.previewBatteryFullAlert()
                        }
                        .controlSize(.small)
                        .onHover { MouseSoundController.shared.setPreviewHover($0) }
                        Toggle("", isOn: $settings.batteryFullAlertEnabled)
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .controlSize(.small)
                    }
                }
                SettingDivider()
                SettingRow(
                    symbol: "battery.25percent", tint: .orange,
                    title: "Low battery alert",
                    subtitle: "Warm chime at your threshold plus 10% and 5% critical warnings"
                ) {
                    HStack(spacing: 8) {
                        Picker("", selection: $settings.batteryLowThreshold) {
                            Text("30%").tag(30)
                            Text("25%").tag(25)
                            Text("20%").tag(20)
                            Text("15%").tag(15)
                        }
                        .labelsHidden()
                        .frame(width: 78)
                        .disabled(!settings.batteryLowAlertEnabled)
                        Button("Test") {
                            IslandState.shared?.previewBatteryLowAlert()
                        }
                        .controlSize(.small)
                        .onHover { MouseSoundController.shared.setPreviewHover($0) }
                        Toggle("", isOn: $settings.batteryLowAlertEnabled)
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .controlSize(.small)
                    }
                }
                SettingDivider()
                SettingRow(
                    symbol: "bolt.fill", tint: .teal,
                    title: "Charger connected chime",
                    subtitle: "Subtle rising fifth chime when connecting MagSafe or USB-C power"
                ) {
                    HStack(spacing: 8) {
                        Button("Test") {
                            IslandState.shared?.previewChargerAlert()
                        }
                        .controlSize(.small)
                        .onHover { MouseSoundController.shared.setPreviewHover($0) }
                        Toggle("", isOn: $settings.batteryChargerChimeEnabled)
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .controlSize(.small)
                    }
                }
                SettingDivider()
                SettingRow(
                    symbol: "speaker.wave.2.fill", tint: .secondary,
                    title: "Battery chime volume",
                    subtitle: "Loudness for full charge, low battery, and charger chimes"
                ) {
                    HStack(spacing: 8) {
                        Slider(value: $settings.batteryAlertVolume, in: 0.15...1.0, step: 0.05) { editing in
                            if !editing, settings.batteryAlertSoundEnabled {
                                BatteryAlertSound.shared.play(.chargerConnected)
                            }
                        }
                        .frame(width: 112)
                        .disabled(!settings.batteryAlertSoundEnabled)
                        .onHover { MouseSoundController.shared.setPreviewHover($0) }
                        Text("\(Int((settings.batteryAlertVolume * 100).rounded()))%")
                            .font(.system(size: 11, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .frame(width: 34, alignment: .trailing)
                        Toggle("", isOn: $settings.batteryAlertSoundEnabled)
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .controlSize(.small)
                    }
                }
            }
        }
    }

    private var liveMonitorsSection: some View {
        SettingSection("Live Monitors") {
            SettingToggleRow(
                symbol: "music.note", tint: .pink,
                title: "Now Playing",
                subtitle: "Apple Music, Spotify, VLC, YouTube, and browser media",
                isOn: $settings.mediaEnabled
            )
            SettingDivider()
            SettingToggleRow(
                symbol: "airpodspro", tint: .cyan,
                title: "Bluetooth & AirPods",
                subtitle: "Connection alerts with left, right, and case battery levels",
                isOn: $settings.bluetoothEnabled
            )
            SettingDivider()
            SettingToggleRow(
                symbol: "arrow.down.circle.fill", tint: .indigo,
                title: "Downloads progress",
                subtitle: "Live progress ring for active downloads in ~/Downloads",
                isOn: $settings.downloadsEnabled
            )
            SettingDivider()
            SettingToggleRow(
                symbol: "waveform.badge.mic", tint: .orange,
                title: "Privacy & Focus indicators",
                subtitle: "Compact badges while microphone, camera, or Focus is active",
                isOn: $settings.indicatorsEnabled
            )
        }
    }

    private var shadeWidgetsSection: some View {
        SettingSection("Shade Widgets") {
            SettingToggleRow(
                symbol: "calendar", tint: .red,
                title: "Next calendar event",
                subtitle: "Upcoming meeting with one-click Join for Zoom, Meet, and Teams",
                isOn: $settings.calendarEnabled
            )
            SettingDivider()
            SettingToggleRow(
                symbol: "cloud.sun.fill", tint: .blue,
                title: "Local Weather",
                subtitle: "Hourly forecast in the Shade; asks macOS for location only when opened",
                isOn: $settings.weatherEnabled
            )
            SettingDivider()
            SettingToggleRow(
                symbol: "timer", tint: .orange,
                title: "Timer & Pomodoro",
                subtitle: "Quick countdown presets with progress ring and completion chime",
                isOn: $settings.timerEnabled
            )
            SettingDivider()
            SettingToggleRow(
                symbol: "doc.on.clipboard.fill", tint: .teal,
                title: "Clipboard history",
                subtitle: "Session copies with source app; automatically clears on shutdown",
                isOn: $settings.clipboardEnabled
            )
            SettingDivider()
            SettingToggleRow(
                symbol: "dot.radiowaves.left.and.right", tint: .blue,
                title: "AirDrop drop zone",
                subtitle: "Drag any file or image to the notch to AirDrop immediately",
                isOn: $settings.airDropEnabled
            )
            SettingDivider()
            SettingToggleRow(
                symbol: "tray.full.fill", tint: .indigo,
                title: "File shelf",
                subtitle: "Park dragged files in the notch to drag out or share later",
                isOn: $settings.shelfEnabled
            )
            SettingDivider()
            SettingToggleRow(
                symbol: "switch.2", tint: .purple,
                title: "Quick toggles",
                subtitle: "Dark Mode, Keep Awake, Wi-Fi, Camera Mirror, Quiet, and Focus",
                isOn: $settings.quickTogglesEnabled
            )
            SettingDivider()
            SettingToggleRow(
                symbol: "rectangle.split.3x1", tint: .secondary,
                title: "Smart Window Tiling",
                subtitle: "Drag any window onto the Dynamic Island to snap or tile multiple apps",
                isOn: $settings.smartTilingEnabled
            )
        }
    }

    // MARK: - Visibility

    private var visibilityPane: some View {
        VStack(alignment: .leading, spacing: 18) {
            displayPlacementStudioCard
            quietModeSection
            autoHideSection
        }
    }

    private var displayPlacementStudioCard: some View {
        let screens = connectedScreens
        let targets = NotchGeometry.targetScreens
        let activeModes: [(String, String, String)] = [
            ("all", "All Displays", "rectangle.on.rectangle"),
            ("cursor", "Follow Cursor", "cursorarrow.click.2"),
            ("auto", "Notch Only", "laptopcomputer"),
            ("main", "Main Only", "display"),
        ]

        return VStack(alignment: .leading, spacing: 13) {
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 8) {
                        Text("Display Placement")
                            .font(.system(size: 14, weight: .semibold))
                        statusIndicator(
                            "\(targets.count) \(targets.count == 1 ? "Display" : "Displays") Active",
                            tint: .green
                        )
                    }
                    Text(displayStatusSummary)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .lineSpacing(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 4)
            }

            HStack(spacing: 3) {
                ForEach(activeModes, id: \.0) { tag, label, symbol in
                    let selected = settings.displayPreference == tag
                    Button {
                        settings.displayPreference = tag
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: symbol)
                                .font(.system(size: 10, weight: .medium))
                            Text(label)
                                .font(.system(size: 11, weight: selected ? .semibold : .medium))
                                .lineLimit(1)
                                .minimumScaleFactor(0.85)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 6)
                        .foregroundStyle(selected ? Color.white : Color.primary.opacity(0.80))
                        .background(
                            selected ? Color.accentColor : Color.clear,
                            in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                        )
                        .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(3)
            .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 9, style: .continuous))

            if screens.count > 1 {
                HStack(alignment: .center, spacing: 8) {
                    Text("Pin specific monitor:")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: true, vertical: false)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(screens.map(\.localizedName), id: \.self) { name in
                                let selected = settings.displayPreference == name
                                Button(name) {
                                    settings.displayPreference = name
                                }
                                .font(.system(size: 11, weight: selected ? .semibold : .medium))
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 4)
                                .foregroundStyle(selected ? Color.white : Color.primary.opacity(0.82))
                                .background(
                                    selected ? Color.accentColor : Color.primary.opacity(0.06),
                                    in: Capsule()
                                )
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
        }
        .padding(16)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        )
    }

    private var quietModeSection: some View {
        SettingSection("Quiet Mode") {
            SettingToggleRow(
                symbol: "bell.slash.fill", tint: .pink,
                title: "Quiet Mode",
                subtitle: settings.quietManualOn && settings.quietUntil > 0
                    ? "Active until \(Date(timeIntervalSince1970: settings.quietUntil).formatted(date: .omitted, time: .shortened))"
                    : "Suppress HUDs and notification banners while keeping hover & click active",
                isOn: Binding(get: { settings.quietManualOn }, set: { settings.setQuiet($0) })
            )
            SettingDivider()
            SettingToggleRow(
                symbol: "moon.fill", tint: .purple,
                title: "Follow macOS Focus",
                subtitle: "Enable Quiet Mode automatically whenever any Focus is active",
                isOn: $settings.quietWithFocus
            )
            SettingDivider()
            SettingToggleRow(
                symbol: "eye.slash.fill", tint: .secondary,
                title: "Hide compact ears while quiet",
                subtitle: "Keep the resting notch clean without artwork or indicators",
                isOn: $settings.quietHidesEars
            )
            SettingDivider()
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 12) {
                    Image(systemName: "bell.badge.fill")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(.orange)
                        .frame(width: 28, height: 28)
                        .background(Color.orange.opacity(0.14), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    VStack(alignment: .leading, spacing: 1.5) {
                        Text("Allow breakthroughs")
                            .font(.system(size: 12.5, weight: .medium))
                            .fixedSize(horizontal: false, vertical: true)
                        Text("Critical alerts permitted to bypass Quiet Mode")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }

                HStack(spacing: 8) {
                    breakthroughChip(title: "Timer", symbol: "timer", isOn: $settings.quietAllowTimer)
                    breakthroughChip(title: "Low Battery", symbol: "battery.25percent", isOn: $settings.quietAllowLowBattery)
                    breakthroughChip(title: "Shortcuts", symbol: "sparkles", isOn: $settings.quietAllowCustom)
                    Spacer(minLength: 0)
                }
                .padding(.leading, 40)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
        }
    }

    private func breakthroughChip(title: String, symbol: String, isOn: Binding<Bool>) -> some View {
        Button {
            isOn.wrappedValue.toggle()
        } label: {
            HStack(spacing: 5) {
                Image(systemName: symbol)
                    .font(.system(size: 10, weight: .semibold))
                Text(title)
                    .font(.system(size: 11, weight: .medium))
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .foregroundStyle(isOn.wrappedValue ? Color.accentColor : Color.secondary)
            .background(
                isOn.wrappedValue ? Color.accentColor.opacity(0.12) : Color.primary.opacity(0.04),
                in: Capsule()
            )
            .overlay(
                Capsule().strokeBorder(
                    isOn.wrappedValue ? Color.accentColor.opacity(0.28) : Color.primary.opacity(0.08),
                    lineWidth: 0.75
                )
            )
        }
        .buttonStyle(.plain)
    }

    private var autoHideSection: some View {
        SettingSection("Auto-Hide") {
            SettingToggleRow(
                symbol: "play.rectangle.fill", tint: .indigo,
                title: "Hide in full-screen videos & apps",
                subtitle: "Automatically hides the island per-display during full-screen playback",
                isOn: $settings.hideInFullscreen
            )
            if settings.hideInFullscreen {
                SettingDivider()
                SettingRow(
                    symbol: "line.3.horizontal.decrease.circle", tint: .secondary,
                    title: "Auto-hide scope",
                    subtitle: "Hide on every full-screen Space or only videos and browsers"
                ) {
                    Picker("", selection: $settings.hideInFullscreenMode) {
                        Text("All Apps").tag("all")
                        Text("Videos Only").tag("video")
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(width: 196)
                }
            }
            SettingDivider()
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 12) {
                    Image(systemName: "app.dashed")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 28, height: 28)
                        .background(Color.secondary.opacity(0.14), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    VStack(alignment: .leading, spacing: 1.5) {
                        Text("Hidden apps")
                            .font(.system(size: 12.5, weight: .medium))
                            .fixedSize(horizontal: false, vertical: true)
                        Text("Comma-separated bundle IDs where KramaIsland stays hidden")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }
                TextField("com.apple.keynote, com.company.game", text: $settings.hiddenApps)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12))
                    .padding(.leading, 40)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
        }
    }

    private var displayStatusSummary: String {
        let screens = NSScreen.screens
        guard !screens.isEmpty else { return "No display detected" }
        let targets = NotchGeometry.targetScreens
        return targets.map { s in
            let w = Int(s.frame.width), h = Int(s.frame.height)
            let kind = s.safeAreaInsets.top > 0 ? "Notch" : "External"
            return "\(s.localizedName) · \(w)×\(h) · \(kind)"
        }.joined(separator: "\n")
    }

    // MARK: - Privacy & Permissions

    private var permissionsPane: some View {
        let grantedCore = Permission.coreCases.filter { perms[$0]?.isGranted == true }.count
        let allCoreReady = grantedCore == Permission.coreCases.count
        let emerald = Color(red: 0.19, green: 0.82, blue: 0.35)

        return VStack(alignment: .leading, spacing: 18) {
            // Calm privacy readiness hero card (matching Face Scan & General studio language)
            HStack(alignment: .center, spacing: 16) {
                ZStack {
                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                        .fill(
                            RadialGradient(
                                colors: [Color(white: 0.14), Color(white: 0.05)],
                                center: .center,
                                startRadius: 4,
                                endRadius: 34
                            )
                        )
                        .frame(width: 54, height: 54)
                        .overlay(
                            RoundedRectangle(cornerRadius: 13, style: .continuous)
                                .strokeBorder(Color.white.opacity(0.08), lineWidth: 0.75)
                        )
                    Image(systemName: allCoreReady ? "checkmark.shield.fill" : "lock.shield.fill")
                        .font(.system(size: 23, weight: .light))
                        .foregroundStyle(allCoreReady ? emerald : Color.orange)
                }

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 10) {
                        Text("Privacy & Permissions")
                            .font(.system(size: 14.5, weight: .semibold))
                        statusIndicator(
                            allCoreReady
                                ? "All Core Ready"
                                : "\(grantedCore) of \(Permission.coreCases.count) Core Active",
                            tint: allCoreReady ? emerald : .orange
                        )
                    }
                    Text("On-device only · Zero analytics · \(settings.updatesAutoCheck ? "Daily GitHub release check" : "Strict offline mode")")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 8)

                Button("System Privacy…") {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy") {
                        NSWorkspace.shared.open(url)
                    }
                }
                .controlSize(.small)
            }
            .padding(16)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
            )

            // On-device privacy controls
            SettingSection("On-Device Privacy") {
                SettingToggleRow(
                    symbol: "eye.slash.fill", tint: .purple,
                    title: "Hide notification previews",
                    subtitle: "Masks message text and OTP codes across banners, hover, and shade",
                    isOn: $settings.privacyHideNotificationBody
                )
                SettingDivider()
                SettingRow(
                    symbol: "clock.arrow.circlepath", tint: .teal,
                    title: "Clipboard retention",
                    subtitle: "Password-manager secrets are always excluded"
                ) {
                    Picker("", selection: $settings.clipboardAutoClearMinutes) {
                        Text("Session").tag(0)
                        Text("15 min").tag(15)
                        Text("1 hour").tag(60)
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(width: 186)
                }
                SettingDivider()
                SettingToggleRow(
                    symbol: "power", tint: .orange,
                    title: "Clear clipboard on shutdown",
                    subtitle: "Wipes session history and pasteboard on Mac shutdown or restart",
                    isOn: $settings.clearClipboardOnShutdown
                )
                SettingDivider()
                SettingToggleRow(
                    symbol: "wifi.slash", tint: emerald,
                    title: "Strict offline mode",
                    subtitle: "Disables daily update checks for zero network requests",
                    isOn: Binding(
                        get: { !settings.updatesAutoCheck },
                        set: { settings.updatesAutoCheck = !$0 }
                    )
                )
            }

            // Unified macOS Permissions (Core + Hardware + Automation)
            SettingSection("macOS Permissions") {
                ForEach(Array(Permission.coreCases.enumerated()), id: \.element.id) { idx, p in
                    if idx > 0 { SettingDivider() }
                    permissionRow(p)
                }
                ForEach(Permission.hardwareCases) { p in
                    SettingDivider()
                    permissionRow(p)
                }
                SettingDivider()
                HStack(spacing: 12) {
                    Image(systemName: "apple.terminal.on.rectangle")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(.blue)
                        .frame(width: 28, height: 28)
                        .background(Color.blue.opacity(0.14), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 8) {
                            Text("Automation").font(.system(size: 12.5, weight: .medium))
                            statusIndicator("Per-App", tint: .blue)
                        }
                        Text("Requested per app when controlling Music, Spotify, VLC, browsers, or Dark Mode")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                    Button("Manage") { PrivacyPane.open(PrivacyPane.automation) }
                        .controlSize(.small)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)

                if let permissionNote {
                    SettingDivider()
                    HStack(spacing: 8) {
                        Image(systemName: "info.circle.fill").foregroundStyle(.orange)
                        Text(permissionNote)
                            .font(.system(size: 11))
                            .foregroundStyle(.orange)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                }
            }

            if !(perms[.fullDiskAccess]?.isGranted ?? false) {
                let inApplications = Bundle.main.bundleURL.path.hasPrefix("/Applications/")
                HStack(spacing: 12) {
                    Image(systemName: "bell.badge.fill")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(.orange)
                        .frame(width: 28, height: 28)
                        .background(Color.orange.opacity(0.14), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Finish Notification History Setup")
                            .font(.system(size: 12, weight: .semibold))
                        Text(inApplications
                             ? "Click + in Full Disk Access, choose KramaIsland from Applications, toggle it on, then relaunch."
                             : "Click + in Full Disk Access and choose KramaIsland (or Reveal App and drag it in), then relaunch.")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                    HStack(spacing: 6) {
                        Button("Reveal") {
                            NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
                        }
                        .controlSize(.small)
                        Button("Open Settings") { Permissions.ask(.fullDiskAccess) }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                        Button("Relaunch") { QuickSystem.relaunch() }
                            .controlSize(.small)
                    }
                }
                .padding(14)
                .background(Color.orange.opacity(0.06), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.orange.opacity(0.20), lineWidth: 1))
            }

            // Collapsible browser JS & Shortcuts details
            VStack(alignment: .leading, spacing: 0) {
                DisclosureGroup(isExpanded: $showAdvancedIntegrations) {
                    VStack(alignment: .leading, spacing: 0) {
                        Divider().padding(.vertical, 8)
                        SettingRow(
                            symbol: "globe", tint: .blue,
                            title: "Chromium Browsers (Chrome, Brave, Edge, Arc, Vivaldi, Opera)",
                            subtitle: "View ▸ Developer ▸ Allow JavaScript from Apple Events (once per browser)"
                        ) { EmptyView() }
                        SettingDivider()
                        SettingRow(
                            symbol: "safari.fill", tint: .cyan,
                            title: "Safari",
                            subtitle: "Settings ▸ Advanced ▸ Developer features, then Develop ▸ Allow JavaScript from Apple Events"
                        ) { EmptyView() }
                        SettingDivider()
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Shortcuts Custom Activity Path")
                                        .font(.system(size: 12, weight: .medium))
                                    Text(CustomActivityWatcher.fileURL.path)
                                        .font(.system(size: 10.5, design: .monospaced))
                                        .foregroundStyle(.secondary)
                                        .textSelection(.enabled)
                                }
                                Spacer()
                                Button(copiedShortcutsPath ? "Copied" : "Copy Path") {
                                    let pb = NSPasteboard.general
                                    pb.clearContents()
                                    pb.setString(CustomActivityWatcher.fileURL.path, forType: .string)
                                    copiedShortcutsPath = true
                                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copiedShortcutsPath = false }
                                }
                                .controlSize(.small)
                            }
                            Text(#"{"title":"Build done","subtitle":"main · 42s","symbol":"hammer.fill","progress":1,"seconds":5}"#)
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .padding(8)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                                .textSelection(.enabled)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                    }
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "wrench.and.screwdriver.fill")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .frame(width: 26, height: 26)
                            .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 6.5, style: .continuous))
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Browser Bridges & Shortcuts")
                                .font(.system(size: 12.5, weight: .medium))
                            Text("Optional JavaScript tab controls and activity.json path")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 2)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
            }
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.primary.opacity(0.08), lineWidth: 1))

            // Data & Reset
            SettingSection("Data & Reset") {
                SettingRow(
                    symbol: "trash.fill", tint: .orange,
                    title: "Clear local history & cache",
                    subtitle: "Wipes clipboard history, shelf items, recent alerts, and launcher recents"
                ) {
                    Button(clearedLocalData ? "Cleared ✓" : "Clear Data") {
                        NotificationCenter.default.post(name: .notchClearLocalData, object: nil)
                        clearedLocalData = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) { clearedLocalData = false }
                    }
                    .controlSize(.small)
                }
                SettingDivider()
                SettingRow(
                    symbol: "arrow.counterclockwise", tint: .red,
                    title: "Reset macOS permissions",
                    subtitle: "Clears stale TCC grants after signature changes and relaunches KramaIsland"
                ) {
                    Button("Reset All…") { confirmResetAll() }
                        .controlSize(.small)
                }
            }
        }
    }

    private var connectedScreens: [NSScreen] {
        _ = screenRefreshTick
        return NSScreen.screens
    }

    private var selectedSizeScreen: NSScreen? {
        guard selectedSizeDisplayKey != AppSettings.allDisplaysSizeKey else { return nil }
        return connectedScreens.first { $0.localizedName == selectedSizeDisplayKey }
    }

    private var activeSizeProfile: IslandSizeProfile {
        settings.sizeProfile(forSelection: selectedSizeDisplayKey)
    }

    private func sizeBinding(_ keyPath: WritableKeyPath<IslandSizeProfile, Double>) -> Binding<Double> {
        Binding(
            get: { settings.sizeProfile(forSelection: selectedSizeDisplayKey)[keyPath: keyPath] },
            set: { newVal in
                var p = settings.sizeProfile(forSelection: selectedSizeDisplayKey)
                p[keyPath: keyPath] = newVal
                settings.setSizeProfile(p, forSelection: selectedSizeDisplayKey)
            }
        )
    }

    /// Clean hero Dynamic Island Size studio card: display scope strip, miniature live screen preview,
    /// preset bar, and compact 2×2 precision sliders.
    private var islandSizeStudioCard: some View {
        let screens = connectedScreens
        let mainID = NSScreen.screens.first?.displayID
        let profile = activeSizeProfile
        let w = profile.clampedWidth
        let h = profile.clampedHeight
        let cw = profile.clampedCompactWidthOffset
        let ch = profile.clampedCompactHeightOffset
        let isSingleDisplay = selectedSizeDisplayKey != AppSettings.allDisplaysSizeKey
        let isCustomized = settings.hasCustomSize(forDisplayKey: selectedSizeDisplayKey)
        let targetScreen = selectedSizeScreen
        let refW = max(1280, targetScreen?.frame.width ?? 1512)
        let refH = max(800, targetScreen?.frame.height ?? 982)
        let showsNotchStyle = targetScreen.map { $0.safeAreaInsets.top > 0 } ?? true

        let presets: [(String, Double, Double, Double, Double)] = [
            ("Mini", 400, 340, 0, 0),
            ("Compact", Double(IslandLayout.defaultShadeWidth), Double(IslandLayout.defaultShadeHeight), 0, 0),
            ("Balanced", 620, 340, 0, 0),
            ("Wide", 720, 410, 24, 2),
        ]

        let screenW: CGFloat = 122
        let screenH: CGFloat = 76
        let boxW = max(26, min(screenW - 10, (w / refW) * screenW * 1.45))
        let boxH = max(20, min(screenH - 6, (h / refH) * screenH * 0.92))
        let compactW = max(18, min(boxW - 4, (showsNotchStyle ? 30 : 36) + (cw / 160.0) * 28))
        let compactH = max(5, min(12, 5 + (ch / 24.0) * 6))

        return VStack(alignment: .leading, spacing: 14) {
            // Header strip: title + live dimensions on left, Live Preview & Reset on right
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 8) {
                        Text("Dynamic Island Size")
                            .font(.system(size: 14, weight: .semibold))
                        Text("\(Int(w)) × \(Int(h)) pt")
                            .font(.system(size: 11.5, weight: .medium, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                    Text(isSingleDisplay
                         ? "Customizing \(selectedSizeDisplayKey) independently"
                         : "Default proportions across all connected displays")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: 8)

                if isSingleDisplay && isCustomized {
                    Button("Use Default") {
                        settings.clearCustomSize(forDisplayKey: selectedSizeDisplayKey)
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.secondary)
                    .help("Remove custom override so \(selectedSizeDisplayKey) inherits All Displays")
                } else {
                    Button("Reset") {
                        settings.setSizeProfile(.defaultProfile, forSelection: selectedSizeDisplayKey)
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.secondary)
                }

                if isSingleDisplay {
                    Button("Apply All") {
                        settings.applySizeToAllDisplays(profile)
                    }
                    .controlSize(.small)
                    .help("Apply \(Int(w)) × \(Int(h)) pt to all displays")
                }

                Button(liveSizePreview ? "Stop Preview" : "Live Preview") {
                    liveSizePreview.toggle()
                    IslandState.shared?.setSizePreview(liveSizePreview, on: targetScreen?.displayID)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .help("Keep the Dynamic Island open on screen while adjusting sliders")
            }

            // Clean Display Scope Selector (only if 1+ displays)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    displayScopeTab(
                        key: AppSettings.allDisplaysSizeKey,
                        symbol: "rectangle.on.rectangle",
                        title: "All Displays",
                        isCustom: false,
                        displayID: nil
                    )
                    ForEach(Array(screens.enumerated()), id: \.offset) { idx, screen in
                        let name = screen.localizedName
                        let isNotched = screen.safeAreaInsets.top > 0
                        let isMain = (screen.displayID == mainID) || (idx == 0)
                        displayScopeTab(
                            key: name,
                            symbol: isNotched ? "laptopcomputer" : "display",
                            title: isMain ? name : "\(name) (Ext)",
                            isCustom: settings.hasCustomSize(forDisplayKey: name),
                            displayID: screen.displayID
                        )
                    }
                }
            }

            // Miniature display preview + Preset selector + 2x2 precision sliders
            HStack(alignment: .center, spacing: 16) {
                ZStack(alignment: .top) {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [Color(white: 0.16), Color(white: 0.08)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(Color.primary.opacity(0.14), lineWidth: 1)
                        )

                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(Color.black)
                        .overlay(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .strokeBorder(Color.accentColor.opacity(0.50), lineWidth: 0.9)
                        )
                        .frame(width: boxW, height: boxH)
                        .offset(y: 1)

                    RoundedRectangle(cornerRadius: showsNotchStyle ? 3 : 4, style: .continuous)
                        .fill(Color.accentColor.opacity(0.85))
                        .frame(width: compactW, height: compactH)
                        .offset(y: showsNotchStyle ? 1 : 3)
                }
                .frame(width: screenW, height: screenH)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .animation(Motion.quick, value: w)
                .animation(Motion.quick, value: h)
                .animation(Motion.quick, value: cw)
                .animation(Motion.quick, value: ch)

                VStack(alignment: .leading, spacing: 10) {
                    // Clean preset pill group
                    HStack(spacing: 4) {
                        ForEach(presets, id: \.0) { name, pw, ph, pcw, pch in
                            let selected = abs(w - pw) < 2 && abs(h - ph) < 5 && abs(cw - pcw) < 2 && abs(ch - pch) < 1
                            Button(name) {
                                settings.setSizeProfile(
                                    IslandSizeProfile(width: pw, height: ph, compactWidthOffset: pcw, compactHeightOffset: pch),
                                    forSelection: selectedSizeDisplayKey
                                )
                            }
                            .font(.system(size: 11, weight: selected ? .semibold : .medium))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 4.5)
                            .foregroundStyle(selected ? Color.white : Color.primary.opacity(0.80))
                            .background(
                                selected ? Color.accentColor : Color.clear,
                                in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                            )
                            .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(3)
                    .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8, style: .continuous))

                    // Compact 2x2 precision sliders
                    Grid(horizontalSpacing: 16, verticalSpacing: 8) {
                        GridRow {
                            compactSizeSlider(
                                label: "Width",
                                valueText: "\(Int(w)) pt",
                                binding: sizeBinding(\.width),
                                range: 360...920,
                                step: 4
                            )
                            compactSizeSlider(
                                label: "Height",
                                valueText: "\(Int(h)) pt",
                                binding: sizeBinding(\.height),
                                range: 220...860,
                                step: 10
                            )
                        }
                        GridRow {
                            compactSizeSlider(
                                label: "Bar Width",
                                valueText: cw >= 0 ? "+\(Int(cw)) pt" : "\(Int(cw)) pt",
                                binding: sizeBinding(\.compactWidthOffset),
                                range: -10...160,
                                step: 2
                            )
                            compactSizeSlider(
                                label: "Bar Height",
                                valueText: "+\(Int(ch)) pt",
                                binding: sizeBinding(\.compactHeightOffset),
                                range: 0...24,
                                step: 1
                            )
                        }
                    }
                }
            }
        }
        .padding(16)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        )
    }

    private func compactSizeSlider(
        label: String,
        valueText: String,
        binding: Binding<Double>,
        range: ClosedRange<Double>,
        step: Double
    ) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(label)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                Spacer()
                Text(valueText)
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.primary.opacity(0.85))
            }
            Slider(value: binding, in: range, step: step)
                .controlSize(.small)
        }
    }

    private func displayScopeTab(
        key: String,
        symbol: String,
        title: String,
        isCustom: Bool,
        displayID: CGDirectDisplayID?
    ) -> some View {
        let selected = selectedSizeDisplayKey == key
        return Button {
            selectedSizeDisplayKey = key
            if liveSizePreview {
                IslandState.shared?.setSizePreview(true, on: displayID)
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: symbol)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(selected ? Color.accentColor : Color.secondary)
                Text(title)
                    .font(.system(size: 11.5, weight: selected ? .semibold : .medium))
                    .lineLimit(1)
                if isCustom {
                    Circle()
                        .fill(Color.accentColor)
                        .frame(width: 5, height: 5)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5.5)
            .foregroundStyle(selected ? Color.primary : Color.secondary)
            .background(
                selected ? Color.primary.opacity(0.10) : Color.primary.opacity(0.03),
                in: RoundedRectangle(cornerRadius: 7, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(selected ? Color.primary.opacity(0.16) : Color.primary.opacity(0.06), lineWidth: 0.75)
            )
            .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    /// Unified visual Project Grid inspector combining miniature diagram, Rows/Columns pickers,
    /// quick grid presets, and a Tile Now action in one clean row.
    private var projectGridStudioRow: some View {
        let rows = settings.clampedGridRows
        let cols = settings.clampedGridColumns
        let slots = rows * cols
        let presets: [(String, Int, Int)] = [
            ("1×2", 1, 2), ("1×3", 1, 3), ("2×2", 2, 2),
            ("2×3", 2, 3), ("3×2", 3, 2), ("3×3", 3, 3),
        ]

        return HStack(alignment: .center, spacing: 16) {
            VStack(spacing: rows >= 3 ? 3 : 4) {
                ForEach(0..<rows, id: \.self) { r in
                    HStack(spacing: cols >= 3 ? 3 : 4) {
                        ForEach(0..<cols, id: \.self) { c in
                            let index = r * cols + c + 1
                            ZStack {
                                RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                                    .fill(Color.accentColor.opacity(0.18))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                                            .strokeBorder(Color.accentColor.opacity(0.40), lineWidth: 0.75)
                                    )
                                Text("\(index)")
                                    .font(.system(size: rows >= 4 || cols >= 4 ? 8 : 9, weight: .semibold, design: .rounded))
                                    .foregroundStyle(Color.accentColor)
                            }
                        }
                    }
                }
            }
            .padding(6)
            .frame(width: 116, height: 72)
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.75)
            )

            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .center, spacing: 8) {
                    Text("Project Grid")
                        .font(.system(size: 12.5, weight: .semibold))
                    Text("\(rows) × \(cols) · \(slots) slots")
                        .font(.system(size: 11, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 6)
                    Button("Tile Now") {
                        WindowManager.shared.tileCustomGrid()
                    }
                    .controlSize(.small)
                    .help("Tile up to \(slots) open windows into \(rows)×\(cols)")
                }

                HStack(spacing: 14) {
                    HStack(spacing: 6) {
                        Text("Rows")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.secondary)
                        Picker("", selection: $settings.windowGridRows) {
                            Text("1").tag(1)
                            Text("2").tag(2)
                            Text("3").tag(3)
                            Text("4").tag(4)
                        }
                        .labelsHidden()
                        .pickerStyle(.segmented)
                        .frame(width: 112)
                    }

                    HStack(spacing: 6) {
                        Text("Cols")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.secondary)
                        Picker("", selection: $settings.windowGridColumns) {
                            Text("1").tag(1)
                            Text("2").tag(2)
                            Text("3").tag(3)
                            Text("4").tag(4)
                        }
                        .labelsHidden()
                        .pickerStyle(.segmented)
                        .frame(width: 112)
                    }
                }

                HStack(spacing: 5) {
                    ForEach(presets, id: \.0) { label, r, c in
                        let selected = rows == r && cols == c
                        Button(label) {
                            settings.windowGridRows = r
                            settings.windowGridColumns = c
                        }
                        .font(.system(size: 10.5, weight: selected ? .semibold : .medium, design: .rounded))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .foregroundStyle(selected ? Color.white : Color.secondary)
                        .background(
                            selected ? Color.accentColor : Color.primary.opacity(0.05),
                            in: Capsule()
                        )
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
    }

    private func statusIndicator(_ text: String, tint: Color) -> some View {
        HStack(spacing: 4.5) {
            Circle()
                .fill(tint)
                .frame(width: 6, height: 6)
            Text(text)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(tint == .secondary ? Color.secondary : tint)
                .lineLimit(1)
        }
    }

    // MARK: - About

    private var aboutPane: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(spacing: 12) {
                Image(nsImage: BrandIcon.image)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 84, height: 84)
                    .shadow(color: .black.opacity(0.30), radius: 12, y: 5)
                VStack(spacing: 4) {
                    Text("KramaIsland")
                        .font(.system(size: 20, weight: .bold))
                    Text("Created by Mao Seavik")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(.secondary)
                    Text("Version \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "dev") (Build \(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "source"))")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.tertiary)
                }
                Text(Bundle.main.bundleIdentifier ?? "com.kramaisland.app")
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(Color.primary.opacity(0.06), in: Capsule())

                HStack(spacing: 8) {
                    Button("GitHub Repository") {
                        if let u = URL(string: "https://github.com/\(Updater.repo)") { NSWorkspace.shared.open(u) }
                    }
                    .controlSize(.small)
                    Button("Releases") { updater.openReleasePage() }
                        .controlSize(.small)
                    Button("Report Issue") {
                        if let u = URL(string: "https://github.com/\(Updater.repo)/issues") { NSWorkspace.shared.open(u) }
                    }
                    .controlSize(.small)
                }
                .padding(.top, 4)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 22)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.primary.opacity(0.08), lineWidth: 1))

            SettingSection("Author & Build") {
                SettingRow(
                    symbol: "person.crop.circle.fill", tint: .indigo,
                    title: "Mao Seavik",
                    subtitle: "Creator and maintainer of KramaIsland"
                ) { EmptyView() }
                SettingDivider()
                SettingRow(
                    symbol: "checkmark.seal.fill", tint: .green,
                    title: "Signing identity",
                    subtitle: Permissions.identitySummary
                ) { EmptyView() }
                if !Permissions.isBundled {
                    SettingDivider()
                    SettingRow(
                        symbol: "terminal.fill", tint: .orange,
                        title: "Development build",
                        subtitle: "Running from source: macOS keys grants to the binary path."
                    ) { EmptyView() }
                }
            }

            Text("MIT License · © 2026 Mao Seavik")
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.top, 4)
        }
    }

    // MARK: - Permission helpers

    private func refreshPermissions() {
        var next: [Permission: Permissions.Status] = [:]
        for p in Permission.allCases { next[p] = Permissions.status(p) }
        if next != perms { perms = next }
    }

    private func permissionRow(_ p: Permission) -> some View {
        let s = perms[p] ?? Permissions.Status(grant: .unknown, stale: false)
        let badgeText: String
        let badgeColor: Color
        let iconTint: Color

        switch (s.grant, s.stale) {
        case (.granted, _):
            badgeText = "Allowed"; badgeColor = .green; iconTint = .green
        case (.denied, true):
            badgeText = "Needs Reset"; badgeColor = .orange; iconTint = .orange
        case (.denied, false):
            badgeText = "Off"; badgeColor = .red; iconTint = .red
        case (.notAsked, _):
            badgeText = "Not Asked"; badgeColor = .secondary; iconTint = .blue
        case (.unknown, _):
            badgeText = "Pending"; badgeColor = .secondary; iconTint = .secondary
        }

        return HStack(spacing: 12) {
            Image(systemName: p.symbol)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(iconTint)
                .frame(width: 28, height: 28)
                .background(iconTint.opacity(0.14), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    Text(p.title).font(.system(size: 12.5, weight: .medium))
                    statusIndicator(badgeText, tint: badgeColor)
                }
                Text(s.stale
                     ? "Granted to an earlier build. Click Reset, then allow again."
                     : p.purpose)
                    .font(.system(size: 11))
                    .foregroundStyle(s.stale ? .orange : .secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            if s.isGranted {
                Button("Manage") { PrivacyPane.open(p.pane) }
                    .controlSize(.small)
                    .help("Review or revoke \(p.title) in System Settings")
            } else {
                HStack(spacing: 6) {
                    Button(p.hasPrompt ? "Allow…" : "Open Settings") { Permissions.ask(p) }
                        .controlSize(.small)
                    if s.grant == .denied {
                        Button("Reset…") { repair(p) }
                            .controlSize(.small)
                    }
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private func repair(_ p: Permission) {
        permissionNote = nil
        Permissions.repair(p) { ok, message in
            if !ok {
                permissionNote = "Reset failed\(message.isEmpty ? "" : " (\(message))"). Remove KramaIsland from \(p.title) with − and add it again with +."
            } else if p == .fullDiskAccess {
                permissionNote = "Entry removed. In Full Disk Access click +, select KramaIsland from Applications, enable it and relaunch."
            }
            refreshPermissions()
        }
    }

    private func confirmResetAll() {
        let alert = NSAlert()
        alert.messageText = "Reset all of KramaIsland's permissions?"
        alert.informativeText = "macOS forgets every grant KramaIsland has: Accessibility, Full Disk Access, Calendar, Automation, Bluetooth and Camera. It asks again on next use; Full Disk Access is added again by hand. KramaIsland relaunches afterwards."
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Reset and Relaunch")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        Permissions.reset(nil) { ok, message in
            if ok { QuickSystem.relaunch() } else { permissionNote = "Reset failed\(message.isEmpty ? "" : " (\(message))")." }
        }
    }
}

// MARK: - Shared modern Settings building blocks

struct SettingSection<Content: View>: View {
    let title: String
    @ViewBuilder let content: () -> Content

    init(_ title: String, @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        self.content = content
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)
                .padding(.leading, 4)
            VStack(spacing: 0) {
                content()
            }
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.primary.opacity(0.08), lineWidth: 1))
        }
    }
}

struct SettingDivider: View {
    var body: some View {
        Divider().padding(.leading, 54)
    }
}

struct SettingRow<Trailing: View>: View {
    let symbol: String
    let tint: Color
    let title: String
    let subtitle: String
    @ViewBuilder let trailing: () -> Trailing

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 28, height: 28)
                .background(tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            VStack(alignment: .leading, spacing: 1.5) {
                Text(title)
                    .font(.system(size: 13, weight: .medium))
                    .fixedSize(horizontal: false, vertical: true)
                Text(subtitle)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .layoutPriority(1)
            Spacer(minLength: 10)
            trailing()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
    }
}

struct SettingToggleRow: View {
    let symbol: String
    let tint: Color
    let title: String
    let subtitle: String
    @Binding var isOn: Bool

    var body: some View {
        SettingRow(symbol: symbol, tint: tint, title: title, subtitle: subtitle) {
            Toggle("", isOn: $isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
        }
    }
}

private struct LiveBatteryStatusRow: View {
    @ObservedObject var status: SystemStatus

    var body: some View {
        let info = status.battery
        let lpmYellow = Color(red: 0.92, green: 0.70, blue: 0.0)
        let accent: Color = info.isLowPowerMode ? lpmYellow
            : info.onAC ? .green
            : info.percent <= 20 ? .red
            : info.percent <= 30 ? .orange
            : .green

        let healthSummary: String = {
            var parts: [String] = []
            parts.append(info.condition)
            if let cap = info.maxCapacityPercent { parts.append("\(cap)% Maximum Capacity") }
            if let cyc = info.cycleCount { parts.append("\(cyc) Cycles") }
            if !info.detailText.isEmpty { parts.append(info.detailText) }
            return parts.joined(separator: " · ")
        }()

        HStack(spacing: 12) {
            Image(systemName: BatteryBadge.symbol(percent: info.percent, onAC: info.onAC, isOptimizedHold: info.isOptimizedHold))
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(accent)
                .frame(width: 28, height: 28)
                .background(accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 7, style: .continuous))

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    Text("MacBook Battery · \(info.percent)%")
                        .font(.system(size: 12.5, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                    HStack(spacing: 4.5) {
                        Circle().fill(accent).frame(width: 6, height: 6)
                        Text(info.statusLabel)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(accent)
                    }
                }
                Text(healthSummary)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 8)

            Button("Battery Settings…") {
                PrivacyPane.open(PrivacyPane.battery)
            }
            .controlSize(.small)
            .help("Open macOS System Settings ▸ Battery (Optimized Charging & Low Power Mode)")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }
}

private struct SidebarFooterButton: View {
    let symbol: String
    let title: String
    let helpText: String
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: symbol)
                    .font(.system(size: 10.5, weight: .semibold))
                Text(title)
                    .font(.system(size: 11.5, weight: .medium))
            }
            .foregroundStyle(hovered ? .primary : .secondary)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
            .background(
                Color.primary.opacity(hovered ? 0.10 : 0.045),
                in: RoundedRectangle(cornerRadius: 7, style: .continuous)
            )
            .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .help(helpText)
    }
}

private struct SidebarBackdrop: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = .sidebar
        v.blendingMode = .behindWindow
        v.state = .followsWindowActiveState
        return v
    }
    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}

/// Invisible view that grabs the next key press while `active` is true.
struct KeyRecorder: NSViewRepresentable {
    @Binding var active: Bool
    var onKey: (Int, NSEvent.ModifierFlags) -> Void

    func makeNSView(context: Context) -> NSView { NSView() }

    func updateNSView(_ nsView: NSView, context: Context) {
        if active, context.coordinator.monitor == nil {
            context.coordinator.monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
                let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
                    .intersection([.command, .option, .control, .shift])
                if event.keyCode == 53 && flags.isEmpty {   // Esc cancels
                    DispatchQueue.main.async { active = false }
                    return nil
                }
                guard !flags.isEmpty || event.keyCode >= 96 else { return event }   // need a modifier unless F-key
                onKey(Int(event.keyCode), flags)
                DispatchQueue.main.async { active = false }
                return nil
            }
        } else if !active, let m = context.coordinator.monitor {
            NSEvent.removeMonitor(m)
            context.coordinator.monitor = nil
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }
    final class Coordinator { var monitor: Any? }
}
