import SwiftUI
import Combine
import UniformTypeIdentifiers

/// The whole UI is one black surface flush with the top of the screen: flat top, rounded bottom.
/// It grows from the notch into the hover readout, a live-activity HUD, the banner, the shade or
/// the launcher, so the notch and whatever drops down always read as a single thing.
struct NotchView: View {
    @ObservedObject var state: IslandState
    let displayID: CGDirectDisplayID
    @ObservedObject var settings = AppSettings.shared
    @ObservedObject var updater = Updater.shared
    @State private var now = Date()
    private let clock = Timer.publish(every: 30, on: .main, in: .common).autoconnect()

    private var geo: NotchGeometry { state.geometry(for: displayID) }

    /// A window's worth of shadow: soft, mostly below the surface, a few points at the sides. None
    /// while the island is only the notch and its ears, which sit inside the menu bar.
    private func shadowOpacity(_ layout: IslandLayout) -> Double {
        guard settings.islandShadow else { return 0 }
        switch layout.mode {
        case .collapsed, .compact: return 0
        default: return 0.34
        }
    }

    var body: some View {
        surface
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .onReceive(clock) { now = $0 }
    }

    private var surface: some View {
        let g = geo
        let layout = state.layout(for: displayID)

        // The surface takes the height of the *current* state only, so it springs smoothly between
        // sizes while the outgoing state fades out on top of the incoming one (clipped by the shape)
        // instead of stacking above it and pushing it down.
        let shape = IslandSurfaceShape(radius: layout.cornerRadius, shoulder: layout.shoulderRadius)
        let usesGlassSurface = (layout.mode == .shade || layout.mode == .launcher || layout.mode == .smartTiling || layout.mode == .expanded || layout.mode == .securityAlert)
        let seasonal = settings.christmasThemeEnabled && layout.mode != .collapsed
        let showsTrim = seasonal && [.shade, .expanded, .launcher, .hello].contains(layout.mode)
        return IslandSurfaceLayout(mode: layout.mode) {
            content(layout, g)
        }
        .frame(width: layout.bodyWidth(g))
        .padding(.horizontal, layout.shoulderRadius)
        .background {
            ZStack {
                if seasonal {
                    Color.black
                    if showsTrim {
                        RadialGradient(colors: [.white.opacity(0.068), .clear],
                                       center: ChristmasPalette.lightSource, startRadius: 0,
                                       endRadius: layout.bodyWidth(g) * 0.48)
                    }
                } else if usesGlassSurface {
                    ZStack(alignment: .top) {
                        IslandGlassBackdrop()
                        Color.black.opacity(settings.translucentShade ? 0.64 : 0.84)
                        // Keep the top notch strip pure black so it melts invisibly into the hardware bezel.
                        LinearGradient(
                            colors: [.black, .black.opacity(0.92), .clear],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                        .frame(height: g.notchHeight + 28)
                    }
                } else {
                    Color.black
                }
                if showsTrim {
                    ChristmasTrim(notchWidth: g.hasNotch ? g.notchWidth : 0, notchHeight: g.notchHeight)
                        .id(layout.mode)
                        .padding(.horizontal, layout.shoulderRadius)
                }
            }
        }
        .environment(\.christmasAccent, seasonal ? ChristmasPalette.silver : nil)
        .clipShape(shape)
        .overlay {
            if layout.mode == .securityAlert, let alert = state.securityAlert {
                IslandSurfaceBorderShape(radius: layout.cornerRadius, shoulder: layout.shoulderRadius)
                    .stroke(
                        LinearGradient(colors: [alert.severity.tint.opacity(0.50), alert.severity.tint.opacity(0.18)],
                                       startPoint: .top, endPoint: .bottom),
                        lineWidth: 0.9
                    )
                    .allowsHitTesting(false)
            } else if layout.mode != .collapsed && layout.mode != .compact {
                IslandSurfaceBorderShape(radius: layout.cornerRadius, shoulder: layout.shoulderRadius)
                    .stroke(
                        LinearGradient(colors: [Color.white.opacity(seasonal ? 0.18 : (usesGlassSurface ? 0.16 : 0.05)), .white.opacity(0.08)],
                                       startPoint: .top, endPoint: .bottom),
                        lineWidth: 0.75
                    )
                    .allowsHitTesting(false)
            } else if !g.hasNotch {
                // Crisp subtle glass edge on external / non-notch displays so the resting pill reads cleanly.
                IslandSurfaceBorderShape(radius: layout.cornerRadius, shoulder: layout.shoulderRadius)
                    .stroke(Color.white.opacity(0.11), lineWidth: 0.6)
                    .allowsHitTesting(false)
            }
        }
        .background {
            // Cast the shadow from a standalone solid black shape behind the clipped surface so
            // CoreAnimation never re-rasterizes the full view subtree to build a shadow mask.
            if shadowOpacity(layout) > 0 {
                shape
                    .fill(Color.black)
                    .shadow(color: .black.opacity(shadowOpacity(layout)), radius: 12, y: 5)
            }
        }
        .background(
            GeometryReader { proxy in
                Color.clear
                    .onAppear { reportSurfaceSize(proxy.size) }
                    .onChange(of: proxy.size) { reportSurfaceSize($0) }
            }
        )
        .contentShape(shape)
        .onTapGesture {
            switch layout.mode {
            case .banner, .volume, .securityAlert: break    // interactive HUD / banner handles its own taps & buttons
            case .hello: state.dismissHello()
            case .faceScan: state.faceScan.cancelScan()
            case .activity:
                if state.activity?.kind == .update {
                    ActivityCenter.shared.dismiss(id: "update")
                    if let release = Updater.shared.activeAlertRelease {
                        UpdateAlertWindowController.shared.show(release: release, isPreview: Updater.shared.previewRelease != nil)
                    } else {
                        SettingsWindowController.shared.show(tab: "updates")
                    }
                } else {
                    state.activities.dismissByUser()
                }
            case .collapsed, .compact, .expanded: state.toggleShade(on: displayID)
            case .shade, .launcher, .smartTiling: break   // inner controls handle taps
            }
        }
        .onDrop(of: ShelfStore.acceptedDropTypes, isTargeted: Binding(
            get: { state.isDragTargeted && state.activeDisplayID == displayID },
            set: { state.setDragTargeted($0, on: displayID) }
        )) { providers in
            guard settings.airDropEnabled || settings.shelfEnabled || settings.securityGuardEnabled else { return false }
            ShelfStore.resolveDroppedURLs(from: providers) { urls, temps in
                state.setDragTargeted(false, on: displayID)
                guard !urls.isEmpty else { return }
                if !settings.airDropEnabled && !settings.shelfEnabled && settings.securityGuardEnabled {
                    for url in urls { SecurityShieldEngine.shared.scanFile(url, isManual: true) }
                } else if settings.airDropEnabled && !settings.shelfEnabled {
                    AirDropManager.shared.send(urls, temporaryURLs: temps)
                } else {
                    state.shelf.add(urls)
                    state.openShade(on: displayID, tab: .shelf)
                }
            }
            return true
        }
        .animation(Motion.spring, value: layout)
    }

    private func reportSurfaceSize(_ size: CGSize) {
        state.setRenderedSurfaceSize(size, for: displayID)
    }

    private func notchClearance(_ g: NotchGeometry) -> some View {
        Color.clear.frame(height: g.notchHeight)
    }

    @ViewBuilder
    private func content(_ layout: IslandLayout, _ g: NotchGeometry) -> some View {
        switch layout.mode {
        case .collapsed:
            Color.clear.frame(width: layout.bodyWidth(g), height: layout.compactHeight(g))
                .islandBranch(.collapsed)

        case .compact:
            ZStack {
                Color.clear.frame(height: layout.compactHeight(g))
                if layout.compactEars {
                    CompactEars(state: state, timer: state.timer, status: state.status, geo: g, layout: layout)
                }
            }
            .islandBranch(.compact)

        case .hello:
            VStack(spacing: 0) {
                notchClearance(g)
                HelloGreetingView(startedAt: state.helloStartedAt, nonce: state.helloNonce)
            }
            .islandBranch(.hello)

        case .faceScan:
            VStack(spacing: 0) {
                if g.hasNotch { notchClearance(g) }
                FaceScanView(engine: state.faceScan)
            }
            .islandBranch(.faceScan)

        case .volume:
            VStack(spacing: 0) {
                notchClearance(g)
                VolumeHUDView(volume: state.volume)
            }
            .islandBranch(.volume)

        case .activity:
            VStack(spacing: 0) {
                if !layout.isBatteryAlert || g.hasNotch { notchClearance(g) }
                if let a = state.activity {
                    ActivityHUD(activity: a).id(a.id).transition(.opacity)
                }
            }
            .islandBranch(.activity)

        case .securityAlert:
            VStack(spacing: 0) {
                notchClearance(g)
                if let alert = state.securityAlert {
                    SecurityAlertIslandView(engine: state.security, alert: alert)
                        .id(alert.id)
                        .transition(.opacity)
                }
            }
            .islandBranch(.securityAlert)

        case .banner:
            VStack(spacing: 0) {
                notchClearance(g)
                if let note = state.banner {
                    NotificationBannerView(
                        note: note,
                        queueCount: state.bannerQueueCount,
                        isHovered: state.isBannerHovered,
                        duration: state.bannerDuration,
                        onOpen: { state.openBanner() },
                        onDismiss: { state.dismissBanner() },
                        onOpenShade: { state.openShadeFromBanner() },
                        onMuteApp: { state.muteNotifications(for: note.bundleID, appName: note.appName) },
                        onCopyOTP: { code in state.copyOTP(code, dismissBannerAfter: true) },
                        onOpenURL: { url in state.openNotificationURL(url, note: note) }
                    )
                    .id(note.id)
                    .transition(.opacity)
                }
            }
            .islandBranch(.banner)

        case .expanded:
            VStack(spacing: 0) {
                notchClearance(g)
                expandedContent
            }
            .islandBranch(.expanded)

        case .smartTiling:
            VStack(spacing: 0) {
                notchClearance(g)
                SmartTilingIslandView(coordinator: state.smartTiling, displayID: displayID)
            }
            .islandBranch(.smartTiling)

        case .shade:
            VStack(spacing: 0) {
                notchClearance(g)
                ShadeContent(state: state)
            }
            .islandBranch(.shade)

        case .launcher:
            VStack(spacing: 0) {
                notchClearance(g)
                LauncherView(state: state, engine: state.launcher)
            }
            .islandBranch(.launcher)
        }
    }

    // MARK: Hover (expanded) content

    private var hasHoverCards: Bool {
        state.volumeHUDVisible
            || (settings.timerEnabled && state.timerActive)
            || (settings.calendarEnabled && state.calendar.next != nil)
            || state.media != nil
            || updater.available != nil
            || state.footerNotification != nil
            || state.hint != nil
    }

    private var expandedContent: some View {
        VStack(spacing: UI.stack) {
            if state.isDragTargeted && (settings.airDropEnabled || settings.shelfEnabled || settings.securityGuardEnabled) {
                IslandDropZonesView(state: state, displayID: displayID)
            } else {
                statusRow
                if state.volumeHUDVisible {
                    InlineVolumeRow(volume: state.volume)
                        .transition(.opacity)
                }
                if settings.timerEnabled, state.timerActive {
                    TimerCard(engine: state.timer)
                }
                if settings.calendarEnabled, state.calendar.next != nil {
                    CalendarRow(calendar: state.calendar)
                }
                if let media = state.media {
                    MediaCard(media: media, controller: state.mediaController)
                }
                if let release = updater.available {
                    updateRow(release)
                }
                if let note = state.footerNotification {
                    recentRow(note)
                } else if let hint = state.hint {
                    hintRow(hint)
                } else if !hasHoverCards {
                    HoverQuickStrip(volume: state.volume) {
                        state.openShade(on: displayID, tab: .controls)
                    }
                }
            }
        }
        .foregroundStyle(UI.primaryText)
        .padding(.horizontal, 12)
        .padding(.top, 6)
        .padding(.bottom, 10)
    }

    /// Compact, balanced Apple Native hover header: crisp time + date on the left; status badges,
    /// monochrome battery pill, Search, Inbox, and Control Center actions on the right.
    private var statusRow: some View {
        HStack(alignment: .center, spacing: 6) {
            VStack(alignment: .leading, spacing: 0.5) {
                Text(now, format: .dateTime.hour().minute())
                    .font(.system(size: 16.5, weight: .semibold, design: .rounded))
                    .tracking(-0.25)
                    .monospacedDigit()
                    .foregroundStyle(UI.primaryText)
                Text(now, format: .dateTime.weekday(.abbreviated).day().month(.abbreviated))
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(UI.secondaryText)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            if settings.indicatorsEnabled {
                IndicatorStrip(status: state.status, caffeine: state.caffeine, quiet: state.isQuiet)
            }
            BatteryBadge(status: state.status)
            IconButton(
                symbol: "magnifyingglass",
                size: 24,
                help: "Search (\(settings.hotkeyDescription))"
            ) {
                state.toggleLauncher()
            }
            notificationsButton
            IconButton(
                symbol: "slider.horizontal.3",
                size: 24,
                help: "Open Control Center"
            ) {
                state.openShade(on: displayID, tab: .controls)
            }
        }
        .padding(.horizontal, 2)
    }

    private var notificationsButton: some View {
        let count = state.unreadCount
        return IconButton(
            symbol: "bell.fill",
            size: 24,
            help: count > 0 ? "Open Inbox (\(count) unread)" : "Open Inbox"
        ) {
            state.openShade(on: displayID, tab: .notifications)
        }
        .overlay(alignment: .topTrailing) {
            if count > 0 {
                Text(count > 99 ? "99+" : "\(count)")
                    .font(.system(size: 7.5, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(UI.onActiveSurface)
                    .padding(.horizontal, 3.5)
                    .frame(minWidth: 13, minHeight: 13)
                    .background(UI.activeSurface, in: Capsule())
                    .offset(x: 3.5, y: -2.5)
            }
        }
    }

    private func recentRow(_ note: NotchNotification) -> some View {
        let hide = settings.privacyHideNotificationBody
        let line = hide
            ? note.headline
            : note.headline + (note.body.isEmpty ? "" : " · " + note.body)
        return HStack(spacing: 7) {
            Image(nsImage: note.icon)
                .resizable()
                .interpolation(.high)
                .frame(width: 20, height: 20)
                .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
            VStack(alignment: .leading, spacing: 0.5) {
                Text(note.sourceLabel.uppercased())
                    .font(.system(size: 8, weight: .semibold))
                    .tracking(0.55)
                    .foregroundStyle(UI.secondaryText)
                    .lineLimit(1)
                Text(line)
                    .font(UI.body(10.5))
                    .foregroundStyle(UI.primaryText.opacity(0.92))
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            if !hide, settings.notificationDetectOTP, let code = note.otpCode {
                Button { state.copyOTP(code) } label: {
                    Text(code)
                        .font(.system(size: 9, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(UI.onActiveSurface)
                        .padding(.horizontal, 6.5)
                        .frame(height: 18)
                        .background(UI.activeSurface, in: Capsule())
                }
                .buttonStyle(MonoPressableButtonStyle())
                .help("Copy verification code \(code)")
            } else {
                Text(NotificationBannerView.relative(note.date))
                    .font(UI.metaFont)
                    .foregroundStyle(UI.tertiaryText)
            }
            IconButton(symbol: "xmark", size: 17, help: "Clear") { state.clearLatest() }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(UI.tileFill, in: RoundedRectangle(cornerRadius: UI.tileRadius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: UI.tileRadius, style: .continuous).strokeBorder(UI.tileStroke, lineWidth: 0.7))
        .contentShape(Rectangle())
        .onTapGesture { state.open(note) }
    }

    /// A subtle, dismissible footer banner for permissions or setup tips.
    private func hintRow(_ hint: IslandHint) -> some View {
        let isAction = hint.settingsPane != nil
        let symbol = isAction ? "exclamationmark.triangle.fill" : "info.circle.fill"
        let shape = RoundedRectangle(cornerRadius: UI.tileRadius, style: .continuous)

        return HStack(spacing: 8) {
            Image(systemName: symbol)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(isAction ? UI.semanticWarning : UI.secondaryText)
                .frame(width: 22, height: 22)
                .background(UI.controlFill, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            Text(hint.text)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(UI.secondaryText)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            if let pane = hint.settingsPane {
                PillButton(title: "Settings", small: true, help: "Open System Settings") {
                    PrivacyPane.open(pane)
                }
            }
            IconButton(symbol: "xmark", size: 19, help: "Dismiss") { state.dismissHint() }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 7)
        .background(UI.tileFill, in: shape)
        .overlay(shape.strokeBorder(UI.tileStroke, lineWidth: 0.7))
        .contentShape(shape)
        .onTapGesture { if let pane = hint.settingsPane { PrivacyPane.open(pane) } }
        .help(isAction ? "\(hint.text) Click to open System Settings." : hint.text)
    }

    /// A newer release is out; lets the user update in one click or inspect release notes.
    private func updateRow(_ release: AppRelease) -> some View {
        let shape = RoundedRectangle(cornerRadius: UI.tileRadius, style: .continuous)
        return HStack(spacing: 8) {
            Image(systemName: "arrow.down.circle.fill")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(UI.primaryText)
                .frame(width: 22, height: 22)
                .background(UI.controlFill, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            VStack(alignment: .leading, spacing: 1) {
                Text("Update Available · v\(release.version)")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(UI.primaryText)
                    .lineLimit(1)
                Text("Click for release notes or update in place")
                    .font(UI.metaFont)
                    .foregroundStyle(UI.secondaryText)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            PillButton(title: "Update", symbol: "arrow.down.circle.fill", prominent: true, small: true,
                       help: "Download and install KramaIsland \(release.version)") {
                Updater.shared.triggerPrimaryUpdateAction()
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 7)
        .background(UI.tileFill, in: shape)
        .overlay(shape.strokeBorder(UI.tileStroke, lineWidth: 0.7))
        .contentShape(shape)
        .onTapGesture { UpdateAlertWindowController.shared.show(release: release, isPreview: false) }
        .help("View what's new in KramaIsland \(release.version)")
    }
}

// MARK: - Compact ears

/// Compact notch view:
/// - On notched MacBooks: sleek balanced 34 pt ears flanking the hardware camera cutout.
/// - On non-notch Macs & external displays: a unified Dynamic Island pill using the center space
///   for the live track title, timer, or active status.
struct CompactEars: View {
    @ObservedObject var state: IslandState
    @ObservedObject var timer: TimerEngine
    @ObservedObject var status: SystemStatus
    let geo: NotchGeometry
    let layout: IslandLayout

    var body: some View {
        let h = layout.compactHeight(geo)
        let earW = layout.effectiveEarWidth(geo)
        Group {
            if geo.hasNotch {
                HStack(spacing: 0) {
                    leftEar.frame(width: earW, height: h)
                    Spacer().frame(width: geo.notchWidth)
                    rightEar.frame(width: earW, height: h)
                }
            } else {
                HStack(spacing: 8) {
                    leftEar
                    nonNotchCenter
                    Spacer(minLength: 4)
                    rightEar
                }
                .padding(.horizontal, 10)
                .frame(height: h)
            }
        }
        .foregroundStyle(.white)
    }

    @ViewBuilder private var nonNotchCenter: some View {
        if let media = state.media {
            Text(media.title.isEmpty ? media.platformName : media.title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.white.opacity(media.isPlaying ? 0.94 : 0.65))
                .lineLimit(1)
        } else if let sticky = state.stickyActivity {
            Text(sticky.title)
                .font(.system(size: 11, weight: .semibold))
                .lineLimit(1)
        } else if timer.isActive {
            Text("Timer")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(UI.timer)
                .lineLimit(1)
        } else if let focus = status.focusName {
            Text(focus)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(UI.focus)
                .lineLimit(1)
        } else if status.micInUse {
            Text("Mic Live")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(UI.mic)
                .lineLimit(1)
        } else if status.cameraInUse {
            Text("Camera")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(UI.camera)
                .lineLimit(1)
        } else if AppSettings.shared.notificationUnreadDot, state.hasNotifications {
            Text("\(state.unreadCount) Alert\(state.unreadCount == 1 ? "" : "s")")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.white.opacity(0.88))
                .lineLimit(1)
        }
    }

    @ViewBuilder private var leftEar: some View {
        if let media = state.media {
            let artSize: CGFloat = geo.hasNotch ? 20 : 18
            ZStack(alignment: .bottomTrailing) {
                ArtworkView(image: media.artwork, size: artSize, radius: 5, fallbackIcon: media.icon)
                if media.artwork != nil {
                    Image(nsImage: media.icon)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: 9, height: 9)
                        .background(Color.black, in: Circle().inset(by: -1))
                        .offset(x: 2, y: 2)
                }
            }
        } else if let sticky = state.stickyActivity {
            if let image = sticky.image {
                Image(nsImage: image).resizable().frame(width: 18, height: 18)
            } else {
                earGlyph(sticky.symbol, sticky.tint)
            }
        } else if timer.isActive {
            TimerRing(progress: timer.progress, size: 16, lineWidth: 2.5)
        } else if status.focusName != nil {
            earGlyph("moon.fill", UI.focus)
        } else if status.micInUse {
            earGlyph("mic.fill", UI.mic)
        } else if status.cameraInUse {
            earGlyph("video.fill", UI.camera)
        } else if AppSettings.shared.notificationUnreadDot, state.hasNotifications {
            earGlyph("bell.badge.fill", UI.danger)
        }
    }

    @ViewBuilder private var rightEar: some View {
        if let media = state.media {
            LevelMeter(playing: media.isPlaying, tint: ArtworkPalette.color(for: media.artwork) ?? .white)
        } else if let sticky = state.stickyActivity {
            ActivityRing(progress: sticky.progress, tint: sticky.tint, size: 16)
                .help(sticky.title + (sticky.subtitle.isEmpty ? "" : " · " + sticky.subtitle))
        } else if timer.isActive {
            Text(timer.display)
                .font(UI.numeral(9.5))
                .foregroundStyle(UI.timer)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        } else if status.micInUse || status.cameraInUse || status.focusName != nil {
            HStack(spacing: 4) {
                if status.micInUse { Circle().fill(UI.mic).frame(width: 7, height: 7) }
                if status.cameraInUse { Circle().fill(UI.camera).frame(width: 7, height: 7) }
                if status.focusName != nil {
                    Image(systemName: "moon.fill").font(.system(size: 8.5, weight: .semibold)).foregroundStyle(UI.focus)
                }
            }
        } else if AppSettings.shared.notificationUnreadDot, state.hasNotifications {
            Text(state.unreadCount > 9 ? "9+" : "\(state.unreadCount)")
                .font(.system(size: 9, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.white)
                .padding(.horizontal, 5.5)
                .frame(minWidth: 16, minHeight: 16)
                .background(UI.danger, in: Capsule())
        }
    }

    private func earGlyph(_ symbol: String, _ tint: Color) -> some View {
        Image(systemName: symbol).font(.system(size: 11, weight: .semibold)).foregroundStyle(tint)
    }
}

/// Mic / Camera / Focus / Awake chips for the hover row. Full labels when there is room for them,
/// icon-only when three or more are lit, so a label like "Do Not Disturb" is never cut short.
struct IndicatorStrip: View {
    @ObservedObject var status: SystemStatus
    @ObservedObject var caffeine: Caffeine
    var quiet = false

    private struct Indicator: Identifiable {
        let id: String      // symbol
        let text: String
        let tint: Color
    }

    private var indicators: [Indicator] {
        var out: [Indicator] = []
        if status.micInUse { out.append(Indicator(id: "mic.fill", text: "Mic", tint: UI.mic)) }
        if status.cameraInUse { out.append(Indicator(id: "video.fill", text: "Camera", tint: UI.camera)) }
        if let f = status.focusName { out.append(Indicator(id: "moon.fill", text: f, tint: UI.focus)) }
        if quiet { out.append(Indicator(id: "bell.slash.fill", text: "Quiet", tint: .white)) }
        if caffeine.isOn { out.append(Indicator(id: "cup.and.saucer.fill", text: "Awake", tint: UI.mic)) }
        return out
    }

    var body: some View {
        let items = indicators
        HStack(spacing: 5) {
            ForEach(items) { item in
                // Quiet gives up its label first, so the clock beside it keeps its line.
                StatusPill(symbol: item.id, text: item.text, tint: item.tint,
                           iconOnly: items.count > 2 || (items.count > 1 && item.id == "bell.slash.fill"))
            }
        }
    }
}

// MARK: - Surface layout and transitions

/// Tags each state's content so the surface layout knows which one is current.
private struct SurfaceModeKey: LayoutValueKey {
    static let defaultValue: IslandMode? = nil
}

/// Stacks every state's content from the top (outgoing and incoming overlap during a transition)
/// and sizes itself to the current state alone. The content is offered the same space as before,
/// so nothing inside reflows; only the surface's own height changes, and it springs.
struct IslandSurfaceLayout: Layout {
    var mode: IslandMode

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let current = subviews.last(where: { $0[SurfaceModeKey.self] == mode }) ?? subviews.last else {
            return .zero
        }
        let size = current.sizeThatFits(proposal)
        return CGSize(width: proposal.width ?? size.width, height: size.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for sub in subviews {
            sub.place(at: CGPoint(x: bounds.midX, y: bounds.minY), anchor: .top,
                      proposal: ProposedViewSize(width: bounds.width, height: proposal.height))
        }
    }
}

/// Lightweight GPU-composited content reveal: opacity + top-anchored scale with no offscreen
/// blur filter, so the island expands and collapses smoothly at 120 fps.
private struct IslandReveal: ViewModifier {
    let shown: Bool

    func body(content: Content) -> some View {
        content
            .opacity(shown ? 1 : 0)
            .scaleEffect(shown ? 1 : 0.96, anchor: .top)
    }
}

extension AnyTransition {
    static var islandContent: AnyTransition {
        if Motion.reduce { return .opacity }
        let reveal = AnyTransition.modifier(active: IslandReveal(shown: false), identity: IslandReveal(shown: true))
        return .asymmetric(
            insertion: reveal.animation(.spring(response: 0.30, dampingFraction: 0.86)),
            removal: reveal.animation(.easeOut(duration: 0.12)))
    }
}

private extension View {
    /// Marks the root of one state's content: tagged for the surface layout, with the reveal transition.
    func islandBranch(_ mode: IslandMode) -> some View {
        layoutValue(key: SurfaceModeKey.self, value: mode)
            .transition(.islandContent)
    }
}

/// The black surface: flush with the top bezel with smooth concave top shoulders and rounded
/// bottom corners, matching the real MacBook Pro notch profile.
struct IslandSurfaceShape: Shape {
    var radius: CGFloat
    var shoulder: CGFloat = 6

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(radius, shoulder) }
        set { radius = newValue.first; shoulder = newValue.second }
    }

    func path(in rect: CGRect) -> Path {
        let s = max(0, min(shoulder, rect.width / 6, rect.height / 3))
        let innerMinX = rect.minX + s
        let innerMaxX = rect.maxX - s
        let r = max(0, min(radius, (innerMaxX - innerMinX) / 2, rect.height - s))

        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.minY))
        p.addQuadCurve(to: CGPoint(x: innerMinX, y: rect.minY + s),
                       control: CGPoint(x: innerMinX, y: rect.minY))
        p.addLine(to: CGPoint(x: innerMinX, y: rect.maxY - r))
        p.addQuadCurve(to: CGPoint(x: innerMinX + r, y: rect.maxY),
                       control: CGPoint(x: innerMinX, y: rect.maxY))
        p.addLine(to: CGPoint(x: innerMaxX - r, y: rect.maxY))
        p.addQuadCurve(to: CGPoint(x: innerMaxX, y: rect.maxY - r),
                       control: CGPoint(x: innerMaxX, y: rect.maxY))
        p.addLine(to: CGPoint(x: innerMaxX, y: rect.minY + s))
        p.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.minY),
                       control: CGPoint(x: innerMaxX, y: rect.minY))
        p.closeSubpath()
        return p
    }
}

/// Open-top perimeter path for stroking only the visible side and bottom curves without drawing
/// a seam along the top screen bezel.
struct IslandSurfaceBorderShape: Shape {
    var radius: CGFloat
    var shoulder: CGFloat = 6

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(radius, shoulder) }
        set { radius = newValue.first; shoulder = newValue.second }
    }

    func path(in rect: CGRect) -> Path {
        let inset: CGFloat = 0.5
        let s = max(0, min(shoulder, rect.width / 6, rect.height / 3))
        let innerMinX = rect.minX + s + inset
        let innerMaxX = rect.maxX - s - inset
        let bottom = rect.maxY - inset
        let r = max(0, min(radius - inset, (innerMaxX - innerMinX) / 2, bottom - s))

        var p = Path()
        p.move(to: CGPoint(x: rect.minX + inset, y: rect.minY))
        p.addQuadCurve(to: CGPoint(x: innerMinX, y: rect.minY + s),
                       control: CGPoint(x: innerMinX, y: rect.minY))
        p.addLine(to: CGPoint(x: innerMinX, y: bottom - r))
        p.addQuadCurve(to: CGPoint(x: innerMinX + r, y: bottom),
                       control: CGPoint(x: innerMinX, y: bottom))
        p.addLine(to: CGPoint(x: innerMaxX - r, y: bottom))
        p.addQuadCurve(to: CGPoint(x: innerMaxX, y: bottom - r),
                       control: CGPoint(x: innerMaxX, y: bottom))
        p.addLine(to: CGPoint(x: innerMaxX, y: rect.minY + s))
        p.addQuadCurve(to: CGPoint(x: rect.maxX - inset, y: rect.minY),
                       control: CGPoint(x: innerMaxX, y: rect.minY))
        return p
    }
}

struct BatteryBadge: View {
    @ObservedObject var status: SystemStatus

    var body: some View {
        let info = status.battery
        if info.hasInternalBattery {
            Button {
                PrivacyPane.open(PrivacyPane.battery)
            } label: {
                HStack(spacing: 5) {
                    BatteryGauge(percent: info.percent, state: info.powerState, tint: info.gaugeTint(), width: 19)
                    Text("\(info.percent)%")
                        .font(UI.numeral(10.5))
                        .monospacedDigit()
                        .foregroundStyle(UI.primaryText)
                }
                .padding(.horizontal, 8)
                .frame(height: 24)
                .background(UI.controlFill, in: Capsule())
            }
            .buttonStyle(MonoPressableButtonStyle())
            .accessibilityLabel("Battery Settings")
            .accessibilityValue("\(info.percent)%, \(info.powerState.rawValue)")
            .help(tooltip(for: info))
        }
    }

    private func tooltip(for info: Battery.Info) -> String {
        var parts = ["\(info.powerState.rawValue) · \(info.percent)%"]
        if !info.detailText.isEmpty { parts.append(info.detailText) }
        if let maxCap = info.maxCapacityPercent {
            if let cyc = info.cycleCount {
                parts.append("Health \(maxCap)% (\(cyc) cycles)")
            } else {
                parts.append("Health \(maxCap)%")
            }
        }
        return parts.joined(separator: " · ")
    }

}

/// Minimal monochrome glanceable footer shown inside the Hover Island when no media/timer/calendar
/// card is active: observes live CoreAudio state for instant mute feedback and 1-click Control Center access.
private struct HoverQuickStrip: View {
    @ObservedObject var volume: VolumeController
    let onOpenControlCenter: () -> Void
    @State private var volumeHovering = false

    var body: some View {
        VStack(spacing: 7) {
            HairlineDivider()
            HStack(spacing: 8) {
                Button {
                    Feedback.tap()
                    volume.toggleMute(showHUD: false)
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: volume.isMuted ? "speaker.slash.fill" : volume.deviceSymbol)
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(volume.isMuted ? UI.semanticCritical : UI.secondaryText)
                        Text(volume.deviceName)
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(volumeHovering ? UI.primaryText : UI.secondaryText)
                            .lineLimit(1)
                        Text("·")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(UI.tertiaryText)
                        Text(volume.isMuted ? "Muted" : "\(Int((volume.effectiveVolume * 100).rounded()))%")
                            .font(.system(size: 10, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(volume.isMuted ? UI.semanticCritical : UI.primaryText.opacity(0.88))
                    }
                    .padding(.horizontal, 8)
                    .frame(height: 22)
                    .background(volumeHovering ? UI.tileHoverFill : UI.tileFill, in: Capsule())
                    .overlay(
                        Capsule().strokeBorder(
                            volumeHovering ? Color.white.opacity(0.14) : UI.tileStroke,
                            lineWidth: 0.6
                        )
                    )
                    .contentShape(Capsule())
                }
                .buttonStyle(MonoPressableButtonStyle())
                .onHover { volumeHovering = $0 }
                .animation(UI.smoothTransition, value: volumeHovering)
                .help(volume.isMuted ? "Unmute \(volume.deviceName)" : "Mute \(volume.deviceName)")

                Spacer(minLength: 4)

                PillButton(
                    title: "Control Center",
                    symbol: "chevron.down",
                    small: true,
                    help: "Expand full Control Center",
                    action: onOpenControlCenter
                )
            }
        }
    }
}

/// Real macOS frosted dark glassmorphism backdrop for the open Control Center & Launcher surfaces.
private struct IslandGlassBackdrop: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .hudWindow
        view.blendingMode = .behindWindow
        view.state = .active
        view.appearance = NSAppearance(named: .darkAqua)
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = .hudWindow
        nsView.state = .active
    }
}
