import Combine
import SwiftUI

/// Apple Native Monochrome Horizontal Control Center rendered inside the Dynamic Island.
///
/// Organizes controls into a compact header (`Controls` | `Shelf` | `Inbox`), two balanced columns
/// in horizontal mode (`>= 540 pt`) with graceful single-column fallback, shared visual surfaces
/// instead of fragmented micro-cards, and an expandable `More Controls` disclosure so secondary
/// hardware and productivity controls stay 1 click away without overcrowding the primary view.
struct ShadeContent: View {
    @ObservedObject var state: IslandState
    @ObservedObject var settings = AppSettings.shared
    @ObservedObject var updater = Updater.shared
    @ObservedObject var shelf: ShelfStore
    @ObservedObject var clipboard: ClipboardHistory
    @ObservedObject var calendar: CalendarModule
    @ObservedObject var faceScan: FaceScanEngine
    @ObservedObject var status: SystemStatus
    @ObservedObject var notificationWatcher: NotificationWatcher
    @ObservedObject private var brightness = DisplayBrightnessController.shared
    @ObservedObject private var keyboardLight = KeyboardBacklightController.shared
    @ObservedObject private var bluetooth = BluetoothControlManager.shared
    @ObservedObject private var networkVPN = NetworkAndVPNMonitor.shared
    @ObservedObject private var quickFiles = QuickFilesStore.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var now = Date()
    @State private var copied: String?
    @State private var resizeHovering = false
    @State private var resizeStartSize: CGSize?
    @State private var contentHeight: CGFloat = 300
    @State private var showBatteryDetails = false
    @State private var showMoreControls = false
    @State private var showBluetoothDevices = false
    private let clock = Timer.publish(every: 30, on: .main, in: .common).autoconnect()

    init(state: IslandState) {
        self.state = state
        self.shelf = state.shelf
        self.clipboard = state.clipboard
        self.calendar = state.calendar
        self.faceScan = state.faceScan
        self.status = state.status
        self.notificationWatcher = state.notificationWatcher
    }

    private var isPrivateLocked: Bool {
        settings.faceScanEnabled && settings.faceScanPrivacyLock && !faceScan.isPrivacyUnlocked
    }

    private var availableTabs: [ShadeTab] {
        var tabs: [ShadeTab] = [.controls, .shelf]
        if settings.notificationsEnabled { tabs.append(.notifications) }
        return tabs
    }

    private var effectiveTab: ShadeTab {
        availableTabs.contains(state.shadeTab) ? state.shadeTab : .controls
    }

    private var transitionAnimation: Animation {
        (reduceMotion || Motion.reduce) ? .easeInOut(duration: 0.10) : Motion.quick
    }

    var body: some View {
        let activeDisplayID = state.activeDisplayID
        let activeGeo = state.geometry(for: activeDisplayID)
        let activeLayout = state.layout(for: activeDisplayID)
        let activeSize = settings.sizeProfile(forDisplayID: activeDisplayID)
        let bodyW = activeLayout.bodyWidth(activeGeo)
        let isHorizontal = bodyW >= 480
        let scrollH = activeLayout.shadeScrollHeight(activeGeo)
        let isTallerThanDefault = activeSize.clampedHeight > IslandLayout.defaultShadeHeight + 1

        VStack(spacing: 6) {
            headerBar(isHorizontal: isHorizontal)

            if !isHorizontal, availableTabs.count > 1 {
                tabSegmentedBar
            }

            ScrollView {
                Group {
                    switch effectiveTab {
                    case .controls:
                        controlsWorkspace(isHorizontal: isHorizontal)
                    case .shelf:
                        shelfAndClipboardWorkspace(isHorizontal: isHorizontal)
                    case .notifications:
                        notificationsWorkspace(isHorizontal: isHorizontal)
                    }
                }
                .padding(.bottom, 1)
                .background(
                    GeometryReader { proxy in
                        Color.clear
                            .onAppear { contentHeight = proxy.size.height }
                            .onChange(of: proxy.size.height) { contentHeight = $0 }
                    }
                )
                .animation(transitionAnimation, value: effectiveTab)
            }
            .frame(height: isTallerThanDefault ? scrollH : min(scrollH, max(120, contentHeight)))
            .scrollIndicators(.never)
        }
        .padding(.horizontal, 10)
        .padding(.top, 2)
        .padding(.bottom, 10)
        .frame(maxWidth: .infinity)
        .foregroundStyle(UI.primaryText)
        .overlay(alignment: .bottomTrailing) { resizeGrip }
        .onReceive(clock) { now = $0 }
        .onAppear {
            brightness.refresh()
            keyboardLight.refresh()
            bluetooth.refresh()
            state.volume.refreshAudioDevices()
            quickFiles.refresh()
            if effectiveTab == .notifications { state.refreshNotifications() }
            if showMoreControls { networkVPN.startLive() }
        }
        .onChange(of: state.shadeTab) { tab in
            if tab == .notifications {
                state.refreshNotifications()
            }
        }
        .onChange(of: showMoreControls) { expanded in
            if expanded {
                brightness.refresh()
                keyboardLight.refresh()
                bluetooth.refresh()
                networkVPN.startLive()
            } else {
                networkVPN.stopLive()
            }
        }
        .onDisappear {
            networkVPN.stopLive()
        }
    }

    // MARK: - Compact Native Header

    private func headerBar(isHorizontal: Bool) -> some View {
        HStack(alignment: .center, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(now, format: .dateTime.hour().minute())
                    .font(UI.windowTitle)
                    .tracking(-0.2)
                    .monospacedDigit()
                    .foregroundStyle(UI.primaryText)
                Text(now, format: .dateTime.weekday(.abbreviated).day().month(.abbreviated))
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(UI.secondaryText)
                    .lineLimit(1)
            }
            .contentShape(Rectangle())
            .onTapGesture { state.closeShade() }
            .help("Click to collapse Control Center")
            .accessibilityLabel("Collapse Control Center")

            if isHorizontal, availableTabs.count > 1 {
                Spacer(minLength: 4)
                tabSegmentedBar
                Spacer(minLength: 4)
            } else {
                Spacer(minLength: 4)
            }

            HStack(spacing: 5) {
                if let release = updater.available {
                    PillButton(
                        title: "Update",
                        symbol: "arrow.down.circle.fill",
                        prominent: true,
                        small: true,
                        help: "KramaIsland \(release.version) is available — view release notes"
                    ) {
                        state.closeShade()
                        UpdateAlertWindowController.shared.show(release: release, isPreview: false)
                    }
                }
                IconButton(
                    symbol: "magnifyingglass",
                    size: UI.headerButtonSize,
                    help: "Search (\(settings.hotkeyDescription))"
                ) {
                    state.openLauncherFromShade()
                }
                powerMenuButton
                IconButton(
                    symbol: "gearshape.fill",
                    size: UI.headerButtonSize,
                    help: "Settings"
                ) {
                    SettingsWindowController.shared.show()
                }
            }
        }
        .padding(.horizontal, 2)
    }

    private var powerMenuButton: some View {
        Menu {
            Button {
                state.closeShade()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.10) {
                    FaceScanEngine.shared.activatePrivacyShield()
                }
            } label: {
                Label("Lock with Dynamic Island (⌃⌥L)", systemImage: "lock.shield.fill")
            }
            Divider()
            Button {
                state.closeShade()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { QuickSystem.lockScreen() }
            } label: {
                Label("macOS Lock Screen", systemImage: "lock.fill")
            }
            Button {
                state.closeShade()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { QuickSystem.sleepMac() }
            } label: {
                Label("Sleep Mac", systemImage: "moon.zzz.fill")
            }
        } label: {
            Image(systemName: "power")
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(Color.white.opacity(0.84))
                .frame(width: UI.headerButtonSize, height: UI.headerButtonSize)
                .background(UI.controlFill, in: Circle())
                .overlay(Circle().strokeBorder(Color.white.opacity(0.06), lineWidth: 0.6))
                .contentShape(Circle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Power: Lock Screen, Sleep, or Privacy Shield")
        .accessibilityLabel("Power options")
    }

    private var tabSegmentedBar: some View {
        HStack(spacing: 2) {
            ForEach(availableTabs) { tab in
                tabSegmentButton(tab)
            }
        }
        .padding(2)
        .background(Color.white.opacity(0.055), in: Capsule())
        .overlay(Capsule().strokeBorder(Color.white.opacity(0.08), lineWidth: 0.65))
    }

    private func tabSegmentButton(_ tab: ShadeTab) -> some View {
        let selected = effectiveTab == tab
        let badgeCount: Int = {
            switch tab {
            case .controls:      return 0
            case .shelf:         return shelf.items.count
            case .notifications: return state.unreadCount
            }
        }()
        let pillFill: Color = selected ? Color.white.opacity(0.16) : .clear
        let pillBorder: Color = selected ? Color.white.opacity(0.18) : .clear
        let badgeFill: Color = selected ? Color.white.opacity(0.90) : Color.white.opacity(0.14)
        let badgeText: Color = selected ? UI.onActiveSurface : UI.primaryText

        let shortcutKey: KeyEquivalent = {
            switch tab {
            case .controls:      return "1"
            case .shelf:         return "2"
            case .notifications: return "3"
            }
        }()

        return Button {
            Feedback.tap()
            withAnimation(transitionAnimation) { state.shadeTab = tab }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: tabSymbol(tab))
                    .font(.system(size: 8.5, weight: .semibold))
                Text(tabTitle(tab))
                    .font(.system(size: 9.5, weight: selected ? .semibold : .medium))
                    .lineLimit(1)
                    .fixedSize()
                if tab != .controls, badgeCount > 0 {
                    Text("\(badgeCount)")
                        .font(.system(size: 8, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(badgeText)
                        .padding(.horizontal, 4)
                        .padding(.vertical, 0.5)
                        .background(badgeFill, in: Capsule())
                } else if tab == .controls, state.timer.isActive {
                    Circle()
                        .fill(UI.primaryText)
                        .frame(width: 4, height: 4)
                }
            }
            .foregroundStyle(selected ? UI.primaryText : UI.secondaryText)
            .padding(.horizontal, 7.5)
            .frame(height: 19)
            .background(pillFill, in: Capsule())
            .overlay(Capsule().strokeBorder(pillBorder, lineWidth: 0.6))
            .contentShape(Capsule())
        }
        .buttonStyle(MonoPressableButtonStyle())
        .keyboardShortcut(shortcutKey, modifiers: [.command])
        .help("\(tabTitle(tab)) (⌘\(String(shortcutKey.character)))")
        .accessibilityLabel(tabTitle(tab))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func tabTitle(_ tab: ShadeTab) -> String {
        switch tab {
        case .controls:      return "Controls"
        case .shelf:         return "Shelf"
        case .notifications: return "Inbox"
        }
    }

    private func tabSymbol(_ tab: ShadeTab) -> String {
        switch tab {
        case .controls:      return "slider.horizontal.3"
        case .shelf:         return "tray.full.fill"
        case .notifications: return "bell.fill"
        }
    }

    // MARK: - Tab 1: Horizontal Controls (2 Balanced Monochrome Columns)

    @ViewBuilder
    private func controlsWorkspace(isHorizontal: Bool) -> some View {
        if isHorizontal {
            HStack(alignment: .top, spacing: UI.columnGap) {
                leftControlColumn
                    .frame(maxWidth: .infinity)
                rightControlColumn
                    .frame(maxWidth: .infinity)
            }
        } else {
            VStack(spacing: UI.stack) {
                leftControlColumn
                rightControlColumn
            }
        }
    }

    private var leftControlColumn: some View {
        VStack(spacing: UI.stack) {
            if settings.quickTogglesEnabled {
                QuickControlsSurface(
                    state: state,
                    status: status,
                    bluetooth: bluetooth,
                    networkVPN: networkVPN,
                    volume: state.volume,
                    showMoreControls: $showMoreControls,
                    showBluetoothDevices: $showBluetoothDevices,
                    transitionAnimation: transitionAnimation
                )
            }
            if state.showMirror {
                CameraMirrorView()
                    .frame(height: 148)
                    .clipShape(RoundedRectangle(cornerRadius: UI.cardRadius, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: UI.cardRadius, style: .continuous)
                            .strokeBorder(UI.cardEdge, lineWidth: 0.85)
                    )
                    .transition(.opacity)
            }
            if settings.batteryAlertsEnabled, status.battery.hasInternalBattery {
                shadeBatteryCard
            }
        }
    }

    private var rightControlColumn: some View {
        VStack(spacing: UI.stack) {
            if brightness.isSupported || keyboardLight.isSupported {
                BrightnessSurface(brightness: brightness, keyboard: keyboardLight)
            }
            if let media = state.media {
                ShadeMediaCard(media: media, controller: state.mediaController)
                    .transition(.opacity)
            } else if settings.volumeHUDEnabled {
                ShadeVolumeCard(volume: state.volume)
            }
            if settings.timerEnabled {
                TimerCard(engine: state.timer)
            }
            if settings.calendarEnabled, calendar.next != nil || calendar.canAsk {
                CalendarRow(calendar: calendar)
            }
        }
    }

    // MARK: - Tab 2: Shelf & Productivity Hub

    @ViewBuilder
    private func shelfAndClipboardWorkspace(isHorizontal: Bool) -> some View {
        let showShelf = settings.airDropEnabled || settings.shelfEnabled
        let showClips = settings.clipboardEnabled

        if isHorizontal {
            HStack(alignment: .top, spacing: UI.columnGap) {
                VStack(spacing: UI.stack) {
                    if showShelf {
                        ShelfStrip(shelf: shelf) { state.closeShade() }
                    }
                    QuickFilesCard(store: quickFiles, shelf: shelf) { state.closeShade() }
                }
                .frame(maxWidth: .infinity)

                VStack(spacing: UI.stack) {
                    QuickAppsLauncherStrip(state: state)
                    if showClips {
                        if isPrivateLocked {
                            facePrivacyGateCard(compact: true)
                        } else {
                            clipboardSection
                        }
                    }
                }
                .frame(maxWidth: .infinity)
            }
        } else {
            VStack(spacing: UI.stack) {
                QuickAppsLauncherStrip(state: state)
                if showShelf {
                    ShelfStrip(shelf: shelf) { state.closeShade() }
                }
                QuickFilesCard(store: quickFiles, shelf: shelf) { state.closeShade() }
                if showClips {
                    if isPrivateLocked {
                        facePrivacyGateCard(compact: false)
                    } else {
                        clipboardSection
                    }
                }
            }
        }
    }

    // MARK: - Tab 3: Notifications Inbox

    @ViewBuilder
    private func notificationsWorkspace(isHorizontal: Bool) -> some View {
        if isPrivateLocked {
            facePrivacyGateCard(compact: !isHorizontal)
        } else if state.hasNotifications {
            NotificationHubSection(state: state, isHorizontal: isHorizontal)
        } else {
            notificationsEmptyCard
        }
    }

    // MARK: - Battery Status Surface (Monochrome + Minimal Semantic Critical/Charging)

    private var shadeBatteryCard: some View {
        let info = status.battery
        // Monochrome by default; semantic color only for critical/warning/active-charging states.
        let statusAccent: Color = {
            if info.percent <= 20 && !info.onAC { return UI.semanticCritical }
            if info.isLowPowerMode || (info.percent <= 30 && !info.onAC) { return UI.semanticWarning }
            if info.onAC && info.percent < 100 { return UI.semanticPositive }
            return UI.trackFill
        }()

        return VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .center, spacing: 7) {
                Image(systemName: BatteryBadge.symbol(percent: info.percent, onAC: info.onAC, isOptimizedHold: info.isOptimizedHold))
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(statusAccent)
                    .frame(width: 22, height: 22)
                    .background(UI.tileFill, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(UI.tileStroke, lineWidth: 0.6)
                    )

                VStack(alignment: .leading, spacing: 0.5) {
                    HStack(spacing: 4) {
                        Text("\(info.percent)%")
                            .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(UI.primaryText)
                        Text(info.statusLabel)
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(info.isLowPowerMode ? UI.semanticWarning : UI.secondaryText)
                            .lineLimit(1)
                            .minimumScaleFactor(0.88)
                    }
                    if !info.detailText.isEmpty {
                        Text(info.detailText)
                            .font(UI.metaFont)
                            .foregroundStyle(UI.tertiaryText)
                            .lineLimit(1)
                            .help(info.detailText)
                    }
                }

                Spacer(minLength: 3)

                VStack(alignment: .trailing, spacing: 0.5) {
                    if let maxCap = info.maxCapacityPercent {
                        Text("\(maxCap)% Health")
                            .font(.system(size: 9, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(maxCap < 80 ? UI.semanticWarning : UI.secondaryText)
                            .lineLimit(1)
                            .minimumScaleFactor(0.88)
                    }
                    if let cyc = info.cycleCount {
                        Text("\(cyc) cycles")
                            .font(.system(size: 8.5, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(UI.tertiaryText)
                    }
                }

                IconButton(
                    symbol: showBatteryDetails ? "chevron.up" : "chevron.down",
                    size: UI.compactButtonSize,
                    help: showBatteryDetails ? "Hide battery details" : "Show detailed battery health & power actions"
                ) {
                    Feedback.tap()
                    withAnimation(transitionAnimation) { showBatteryDetails.toggle() }
                }
            }

            TrackBar(
                fraction: Double(min(max(info.percent, 0), 100)) / 100.0,
                tint: statusAccent,
                height: 2.5
            )

            if showBatteryDetails {
                VStack(alignment: .leading, spacing: 7) {
                    HairlineDivider()
                    HStack(spacing: 6) {
                        batterySpecPill(label: "Condition", value: info.condition)
                        if let w = info.adapterWatts, w > 0 {
                            batterySpecPill(label: "Adapter", value: "\(w)W")
                        } else {
                            batterySpecPill(label: "Power", value: info.onAC ? "AC" : "Battery")
                        }
                        batterySpecPill(
                            label: "Mode",
                            value: info.isLowPowerMode ? "Low Power" : (info.isOptimizedHold ? "On Hold" : "Normal")
                        )
                    }
                    HStack(spacing: 5) {
                        PillButton(title: "Lock", symbol: "lock.fill", small: true, help: "Lock MacBook screen") {
                            state.closeShade()
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { QuickSystem.lockScreen() }
                        }
                        PillButton(title: "Sleep", symbol: "moon.zzz.fill", small: true, help: "Put MacBook to sleep") {
                            state.closeShade()
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { QuickSystem.sleepMac() }
                        }
                        Spacer(minLength: 4)
                        PillButton(title: "Settings", symbol: "gearshape", small: true, help: "Open macOS Battery Settings") {
                            PrivacyPane.open(PrivacyPane.battery)
                        }
                    }
                }
                .padding(.top, 1)
                .transition(.opacity)
            }
        }
        .islandCard(padding: UI.cardPadding)
    }

    private func batterySpecPill(label: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label.uppercased())
                .font(.system(size: 8, weight: .semibold))
                .tracking(0.5)
                .foregroundStyle(UI.tertiaryText)
            Text(value)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(UI.primaryText.opacity(0.90))
                .lineLimit(1)
                .minimumScaleFactor(0.85)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 7)
        .padding(.vertical, 4.5)
        .background(UI.tileFill, in: RoundedRectangle(cornerRadius: UI.pillRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: UI.pillRadius, style: .continuous)
                .strokeBorder(UI.tileStroke, lineWidth: 0.6)
        )
    }

    @ViewBuilder
    private func facePrivacyGateCard(compact: Bool) -> some View {
        if compact {
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 8) {
                    Image(systemName: "faceid")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(UI.primaryText)
                        .frame(width: 24, height: 24)
                        .background(UI.controlFill, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Privacy Locked")
                            .font(UI.title(11))
                            .lineLimit(1)
                        Text("Verify Face Scan to view private items")
                            .font(UI.body(9.5))
                            .foregroundStyle(UI.secondaryText)
                            .lineLimit(1)
                            .minimumScaleFactor(0.88)
                    }
                    Spacer(minLength: 0)
                }
                HStack(spacing: 5) {
                    PillButton(
                        title: "Scan Face",
                        symbol: "faceid",
                        prominent: true,
                        small: true,
                        help: "Verify your face to unlock Clipboard & Notifications"
                    ) {
                        state.triggerFaceScan(reason: .unlockPrivacy)
                    }
                    if settings.faceScanTouchIDFallback {
                        PillButton(title: "Touch ID", symbol: "touchid", small: true, help: "Unlock with Touch ID") {
                            faceScan.authenticateWithTouchID(reason: "Unlock KramaIsland Shade Privacy")
                        }
                    }
                    Spacer(minLength: 0)
                }
            }
            .islandCard(padding: UI.cardPadding)
        } else {
            HStack(spacing: 8) {
                Image(systemName: "faceid")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(UI.primaryText)
                    .frame(width: 26, height: 26)
                    .background(UI.controlFill, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                VStack(alignment: .leading, spacing: 1) {
                    Text("Private Content Locked")
                        .font(UI.title(11))
                        .lineLimit(1)
                    Text("Verify Face Scan to view Clipboard & Notifications")
                        .font(UI.body(9.5))
                        .foregroundStyle(UI.secondaryText)
                        .lineLimit(1)
                        .minimumScaleFactor(0.9)
                }
                Spacer(minLength: 4)
                HStack(spacing: 5) {
                    if settings.faceScanTouchIDFallback {
                        IconButton(symbol: "touchid", size: 22, help: "Unlock with Touch ID") {
                            faceScan.authenticateWithTouchID(reason: "Unlock KramaIsland Shade Privacy")
                        }
                    }
                    PillButton(
                        title: "Scan Face",
                        symbol: "faceid",
                        prominent: true,
                        small: true,
                        help: "Verify your face to unlock Clipboard & Notifications"
                    ) {
                        state.triggerFaceScan(reason: .unlockPrivacy)
                    }
                }
            }
            .islandCard(padding: 7)
        }
    }

    /// Subtle bottom-right drag grip for direct horizontal & vertical resizing of the Dynamic Island.
    private var resizeGrip: some View {
        ZStack {
            Path { p in
                p.move(to: CGPoint(x: 10, y: 4))
                p.addLine(to: CGPoint(x: 4, y: 10))
                p.move(to: CGPoint(x: 10, y: 7.5))
                p.addLine(to: CGPoint(x: 7.5, y: 10))
            }
            .stroke(
                Color.white.opacity(resizeHovering || resizeStartSize != nil ? 0.55 : 0.14),
                style: StrokeStyle(lineWidth: 1.2, lineCap: .round)
            )
            .frame(width: 12, height: 12)
        }
        .frame(width: 18, height: 18)
        .contentShape(Rectangle())
        .padding(.trailing, 5)
        .padding(.bottom, 5)
        .onHover { resizeHovering = $0 }
        .gesture(
            DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .onChanged { value in
                    let screen = state.geometry(for: state.activeDisplayID).screen
                    let targetKey = NSScreen.screens.count > 1 ? screen.localizedName : AppSettings.allDisplaysSizeKey
                    if resizeStartSize == nil {
                        let current = settings.sizeProfile(forSelection: targetKey)
                        resizeStartSize = CGSize(width: current.clampedWidth, height: current.clampedHeight)
                        state.isResizingIsland = true
                    }
                    guard let start = resizeStartSize else { return }
                    let nextW = min(max(start.width + value.translation.width * 2, 360), 920)
                    let nextH = min(max(start.height + value.translation.height, 220), 860)
                    var updated = settings.sizeProfile(forSelection: targetKey)
                    updated.width = Double((nextW / 2).rounded() * 2)
                    updated.height = Double((nextH / 2).rounded() * 2)
                    settings.setSizeProfile(updated, forSelection: targetKey)
                }
                .onEnded { _ in
                    resizeStartSize = nil
                    state.isResizingIsland = false
                }
        )
        .animation(UI.smoothTransition, value: resizeHovering)
        .help("Drag to resize Control Center horizontally & vertically")
    }

    private var clipboardSection: some View {
        let items = state.showAllClipboard ? clipboard.items : Array(clipboard.items.prefix(5))
        return VStack(alignment: .leading, spacing: 0) {
            Eyebrow(
                symbol: "doc.on.clipboard.fill",
                "Clipboard",
                count: clipboard.items.isEmpty ? nil : clipboard.items.count
            ) {
                if settings.clearClipboardOnShutdown {
                    CompactStatusPill(symbol: "power", text: "Session")
                        .help("Clears automatically when your Mac shuts down or restarts")
                }
                if clipboard.items.count > 5 {
                    PillButton(title: state.showAllClipboard ? "Less" : "More", small: true, help: state.showAllClipboard ? "Show fewer clipboard items" : "Show all \(clipboard.items.count) clipboard items") {
                        withAnimation(transitionAnimation) { state.showAllClipboard.toggle() }
                    }
                }
                if !clipboard.items.isEmpty {
                    IconButton(symbol: "xmark", size: UI.compactButtonSize, help: "Clear clipboard history") {
                        clipboard.clear()
                    }
                }
            }
            .padding(.bottom, items.isEmpty ? 6 : 7)

            if items.isEmpty {
                HStack(spacing: 7) {
                    Image(systemName: "doc.on.doc")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(UI.tertiaryText)
                    Text(settings.clearClipboardOnShutdown
                         ? "Nothing copied yet — session history clears on shutdown."
                         : "Copy text anywhere to collect it here.")
                        .font(UI.body(10.5))
                        .foregroundStyle(UI.secondaryText)
                }
                .padding(.vertical, 3)
            } else {
                ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                    if index > 0 { HairlineDivider() }
                    ClipboardItemRow(
                        item: item,
                        isCopied: copied == item.text,
                        onCopy: {
                            clipboard.copy(item)
                            withAnimation(transitionAnimation) { copied = item.text }
                            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                                withAnimation(transitionAnimation) { if copied == item.text { copied = nil } }
                            }
                        },
                        onRemove: { clipboard.remove(item) }
                    )
                }
            }
        }
        .islandCard(padding: UI.cardPadding)
    }

    private var notificationsEmptyCard: some View {
        let engine = notificationWatcher.engineStatus
        let symbol: String = {
            switch engine {
            case .needsPermission: return "bell.badge.slash.fill"
            case .liveOnly: return "bell.badge.fill"
            case .fullAndLive, .fullOnly: return "bell.slash.fill"
            }
        }()
        let title: String = {
            switch engine {
            case .needsPermission: return "Enable Notification Sync"
            case .liveOnly: return "Listening for live alerts"
            case .fullAndLive, .fullOnly: return "No notifications"
            }
        }()
        let subtitle: String = {
            switch engine {
            case .needsPermission: return "Allow Full Disk Access to mirror macOS Notification Center"
            case .liveOnly: return "Live banners active · allow Full Disk Access for history"
            case .fullAndLive, .fullOnly: return "Synced with macOS Notification Center"
            }
        }()

        return HStack(spacing: 8) {
            IconBadge(
                symbol: symbol,
                tint: engine == .needsPermission ? UI.semanticWarning : UI.secondaryText,
                size: 24
            )
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(UI.title(11))
                    .lineLimit(1)
                Text(subtitle)
                    .font(UI.body(9.5))
                    .foregroundStyle(UI.secondaryText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.9)
            }
            Spacer(minLength: 4)
            if engine == .needsPermission || engine == .liveOnly {
                PillButton(
                    title: engine == .needsPermission ? "Allow" : "History",
                    symbol: "lock.open.fill",
                    prominent: engine == .needsPermission,
                    small: true,
                    help: "Open Full Disk Access in System Settings"
                ) {
                    PrivacyPane.open(PrivacyPane.fullDiskAccess)
                }
            }
            IconButton(
                symbol: "arrow.clockwise",
                size: UI.compactButtonSize,
                help: "Sync active notifications from macOS Notification Center"
            ) {
                Feedback.tap()
                state.refreshNotifications(resetDismissed: true)
            }
        }
        .islandCard(padding: 7)
    }
}

// MARK: - Shared Quick Controls Surface + Expandable More Controls

/// Unified monochrome Quick Controls container holding the 6 primary macOS toggles in a crisp 2×3
/// grid (Dark Mode, Wi-Fi, Keep Awake, Quiet, Mirror, Focus) plus an expandable `More Controls`
/// section housing secondary hardware & system utilities (Bluetooth & Connected Devices, Mic Mute,
/// Screenshot/Record/AirDrop/Displays tools, and live Network/VPN).
private struct QuickControlsSurface: View {
    @ObservedObject var state: IslandState
    @ObservedObject var status: SystemStatus
    @ObservedObject var bluetooth: BluetoothControlManager
    @ObservedObject var networkVPN: NetworkAndVPNMonitor
    @ObservedObject var volume: VolumeController
    @Binding var showMoreControls: Bool
    @Binding var showBluetoothDevices: Bool
    let transitionAnimation: Animation

    @ObservedObject private var caffeine = Caffeine.shared
    @ObservedObject private var security = SecurityShieldEngine.shared
    @State private var dark = QuickSystem.isDarkMode
    @State private var wifi: Bool?
    @State private var isMirroringDisplay = QuickSystem.isScreenMirroringActive

    private static let twoColumns = Array(repeating: GridItem(.flexible(), spacing: UI.gridGap), count: 2)

    private var secondarySummary: String {
        var parts: [String] = []
        if security.unacknowledgedThreatCount > 0 {
            parts.append("\(security.unacknowledgedThreatCount) Alert\(security.unacknowledgedThreatCount == 1 ? "" : "s")")
        }
        if bluetooth.isPoweredOn {
            parts.append(bluetooth.connectedCount > 0 ? "BT \(bluetooth.connectedCount)" : "BT")
        }
        if volume.isMicMuted { parts.append("Mic Muted") }
        parts.append("Shield")
        parts.append("Network")
        return parts.prefix(3).joined(separator: " · ")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Eyebrow(symbol: "switch.2", "Quick Controls")

            LazyVGrid(columns: Self.twoColumns, spacing: UI.gridGap) {
                ControlModule(
                    symbol: dark ? "moon.stars.fill" : "sun.max.fill",
                    title: "Dark Mode",
                    status: dark ? "On" : "Off",
                    on: dark,
                    help: "Toggle macOS Dark Mode"
                ) {
                    dark.toggle()
                    QuickSystem.toggleDarkMode()
                }

                ControlModule(
                    symbol: wifi == false ? "wifi.slash" : "wifi",
                    title: "Wi-Fi",
                    status: wifi == true ? "On" : (wifi == false ? "Off" : "…"),
                    on: wifi ?? false,
                    disabled: wifi == nil,
                    help: "Toggle Wi-Fi power"
                ) {
                    guard let current = wifi else { return }
                    wifi = !current
                    DispatchQueue.global(qos: .userInitiated).async { QuickSystem.setWifi(!current) }
                }

                ControlModule(
                    symbol: "cup.and.saucer.fill",
                    title: "Keep Awake",
                    status: caffeine.isOn ? "On" : "Off",
                    on: caffeine.isOn,
                    help: "Prevent Mac display from sleeping"
                ) {
                    caffeine.toggle()
                }

                ControlModule(
                    symbol: state.isQuiet ? "bell.slash.fill" : "bell.fill",
                    title: "Quiet",
                    status: state.isQuiet ? "On" : "Off",
                    on: state.isQuiet,
                    help: state.quietReason ?? "Quiet Mode: suppress notch pop-ups"
                ) {
                    if state.isQuiet, !state.settings.quietManualOn {
                        SettingsWindowController.shared.show(tab: "visibility")
                    } else {
                        state.toggleQuiet()
                    }
                }

                ControlModule(
                    symbol: "camera.fill",
                    title: "Mirror",
                    status: state.showMirror ? "On" : "Off",
                    on: state.showMirror,
                    help: "Toggle inline live camera mirror preview"
                ) {
                    withAnimation(transitionAnimation) { state.showMirror.toggle() }
                }

                ControlModule(
                    symbol: "moon.fill",
                    title: "Focus",
                    status: status.focusName ?? "Off",
                    on: status.focusName != nil,
                    help: status.focusName.map { "\($0) is active · Manage Focus" } ?? "Open macOS Focus settings"
                ) {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.Focus-Settings.extension") {
                        NSWorkspace.shared.open(url)
                    }
                }
            }

            HairlineDivider()

            ExpandableDisclosureRow(
                symbol: "ellipsis.circle",
                title: "More Controls",
                summary: secondarySummary,
                isExpanded: showMoreControls,
                help: showMoreControls ? "Hide secondary system controls" : "Show Bluetooth, Microphone, Capture, AirDrop & Network"
            ) {
                withAnimation(transitionAnimation) { showMoreControls.toggle() }
            }

            if showMoreControls {
                secondaryControlsBody
                    .transition(.opacity)
            }
        }
        .islandCard(padding: UI.cardPadding)
        .onAppear {
            dark = QuickSystem.isDarkMode
            isMirroringDisplay = QuickSystem.isScreenMirroringActive
            DispatchQueue.global(qos: .utility).async {
                let on = QuickSystem.wifiIsOn()
                DispatchQueue.main.async { wifi = on }
            }
        }
    }

    // MARK: - Secondary Controls (Inside Shared Surface — Zero Redundant Cards)

    private var secondaryControlsBody: some View {
        VStack(alignment: .leading, spacing: 8) {
            // Row 1: Bluetooth (power + device drawer chevron) & Hardware Microphone Mute
            HStack(spacing: UI.gridGap) {
                bluetoothInlineTile
                ControlModule(
                    symbol: volume.isMicMuted ? "mic.slash.fill" : "mic.fill",
                    title: "Mic",
                    status: volume.isMicMuteSupported
                        ? (volume.isMicMuted ? "Muted" : "Live")
                        : "N/A",
                    on: volume.isMicMuted,
                    semanticTint: volume.isMicMuted ? UI.semanticCritical : nil,
                    disabled: !volume.isMicMuteSupported,
                    help: volume.isMicMuteSupported
                        ? "Toggle mute for \(volume.inputDeviceName)"
                        : "Microphone mute not supported by current input device"
                ) {
                    volume.toggleMicMute()
                }
            }

            if showBluetoothDevices {
                bluetoothDevicesList
                    .transition(.opacity)
            }

            // Row 2: Quick System Utilities (Capture, Record, AirDrop, Screen/Displays)
            HStack(spacing: 4) {
                secondaryActionButton(
                    symbol: "camera.viewfinder",
                    label: "Capture",
                    active: false,
                    help: "Interactive area screenshot (saves to Desktop)"
                ) {
                    state.closeShade()
                    QuickSystem.captureInteractiveScreenshot()
                }
                secondaryActionButton(
                    symbol: "record.circle",
                    label: "Record",
                    active: false,
                    help: "Open macOS Screen Recording toolbar"
                ) {
                    state.closeShade()
                    QuickSystem.openScreenRecordingToolbar()
                }
                secondaryActionButton(
                    symbol: "dot.radiowaves.left.and.right",
                    label: "AirDrop",
                    active: false,
                    help: "Send files via AirDrop"
                ) {
                    state.closeShade()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                        AirDropManager.shared.pickAndSendFiles()
                    }
                }
                secondaryActionButton(
                    symbol: "airplayvideo",
                    label: "Screen",
                    active: isMirroringDisplay,
                    help: "Screen Mirroring & Displays Settings"
                ) {
                    QuickSystem.openScreenMirroringSettings()
                }
            }

            // Row 4: Live Network Speed & VPN Status (polls only while expanded)
            HStack(spacing: 8) {
                HStack(spacing: 3.5) {
                    Image(systemName: "arrow.down")
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundStyle(UI.secondaryText)
                    Text(networkVPN.downloadLabel)
                        .font(.system(size: 10, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(UI.primaryText.opacity(0.88))
                }
                .help("Live network download rate")

                HStack(spacing: 3.5) {
                    Image(systemName: "arrow.up")
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundStyle(UI.secondaryText)
                    Text(networkVPN.uploadLabel)
                        .font(.system(size: 10, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(UI.primaryText.opacity(0.88))
                }
                .help("Live network upload rate")

                Spacer(minLength: 4)

                Button {
                    Feedback.tap()
                    QuickSystem.openVPNSettings()
                } label: {
                    CompactStatusPill(
                        symbol: "lock.shield.fill",
                        text: networkVPN.vpnConnected ? (networkVPN.vpnServiceName ?? "VPN On") : "VPN Off",
                        dotColor: networkVPN.vpnConnected ? UI.semanticPositive : UI.tertiaryText,
                        emphasized: networkVPN.vpnConnected
                    )
                }
                .buttonStyle(MonoPressableButtonStyle())
                .help("Open macOS VPN & Network Settings")
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5.5)
            .background(UI.tileFill, in: RoundedRectangle(cornerRadius: UI.pillRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: UI.pillRadius, style: .continuous)
                    .strokeBorder(UI.tileStroke, lineWidth: 0.6)
            )

            // Row 5: On-Device Security Guard (File Threat Scanner + Mac Intrusion Check)
            securityGuardRow
        }
        .padding(.top, 1)
    }

    private var securityGuardRow: some View {
        let threatCount = security.unacknowledgedThreatCount
        let statusColor: Color = threatCount > 0 ? security.highestActiveSeverity.tint : UI.semanticPositive
        let statusText: String = {
            if security.isScanning { return "Scanning…" }
            if threatCount > 0 { return "\(threatCount) Alert\(threatCount == 1 ? "" : "s")" }
            guard AppSettings.shared.securityGuardEnabled else { return "Shield Off" }
            switch SecurityProtectionLevel.current {
            case .veryHigh: return "Shield Max"
            case .high: return "Shield High"
            case .standard: return "Shield On"
            }
        }()

        return HStack(spacing: 5) {
            Button {
                Feedback.tap()
                state.closeShade()
                SettingsWindowController.shared.show(tab: "security")
            } label: {
                HStack(spacing: 4.5) {
                    Circle()
                        .fill(AppSettings.shared.securityGuardEnabled ? statusColor : UI.tertiaryText)
                        .frame(width: 5.5, height: 5.5)
                    Text(statusText)
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(threatCount > 0 ? statusColor : UI.primaryText.opacity(0.88))
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                }
            }
            .buttonStyle(MonoPressableButtonStyle())
            .help("Open Security Guard dashboard (file scanner & intrusion monitor)")

            Spacer(minLength: 4)

            Button {
                Feedback.tap()
                state.closeShade()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                    SecurityShieldEngine.shared.pickAndScanFile()
                }
            } label: {
                HStack(spacing: 3) {
                    Image(systemName: "doc.badge.gearshape")
                        .font(.system(size: 8.5, weight: .semibold))
                    Text("Scan File")
                        .font(.system(size: 9, weight: .medium))
                        .lineLimit(1)
                        .fixedSize()
                }
                .foregroundStyle(UI.primaryText.opacity(0.90))
                .padding(.horizontal, 6.5)
                .padding(.vertical, 3)
                .background(UI.controlFill, in: Capsule())
                .overlay(Capsule().strokeBorder(UI.tileStroke, lineWidth: 0.6))
            }
            .buttonStyle(MonoPressableButtonStyle())
            .help("Scan any file, app, DMG, or script for malware & spoofing")

            Button {
                Feedback.tap()
                state.closeShade()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                    SecurityShieldEngine.shared.runFullMacSecurityCheck(showResultInIsland: true)
                }
            } label: {
                HStack(spacing: 3) {
                    Image(systemName: "checkmark.shield")
                        .font(.system(size: 8.5, weight: .semibold))
                    Text("Audit")
                        .font(.system(size: 9, weight: .medium))
                        .lineLimit(1)
                        .fixedSize()
                }
                .foregroundStyle(UI.primaryText.opacity(0.90))
                .padding(.horizontal, 6.5)
                .padding(.vertical, 3)
                .background(UI.controlFill, in: Capsule())
                .overlay(Capsule().strokeBorder(UI.tileStroke, lineWidth: 0.6))
            }
            .buttonStyle(MonoPressableButtonStyle())
            .help("Run Mac security check (intrusions, LaunchAgents, Firewall & hidden files)")
        }
        .padding(.horizontal, 7.5)
        .padding(.vertical, 5)
        .background(UI.tileFill, in: RoundedRectangle(cornerRadius: UI.pillRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: UI.pillRadius, style: .continuous)
                .strokeBorder(threatCount > 0 ? statusColor.opacity(0.35) : UI.tileStroke, lineWidth: 0.6)
        )
    }

    private var bluetoothInlineTile: some View {
        let on = bluetooth.isPoweredOn
        return HStack(spacing: 0) {
            Button {
                Feedback.tap()
                bluetooth.togglePower()
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: on ? "dot.radiowaves.left.and.right" : "bolt.horizontal.circle")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(on ? UI.onActiveSurface : Color.white.opacity(0.78))
                        .frame(width: 20, height: 20)
                        .background(on ? UI.activeSurface : UI.controlFill, in: Circle())
                    Text("Bluetooth")
                        .font(UI.controlLabel)
                        .foregroundStyle(on ? UI.primaryText : Color.white.opacity(0.80))
                        .lineLimit(1)
                        .minimumScaleFactor(0.86)
                        .layoutPriority(1)
                    if bluetooth.connectedCount > 0 {
                        Text("\(bluetooth.connectedCount)")
                            .font(UI.controlSubLabel)
                            .monospacedDigit()
                            .foregroundStyle(UI.secondaryText)
                            .fixedSize()
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(MonoPressableButtonStyle())
            .help("Toggle Bluetooth power (\(bluetooth.statusText))")

            Button {
                Feedback.tap()
                bluetooth.refresh()
                withAnimation(transitionAnimation) { showBluetoothDevices.toggle() }
            } label: {
                Image(systemName: showBluetoothDevices ? "chevron.up" : "chevron.down")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(showBluetoothDevices ? UI.primaryText : UI.secondaryText)
                    .frame(width: 18, height: 26)
                    .contentShape(Rectangle())
            }
            .buttonStyle(MonoPressableButtonStyle())
            .help("Show paired & connected Bluetooth devices")
            .accessibilityLabel("Show Bluetooth devices")
        }
        .padding(.leading, 6)
        .padding(.trailing, 2)
        .frame(maxWidth: .infinity)
        .frame(height: UI.toggleHeight)
        .background(on ? UI.tileActiveFill : UI.tileFill, in: RoundedRectangle(cornerRadius: UI.tileRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: UI.tileRadius, style: .continuous)
                .strokeBorder(on ? UI.tileActiveStroke : UI.tileStroke, lineWidth: 0.7)
        )
    }

    private var bluetoothDevicesList: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 5) {
                Text("PAIRED DEVICES")
                    .font(.system(size: 8.5, weight: .semibold))
                    .tracking(0.6)
                    .foregroundStyle(UI.tertiaryText)
                Spacer()
                IconButton(symbol: "arrow.clockwise", size: 18, help: "Refresh Bluetooth devices") {
                    bluetooth.refresh()
                }
                IconButton(symbol: "gearshape", size: 18, help: "Open Bluetooth Settings") {
                    PrivacyPane.open(PrivacyPane.bluetooth)
                }
            }

            if !bluetooth.isPoweredOn {
                Text("Bluetooth is turned off.")
                    .font(UI.body(10.5))
                    .foregroundStyle(UI.secondaryText)
            } else if bluetooth.devices.isEmpty {
                Text("No paired Bluetooth devices found.")
                    .font(UI.body(10.5))
                    .foregroundStyle(UI.secondaryText)
            } else {
                ForEach(bluetooth.devices.prefix(5)) { dev in
                    BluetoothDeviceRowView(
                        device: dev,
                        isBusy: bluetooth.busyDeviceID == dev.id
                    ) {
                        bluetooth.toggleConnection(for: dev)
                    }
                }
            }
        }
        .padding(8)
        .background(UI.tileFill, in: RoundedRectangle(cornerRadius: UI.tileRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: UI.tileRadius, style: .continuous)
                .strokeBorder(UI.tileStroke, lineWidth: 0.65)
        )
    }

    private func secondaryActionButton(
        symbol: String,
        label: String,
        active: Bool,
        help: String,
        action: @escaping () -> Void
    ) -> some View {
        SecondaryToolButton(symbol: symbol, label: label, active: active, help: help, action: action)
    }
}

private struct BluetoothDeviceRowView: View {
    let device: BluetoothDeviceItem
    let isBusy: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 7) {
                Image(systemName: device.symbol)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(device.isConnected ? UI.primaryText : UI.secondaryText)
                    .frame(width: 16)
                Text(device.name)
                    .font(.system(size: 10.5, weight: device.isConnected ? .semibold : .regular))
                    .foregroundStyle(device.isConnected || hovering ? UI.primaryText : Color.white.opacity(0.76))
                    .lineLimit(1)
                Spacer(minLength: 4)
                if isBusy {
                    ProgressView()
                        .controlSize(.mini)
                        .scaleEffect(0.72)
                } else {
                    Text(device.isConnected ? "Connected" : "Connect")
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundStyle(device.isConnected ? UI.primaryText : (hovering ? UI.secondaryText : UI.tertiaryText))
                }
            }
            .padding(.horizontal, 7)
            .padding(.vertical, 5)
            .background(
                device.isConnected
                    ? (hovering ? UI.tileActiveHoverFill : UI.tileActiveFill)
                    : (hovering ? UI.tileHoverFill : Color.white.opacity(0.03)),
                in: RoundedRectangle(cornerRadius: 7, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(device.isConnected ? UI.tileActiveStroke : Color.clear, lineWidth: 0.6)
            )
            .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(MonoPressableButtonStyle())
        .disabled(isBusy)
        .onHover { hovering = $0 }
        .animation(UI.smoothTransition, value: hovering)
        .help(device.isConnected ? "Disconnect \(device.name)" : "Connect \(device.name)")
    }
}

private struct SecondaryToolButton: View {
    let symbol: String
    let label: String
    let active: Bool
    let help: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button {
            Feedback.tap()
            action()
        } label: {
            HStack(spacing: 3) {
                Image(systemName: symbol)
                    .font(.system(size: 9, weight: .semibold))
                Text(label)
                    .font(.system(size: 9, weight: .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            .foregroundStyle(active ? UI.onActiveSurface : (hovering ? UI.primaryText : Color.white.opacity(0.84)))
            .padding(.horizontal, 3)
            .frame(maxWidth: .infinity)
            .frame(height: UI.presetHeight)
            .background(
                active ? (hovering ? UI.activeSurfaceHover : UI.activeSurface)
                    : (hovering ? UI.controlHoverFill : UI.tileFill),
                in: RoundedRectangle(cornerRadius: UI.pillRadius, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: UI.pillRadius, style: .continuous)
                    .strokeBorder(active ? Color.clear : (hovering ? Color.white.opacity(0.16) : UI.tileStroke), lineWidth: 0.65)
            )
            .contentShape(RoundedRectangle(cornerRadius: UI.pillRadius, style: .continuous))
        }
        .buttonStyle(MonoPressableButtonStyle())
        .onHover { hovering = $0 }
        .animation(UI.smoothTransition, value: hovering)
        .help(help)
        .accessibilityLabel(help)
    }
}

// MARK: - Display & Keyboard Backlight Surface (Right Column)

private struct BrightnessSurface: View {
    @ObservedObject var brightness: DisplayBrightnessController
    @ObservedObject var keyboard: KeyboardBacklightController

    var body: some View {
        VStack(spacing: 6) {
            if brightness.isSupported {
                MonoSliderRow(
                    lowSymbol: "sun.min.fill",
                    highSymbol: "sun.max.fill",
                    title: "Display",
                    value: brightness.brightness
                ) { brightness.setBrightness($0) }
            }
            if brightness.isSupported && keyboard.isSupported {
                HairlineDivider()
            }
            if keyboard.isSupported {
                MonoSliderRow(
                    lowSymbol: "light.min",
                    highSymbol: "light.max",
                    title: "Keyboard",
                    value: keyboard.brightness
                ) { keyboard.setBrightness($0) }
            }
        }
        .islandCard(padding: UI.cardPadding)
    }
}

// MARK: - Clipboard Item Row

private struct ClipboardItemRow: View {
    let item: ClipboardHistory.Item
    let isCopied: Bool
    let onCopy: () -> Void
    let onRemove: () -> Void
    @State private var hovering = false

    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            if let icon = item.sourceIcon {
                Image(nsImage: icon)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 17, height: 17)
            } else {
                Image(systemName: item.text.hasPrefix("http") ? "link" : "doc.text")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(UI.secondaryText)
                    .frame(width: 17, height: 17)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(item.text.replacingOccurrences(of: "\n", with: " "))
                    .font(UI.body(11))
                    .foregroundStyle(UI.primaryText.opacity(0.92))
                    .lineLimit(1)
                if let app = item.sourceAppName {
                    Text("\(app) · \(NotificationBannerView.relative(item.date))")
                        .font(UI.metaFont)
                        .foregroundStyle(UI.tertiaryText)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if isCopied {
                Label("Copied", systemImage: "checkmark")
                    .font(UI.caption())
                    .foregroundStyle(UI.semanticPositive)
                    .transition(.opacity)
            } else if hovering {
                IconButton(symbol: "xmark", size: 18, help: "Remove entry", action: onRemove)
            } else if item.sourceAppName == nil {
                Text(NotificationBannerView.relative(item.date))
                    .font(UI.metaFont)
                    .foregroundStyle(UI.tertiaryText)
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 5.5)
        .background(
            hovering ? UI.tileFill : Color.clear,
            in: RoundedRectangle(cornerRadius: UI.pillRadius, style: .continuous)
        )
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture(perform: onCopy)
        .animation(UI.smoothTransition, value: hovering)
        .help("Click to copy")
    }
}

// MARK: - Quick App Launcher Strip (Shelf Tab)

private struct QuickAppsLauncherStrip: View {
    @ObservedObject var state: IslandState

    private static let fallbackNames = [
        "Safari", "Google Chrome", "Arc", "Terminal", "Visual Studio Code",
        "Notes", "Messages", "Mail", "Spotify", "System Settings", "Finder",
    ]

    private var featuredApps: [AppEntry] {
        let byPath = Dictionary(uniqueKeysWithValues: state.apps.map { ($0.url.path, $0) })
        var picked: [AppEntry] = []
        var seen = Set<String>()

        func appendIfNew(_ app: AppEntry) {
            guard picked.count < 4, !seen.contains(app.url.path) else { return }
            seen.insert(app.url.path)
            picked.append(app)
        }

        let recents = UserDefaults.standard.stringArray(forKey: "recentLaunches") ?? []
        for path in recents {
            if let app = byPath[path] { appendIfNew(app) }
        }
        let selfBundle = Bundle.main.bundleIdentifier
        for running in NSWorkspace.shared.runningApplications
            where running.activationPolicy == .regular && running.bundleIdentifier != selfBundle {
            if let path = running.bundleURL?.path, let app = byPath[path] {
                appendIfNew(app)
            }
        }
        for name in Self.fallbackNames {
            if let app = state.apps.first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) {
                appendIfNew(app)
            }
        }
        for app in state.apps { appendIfNew(app) }
        return picked
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Eyebrow(symbol: "square.grid.2x2.fill", "Quick Launch") {
                PillButton(
                    title: "Search",
                    symbol: "magnifyingglass",
                    small: true,
                    help: "Open Quick Search launcher (\(state.settings.hotkeyDescription))"
                ) {
                    state.openLauncherFromShade()
                }
            }
            HStack(spacing: 5) {
                ForEach(featuredApps) { app in
                    QuickAppTile(app: app) {
                        Feedback.tap()
                        state.launcher.recordLaunch(app)
                        state.closeShade()
                        NSWorkspace.shared.openApplication(at: app.url, configuration: .init())
                    }
                }
            }
        }
        .islandCard(padding: UI.cardPadding)
    }
}

private struct QuickAppTile: View {
    let app: AppEntry
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 3.5) {
                Image(nsImage: app.icon)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 26, height: 26)
                Text(app.name)
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(hovering ? UI.primaryText : Color.white.opacity(0.80))
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 3)
            .padding(.vertical, 5.5)
            .background(
                hovering ? UI.tileHoverFill : UI.tileFill,
                in: RoundedRectangle(cornerRadius: UI.tileRadius, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: UI.tileRadius, style: .continuous)
                    .strokeBorder(hovering ? Color.white.opacity(0.14) : UI.tileStroke, lineWidth: 0.65)
            )
            .contentShape(RoundedRectangle(cornerRadius: UI.tileRadius, style: .continuous))
        }
        .buttonStyle(MonoPressableButtonStyle())
        .onHover { hovering = $0 }
        .animation(UI.smoothTransition, value: hovering)
        .help("Open \(app.name)")
    }
}

// MARK: - Quick File Access Card (Shelf Tab)

private struct QuickFilesCard: View {
    @ObservedObject var store: QuickFilesStore
    @ObservedObject var shelf: ShelfStore
    var onCloseShade: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Eyebrow(symbol: "folder.fill", "Quick Files") {
                IconButton(symbol: "arrow.clockwise", size: 20, help: "Refresh recent files") {
                    store.refresh()
                }
            }

            HStack(spacing: 3) {
                ForEach(QuickFileScope.allCases) { sc in
                    let selected = store.scope == sc
                    let label = (sc == .documents) ? "Docs" : sc.rawValue
                    Button {
                        Feedback.tap()
                        store.scope = sc
                    } label: {
                        Text(label)
                            .font(.system(size: 9, weight: selected ? .semibold : .medium))
                            .lineLimit(1)
                            .minimumScaleFactor(0.82)
                            .foregroundStyle(selected ? UI.onActiveSurface : UI.secondaryText)
                            .padding(.horizontal, 3)
                            .frame(maxWidth: .infinity)
                            .frame(height: 20)
                            .background(
                                selected ? UI.activeSurface : UI.tileFill,
                                in: Capsule()
                            )
                            .contentShape(Capsule())
                    }
                    .buttonStyle(MonoPressableButtonStyle())
                    .help(sc.rawValue)
                }
            }

            if store.items.isEmpty {
                Text("No recent files in \(store.scope.rawValue).")
                    .font(UI.body(10.5))
                    .foregroundStyle(UI.secondaryText)
                    .padding(.vertical, 3)
            } else {
                ForEach(Array(store.items.prefix(5).enumerated()), id: \.element.id) { idx, file in
                    if idx > 0 { HairlineDivider() }
                    QuickFileRow(
                        file: file,
                        onOpen: {
                            onCloseShade()
                            NSWorkspace.shared.open(file.url)
                        },
                        onReveal: {
                            onCloseShade()
                            NSWorkspace.shared.activateFileViewerSelecting([file.url])
                        },
                        onAirDrop: {
                            onCloseShade()
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                                shelf.airDrop([file.url])
                            }
                        }
                    )
                }
            }
        }
        .islandCard(padding: UI.cardPadding)
    }
}

private struct QuickFileRow: View {
    let file: QuickFileItem
    let onOpen: () -> Void
    let onReveal: () -> Void
    let onAirDrop: () -> Void
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 7) {
            Image(nsImage: AppIconCache.fileIcon(for: file.url.path))
                .resizable()
                .interpolation(.high)
                .frame(width: 17, height: 17)
            VStack(alignment: .leading, spacing: 1) {
                Text(file.name)
                    .font(UI.body(11))
                    .foregroundStyle(UI.primaryText.opacity(0.92))
                    .lineLimit(1)
                Text("\(file.folderName) · \(NotificationBannerView.relative(file.modified))")
                    .font(UI.metaFont)
                    .foregroundStyle(UI.tertiaryText)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if hovering {
                HStack(spacing: 4) {
                    IconButton(symbol: "dot.radiowaves.left.and.right", size: 19, help: "AirDrop \(file.name)", action: onAirDrop)
                    IconButton(symbol: "folder", size: 19, help: "Reveal in Finder", action: onReveal)
                }
                .transition(.opacity)
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 4.5)
        .background(
            hovering ? UI.tileFill : Color.clear,
            in: RoundedRectangle(cornerRadius: UI.pillRadius, style: .continuous)
        )
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture(perform: onOpen)
        .animation(UI.smoothTransition, value: hovering)
        .help("Click to open \(file.name)")
    }
}

// MARK: - Notification Hub & Collapsible App Cards (Inbox Tab)

struct NotificationHubSection: View {
    @ObservedObject var state: IslandState
    var isHorizontal: Bool = false

    private static let twoColumns = Array(repeating: GridItem(.flexible(), spacing: UI.columnGap, alignment: .top), count: 2)

    private var categories: [NotchNotification.Category] {
        state.availableNotificationCategories
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5.5) {
            HStack(spacing: 5) {
                Image(systemName: "bell.badge.fill")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(UI.secondaryText)
                Text("NOTIFICATIONS")
                    .font(UI.sectionTitle)
                    .tracking(0.6)
                    .foregroundStyle(UI.secondaryText)
                    .lineLimit(1)
                    .fixedSize()
                Text("\(state.unreadCount)")
                    .font(.system(size: 8.5, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(UI.primaryText.opacity(0.88))
                    .padding(.horizontal, 4.5)
                    .padding(.vertical, 1)
                    .background(UI.controlFill, in: Capsule())

                if categories.count >= 2 {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 3.5) {
                            filterChip(title: "All", symbol: nil, selected: state.selectedNotificationCategory == nil) {
                                withAnimation(UI.smoothTransition) { state.selectedNotificationCategory = nil }
                            }
                            ForEach(categories) { cat in
                                filterChip(title: cat.rawValue, symbol: cat.symbol, selected: state.selectedNotificationCategory == cat) {
                                    withAnimation(UI.smoothTransition) {
                                        state.selectedNotificationCategory = (state.selectedNotificationCategory == cat) ? nil : cat
                                    }
                                }
                            }
                        }
                        .padding(.horizontal, 1)
                    }
                } else {
                    Spacer(minLength: 4)
                }

                IconButton(symbol: "arrow.clockwise", size: 18, help: "Sync with macOS Notification Center") {
                    Feedback.tap()
                    state.refreshNotifications(resetDismissed: true)
                }

                Button {
                    state.clearAll()
                } label: {
                    Text("Clear")
                        .font(.system(size: 9, weight: .semibold))
                        .lineLimit(1)
                        .fixedSize()
                        .foregroundStyle(Color.white.opacity(0.84))
                        .padding(.horizontal, 7)
                        .frame(height: 18)
                        .background(UI.controlFill, in: Capsule())
                        .overlay(Capsule().strokeBorder(Color.white.opacity(0.08), lineWidth: 0.6))
                }
                .buttonStyle(MonoPressableButtonStyle())
                .help("Clear all notifications")
            }
            .padding(.horizontal, 2)

            if isHorizontal && state.groups.count >= 2 {
                LazyVGrid(columns: Self.twoColumns, alignment: .leading, spacing: UI.columnGap) {
                    ForEach(state.groups) { group in
                        NotificationGroupCard(group: group, state: state)
                    }
                }
            } else {
                ForEach(state.groups) { group in
                    NotificationGroupCard(group: group, state: state)
                }
            }
        }
    }

    private func filterChip(title: String, symbol: String?, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 3) {
                if let symbol {
                    Image(systemName: symbol).font(.system(size: 8, weight: .semibold))
                }
                Text(title)
                    .font(.system(size: 9, weight: .semibold))
                    .lineLimit(1)
                    .fixedSize()
            }
            .foregroundStyle(selected ? UI.onActiveSurface : Color.white.opacity(0.80))
            .padding(.horizontal, 6.5)
            .frame(height: 18)
            .background(selected ? UI.activeSurface : UI.controlFill, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(MonoPressableButtonStyle())
    }
}

struct NotificationGroupCard: View {
    let group: NotificationGroup
    @ObservedObject var state: IslandState
    @State private var expanded = false
    @State private var headerHovering = false

    private static let collapsedLimit = 3

    private var visibleNotes: [NotchNotification] {
        expanded ? group.notes : Array(group.notes.prefix(Self.collapsedLimit))
    }

    private var hiddenCount: Int {
        max(0, group.notes.count - Self.collapsedLimit)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Eyebrow(image: group.icon, group.appName, count: group.notes.count) {
                if headerHovering {
                    IconButton(symbol: "bell.slash.fill", size: 17, help: "Mute \(group.appName) notifications") {
                        state.muteNotifications(for: group.bundleID, appName: group.appName)
                    }
                    .transition(.opacity)
                }
                IconButton(symbol: "xmark", size: 17, help: "Clear \(group.appName)") {
                    state.dismissGroup(group)
                }
            }
            .padding(.bottom, 4.5)
            .onHover { headerHovering = $0 }
            .animation(UI.smoothTransition, value: headerHovering)

            ForEach(Array(visibleNotes.enumerated()), id: \.element.id) { index, note in
                if index > 0 { HairlineDivider().padding(.vertical, 3.5) }
                NotificationRow(
                    note: note,
                    onOpen: { state.open(note) },
                    onDismiss: { state.dismiss(note) },
                    onMuteApp: { state.muteNotifications(for: note.bundleID, appName: note.appName) },
                    onCopyOTP: { code in state.copyOTP(code) },
                    onOpenURL: { url in state.openNotificationURL(url, note: note) }
                )
            }

            if hiddenCount > 0 {
                HairlineDivider().padding(.vertical, 3.5)
                Button {
                    withAnimation(UI.smoothTransition) { expanded.toggle() }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: expanded ? "chevron.up" : "chevron.down")
                            .font(.system(size: 8, weight: .bold))
                        Text(expanded ? "Show fewer" : "Show \(hiddenCount) more")
                            .font(.system(size: 9, weight: .semibold))
                        Spacer()
                    }
                    .foregroundStyle(UI.secondaryText)
                    .padding(.vertical, 1)
                    .contentShape(Rectangle())
                }
                .buttonStyle(MonoPressableButtonStyle())
            }
        }
        .islandCard(padding: 7)
    }
}

struct NotificationRow: View {
    let note: NotchNotification
    let onOpen: () -> Void
    let onDismiss: () -> Void
    let onMuteApp: () -> Void
    let onCopyOTP: (String) -> Void
    let onOpenURL: (URL) -> Void

    @ObservedObject private var settings = AppSettings.shared
    @State private var hovering = false
    @State private var copiedCode = false

    private var hideBody: Bool { settings.privacyHideNotificationBody }
    private var showsSubtitle: Bool { !hideBody && !note.title.isEmpty && !note.subtitle.isEmpty }
    private var activeOTP: String? { (!hideBody && settings.notificationDetectOTP) ? note.otpCode : nil }
    private var activeURL: URL? { hideBody ? nil : note.actionURL }

    var body: some View {
        VStack(alignment: .leading, spacing: 1.5) {
            HStack(alignment: .center, spacing: 5) {
                Text(note.headline)
                    .font(UI.title(11))
                    .foregroundStyle(UI.primaryText)
                    .lineLimit(1)
                Spacer(minLength: 4)
                if hovering {
                    IconButton(symbol: "xmark", size: 15, help: "Dismiss", action: onDismiss)
                } else {
                    Text(NotificationBannerView.relative(note.date))
                        .font(.system(size: 8.5, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(UI.tertiaryText)
                }
            }

            if showsSubtitle {
                Text(note.subtitle)
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.76))
                    .lineLimit(1)
            }

            if hideBody {
                HStack(spacing: 4) {
                    Image(systemName: "lock.fill")
                        .font(.system(size: 8, weight: .semibold))
                        .foregroundStyle(UI.secondaryText)
                    Text("Notification content hidden")
                }
                .font(UI.body(9.5))
                .foregroundStyle(UI.secondaryText)
            } else if !note.body.isEmpty {
                Text(note.body)
                    .font(UI.body(9.5))
                    .foregroundStyle(UI.secondaryText)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if activeOTP != nil || activeURL != nil {
                HStack(spacing: 4) {
                    if let code = activeOTP {
                        Button {
                            copiedCode = true
                            onCopyOTP(code)
                            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { copiedCode = false }
                        } label: {
                            HStack(spacing: 3) {
                                Image(systemName: copiedCode ? "checkmark" : "key.fill")
                                    .font(.system(size: 8, weight: .bold))
                                Text(copiedCode ? "Copied" : "Copy \(code)")
                                    .font(.system(size: 9, weight: .semibold, design: .rounded))
                                    .monospacedDigit()
                                    .lineLimit(1)
                            }
                            .foregroundStyle(copiedCode ? UI.onActiveSurface : UI.primaryText)
                            .padding(.horizontal, 6.5)
                            .frame(height: 18)
                            .background(copiedCode ? UI.semanticPositive : UI.tileActiveFill, in: Capsule())
                        }
                        .buttonStyle(MonoPressableButtonStyle())
                    }
                    if let url = activeURL {
                        Button { onOpenURL(url) } label: {
                            HStack(spacing: 3) {
                                Image(systemName: "arrow.up.right")
                                    .font(.system(size: 8, weight: .bold))
                                Text(url.host?.replacingOccurrences(of: "www.", with: "") ?? "Open Link")
                                    .font(.system(size: 9, weight: .semibold))
                                    .lineLimit(1)
                            }
                            .foregroundStyle(Color.white.opacity(0.86))
                            .padding(.horizontal, 6.5)
                            .frame(height: 18)
                            .background(UI.controlFill, in: Capsule())
                        }
                        .buttonStyle(MonoPressableButtonStyle())
                    }
                }
                .padding(.top, 1.5)
            }
        }
        .padding(.horizontal, 5)
        .padding(.vertical, 3.5)
        .background(
            hovering ? UI.tileFill : Color.clear,
            in: RoundedRectangle(cornerRadius: UI.pillRadius, style: .continuous)
        )
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture(perform: onOpen)
        .animation(UI.smoothTransition, value: hovering)
        .contextMenu {
            Button("Open \(note.appName)", action: onOpen)
            if let code = activeOTP { Button("Copy Code \(code)") { onCopyOTP(code) } }
            if let url = activeURL { Button("Open Link") { onOpenURL(url) } }
            Divider()
            Button("Mute \(note.appName) Notifications", action: onMuteApp)
            Button("Dismiss", action: onDismiss)
        }
    }
}
