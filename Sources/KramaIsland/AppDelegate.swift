import AppKit
import SwiftUI
import KramaIslandInfoPlist

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var panels: NotchPanelManager!
    private let state = IslandState()
    private let hotkey = HotkeyManager()
    private let menuBar = MenuBarController()
    private let visibility = VisibilityMonitor()
    private var globalMonitor: Any?
    private var localMonitor: Any?
    private var accessibilityPoll: Timer?
    private var lastSettingsSnapshot: SettingsSnapshot?
    private var activityToken: NSObjectProtocol?
    private var recoveryWorkItems: [DispatchWorkItem] = []
    private var spaceRecoveryWork: DispatchWorkItem?

    private struct SettingsSnapshot: Equatable {
        let showMenuBarIcon: Bool
        let displayPreference: String
        let islandWidth: Double
        let islandHeight: Double
        let islandDisplaySizesJSON: String
        let hideInFullscreen: Bool
        let hideInFullscreenMode: String
        let hiddenApps: String
        let volumeHUDEnabled: Bool
        let replaceSystemVolumeHUD: Bool
        let mouseSoundEnabled: Bool
        let mouseReleaseSoundEnabled: Bool
        let faceScanEnabled: Bool
        let faceScanAwayAutoLock: Bool
        let securityGuardEnabled: Bool
        let securityProtectionLevel: String
        let securityAutoScanDownloads: Bool
        let securityWatchPersistence: Bool
        let securityWatchCacheDrops: Bool
        let securityWatchIntrusion: Bool
        let securityWatchBrowserDebug: Bool

        static var current: SettingsSnapshot {
            let s = AppSettings.shared
            return SettingsSnapshot(
                showMenuBarIcon: s.showMenuBarIcon,
                displayPreference: s.displayPreference,
                islandWidth: s.islandWidth,
                islandHeight: s.islandHeight,
                islandDisplaySizesJSON: s.islandDisplaySizesJSON,
                hideInFullscreen: s.hideInFullscreen,
                hideInFullscreenMode: s.hideInFullscreenMode,
                hiddenApps: s.hiddenApps,
                volumeHUDEnabled: s.volumeHUDEnabled,
                replaceSystemVolumeHUD: s.replaceSystemVolumeHUD,
                mouseSoundEnabled: s.mouseSoundEnabled,
                mouseReleaseSoundEnabled: s.mouseReleaseSoundEnabled,
                faceScanEnabled: s.faceScanEnabled,
                faceScanAwayAutoLock: s.faceScanAwayAutoLock,
                securityGuardEnabled: s.securityGuardEnabled,
                securityProtectionLevel: s.securityProtectionLevel,
                securityAutoScanDownloads: s.securityAutoScanDownloads,
                securityWatchPersistence: s.securityWatchPersistence,
                securityWatchCacheDrops: s.securityWatchCacheDrops,
                securityWatchIntrusion: s.securityWatchIntrusion,
                securityWatchBrowserDebug: s.securityWatchBrowserDebug
            )
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        _ = KramaIslandInfoPlistMarker()   // keeps the embedded Info.plist linked in
        NSApp.applicationIconImage = BrandIcon.image
        AppSettings.shared.migrateLegacyVerticalSizesIfNeeded()

        // Prevent macOS App Nap from throttling KramaIsland's timers and panel monitors during
        // long multi-day sessions, while explicitly allowing normal Mac idle & display sleep.
        activityToken = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiatedAllowingIdleSystemSleep],
            reason: "Keep KramaIsland Dynamic Island visible and responsive across displays"
        )

        panels = NotchPanelManager(state: state)
        panels.show()
        state.start()
        WindowArrangementCoordinator.shared.start()      // native drag-to-Dynamic-Island Smart Window Tiling
        AirDropManager.shared.warmUp()   // pre-warms AirDrop XPC off the critical path so first drop is instant
        MouseSoundController.shared.syncWithSettings()   // zero-latency left/right click acoustic engine
        FaceScanEngine.shared.startObservers()           // wake/unlock Face Scan + optional Away Auto-Lock
        Updater.shared.startSchedule()   // launch + daily check against GitHub Releases (Settings ▸ Updates)

        // Menu bar icon
        menuBar.openShade = { [weak self] in
            self?.panels.ensureVisibleIfNeeded()
            self?.state.openShade()
        }
        menuBar.openLauncher = { [weak self] in
            self?.panels.ensureVisibleIfNeeded()
            self?.state.toggleLauncher()
        }
        menuBar.refreshIsland = { [weak self] in
            self?.recoverImmediately(reason: "menuBarRefresh", resetInteraction: true)
        }
        menuBar.openSettings = { SettingsWindowController.shared.show() }
        menuBar.setVisible(AppSettings.shared.showMenuBarIcon)

        // Hotkey: CGEvent tap (swallows the key) when Accessibility allows, NSEvent monitors otherwise.
        hotkey.onTrigger = { [weak self] in
            self?.panels.ensureVisibleIfNeeded()
            self?.state.toggleLauncher()
        }
        hotkey.extraHandler = { [weak self] code, flags in
            let relevant: CGEventFlags = [.maskCommand, .maskAlternate, .maskControl, .maskShift]
            if code == 37 && flags.intersection(relevant) == [.maskControl, .maskAlternate] { // ⌃⌥L
                DispatchQueue.main.async {
                    if self?.state.isShadeOpen == true { self?.state.closeShade() }
                    if self?.state.isLauncherOpen == true { self?.state.closeLauncher() }
                    FaceScanEngine.shared.activatePrivacyShield()
                }
                return true
            }
            if code == 45 && flags.intersection(relevant) == [.maskControl, .maskAlternate] { // ⌃⌥N
                DispatchQueue.main.async {
                    self?.panels.ensureVisibleIfNeeded()
                    self?.state.createQuickNote()
                }
                return true
            }
            return WindowManager.shared.handleShortcut(keyCode: code, flags: flags)
        }
        installHotkey()
        state.setAccessibilityGranted(AXIsProcessTrusted())
        NotificationCenter.default.addObserver(forName: .notchHotkeyChanged, object: nil, queue: .main) { [weak self] _ in
            self?.installHotkey()
        }
        // A grant made (or lost) while running must be picked up without a relaunch: macOS announces
        // changes to the Accessibility list, and a slow poll covers the cases it does not.
        DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("com.apple.accessibility.api"), object: nil, queue: .main
        ) { [weak self] _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self?.rearmHotkeyIfNeeded() }
        }
        let poll = Timer(timeInterval: 3, repeats: true) { [weak self] _ in
            self?.rearmHotkeyIfNeeded()
        }
        poll.tolerance = 0.5
        RunLoop.main.add(poll, forMode: .common)
        accessibilityPoll = poll
        Permissions.calendarRequest = { [weak self] in self?.state.calendar.requestAccess() }

        // Hide per-display over full-screen videos / full-screen apps / listed apps.
        visibility.onHiddenDisplaysChange = { [weak self] hiddenIDs in
            self?.panels.setHiddenDisplays(hiddenIDs)
        }
        visibility.start()

        // Settings that take effect live — diffed so unrelated macOS AppKit / NSOpenPanel / AirDrop
        // UserDefaults writes never trigger unnecessary display syncs or fullscreen checks.
        lastSettingsSnapshot = .current
        NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            let prev = self.lastSettingsSnapshot
            let curr = SettingsSnapshot.current
            guard prev != curr else { return }
            self.lastSettingsSnapshot = curr

            if prev?.showMenuBarIcon != curr.showMenuBarIcon {
                self.menuBar.setVisible(curr.showMenuBarIcon)
            }
            if prev?.displayPreference != curr.displayPreference
                || prev?.islandWidth != curr.islandWidth
                || prev?.islandHeight != curr.islandHeight
                || prev?.islandDisplaySizesJSON != curr.islandDisplaySizesJSON {
                self.panels.syncDisplays()
            }
            if prev?.hideInFullscreen != curr.hideInFullscreen
                || prev?.hideInFullscreenMode != curr.hideInFullscreenMode
                || prev?.hiddenApps != curr.hiddenApps
                || prev?.displayPreference != curr.displayPreference {
                self.visibility.evaluate()
            }
            if prev?.volumeHUDEnabled != curr.volumeHUDEnabled
                || prev?.replaceSystemVolumeHUD != curr.replaceSystemVolumeHUD {
                VolumeController.shared.syncEventTap()
            }
            if prev?.mouseSoundEnabled != curr.mouseSoundEnabled
                || prev?.mouseReleaseSoundEnabled != curr.mouseReleaseSoundEnabled {
                MouseSoundController.shared.syncWithSettings()
            }
            if prev?.faceScanEnabled != curr.faceScanEnabled
                || prev?.faceScanAwayAutoLock != curr.faceScanAwayAutoLock {
                FaceScanEngine.shared.syncAwayGuard()
            }
            if prev?.securityGuardEnabled != curr.securityGuardEnabled
                || prev?.securityProtectionLevel != curr.securityProtectionLevel
                || prev?.securityAutoScanDownloads != curr.securityAutoScanDownloads
                || prev?.securityWatchPersistence != curr.securityWatchPersistence
                || prev?.securityWatchCacheDrops != curr.securityWatchCacheDrops
                || prev?.securityWatchIntrusion != curr.securityWatchIntrusion
                || prev?.securityWatchBrowserDebug != curr.securityWatchBrowserDebug {
                SecurityShieldEngine.shared.syncWithSettings()
            }
        }

        NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil, queue: .main
        ) { [weak self] _ in
            self?.scheduleSystemRecovery(reason: "screenParams", resetInteraction: false)
        }

        // Recover panels reliably across sleep/wake, display wake, screen unlock, Space switches,
        // and Privacy Shield dismissal so the Dynamic Island never disappears over long uptime.
        let ws = NSWorkspace.shared.notificationCenter
        ws.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil, queue: .main
        ) { [weak self] _ in
            self?.scheduleSystemRecovery(reason: "systemWake", resetInteraction: true)
        }
        ws.addObserver(
            forName: NSWorkspace.screensDidWakeNotification,
            object: nil, queue: .main
        ) { [weak self] _ in
            self?.scheduleSystemRecovery(reason: "screensWake", resetInteraction: true)
        }
        ws.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification,
            object: nil, queue: .main
        ) { [weak self] _ in
            self?.scheduleSpaceRecovery()
        }
        DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("com.apple.screenIsUnlocked"),
            object: nil, queue: .main
        ) { [weak self] _ in
            self?.scheduleSystemRecovery(reason: "screenUnlock", resetInteraction: true)
        }
        NotificationCenter.default.addObserver(
            forName: .notchRecoverPanels,
            object: nil, queue: .main
        ) { [weak self] _ in
            self?.panels.recoverPanels(reason: "panelRecoveryNotification", forceReorder: true)
        }

        // KRAMAISLAND_PREVIEW=expanded|shade|calendar|launcher|banner|activity|settings opens the island (or the
        // Settings window, on the KRAMAISLAND_SETTINGS_TAB tab) for screenshots and layout work.
        // KRAMAISLAND_DEMO=1 swaps the live sources for sample data first (see IslandState.seedDemo);
        // KRAMAISLAND_QUERY pre-fills the launcher.
        let env = ProcessInfo.processInfo.environment
        let demo = env["KRAMAISLAND_DEMO"] == "1"
        if !demo, env["KRAMAISLAND_PREVIEW"] == nil {
            // Iconic iOS-style cursive "hello" startup greeting on MacBook start / restart.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.65) { [weak self] in
                self?.state.triggerHelloIfNeeded()
            }
            // After an update, grants that belong to the previous build are cleared so System
            // Settings stops showing switches that do nothing, and Accessibility is asked for again.
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
                Permissions.repairAfterLaunchIfNeeded()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                    Permissions.registerForFullDiskAccess()
                }
            }
        }
        if demo {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in self?.state.seedDemo() }
        }
        if let preview = env["KRAMAISLAND_PREVIEW"] {
            DispatchQueue.main.asyncAfter(deadline: .now() + (demo ? 2.2 : 1.5)) { [weak self] in
                guard let self else { return }
                switch preview {
                case "expanded": self.state.setHovering(true)
                case "shade": self.state.toggleShade()
                case "calendar": self.state.openShade(tab: .calendar)
                case "launcher":
                    self.state.toggleLauncher()
                    if let q = env["KRAMAISLAND_QUERY"] {
                        self.state.query = q
                        // Focusing the field selects its text; park the caret at the end instead.
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                            if let tv = NSApp.keyWindow?.firstResponder as? NSTextView {
                                tv.setSelectedRange(NSRange(location: (tv.string as NSString).length, length: 0))
                            }
                        }
                    }
                case "banner": self.state.demoBanner()
                case "activity": self.state.demoActivity()
                case "volume": self.state.volume.demoHUD()
                case "hello": self.state.showHelloGreeting(force: true)
                case "facescan": self.state.triggerFaceScan(reason: .manual)
                case "settings": SettingsWindowController.shared.show()
                default: break
                }
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        WindowArrangementCoordinator.shared.stop()
        if let token = activityToken {
            ProcessInfo.processInfo.endActivity(token)
            activityToken = nil
        }
        for item in recoveryWorkItems { item.cancel() }
        recoveryWorkItems.removeAll()
        spaceRecoveryWork?.cancel()
    }

    private func recoverImmediately(reason: String, resetInteraction: Bool) {
        panels.recoverPanels(reason: reason, forceReorder: true, resetInteraction: resetInteraction)
        visibility.forceReevaluate()
    }

    /// Runs recovery right away and follows up after macOS finishes settling displays & Spaces.
    private func scheduleSystemRecovery(reason: String, resetInteraction: Bool) {
        for item in recoveryWorkItems { item.cancel() }
        recoveryWorkItems.removeAll()

        recoverImmediately(reason: reason, resetInteraction: resetInteraction)

        for delay in [0.85, 2.5] {
            let work = DispatchWorkItem { [weak self] in
                self?.recoverImmediately(reason: "\(reason)+\(delay)s", resetInteraction: false)
            }
            recoveryWorkItems.append(work)
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
        }
    }

    private func scheduleSpaceRecovery() {
        spaceRecoveryWork?.cancel()
        panels.recoverPanels(reason: "spaceChange", forceReorder: true)
        let work = DispatchWorkItem { [weak self] in
            self?.panels.recoverPanels(reason: "spaceChange+0.35s", forceReorder: true)
        }
        spaceRecoveryWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: work)
    }

    /// The CGEvent tap needs Accessibility. Re-run the install when the grant appears (tap replaces
    /// the observe-only monitors) or disappears (macOS disables the tap; fall back to monitors).
    private func rearmHotkeyIfNeeded() {
        let trusted = AXIsProcessTrusted()
        if hotkey.isActive != trusted { installHotkey() }
        VolumeController.shared.rearmTapIfNeeded()
        state.notificationWatcher.refreshLiveObserver()
        state.setAccessibilityGranted(trusted)
    }

    private func installHotkey() {
        let settings = AppSettings.shared
        hotkey.configure(keyCode: settings.hotkeyKeyCode, modifiers: settings.hotkeyFlags)
        if let m = globalMonitor { NSEvent.removeMonitor(m); globalMonitor = nil }
        if let m = localMonitor { NSEvent.removeMonitor(m); localMonitor = nil }

        if hotkey.start() { return }

        // Fallback: observe only (can't swallow). The global monitor still needs Accessibility to
        // see keys while another app is frontmost; the local one covers when we're frontmost.
        let code = UInt16(settings.hotkeyKeyCode)
        let flags = settings.hotkeyFlags.intersection([.command, .option, .control, .shift])
        let handler: (NSEvent) -> Void = { [weak self] event in
            let cleanFlags = event.modifierFlags.intersection([.command, .option, .control, .shift])
            if event.keyCode == 37 && cleanFlags == [.control, .option] { // ⌃⌥L Privacy Shield Lock
                DispatchQueue.main.async {
                    if self?.state.isShadeOpen == true { self?.state.closeShade() }
                    if self?.state.isLauncherOpen == true { self?.state.closeLauncher() }
                    FaceScanEngine.shared.activatePrivacyShield()
                }
                return
            }
            if event.keyCode == 45 && cleanFlags == [.control, .option] { // ⌃⌥N Quick Note
                self?.panels.ensureVisibleIfNeeded()
                self?.state.createQuickNote()
                return
            }
            guard event.keyCode == code, cleanFlags == flags else { return }
            self?.state.toggleLauncher()
        }
        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown, handler: handler)
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            handler(event)
            return event
        }
    }
}
