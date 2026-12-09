import AppKit
import AVFoundation
import Combine
import CryptoKit
import Darwin
import Foundation
import Security
import SwiftUI

// MARK: - Security Data Models

enum SecurityProtectionLevel: String, CaseIterable, Identifiable, Codable {
    case standard
    case high
    case veryHigh

    var id: String { rawValue }

    var title: String {
        switch self {
        case .standard: return "Standard"
        case .high: return "High"
        case .veryHigh: return "Very High"
        }
    }

    var shortBadge: String {
        switch self {
        case .standard: return "STANDARD"
        case .high: return "HIGH"
        case .veryHigh: return "VERY HIGH"
        }
    }

    var summary: String {
        switch self {
        case .standard:
            return "Downloads scanner, LaunchAgents/Daemons watch, and live SSH/VNC intrusion alerts."
        case .high:
            return "Adds unsigned cache/hidden process detection, BTM login items, browser debug port 9222, remote-control apps, and shell/proxy audits."
        case .veryHigh:
            return "Maximum on-device protection: real-time ~/Library/Caches malware drop watch, fake Apple app & stealth infostealer hunter, setuid-root escalation guard, live CDP/RAT monitoring, deep Mach-O string scan, and strict Stealth Firewall posture."
        }
    }

    var intrusionPollInterval: TimeInterval {
        switch self {
        case .standard: return 24
        case .high: return 18
        case .veryHigh: return 12
        }
    }

    static var current: SecurityProtectionLevel {
        SecurityProtectionLevel(rawValue: AppSettings.shared.securityProtectionLevel) ?? .veryHigh
    }
}

enum SecuritySeverity: String, Codable, Equatable, Comparable {
    case safe
    case info
    case warning
    case critical

    private var rank: Int {
        switch self {
        case .safe: return 0
        case .info: return 1
        case .warning: return 2
        case .critical: return 3
        }
    }

    static func < (lhs: SecuritySeverity, rhs: SecuritySeverity) -> Bool {
        lhs.rank < rhs.rank
    }

    var badgeTitle: String {
        switch self {
        case .safe: return "SAFE"
        case .info: return "INFO"
        case .warning: return "WARNING"
        case .critical: return "CRITICAL"
        }
    }

    var tint: Color {
        switch self {
        case .safe: return UI.semanticPositive
        case .info: return UI.info
        case .warning: return UI.semanticWarning
        case .critical: return UI.semanticCritical
        }
    }

    var symbol: String {
        switch self {
        case .safe: return "checkmark.shield.fill"
        case .info: return "shield.lefthalf.filled"
        case .warning: return "exclamationmark.shield.fill"
        case .critical: return "xmark.shield.fill"
        }
    }
}

enum SecurityCategory: String, Codable, Equatable {
    case fileThreat
    case hiddenThreat
    case persistence
    case remoteAccess
    case suspiciousProcess
    case sessionHijack
    case privilegeRisk
    case hardwareAccess
    case systemPosture

    var label: String {
        switch self {
        case .fileThreat: return "File Scan"
        case .hiddenThreat: return "Hidden Scan"
        case .persistence: return "Persistence"
        case .remoteAccess: return "Remote Access"
        case .suspiciousProcess: return "Process Guard"
        case .sessionHijack: return "Session Hijack"
        case .privilegeRisk: return "Privilege Risk"
        case .hardwareAccess: return "Hardware Spy"
        case .systemPosture: return "System Posture"
        }
    }
}

struct SecurityAlert: Identifiable, Equatable {
    let id: String
    let timestamp: Date
    let severity: SecuritySeverity
    let category: SecurityCategory
    let title: String
    let subtitle: String
    let details: String
    let targetPath: String?
    let sha256: String?
    let sourceApp: String?
    let indicators: [String]
    var processPID: Int32? = nil
    var isAcknowledged: Bool = false

    var canTerminateProcess: Bool {
        guard let pid = processPID,
              pid > 1,
              pid != ProcessInfo.processInfo.processIdentifier,
              severity >= .warning else { return false }
        // Only offer one-click stop for processes owned by the current user (kill(pid, 0) succeeds).
        guard kill(pid, 0) == 0 else { return false }
        if let targetPath,
           (targetPath.hasPrefix("/System/") || targetPath.hasPrefix("/usr/") || targetPath.hasPrefix("/Library/Apple/")) {
            return false
        }
        return true
    }

    var canMoveToTrash: Bool {
        guard (category == .fileThreat || category == .hiddenThreat || category == .persistence || category == .suspiciousProcess || category == .privilegeRisk || category == .remoteAccess),
              severity >= .warning,
              let targetPath,
              FileManager.default.fileExists(atPath: targetPath) else { return false }
        // Never offer one-click trash on core macOS system paths.
        let protectedPrefixes = ["/System/", "/usr/", "/bin/", "/sbin/", "/Library/Apple/"]
        if protectedPrefixes.contains(where: { targetPath.hasPrefix($0) }) { return false }
        // Ensure either the item or its parent directory is writable by the current user.
        let parentDir = (targetPath as NSString).deletingLastPathComponent
        return FileManager.default.isWritableFile(atPath: targetPath) || FileManager.default.isWritableFile(atPath: parentDir)
    }

    var canRevealInFinder: Bool {
        guard let targetPath else { return false }
        return FileManager.default.fileExists(atPath: targetPath)
    }

    var suggestedSettingsURL: String? {
        switch category {
        case .remoteAccess:
            return "x-apple.systempreferences:com.apple.Sharing-Settings.extension"
        case .systemPosture, .sessionHijack:
            return "x-apple.systempreferences:com.apple.Network-Settings.extension"
        case .persistence:
            return "x-apple.systempreferences:com.apple.LoginItems-Settings.extension"
        case .hardwareAccess:
            return "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera"
        default:
            return nil
        }
    }
}

struct SystemPostureItem: Identifiable, Equatable {
    let id: String
    let title: String
    let statusText: String
    let detail: String
    let severity: SecuritySeverity
    let settingsURL: String?
}

struct SecurityScanSummary: Equatable {
    let scannedAt: Date
    let protectionLevel: SecurityProtectionLevel
    let findingsCount: Int
    let criticalCount: Int
    let warningCount: Int
    let posturePassedCount: Int
    let postureTotalCount: Int
}

struct HiddenFilesScanSummary: Equatable {
    let scannedAt: Date
    let locationsChecked: Int
    let itemsInspected: Int
    let findingsCount: Int
    let criticalCount: Int
    let warningCount: Int
}

// MARK: - 48 kHz In-Memory Security Alert Sound (0% Idle CPU)

final class SecurityAlertSound {
    static let shared = SecurityAlertSound()
    private static let sampleRate: Double = 48_000

    private let queue = DispatchQueue(label: "com.kramaisland.securitysound", qos: .userInitiated)
    private var engine = AVAudioEngine()
    private var player = AVAudioPlayerNode()
    private var engineReady = false
    private var idlePauseWork: DispatchWorkItem?
    private let pcmFormat = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 2)!
    private var criticalBuffer: AVAudioPCMBuffer?
    private var warningBuffer: AVAudioPCMBuffer?
    private var safeBuffer: AVAudioPCMBuffer?

    private init() {
        criticalBuffer = Self.makeBuffer(
            duration: 0.72,
            pulses: [
                (freq: 880.0, start: 0.00, decay: 0.14, amp: 0.52),
                (freq: 659.25, start: 0.14, decay: 0.16, amp: 0.56),
                (freq: 880.0, start: 0.30, decay: 0.22, amp: 0.58),
            ],
            format: pcmFormat
        )
        warningBuffer = Self.makeBuffer(
            duration: 0.52,
            pulses: [
                (freq: 740.0, start: 0.00, decay: 0.16, amp: 0.44),
                (freq: 587.33, start: 0.16, decay: 0.22, amp: 0.48),
            ],
            format: pcmFormat
        )
        safeBuffer = Self.makeBuffer(
            duration: 0.42,
            pulses: [
                (freq: 587.33, start: 0.00, decay: 0.14, amp: 0.34),
                (freq: 880.0, start: 0.10, decay: 0.22, amp: 0.38),
            ],
            format: pcmFormat
        )
    }

    func play(for severity: SecuritySeverity) {
        guard AppSettings.shared.securityAlertSoundEnabled else { return }
        if VolumeController.shared.isMuted { return }
        let buffer: AVAudioPCMBuffer?
        switch severity {
        case .critical: buffer = criticalBuffer
        case .warning: buffer = warningBuffer
        case .safe: buffer = safeBuffer
        case .info: return
        }
        guard let buffer else { return }

        queue.async { [weak self] in
            guard let self else { return }
            if !self.engineReady { self.rebuildGraph() }
            if !self.engine.isRunning {
                do { try self.engine.start() } catch {
                    self.rebuildGraph()
                    try? self.engine.start()
                }
            }
            guard self.engine.isRunning else { return }
            self.player.volume = severity == .critical ? 0.78 : 0.56
            self.player.scheduleBuffer(buffer, at: nil, options: .interrupts)
            if !self.player.isPlaying { self.player.play() }

            self.idlePauseWork?.cancel()
            let work = DispatchWorkItem { [weak self] in
                guard let self, self.engine.isRunning else { return }
                self.engine.pause()
            }
            self.idlePauseWork = work
            self.queue.asyncAfter(deadline: .now() + 1.8, execute: work)
        }
    }

    private func rebuildGraph() {
        idlePauseWork?.cancel()
        idlePauseWork = nil
        if engine.isRunning { engine.stop() }
        engine.reset()
        player = AVAudioPlayerNode()
        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: pcmFormat)
        engine.prepare()
        engineReady = true
    }

    private static func makeBuffer(
        duration: Double,
        pulses: [(freq: Double, start: Double, decay: Double, amp: Double)],
        format: AVAudioFormat
    ) -> AVAudioPCMBuffer? {
        let count = Int(duration * sampleRate)
        guard count > 0, let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count)) else {
            return nil
        }
        buf.frameLength = AVAudioFrameCount(count)
        var mono = [Double](repeating: 0, count: count)
        let twoPi = 2.0 * Double.pi
        for p in pulses {
            let startIdx = max(0, Int(p.start * sampleRate))
            let attackSamples = max(1, Int(0.006 * sampleRate))
            for i in startIdx..<count {
                let t = Double(i - startIdx) / sampleRate
                let env: Double
                if i - startIdx < attackSamples {
                    let frac = Double(i - startIdx) / Double(attackSamples)
                    env = 0.5 - 0.5 * cos(Double.pi * frac)
                } else {
                    env = exp(-t / max(0.02, p.decay))
                }
                if env < 0.0005 { break }
                let s = sin(twoPi * p.freq * t) + 0.18 * sin(twoPi * p.freq * 2.0 * t)
                mono[i] += s * env * p.amp
            }
        }
        // DC subtraction followed by raised-cosine fade-in/out for exact 0.0000 endpoints.
        let mean = mono.reduce(0, +) / Double(count)
        let peak = mono.map { abs($0 - mean) }.max() ?? 1.0
        let norm = peak > 0.001 ? min(1.0, 0.72 / peak) : 1.0
        let fadeIn = min(240, count / 8)
        let fadeOut = min(720, count / 4)
        for i in 0..<count {
            var v = (mono[i] - mean) * norm
            if i < fadeIn {
                v *= 0.5 - 0.5 * cos(Double.pi * Double(i) / Double(fadeIn))
            }
            if i >= count - fadeOut {
                let rem = Double(count - 1 - i) / Double(max(1, fadeOut - 1))
                v *= 0.5 - 0.5 * cos(Double.pi * rem)
            }
            mono[i] = v
        }
        mono[0] = 0
        mono[count - 1] = 0
        if let ch = buf.floatChannelData {
            for i in 0..<count {
                let f = Float(mono[i])
                ch[0][i] = f
                ch[1][i] = f
            }
        }
        return buf
    }
}

// MARK: - Security Shield Engine (Very High Security Edition)

/// 100% on-device native macOS Security Guard (Standard / High / Very High):
/// 1. Real-time `~/Downloads` & manual drag/drop file scanner (Apple Security.framework code signing,
///    fake Apple bundle impersonation, stealth LSBackgroundOnly/LSUIElement detection, quarantine origin,
///    Unicode RLO / double-extension & magic-byte masquerading, static script & Mach-O infostealer heuristics,
///    setuid-root escalation checks, SHA-256 digest).
/// 2. Real-time Persistence Guard (`~/Library/LaunchAgents`, `/Library/LaunchAgents`, `/Library/LaunchDaemons`)
///    + macOS Background Task Management (`sfltool dumpbtm`) audit + shell profile & crontab audit.
/// 3. Real-time `~/Library/Caches` Malware Drop Guard (`O_EVTONLY` DispatchSource, 0% idle CPU) catching
///    fake Apple apps (e.g., `~/Library/Caches/com.apple.finder/Finder.app`) & unsigned stealth payloads.
/// 4. Active Intrusion, Process & Session-Hijack Monitor:
///    - Live SSH / VNC / ARD connections & `who` sessions
///    - Live & installed remote-control / RAT software (AnyDesk, TeamViewer, RustDesk, ScreenConnect, etc.)
///    - Browser Remote Debugging / CDP port exposure (`9222`, `9223`, `9229`) that allows cookie/session theft
///    - Unsigned/ad-hoc/tampered running binaries from Caches, hidden dot-dirs, `/tmp`, `/Users/Shared`
///    - Root processes running from `/Users/` & `setuid`-root binaries inside user/world-writable directories
///    - Reverse shells, live pipe-to-shell droppers, and `osascript` password phishing
/// 5. Live 10-Point macOS System Security Posture Audit (SIP, Gatekeeper, FileVault, Firewall + Stealth Mode,
///    XProtect, SSH/VNC Listeners, Browser Debug Port 9222, SMB Guest Sharing, Remote-Control Apps, MDM/Proxy).
final class SecurityShieldEngine: ObservableObject {
    static let shared = SecurityShieldEngine()

    @Published private(set) var activeAlert: SecurityAlert?
    @Published private(set) var isScanning = false
    @Published private(set) var scanningLabel: String = ""
    @Published private(set) var alerts: [SecurityAlert] = []
    @Published private(set) var posture: [SystemPostureItem] = []
    @Published private(set) var lastScanSummary: SecurityScanSummary?
    @Published private(set) var lastHiddenScanSummary: HiddenFilesScanSummary?
    @Published var isAlertHovered = false {
        didSet {
            if isAlertHovered {
                alertDismissWork?.cancel()
            } else if let alert = activeAlert {
                scheduleAutoDismiss(for: alert)
            }
        }
    }

    var protectionLevel: SecurityProtectionLevel {
        SecurityProtectionLevel.current
    }

    var unacknowledgedThreatCount: Int {
        alerts.filter { !$0.isAcknowledged && $0.severity >= .warning }.count
    }

    var highestActiveSeverity: SecuritySeverity {
        alerts.filter { !$0.isAcknowledged }.map(\.severity).max() ?? .safe
    }

    /// Invoked whenever a new Dynamic Island alert should wake the island.
    var onAlertPresented: ((SecurityAlert) -> Void)?

    private let scanQueue = DispatchQueue(label: "com.kramaisland.security.scan", qos: .utility)

    // Watcher 1: ~/Downloads
    private var downloadsSource: DispatchSourceFileSystemObject?
    private var downloadsFD: Int32 = -1
    private var knownDownloads: Set<String> = []
    private var pendingDownloadWork: [String: DispatchWorkItem] = [:]

    // Watcher 2: LaunchAgents & LaunchDaemons
    private var persistenceSources: [String: (fd: Int32, source: DispatchSourceFileSystemObject)] = [:]
    private var knownPersistence: [String: [String: Date]] = [:]

    // Watcher 3: ~/Library/Caches malware drop guard (Very High / High)
    private var cachesSource: DispatchSourceFileSystemObject?
    private var cachesFD: Int32 = -1
    private var knownCachesEntries: Set<String> = []

    // Watcher 4: Live Intrusion, Process, RAT & Browser Debug Monitor
    private var intrusionTimer: Timer?
    private var activePollInterval: TimeInterval = 0
    private var knownRemoteKeys: Set<String> = []
    private var knownSuspiciousPIDs: Set<Int32> = []
    private var knownSessionKeys: Set<String> = []
    private var hasSeededIntrusionBaseline = false

    private var alertDismissWork: DispatchWorkItem?
    private var started = false
    private var cameraCancellable: AnyCancellable?
    private var micCancellable: AnyCancellable?
    private var lastCameraState = false
    private var lastMicState = false

    private static let persistenceDirs: [String] = [
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/LaunchAgents").path,
        "/Library/LaunchAgents",
        "/Library/LaunchDaemons",
    ]

    private static let cachesDirPath: String =
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Caches").path

    private init() {}

    // MARK: - Lifecycle

    func start() {
        guard !started else {
            syncWithSettings()
            return
        }
        started = true
        syncWithSettings()
        // Initial lightweight posture read off main thread (never spams island on launch).
        refreshPostureAsync()
    }

    func bindHardwareStatus(_ status: SystemStatus) {
        cameraCancellable?.cancel()
        lastCameraState = status.cameraInUse
        cameraCancellable = status.$cameraInUse
            .receive(on: DispatchQueue.main)
            .sink { [weak self] inUse in
                guard let self else { return }
                let turnedOn = inUse && !self.lastCameraState
                self.lastCameraState = inUse
                guard turnedOn else { return }
                let s = AppSettings.shared
                guard s.securityGuardEnabled, s.securityCameraAlertEnabled else { return }
                if FaceScanEngine.shared.phase != .idle
                    || FaceScanEngine.shared.isEnrolling
                    || IslandState.shared?.showMirror == true { return }
                let frontApp = NSWorkspace.shared.frontmostApplication?.localizedName ?? "An application"
                let alert = SecurityAlert(
                    id: "camera.active.\(Int(Date().timeIntervalSince1970))",
                    timestamp: Date(),
                    severity: .warning,
                    category: .hardwareAccess,
                    title: "MacBook Camera Activated",
                    subtitle: "Camera turned on while \(frontApp) is active",
                    details: "macOS reported your MacBook camera became active. If you did not start a video call or camera app, check running apps or revoke Camera access in System Settings ▸ Privacy & Security.",
                    targetPath: nil,
                    sha256: nil,
                    sourceApp: frontApp,
                    indicators: ["Live Camera ON", "Frontmost: \(frontApp)"]
                )
                self.recordAndPresent(alert, showInIsland: true)
            }

        micCancellable?.cancel()
        lastMicState = status.micInUse
        micCancellable = status.$micInUse
            .receive(on: DispatchQueue.main)
            .sink { [weak self] inUse in
                guard let self else { return }
                let turnedOn = inUse && !self.lastMicState
                self.lastMicState = inUse
                guard turnedOn else { return }
                let s = AppSettings.shared
                guard s.securityGuardEnabled, s.securityMicrophoneAlertEnabled else { return }
                let frontApp = NSWorkspace.shared.frontmostApplication?.localizedName ?? "An application"
                let alert = SecurityAlert(
                    id: "mic.active.\(Int(Date().timeIntervalSince1970))",
                    timestamp: Date(),
                    severity: .warning,
                    category: .hardwareAccess,
                    title: "MacBook Microphone Activated",
                    subtitle: "Microphone recording started while \(frontApp) is active",
                    details: "macOS reported your microphone became active. If you did not start a call or voice recording, inspect active apps or revoke Microphone access in System Settings ▸ Privacy & Security.",
                    targetPath: nil,
                    sha256: nil,
                    sourceApp: frontApp,
                    indicators: ["Live Mic ON", "Frontmost: \(frontApp)"]
                )
                self.recordAndPresent(alert, showInIsland: true)
            }
    }

    func syncWithSettings() {
        let s = AppSettings.shared
        let level = SecurityProtectionLevel.current

        guard s.securityGuardEnabled else {
            stopDownloadsWatcher()
            stopPersistenceWatchers()
            stopCachesWatcher()
            stopIntrusionMonitor()
            return
        }

        if s.securityAutoScanDownloads {
            startDownloadsWatcher()
        } else {
            stopDownloadsWatcher()
        }

        if s.securityWatchPersistence {
            startPersistenceWatchers()
        } else {
            stopPersistenceWatchers()
        }

        if s.securityWatchCacheDrops && level != .standard {
            startCachesWatcher()
        } else {
            stopCachesWatcher()
        }

        if s.securityWatchIntrusion {
            startIntrusionMonitor(interval: level.intrusionPollInterval)
        } else {
            stopIntrusionMonitor()
        }
    }

    // MARK: - Public User Actions

    /// Opens native macOS NSOpenPanel so user can pick any file, app, DMG, script, or installer to scan.
    func pickAndScanFile() {
        DispatchQueue.main.async {
            let panel = NSOpenPanel()
            panel.title = "Select File or App to Scan for Threats"
            panel.prompt = "Scan File"
            panel.canChooseFiles = true
            panel.canChooseDirectories = true
            panel.allowsMultipleSelection = true
            panel.treatsFilePackagesAsDirectories = false
            NSApp.activate(ignoringOtherApps: true)
            if panel.runModal() == .OK {
                for url in panel.urls {
                    self.scanFile(url, isManual: true)
                }
            }
        }
    }

    /// Scans any local file or `.app` bundle off the main thread and alerts inside the Dynamic Island.
    func scanFile(_ url: URL, isManual: Bool = true) {
        let resolved = (url as NSURL).filePathURL ?? url.standardizedFileURL
        let name = resolved.lastPathComponent
        let level = SecurityProtectionLevel.current

        if isManual {
            DispatchQueue.main.async {
                self.isScanning = true
                self.scanningLabel = "Scanning \(name)…"
                let scanningAlert = SecurityAlert(
                    id: "scanning.\(name)",
                    timestamp: Date(),
                    severity: .info,
                    category: .fileThreat,
                    title: "Scanning \(name)",
                    subtitle: "Checking signature, impersonation, Mach-O & stealer heuristics…",
                    details: resolved.path,
                    targetPath: resolved.path,
                    sha256: nil,
                    sourceApp: nil,
                    indicators: [level.shortBadge, "On-Device Scan"]
                )
                self.presentInIsland(scanningAlert, playSound: false, autoDismissSeconds: 8)
            }
        }

        scanQueue.async { [weak self] in
            guard let self else { return }
            let alert = Self.analyzeFile(at: resolved, level: level)
            DispatchQueue.main.async {
                if isManual {
                    self.isScanning = false
                    self.scanningLabel = ""
                }
                let shouldPopIsland = isManual || alert.severity >= .warning
                self.recordAndPresent(alert, showInIsland: shouldPopIsland)
            }
        }
    }

    /// Runs a comprehensive live Mac security, malware & hacking audit tailored to the active Security Level.
    func runFullMacSecurityCheck(showResultInIsland: Bool = true) {
        let level = SecurityProtectionLevel.current
        DispatchQueue.main.async {
            self.isScanning = true
            self.scanningLabel = "Running \(level.title) MacBook security & malware audit…"
            if showResultInIsland {
                let progress = SecurityAlert(
                    id: "maccheck.running",
                    timestamp: Date(),
                    severity: .info,
                    category: .systemPosture,
                    title: "Deep MacBook Security Check",
                    subtitle: "Scanning processes, fake Apple apps, BTM login items, CDP 9222, RATs & defenses…",
                    details: "",
                    targetPath: nil,
                    sha256: nil,
                    sourceApp: nil,
                    indicators: [level.shortBadge, "Processes & Caches", "BTM & Ports"]
                )
                self.presentInIsland(progress, playSound: false, autoDismissSeconds: 18)
            }
        }

        scanQueue.async { [weak self] in
            guard let self else { return }
            let postureItems = Self.auditSystemPosture(level: level)
            let remoteFindings = Self.checkActiveRemoteAccess(level: level, includeInstalledIdle: level != .standard)
            let processFindings = Self.checkSuspiciousProcesses(level: level)
            let persistenceFindings = Self.auditExistingPersistence()
            var extraFindings: [SecurityAlert] = []
            var hiddenStats: HiddenFilesScanSummary?
            if level != .standard {
                extraFindings += Self.auditCacheAndHiddenApps()
                let hiddenResult = Self.auditDeepHiddenFilesAndPatchedApps()
                extraFindings += hiddenResult.alerts
                hiddenStats = HiddenFilesScanSummary(
                    scannedAt: Date(),
                    locationsChecked: hiddenResult.locationsChecked,
                    itemsInspected: hiddenResult.itemsInspected,
                    findingsCount: hiddenResult.alerts.count,
                    criticalCount: hiddenResult.alerts.filter { $0.severity == .critical }.count,
                    warningCount: hiddenResult.alerts.filter { $0.severity == .warning }.count
                )
                extraFindings += Self.checkBrowserDebugPorts(level: level)
                extraFindings += Self.auditShellCronAndNetworkHijacks()
                extraFindings += Self.auditBTMLoginItems()
            }

            let combined = Self.deduplicateAlerts(
                remoteFindings + processFindings + persistenceFindings + extraFindings
            ).sorted { lhs, rhs in
                if lhs.severity != rhs.severity { return lhs.severity > rhs.severity }
                return lhs.title < rhs.title
            }

            let criticalCount = combined.filter { $0.severity == .critical }.count
            let warningCount = combined.filter { $0.severity == .warning }.count
            let passedPosture = postureItems.filter { $0.severity == .safe }.count
            let summary = SecurityScanSummary(
                scannedAt: Date(),
                protectionLevel: level,
                findingsCount: combined.count,
                criticalCount: criticalCount,
                warningCount: warningCount,
                posturePassedCount: passedPosture,
                postureTotalCount: postureItems.count
            )

            DispatchQueue.main.async {
                self.isScanning = false
                self.scanningLabel = ""
                self.posture = postureItems
                self.lastScanSummary = summary
                if let hiddenStats {
                    self.lastHiddenScanSummary = hiddenStats
                }

                for finding in combined {
                    self.recordAlert(finding)
                }

                guard showResultInIsland else { return }
                if let topThreat = combined.first(where: { $0.severity >= .warning }) {
                    // If multiple threats were found, summarize total count on the top threat's subtitle.
                    let extraCount = combined.filter { $0.severity >= .warning }.count - 1
                    let displayAlert: SecurityAlert
                    if extraCount > 0 {
                        displayAlert = SecurityAlert(
                            id: topThreat.id,
                            timestamp: topThreat.timestamp,
                            severity: topThreat.severity,
                            category: topThreat.category,
                            title: topThreat.title,
                            subtitle: "\(topThreat.subtitle) (+\(extraCount) more in Security Guard)",
                            details: topThreat.details,
                            targetPath: topThreat.targetPath,
                            sha256: topThreat.sha256,
                            sourceApp: topThreat.sourceApp,
                            indicators: topThreat.indicators,
                            processPID: topThreat.processPID,
                            isAcknowledged: topThreat.isAcknowledged
                        )
                    } else {
                        displayAlert = topThreat
                    }
                    self.presentInIsland(displayAlert, playSound: true)
                } else {
                    let postureIssues = postureItems.filter { $0.severity >= .warning }
                    let severity: SecuritySeverity = postureIssues.isEmpty ? .safe : (postureIssues.contains { $0.severity == .critical } ? .critical : .warning)
                    let title = postureIssues.isEmpty ? "MacBook Clean · \(level.title) Guard" : "\(postureIssues.count) Posture Warning\(postureIssues.count == 1 ? "" : "s")"
                    let subtitle = postureIssues.isEmpty
                        ? "0 active malware or intrusions · \(passedPosture)/\(postureItems.count) defenses verified"
                        : postureIssues.prefix(2).map(\.title).joined(separator: " · ")
                    let summaryAlert = SecurityAlert(
                        id: "maccheck.result.\(Int(Date().timeIntervalSince1970))",
                        timestamp: Date(),
                        severity: severity,
                        category: .systemPosture,
                        title: title,
                        subtitle: subtitle,
                        details: "Audited active processes, fake Apple cache apps, BTM login items, LaunchAgents/Daemons, setuid-root risks, SSH/VNC/RAT access, browser debug port 9222, SMB guest sharing, shell profiles, proxy/hosts, and macOS system defenses.",
                        targetPath: nil,
                        sha256: nil,
                        sourceApp: nil,
                        indicators: postureIssues.isEmpty
                            ? ["0 Malware", "0 Intrusions", "\(passedPosture)/\(postureItems.count) Defenses"]
                            : Array(postureIssues.prefix(3).map { "\($0.title): \($0.statusText)" })
                    )
                    self.recordAndPresent(summaryAlert, showInIsland: true)
                }
            }
        }
    }

    /// Runs a dedicated deep audit for hidden files (dot-files, macOS `UF_HIDDEN`/`chflags hidden`
    /// items, stealth executables, patched/dylib-injected apps, PrivilegedHelperTools,
    /// NativeMessagingHosts, Scripts/Services, and hidden `setuid`-root binaries).
    func runDeepHiddenFilesScan(showResultInIsland: Bool = true) {
        DispatchQueue.main.async {
            self.isScanning = true
            self.scanningLabel = "Deep scanning hidden files, chflags hidden items & patched apps…"
            if showResultInIsland {
                let progress = SecurityAlert(
                    id: "hiddenscan.running",
                    timestamp: Date(),
                    severity: .info,
                    category: .hiddenThreat,
                    title: "Deep Hidden-File Scan",
                    subtitle: "Inspecting dotfiles, chflags UF_HIDDEN, Caches, /Users/Shared, helpers & patched apps…",
                    details: "",
                    targetPath: nil,
                    sha256: nil,
                    sourceApp: nil,
                    indicators: ["UF_HIDDEN & Dotfiles", "Patched Apps", "Helpers & BTM"]
                )
                self.presentInIsland(progress, playSound: false, autoDismissSeconds: 20)
            }
        }

        scanQueue.async { [weak self] in
            guard let self else { return }
            let deep = Self.auditDeepHiddenFilesAndPatchedApps()
            let cacheApps = Self.auditCacheAndHiddenApps()
            let btmItems = Self.auditBTMLoginItems()
            let combined = Self.deduplicateAlerts(deep.alerts + cacheApps + btmItems).sorted { lhs, rhs in
                if lhs.severity != rhs.severity { return lhs.severity > rhs.severity }
                return lhs.title < rhs.title
            }
            let criticalCount = combined.filter { $0.severity == .critical }.count
            let warningCount = combined.filter { $0.severity == .warning }.count
            let summary = HiddenFilesScanSummary(
                scannedAt: Date(),
                locationsChecked: deep.locationsChecked,
                itemsInspected: deep.itemsInspected,
                findingsCount: combined.count,
                criticalCount: criticalCount,
                warningCount: warningCount
            )

            DispatchQueue.main.async {
                self.isScanning = false
                self.scanningLabel = ""
                self.lastHiddenScanSummary = summary

                for finding in combined {
                    self.recordAlert(finding)
                }

                guard showResultInIsland else { return }
                if let top = combined.first(where: { $0.severity >= .warning }) {
                    let extra = combined.filter { $0.severity >= .warning }.count - 1
                    let display = extra > 0
                        ? SecurityAlert(
                            id: top.id,
                            timestamp: top.timestamp,
                            severity: top.severity,
                            category: top.category,
                            title: top.title,
                            subtitle: "\(top.subtitle) (+\(extra) more hidden finding\(extra == 1 ? "" : "s"))",
                            details: top.details,
                            targetPath: top.targetPath,
                            sha256: top.sha256,
                            sourceApp: top.sourceApp,
                            indicators: top.indicators,
                            processPID: top.processPID,
                            isAcknowledged: top.isAcknowledged
                        )
                        : top
                    self.presentInIsland(display, playSound: true)
                } else {
                    let cleanAlert = SecurityAlert(
                        id: "hiddenscan.clean.\(Int(Date().timeIntervalSince1970))",
                        timestamp: Date(),
                        severity: .safe,
                        category: .hiddenThreat,
                        title: "No Hidden Threats Found",
                        subtitle: "Inspected \(deep.itemsInspected) items across \(deep.locationsChecked) stealth macOS locations",
                        details: "Checked hidden dotfiles, chflags UF_HIDDEN files, ~/Library/Caches, ~/Library/Application Support, /Applications (self-signed & dylib-injected apps), /Users/Shared, /tmp, /Library/PrivilegedHelperTools, NativeMessagingHosts, Scripts/Services, setuid-root binaries, and BTM login items.",
                        targetPath: nil,
                        sha256: nil,
                        sourceApp: nil,
                        indicators: ["0 Hidden Malware", "\(deep.itemsInspected) Checked", "\(deep.locationsChecked) Locations"]
                    )
                    self.recordAndPresent(cleanAlert, showInIsland: true)
                }
            }
        }
    }

    func refreshPostureAsync() {
        let level = SecurityProtectionLevel.current
        scanQueue.async { [weak self] in
            let items = Self.auditSystemPosture(level: level)
            DispatchQueue.main.async {
                self?.posture = items
            }
        }
    }

    /// Safe test alert so the user can preview the Dynamic Island security alert without downloading real malware.
    func triggerPreviewAlert() {
        let preview = SecurityAlert(
            id: "preview.\(Int(Date().timeIntervalSince1970))",
            timestamp: Date(),
            severity: .critical,
            category: .suspiciousProcess,
            title: "Preview: Fake Apple App Malware",
            subtitle: "~/Library/Caches/com.apple.finder/Finder.app · Unsigned background infostealer",
            details: "Safe preview showing how KramaIsland's Very High Security Guard warns you inside the Dynamic Island when a fake Apple system app, unsigned cache malware, setuid-root escalation, browser debug port exposure, or unauthorized remote session is detected.",
            targetPath: nil,
            sha256: "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855",
            sourceApp: "Preview Test",
            indicators: ["Fake Finder App", "Ad-Hoc Unsigned", "Cache Persistence"]
        )
        presentInIsland(preview, playSound: true, autoDismissSeconds: 12)
    }

    func dismissIslandAlert() {
        DispatchQueue.main.async {
            self.alertDismissWork?.cancel()
            self.alertDismissWork = nil
            withAnimation(Motion.quick) {
                self.activeAlert = nil
            }
        }
    }

    func acknowledgeAll() {
        DispatchQueue.main.async {
            for i in self.alerts.indices {
                self.alerts[i].isAcknowledged = true
            }
        }
    }

    func clearHistory() {
        DispatchQueue.main.async {
            self.alerts.removeAll()
        }
    }

    /// Safely terminates an active user-owned suspicious process (SIGTERM then SIGKILL fallback).
    func terminateProcess(_ alert: SecurityAlert) {
        guard alert.canTerminateProcess, let pid = alert.processPID else { return }
        Feedback.tap()
        scanQueue.async { [weak self] in
            guard let self else { return }
            _ = kill(pid, SIGTERM)
            usleep(400_000)
            if kill(pid, 0) == 0 {
                _ = kill(pid, SIGKILL)
                usleep(150_000)
            }
            let stopped = kill(pid, 0) != 0
            DispatchQueue.main.async {
                if let idx = self.alerts.firstIndex(where: { $0.id == alert.id }) {
                    self.alerts[idx].processPID = stopped ? nil : pid
                    if stopped && !alert.canMoveToTrash {
                        self.alerts[idx].isAcknowledged = true
                    }
                }
                let resultAlert = SecurityAlert(
                    id: "stopped.\(pid)",
                    timestamp: Date(),
                    severity: stopped ? .safe : .warning,
                    category: alert.category,
                    title: stopped ? "Suspicious Process Stopped" : "Could Not Stop PID \(pid)",
                    subtitle: stopped ? "Terminated PID \(pid) — remove its file if still on disk" : "Process may require administrator privileges to terminate",
                    details: alert.targetPath ?? "PID \(pid)",
                    targetPath: alert.targetPath,
                    sha256: alert.sha256,
                    sourceApp: alert.sourceApp,
                    indicators: [stopped ? "PID \(pid) Stopped" : "Admin Required"]
                )
                self.presentInIsland(resultAlert, playSound: true, autoDismissSeconds: 5.5)
            }
        }
    }

    func moveToTrash(_ alert: SecurityAlert) {
        guard alert.canMoveToTrash, let path = alert.targetPath else { return }
        // If there is also an active user-owned process tied to this file, stop it first.
        if alert.canTerminateProcess, let pid = alert.processPID {
            _ = kill(pid, SIGTERM)
        }
        let url = URL(fileURLWithPath: path)
        var trashedURL: NSURL?
        do {
            try FileManager.default.trashItem(at: url, resultingItemURL: &trashedURL)
            Feedback.tap()
            if let idx = alerts.firstIndex(where: { $0.id == alert.id }) {
                alerts[idx].isAcknowledged = true
            }
            let confirmed = SecurityAlert(
                id: "trashed.\(url.lastPathComponent)",
                timestamp: Date(),
                severity: .safe,
                category: alert.category,
                title: "Moved to Trash",
                subtitle: "\(url.lastPathComponent) was quarantined to Trash",
                details: trashedURL?.path ?? path,
                targetPath: nil,
                sha256: alert.sha256,
                sourceApp: alert.sourceApp,
                indicators: ["Removed Safely"]
            )
            presentInIsland(confirmed, playSound: true, autoDismissSeconds: 4.5)
        } catch {
            NSLog("KramaIsland Security: failed to trash %@: %@", path, error.localizedDescription)
        }
    }

    func revealInFinder(_ alert: SecurityAlert) {
        guard let path = alert.targetPath else { return }
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
        dismissIslandAlert()
    }

    func copyHash(_ sha256: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(sha256, forType: .string)
        Feedback.tap()
    }

    func openVirusTotalSearch(sha256: String) {
        guard let url = URL(string: "https://www.virustotal.com/gui/file/\(sha256)") else { return }
        NSWorkspace.shared.open(url)
    }

    func copySecurityReport() {
        var lines: [String] = []
        lines.append("# KramaIsland Security Guard Report")
        lines.append("- Generated: \(Date().formatted(date: .abbreviated, time: .shortened))")
        lines.append("- Protection Level: \(protectionLevel.title)")
        if let s = lastScanSummary {
            lines.append("- Last Deep Check: \(s.scannedAt.formatted(date: .omitted, time: .shortened)) · \(s.criticalCount) critical, \(s.warningCount) warning · \(s.posturePassedCount)/\(s.postureTotalCount) defenses OK")
        }
        lines.append("")
        lines.append("## macOS Security Posture")
        for item in posture {
            lines.append("- [\(item.severity.badgeTitle)] **\(item.title)**: \(item.statusText) — \(item.detail)")
        }
        lines.append("")
        lines.append("## Recorded Findings & Alerts (\(alerts.count))")
        if alerts.isEmpty {
            lines.append("- None")
        } else {
            for a in alerts.prefix(25) {
                lines.append("- [\(a.severity.badgeTitle)] **\(a.title)** (\(a.category.label)) — \(a.subtitle)")
                if let p = a.targetPath { lines.append("  - Path: `\(p)`") }
                if let sha = a.sha256 { lines.append("  - SHA-256: `\(sha)`") }
            }
        }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(lines.joined(separator: "\n"), forType: .string)
        Feedback.tap()
    }

    // MARK: - Internal Presentation

    private static func deduplicateAlerts(_ items: [SecurityAlert]) -> [SecurityAlert] {
        var seen: Set<String> = []
        var out: [SecurityAlert] = []
        for item in items {
            if seen.insert(item.id).inserted {
                out.append(item)
            }
        }
        return out
    }

    private func recordAlert(_ alert: SecurityAlert) {
        if let existing = alerts.firstIndex(where: { $0.id == alert.id }) {
            alerts[existing] = alert
        } else {
            alerts.insert(alert, at: 0)
        }
        if alerts.count > 60 {
            alerts.removeLast(alerts.count - 60)
        }
    }

    private func recordAndPresent(_ alert: SecurityAlert, showInIsland: Bool) {
        recordAlert(alert)
        guard showInIsland else { return }
        let isQuiet = IslandState.shared?.isQuiet ?? false
        let canBreakQuiet = AppSettings.shared.securityBreakthroughQuiet && alert.severity >= .warning
        if isQuiet && !canBreakQuiet && alert.category != .fileThreat {
            return
        }
        presentInIsland(alert, playSound: alert.severity != .info)
    }

    private func presentInIsland(_ alert: SecurityAlert, playSound: Bool, autoDismissSeconds: TimeInterval? = nil) {
        DispatchQueue.main.async {
            self.alertDismissWork?.cancel()
            withAnimation(Motion.spring) {
                self.activeAlert = alert
            }
            if playSound {
                SecurityAlertSound.shared.play(for: alert.severity)
            }
            self.onAlertPresented?(alert)
            let timeout = autoDismissSeconds ?? Self.defaultDisplayDuration(for: alert.severity)
            self.scheduleAutoDismiss(for: alert, after: timeout)
        }
    }

    private static func defaultDisplayDuration(for severity: SecuritySeverity) -> TimeInterval {
        switch severity {
        case .critical: return 20.0
        case .warning: return 13.0
        case .safe: return 6.0
        case .info: return 8.0
        }
    }

    private func scheduleAutoDismiss(for alert: SecurityAlert, after seconds: TimeInterval? = nil) {
        alertDismissWork?.cancel()
        guard !isAlertHovered else { return }
        let delay = seconds ?? Self.defaultDisplayDuration(for: alert.severity)
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.activeAlert?.id == alert.id, !self.isAlertHovered else { return }
            withAnimation(Motion.quick) {
                self.activeAlert = nil
            }
        }
        alertDismissWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    // MARK: - Watcher 1: Real-Time ~/Downloads Threat Guard (0% Idle CPU)

    private func startDownloadsWatcher() {
        guard downloadsSource == nil else { return }
        let downloadsURL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Downloads")
        knownDownloads = Set((try? FileManager.default.contentsOfDirectory(atPath: downloadsURL.path)) ?? [])

        let fd = open(downloadsURL.path, O_EVTONLY)
        guard fd >= 0 else { return }
        downloadsFD = fd
        let src = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .extend, .rename], queue: scanQueue)
        src.setEventHandler { [weak self] in
            self?.handleDownloadsDirectoryChanged(downloadsURL)
        }
        src.setCancelHandler { [fd] in close(fd) }
        src.resume()
        downloadsSource = src
    }

    private func stopDownloadsWatcher() {
        downloadsSource?.cancel()
        downloadsSource = nil
        downloadsFD = -1
        for (_, work) in pendingDownloadWork { work.cancel() }
        pendingDownloadWork.removeAll()
    }

    private func handleDownloadsDirectoryChanged(_ dir: URL) {
        guard let entries = try? FileManager.default.contentsOfDirectory(atPath: dir.path) else { return }
        let currentSet = Set(entries)
        let added = currentSet.subtracting(knownDownloads)
        knownDownloads = currentSet

        let partialExts: Set<String> = ["crdownload", "download", "part", "tmp", "filepart"]
        for name in added {
            if name == ".DS_Store" || name == ".localized" { continue }
            let url = dir.appendingPathComponent(name)
            let ext = url.pathExtension.lowercased()
            if partialExts.contains(ext) { continue }

            pendingDownloadWork[name]?.cancel()
            let work = DispatchWorkItem { [weak self] in
                guard let self else { return }
                self.pendingDownloadWork.removeValue(forKey: name)
                guard FileManager.default.fileExists(atPath: url.path) else { return }
                self.scanFile(url, isManual: false)
            }
            pendingDownloadWork[name] = work
            scanQueue.asyncAfter(deadline: .now() + 1.2, execute: work)
        }
    }

    // MARK: - Watcher 2: Real-Time Persistence Guard (LaunchAgents & LaunchDaemons)

    private func startPersistenceWatchers() {
        guard persistenceSources.isEmpty else { return }
        for dir in Self.persistenceDirs {
            guard FileManager.default.fileExists(atPath: dir) else { continue }
            knownPersistence[dir] = Self.snapshotDirectoryModDates(dir)
            let fd = open(dir, O_EVTONLY)
            guard fd >= 0 else { continue }
            let src = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .rename, .extend], queue: scanQueue)
            src.setEventHandler { [weak self] in
                self?.handlePersistenceDirChanged(dir)
            }
            src.setCancelHandler { [fd] in close(fd) }
            src.resume()
            persistenceSources[dir] = (fd, src)
        }
    }

    private func stopPersistenceWatchers() {
        for (_, pair) in persistenceSources {
            pair.source.cancel()
        }
        persistenceSources.removeAll()
    }

    private static func snapshotDirectoryModDates(_ dir: String) -> [String: Date] {
        var map: [String: Date] = [:]
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: dir) else { return map }
        for name in names where name.hasSuffix(".plist") {
            let full = (dir as NSString).appendingPathComponent(name)
            if let attrs = try? FileManager.default.attributesOfItem(atPath: full),
               let mod = attrs[.modificationDate] as? Date {
                map[name] = mod
            } else {
                map[name] = Date.distantPast
            }
        }
        return map
    }

    private func handlePersistenceDirChanged(_ dir: String) {
        let prev = knownPersistence[dir] ?? [:]
        let curr = Self.snapshotDirectoryModDates(dir)
        knownPersistence[dir] = curr

        for (name, modDate) in curr {
            if name == "com.kramaisland.app.plist" { continue }
            let isNew = prev[name] == nil
            let isModified = prev[name] != nil && prev[name] != modDate
            guard isNew || isModified else { continue }

            let fullPath = (dir as NSString).appendingPathComponent(name)
            let alert = Self.inspectLaunchPlist(at: fullPath, eventLabel: isNew ? "New" : "Modified", isLiveEvent: true)
            DispatchQueue.main.async {
                self.recordAndPresent(alert, showInIsland: true)
            }
        }
    }

    // MARK: - Watcher 3: Real-Time ~/Library/Caches Malware Drop Guard (0% Idle CPU)

    private func startCachesWatcher() {
        guard cachesSource == nil else { return }
        let dir = Self.cachesDirPath
        guard FileManager.default.fileExists(atPath: dir) else { return }
        knownCachesEntries = Set((try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? [])

        let fd = open(dir, O_EVTONLY)
        guard fd >= 0 else { return }
        cachesFD = fd
        let src = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .rename], queue: scanQueue)
        src.setEventHandler { [weak self] in
            self?.handleCachesDirectoryChanged(dir)
        }
        src.setCancelHandler { [fd] in close(fd) }
        src.resume()
        cachesSource = src
    }

    private func stopCachesWatcher() {
        cachesSource?.cancel()
        cachesSource = nil
        cachesFD = -1
    }

    private func handleCachesDirectoryChanged(_ dir: String) {
        guard let entries = try? FileManager.default.contentsOfDirectory(atPath: dir) else { return }
        let current = Set(entries)
        let added = current.subtracting(knownCachesEntries)
        knownCachesEntries = current

        for name in added {
            if Self.shouldSkipCacheDirectory(name) { continue }
            let fullPath = (dir as NSString).appendingPathComponent(name)
            // Delay briefly so an installer finishes dropping Contents/Info.plist.
            scanQueue.asyncAfter(deadline: .now() + 1.0) { [weak self] in
                guard let self, FileManager.default.fileExists(atPath: fullPath) else { return }
                let alerts = Self.inspectCacheEntryForMalware(atPath: fullPath)
                for alert in alerts {
                    DispatchQueue.main.async {
                        self.recordAndPresent(alert, showInIsland: true)
                    }
                }
            }
        }
    }

    // MARK: - Watcher 4: Active Remote Access, Process & Browser Session-Hijack Monitor

    private func startIntrusionMonitor(interval: TimeInterval) {
        if intrusionTimer != nil && abs(activePollInterval - interval) < 0.5 {
            return
        }
        stopIntrusionMonitor()
        activePollInterval = interval

        scanQueue.async { [weak self] in
            guard let self else { return }
            self.pollIntrusionIndicators(seedOnly: !self.hasSeededIntrusionBaseline)
            self.hasSeededIntrusionBaseline = true
        }
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            guard let self else { return }
            self.scanQueue.async {
                self.pollIntrusionIndicators(seedOnly: false)
            }
        }
        timer.tolerance = min(3.0, interval * 0.2)
        RunLoop.main.add(timer, forMode: .common)
        intrusionTimer = timer
    }

    private func stopIntrusionMonitor() {
        intrusionTimer?.invalidate()
        intrusionTimer = nil
        activePollInterval = 0
    }

    private func pollIntrusionIndicators(seedOnly: Bool) {
        let level = SecurityProtectionLevel.current
        let remoteAlerts = Self.checkActiveRemoteAccess(level: level, includeInstalledIdle: false)
        let processAlerts = Self.checkSuspiciousProcesses(level: level)
        let sessionAlerts = (level != .standard && AppSettings.shared.securityWatchBrowserDebug)
            ? Self.checkBrowserDebugPorts(level: level)
            : []

        var freshRemote = Set<String>()
        for alert in remoteAlerts {
            freshRemote.insert(alert.id)
            if !seedOnly && !knownRemoteKeys.contains(alert.id) {
                DispatchQueue.main.async { self.recordAndPresent(alert, showInIsland: true) }
            }
        }
        knownRemoteKeys = freshRemote

        var freshPIDs = Set<Int32>()
        for alert in processAlerts {
            if let pid = alert.processPID {
                freshPIDs.insert(pid)
                if !seedOnly && !knownSuspiciousPIDs.contains(pid) {
                    DispatchQueue.main.async { self.recordAndPresent(alert, showInIsland: true) }
                }
            } else if !seedOnly {
                // Path-based process alert without PID
                if !knownSessionKeys.contains(alert.id) {
                    DispatchQueue.main.async { self.recordAndPresent(alert, showInIsland: true) }
                }
            }
        }
        knownSuspiciousPIDs = freshPIDs

        var freshSessions = Set<String>()
        for alert in sessionAlerts {
            freshSessions.insert(alert.id)
            if !seedOnly && !knownSessionKeys.contains(alert.id) {
                DispatchQueue.main.async { self.recordAndPresent(alert, showInIsland: true) }
            }
        }
        knownSessionKeys = freshSessions
    }

    // MARK: - File & App Bundle Threat Analyzer (100% Native Checks)

    private static let documentMediaExtensions: Set<String> = [
        "pdf", "jpg", "jpeg", "png", "gif", "webp", "heic", "tiff", "bmp", "svg",
        "txt", "md", "rtf", "doc", "docx", "xls", "xlsx", "ppt", "pptx", "csv",
        "mp3", "m4a", "wav", "aac", "mp4", "mov", "mkv", "avi",
    ]

    private static let executableExtensions: Set<String> = [
        "app", "pkg", "mpkg", "dmg", "command", "tool", "sh", "zsh", "bash",
        "scpt", "applescript", "osascript", "workflow", "action", "dylib", "so",
        "bundle", "kext", "prefpane", "py", "rb", "pl", "jar", "exe", "scr", "bat", "vbs",
    ]

    private static let scriptExtensions: Set<String> = [
        "sh", "zsh", "bash", "command", "tool", "py", "rb", "pl",
        "applescript", "osascript", "js", "mjs", "cjs", "plist", "terminal", "txt", "com",
    ]

    private static let spoofedAppleAppNames: Set<String> = [
        "finder", "safari", "system settings", "system preferences", "windowserver",
        "systemuiserver", "keychain access", "activity monitor", "terminal", "dock",
        "loginwindow", "software update", "securityagent", "coreautha", "spotlight",
    ]

    private static let suspiciousAdHocIdentifiers: Set<String> = [
        "agent", "worker", "payload", "dropper", "stealer", "loader", "a.out", "daemon", "helper", "bot",
    ]

    static func analyzeFile(at url: URL, level: SecurityProtectionLevel = .current) -> SecurityAlert {
        let fm = FileManager.default
        let path = url.path
        let fileName = url.lastPathComponent
        let ext = url.pathExtension.lowercased()

        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: path, isDirectory: &isDir) else {
            return SecurityAlert(
                id: "file.missing.\(fileName)",
                timestamp: Date(),
                severity: .info,
                category: .fileThreat,
                title: "File Not Found",
                subtitle: fileName,
                details: "The file no longer exists at \(path).",
                targetPath: path,
                sha256: nil,
                sourceApp: nil,
                indicators: ["Missing"]
            )
        }

        let isAppBundle = isDir.boolValue && (ext == "app" || ext == "bundle" || ext == "framework" || ext == "kext")
        var severity: SecuritySeverity = .safe
        var indicators: [String] = []
        var detailLines: [String] = []

        func raise(_ next: SecuritySeverity) {
            if next > severity { severity = next }
        }
        func addIndicator(_ label: String) {
            if !indicators.contains(label) { indicators.append(label) }
        }

        // 1. Quarantine Origin (com.apple.quarantine xattr)
        let quarantineApp = readQuarantineOrigin(path: path)
        if let qApp = quarantineApp {
            addIndicator("From \(qApp)")
            detailLines.append("Quarantine origin: downloaded via \(qApp)")
        }

        // 2. Unicode Bidi / Right-to-Left Override Spoofing Check
        let bidiScalars: Set<UInt32> = [0x202A, 0x202B, 0x202C, 0x202D, 0x202E, 0x2066, 0x2067, 0x2068, 0x2069]
        if fileName.unicodeScalars.contains(where: { bidiScalars.contains($0.value) }) {
            raise(.critical)
            addIndicator("Unicode RLO Spoof")
            detailLines.append("CRITICAL: Filename contains hidden Unicode bidirectional override characters commonly used to disguise malware extensions.")
        }

        // 3. Double-Extension Masquerading Check (e.g. Invoice.pdf.command, Photo.jpg.app)
        let nameWithoutLastExt = url.deletingPathExtension().lastPathComponent
        let innerExt = URL(fileURLWithPath: nameWithoutLastExt).pathExtension.lowercased()
        if !innerExt.isEmpty && documentMediaExtensions.contains(innerExt) && executableExtensions.contains(ext) {
            raise(.critical)
            addIndicator("Double Extension (.\(innerExt).\(ext))")
            detailLines.append("CRITICAL: Executable .\(ext) is masquerading as a .\(innerExt) document/media file.")
        }

        // 4. Setuid-Root Privilege Escalation Check
        if let privWarning = checkSetuidRootEscalation(atPath: path) {
            raise(.critical)
            addIndicator("Setuid-Root Escalation")
            detailLines.append("CRITICAL: \(privWarning)")
        }

        // 5. SHA-256 Digest (regular files up to 64 MB; for .app bundles hash the main executable!)
        var sha256Hex: String?
        if !isDir.boolValue {
            sha256Hex = computeSHA256(at: url, maxBytes: 64 * 1024 * 1024)
        } else if isAppBundle, let execURL = Bundle(url: url)?.executableURL {
            sha256Hex = computeSHA256(at: execURL, maxBytes: 64 * 1024 * 1024)
        }

        // 6. Magic-Byte Inspection & Disguised Executable Detection
        var isMachO = false
        var isShebangScript = false
        var isWindowsPE = false
        if !isDir.boolValue, let header = readLeadingBytes(at: url, count: 16) {
            let magic = detectMagicType(header)
            isMachO = magic.isMachO
            isShebangScript = magic.isShebang
            isWindowsPE = magic.isWindowsPE

            if documentMediaExtensions.contains(ext) && (isMachO || isShebangScript) {
                raise(.critical)
                addIndicator("Disguised \(isMachO ? "Mach-O Binary" : "Shell Script")")
                detailLines.append("CRITICAL: File claims to be .\(ext), but its actual header is a \(isMachO ? "macOS Mach-O executable" : "shell script (#!)").")
            } else if isWindowsPE && (quarantineApp != nil || level == .veryHigh) {
                raise(.warning)
                addIndicator("Windows PE Executable")
                detailLines.append("Warning: Windows executable (.exe/.dll) — cannot run natively on macOS, but commonly delivered in phishing & infostealer campaigns.")
            }

            if fileName.hasPrefix(".") && (isMachO || isShebangScript) {
                raise(level == .veryHigh ? .critical : .warning)
                addIndicator("Hidden Executable")
                detailLines.append("\(level == .veryHigh ? "CRITICAL" : "Warning"): Hidden dot-file contains executable code.")
            }
        }

        // 7. Native Apple Security.framework Code Signature, Fake Apple App & Deep Mach-O Verification
        var signatureSummary: String?
        if isAppBundle || isMachO || ext == "dylib" || ext == "so" {
            let sig = verifyCodeSignature(at: url)
            signatureSummary = sig.summary
            switch sig.state {
            case .validApple:
                addIndicator("Signed by Apple")
                detailLines.append("Code Signature: \(sig.summary)")
            case .validDeveloper(let org):
                addIndicator("Signed · \(org)")
                detailLines.append("Code Signature: \(sig.summary)")
            case .adhoc:
                if quarantineApp != nil || path.contains("/Library/Caches/") || (level == .veryHigh && isAppBundle) {
                    raise(path.contains("/Library/Caches/") ? .critical : .warning)
                    addIndicator("Ad-Hoc Unsigned")
                    detailLines.append("Warning: Ad-hoc signed binary without a trusted Apple Developer ID certificate (identifier: \(sig.identifier ?? "none")).")
                } else {
                    detailLines.append("Code Signature: Ad-hoc local signature (no Developer ID).")
                }
                if let ident = sig.identifier?.lowercased(),
                   suspiciousAdHocIdentifiers.contains(ident),
                   (quarantineApp != nil || path.contains("/Library/Caches/") || path.contains("/tmp/") || level == .veryHigh) {
                    raise(.critical)
                    addIndicator("Malware-Style ID (\(ident))")
                    detailLines.append("CRITICAL: Ad-hoc binary uses generic stealer/agent signing identifier '\(ident)'.")
                }
            case .unsigned:
                if quarantineApp != nil || isAppBundle || path.contains("/Library/Caches/") || level == .veryHigh {
                    raise(path.contains("/Library/Caches/") ? .critical : .warning)
                    addIndicator("Unsigned Binary")
                    detailLines.append("Warning: Executable is completely unsigned and unverified by Apple Gatekeeper.")
                } else {
                    detailLines.append("Code Signature: Unsigned local binary.")
                }
            case .tampered(let reason):
                raise(.critical)
                addIndicator("Broken / Tampered Signature")
                detailLines.append("CRITICAL: Code signature validation failed (\(reason)). The binary or bundle resources may have been altered.")
            }

            // Inspect .app bundle Info.plist for Fake Apple System Impersonation & Stealth Background Malware!
            if isAppBundle {
                let meta = inspectAppBundleMetadata(at: url)
                let isUntrustedSig: Bool = {
                    switch sig.state {
                    case .validApple: return false
                    case .validDeveloper, .adhoc, .unsigned, .tampered: return true
                    }
                }()
                let isUnsignedOrAdHoc: Bool = {
                    switch sig.state {
                    case .adhoc, .unsigned, .tampered: return true
                    case .validApple, .validDeveloper: return false
                    }
                }()

                if isUntrustedSig && meta.impersonatesApple {
                    raise(.critical)
                    addIndicator("Fake Apple App")
                    detailLines.append("CRITICAL: App impersonates an Apple system component (name: '\(meta.displayName)', bundle ID: '\(meta.bundleID)') but is NOT signed by Apple!")
                }

                if isUnsignedOrAdHoc && meta.isStealthBackground
                    && (quarantineApp != nil || path.contains("/Library/Caches/") || path.contains("/Downloads/") || path.contains("/tmp/") || level == .veryHigh) {
                    raise(.critical)
                    addIndicator("Hidden Background App")
                    detailLines.append("CRITICAL: Unsigned/ad-hoc app sets LSBackgroundOnly/LSUIElement to run invisibly with no Dock icon.")
                }

                if let bundleExec = Bundle(url: url)?.executableURL {
                    if let execHeader = readLeadingBytes(at: bundleExec, count: 16) {
                        let execMagic = detectMagicType(execHeader)
                        if execMagic.isShebang {
                            let scriptHits = inspectScriptHeuristics(at: bundleExec)
                            if !scriptHits.isEmpty {
                                raise(.critical)
                                for h in scriptHits.prefix(2) { addIndicator(h) }
                                detailLines.append("CRITICAL: App bundle entrypoint is a script matching malware patterns: \(scriptHits.joined(separator: ", ")).")
                            }
                        } else if execMagic.isMachO && (isUnsignedOrAdHoc || level == .veryHigh) {
                            let binHits = inspectBinaryInfostealerIndicators(at: bundleExec)
                            if !binHits.isEmpty {
                                raise(binHits.count >= 2 || isUnsignedOrAdHoc ? .critical : .warning)
                                for h in binHits.prefix(2) { addIndicator(h) }
                                detailLines.append("CRITICAL: App binary contains macOS infostealer/exfil indicators: \(binHits.joined(separator: ", ")).")
                            }
                        }
                    }
                }
            } else if isMachO && level != .standard {
                let isUntrusted: Bool
                switch sig.state {
                case .unsigned, .adhoc, .tampered: isUntrusted = true
                case .validApple, .validDeveloper: isUntrusted = false
                }
                if isUntrusted || quarantineApp != nil {
                    let binHits = inspectBinaryInfostealerIndicators(at: url)
                    if !binHits.isEmpty {
                        raise(binHits.count >= 2 || isUntrusted ? .critical : .warning)
                        for h in binHits.prefix(2) { addIndicator(h) }
                        detailLines.append("CRITICAL: Mach-O binary contains infostealer/exfiltration strings: \(binHits.joined(separator: ", ")).")
                    }
                }
            }
        } else if ext == "pkg" || ext == "mpkg" {
            let pkgSig = checkInstallerPackageSignature(path: path)
            signatureSummary = pkgSig.summary
            if !pkgSig.isSigned {
                raise(level == .veryHigh && quarantineApp != nil ? .critical : .warning)
                addIndicator("Unsigned Installer (.pkg)")
                detailLines.append("Warning: macOS installer package is unsigned. Unsigned .pkg installers can run arbitrary root postinstall scripts if approved.")
            } else {
                addIndicator(pkgSig.shortLabel)
                detailLines.append("Installer Signature: \(pkgSig.summary)")
            }
        }

        // 8. Static Script, EICAR Test & Infostealer / Dropper Heuristic Scan
        if !isDir.boolValue && (scriptExtensions.contains(ext) || isShebangScript || ext == "plist" || ext == "mobileconfig") {
            let hits = inspectScriptHeuristics(at: url, ext: ext)
            if !hits.isEmpty {
                let isCriticalHit = hits.count >= 2 || hits.contains(where: {
                    $0.contains("EICAR") || $0.contains("Stealer") || $0.contains("Reverse Shell")
                        || $0.contains("Gatekeeper Bypass") || $0.contains("Password Phishing")
                        || $0.contains("Pipe-to-Shell") || $0.contains("Auto-Run Terminal")
                        || $0.contains("Browser Debug Hijack")
                })
                raise(isCriticalHit ? .critical : .warning)
                for h in hits.prefix(3) { addIndicator(h) }
                detailLines.append("\(isCriticalHit ? "CRITICAL" : "Warning"): Detected suspicious behavior — \(hits.joined(separator: ", ")).")
            } else if ext == "mobileconfig" && (quarantineApp != nil || level == .veryHigh) {
                raise(.warning)
                addIndicator("Configuration Profile")
                detailLines.append("Warning: macOS .mobileconfig profile can alter DNS, Proxy, trusted certificates, or MDM device management.")
            } else if quarantineApp != nil && (ext == "command" || ext == "sh" || ext == "scpt" || ext == "applescript" || ext == "terminal" || isShebangScript) {
                raise(.warning)
                addIndicator("Downloaded Script")
                detailLines.append("Warning: Executable script downloaded from \(quarantineApp ?? "internet"). Inspect before running.")
            }
        }

        // 9. Directory / Folder Quick Inspection (non-app folder manually dropped)
        if isDir.boolValue && !isAppBundle {
            let subCount = (try? fm.contentsOfDirectory(atPath: path).count) ?? 0
            detailLines.append("Scanned folder (\(subCount) top-level items). Drag individual apps, scripts, or installers for deep inspection.")
            if indicators.isEmpty { addIndicator("Folder · \(subCount) items") }
        }

        if indicators.isEmpty {
            indicators.append(signatureSummary ?? "No Threat Signatures")
        }

        let title: String
        let subtitle: String
        switch severity {
        case .critical:
            title = "Threat Detected: \(fileName)"
            subtitle = indicators.prefix(2).joined(separator: " · ")
        case .warning:
            title = "Suspicious File: \(fileName)"
            subtitle = indicators.prefix(2).joined(separator: " · ")
        case .safe, .info:
            title = "File Looks Safe: \(fileName)"
            subtitle = signatureSummary ?? "No malware patterns, impersonation, or signature issues found"
        }

        return SecurityAlert(
            id: "file.\(fileName).\(sha256Hex?.prefix(8) ?? "dir")",
            timestamp: Date(),
            severity: severity,
            category: .fileThreat,
            title: title,
            subtitle: subtitle,
            details: detailLines.isEmpty ? "Verified code signature, Apple impersonation, file magic, quarantine attributes, and infostealer heuristics on-device." : detailLines.joined(separator: "\n"),
            targetPath: path,
            sha256: sha256Hex,
            sourceApp: quarantineApp,
            indicators: Array(indicators.prefix(4))
        )
    }

    // MARK: - Code Signature, Bundle Metadata, Magic Bytes & Static Heuristics

    private enum SignatureState {
        case validApple
        case validDeveloper(String)
        case adhoc
        case unsigned
        case tampered(String)
    }

    private struct SignatureResult {
        let state: SignatureState
        let summary: String
        let identifier: String?
        let teamID: String?
        let certAuthority: String?
        var isSelfSignedNoTeam: Bool {
            switch state {
            case .validDeveloper:
                return teamID == nil || teamID?.isEmpty == true
            default:
                return false
            }
        }
    }

    private struct AppBundleMetadata {
        let displayName: String
        let bundleID: String
        let isStealthBackground: Bool
        let impersonatesApple: Bool
    }

    private static func inspectAppBundleMetadata(at appURL: URL) -> AppBundleMetadata {
        let plistURL = appURL.appendingPathComponent("Contents/Info.plist")
        let dict = (NSDictionary(contentsOf: plistURL) as? [String: Any]) ?? [:]
        let displayName = (dict["CFBundleDisplayName"] as? String)
            ?? (dict["CFBundleName"] as? String)
            ?? appURL.deletingPathExtension().lastPathComponent
        let bundleID = (dict["CFBundleIdentifier"] as? String) ?? ""
        let bgOnly = (dict["LSBackgroundOnly"] as? Bool) ?? ((dict["LSBackgroundOnly"] as? String) == "1")
        let uiElement = (dict["LSUIElement"] as? Bool) ?? ((dict["LSUIElement"] as? String) == "1")

        let lowerName = displayName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let lowerFile = appURL.deletingPathExtension().lastPathComponent.lowercased()
        let lowerID = bundleID.lowercased()
        let impersonatesApple = spoofedAppleAppNames.contains(lowerName)
            || spoofedAppleAppNames.contains(lowerFile)
            || lowerID.hasPrefix("com.apple.")
            || lowerID.hasPrefix("apple.")

        return AppBundleMetadata(
            displayName: displayName,
            bundleID: bundleID,
            isStealthBackground: bgOnly || uiElement,
            impersonatesApple: impersonatesApple
        )
    }

    private static let sigCacheLock = NSLock()
    private static var persistentSigCache: [String: (mtime: Date, result: SignatureResult)] = [:]

    private static func cachedVerifyCodeSignature(atPath path: String, checkAllResources: Bool) -> SignatureResult {
        let mtime = (try? FileManager.default.attributesOfItem(atPath: path)[.modificationDate] as? Date) ?? .distantPast
        let key = "\(checkAllResources ? "full" : "fast"):\(path)"
        sigCacheLock.lock()
        if let hit = persistentSigCache[key], hit.mtime == mtime {
            sigCacheLock.unlock()
            return hit.result
        }
        sigCacheLock.unlock()

        let result = verifyCodeSignature(at: URL(fileURLWithPath: path), checkAllResources: checkAllResources)
        sigCacheLock.lock()
        if persistentSigCache.count > 256 {
            persistentSigCache.removeAll(keepingCapacity: true)
        }
        persistentSigCache[key] = (mtime, result)
        sigCacheLock.unlock()
        return result
    }

    private static func verifyCodeSignature(at url: URL, checkAllResources: Bool = true) -> SignatureResult {
        var staticCode: SecStaticCode?
        let createStatus = SecStaticCodeCreateWithPath(url as CFURL, SecCSFlags(), &staticCode)
        guard createStatus == errSecSuccess, let code = staticCode else {
            return SignatureResult(state: .unsigned, summary: "No valid Mach-O or bundle signature container", identifier: nil, teamID: nil, certAuthority: nil)
        }

        let flags: SecCSFlags = checkAllResources
            ? SecCSFlags(rawValue: kSecCSCheckAllArchitectures)
            : SecCSFlags(rawValue: kSecCSDoNotValidateResources)
        let validStatus = SecStaticCodeCheckValidity(code, flags, nil)

        if validStatus == errSecCSUnsigned {
            return SignatureResult(state: .unsigned, summary: "Unsigned executable", identifier: nil, teamID: nil, certAuthority: nil)
        }
        if validStatus != errSecSuccess {
            let msg = (SecCopyErrorMessageString(validStatus, nil) as String?) ?? "OSStatus \(validStatus)"
            return SignatureResult(state: .tampered(msg), summary: "Invalid signature: \(msg)", identifier: nil, teamID: nil, certAuthority: nil)
        }

        var infoCF: CFDictionary?
        let infoStatus = SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &infoCF)
        guard infoStatus == errSecSuccess, let info = infoCF as? [String: Any] else {
            return SignatureResult(state: .adhoc, summary: "Valid signature (no certificate metadata)", identifier: nil, teamID: nil, certAuthority: nil)
        }

        let identifier = info[kSecCodeInfoIdentifier as String] as? String
        let codeFlags = (info[kSecCodeInfoFlags as String] as? UInt32) ?? 0
        let isAdHoc = (codeFlags & 0x0002) != 0 // kSecCodeSignatureAdhoc
        if isAdHoc {
            return SignatureResult(state: .adhoc, summary: "Ad-hoc signed (self-signed locally)", identifier: identifier, teamID: nil, certAuthority: nil)
        }

        let teamID = info[kSecCodeInfoTeamIdentifier as String] as? String
        let displayID = identifier ?? url.lastPathComponent
        var certCommonName: String?
        if let certs = info[kSecCodeInfoCertificates as String] as? [SecCertificate], let leaf = certs.first {
            var cn: CFString?
            if SecCertificateCopyCommonName(leaf, &cn) == errSecSuccess {
                certCommonName = cn as String?
            }
        }

        if let cn = certCommonName, cn.hasPrefix("Apple ") || cn == "Software Signing" {
            return SignatureResult(state: .validApple, summary: "Signed by Apple (\(displayID))", identifier: identifier, teamID: teamID, certAuthority: cn)
        }
        if let cn = certCommonName {
            let shortOrg = cn
                .replacingOccurrences(of: "Developer ID Application: ", with: "")
                .replacingOccurrences(of: "Apple Development: ", with: "")
            let teamSuffix = teamID.map { " · Team \($0)" } ?? " · No Team ID"
            return SignatureResult(state: .validDeveloper(shortOrg), summary: "Signed by \(shortOrg)\(teamSuffix)", identifier: identifier, teamID: teamID, certAuthority: cn)
        }
        if let teamID {
            return SignatureResult(state: .validDeveloper(teamID), summary: "Signed by Developer Team \(teamID)", identifier: identifier, teamID: teamID, certAuthority: nil)
        }
        return SignatureResult(state: .adhoc, summary: "Valid local signature (\(displayID))", identifier: identifier, teamID: nil, certAuthority: nil)
    }

    /// Detects setuid/setgid root binaries located inside user-writable or world-writable directories
    /// (classic macOS privilege escalation vector, e.g. `~/.X-VPN/X-VPN_root`).
    private static func checkSetuidRootEscalation(atPath path: String) -> String? {
        var st = stat()
        guard lstat(path, &st) == 0 else { return nil }
        let isSetuidRoot = (st.st_uid == 0) && ((st.st_mode & S_ISUID) != 0)
        guard isSetuidRoot else { return nil }

        let parent = (path as NSString).deletingLastPathComponent
        var parentSt = stat()
        let parentWorldWritable: Bool
        if lstat(parent, &parentSt) == 0 {
            parentWorldWritable = (parentSt.st_mode & S_IWOTH) != 0
        } else {
            parentWorldWritable = false
        }
        let inUserHome = path.hasPrefix("/Users/") || path.hasPrefix("/tmp/") || path.hasPrefix("/private/tmp/")
        if inUserHome || parentWorldWritable {
            let detail = parentWorldWritable ? "inside a world-writable folder (0777)" : "inside a user home directory"
            return "Setuid-root executable (\(path)) resides \(detail). Any local process can abuse this for root privilege escalation."
        }
        return nil
    }

    private static func checkInstallerPackageSignature(path: String) -> (isSigned: Bool, shortLabel: String, summary: String) {
        let out = runTool("/usr/sbin/pkgutil", args: ["--check-signature", path], timeout: 3.5)
        if out.contains("Status: signed by a developer certificate") || out.contains("Status: signed Apple Software") {
            let isApple = out.contains("signed Apple Software")
            return (true, isApple ? "Signed by Apple" : "Signed Installer", isApple ? "Signed Apple Installer (.pkg)" : "Signed Developer Installer (.pkg)")
        }
        return (false, "Unsigned .pkg", "Installer package is NOT signed by Apple or an identified developer.")
    }

    private static func readQuarantineOrigin(path: String) -> String? {
        let attrName = "com.apple.quarantine"
        let length = getxattr(path, attrName, nil, 0, 0, 0)
        guard length > 0 && length < 2048 else { return nil }
        var buf = [UInt8](repeating: 0, count: length)
        let readLen = getxattr(path, attrName, &buf, length, 0, 0)
        guard readLen > 0, let raw = String(bytes: buf.prefix(readLen), encoding: .utf8) else { return nil }
        let parts = raw.split(separator: ";")
        if parts.count >= 3, !parts[2].isEmpty {
            return String(parts[2])
        }
        return "Internet"
    }

    private static func readLeadingBytes(at url: URL, count: Int) -> Data? {
        guard let fh = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? fh.close() }
        return try? fh.read(upToCount: count)
    }

    private static func detectMagicType(_ data: Data) -> (isMachO: Bool, isShebang: Bool, isWindowsPE: Bool) {
        guard data.count >= 2 else { return (false, false, false) }
        let bytes = [UInt8](data)
        let isShebang = bytes[0] == 0x23 && bytes[1] == 0x21 // "#!"
        let isPE = bytes[0] == 0x4D && bytes[1] == 0x5A       // "MZ"
        var isMachO = false
        if bytes.count >= 4 {
            let word = (UInt32(bytes[0]) << 24) | (UInt32(bytes[1]) << 16) | (UInt32(bytes[2]) << 8) | UInt32(bytes[3])
            let machOMagics: Set<UInt32> = [0xFEEDFACE, 0xCEFAEDFE, 0xFEEDFACF, 0xCFFAEDFE, 0xBEBAFECA]
            if machOMagics.contains(word) {
                isMachO = true
            } else if word == 0xCAFEBABE && bytes.count >= 8 {
                let nfatArch = (UInt32(bytes[4]) << 24) | (UInt32(bytes[5]) << 16) | (UInt32(bytes[6]) << 8) | UInt32(bytes[7])
                if nfatArch > 0 && nfatArch < 20 { isMachO = true }
            }
        }
        return (isMachO, isShebang, isPE)
    }

    private static func computeSHA256(at url: URL, maxBytes: Int) -> String? {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = attrs[.size] as? Int,
              size >= 0 && size <= maxBytes,
              let fh = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? fh.close() }
        var hasher = SHA256()
        while true {
            guard let chunk = try? fh.read(upToCount: 256 * 1024), !chunk.isEmpty else { break }
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    private static let compiledHeuristicRules: [(label: String, regex: NSRegularExpression)] = {
        let raw: [(String, String)] = [
            ("Pipe-to-Shell Dropper", #"(curl|wget)\s+[^\n|]{3,200}\|\s*(ba|z)?sh\b"#),
            ("Encoded Payload Execution", #"base64\s+(-[dD]|--decode)[^\n|]{0,80}\|\s*(ba|z)?sh\b"#),
            ("Gatekeeper Bypass", #"xattr\s+-[a-zA-Z]*[dr][a-zA-Z]*\s+com\.apple\.quarantine|spctl\s+--master-disable"#),
            ("Password Phishing Dialog", #"osascript[^\n]{0,200}display\s+dialog[^\n]{0,200}(hidden\s+answer|password)"#),
            ("Keychain / Credential Stealer", #"login\.keychain-db|security\s+(dump-keychain|find-(generic|internet)-password)"#),
            ("Browser / Wallet Stealer", #"(Chrome/Default/(Login Data|Cookies)|Cookies\.binarycookies|Exodus/exodus\.wallet|Electrum/wallets|MetaMask|Tonkeeper)"#),
            ("Browser Debug Hijack", #"--remote-debugging-port=922[0-9]|127\.0\.0\.1:9222/json"#),
            ("Reverse Shell", #"/dev/tcp/[0-9a-zA-Z\.\-]+/[0-9]+|\bnc(at)?\s+[^\n]*-e\s+/bin/|bash\s+-i\s+>&|mkfifo\s+/tmp/"#),
            ("Hidden Persistence Install", #"(LaunchAgents|LaunchDaemons)/[^\s]+\.plist|launchctl\s+(load|bootstrap)\b|Library/Caches/com\.apple\."#),
        ]
        return raw.compactMap { label, pattern in
            guard let rx = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
            return (label, rx)
        }
    }()

    private static let binaryStealerNeedles: [(label: String, needle: Data)] = {
        let raw: [(String, String)] = [
            ("Keychain Stealer Ref", "login.keychain-db"),
            ("Safari Cookie Stealer", "Cookies.binarycookies"),
            ("Chrome Credential Target", "Chrome/Default/Login Data"),
            ("Chrome Cookie Target", "Chrome/Default/Cookies"),
            ("Telegram Exfil Bot", "api.telegram.org/bot"),
            ("Discord Webhook Exfil", "discord.com/api/webhooks/"),
            ("Crypto Wallet Target", "Exodus/exodus.wallet"),
            ("Keychain CLI Extraction", "find-generic-password"),
        ]
        return raw.compactMap { label, str in
            guard let d = str.data(using: .utf8) else { return nil }
            return (label, d)
        }
    }()

    private static let eicarPrefix = "X5O!P%@AP[4\\PZX54(P^)7CC)7}$EICAR-STANDARD-ANTIVIRUS-TEST-FILE!"

    private static func inspectScriptHeuristics(at url: URL, ext: String = "") -> [String] {
        guard let fh = try? FileHandle(forReadingFrom: url) else { return [] }
        defer { try? fh.close() }
        guard let data = try? fh.read(upToCount: 512 * 1024),
              let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .ascii) else {
            return []
        }
        var matches: [String] = []
        if text.contains(eicarPrefix) {
            matches.append("EICAR Test Signature")
        }
        if ext == "txt" || ext == "com" {
            return matches
        }
        if ext == "terminal" && text.contains("<key>CommandString</key>") {
            matches.append("Auto-Run Terminal Command")
        }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        for rule in compiledHeuristicRules {
            if rule.regex.firstMatch(in: text, options: [], range: range) != nil {
                matches.append(rule.label)
            }
        }
        return matches
    }

    /// Fast bounded raw-byte search inside unsigned/ad-hoc Mach-O binaries (up to 8 MB) for known
    /// macOS info-stealer and C2 exfiltration strings.
    private static func inspectBinaryInfostealerIndicators(at url: URL) -> [String] {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = attrs[.size] as? Int,
              size > 0 && size <= 8 * 1024 * 1024,
              let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return [] }
        var hits: [String] = []
        for entry in binaryStealerNeedles {
            if data.range(of: entry.needle) != nil {
                hits.append(entry.label)
            }
        }
        return hits
    }

    // MARK: - Deep Audit 1: ~/Library/Caches & Stealth Fake-Apple App Hunter

    private static func shouldSkipCacheDirectory(_ name: String) -> Bool {
        let lower = name.lowercased()
        let safeExact: Set<String> = [
            ".ds_store", "google", "homebrew", "pip", "uv", "ms-playwright", "cloudkit",
            "geoservices", "com.kramaisland.app", "com.apple.safari", "com.apple.helpd",
            "com.apple.bird", "com.apple.nsurlsessiond", "com.apple.iconservices",
            "com.apple.proactive.eventtracker", "com.apple.parsecd", "com.apple.appstore",
            "com.apple.music", "com.apple.podcasts", "com.apple.dt.xcode", "org.swift.swiftpm",
            "node-gyp", "typescript", "go-build", "com.spotify.client",
        ]
        if safeExact.contains(lower) { return true }
        if lower.hasPrefix("com.microsoft.") || lower.hasPrefix("com.google.") || lower.hasPrefix("antigravity") {
            return true
        }
        return false
    }

    static func auditCacheAndHiddenApps() -> [SecurityAlert] {
        var findings: [SecurityAlert] = []
        let fm = FileManager.default

        // 1. Inspect ~/Library/Caches (depth 2 — catches ~/Library/Caches/com.apple.finder/Finder.app)
        if let topEntries = try? fm.contentsOfDirectory(atPath: cachesDirPath) {
            for name in topEntries {
                if shouldSkipCacheDirectory(name) { continue }
                let fullPath = (cachesDirPath as NSString).appendingPathComponent(name)
                findings.append(contentsOf: inspectCacheEntryForMalware(atPath: fullPath))
            }
        }

        // 2. Inspect top-level .app bundles in ~/Library/Application Support (never recurses into Chrome/TCC dirs!)
        let appSupportPath = fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support").path
        if let topEntries = try? fm.contentsOfDirectory(atPath: appSupportPath) {
            for name in topEntries where name.lowercased().hasSuffix(".app") {
                let appURL = URL(fileURLWithPath: (appSupportPath as NSString).appendingPathComponent(name))
                if let alert = evaluateSuspiciousAppBundle(at: appURL, locationLabel: "Application Support") {
                    findings.append(alert)
                }
            }
        }

        return findings
    }

    private static func inspectCacheEntryForMalware(atPath fullPath: String) -> [SecurityAlert] {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: fullPath, isDirectory: &isDir) else { return [] }
        var findings: [SecurityAlert] = []

        if fullPath.lowercased().hasSuffix(".app") && isDir.boolValue {
            if let alert = evaluateSuspiciousAppBundle(at: URL(fileURLWithPath: fullPath), locationLabel: "Library/Caches") {
                findings.append(alert)
            }
            return findings
        }

        if isDir.boolValue {
            guard let children = try? fm.contentsOfDirectory(atPath: fullPath) else { return [] }
            for child in children where child.lowercased().hasSuffix(".app") {
                let childURL = URL(fileURLWithPath: (fullPath as NSString).appendingPathComponent(child))
                if let alert = evaluateSuspiciousAppBundle(at: childURL, locationLabel: "Library/Caches") {
                    findings.append(alert)
                }
            }
        }
        return findings
    }

    private static func evaluateSuspiciousAppBundle(at appURL: URL, locationLabel: String) -> SecurityAlert? {
        let path = appURL.path
        if path == Bundle.main.bundlePath { return nil }
        let sig = verifyCodeSignature(at: appURL)
        let meta = inspectAppBundleMetadata(at: appURL)

        let isAppleSigned: Bool
        let isUnsignedOrAdHoc: Bool
        switch sig.state {
        case .validApple:
            isAppleSigned = true
            isUnsignedOrAdHoc = false
        case .validDeveloper:
            isAppleSigned = false
            isUnsignedOrAdHoc = false
        case .adhoc, .unsigned, .tampered:
            isAppleSigned = false
            isUnsignedOrAdHoc = true
        }

        guard (!isAppleSigned && meta.impersonatesApple) || isUnsignedOrAdHoc else { return nil }

        let execURL = Bundle(url: appURL)?.executableURL
        let sha = execURL.flatMap { computeSHA256(at: $0, maxBytes: 32 * 1024 * 1024) }
        var indicators: [String] = []
        var details: [String] = [
            "Bundle: \(path)",
            "Bundle ID: \(meta.bundleID.isEmpty ? "(none)" : meta.bundleID)",
            "Signature: \(sig.summary)",
        ]
        if meta.impersonatesApple {
            indicators.append("Fake Apple App")
            details.append("CRITICAL: Masquerades as Apple system app '\(meta.displayName)' inside \(locationLabel) without a valid Apple signature.")
        }
        if meta.isStealthBackground {
            indicators.append("Hidden Background App")
            details.append("CRITICAL: Uses LSBackgroundOnly/LSUIElement to run silently with no Dock icon.")
        }
        if isUnsignedOrAdHoc {
            indicators.append("Ad-Hoc / Unsigned")
        }
        if let execURL {
            let binHits = inspectBinaryInfostealerIndicators(at: execURL)
            if !binHits.isEmpty {
                indicators.append(contentsOf: binHits.prefix(2))
                details.append("Infostealer strings: \(binHits.joined(separator: ", "))")
            }
        }

        let isCritical = meta.impersonatesApple || locationLabel == "Library/Caches" || meta.isStealthBackground
        return SecurityAlert(
            id: "cache.app.\(path.hashValue)",
            timestamp: Date(),
            severity: isCritical ? .critical : .warning,
            category: .fileThreat,
            title: meta.impersonatesApple ? "Fake Apple App Malware: \(appURL.lastPathComponent)" : "Stealth App in \(locationLabel): \(appURL.lastPathComponent)",
            subtitle: "\(indicators.prefix(2).joined(separator: " · ")) · \(locationLabel)",
            details: details.joined(separator: "\n"),
            targetPath: path,
            sha256: sha,
            sourceApp: meta.bundleID.isEmpty ? nil : meta.bundleID,
            indicators: Array(indicators.prefix(4))
        )
    }

    // MARK: - Deep Audit 1B: Deep Hidden Files, UF_HIDDEN, Patched/Injected Apps & Helpers

    struct DeepHiddenScanResult {
        let alerts: [SecurityAlert]
        let locationsChecked: Int
        let itemsInspected: Int
    }

    private static let tccProtectedFolderNames: Set<String> = [
        "google", "chrome", "safari", "mail", "messages", "mobilesync", "clouddocs",
        "addressbook", "calendars", "callhistorydb", "homekit", ".trash", "trash",
    ]

    private static let safeDevHiddenDirs: Set<String> = [
        ".git", "node_modules", ".build", ".venv", "venv", "pods", "deriveddata",
        "dist", "build", ".next", ".gradle", ".agents", ".github", ".vscode",
        ".claude", ".swiftpm", ".pytest_cache", ".ruff_cache", ".dart_tool",
        ".vitepress", ".open-next", ".wrangler", ".phpunit.cache", ".cursor",
        ".gemini", ".codex", ".junie", ".vite-hooks", ".devcontainer",
    ]

    private static let crackInjectorKeywords: [String] = [
        "coreinject", "corepatch", "libcrack", "libpatch", "dylibinject", "inject.dylib",
    ]

    /// Comprehensive read-only sweep for hidden macOS threats:
    /// 1. `UF_HIDDEN` (`chflags hidden`) & dot-file executables/apps in `~`, `Downloads`, `Desktop`, `Documents`, `/Users/Shared`, `/tmp`, `/var/tmp`
    /// 2. Cracked / self-signed (no Team ID) / dylib-injected apps in `/Applications` & `~/Applications`
    /// 3. Hidden executables & app-patcher leftovers (`CorePatch`) inside `~/Library/Caches` & `~/Library/Application Support` (TCC-safe)
    /// 4. `/Library/PrivilegedHelperTools` & `/Library/StartupItems` root helper code signatures
    /// 5. Browser `NativeMessagingHosts` (Chrome system & Firefox) target binary signatures
    /// 6. Hidden/suspicious automation scripts in `~/Library/Scripts`, `~/Library/Services`, `~/Library/Folder Action Scripts`
    /// 7. Hidden `setuid`-root escalation binaries across user-writable directories
    static func auditDeepHiddenFilesAndPatchedApps() -> DeepHiddenScanResult {
        var findings: [SecurityAlert] = []
        var locationsChecked = 0
        var itemsInspected = 0
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser.path
        let ufHiddenMask: UInt32 = 0x8000 // UF_HIDDEN (chflags hidden)

        func inspectHiddenExecutableFile(atPath path: String, locationLabel: String, isUFHidden: Bool) {
            var st = stat()
            guard lstat(path, &st) == 0 else { return }
            let isRegular = (st.st_mode & S_IFMT) == S_IFREG
            guard isRegular, st.st_size > 0 else { return }

            // Check setuid-root first
            if let privWarn = checkSetuidRootEscalation(atPath: path) {
                findings.append(SecurityAlert(
                    id: "hidden.setuid.\(path.hashValue)",
                    timestamp: Date(),
                    severity: .critical,
                    category: .privilegeRisk,
                    title: "Hidden Setuid-Root Binary: \((path as NSString).lastPathComponent)",
                    subtitle: "Privilege escalation risk in \(locationLabel)",
                    details: privWarn,
                    targetPath: path,
                    sha256: computeSHA256(at: URL(fileURLWithPath: path), maxBytes: 32 * 1024 * 1024),
                    sourceApp: locationLabel,
                    indicators: ["Setuid-Root", isUFHidden ? "chflags Hidden" : "Hidden Dotfile"]
                ))
                return
            }

            let url = URL(fileURLWithPath: path)
            guard let header = readLeadingBytes(at: url, count: 16) else { return }
            let magic = detectMagicType(header)
            guard magic.isMachO || magic.isShebang else { return }

            if magic.isMachO {
                let sig = cachedVerifyCodeSignature(atPath: path, checkAllResources: false)
                switch sig.state {
                case .validApple:
                    return
                case .validDeveloper where !sig.isSelfSignedNoTeam:
                    return
                default:
                    let name = url.lastPathComponent
                    findings.append(SecurityAlert(
                        id: "hidden.macho.\(path.hashValue)",
                        timestamp: Date(),
                        severity: .critical,
                        category: .hiddenThreat,
                        title: "Hidden Unsigned Binary: \(name)",
                        subtitle: "\(isUFHidden ? "chflags UF_HIDDEN" : "Hidden dot-executable") inside \(locationLabel)",
                        details: "Found an unsigned or self-signed hidden Mach-O executable:\nPath: \(path)\nSignature: \(sig.summary)",
                        targetPath: path,
                        sha256: computeSHA256(at: url, maxBytes: 32 * 1024 * 1024),
                        sourceApp: locationLabel,
                        indicators: [isUFHidden ? "chflags Hidden" : "Hidden Binary", "Unsigned / Ad-Hoc"]
                    ))
                }
            } else if magic.isShebang {
                let hits = inspectScriptHeuristics(at: url, ext: "sh")
                let highRiskLoc = locationLabel == "/tmp" || locationLabel == "/var/tmp" || locationLabel == "/Users/Shared" || locationLabel == "Library/Caches"
                if !hits.isEmpty || highRiskLoc || isUFHidden {
                    let name = url.lastPathComponent
                    findings.append(SecurityAlert(
                        id: "hidden.script.\(path.hashValue)",
                        timestamp: Date(),
                        severity: (!hits.isEmpty || isUFHidden) ? .critical : .warning,
                        category: .hiddenThreat,
                        title: "Hidden Executable Script: \(name)",
                        subtitle: hits.isEmpty ? "\(isUFHidden ? "chflags UF_HIDDEN" : "Hidden dot-script") in \(locationLabel)" : hits.prefix(2).joined(separator: " · "),
                        details: "Detected a hidden shell/script file:\nPath: \(path)\(hits.isEmpty ? "" : "\nMatched rules: \(hits.joined(separator: ", "))")",
                        targetPath: path,
                        sha256: computeSHA256(at: url, maxBytes: 1024 * 1024),
                        sourceApp: locationLabel,
                        indicators: hits.isEmpty ? [isUFHidden ? "chflags Hidden" : "Hidden Script", locationLabel] : Array(hits.prefix(3))
                    ))
                }
            }
        }

        // 1. Scan hidden dotfiles & UF_HIDDEN items across Home root, Downloads, Desktop, Documents, /Users/Shared, /tmp, /var/tmp
        let stealthRoots: [(path: String, label: String, maxDepth: Int)] = [
            (home, "Home Folder", 1),
            ((home as NSString).appendingPathComponent("Downloads"), "~/Downloads", 2),
            ((home as NSString).appendingPathComponent("Desktop"), "~/Desktop", 2),
            ((home as NSString).appendingPathComponent("Documents"), "~/Documents", 1),
            ("/Users/Shared", "/Users/Shared", 2),
            ("/tmp", "/tmp", 1),
            ("/var/tmp", "/var/tmp", 1),
        ]

        func walkHidden(dir: String, label: String, depth: Int, maxDepth: Int) {
            guard let names = try? fm.contentsOfDirectory(atPath: dir) else { return }
            for name in names {
                let lower = name.lowercased()
                if name == ".DS_Store" || name == ".localized" || name == ".CFUserTextEncoding" { continue }
                if label == "Home Folder" && (name == "Library" || name == ".Trash") { continue }
                if label == "/Users/Shared" && name == "SC Info" { continue }
                if tccProtectedFolderNames.contains(lower) { continue }

                let fullPath = (dir as NSString).appendingPathComponent(name)
                var st = stat()
                guard lstat(fullPath, &st) == 0 else { continue }
                itemsInspected += 1

                let isDir = (st.st_mode & S_IFMT) == S_IFDIR
                let isUFHidden = (st.st_flags & ufHiddenMask) != 0
                let isDot = name.hasPrefix(".")

                if isDir && lower.hasSuffix(".app") {
                    if isUFHidden || isDot || label == "/Users/Shared" || label == "/tmp" || label == "/var/tmp" {
                        if let alert = evaluateSuspiciousAppBundle(at: URL(fileURLWithPath: fullPath), locationLabel: label) {
                            findings.append(alert)
                        }
                    }
                    continue
                }

                if !isDir {
                    if isUFHidden || isDot {
                        // Skip harmless Windows/Parallels metadata files
                        if lower == "desktop.ini" || lower == "thumbs.db" { continue }
                        inspectHiddenExecutableFile(atPath: fullPath, locationLabel: label, isUFHidden: isUFHidden)
                    } else if (st.st_uid == 0) && ((st.st_mode & S_ISUID) != 0) {
                        inspectHiddenExecutableFile(atPath: fullPath, locationLabel: label, isUFHidden: false)
                    }
                } else if depth < maxDepth {
                    if safeDevHiddenDirs.contains(lower) { continue }
                    // Inside Home root, inspect inside hidden dot-dirs (depth 1) for unsigned Mach-O/setuid payloads
                    if label == "Home Folder" && !isDot && !isUFHidden { continue }
                    walkHidden(dir: fullPath, label: label, depth: depth + 1, maxDepth: maxDepth)
                }
            }
        }

        for root in stealthRoots where fm.fileExists(atPath: root.path) {
            locationsChecked += 1
            walkHidden(dir: root.path, label: root.label, depth: 0, maxDepth: root.maxDepth)
        }

        // 2. Scan /Applications & ~/Applications for Cracked / Self-Signed (No Team ID) / Dylib-Injected / UF_HIDDEN apps!
        let appDirs = ["/Applications", (home as NSString).appendingPathComponent("Applications")]
        for appDir in appDirs where fm.fileExists(atPath: appDir) {
            locationsChecked += 1
            guard let names = try? fm.contentsOfDirectory(atPath: appDir) else { continue }
            for name in names where name.lowercased().hasSuffix(".app") {
                let fullPath = (appDir as NSString).appendingPathComponent(name)
                if fullPath == Bundle.main.bundlePath { continue }
                itemsInspected += 1

                var st = stat()
                let isUFHidden = (lstat(fullPath, &st) == 0) && ((st.st_flags & ufHiddenMask) != 0)
                let sig = cachedVerifyCodeSignature(atPath: fullPath, checkAllResources: false)

                // Genuine Apple apps (like /Applications/Safari.app which is UF_HIDDEN cryptex stub) are always safe.
                if case .validApple = sig.state { continue }

                // Check for injected crack/patch dylibs inside Contents/MacOS & Contents/Frameworks
                var injectedDylibs: [String] = []
                for sub in ["Contents/MacOS", "Contents/Frameworks"] {
                    let subDir = (fullPath as NSString).appendingPathComponent(sub)
                    if let subItems = try? fm.contentsOfDirectory(atPath: subDir) {
                        for item in subItems where item.lowercased().hasSuffix(".dylib") {
                            let lowerItem = item.lowercased()
                            if crackInjectorKeywords.contains(where: { lowerItem.contains($0) }) {
                                injectedDylibs.append(item)
                            }
                        }
                    }
                }

                if !injectedDylibs.isEmpty {
                    findings.append(SecurityAlert(
                        id: "hidden.patchedapp.\(name.lowercased())",
                        timestamp: Date(),
                        severity: .critical,
                        category: .hiddenThreat,
                        title: "Patched / Dylib-Injected App: \(name)",
                        subtitle: "Contains \(injectedDylibs.first ?? "injected dylib") · \(sig.summary)",
                        details: "Application bundle contains a known patch/crack injector library (\(injectedDylibs.joined(separator: ", "))) and is re-signed without an official vendor Apple Developer Team ID.\nPath: \(fullPath)\nSignature: \(sig.summary)\n\nCracked/patched macOS apps frequently bundle hidden info-stealers and disable macOS signature integrity. Replace with an official vendor build or remove it.",
                        targetPath: fullPath,
                        sha256: nil,
                        sourceApp: sig.certAuthority ?? name,
                        indicators: ["Dylib Injected", injectedDylibs.first ?? "CoreInject", sig.isSelfSignedNoTeam ? "Self-Signed (No Team)" : "Modified Bundle"]
                    ))
                    continue
                }

                if isUFHidden {
                    findings.append(SecurityAlert(
                        id: "hidden.ufapp.\(name.lowercased())",
                        timestamp: Date(),
                        severity: .critical,
                        category: .hiddenThreat,
                        title: "Hidden App in Applications: \(name)",
                        subtitle: "Marked invisible via macOS chflags UF_HIDDEN",
                        details: "Non-Apple application at \(fullPath) has the hidden file flag (UF_HIDDEN) set.\nSignature: \(sig.summary)",
                        targetPath: fullPath,
                        sha256: nil,
                        sourceApp: name,
                        indicators: ["chflags UF_HIDDEN", "Hidden App"]
                    ))
                    continue
                }

                switch sig.state {
                case .tampered(let reason):
                    findings.append(SecurityAlert(
                        id: "hidden.tamperedapp.\(name.lowercased())",
                        timestamp: Date(),
                        severity: .critical,
                        category: .hiddenThreat,
                        title: "Tampered App Signature: \(name)",
                        subtitle: "Code signature verification failed",
                        details: "Installed app at \(fullPath) failed Apple signature validation (\(reason)). It may have been modified or patched.",
                        targetPath: fullPath,
                        sha256: nil,
                        sourceApp: name,
                        indicators: ["Tampered Signature", "Modified App"]
                    ))
                case .validDeveloper where sig.isSelfSignedNoTeam:
                    findings.append(SecurityAlert(
                        id: "hidden.selfsigned.\(name.lowercased())",
                        timestamp: Date(),
                        severity: .warning,
                        category: .hiddenThreat,
                        title: "Self-Signed / Unverified App: \(name)",
                        subtitle: "Signed by '\(sig.certAuthority ?? "Unknown")' with no Apple Developer Team ID",
                        details: "Installed app at \(fullPath) is signed with a local/unofficial certificate rather than an Apple Developer ID.\nSignature: \(sig.summary)\n\nKeep only if you intentionally built or trust this app.",
                        targetPath: fullPath,
                        sha256: nil,
                        sourceApp: sig.certAuthority ?? name,
                        indicators: ["Self-Signed Cert", "No Team ID"]
                    ))
                default:
                    break
                }
            }
        }

        // 3. Scan ~/Library/Application Support for crack/patcher artifacts (e.g. CorePatch) & hidden dot-executables (TCC-safe)
        let appSupportDir = (home as NSString).appendingPathComponent("Library/Application Support")
        if fm.fileExists(atPath: appSupportDir) {
            locationsChecked += 1
            let knownPatcherDirs: Set<String> = ["corepatch", "coreinject", "tntpatch"]
            if let names = try? fm.contentsOfDirectory(atPath: appSupportDir) {
                for name in names {
                    let lower = name.lowercased()
                    if tccProtectedFolderNames.contains(lower) { continue }
                    let fullPath = (appSupportDir as NSString).appendingPathComponent(name)
                    itemsInspected += 1
                    if knownPatcherDirs.contains(lower) {
                        findings.append(SecurityAlert(
                            id: "hidden.patcherdir.\(lower)",
                            timestamp: Date(),
                            severity: .warning,
                            category: .hiddenThreat,
                            title: "App Patcher Artifact: \(name)",
                            subtitle: "Found in ~/Library/Application Support (often tied to cracked apps)",
                            details: "Detected app-patcher support directory:\nPath: \(fullPath)\n\nCrack patchers alter app binaries/keychains and are a leading vector for macOS info-stealer infections.",
                            targetPath: fullPath,
                            sha256: nil,
                            sourceApp: name,
                            indicators: ["Crack Patcher", "Application Support"]
                        ))
                    } else if name.hasPrefix(".") && name != ".DS_Store" {
                        inspectHiddenExecutableFile(atPath: fullPath, locationLabel: "Application Support", isUFHidden: false)
                    }
                }
            }
        }

        // 4. Scan /Library/PrivilegedHelperTools & /Library/StartupItems (root persistence helpers)
        let privHelperDir = "/Library/PrivilegedHelperTools"
        if fm.fileExists(atPath: privHelperDir) {
            locationsChecked += 1
            if let names = try? fm.contentsOfDirectory(atPath: privHelperDir) {
                for name in names where name != ".DS_Store" {
                    let fullPath = (privHelperDir as NSString).appendingPathComponent(name)
                    itemsInspected += 1
                    let sig = cachedVerifyCodeSignature(atPath: fullPath, checkAllResources: false)
                    switch sig.state {
                    case .unsigned, .adhoc, .tampered:
                        findings.append(SecurityAlert(
                            id: "hidden.privhelper.\(name)",
                            timestamp: Date(),
                            severity: .critical,
                            category: .privilegeRisk,
                            title: "Unsigned Root Helper: \(name)",
                            subtitle: "Unverified binary inside /Library/PrivilegedHelperTools",
                            details: "A privileged root helper binary failed signature verification:\nPath: \(fullPath)\nSignature: \(sig.summary)",
                            targetPath: fullPath,
                            sha256: computeSHA256(at: URL(fileURLWithPath: fullPath), maxBytes: 32 * 1024 * 1024),
                            sourceApp: name,
                            indicators: ["Root Helper", "Unsigned / Tampered"]
                        ))
                    default:
                        break
                    }
                }
            }
        }

        let startupDir = "/Library/StartupItems"
        if fm.fileExists(atPath: startupDir) {
            locationsChecked += 1
            if let names = try? fm.contentsOfDirectory(atPath: startupDir) {
                for name in names where name != ".DS_Store" {
                    let fullPath = (startupDir as NSString).appendingPathComponent(name)
                    itemsInspected += 1
                    findings.append(SecurityAlert(
                        id: "hidden.startupitem.\(name)",
                        timestamp: Date(),
                        severity: .warning,
                        category: .persistence,
                        title: "Legacy StartupItem Found: \(name)",
                        subtitle: "Deprecated root boot hook in /Library/StartupItems",
                        details: "Path: \(fullPath)\nModern macOS apps should not install legacy StartupItems.",
                        targetPath: fullPath,
                        sha256: nil,
                        sourceApp: name,
                        indicators: ["Legacy StartupItem", "Root Boot Hook"]
                    ))
                }
            }
        }

        // 5. Scan Browser NativeMessagingHosts (system Chrome & Firefox — zero TCC prompt)
        let nmhDirs = [
            "/Library/Google/Chrome/NativeMessagingHosts",
            "/Library/Application Support/Mozilla/NativeMessagingHosts",
            (home as NSString).appendingPathComponent("Library/Application Support/Mozilla/NativeMessagingHosts"),
        ]
        for dir in nmhDirs where fm.fileExists(atPath: dir) {
            locationsChecked += 1
            guard let names = try? fm.contentsOfDirectory(atPath: dir) else { continue }
            for name in names where name.hasSuffix(".json") && name != "com.apple.passwordmanager.json" {
                let fullPath = (dir as NSString).appendingPathComponent(name)
                itemsInspected += 1
                guard let data = fm.contents(atPath: fullPath),
                      let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                      let hostPath = json["path"] as? String else { continue }
                let riskyPath = hostPath.contains("/Library/Caches/") || hostPath.hasPrefix("/tmp/") || hostPath.contains("/.")
                let sig = fm.fileExists(atPath: hostPath) ? cachedVerifyCodeSignature(atPath: hostPath, checkAllResources: false) : nil
                let badSig: Bool = {
                    guard let sig else { return false }
                    switch sig.state {
                    case .unsigned, .adhoc, .tampered: return true
                    default: return false
                    }
                }()
                if riskyPath || badSig {
                    findings.append(SecurityAlert(
                        id: "hidden.nmh.\(name)",
                        timestamp: Date(),
                        severity: .critical,
                        category: .sessionHijack,
                        title: "Suspicious Browser Native Host: \(name)",
                        subtitle: "Browser bridge points to \(riskyPath ? "stealth path" : "unsigned binary")",
                        details: "Manifest: \(fullPath)\nTarget Binary: \(hostPath)\nSignature: \(sig?.summary ?? "Missing")",
                        targetPath: fullPath,
                        sha256: nil,
                        sourceApp: "NativeMessaging",
                        indicators: ["Browser Native Host", badSig ? "Unsigned Target" : "Stealth Path"]
                    ))
                }
            }
        }

        // 6. Scan User Automation & Hidden Scripts (~/Library/Scripts, Services, Folder Action Scripts)
        let scriptDirs = [
            ((home as NSString).appendingPathComponent("Library/Scripts"), "Library/Scripts"),
            ((home as NSString).appendingPathComponent("Library/Services"), "Library/Services"),
            ((home as NSString).appendingPathComponent("Library/Folder Action Scripts"), "Folder Action Scripts"),
        ]
        for (dir, label) in scriptDirs where fm.fileExists(atPath: dir) {
            locationsChecked += 1
            guard let names = try? fm.contentsOfDirectory(atPath: dir) else { continue }
            for name in names where name != ".DS_Store" && name != ".localized" {
                let fullPath = (dir as NSString).appendingPathComponent(name)
                itemsInspected += 1
                var st = stat()
                guard lstat(fullPath, &st) == 0 else { continue }
                let isUFHidden = (st.st_flags & ufHiddenMask) != 0
                let isReg = (st.st_mode & S_IFMT) == S_IFREG
                if isReg {
                    let hits = inspectScriptHeuristics(at: URL(fileURLWithPath: fullPath), ext: (name as NSString).pathExtension.lowercased())
                    if !hits.isEmpty || isUFHidden || name.hasPrefix(".") {
                        findings.append(SecurityAlert(
                            id: "hidden.userscript.\(fullPath.hashValue)",
                            timestamp: Date(),
                            severity: !hits.isEmpty ? .critical : .warning,
                            category: .hiddenThreat,
                            title: "Suspicious User Script: \(name)",
                            subtitle: hits.isEmpty ? "Hidden script in \(label)" : hits.prefix(2).joined(separator: " · "),
                            details: "Path: \(fullPath)\(hits.isEmpty ? "" : "\nMatched rules: \(hits.joined(separator: ", "))")",
                            targetPath: fullPath,
                            sha256: computeSHA256(at: URL(fileURLWithPath: fullPath), maxBytes: 1024 * 1024),
                            sourceApp: label,
                            indicators: hits.isEmpty ? ["Hidden Script", label] : Array(hits.prefix(3))
                        ))
                    }
                }
            }
        }

        return DeepHiddenScanResult(
            alerts: findings,
            locationsChecked: locationsChecked,
            itemsInspected: itemsInspected
        )
    }

    // MARK: - Deep Audit 2: Persistence (LaunchAgents / LaunchDaemons) & BTM Login Items

    static func auditExistingPersistence() -> [SecurityAlert] {
        var findings: [SecurityAlert] = []
        let fm = FileManager.default
        for dir in persistenceDirs {
            guard let names = try? fm.contentsOfDirectory(atPath: dir) else { continue }
            for name in names where name.hasSuffix(".plist") && name != "com.kramaisland.app.plist" {
                let full = (dir as NSString).appendingPathComponent(name)
                let alert = inspectLaunchPlist(at: full, eventLabel: "Audit", isLiveEvent: false)
                if alert.severity >= .warning {
                    findings.append(alert)
                }
            }
        }
        return findings
    }

    private static func inspectLaunchPlist(at path: String, eventLabel: String, isLiveEvent: Bool) -> SecurityAlert {
        let name = (path as NSString).lastPathComponent
        let isUserAgentDir = path.contains("/Users/") && path.contains("/Library/LaunchAgents/")
        let isSystemWideDir = path.hasPrefix("/Library/LaunchAgents/") || path.hasPrefix("/Library/LaunchDaemons/")
        var severity: SecuritySeverity = isLiveEvent ? .warning : .safe
        var category: SecurityCategory = .persistence
        var indicators: [String] = []
        var details: [String] = ["Plist: \(path)"]

        func raise(_ next: SecuritySeverity) {
            if next > severity { severity = next }
        }

        // Apple never puts com.apple.* LaunchAgents inside ~/Library/LaunchAgents!
        if isUserAgentDir && name.lowercased().hasPrefix("com.apple.") {
            raise(.critical)
            indicators.append("Apple Name Impersonation")
            details.append("CRITICAL: User LaunchAgent uses a `com.apple.*` name in ~/Library/LaunchAgents. Genuine Apple system agents live in /System/Library/LaunchAgents — malware and deceptive launchers often impersonate com.apple.* here.")
        }

        if let data = FileManager.default.contents(atPath: path),
           let plist = (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any] {
            let label = plist["Label"] as? String ?? name
            let progArgs = (plist["ProgramArguments"] as? [String]) ?? []
            let program = (plist["Program"] as? String) ?? progArgs.first ?? ""
            let fullCmd = progArgs.joined(separator: " ")

            details.append("Label: \(label)")
            if !program.isEmpty { details.append("Executable: \(program)") }

            // System-wide LaunchAgent/LaunchDaemon pointing inside a user-writable /Users/ directory!
            if isSystemWideDir && program.hasPrefix("/Users/") {
                raise(.critical)
                category = .privilegeRisk
                indicators.append("System Agent → /Users/")
                details.append("CRITICAL: System-wide launch item executes a binary inside a user home folder (\(program)), enabling privilege escalation or hidden persistence.")
            }

            // Stealth / cache / temp / hidden dot-directory executable path
            let riskyPrefixes = ["/tmp/", "/private/tmp/", "/var/tmp/", "/Users/Shared/"]
            if riskyPrefixes.contains(where: { program.hasPrefix($0) }) || program.contains("/.") || program.contains("/Library/Caches/") {
                raise(.critical)
                indicators.append("Stealth Path Binary")
                details.append("CRITICAL: Launch item executes from a temporary, cache, or hidden directory (\(program)).")
            }

            // Setuid-root privilege escalation check on target executable (e.g. ~/.X-VPN/X-VPN_root)
            if !program.isEmpty, let privWarning = checkSetuidRootEscalation(atPath: program) {
                raise(.critical)
                category = .privilegeRisk
                indicators.append("Setuid-Root Risk")
                details.append("CRITICAL: \(privWarning)")
            }

            // Shell dropper / stealer commands inside ProgramArguments
            if !fullCmd.isEmpty {
                let range = NSRange(fullCmd.startIndex..<fullCmd.endIndex, in: fullCmd)
                for rule in compiledHeuristicRules {
                    if rule.regex.firstMatch(in: fullCmd, options: [], range: range) != nil {
                        raise(.critical)
                        indicators.append(rule.label)
                        details.append("CRITICAL: Launch command matches \(rule.label).")
                    }
                }
            }

            // Verify executable code signature if file exists
            if !program.isEmpty && FileManager.default.fileExists(atPath: program) {
                let sig = verifyCodeSignature(at: URL(fileURLWithPath: program))
                switch sig.state {
                case .tampered(let reason):
                    raise(.critical)
                    indicators.append("Tampered Binary")
                    details.append("CRITICAL: Target executable has an invalid signature (\(reason)).")
                case .unsigned, .adhoc:
                    if isLiveEvent || isUserAgentDir {
                        raise(.warning)
                        indicators.append("Unsigned Agent Binary")
                        details.append("Warning: Target executable is unsigned or ad-hoc signed.")
                    }
                case .validApple, .validDeveloper:
                    if isLiveEvent {
                        indicators.append(sig.summary)
                        details.append("Signature: \(sig.summary)")
                    }
                }
            } else if !program.isEmpty && !program.hasPrefix("/usr/") && !program.hasPrefix("/bin/") {
                details.append("Note: Referenced binary path does not currently exist on disk.")
            }
        }

        if indicators.isEmpty {
            indicators.append(isLiveEvent ? "\(eventLabel) Startup Item" : "Verified")
        }

        let title = isLiveEvent
            ? "\(eventLabel) Startup Agent: \(name)"
            : "Suspicious Persistence: \(name)"
        let subtitle = indicators.prefix(2).joined(separator: " · ")

        return SecurityAlert(
            id: "persist.\(name)",
            timestamp: Date(),
            severity: severity,
            category: category,
            title: title,
            subtitle: subtitle,
            details: details.joined(separator: "\n"),
            targetPath: path,
            sha256: computeSHA256(at: URL(fileURLWithPath: path), maxBytes: 1024 * 1024),
            sourceApp: nil,
            indicators: Array(indicators.prefix(4))
        )
    }

    /// Parses macOS Background Task Management (`sfltool dumpbtm`) to catch stealth SMAppService /
    /// login-item persistence that does NOT create a LaunchAgent plist (like `2.agent -> ~/Library/Caches/com.apple.finder/Finder.app`).
    static func auditBTMLoginItems() -> [SecurityAlert] {
        let raw = runTool("/usr/bin/sfltool", args: ["dumpbtm"], timeout: 12.0)
        guard !raw.isEmpty else { return [] }

        let homePath = FileManager.default.homeDirectoryForCurrentUser.path
        let uidPrefix = "/Users/\(getuid())/"
        func normalizeBTMPath(_ value: String) -> String {
            var s = value.trimmingCharacters(in: .whitespacesAndNewlines)
            if s.hasPrefix("file://") {
                s = URL(string: s)?.path ?? s.replacingOccurrences(of: "file://", with: "")
            }
            if s.hasPrefix(uidPrefix) {
                return homePath + "/" + String(s.dropFirst(uidPrefix.count))
            }
            return s
        }

        struct BTMRecord {
            var name: String = ""
            var developer: String = ""
            var disposition: String = ""
            var identifier: String = ""
            var url: String = ""
            var execPath: String = ""
        }

        var records: [BTMRecord] = []
        var current: BTMRecord?
        for line in raw.split(separator: "\n", omittingEmptySubsequences: false) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("#") && trimmed.hasSuffix(":") {
                if let rec = current { records.append(rec) }
                current = BTMRecord()
                continue
            }
            guard current != nil else { continue }
            if let colon = trimmed.firstIndex(of: ":") {
                let key = trimmed[..<colon].trimmingCharacters(in: .whitespaces)
                let val = trimmed[trimmed.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                switch key {
                case "Name": current?.name = val
                case "Developer Name": current?.developer = val
                case "Disposition": current?.disposition = val
                case "Identifier": current?.identifier = val
                case "URL": current?.url = val
                case "Executable Path": current?.execPath = val
                default: break
                }
            }
        }
        if let rec = current { records.append(rec) }

        var findings: [SecurityAlert] = []
        let fm = FileManager.default

        for rec in records {
            let isEnabled = rec.disposition.lowercased().contains("enabled")
                && !rec.disposition.lowercased().contains("disallowed")
            guard isEnabled else { continue }

            let rawPath = (rec.url != "(null)" && !rec.url.isEmpty) ? rec.url : rec.execPath
            guard rawPath != "(null)" && !rawPath.isEmpty else { continue }
            let path = normalizeBTMPath(rawPath)

            // Skip standard Apple system items, trashed apps (avoid ~/.Trash TCC prompt), & KramaIsland itself
            if path.hasPrefix("/System/") || path.hasPrefix("/Library/Apple/") || path.contains("/.Trash/")
                || path == Bundle.main.bundlePath || path.contains("com.kramaisland.app") {
                continue
            }
            if !path.hasPrefix("/") { continue }

            let lowerPath = path.lowercased()
            let lowerName = rec.name.lowercased()
            let lowerID = rec.identifier.lowercased()
            let isCacheOrTemp = lowerPath.contains("/library/caches/")
                || lowerPath.hasPrefix("/tmp/")
                || lowerPath.hasPrefix("/private/tmp/")
                || lowerPath.hasPrefix("/users/shared/")
                || lowerPath.contains("/.")
            let impersonatesApple = (spoofedAppleAppNames.contains(lowerName) || lowerPath.contains("/com.apple.finder/"))
                && !lowerPath.hasPrefix("/system/")
            let hasSuspiciousID = lowerID.hasSuffix(".agent") || lowerID.hasPrefix("2.agent") || lowerID.contains("finder.worker")

            let exists = fm.fileExists(atPath: path)
            if exists {
                if let privWarning = checkSetuidRootEscalation(atPath: path) {
                    findings.append(SecurityAlert(
                        id: "btm.priv.\(rec.identifier)",
                        timestamp: Date(),
                        severity: .critical,
                        category: .privilegeRisk,
                        title: "Setuid-Root Login Item: \(rec.name)",
                        subtitle: "\(rec.identifier) · Privilege escalation risk",
                        details: "\(privWarning)\nBTM Identifier: \(rec.identifier)\nDisposition: \(rec.disposition)",
                        targetPath: path,
                        sha256: nil,
                        sourceApp: rec.identifier,
                        indicators: ["BTM Login Item", "Setuid-Root Risk"]
                    ))
                    continue
                }

                if isCacheOrTemp || impersonatesApple {
                    let sig = verifyCodeSignature(at: URL(fileURLWithPath: path))
                    let untrusted: Bool
                    switch sig.state {
                    case .validApple: untrusted = false
                    case .validDeveloper: untrusted = impersonatesApple
                    case .adhoc, .unsigned, .tampered: untrusted = true
                    }
                    if untrusted {
                        findings.append(SecurityAlert(
                            id: "btm.active.\(rec.identifier).\(path.hashValue)",
                            timestamp: Date(),
                            severity: .critical,
                            category: .persistence,
                            title: impersonatesApple ? "Malicious Fake Apple Login Item: \(rec.name)" : "Stealth Background Login Item: \(rec.name)",
                            subtitle: "\(rec.identifier) · Launches automatically from \(isCacheOrTemp ? "Caches/Hidden folder" : path)",
                            details: "macOS Background Task Management (BTM) is configured to auto-launch an untrusted hidden item at login:\nName: \(rec.name)\nIdentifier: \(rec.identifier)\nPath: \(path)\nSignature: \(sig.summary)",
                            targetPath: path,
                            sha256: nil,
                            sourceApp: rec.identifier,
                            indicators: [impersonatesApple ? "Fake Apple App" : "Stealth BTM Item", "Auto-Start Login"]
                        ))
                    }
                }
            } else if isCacheOrTemp || (impersonatesApple && hasSuspiciousID) {
                // Stale BTM record left behind after removing cache/fake-Apple malware — inform clearly!
                findings.append(SecurityAlert(
                    id: "btm.stale.\(rec.identifier).\(path.hashValue)",
                    timestamp: Date(),
                    severity: .warning,
                    category: .persistence,
                    title: "Stale Suspicious Login Record: \(rec.name)",
                    subtitle: "File already removed · Residual BTM entry (\(rec.identifier))",
                    details: "macOS Background Items still lists an enabled login record pointing to a suspicious path that no longer exists on disk:\nName: \(rec.name)\nIdentifier: \(rec.identifier)\nMissing Path: \(path)\n\nBecause the file is deleted, it cannot execute, but you can review Login Items in System Settings.",
                    targetPath: nil,
                    sha256: nil,
                    sourceApp: rec.identifier,
                    indicators: ["Stale BTM Record", "File Removed"]
                ))
            }
        }

        return findings
    }

    // MARK: - Deep Audit 3: Active Remote Access, RATs & Browser Debug Port 9222

    private static let knownRemoteControlApps: [(keyword: String, label: String)] = [
        ("anydesk", "AnyDesk"),
        ("teamviewer", "TeamViewer"),
        ("rustdesk", "RustDesk"),
        ("splashtop", "Splashtop"),
        ("screenconnect", "ScreenConnect"),
        ("connectwise", "ConnectWise Control"),
        ("parsec", "Parsec"),
        ("logmein", "LogMeIn"),
        ("chrome remote desktop", "Chrome Remote Desktop"),
        ("ultraviewer", "UltraViewer"),
        ("realvnc", "RealVNC"),
        ("vncserver", "VNC Server"),
        ("jump desktop", "Jump Desktop"),
        ("zoho assist", "Zoho Assist"),
        ("ammyy", "Ammyy Admin"),
        ("getscreen", "GetScreen"),
    ]

    static func checkActiveRemoteAccess(level: SecurityProtectionLevel = .current, includeInstalledIdle: Bool = false) -> [SecurityAlert] {
        var findings: [SecurityAlert] = []

        // 1. Active remote TTY sessions via `who`
        let whoOut = runTool("/usr/bin/who", args: [], timeout: 2.0)
        for line in whoOut.split(separator: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard let openParen = trimmed.lastIndex(of: "("),
                  let closeParen = trimmed.lastIndex(of: ")"),
                  openParen < closeParen else { continue }
            let remoteHost = String(trimmed[trimmed.index(after: openParen)..<closeParen]).trimmingCharacters(in: .whitespaces)
            if remoteHost.isEmpty || remoteHost == "localhost" || remoteHost == "127.0.0.1" || remoteHost == "::1" { continue }
            let user = trimmed.split(separator: " ").first.map(String.init) ?? "unknown"
            findings.append(SecurityAlert(
                id: "remote.who.\(user).\(remoteHost)",
                timestamp: Date(),
                severity: .critical,
                category: .remoteAccess,
                title: "Active Remote Login Session",
                subtitle: "User '\(user)' connected from \(remoteHost)",
                details: "An active remote terminal session was detected via macOS utmpx (`who`):\n\(trimmed)\n\nIf you did not initiate this SSH/remote session, disable Remote Login in System Settings ▸ General ▸ Sharing immediately and rotate your password.",
                targetPath: nil,
                sha256: nil,
                sourceApp: remoteHost,
                indicators: ["Remote Login", "Host: \(remoteHost)"]
            ))
        }

        // 2. ESTABLISHED incoming TCP connections on SSH (22), VNC/Screen Sharing (5900), ARD (3283)
        let netOut = runTool("/usr/sbin/netstat", args: ["-an", "-p", "tcp"], timeout: 2.5)
        let remotePorts: [(port: String, service: String)] = [
            ("22", "SSH (Remote Login)"),
            ("5900", "Screen Sharing / VNC"),
            ("3283", "Apple Remote Desktop"),
        ]
        for line in netOut.split(separator: "\n") where line.contains("ESTABLISHED") {
            let cols = line.split(whereSeparator: { $0 == " " || $0 == "\t" })
            guard cols.count >= 6 else { continue }
            let localAddr = String(cols[3])
            let foreignAddr = String(cols[4])
            if foreignAddr.hasPrefix("127.0.0.1.") || foreignAddr.hasPrefix("::1.") { continue }
            for rp in remotePorts {
                if localAddr.hasSuffix(".\(rp.port)") {
                    let remoteIP = foreignAddr.split(separator: ".").dropLast().joined(separator: ".")
                    findings.append(SecurityAlert(
                        id: "remote.tcp.\(rp.port).\(remoteIP)",
                        timestamp: Date(),
                        severity: .critical,
                        category: .remoteAccess,
                        title: "Incoming \(rp.service)",
                        subtitle: "Active connection from \(remoteIP) on port \(rp.port)",
                        details: "An external device (\(foreignAddr)) currently has an ESTABLISHED connection to your Mac's \(rp.service) port (\(localAddr)).\n\nIf unexpected, turn off Sharing services in System Settings ▸ General ▸ Sharing and keep macOS Firewall enabled.",
                        targetPath: nil,
                        sha256: nil,
                        sourceApp: remoteIP,
                        indicators: [rp.service, "From \(remoteIP)"]
                    ))
                }
            }
        }

        // 3. Running Remote-Control / RAT Software (High & Very High)
        if level != .standard {
            let psOut = runTool("/bin/ps", args: ["-axo", "pid=,comm="], timeout: 2.0)
            var runningRemoteLabels: Set<String> = []
            for line in psOut.split(separator: "\n") {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                let parts = trimmed.split(maxSplits: 1, omittingEmptySubsequences: true, whereSeparator: { $0 == " " || $0 == "\t" })
                guard parts.count == 2, let pid = Int32(parts[0]) else { continue }
                let comm = String(parts[1])
                let lower = comm.lowercased()
                for tool in knownRemoteControlApps {
                    if lower.contains(tool.keyword) && !runningRemoteLabels.contains(tool.label) {
                        runningRemoteLabels.insert(tool.label)
                        findings.append(SecurityAlert(
                            id: "remote.app.running.\(tool.keyword)",
                            timestamp: Date(),
                            severity: .critical,
                            category: .remoteAccess,
                            title: "Remote-Control App Active: \(tool.label)",
                            subtitle: "PID \(pid) is currently running and can allow remote screen control",
                            details: "Remote desktop / control software is actively running on your Mac:\nApp: \(tool.label)\nPID: \(pid)\nPath: \(comm)\n\nIf you are not actively sharing your screen with someone you trust, terminate it immediately.",
                            targetPath: extractEnclosingAppPath(from: comm) ?? comm,
                            sha256: nil,
                            sourceApp: tool.label,
                            indicators: ["Live Remote Control", tool.label, "PID \(pid)"],
                            processPID: pid
                        ))
                    }
                }
            }

            // 4. Installed (idle) Remote-Control apps in /Applications & ~/Applications (Full Mac Check only)
            if includeInstalledIdle {
                let appDirs = ["/Applications", FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications").path]
                for dir in appDirs {
                    guard let names = try? FileManager.default.contentsOfDirectory(atPath: dir) else { continue }
                    for name in names where name.lowercased().hasSuffix(".app") {
                        let lower = name.lowercased()
                        for tool in knownRemoteControlApps where lower.contains(tool.keyword) && !runningRemoteLabels.contains(tool.label) {
                            let fullPath = (dir as NSString).appendingPathComponent(name)
                            findings.append(SecurityAlert(
                                id: "remote.app.installed.\(tool.keyword)",
                                timestamp: Date(),
                                severity: .warning,
                                category: .remoteAccess,
                                title: "Remote-Control App Installed: \(tool.label)",
                                subtitle: "Not running right now · Remove \(name) if you don't need remote access",
                                details: "Remote desktop software (\(fullPath)) is installed on your Mac. Attackers and tech-support scammers frequently abuse unattended remote-control tools. Remove it if you no longer need it.",
                                targetPath: fullPath,
                                sha256: nil,
                                sourceApp: tool.label,
                                indicators: ["Remote Control App", "Installed (Idle)"]
                            ))
                        }
                    }
                }
            }
        }

        return findings
    }

    /// Detects open Chromium / Browser Remote Debugging (CDP) ports (`9222`, `9223`, `9229`).
    /// Any local process — including info-stealer malware — can attach to port 9222 to extract
    /// live session cookies (TikTok, Google, banking) without passwords or 2FA!
    static func checkBrowserDebugPorts(level: SecurityProtectionLevel = .current) -> [SecurityAlert] {
        let netOut = runTool("/usr/sbin/netstat", args: ["-an", "-p", "tcp"], timeout: 2.0)
        var openDebugPorts: [(port: String, isExternal: Bool)] = []
        let watchedPorts = ["9222", "9223", "9229"]
        for line in netOut.split(separator: "\n") where line.contains("LISTEN") {
            let cols = line.split(whereSeparator: { $0 == " " || $0 == "\t" })
            guard cols.count >= 4 else { continue }
            let local = String(cols[3])
            for p in watchedPorts where local.hasSuffix(".\(p)") {
                let isLoopback = local.hasPrefix("127.0.0.1.") || local.hasPrefix("::1.")
                if !openDebugPorts.contains(where: { $0.port == p }) {
                    openDebugPorts.append((port: p, isExternal: !isLoopback))
                }
            }
        }
        guard !openDebugPorts.isEmpty else { return [] }

        let portArg = openDebugPorts.map(\.port).joined(separator: ",")
        let lsofOut = runTool("/usr/sbin/lsof", args: ["-nP", "-iTCP:\(portArg)", "-sTCP:LISTEN"], timeout: 2.5)
        var findings: [SecurityAlert] = []

        for entry in openDebugPorts {
            var procName = "Browser / DevTools"
            var pidVal: Int32?
            for line in lsofOut.split(separator: "\n").dropFirst() {
                if line.contains(":\(entry.port)") {
                    let cols = line.split(whereSeparator: { $0 == " " || $0 == "\t" })
                    if cols.count >= 2 {
                        procName = String(cols[0])
                        pidVal = Int32(cols[1])
                        break
                    }
                }
            }
            let lowerProc = procName.lowercased()
            let isBrowser = lowerProc.contains("google") || lowerProc.contains("chrome") || lowerProc.contains("brave")
                || lowerProc.contains("edge") || lowerProc.contains("arc") || lowerProc.contains("chromium")
            // Only alert on browser CDP ports (9222/9223) or externally exposed Node inspector (9229).
            if entry.port == "9229" && !entry.isExternal { continue }
            let displayApp = isBrowser ? (lowerProc == "google" ? "Google Chrome" : procName) : procName
            let severity: SecuritySeverity = entry.isExternal ? .critical : .warning

            findings.append(SecurityAlert(
                id: "cdp.port.\(entry.port)",
                timestamp: Date(),
                severity: severity,
                category: .sessionHijack,
                title: entry.isExternal
                    ? "Externally Exposed Debug Port \(entry.port)"
                    : "\(displayApp) Remote Debugging Open (:\(entry.port))",
                subtitle: entry.isExternal
                    ? "\(displayApp) exposes DevTools on the network — cookies can be stolen remotely"
                    : "Any local app or malware can read your \(displayApp) cookies & sessions via port \(entry.port)",
                details: "Process '\(displayApp)'\(pidVal.map { " (PID \($0))" } ?? "") is listening on TCP port \(entry.port) (\(entry.isExternal ? "EXPOSED ON NETWORK" : "127.0.0.1 localhost")).\n\nBrowser remote debugging allows reading logged-in cookies and active sessions (TikTok, Google, email) without passwords or 2FA. Close Chrome and turn off remote debugging unless you intentionally use it for DevTools / AI browser automation.",
                targetPath: nil,
                sha256: nil,
                sourceApp: displayApp,
                indicators: ["Port :\(entry.port) Open", "Cookie Theft Risk", entry.isExternal ? "Network Exposed" : "Localhost CDP"]
            ))
        }
        return findings
    }

    // MARK: - Deep Audit 4: Very High Process Guard (Fake Apple Apps, Unsigned Cache/Hidden & Root Escalation)

    private static func extractEnclosingAppPath(from execPath: String) -> String? {
        guard let range = execPath.range(of: ".app/") else { return nil }
        return String(execPath[..<range.upperBound].dropLast())
    }

    private static let compiledReverseShellRules: [(label: String, regex: NSRegularExpression)] = {
        let raw: [(String, String)] = [
            ("Interactive Reverse Shell", #"bash\s+-i\s+>&\s*/dev/tcp/|/dev/tcp/[0-9a-zA-Z\.\-]+/[0-9]+"#),
            ("Netcat Shell Backdoor", #"\bnc(at)?\s+[^\n]*-e\s+(/bin/(ba|z)?sh|sh)\b"#),
            ("Python Reverse Shell", #"python[0-9.]*\s+-c\s+[^\n]*socket[^\n]*subprocess"#),
            ("Pipe-to-Shell Dropper", #"(curl|wget)\s+[^\n|]{3,160}\|\s*(ba|z)?sh\b"#),
            ("Live Password Phishing", #"osascript[^\n]{0,200}display\s+dialog[^\n]{0,200}(hidden\s+answer|password)"#),
        ]
        return raw.compactMap { label, pattern in
            guard let rx = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
            return (label, rx)
        }
    }()

    static func checkSuspiciousProcesses(level: SecurityProtectionLevel = .current) -> [SecurityAlert] {
        var findings: [SecurityAlert] = []
        let myPID = ProcessInfo.processInfo.processIdentifier
        let myBundle = Bundle.main.bundlePath

        // 1. Space-safe full executable path per PID via `ps -axo pid=,comm=`
        let commOut = runTool("/bin/ps", args: ["-axo", "pid=,comm="], timeout: 2.5)
        var pidToExec: [Int32: String] = [:]
        for line in commOut.split(separator: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            let parts = trimmed.split(maxSplits: 1, omittingEmptySubsequences: true, whereSeparator: { $0 == " " || $0 == "\t" })
            guard parts.count == 2, let pid = Int32(parts[0]) else { continue }
            pidToExec[pid] = String(parts[1])
        }

        // 2. Full process table with UID, user, and command line
        let psOut = runTool("/bin/ps", args: ["-axo", "pid=,uid=,user=,command="], timeout: 2.5)
        var metaCache: [String: AppBundleMetadata] = [:]

        func cachedMeta(for appPath: String) -> AppBundleMetadata {
            if let existing = metaCache[appPath] { return existing }
            let m = inspectAppBundleMetadata(at: URL(fileURLWithPath: appPath))
            metaCache[appPath] = m
            return m
        }

        for line in psOut.split(separator: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { continue }
            let parts = trimmed.split(maxSplits: 3, omittingEmptySubsequences: true, whereSeparator: { $0 == " " || $0 == "\t" })
            guard parts.count == 4, let pid = Int32(parts[0]), let uid = UInt32(parts[1]) else { continue }
            if pid == myPID { continue }

            let user = String(parts[2])
            let cmd = String(parts[3])
            let execPath = pidToExec[pid] ?? (cmd.split(separator: " ").first.map(String.init) ?? "")
            if execPath.hasPrefix(myBundle) { continue }

            // Check A: Live reverse shell / dropper / password phishing command line
            let range = NSRange(cmd.startIndex..<cmd.endIndex, in: cmd)
            var matchedShellRule: String?
            for rule in compiledReverseShellRules {
                if rule.regex.firstMatch(in: cmd, options: [], range: range) != nil {
                    matchedShellRule = rule.label
                    break
                }
            }
            if let matchedShellRule {
                findings.append(SecurityAlert(
                    id: "proc.shell.\(pid)",
                    timestamp: Date(),
                    severity: .critical,
                    category: .suspiciousProcess,
                    title: "\(matchedShellRule) Detected",
                    subtitle: "PID \(pid) (\(user)) running suspicious command",
                    details: "Detected an active process matching known reverse-shell, dropper, or phishing behavior:\nPID: \(pid) (user: \(user))\nCommand: \(String(cmd.prefix(320)))",
                    targetPath: FileManager.default.fileExists(atPath: execPath) ? execPath : nil,
                    sha256: nil,
                    sourceApp: user,
                    indicators: [matchedShellRule, "PID \(pid)"],
                    processPID: pid
                ))
                continue
            }

            guard execPath.hasPrefix("/"), FileManager.default.fileExists(atPath: execPath) else { continue }
            if execPath.hasPrefix("/System/") || execPath.hasPrefix("/usr/") || execPath.hasPrefix("/bin/")
                || execPath.hasPrefix("/sbin/") || execPath.hasPrefix("/Library/Apple/") {
                continue
            }

            // Check B: Root process running a binary stored inside /Users/ or setuid-root escalation!
            // (Catches `/Users/ahzarjy/.X-VPN/X-VPN_root` running as root!)
            if uid == 0 && (execPath.hasPrefix("/Users/") || execPath.hasPrefix("/tmp/") || execPath.hasPrefix("/private/tmp/")) {
                let procName = (execPath as NSString).lastPathComponent
                let setuidDetail = checkSetuidRootEscalation(atPath: execPath)
                findings.append(SecurityAlert(
                    id: "proc.rootuser.\(pid)",
                    timestamp: Date(),
                    severity: .critical,
                    category: .privilegeRisk,
                    title: "Root Process in User Folder: \(procName)",
                    subtitle: "PID \(pid) running as root from \((execPath as NSString).deletingLastPathComponent)",
                    details: "A process is actively running with full root privileges from a user-controlled directory:\nPID: \(pid)\nPath: \(execPath)\(setuidDetail.map { "\n\($0)" } ?? "")",
                    targetPath: execPath,
                    sha256: computeSHA256(at: URL(fileURLWithPath: execPath), maxBytes: 32 * 1024 * 1024),
                    sourceApp: "root",
                    indicators: ["Running as Root", setuidDetail != nil ? "Setuid Escalation" : "User-Writable Path", "PID \(pid)"],
                    processPID: pid
                ))
                continue
            }

            // Determine path risk tier
            let enclosingApp = extractEnclosingAppPath(from: execPath)
            let inspectTarget = enclosingApp ?? execPath
            let isTempOrShared = execPath.hasPrefix("/tmp/") || execPath.hasPrefix("/private/tmp/")
                || execPath.hasPrefix("/var/tmp/") || execPath.hasPrefix("/Users/Shared/")
            let isInCaches = execPath.contains("/Library/Caches/")
            let isInHiddenUserDir = execPath.hasPrefix("/Users/") && execPath.contains("/.")
            let isInDownloadsOrDesktop = execPath.contains("/Downloads/") || execPath.contains("/Desktop/")

            // Check C: Fast Info.plist inspection on every running .app bundle to catch Fake Apple Apps anywhere on disk!
            let appMeta = enclosingApp.map { cachedMeta(for: $0) }
            let impersonatesApple = appMeta?.impersonatesApple ?? false

            let shouldVerifySig = isTempOrShared
                || impersonatesApple
                || (level != .standard && (isInCaches || isInHiddenUserDir))
                || (level == .veryHigh && isInDownloadsOrDesktop)

            guard shouldVerifySig else { continue }

            // Verify the running Mach-O binary directly (mtime-cached, no resource-bundle hashing bloat -> ~0% idle CPU).
            let sig = cachedVerifyCodeSignature(atPath: execPath, checkAllResources: false)

            // Fake Apple system app actively running (e.g., ~/Library/Caches/com.apple.finder/Finder.app)!
            if let appPath = enclosingApp, let meta = appMeta, impersonatesApple {
                let isAppleSigned: Bool
                switch sig.state {
                case .validApple: isAppleSigned = true
                default: isAppleSigned = false
                }
                if !isAppleSigned {
                    findings.append(SecurityAlert(
                        id: "proc.fakeapple.\(pid)",
                        timestamp: Date(),
                        severity: .critical,
                        category: .suspiciousProcess,
                        title: "Active Fake Apple Malware: \(meta.displayName)",
                        subtitle: "PID \(pid) · Unsigned '\(meta.bundleID)' running from \((appPath as NSString).deletingLastPathComponent)",
                        details: "CRITICAL: An active background process is impersonating Apple's \(meta.displayName) outside /System/:\nPID: \(pid) (user: \(user))\nApp Bundle: \(appPath)\nBinary: \(execPath)\nSignature: \(sig.summary)",
                        targetPath: appPath,
                        sha256: computeSHA256(at: URL(fileURLWithPath: execPath), maxBytes: 32 * 1024 * 1024),
                        sourceApp: meta.bundleID.isEmpty ? user : meta.bundleID,
                        indicators: ["Fake Apple App", "PID \(pid)", "Active Malware"],
                        processPID: pid
                    ))
                    continue
                }
            }

            // Check D: Tampered/corrupted signature on ANY running app, or unsigned/ad-hoc in Caches / hidden / temp dirs!
            switch sig.state {
            case .tampered(let reason):
                let procName = (inspectTarget as NSString).lastPathComponent
                findings.append(SecurityAlert(
                    id: "proc.tampered.\(pid)",
                    timestamp: Date(),
                    severity: .critical,
                    category: .suspiciousProcess,
                    title: "Tampered Running Binary: \(procName)",
                    subtitle: "PID \(pid) has a broken/modified code signature",
                    details: "An actively running executable failed Apple code-signature integrity verification:\nPID: \(pid) (user: \(user))\nPath: \(inspectTarget)\nReason: \(reason)",
                    targetPath: inspectTarget,
                    sha256: computeSHA256(at: URL(fileURLWithPath: execPath), maxBytes: 32 * 1024 * 1024),
                    sourceApp: user,
                    indicators: ["Tampered Signature", "PID \(pid)"],
                    processPID: pid
                ))

            case .unsigned, .adhoc:
                if isTempOrShared || isInCaches || isInHiddenUserDir {
                    let procName = (inspectTarget as NSString).lastPathComponent
                    let locationTag = isInCaches ? "Cache Execution" : (isInHiddenUserDir ? "Hidden Folder Exec" : "Temp Execution")
                    findings.append(SecurityAlert(
                        id: "proc.stealth.\(pid)",
                        timestamp: Date(),
                        severity: (isInCaches || level == .veryHigh) ? .critical : .warning,
                        category: .suspiciousProcess,
                        title: "Stealth Unsigned Process: \(procName)",
                        subtitle: "PID \(pid) · Ad-hoc/unsigned binary running from \((inspectTarget as NSString).deletingLastPathComponent)",
                        details: "An unsigned or ad-hoc executable is actively running from a high-risk stealth location:\nPID: \(pid) (user: \(user))\nPath: \(execPath)\nSignature: \(sig.summary)",
                        targetPath: inspectTarget,
                        sha256: computeSHA256(at: URL(fileURLWithPath: execPath), maxBytes: 32 * 1024 * 1024),
                        sourceApp: user,
                        indicators: [locationTag, "PID \(pid)", "Unsigned / Ad-Hoc"],
                        processPID: pid
                    ))
                } else if level == .veryHigh, let appPath = enclosingApp,
                          (appPath.contains("/Downloads/") || appPath.contains("/Desktop/")) {
                    let meta = inspectAppBundleMetadata(at: URL(fileURLWithPath: appPath))
                    if meta.isStealthBackground {
                        findings.append(SecurityAlert(
                            id: "proc.stealthapp.\(pid)",
                            timestamp: Date(),
                            severity: .critical,
                            category: .suspiciousProcess,
                            title: "Hidden Unsigned App Running: \(meta.displayName)",
                            subtitle: "PID \(pid) · Background-only unsigned app running from Downloads/Desktop",
                            details: "PID: \(pid)\nApp: \(appPath)\nSignature: \(sig.summary)",
                            targetPath: appPath,
                            sha256: computeSHA256(at: URL(fileURLWithPath: execPath), maxBytes: 32 * 1024 * 1024),
                            sourceApp: user,
                            indicators: ["Hidden Background App", "Unsigned", "PID \(pid)"],
                            processPID: pid
                        ))
                    }
                }

            case .validApple, .validDeveloper:
                // Properly Apple/Developer-signed binaries (e.g. ~/.gemini/bin/agy, codex) are clean!
                break
            }
        }
        return findings
    }

    // MARK: - Deep Audit 5: Shell RC Injections, Crontab, SMB Guest Share, Proxy & /etc/hosts

    static func auditShellCronAndNetworkHijacks() -> [SecurityAlert] {
        var findings: [SecurityAlert] = []
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser.path

        // 1. Shell RC startup files
        let rcFiles = [".zshrc", ".zprofile", ".zshenv", ".bash_profile", ".bashrc", ".profile"]
        for rc in rcFiles {
            let path = (home as NSString).appendingPathComponent(rc)
            guard fm.fileExists(atPath: path) else { continue }
            let hits = inspectScriptHeuristics(at: URL(fileURLWithPath: path), ext: "sh")
            if !hits.isEmpty {
                findings.append(SecurityAlert(
                    id: "shell.rc.\(rc)",
                    timestamp: Date(),
                    severity: .critical,
                    category: .persistence,
                    title: "Suspicious Shell Startup Injection: ~/\(rc)",
                    subtitle: hits.prefix(2).joined(separator: " · "),
                    details: "Your shell startup file (\(path)) contains suspicious command patterns: \(hits.joined(separator: ", ")). Review the file immediately.",
                    targetPath: path,
                    sha256: computeSHA256(at: URL(fileURLWithPath: path), maxBytes: 1024 * 1024),
                    sourceApp: rc,
                    indicators: Array(hits.prefix(3))
                ))
            }
        }

        // 2. User crontab persistence
        let cronOut = runTool("/usr/bin/crontab", args: ["-l"], timeout: 2.0)
        if !cronOut.isEmpty && !cronOut.lowercased().contains("no crontab for") {
            let activeLines = cronOut.split(separator: "\n")
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty && !$0.hasPrefix("#") }
            for line in activeLines {
                let range = NSRange(line.startIndex..<line.endIndex, in: line)
                let matched = compiledHeuristicRules.first { $0.regex.firstMatch(in: line, options: [], range: range) != nil }
                if matched != nil || line.contains("/tmp/") || line.contains("/Library/Caches/") {
                    findings.append(SecurityAlert(
                        id: "cron.suspicious.\(line.hashValue)",
                        timestamp: Date(),
                        severity: .critical,
                        category: .persistence,
                        title: "Suspicious Cron Job Persistence",
                        subtitle: matched?.label ?? "Scheduled task executes from Caches or /tmp",
                        details: "Detected a suspicious user crontab entry:\n\(line)",
                        targetPath: nil,
                        sha256: nil,
                        sourceApp: "crontab",
                        indicators: ["Crontab Persistence", matched?.label ?? "Stealth Path"]
                    ))
                }
            }
        }

        // 3. SMB Guest File Sharing (guest access enabled)
        let smbGuestShares = inspectSMBGuestShares()
        if !smbGuestShares.isEmpty {
            let hasGuestWrite = smbGuestShares.contains { !$0.readOnly }
            findings.append(SecurityAlert(
                id: "smb.guest.enabled",
                timestamp: Date(),
                severity: hasGuestWrite ? .warning : .info,
                category: .remoteAccess,
                title: hasGuestWrite ? "Guest-Writable SMB Folder Shared" : "Guest SMB File Sharing Enabled",
                subtitle: smbGuestShares.map(\.name).joined(separator: ", "),
                details: "macOS File Sharing currently allows unauthenticated guest access\(hasGuestWrite ? " WITH WRITE PERMISSION" : "") to:\n"
                    + smbGuestShares.map { "• \($0.name) (\($0.path)) — \($0.readOnly ? "Read-only" : "Read & Write")" }.joined(separator: "\n")
                    + "\n\nDisable Guest Access in System Settings ▸ General ▸ Sharing ▸ File Sharing.",
                targetPath: nil,
                sha256: nil,
                sourceApp: "SMB Sharing",
                indicators: ["Guest SMB Active", hasGuestWrite ? "Guest Write ON" : "Read-Only"]
            ))
        }

        // 4. Active System Proxy Hijack check
        let activeProxies = detectActiveSystemProxies()
        if !activeProxies.isEmpty {
            findings.append(SecurityAlert(
                id: "net.proxy.active",
                timestamp: Date(),
                severity: .warning,
                category: .sessionHijack,
                title: "System Network Proxy Active",
                subtitle: activeProxies.joined(separator: " · "),
                details: "macOS has an active system-level HTTP/HTTPS/SOCKS/PAC proxy configured (\(activeProxies.joined(separator: ", "))). Malware and rogue profiles can use proxies to intercept logins and session tokens. Verify this is an intentional VPN or corporate proxy in System Settings ▸ Network.",
                targetPath: nil,
                sha256: nil,
                sourceApp: "System Proxy",
                indicators: ["Active Proxy", "Check Traffic Routing"]
            ))
        }

        // 5. /etc/hosts sensitive domain hijack check
        if let hostsText = try? String(contentsOfFile: "/etc/hosts", encoding: .utf8) {
            let watchedDomains = ["apple.com", "icloud.com", "google.com", "tiktok.com", "facebook.com", "virustotal.com", "malwarebytes.com", "paypal.com", "github.com"]
            var hijacked: [String] = []
            for rawLine in hostsText.split(separator: "\n") {
                let line = rawLine.trimmingCharacters(in: .whitespaces)
                if line.isEmpty || line.hasPrefix("#") { continue }
                let cols = line.split(whereSeparator: { $0 == " " || $0 == "\t" })
                guard cols.count >= 2 else { continue }
                let ip = String(cols[0])
                for host in cols.dropFirst() {
                    let h = host.lowercased()
                    if watchedDomains.contains(where: { h == $0 || h.hasSuffix(".\($0)") }) {
                        hijacked.append("\(h) → \(ip)")
                    }
                }
            }
            if !hijacked.isEmpty {
                findings.append(SecurityAlert(
                    id: "net.hosts.hijack",
                    timestamp: Date(),
                    severity: .critical,
                    category: .sessionHijack,
                    title: "/etc/hosts Domain Redirect Detected",
                    subtitle: hijacked.prefix(2).joined(separator: " · "),
                    details: "/etc/hosts contains entries overriding sensitive security or account domains:\n\(hijacked.joined(separator: "\n"))",
                    targetPath: "/etc/hosts",
                    sha256: nil,
                    sourceApp: "/etc/hosts",
                    indicators: ["DNS / Hosts Hijack", "\(hijacked.count) Domain(s)"]
                ))
            }
        }

        return findings
    }

    private struct SMBGuestShare {
        let name: String
        let path: String
        let readOnly: Bool
    }

    private static func inspectSMBGuestShares() -> [SMBGuestShare] {
        let out = runTool("/usr/sbin/sharing", args: ["-l"], timeout: 2.0)
        guard !out.isEmpty else { return [] }
        var shares: [SMBGuestShare] = []
        var curName = ""
        var curPath = ""
        var curShared = false
        var curGuest = false
        var curReadOnly = true

        func flush() {
            if !curName.isEmpty && curShared && curGuest {
                shares.append(SMBGuestShare(name: curName, path: curPath, readOnly: curReadOnly))
            }
        }

        for line in out.split(separator: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("name:") {
                flush()
                curName = trimmed.replacingOccurrences(of: "name:", with: "").trimmingCharacters(in: .whitespaces)
                curPath = ""
                curShared = false
                curGuest = false
                curReadOnly = true
            } else if trimmed.hasPrefix("path:") {
                curPath = trimmed.replacingOccurrences(of: "path:", with: "").trimmingCharacters(in: .whitespaces)
            } else if trimmed.hasPrefix("shared:") {
                curShared = trimmed.hasSuffix("1")
            } else if trimmed.hasPrefix("guest access:") {
                curGuest = trimmed.hasSuffix("1")
            } else if trimmed.hasPrefix("read-only:") {
                curReadOnly = trimmed.hasSuffix("1")
            }
        }
        flush()
        return shares
    }

    private static func detectActiveSystemProxies() -> [String] {
        let out = runTool("/usr/sbin/scutil", args: ["--proxy"], timeout: 2.0)
        var active: [String] = []
        let keys: [(String, String)] = [
            ("HTTPEnable : 1", "HTTP Proxy"),
            ("HTTPSEnable : 1", "HTTPS Proxy"),
            ("SOCKSEnable : 1", "SOCKS Proxy"),
            ("ProxyAutoConfigEnable : 1", "PAC Auto-Proxy"),
        ]
        for (pattern, label) in keys where out.contains(pattern) {
            active.append(label)
        }
        return active
    }

    // MARK: - 10-Point macOS System Security Posture Audit (Zero-Root Native Checks)

    static func auditSystemPosture(level: SecurityProtectionLevel = .current) -> [SystemPostureItem] {
        var items: [SystemPostureItem] = []

        // 1. System Integrity Protection (SIP)
        let sipOut = runTool("/usr/bin/csrutil", args: ["status"], timeout: 2.0).lowercased()
        let sipOn = sipOut.contains("enabled")
        items.append(SystemPostureItem(
            id: "sip",
            title: "System Integrity Protection (SIP)",
            statusText: sipOn ? "Enabled" : "Disabled",
            detail: sipOn ? "Protects core macOS system files and kernel extensions" : "SIP is disabled — macOS core protections are weakened",
            severity: sipOn ? .safe : .critical,
            settingsURL: nil
        ))

        // 2. Gatekeeper
        let spctlOut = runTool("/usr/sbin/spctl", args: ["--status"], timeout: 2.0).lowercased()
        let gkOn = spctlOut.contains("assessments enabled")
        items.append(SystemPostureItem(
            id: "gatekeeper",
            title: "Apple Gatekeeper",
            statusText: gkOn ? "Enabled" : "Disabled",
            detail: gkOn ? "Verifies notarization & developer signatures before launching downloads" : "Gatekeeper assessments are disabled",
            severity: gkOn ? .safe : .critical,
            settingsURL: "x-apple.systempreferences:com.apple.preference.security?Privacy"
        ))

        // 3. FileVault Disk Encryption
        let fvOut = runTool("/usr/bin/fdesetup", args: ["status"], timeout: 2.0).lowercased()
        let fvOn = fvOut.contains("filevault is on")
        items.append(SystemPostureItem(
            id: "filevault",
            title: "FileVault Disk Encryption",
            statusText: fvOn ? "Encrypted" : "Off",
            detail: fvOn ? "Startup volume is encrypted at rest" : "Enable FileVault to protect files if your MacBook is lost or stolen",
            severity: fvOn ? .safe : .warning,
            settingsURL: "x-apple.systempreferences:com.apple.preference.security?FDE"
        ))

        // 4. macOS Application Firewall & Stealth Mode (strict in Very High!)
        let fwOut = runTool("/usr/libexec/ApplicationFirewall/socketfilterfw", args: ["--getglobalstate"], timeout: 2.0).lowercased()
        let stealthOut = runTool("/usr/libexec/ApplicationFirewall/socketfilterfw", args: ["--getstealthmode"], timeout: 2.0).lowercased()
        let fwOn = fwOut.contains("enabled")
        let stealthOn = stealthOut.contains("enabled") || stealthOut.contains("stealth mode is on")
        let fwSeverity: SecuritySeverity = {
            if !fwOn { return level == .veryHigh ? .critical : .warning }
            if level == .veryHigh && !stealthOn { return .warning }
            return .safe
        }()
        items.append(SystemPostureItem(
            id: "firewall",
            title: "macOS Firewall & Stealth Mode",
            statusText: fwOn ? (stealthOn ? "On + Stealth" : "On (No Stealth)") : "Disabled",
            detail: fwOn
                ? (stealthOn ? "Blocking unwanted incoming connections in Stealth Mode" : "Firewall is on — turn on Stealth Mode in Firewall Options for maximum protection")
                : "Turn on macOS Firewall to block unauthorized incoming network connections",
            severity: fwSeverity,
            settingsURL: "x-apple.systempreferences:com.apple.Network-Settings.extension"
        ))

        // 5. Apple XProtect Malware Definitions
        let xprotectPlist = "/Library/Apple/System/Library/CoreServices/XProtect.bundle/Contents/Info.plist"
        var xprotectVer = "Unavailable"
        if let dict = NSDictionary(contentsOfFile: xprotectPlist),
           let v = dict["CFBundleShortVersionString"] as? String {
            xprotectVer = "v\(v)"
        }
        items.append(SystemPostureItem(
            id: "xprotect",
            title: "Apple XProtect Signatures",
            statusText: xprotectVer,
            detail: xprotectVer != "Unavailable" ? "macOS built-in malware definition bundle active" : "Could not read XProtect bundle version",
            severity: xprotectVer != "Unavailable" ? .safe : .warning,
            settingsURL: "x-apple.systempreferences:com.apple.Software-Update-Settings.extension"
        ))

        // 6. Remote Access Listeners (SSH 22 / VNC 5900 / ARD 3283)
        let netOut = runTool("/usr/sbin/netstat", args: ["-an", "-p", "tcp"], timeout: 2.5)
        var openRemoteServices: [String] = []
        var openDebugPort: String?
        for line in netOut.split(separator: "\n") where line.contains("LISTEN") {
            let cols = line.split(whereSeparator: { $0 == " " || $0 == "\t" })
            guard cols.count >= 4 else { continue }
            let local = String(cols[3])
            if local.hasSuffix(".22") && !openRemoteServices.contains("SSH") { openRemoteServices.append("SSH") }
            if local.hasSuffix(".5900") && !openRemoteServices.contains("Screen Sharing") { openRemoteServices.append("Screen Sharing") }
            if local.hasSuffix(".3283") && !openRemoteServices.contains("Remote Desktop") { openRemoteServices.append("Remote Desktop") }
            if local.hasSuffix(".9222") { openDebugPort = "9222" }
            else if local.hasSuffix(".9223") && openDebugPort == nil { openDebugPort = "9223" }
        }
        let exposed = !openRemoteServices.isEmpty
        items.append(SystemPostureItem(
            id: "remote_listeners",
            title: "Remote Access Ports (SSH / VNC)",
            statusText: exposed ? "Open: \(openRemoteServices.joined(separator: ", "))" : "Closed",
            detail: exposed
                ? "Remote access port is listening — turn off in Sharing if you don't need remote login"
                : "No SSH, Screen Sharing (VNC), or Remote Desktop listeners detected",
            severity: exposed ? .warning : .safe,
            settingsURL: "x-apple.systempreferences:com.apple.Sharing-Settings.extension"
        ))

        // 7. Browser Remote Debugging Port Guard (CDP 9222 / 9223)
        items.append(SystemPostureItem(
            id: "browser_debug_port",
            title: "Browser Debug Port (Cookie Guard)",
            statusText: openDebugPort.map { "Port :\($0) Open" } ?? "Closed",
            detail: openDebugPort != nil
                ? "Browser remote debugging is open — local processes can read logged-in cookies (close unless needed for DevTools/AI)"
                : "No Chrome/Chromium remote debugging ports (9222/9223) exposed",
            severity: openDebugPort != nil ? .warning : .safe,
            settingsURL: nil
        ))

        // 8. SMB Guest File Sharing
        let guestShares = inspectSMBGuestShares()
        items.append(SystemPostureItem(
            id: "smb_guest",
            title: "SMB Guest File Sharing",
            statusText: guestShares.isEmpty ? "Off" : "Guest On (\(guestShares.count))",
            detail: guestShares.isEmpty
                ? "No shared folders allow unauthenticated guest access"
                : "Guest access enabled on \(guestShares.map(\.name).joined(separator: ", ")) — turn off in File Sharing",
            severity: guestShares.isEmpty ? .safe : .warning,
            settingsURL: "x-apple.systempreferences:com.apple.Sharing-Settings.extension"
        ))

        // 9. Remote-Control / RAT Applications
        var installedRATs: [String] = []
        let appDirs = ["/Applications", FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications").path]
        for dir in appDirs {
            guard let names = try? FileManager.default.contentsOfDirectory(atPath: dir) else { continue }
            for name in names where name.lowercased().hasSuffix(".app") {
                let lower = name.lowercased()
                for tool in knownRemoteControlApps where lower.contains(tool.keyword) && !installedRATs.contains(tool.label) {
                    installedRATs.append(tool.label)
                }
            }
        }
        items.append(SystemPostureItem(
            id: "remote_apps",
            title: "Remote-Control Software",
            statusText: installedRATs.isEmpty ? "None" : installedRATs.joined(separator: ", "),
            detail: installedRATs.isEmpty
                ? "No third-party remote desktop tools (AnyDesk, TeamViewer, RustDesk) found"
                : "Installed: \(installedRATs.joined(separator: ", ")) — uninstall if you don't actively use remote access",
            severity: installedRATs.isEmpty ? .safe : .warning,
            settingsURL: nil
        ))

        // 10. Configuration Profiles (MDM) & System Proxy Guard
        let mdmOut = runTool("/usr/bin/profiles", args: ["status", "-type", "enrollment"], timeout: 2.0).lowercased()
        let mdmEnrolled = mdmOut.contains("mdm enrollment: yes")
        let activeProxies = detectActiveSystemProxies()
        let netRisk = mdmEnrolled || !activeProxies.isEmpty
        items.append(SystemPostureItem(
            id: "mdm_proxy",
            title: "MDM Profiles & System Proxy",
            statusText: netRisk ? (mdmEnrolled ? "MDM Active" : "Proxy Active") : "Clean",
            detail: netRisk
                ? "\(mdmEnrolled ? "MDM device profile enrolled. " : "")\(!activeProxies.isEmpty ? "Active proxy: \(activeProxies.joined(separator: ", "))." : "")"
                : "No unauthorized MDM enrollment or HTTP/SOCKS intercept proxies detected",
            severity: netRisk ? .warning : .safe,
            settingsURL: "x-apple.systempreferences:com.apple.Network-Settings.extension"
        ))

        return items
    }

    // MARK: - Pipe-Deadlock-Free Subprocess Helper (Never Blocks Main Thread)

    /// Drains stdout/stderr asynchronously on a background GCD queue so commands producing >64 KB
    /// (such as `sfltool dumpbtm` or large `ps` outputs) never block on the macOS pipe buffer.
    private static func runTool(_ executable: String, args: [String], timeout: TimeInterval) -> String {
        guard FileManager.default.isExecutableFile(atPath: executable) else { return "" }
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: executable)
        proc.arguments = args
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = pipe

        let readGroup = DispatchGroup()
        var collected = Data()
        let handle = pipe.fileHandleForReading

        do {
            try proc.run()
        } catch {
            return ""
        }

        readGroup.enter()
        DispatchQueue.global(qos: .utility).async {
            collected = handle.readDataToEndOfFile()
            readGroup.leave()
        }

        let deadline = Date().addingTimeInterval(timeout)
        while proc.isRunning && Date() < deadline {
            usleep(15_000)
        }
        if proc.isRunning {
            proc.terminate()
            usleep(50_000)
            if proc.isRunning {
                kill(proc.processIdentifier, SIGKILL)
            }
        }
        _ = readGroup.wait(timeout: .now() + 1.0)
        return String(data: collected, encoding: .utf8) ?? ""
    }
}
