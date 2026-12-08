import AppKit
import AVFoundation
import CoreGraphics
import Foundation
import IOKit
import LocalAuthentication
import Security
import VideoToolbox
import Vision

// MARK: - MacBook Face Security Models

enum FaceScanPhase: Equatable {
    case idle
    case scanning(statusText: String)
    case verified(detail: String, confidence: Int?)
    case notRecognized(detail: String, lockingMac: Bool)
    case multipleFaces(count: Int)
    case noFace
    case permissionNeeded
}

enum FaceScanReason: Equatable {
    case wakeUnlock
    case manual
    case unlockPrivacy
    case unlockShield

    var label: String {
        switch self {
        case .wakeUnlock:    return "Wake Unlock"
        case .manual:        return "Security Scan"
        case .unlockPrivacy: return "Shade Privacy"
        case .unlockShield:  return "Privacy Shield"
        }
    }
}

enum FaceMatchStrictness: String, CaseIterable, Identifiable {
    case relaxed
    case balanced
    case strict

    var id: String { rawValue }

    var title: String {
        switch self {
        case .relaxed:  return "Standard"
        case .balanced: return "High"
        case .strict:   return "Maximum"
        }
    }

    /// Distance threshold for VNFeaturePrintObservation comparison.
    /// Revision 2 (macOS 14+) uses cosine distance (0...2); Revision 1 (macOS 13) uses L2 (~0...40).
    func featureThreshold(isRevision2: Bool) -> Float {
        if isRevision2 {
            switch self {
            case .relaxed:  return 0.84
            case .balanced: return 0.70
            case .strict:   return 0.56
            }
        } else {
            switch self {
            case .relaxed:  return 20.5
            case .balanced: return 17.0
            case .strict:   return 13.8
            }
        }
    }

    /// Maximum allowed craniofacial geometry L2 error (scale-invariant normalized landmark ratios).
    var geometryThreshold: Float {
        switch self {
        case .relaxed:  return 0.34
        case .balanced: return 0.25
        case .strict:   return 0.19
        }
    }

    static func resolve(_ raw: String) -> FaceMatchStrictness {
        FaceMatchStrictness(rawValue: raw) ?? .balanced
    }
}

struct FaceSecurityEvent: Identifiable, Codable, Equatable {
    enum Outcome: String, Codable {
        case verified
        case touchID
        case denied
        case intruderLocked
        case shoulderAlert
        case awayLocked
    }

    let id: UUID
    let date: Date
    let outcome: Outcome
    let reason: String
    let detail: String

    init(outcome: Outcome, reason: String, detail: String) {
        self.id = UUID()
        self.date = Date()
        self.outcome = outcome
        self.reason = reason
        self.detail = detail
    }
}

// MARK: - 48 kHz Studio Security Chimes

enum FaceScanChimeKind {
    case verified
    case denied
    case warning
}

/// Delicate Apple Pay / Face ID-inspired 48 kHz stereo harmonic chimes with automatic audio sleep.
final class FaceScanSound {
    static let shared = FaceScanSound()
    private static let sampleRate: Double = 48_000

    private let queue = DispatchQueue(label: "com.kramaisland.facesound", qos: .userInitiated)
    private var engine = AVAudioEngine()
    private var player = AVAudioPlayerNode()
    private var engineReady = false
    private var buffers: [FaceScanChimeKind: AVAudioPCMBuffer] = [:]
    private var idleWork: DispatchWorkItem?
    private let pcmFormat = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 2)!

    private init() {
        buffers[.verified] = Self.makeVerifiedBuffer(format: pcmFormat)
        buffers[.denied] = Self.makeDeniedBuffer(format: pcmFormat)
        buffers[.warning] = Self.makeWarningBuffer(format: pcmFormat)
        NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            self?.queue.async { self?.rebuildGraph() }
        }
    }

    func play(_ kind: FaceScanChimeKind) {
        guard AppSettings.shared.faceScanSoundEnabled else { return }
        guard !VolumeController.shared.isMuted else { return }
        guard let buffer = buffers[kind] else { return }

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
            self.player.volume = 0.68
            self.player.scheduleBuffer(buffer, at: nil, options: .interrupts)
            if !self.player.isPlaying { self.player.play() }

            self.idleWork?.cancel()
            let w = DispatchWorkItem { [weak self] in
                guard let self, self.engine.isRunning else { return }
                self.engine.pause()
            }
            self.idleWork = w
            self.queue.asyncAfter(deadline: .now() + 2.0, execute: w)
        }
    }

    private func rebuildGraph() {
        idleWork?.cancel()
        idleWork = nil
        if engine.isRunning { engine.stop() }
        engine.reset()
        player = AVAudioPlayerNode()
        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: pcmFormat)
        engine.prepare()
        engineReady = true
    }

    private static func makeVerifiedBuffer(format: AVAudioFormat) -> AVAudioPCMBuffer? {
        // Silky crystalline Apple Pay / Face ID rising double-ping: F5 -> C6
        let dur = 0.62
        let count = Int(sampleRate * dur)
        var left = [Float](repeating: 0, count: count)
        var right = [Float](repeating: 0, count: count)
        let notes: [(f: Double, start: Double, decay: Double, amp: Double, pan: Double)] = [
            (698.46, 0.000, 0.16, 0.54, -0.14),
            (1046.50, 0.082, 0.28, 0.68, 0.14),
            (2093.00, 0.088, 0.14, 0.16, 0.08),
        ]
        for n in notes {
            let s0 = Int(n.start * sampleRate)
            let pAngle = (n.pan + 1) * 0.25 * .pi
            let gL = cos(pAngle), gR = sin(pAngle)
            for i in s0..<count {
                let dt = Double(i - s0) / sampleRate
                let atk = dt < 0.005 ? pow(0.5 - 0.5 * cos(.pi * dt / 0.005), 2) : 1.0
                let w = 2.0 * .pi * n.f * dt
                let v = (sin(w) * exp(-dt / n.decay) + 0.14 * sin(2 * w) * exp(-dt / (n.decay * 0.45))) * atk * n.amp
                left[i] += Float(v * gL)
                right[i] += Float(v * gR)
            }
        }
        return finishStereo(&left, &right, targetPeak: 0.62, format: format)
    }

    private static func makeDeniedBuffer(format: AVAudioFormat) -> AVAudioPCMBuffer? {
        // Firm muted security double-thud (~0.38 s)
        let dur = 0.38
        let count = Int(sampleRate * dur)
        var left = [Float](repeating: 0, count: count)
        var right = [Float](repeating: 0, count: count)
        let notes: [(f: Double, start: Double, decay: Double, amp: Double)] = [
            (220.0, 0.000, 0.065, 0.62),
            (164.8, 0.115, 0.095, 0.72),
        ]
        for n in notes {
            let s0 = Int(n.start * sampleRate)
            for i in s0..<count {
                let dt = Double(i - s0) / sampleRate
                let atk = dt < 0.004 ? pow(0.5 - 0.5 * cos(.pi * dt / 0.004), 2) : 1.0
                let w = 2.0 * .pi * n.f * dt
                let v = (sin(w) * exp(-dt / n.decay) + 0.16 * sin(2 * w) * exp(-dt / (n.decay * 0.5))) * atk * n.amp
                left[i] += Float(v)
                right[i] += Float(v)
            }
        }
        return finishStereo(&left, &right, targetPeak: 0.60, format: format)
    }

    private static func makeWarningBuffer(format: AVAudioFormat) -> AVAudioPCMBuffer? {
        // Subtle two-tone amber caution ping (~0.48 s)
        let dur = 0.48
        let count = Int(sampleRate * dur)
        var left = [Float](repeating: 0, count: count)
        var right = [Float](repeating: 0, count: count)
        let notes: [(f: Double, start: Double, decay: Double, amp: Double)] = [
            (523.25, 0.000, 0.10, 0.52),
            (466.16, 0.140, 0.16, 0.56),
        ]
        for n in notes {
            let s0 = Int(n.start * sampleRate)
            for i in s0..<count {
                let dt = Double(i - s0) / sampleRate
                let atk = dt < 0.005 ? pow(0.5 - 0.5 * cos(.pi * dt / 0.005), 2) : 1.0
                let w = 2.0 * .pi * n.f * dt
                let v = (sin(w) * exp(-dt / n.decay) + 0.12 * sin(2 * w) * exp(-dt / (n.decay * 0.5))) * atk * n.amp
                left[i] += Float(v)
                right[i] += Float(v)
            }
        }
        return finishStereo(&left, &right, targetPeak: 0.56, format: format)
    }

    private static func finishStereo(_ left: inout [Float], _ right: inout [Float], targetPeak: Float, format: AVAudioFormat) -> AVAudioPCMBuffer? {
        guard !left.isEmpty else { return nil }
        let mL = left.reduce(0, +) / Float(left.count)
        let mR = right.reduce(0, +) / Float(right.count)
        var peak: Float = 0
        for i in left.indices {
            left[i] -= mL; right[i] -= mR
            peak = max(peak, max(abs(left[i]), abs(right[i])))
        }
        if peak > 0.0001 {
            let g = targetPeak / peak
            for i in left.indices { left[i] *= g; right[i] *= g }
        }
        let fIn = min(left.count / 8, Int(sampleRate * 0.0015))
        for j in 0..<fIn {
            let w = Float(0.5 * (1.0 - cos(.pi * Double(j) / Double(max(1, fIn - 1)))))
            left[j] *= w; right[j] *= w
        }
        left[0] = 0; right[0] = 0
        let fOut = min(left.count / 4, Int(sampleRate * 0.018))
        let start = left.count - fOut
        for j in 0..<fOut {
            let w = Float(0.5 * (1.0 + cos(.pi * Double(j) / Double(max(1, fOut - 1)))))
            left[start + j] *= w; right[start + j] *= w
        }
        left[left.count - 1] = 0; right[right.count - 1] = 0

        let count = AVAudioFrameCount(left.count)
        guard let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: count),
              let ch = buf.floatChannelData, format.channelCount >= 2 else { return nil }
        buf.frameLength = count
        left.withUnsafeBufferPointer { if let p = $0.baseAddress { ch[0].update(from: p, count: left.count) } }
        right.withUnsafeBufferPointer { if let p = $0.baseAddress { ch[1].update(from: p, count: right.count) } }
        return buf
    }
}

// MARK: - Keychain-Encrypted Biometric Profile (Zero Photos Saved)

@objc(KramaStoredFaceProfile)
private final class StoredFaceProfile: NSObject, NSSecureCoding {
    static var supportsSecureCoding: Bool { true }

    let revision: Int
    let observations: [VNFeaturePrintObservation]
    let geometryVectors: [[NSNumber]]
    let enrolledAt: Date

    init(revision: Int, observations: [VNFeaturePrintObservation], geometryVectors: [[Float]], enrolledAt: Date = Date()) {
        self.revision = revision
        self.observations = observations
        self.geometryVectors = geometryVectors.map { $0.map { NSNumber(value: $0) } }
        self.enrolledAt = enrolledAt
    }

    required init?(coder: NSCoder) {
        self.revision = coder.decodeInteger(forKey: "revision")
        let obsClasses: [AnyClass] = [NSArray.self, VNFeaturePrintObservation.self]
        guard let obs = coder.decodeObject(of: obsClasses, forKey: "observations") as? [VNFeaturePrintObservation],
              !obs.isEmpty else { return nil }
        self.observations = obs
        let geoClasses: [AnyClass] = [NSArray.self, NSNumber.self]
        self.geometryVectors = (coder.decodeObject(of: geoClasses, forKey: "geometryVectors") as? [[NSNumber]]) ?? []
        self.enrolledAt = (coder.decodeObject(of: NSDate.self, forKey: "enrolledAt") as Date?) ?? Date()
    }

    func encode(with coder: NSCoder) {
        coder.encode(revision, forKey: "revision")
        coder.encode(observations, forKey: "observations")
        coder.encode(geometryVectors, forKey: "geometryVectors")
        coder.encode(enrolledAt as NSDate, forKey: "enrolledAt")
    }

    var floatGeometryVectors: [[Float]] {
        geometryVectors.map { $0.map(\.floatValue) }
    }
}

private enum FaceKeychainStore {
    private static let service = "com.kramaisland.facescan.biometrics"
    private static let account = "primary-owner"

    static func save(_ data: Data) -> Bool {
        let baseQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(baseQuery as CFDictionary)
        var add = baseQuery
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        add[kSecAttrLabel as String] = "KramaIsland Face Scan Biometrics"
        let status = SecItemAdd(add as CFDictionary, nil)
        return status == errSecSuccess
    }

    static func load() -> Data? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess else { return nil }
        return result as? Data
    }

    static func delete() {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(query as CFDictionary)
    }
}

// MARK: - MacBook Biometric Security Engine

/// Enterprise-grade on-device MacBook Face Security engine:
/// - Keychain-encrypted 7-angle Apple Vision feature prints + craniofacial landmark geometry
/// - Live anti-spoof liveness check (micro-parallax, head-pose variance, eye aspect ratio)
/// - Automatic MacBook wake/unlock security scan + optional Intruder Auto-Lock
/// - Multi-face shoulder-surfer warning
/// - Full-screen MacBook Privacy Shield overlay + Touch ID / Password (`LocalAuthentication`) fallback
/// - Optional Away Auto-Lock (Presence Guard) that only pulses the camera after 15 s of idle
final class FaceScanEngine: NSObject, ObservableObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    static let shared = FaceScanEngine()

    // Live UI state
    @Published private(set) var phase: FaceScanPhase = .idle
    @Published private(set) var phaseStartedAt = Date()
    @Published private(set) var scanStartedAt = Date()
    @Published private(set) var scanProgress: Double = 0       // 0...1 calibration dial fill
    @Published private(set) var faceOffset: CGSize = .zero     // live normalized look offset (-1...1)
    @Published private(set) var faceDetectedInFrame = false
    @Published private(set) var livenessPassed = false
    @Published private(set) var showTouchIDFallback = false
    @Published private(set) var scanAttempt: Int = 1
    static let maxScanAttempts = 3

    // Enrollment state
    @Published private(set) var isEnrolled = false
    @Published private(set) var storedInKeychain = false
    @Published private(set) var enrolledDate: Date?
    @Published private(set) var enrolledSampleCount = 0
    @Published private(set) var isEnrolling = false
    @Published private(set) var enrollProgress: Double = 0
    @Published private(set) var enrollStatusText = ""
    @Published private(set) var enrollFaceLocked = false
    @Published private(set) var enrollCenterCaptured = false
    @Published private(set) var enrollFaceBox: CGRect? = nil      // normalized [0..1] in mirrored 1:1 preview
    @Published private(set) var enrollHeadVector: CGPoint = .zero // live smoothed (-1...1, -1...1) head direction
    @Published private(set) var enrollCompletedSectors: [Bool] = Array(repeating: false, count: 8)
    @Published private(set) var enrollActiveSector: Int? = nil
    @Published private(set) var enrollSuggestedSector: Int? = nil
    @Published private(set) var cameraPermissionDenied = false
    @Published private(set) var activeCameraName = ""
    @Published private(set) var enrollPreviewSession: AVCaptureSession?
    @Published private(set) var isAuthenticatingPassword = false
    @Published private(set) var passwordAuthNotice = ""

    var ownerDisplayName: String {
        let full = NSFullUserName().trimmingCharacters(in: .whitespacesAndNewlines)
        if !full.isEmpty { return full }
        let user = NSUserName().trimmingCharacters(in: .whitespacesAndNewlines)
        return user.isEmpty ? "MacBook Owner" : user
    }

    // Privacy & Security state
    @Published private(set) var isPrivacyUnlocked = false
    @Published private(set) var isShieldActive = false
    @Published private(set) var awayCountdownSeconds: Int? = nil
    @Published private(set) var auditLog: [FaceSecurityEvent] = []

    var onScanStateChanged: ((Bool) -> Void)?

    private enum CaptureMode {
        case none
        case scan(reason: FaceScanReason)
        case enroll
        case presenceCheck
        case shieldWatch
    }

    private let captureQueue = DispatchQueue(label: "com.kramaisland.facescan.capture", qos: .userInteractive)
    private let biometricQueue = DispatchQueue(label: "com.kramaisland.facescan.biometric", qos: .userInitiated)
    private let sessionLock = NSLock()
    private var sessionGeneration: UInt64 = 0
    private var enrollRunID: UInt64 = 0
    private var session: AVCaptureSession?
    private var captureMode: CaptureMode = .none
    private var activeReason: FaceScanReason = .manual
    private var lastFrameAnalyzedAt: CFTimeInterval = 0

    private func bumpSessionGeneration() -> UInt64 {
        sessionLock.lock()
        sessionGeneration &+= 1
        let g = sessionGeneration
        sessionLock.unlock()
        return g
    }

    private func currentSessionGeneration() -> UInt64 {
        sessionLock.lock()
        let g = sessionGeneration
        sessionLock.unlock()
        return g
    }

    private func bumpEnrollRunID() -> UInt64 {
        sessionLock.lock()
        enrollRunID &+= 1
        let id = enrollRunID
        sessionLock.unlock()
        return id
    }

    private func currentEnrollRunID() -> UInt64 {
        sessionLock.lock()
        let id = enrollRunID
        sessionLock.unlock()
        return id
    }

    // Biometric profile & encoding accumulators (accessed on biometricQueue)
    private var enrolledProfile: StoredFaceProfile?
    private var enrollCaptures: [VNFeaturePrintObservation] = []
    private var enrollGeometries: [[Float]] = []
    private var enrollRevision: Int = 1
    private var enrollFinalizing = false

    // Live 30fps head-pose enrollment state (accessed on captureQueue)
    private var enrollSectorsDone: [Bool] = Array(repeating: false, count: 8)
    private var enrollCenterDone = false
    private var enrollCenterFrames = 0
    private var enrollBaselineYaw: Double = 0
    private var enrollBaselinePitch: Double = 0
    private var enrollBaselineMidY: CGFloat = 0.5
    private var enrollSmoothedX: CGFloat = 0
    private var enrollSmoothedY: CGFloat = 0
    private var lastSectorCaptureAt: CFTimeInterval = 0
    private var activeEnrollRunID: UInt64 = 0

    // Live scan state (accessed on captureQueue / biometricQueue)
    private var scanVerifyInFlight = false
    private var scanWarmupUntil: CFTimeInterval = 0
    private var mismatchCount = 0
    private var matchStreak = 0
    private var liveSampleBoxes: [CGRect] = []
    private var liveYaws: [Double] = []
    private var livePitches: [Double] = []
    private var activeTimeoutWork: DispatchWorkItem?
    private var retryScanWork: DispatchWorkItem?
    private var cameraWakeRetryWork: DispatchWorkItem?
    private var cameraWakeRetriesRemaining: Int = 0
    private var touchIDRevealWork: DispatchWorkItem?
    private var dismissWork: DispatchWorkItem?

    // Wake / sleep / lid-open / unlock, Shield Auto-Return & Away Guard timers
    private var willSleepObserver: NSObjectProtocol?
    private var screensSleepObserver: NSObjectProtocol?
    private var wakeObserver: NSObjectProtocol?
    private var screensWakeObserver: NSObjectProtocol?
    private var sessionActiveObserver: NSObjectProtocol?
    private var screenParamsObserver: NSObjectProtocol?
    private var cameraInterruptedObserver: NSObjectProtocol?
    private var unlockObserver: NSObjectProtocol?
    private var lockObserver: NSObjectProtocol?
    private var lidNotifyPort: IONotificationPortRef?
    private var lidInterestObject: io_object_t = IO_OBJECT_NULL
    private var lastObservedLidClosed = false
    private var pendingWakeScan = false
    private var shieldArmedForSleep = false
    private var lastSleepOrLidClosedAt: CFTimeInterval = 0
    private var lastWakeSignalAt: CFTimeInterval = 0
    private var wakeSettleWork: DispatchWorkItem?
    private var lockReleasePollTimer: Timer?
    private var lockReleasePollStartedAt: CFTimeInterval = 0
    private var lastAutoScanAt: CFTimeInterval = 0
    private var lastWakeScanStartedAt: CFTimeInterval = 0
    private var awayPollTimer: Timer?
    private var awayLastPresenceAt: CFTimeInterval?
    private var awayMissingSince: CFTimeInterval?
    private var awayLastProbeAt: CFTimeInterval = 0
    private var awayProbeInFlight = false
    private var isScreenLocked = false
    private var awayCountdownTimer: Timer?
    private var awayGlobalMonitor: Any?
    private var awayLocalMonitor: Any?
    private var shieldWatchTimer: Timer?
    private var shieldGlobalInputMonitor: Any?
    private var shieldLocalInputMonitor: Any?
    private var shieldActivatedAt: CFTimeInterval = 0
    private var lastShieldScanEndedAt: CFTimeInterval = 0
    private var shieldLastProbeAt: CFTimeInterval = 0
    private var shieldProbeInFlight = false

    private static let enrollSectorCount = 8
    /// Sector directions clockwise starting from top (0 = Up, 2 = Right, 4 = Down, 6 = Left).
    private static let enrollSectorHints = [
        "Tilt your head slightly up",
        "Look slightly up-right",
        "Turn your head slightly right",
        "Look slightly down-right",
        "Nod your head slightly down",
        "Look slightly down-left",
        "Turn your head slightly left",
        "Look slightly up-left",
    ]
    private static let auditDefaultsKey = "faceScanAuditLogJSON"

    private static var legacyStorageURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("KramaIsland/faceprint.bin")
    }

    private override init() {
        super.init()
        loadAuditLog()
        loadProfile()
    }

    // MARK: - Kernel Lock, Display & Lid Hardware Ground Truth

    /// Queries WindowServer's live session dictionary directly so `isScreenLocked` can never drift
    /// out of sync if macOS drops or reorders distributed lock/unlock notifications during deep sleep.
    private static func isSystemScreenLockedNow() -> Bool {
        guard let dict = CGSessionCopyCurrentDictionary() as? [String: Any] else { return false }
        if let locked = dict["CGSSessionScreenIsLocked"] as? Bool { return locked }
        if let lockedNum = dict["CGSSessionScreenIsLocked"] as? NSNumber { return lockedNum.boolValue }
        if let onConsole = dict["kCGSSessionOnConsoleKey"] as? Bool, !onConsole { return true }
        return false
    }

    /// Reads the MacBook's physical lid sensor (`AppleClamshellState`) directly from `IOPMrootDomain`.
    private static func isLidClosedNow() -> Bool {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
        guard service != IO_OBJECT_NULL else { return false }
        defer { IOObjectRelease(service) }
        guard let prop = IORegistryEntryCreateCFProperty(
            service,
            "AppleClamshellState" as CFString,
            kCFAllocatorDefault,
            0
        )?.takeRetainedValue() else {
            return false
        }
        return (prop as? Bool) ?? ((prop as? NSNumber)?.boolValue ?? false)
    }

    /// True when every connected display is currently powered off / asleep (e.g. during DarkWake / Power Nap).
    private static func areAllDisplaysAsleepNow() -> Bool {
        let screens = NSScreen.screens
        guard !screens.isEmpty else { return true }
        return screens.allSatisfy { CGDisplayIsAsleep($0.displayID) != 0 }
    }

    // MARK: - Lifecycle & System Sleep / Lid / Wake / Unlock Hooks

    func startObservers() {
        isScreenLocked = Self.isSystemScreenLockedNow()
        lastObservedLidClosed = Self.isLidClosedNow()

        let wsCenter = NSWorkspace.shared.notificationCenter
        if willSleepObserver == nil {
            willSleepObserver = wsCenter.addObserver(
                forName: NSWorkspace.willSleepNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                self?.handleSleepOrLidClose(source: .systemSleep)
            }
        }
        if screensSleepObserver == nil {
            screensSleepObserver = wsCenter.addObserver(
                forName: NSWorkspace.screensDidSleepNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                self?.handleSleepOrLidClose(source: .displaySleep)
            }
        }
        if wakeObserver == nil {
            wakeObserver = wsCenter.addObserver(
                forName: NSWorkspace.didWakeNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                self?.handleWakeOrLidOpen(source: .systemWake)
            }
        }
        if screensWakeObserver == nil {
            screensWakeObserver = wsCenter.addObserver(
                forName: NSWorkspace.screensDidWakeNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                self?.handleWakeOrLidOpen(source: .displayWake)
            }
        }
        if sessionActiveObserver == nil {
            sessionActiveObserver = wsCenter.addObserver(
                forName: NSWorkspace.sessionDidBecomeActiveNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                self?.handleScreenUnlocked()
            }
        }
        if screenParamsObserver == nil {
            screenParamsObserver = NotificationCenter.default.addObserver(
                forName: NSApplication.didChangeScreenParametersNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                guard let self else { return }
                self.checkLidStateTransition()
                // Keep Privacy Shield windows fitted to newly woken / reconfigured displays.
                if self.isShieldActive && !Self.isSystemScreenLockedNow() && !NSScreen.screens.isEmpty {
                    FacePrivacyShieldController.shared.show(engine: self)
                }
            }
        }
        if cameraInterruptedObserver == nil {
            cameraInterruptedObserver = NotificationCenter.default.addObserver(
                forName: AVCaptureSession.wasInterruptedNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                self?.handleCameraSessionInterrupted()
            }
        }
        if unlockObserver == nil {
            unlockObserver = DistributedNotificationCenter.default().addObserver(
                forName: Notification.Name("com.apple.screenIsUnlocked"),
                object: nil,
                queue: .main
            ) { [weak self] _ in
                self?.handleScreenUnlocked()
            }
        }
        if lockObserver == nil {
            lockObserver = DistributedNotificationCenter.default().addObserver(
                forName: Notification.Name("com.apple.screenIsLocked"),
                object: nil,
                queue: .main
            ) { [weak self] _ in
                self?.handleScreenLocked()
            }
        }

        installLidHardwareObserver()
        syncAwayGuard()
    }

    private func installLidHardwareObserver() {
        guard lidNotifyPort == nil else { return }
        let rootDomain = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
        guard rootDomain != IO_OBJECT_NULL else { return }
        defer { IOObjectRelease(rootDomain) }

        guard let port = IONotificationPortCreate(kIOMainPortDefault) else { return }
        let runLoopSource = IONotificationPortGetRunLoopSource(port).takeUnretainedValue()
        CFRunLoopAddSource(CFRunLoopGetMain(), runLoopSource, .commonModes)

        let callback: IOServiceInterestCallback = { refcon, _, _, _ in
            guard let refcon else { return }
            let engine = Unmanaged<FaceScanEngine>.fromOpaque(refcon).takeUnretainedValue()
            DispatchQueue.main.async {
                engine.checkLidStateTransition()
            }
        }

        var interest: io_object_t = IO_OBJECT_NULL
        let kr = IOServiceAddInterestNotification(
            port,
            rootDomain,
            kIOGeneralInterest,
            callback,
            Unmanaged.passUnretained(self).toOpaque(),
            &interest
        )
        if kr == KERN_SUCCESS {
            lidNotifyPort = port
            lidInterestObject = interest
        } else {
            IONotificationPortDestroy(port)
        }
    }

    private func checkLidStateTransition() {
        let closed = Self.isLidClosedNow()
        guard closed != lastObservedLidClosed else { return }
        lastObservedLidClosed = closed
        if closed {
            handleSleepOrLidClose(source: .lidClosed)
        } else {
            handleWakeOrLidOpen(source: .lidOpen)
        }
    }

    private enum SleepCloseSource {
        case systemSleep
        case displaySleep
        case lidClosed
    }

    private enum WakeOpenSource {
        case systemWake
        case displayWake
        case lidOpen

        var settleDelay: TimeInterval {
            switch self {
            case .displayWake: return 0.45
            case .systemWake:  return 0.85
            case .lidOpen:     return 0.90
            }
        }
    }

    func syncAwayGuard() {
        awayPollTimer?.invalidate()
        awayPollTimer = nil
        cancelAwayCountdown()
        awayMissingSince = nil
        awayLastPresenceAt = CACurrentMediaTime()
        awayLastProbeAt = 0
        awayProbeInFlight = false

        let s = AppSettings.shared
        guard s.faceScanEnabled, s.faceScanAwayAutoLock else { return }
        let timer = Timer(timeInterval: 2.0, repeats: true) { [weak self] _ in
            self?.evaluateAwayGuardTick()
        }
        RunLoop.main.add(timer, forMode: .common)
        awayPollTimer = timer
    }

    private func handleScreenLocked() {
        isScreenLocked = true
        wakeSettleWork?.cancel()
        wakeSettleWork = nil
        cancelScan(immediate: true)
        cancelAwayCountdown()
        // If macOS's native Lock Screen took over, dismiss KramaIsland's overlay so the user
        // is never double-locked after unlocking macOS with Touch ID / password, while arming
        // `pendingWakeScan` so Face Scan runs immediately once macOS unlocks.
        let s = AppSettings.shared
        if s.faceScanEnabled && (s.faceScanOnWake || s.faceScanShieldOnSleep) {
            pendingWakeScan = true
        }
        if isShieldActive {
            dismissPrivacyShield()
        }
        awayMissingSince = nil
        awayLastPresenceAt = nil
        awayProbeInFlight = false
        if s.faceScanPrivacyLock {
            isPrivacyUnlocked = false
        }
    }

    private func handleScreenUnlocked() {
        guard !Self.isSystemScreenLockedNow() else { return }
        stopLockReleaseWatcher()
        isScreenLocked = false
        let now = CACurrentMediaTime()
        awayLastPresenceAt = now
        awayMissingSince = nil

        let s = AppSettings.shared
        // On modern macOS, turning off the display or closing the lid fires `screenIsLocked`
        // immediately even when macOS's Lock Screen password delay hasn't elapsed yet; on wake,
        // WindowServer auto-fires `screenIsUnlocked` within ~1 s without asking for a password.
        // Restore KramaIsland's full-screen Privacy Shield + Dynamic Island Face Scan in that case
        // so sleep / lid-open always gets a seamless hands-free Face ID unlock experience.
        let wokeWithoutPasswordPrompt = shieldArmedForSleep
            && lastWakeSignalAt > 0
            && (now - lastWakeSignalAt) < 1.25

        if s.faceScanEnabled && s.faceScanShieldOnSleep && wokeWithoutPasswordPrompt {
            shieldArmedForSleep = false
            pendingWakeScan = false
            if phase == .idle && (now - lastWakeScanStartedAt) > 2.2 {
                lastWakeScanStartedAt = now
                if !isShieldActive {
                    activatePrivacyShield(autoScan: true, enableAutoReturn: true)
                } else {
                    shieldActivatedAt = now
                    if !NSScreen.screens.isEmpty {
                        FacePrivacyShieldController.shared.show(engine: self)
                    }
                    startShieldAutoReturnWatchers()
                    startScan(reason: .unlockShield)
                }
            }
            return
        }

        shieldArmedForSleep = false
        let shouldScan = pendingWakeScan || s.faceScanOnWake
        pendingWakeScan = false
        guard shouldScan else { return }
        handleSystemUnlockScan(delay: 0.45)
    }

    private func handleSleepOrLidClose(source: SleepCloseSource) {
        let s = AppSettings.shared
        wakeSettleWork?.cancel()
        wakeSettleWork = nil
        cancelScan(immediate: true)
        if isEnrolling { cancelEnrollment() }
        cancelAwayCountdown()
        stopShieldAutoReturnWatchers()

        isScreenLocked = Self.isSystemScreenLockedNow()
        lastSleepOrLidClosedAt = CACurrentMediaTime()
        guard s.faceScanEnabled else { return }
        if s.faceScanShieldOnSleep || s.faceScanOnWake {
            pendingWakeScan = true
        }
        if s.faceScanShieldOnSleep {
            shieldArmedForSleep = true
        }
        if s.faceScanPrivacyLock {
            isPrivacyUnlocked = false
        }

        // Raise the frosted Privacy Shield ahead of sleep / lid close when macOS hasn't locked
        // the screen itself (skip lid-close pre-shield only when an external monitor stays active
        // for clamshell desk mode). Camera remains completely off while asleep.
        let allowPreShield = (source != .lidClosed || NSScreen.screens.count <= 1)
        if s.faceScanShieldOnSleep && !isScreenLocked && allowPreShield {
            if !isShieldActive {
                activatePrivacyShield(autoScan: false, enableAutoReturn: false)
            }
        }
    }

    private func handleWakeOrLidOpen(source: WakeOpenSource) {
        let s = AppSettings.shared
        guard s.faceScanEnabled else { return }

        // Reconcile ground-truth lock, lid, and display sleep state directly with macOS.
        let lockedNow = Self.isSystemScreenLockedNow()
        isScreenLocked = lockedNow
        let lidClosedNow = Self.isLidClosedNow()
        lastObservedLidClosed = lidClosedNow

        // Ignore silent DarkWake / Power Nap wakes while the lid is closed and all displays are off.
        if lidClosedNow && Self.areAllDisplaysAsleepNow() {
            if s.faceScanShieldOnSleep || s.faceScanOnWake {
                pendingWakeScan = true
            }
            if s.faceScanShieldOnSleep {
                shieldArmedForSleep = true
            }
            return
        }

        lastWakeSignalAt = CACurrentMediaTime()
        if s.faceScanShieldOnSleep || s.faceScanOnWake {
            pendingWakeScan = true
        }
        if s.faceScanShieldOnSleep {
            shieldArmedForSleep = true
        }

        // If macOS's native Lock Screen / wake curtain is currently active, stay out of its way
        // and watch for unlock (both via notifications AND kernel session polling).
        if lockedNow {
            if isShieldActive {
                dismissPrivacyShield()
            }
            startLockReleaseWatcher()
            return
        }

        stopLockReleaseWatcher()

        // If the lid is physically closed (clamshell desk mode with an external monitor) and there is
        // no external camera, wait until the lid actually opens before starting Face Scan.
        if lidClosedNow && !hasExternalCameraAvailable() {
            return
        }

        // Shield all awake displays immediately with zero unprotected desktop flash.
        if s.faceScanShieldOnSleep {
            shieldArmedForSleep = false
            if !isShieldActive {
                activatePrivacyShield(autoScan: false, enableAutoReturn: true)
            } else {
                shieldActivatedAt = CACurrentMediaTime()
                if !NSScreen.screens.isEmpty {
                    FacePrivacyShieldController.shared.show(engine: self)
                }
                startShieldAutoReturnWatchers()
            }
        }

        // Coalesce didWake + screensDidWake + lidOpen cleanly without dropping later wake signals.
        wakeSettleWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.runSettledWakeScan()
        }
        wakeSettleWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + source.settleDelay, execute: work)
    }

    private func runSettledWakeScan() {
        wakeSettleWork = nil
        let s = AppSettings.shared
        guard s.faceScanEnabled else { return }

        let lockedNow = Self.isSystemScreenLockedNow()
        isScreenLocked = lockedNow
        if lockedNow {
            if isShieldActive { dismissPrivacyShield() }
            pendingWakeScan = true
            startLockReleaseWatcher()
            return
        }

        if Self.areAllDisplaysAsleepNow() {
            return
        }
        if Self.isLidClosedNow() && !hasExternalCameraAvailable() {
            return
        }

        // Avoid restarting a scan that is already actively scanning or just started seconds ago.
        if phase != .idle {
            pendingWakeScan = false
            return
        }
        let now = CACurrentMediaTime()
        guard (now - lastWakeScanStartedAt) > 2.2 else {
            pendingWakeScan = false
            return
        }

        if isShieldActive || s.faceScanShieldOnSleep {
            pendingWakeScan = false
            lastWakeScanStartedAt = now
            if !isShieldActive {
                activatePrivacyShield(autoScan: true, enableAutoReturn: true)
            } else {
                shieldActivatedAt = now
                if !NSScreen.screens.isEmpty {
                    FacePrivacyShieldController.shared.show(engine: self)
                }
                startShieldAutoReturnWatchers()
                startScan(reason: .unlockShield)
            }
        } else if s.faceScanOnWake {
            pendingWakeScan = false
            lastWakeScanStartedAt = now
            startScan(reason: .wakeUnlock)
        }
    }

    private func startLockReleaseWatcher() {
        stopLockReleaseWatcher()
        lockReleasePollStartedAt = CACurrentMediaTime()
        let timer = Timer(timeInterval: 0.35, repeats: true) { [weak self] _ in
            guard let self else { return }
            if (CACurrentMediaTime() - self.lockReleasePollStartedAt) > 180.0 {
                self.stopLockReleaseWatcher()
                return
            }
            if !Self.isSystemScreenLockedNow() {
                self.handleScreenUnlocked()
            }
        }
        timer.tolerance = 0.1
        RunLoop.main.add(timer, forMode: .common)
        lockReleasePollTimer = timer
    }

    private func stopLockReleaseWatcher() {
        lockReleasePollTimer?.invalidate()
        lockReleasePollTimer = nil
    }

    private func hasExternalCameraAvailable() -> Bool {
        let types: [AVCaptureDevice.DeviceType]
        if #available(macOS 14.0, *) {
            types = [.external]
        } else {
            types = [.externalUnknown]
        }
        return !AVCaptureDevice.DiscoverySession(deviceTypes: types, mediaType: .video, position: .unspecified).devices.isEmpty
    }

    private func handleCameraSessionInterrupted() {
        guard case .scanning = phase, cameraWakeRetriesRemaining > 0 else { return }
        let reason = activeReason
        cameraWakeRetriesRemaining -= 1
        phase = .scanning(statusText: "Waking Camera…")
        cameraWakeRetryWork?.cancel()
        let retry = DispatchWorkItem { [weak self] in
            guard let self, !self.isEnrolling, !Self.isSystemScreenLockedNow() else { return }
            self.beginCameraScan(reason: reason, resetWakeRetries: false)
        }
        cameraWakeRetryWork = retry
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.70, execute: retry)
    }

    private func handleSystemUnlockScan(delay: TimeInterval) {
        let s = AppSettings.shared
        guard s.faceScanEnabled, s.faceScanOnWake else { return }
        let now = CACurrentMediaTime()
        guard (now - lastAutoScanAt) > 2.5 else { return }
        lastAutoScanAt = now

        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self else { return }
            let lockedNow = Self.isSystemScreenLockedNow()
            self.isScreenLocked = lockedNow
            guard AppSettings.shared.faceScanEnabled, AppSettings.shared.faceScanOnWake, !lockedNow else { return }
            guard !Self.areAllDisplaysAsleepNow() else { return }
            guard self.phase == .idle else { return }
            self.lastWakeScanStartedAt = CACurrentMediaTime()
            if self.isShieldActive {
                self.startScan(reason: .unlockShield)
            } else {
                self.startScan(reason: .wakeUnlock)
            }
        }
    }

    // MARK: - Public Scan, Privacy Shield & Touch ID API

    func activatePrivacyShield(autoScan: Bool = true, enableAutoReturn: Bool = true) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.isPrivacyUnlocked = false
            self.isShieldActive = true
            self.shieldActivatedAt = CACurrentMediaTime()
            self.lastShieldScanEndedAt = 0
            FacePrivacyShieldController.shared.show(engine: self)
            if enableAutoReturn {
                self.startShieldAutoReturnWatchers()
            } else {
                self.stopShieldAutoReturnWatchers()
            }
            if autoScan {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) { [weak self] in
                    guard let self, self.isShieldActive, !self.isScreenLocked else { return }
                    self.startScan(reason: .unlockShield)
                }
            }
        }
    }

    func dismissPrivacyShield() {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.stopShieldAutoReturnWatchers()
            self.isShieldActive = false
            self.awayLastPresenceAt = CACurrentMediaTime()
            self.awayMissingSince = nil
            FacePrivacyShieldController.shared.hide()
        }
    }

    /// Watches for either user input (key/click) or hands-free face return while Privacy Shield is active,
    /// seamlessly launching Face Scan so returning to your MacBook unlocks automatically without a password.
    private func startShieldAutoReturnWatchers() {
        stopShieldAutoReturnWatchers()
        shieldLastProbeAt = CACurrentMediaTime()
        shieldProbeInFlight = false

        let wakeOnInput: () -> Void = { [weak self] in
            DispatchQueue.main.async {
                guard let self, self.isShieldActive, !self.isScreenLocked, self.phase == .idle else { return }
                guard (CACurrentMediaTime() - self.shieldActivatedAt) > 1.0 else { return }
                self.startScan(reason: .unlockShield)
            }
        }
        shieldGlobalInputMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .rightMouseDown]) { _ in
            wakeOnInput()
        }
        shieldLocalInputMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { event in
            wakeOnInput()
            return event
        }

        let timer = Timer(timeInterval: 2.0, repeats: true) { [weak self] _ in
            self?.evaluateShieldReturnTick()
        }
        RunLoop.main.add(timer, forMode: .common)
        shieldWatchTimer = timer
    }

    private func stopShieldAutoReturnWatchers() {
        shieldWatchTimer?.invalidate()
        shieldWatchTimer = nil
        if let m = shieldGlobalInputMonitor { NSEvent.removeMonitor(m); shieldGlobalInputMonitor = nil }
        if let m = shieldLocalInputMonitor { NSEvent.removeMonitor(m); shieldLocalInputMonitor = nil }
        shieldProbeInFlight = false
    }

    private func evaluateShieldReturnTick() {
        guard isShieldActive, !isScreenLocked, phase == .idle, !isEnrolling, !shieldProbeInFlight else { return }
        guard AVCaptureDevice.authorizationStatus(for: .video) == .authorized else { return }

        let now = CACurrentMediaTime()
        // Short grace period after activation or after a previous scan ended so we don't spam loops.
        guard (now - shieldActivatedAt) >= 2.2 else { return }
        if lastShieldScanEndedAt > 0, (now - lastShieldScanEndedAt) < 2.6 { return }

        // Poll every 3 s for the first 5 min so walking back unlocks instantly, then ease to 8 s to save battery.
        let elapsedShielded = now - shieldActivatedAt
        let interval: TimeInterval = elapsedShielded < 300.0 ? 3.0 : 8.0
        guard (now - shieldLastProbeAt) >= interval else { return }

        shieldLastProbeAt = now
        shieldProbeInFlight = true
        let gen = bumpSessionGeneration()
        captureQueue.async { [weak self] in
            guard let self, self.currentSessionGeneration() == gen else {
                DispatchQueue.main.async { self?.shieldProbeInFlight = false }
                return
            }
            if case .none = self.captureMode {} else {
                DispatchQueue.main.async { self.shieldProbeInFlight = false }
                return
            }
            self.lastFrameAnalyzedAt = 0
            let (ok, _) = self.startSessionOnCaptureQueue(mode: .shieldWatch, attachPreview: false)
            guard ok else {
                self.captureMode = .none
                DispatchQueue.main.async { self.shieldProbeInFlight = false }
                return
            }
            self.captureQueue.asyncAfter(deadline: .now() + 0.95) { [weak self] in
                guard let self, self.currentSessionGeneration() == gen else {
                    DispatchQueue.main.async { self?.shieldProbeInFlight = false }
                    return
                }
                if case .shieldWatch = self.captureMode {
                    self.stopSessionOnCaptureQueue()
                    DispatchQueue.main.async { self.shieldProbeInFlight = false }
                }
            }
        }
    }

    /// Real macOS Touch ID / Apple Watch / MacBook Password fallback via LocalAuthentication.
    /// Uses `.deviceOwnerAuthentication` so clicking "Use Password…" seamlessly switches to
    /// macOS's native password input instead of aborting with `LAError.userFallback`.
    func authenticateWithTouchID(reason: String = "Unlock KramaIsland MacBook Security") {
        DispatchQueue.main.async { [weak self] in
            self?.retryScanWork?.cancel()
            self?.retryScanWork = nil
            self?.cameraWakeRetryWork?.cancel()
            self?.cameraWakeRetryWork = nil
            NSApp.activate(ignoringOtherApps: true)
        }
        let ctx = LAContext()
        ctx.localizedFallbackTitle = "Use MacBook Password…"
        ctx.touchIDAuthenticationAllowableReuseDuration = 0
        var authError: NSError?
        guard ctx.canEvaluatePolicy(.deviceOwnerAuthentication, error: &authError) else { return }

        ctx.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) { [weak self] success, _ in
            DispatchQueue.main.async {
                guard let self else { return }
                if success {
                    self.stopCameraCapture()
                    self.retryScanWork?.cancel()
                    self.retryScanWork = nil
                    self.cameraWakeRetryWork?.cancel()
                    self.cameraWakeRetryWork = nil
                    self.activeTimeoutWork?.cancel()
                    self.touchIDRevealWork?.cancel()
                    self.scanAttempt = 1
                    self.isPrivacyUnlocked = true
                    self.dismissPrivacyShield()
                    self.scanProgress = 1.0
                    self.phaseStartedAt = Date()
                    self.phase = .verified(detail: "Verified", confidence: nil)
                    self.appendAudit(outcome: .touchID, reason: self.activeReason.label, detail: "Verified via macOS Touch ID / Password")
                    FaceScanSound.shared.play(.verified)
                    if AppSettings.shared.haptics {
                        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
                    }
                    if self.phase != .idle {
                        self.onScanStateChanged?(true)
                        self.scheduleDismiss(after: 1.15)
                    }
                }
            }
        }
    }

    /// Requires native macOS MacBook login password authentication (`SecAccessControl .devicePasscode`)
    /// before enrolling, updating, resetting, or disabling Face Scan biometrics — zero password bytes
    /// ever enter KramaIsland memory.
    func verifyMacBookPassword(reason: String, completion: @escaping (Bool, String?) -> Void) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            guard !self.isAuthenticatingPassword else { return }
            self.isAuthenticatingPassword = true
            self.passwordAuthNotice = ""
            NSApp.activate(ignoringOtherApps: true)

            let ctx = LAContext()
            ctx.localizedCancelTitle = "Cancel"
            ctx.touchIDAuthenticationAllowableReuseDuration = 0

            let finish: (Bool, Error?) -> Void = { [weak self] ok, error in
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.isAuthenticatingPassword = false
                    if ok {
                        self.passwordAuthNotice = ""
                        completion(true, nil)
                    } else {
                        let msg: String
                        if let laErr = error as? LAError {
                            switch laErr.code {
                            case .userCancel, .appCancel, .systemCancel:
                                msg = "MacBook password verification canceled."
                            case .authenticationFailed:
                                msg = "Incorrect MacBook password. Please try again."
                            default:
                                msg = "MacBook password verification required before changing Face Scan."
                            }
                        } else {
                            msg = "MacBook password verification required before changing Face Scan."
                        }
                        self.passwordAuthNotice = msg
                        completion(false, msg)
                    }
                }
            }

            // Use Apple's `.devicePasscode` access-control flag so macOS directly prompts for the
            // user's MacBook login password (matching System Settings ▸ Touch ID & Password).
            var acError: Unmanaged<CFError>?
            if let accessControl = SecAccessControlCreateWithFlags(
                kCFAllocatorDefault,
                kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
                .devicePasscode,
                &acError
            ) {
                ctx.evaluateAccessControl(accessControl, operation: .useItem, localizedReason: reason) { ok, err in
                    // Fallback to `.deviceOwnerAuthentication` only if `.devicePasscode` is unsupported on this Mac.
                    if !ok, let laErr = err as? LAError,
                       laErr.code == .passcodeNotSet || laErr.code == .notInteractive {
                        var polErr: NSError?
                        if ctx.canEvaluatePolicy(.deviceOwnerAuthentication, error: &polErr) {
                            ctx.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason, reply: finish)
                            return
                        }
                    }
                    finish(ok, err)
                }
            } else {
                var polErr: NSError?
                if ctx.canEvaluatePolicy(.deviceOwnerAuthentication, error: &polErr) {
                    ctx.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason, reply: finish)
                } else {
                    finish(false, polErr)
                }
            }
        }
    }

    /// Password-gated Face Scan setup / update (always verifies MacBook password before opening camera).
    func startEnrollmentWithPasswordVerification() {
        let action = isEnrolled ? "update your enrolled Face Scan profile" : "set up MacBook Face Scan"
        verifyMacBookPassword(reason: action) { [weak self] ok, _ in
            guard let self, ok else { return }
            self.appendAudit(
                outcome: .touchID,
                reason: "Password Check",
                detail: self.isEnrolled ? "Authorized Face Scan update" : "Authorized Face Scan setup"
            )
            self.startEnrollment()
        }
    }

    /// Password-gated Face Scan biometric erasure.
    func resetEnrolledFaceWithPasswordVerification() {
        verifyMacBookPassword(reason: "erase your enrolled Face Scan biometrics from Keychain") { [weak self] ok, _ in
            guard let self, ok else { return }
            self.appendAudit(outcome: .touchID, reason: "Password Check", detail: "Erased enrolled Face Scan biometrics")
            self.resetEnrolledFace()
        }
    }

    func startScan(reason: FaceScanReason = .manual) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            if IslandState.shared?.showMirror == true, reason == .wakeUnlock { return }
            if self.isEnrolling { return }

            self.activeReason = reason
            self.scanAttempt = 1
            self.retryScanWork?.cancel()
            self.retryScanWork = nil
            self.cameraWakeRetryWork?.cancel()
            self.cameraWakeRetryWork = nil
            self.dismissWork?.cancel()
            self.activeTimeoutWork?.cancel()
            self.touchIDRevealWork?.cancel()
            self.cancelAwayCountdown()

            let auth = AVCaptureDevice.authorizationStatus(for: .video)
            switch auth {
            case .authorized:
                self.beginCameraScan(reason: reason)
            case .notDetermined:
                AVCaptureDevice.requestAccess(for: .video) { granted in
                    DispatchQueue.main.async {
                        if granted {
                            self.beginCameraScan(reason: reason)
                        } else {
                            self.showPermissionNeeded()
                        }
                    }
                }
            default:
                self.showPermissionNeeded()
            }
        }
    }

    func cancelScan(immediate: Bool = false) {
        if Thread.isMainThread {
            cancelScanOnMain()
        } else {
            DispatchQueue.main.async { [weak self] in self?.cancelScanOnMain() }
        }
    }

    private func cancelScanOnMain() {
        retryScanWork?.cancel()
        retryScanWork = nil
        cameraWakeRetryWork?.cancel()
        cameraWakeRetryWork = nil
        activeTimeoutWork?.cancel()
        activeTimeoutWork = nil
        touchIDRevealWork?.cancel()
        touchIDRevealWork = nil
        dismissWork?.cancel()
        dismissWork = nil
        stopCameraCapture()
        scanAttempt = 1
        if phase != .idle {
            phase = .idle
            faceOffset = .zero
            faceDetectedInFrame = false
            scanProgress = 0
            livenessPassed = false
            showTouchIDFallback = false
            onScanStateChanged?(false)
        }
    }

    func lockPrivacyNow() {
        isPrivacyUnlocked = false
        Feedback.tap()
    }

    func startEnrollment() {
        let runOnMain = { [weak self] in
            guard let self else { return }
            self.cancelScanOnMain()
            self.cameraPermissionDenied = false
            let auth = AVCaptureDevice.authorizationStatus(for: .video)
            switch auth {
            case .authorized:
                self.beginCameraEnrollment()
            case .notDetermined:
                self.enrollStatusText = "Waiting for Camera permission…"
                AVCaptureDevice.requestAccess(for: .video) { granted in
                    DispatchQueue.main.async {
                        if granted {
                            self.cameraPermissionDenied = false
                            self.beginCameraEnrollment()
                        } else {
                            self.cameraPermissionDenied = true
                            self.enrollStatusText = "Camera access was denied. Click Open Camera Settings to allow KramaIsland."
                        }
                    }
                }
            default:
                self.cameraPermissionDenied = true
                self.enrollStatusText = "Camera access is off for KramaIsland. Allow Camera in System Settings, then try again."
            }
        }
        if Thread.isMainThread { runOnMain() } else { DispatchQueue.main.async(execute: runOnMain) }
    }

    func cancelEnrollment() {
        let runOnMain = { [weak self] in
            guard let self else { return }
            self.activeTimeoutWork?.cancel()
            self.activeTimeoutWork = nil
            _ = self.bumpEnrollRunID()
            self.stopCameraCapture()
            self.isEnrolling = false
            self.enrollFaceLocked = false
            self.enrollCenterCaptured = false
            self.enrollFaceBox = nil
            self.enrollHeadVector = .zero
            self.enrollCompletedSectors = Array(repeating: false, count: Self.enrollSectorCount)
            self.enrollActiveSector = nil
            self.enrollSuggestedSector = nil
            self.enrollPreviewSession = nil
            self.activeCameraName = ""
            self.enrollProgress = 0
            self.enrollStatusText = ""
        }
        if Thread.isMainThread { runOnMain() } else { DispatchQueue.main.async(execute: runOnMain) }
    }

    func resetEnrolledFace() {
        biometricQueue.async { [weak self] in
            self?.enrolledProfile = nil
            FaceKeychainStore.delete()
            try? FileManager.default.removeItem(at: Self.legacyStorageURL)
            DispatchQueue.main.async {
                self?.isEnrolled = false
                self?.storedInKeychain = false
                self?.enrolledDate = nil
                self?.enrolledSampleCount = 0
                self?.isPrivacyUnlocked = false
            }
        }
    }

    func clearAuditLog() {
        auditLog = []
        UserDefaults.standard.removeObject(forKey: Self.auditDefaultsKey)
    }

    // MARK: - Private Camera Pipelines

    private func showPermissionNeeded() {
        scanStartedAt = Date()
        phaseStartedAt = Date()
        scanProgress = 0
        showTouchIDFallback = AppSettings.shared.faceScanTouchIDFallback
        phase = .permissionNeeded
        onScanStateChanged?(true)
        scheduleDismiss(after: 4.5)
    }

    private func beginCameraScan(reason: FaceScanReason, resetWakeRetries: Bool = true) {
        let now = Date()
        let attempt = max(1, scanAttempt)
        let isWakeFlow = (reason == .unlockShield || reason == .wakeUnlock)
        if resetWakeRetries {
            cameraWakeRetriesRemaining = isWakeFlow ? 4 : 2
        }
        cameraWakeRetryWork?.cancel()
        cameraWakeRetryWork = nil
        scanStartedAt = now
        phaseStartedAt = now
        faceOffset = .zero
        faceDetectedInFrame = false
        scanProgress = 0.08
        livenessPassed = false
        showTouchIDFallback = false
        let initialText: String = {
            if attempt >= Self.maxScanAttempts {
                return "Final Scan (\(attempt)/\(Self.maxScanAttempts))…"
            } else if attempt > 1 {
                return "Retrying (\(attempt)/\(Self.maxScanAttempts))…"
            }
            return isWakeFlow ? "Scanning Face…" : "Scanning Face…"
        }()
        phase = .scanning(statusText: initialText)
        onScanStateChanged?(true)

        // Only reveal Touch ID fallback early during the 3rd (final) attempt if it takes > 2.4 s
        touchIDRevealWork?.cancel()
        touchIDRevealWork = nil
        if AppSettings.shared.faceScanTouchIDFallback, attempt >= Self.maxScanAttempts {
            let reveal = DispatchWorkItem { [weak self] in
                guard let self else { return }
                if case .scanning = self.phase {
                    self.showTouchIDFallback = true
                }
            }
            touchIDRevealWork = reveal
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.4, execute: reveal)
        }

        let warmupDuration: TimeInterval = isWakeFlow ? 0.70 : 0.45
        let timeoutDuration: TimeInterval = isWakeFlow ? 4.4 : 3.8

        let gen = bumpSessionGeneration()
        captureQueue.async { [weak self] in
            guard let self, self.currentSessionGeneration() == gen else { return }
            self.scanVerifyInFlight = false
            // Give MacBook Pro camera time for cold ISP wake & auto-exposure before counting mismatch frames
            self.scanWarmupUntil = CACurrentMediaTime() + warmupDuration
            self.mismatchCount = 0
            self.matchStreak = 0
            self.liveSampleBoxes.removeAll()
            self.liveYaws.removeAll()
            self.livePitches.removeAll()
            self.lastFrameAnalyzedAt = 0
            let (ok, _) = self.startSessionOnCaptureQueue(mode: .scan(reason: reason), attachPreview: false)
            if !ok {
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.currentSessionGeneration() == gen else { return }
                    // Right after lid-open or sleep wake, Apple Silicon's FaceTime HD camera ISP can
                    // take 0.6–2.4 s to re-enumerate. Retry smoothly instead of aborting immediately!
                    if AVCaptureDevice.authorizationStatus(for: .video) == .authorized,
                       self.cameraWakeRetriesRemaining > 0,
                       !Self.isSystemScreenLockedNow() {
                        self.cameraWakeRetriesRemaining -= 1
                        self.phase = .scanning(statusText: "Waking Camera…")
                        let retry = DispatchWorkItem { [weak self] in
                            guard let self, !self.isEnrolling, !Self.isSystemScreenLockedNow() else { return }
                            self.beginCameraScan(reason: reason, resetWakeRetries: false)
                        }
                        self.cameraWakeRetryWork = retry
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.65, execute: retry)
                        return
                    }
                    self.phase = .permissionNeeded
                    self.phaseStartedAt = Date()
                    self.scheduleDismiss(after: 3.5)
                }
                return
            }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.currentSessionGeneration() == gen else { return }
                let timeout = DispatchWorkItem { [weak self] in
                    self?.finishScanWithNoFace()
                }
                self.activeTimeoutWork = timeout
                DispatchQueue.main.asyncAfter(deadline: .now() + timeoutDuration, execute: timeout)
            }
        }
    }

    private func beginCameraEnrollment() {
        isEnrolling = true
        enrollFaceLocked = false
        enrollCenterCaptured = false
        enrollFaceBox = nil
        enrollHeadVector = .zero
        enrollCompletedSectors = Array(repeating: false, count: Self.enrollSectorCount)
        enrollActiveSector = nil
        enrollSuggestedSector = nil
        enrollProgress = 0
        enrollStatusText = "Opening MacBook camera…"
        activeCameraName = ""

        let gen = bumpSessionGeneration()
        let runID = bumpEnrollRunID()

        biometricQueue.async { [weak self] in
            guard let self, self.currentEnrollRunID() == runID else { return }
            self.enrollCaptures.removeAll()
            self.enrollGeometries.removeAll()
            self.enrollFinalizing = false
        }

        captureQueue.async { [weak self] in
            guard let self, self.currentSessionGeneration() == gen else { return }
            self.activeEnrollRunID = runID
            self.enrollSectorsDone = Array(repeating: false, count: Self.enrollSectorCount)
            self.enrollCenterDone = false
            self.enrollCenterFrames = 0
            self.enrollBaselineYaw = 0
            self.enrollBaselinePitch = 0
            self.enrollBaselineMidY = 0.5
            self.enrollSmoothedX = 0
            self.enrollSmoothedY = 0
            self.lastSectorCaptureAt = 0
            self.lastFrameAnalyzedAt = 0
            let (ok, errText) = self.startSessionOnCaptureQueue(mode: .enroll, attachPreview: true)
            if !ok {
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    self.isEnrolling = false
                    self.enrollFaceLocked = false
                    self.enrollPreviewSession = nil
                    self.activeCameraName = ""
                    self.enrollStatusText = errText ?? "Could not start MacBook camera. Make sure Camera access is allowed and no other app holds it."
                }
                return
            }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.isEnrolling, self.currentSessionGeneration() == gen else { return }
                self.enrollStatusText = "Position your face inside the circle"
                self.resetEnrollmentTimeout()
            }
        }
    }

    private func resetEnrollmentTimeout() {
        activeTimeoutWork?.cancel()
        let timeout = DispatchWorkItem { [weak self] in
            guard let self, self.isEnrolling else { return }
            self.cancelEnrollment()
            self.enrollStatusText = "Face setup timed out — face your MacBook camera in good light and try again."
        }
        activeTimeoutWork = timeout
        DispatchQueue.main.asyncAfter(deadline: .now() + 45.0, execute: timeout)
    }

    private func startSessionOnCaptureQueue(mode: CaptureMode, attachPreview: Bool) -> (Bool, String?) {
        stopSessionOnCaptureQueue()

        let deviceTypes: [AVCaptureDevice.DeviceType]
        if #available(macOS 14.0, *) {
            deviceTypes = [.builtInWideAngleCamera, .external]
        } else {
            deviceTypes = [.builtInWideAngleCamera, .externalUnknown]
        }
        let discovery = AVCaptureDevice.DiscoverySession(
            deviceTypes: deviceTypes,
            mediaType: .video,
            position: .unspecified
        )
        guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front)
            ?? discovery.devices.first(where: { $0.position == .front })
            ?? discovery.devices.first
            ?? AVCaptureDevice.default(for: .video)
        else {
            return (false, "No camera detected on this MacBook.")
        }

        let input: AVCaptureDeviceInput
        do {
            input = try AVCaptureDeviceInput(device: device)
        } catch {
            return (false, "Unable to access \(device.localizedName): \(error.localizedDescription)")
        }

        let cap = AVCaptureSession()
        cap.beginConfiguration()
        if cap.canSetSessionPreset(.vga640x480) {
            cap.sessionPreset = .vga640x480
        } else {
            cap.sessionPreset = .medium
        }
        guard cap.canAddInput(input) else {
            cap.commitConfiguration()
            return (false, "Could not attach \(device.localizedName) to capture session.")
        }
        cap.addInput(input)

        let output = AVCaptureVideoDataOutput()
        output.alwaysDiscardsLateVideoFrames = true
        output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
        output.setSampleBufferDelegate(self, queue: captureQueue)
        guard cap.canAddOutput(output) else {
            cap.commitConfiguration()
            return (false, "Could not initialize video stream for Face Scan.")
        }
        cap.addOutput(output)
        cap.commitConfiguration()

        captureMode = mode
        session = cap
        let camName = device.localizedName
        if attachPreview {
            DispatchQueue.main.async { [weak self] in
                guard let self, self.isEnrolling else { return }
                self.activeCameraName = camName
                self.enrollPreviewSession = cap
            }
        }
        cap.startRunning()
        guard cap.isRunning else {
            captureMode = .none
            session = nil
            return (false, "Camera is waking up…")
        }
        return (true, nil)
    }

    private func stopCameraCapture() {
        let stopGen = bumpSessionGeneration()
        captureQueue.async { [weak self] in
            guard let self, self.currentSessionGeneration() == stopGen else { return }
            self.stopSessionOnCaptureQueue()
        }
    }

    private func stopSessionOnCaptureQueue() {
        captureMode = .none
        if let s = session {
            if s.isRunning { s.stopRunning() }
            session = nil
        }
    }

    // MARK: - Vision 30fps Tracking & Background Biometric Encoding

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        let now = CACurrentMediaTime()
        let minInterval: CFTimeInterval = {
            switch captureMode {
            case .enroll:        return 0.030 // ~33 fps instant live face & head-pose tracking
            case .scan:          return 0.040 // ~25 fps fast unlock tracking
            case .presenceCheck: return 0.10
            case .shieldWatch:   return 0.08
            case .none:          return 1.0
            }
        }()
        guard (now - lastFrameAnalyzedAt) >= minInterval else { return }
        lastFrameAnalyzedAt = now

        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }

        switch captureMode {
        case .none:
            return
        case .scan(let reason):
            processScanFrame(pixelBuffer: pixelBuffer, reason: reason)
        case .enroll:
            processEnrollFrame(pixelBuffer: pixelBuffer, now: now)
        case .presenceCheck:
            processPresenceFrame(pixelBuffer: pixelBuffer)
        case .shieldWatch:
            processShieldWatchFrame(pixelBuffer: pixelBuffer)
        }
    }

    /// Ultra-fast (~6–10 ms) Apple Vision face rectangle + 3D head pose (`yaw`, `pitch`, `roll`) detector.
    /// Never runs heavy 65-point landmarks or neural feature prints on the live camera capture queue.
    private func detectFaceRects(in pixelBuffer: CVPixelBuffer) -> [VNFaceObservation] {
        let req = VNDetectFaceRectanglesRequest()
        req.revision = VNDetectFaceRectanglesRequestRevision3
        let handler = VNImageRequestHandler(cvPixelBuffer: pixelBuffer, orientation: .up, options: [:])
        try? handler.perform([req])
        let faces = req.results ?? []
        return faces.sorted {
            ($0.boundingBox.width * $0.boundingBox.height) > ($1.boundingBox.width * $1.boundingBox.height)
        }
    }

    /// Hardware-accelerated sub-millisecond conversion from CVPixelBuffer to CGImage so CVPixelBuffer
    /// is released back to AVFoundation's buffer pool immediately before offloading to `biometricQueue`.
    private func makeCGImage(from pixelBuffer: CVPixelBuffer) -> CGImage? {
        var cg: CGImage?
        let status = VTCreateCGImageFromCVPixelBuffer(pixelBuffer, options: nil, imageOut: &cg)
        return status == noErr ? cg : nil
    }

    /// Maps Vision's normalized bottom-left unmirrored `boundingBox` into the exact `[0...1]` top-left
    /// coordinates of our horizontally mirrored `resizeAspectFill` 1:1 circular preview viewport.
    private func mirroredSquareRect(for visionBox: CGRect, pixelWidth: Int, pixelHeight: Int) -> CGRect {
        let fw = CGFloat(max(1, pixelWidth))
        let fh = CGFloat(max(1, pixelHeight))
        let mx = 1.0 - visionBox.maxX
        let my = 1.0 - visionBox.maxY
        let mw = visionBox.width
        let mh = visionBox.height
        if fw > fh {
            let scale = fw / fh
            let offsetX = (scale - 1.0) * 0.5
            return CGRect(x: mx * scale - offsetX, y: my, width: mw * scale, height: mh)
        } else if fh > fw {
            let scale = fh / fw
            let offsetY = (scale - 1.0) * 0.5
            return CGRect(x: mx, y: my * scale - offsetY, width: mw, height: mh * scale)
        }
        return CGRect(x: mx, y: my, width: mw, height: mh)
    }

    /// Extracts a 6-dimensional scale-invariant craniofacial geometry descriptor on `biometricQueue`.
    private func extractGeometryVector(from cgImage: CGImage) -> [Float]? {
        let req = VNDetectFaceLandmarksRequest()
        let handler = VNImageRequestHandler(cgImage: cgImage, orientation: .up, options: [:])
        try? handler.perform([req])
        guard let face = req.results?.max(by: {
            ($0.boundingBox.width * $0.boundingBox.height) < ($1.boundingBox.width * $1.boundingBox.height)
        }),
              let lm = face.landmarks,
              let leftEye = lm.leftEye,
              let rightEye = lm.rightEye,
              let nose = lm.nose,
              let outerLips = lm.outerLips else { return nil }

        func centroid(_ region: VNFaceLandmarkRegion2D) -> CGPoint? {
            let pts = region.normalizedPoints
            guard !pts.isEmpty else { return nil }
            let sx = pts.reduce(0.0) { $0 + $1.x }
            let sy = pts.reduce(0.0) { $0 + $1.y }
            return CGPoint(x: sx / CGFloat(pts.count), y: sy / CGFloat(pts.count))
        }
        func spanX(_ region: VNFaceLandmarkRegion2D) -> CGFloat {
            let xs = region.normalizedPoints.map(\.x)
            guard let lo = xs.min(), let hi = xs.max() else { return 0 }
            return hi - lo
        }

        guard let le = centroid(leftEye), let re = centroid(rightEye),
              let nc = centroid(nose), let mc = centroid(outerLips) else { return nil }

        let iod = hypot(re.x - le.x, re.y - le.y)
        guard iod > 0.08 else { return nil }

        let eyeMid = CGPoint(x: (le.x + re.x) / 2, y: (le.y + re.y) / 2)
        let eyeToNose = hypot(nc.x - eyeMid.x, nc.y - eyeMid.y) / iod
        let eyeToMouth = hypot(mc.x - eyeMid.x, mc.y - eyeMid.y) / iod
        let noseToMouth = hypot(mc.x - nc.x, mc.y - nc.y) / iod
        let mouthWidth = spanX(outerLips) / iod
        let noseWidth = spanX(nose) / iod
        let eyeWidth = ((spanX(leftEye) + spanX(rightEye)) / 2) / iod
        return [Float(eyeToNose), Float(eyeToMouth), Float(noseToMouth), Float(mouthWidth), Float(noseWidth), Float(eyeWidth)]
    }

    private func geometryDistance(_ a: [Float], _ b: [Float]) -> Float {
        guard a.count == b.count, !a.isEmpty else { return 1.0 }
        var sum: Float = 0
        for i in 0..<a.count {
            let d = a[i] - b[i]
            sum += d * d
        }
        return sqrt(sum)
    }

    private func evaluateFastLiveness(with face: VNFaceObservation) -> Bool {
        liveSampleBoxes.append(face.boundingBox)
        if let yaw = face.yaw?.doubleValue { liveYaws.append(yaw) }
        if let pitch = face.pitch?.doubleValue { livePitches.append(pitch) }

        if liveSampleBoxes.count > 10 { liveSampleBoxes.removeFirst() }
        if liveYaws.count > 10 { liveYaws.removeFirst() }
        if livePitches.count > 10 { livePitches.removeFirst() }

        guard liveSampleBoxes.count >= 3 else { return false }

        // A live human in front of a MacBook camera shows natural subtle 3D yaw/pitch parallax
        // and tiny sub-pixel position drift across 3+ consecutive 25 fps frames (~120 ms).
        let yawSpread: Double = (liveYaws.max() ?? 0) - (liveYaws.min() ?? 0)
        let pitchSpread: Double = (livePitches.max() ?? 0) - (livePitches.min() ?? 0)
        let dx = (liveSampleBoxes.map(\.midX).max() ?? 0) - (liveSampleBoxes.map(\.midX).min() ?? 0)
        let dy = (liveSampleBoxes.map(\.midY).max() ?? 0) - (liveSampleBoxes.map(\.midY).min() ?? 0)
        let motion = hypot(dx, dy)

        return yawSpread > 0.006 || pitchSpread > 0.005 || (motion > 0.0010 && motion < 0.28)
    }

    private func computeFaceFeaturePrint(in cgImage: CGImage, boundingBox: CGRect, preferredRevision: Int? = nil) -> (VNFeaturePrintObservation, Int)? {
        let imgW = CGFloat(cgImage.width)
        let imgH = CGFloat(cgImage.height)
        let w = boundingBox.width * imgW
        let h = boundingBox.height * imgH
        let padX = w * 0.14
        let padY = h * 0.16
        let cropRect = CGRect(
            x: boundingBox.minX * imgW - padX,
            y: (1.0 - boundingBox.maxY) * imgH - padY,
            width: w + padX * 2,
            height: h + padY * 2
        ).intersection(CGRect(x: 0, y: 0, width: imgW, height: imgH)).integral
        guard cropRect.width >= 36, cropRect.height >= 36,
              let cropped = cgImage.cropping(to: cropRect) else { return nil }

        let req = VNGenerateImageFeaturePrintRequest()
        let chosenRevision: Int
        if let pref = preferredRevision {
            req.revision = pref
            chosenRevision = pref
        } else if #available(macOS 14.0, *) {
            req.revision = VNGenerateImageFeaturePrintRequestRevision2
            chosenRevision = VNGenerateImageFeaturePrintRequestRevision2
        } else {
            req.revision = VNGenerateImageFeaturePrintRequestRevision1
            chosenRevision = VNGenerateImageFeaturePrintRequestRevision1
        }

        let handler = VNImageRequestHandler(cgImage: cropped, orientation: .up, options: [:])
        try? handler.perform([req])
        guard let obs = req.results?.first as? VNFeaturePrintObservation else { return nil }
        return (obs, chosenRevision)
    }

    private func processScanFrame(pixelBuffer: CVPixelBuffer, reason: FaceScanReason) {
        let faces = detectFaceRects(in: pixelBuffer).filter { $0.boundingBox.width >= 0.07 }

        guard let primary = faces.first else {
            DispatchQueue.main.async {
                if self.faceDetectedInFrame {
                    self.faceDetectedInFrame = false
                    self.faceOffset = .zero
                }
            }
            return
        }

        // Shoulder-surfer protection: warn if 2+ distinct faces are watching the screen
        if AppSettings.shared.faceScanShoulderAlert, faces.count >= 2, reason != .manual || isEnrolled {
            if faces[1].boundingBox.width >= 0.07 {
                stopSessionOnCaptureQueue()
                finishScanShoulderAlert(count: faces.count)
                return
            }
        }

        let nx = max(-1, min(1, (0.5 - primary.boundingBox.midX) * 2.4))
        let ny = max(-1, min(1, (0.5 - primary.boundingBox.midY) * 2.4))

        let requireLiveness = AppSettings.shared.faceScanLivenessEnabled
        let isLive = !requireLiveness || evaluateFastLiveness(with: primary)

        DispatchQueue.main.async {
            self.faceDetectedInFrame = true
            self.faceOffset = CGSize(width: nx, height: ny)
            self.livenessPassed = isLive
            if case .scanning = self.phase {
                if requireLiveness && !isLive {
                    self.scanProgress = max(self.scanProgress, 0.42)
                    self.phase = .scanning(statusText: "Checking Liveness…")
                } else {
                    self.scanProgress = max(self.scanProgress, 0.72)
                    self.phase = .scanning(statusText: self.isEnrolled ? "Verifying Owner…" : "Face Verified")
                }
            }
        }

        if requireLiveness && !isLive {
            return
        }

        // Dispatch biometric match on biometricQueue (one in flight at a time so captureQueue stays 25fps!)
        guard !scanVerifyInFlight else { return }
        guard let cgImage = makeCGImage(from: pixelBuffer) else { return }
        scanVerifyInFlight = true
        let bbox = primary.boundingBox
        let scanGen = currentSessionGeneration()

        biometricQueue.async { [weak self] in
            guard let self else { return }
            defer {
                self.captureQueue.async { [weak self] in
                    self?.scanVerifyInFlight = false
                }
            }
            guard self.currentSessionGeneration() == scanGen else { return }

            if let profile = self.enrolledProfile {
                guard let (livePrint, _) = self.computeFaceFeaturePrint(in: cgImage, boundingBox: bbox, preferredRevision: profile.revision) else {
                    return
                }
                var bestFeatureDist: Float = .greatestFiniteMagnitude
                for stored in profile.observations {
                    var d: Float = .greatestFiniteMagnitude
                    if (try? livePrint.computeDistance(&d, to: stored)) != nil {
                        bestFeatureDist = min(bestFeatureDist, d)
                    }
                }

                let isRev2: Bool
                if #available(macOS 14.0, *) {
                    isRev2 = (profile.revision == VNGenerateImageFeaturePrintRequestRevision2)
                } else {
                    isRev2 = false
                }
                let strictness = FaceMatchStrictness.resolve(AppSettings.shared.faceScanStrictness)
                let featureLimit = strictness.featureThreshold(isRevision2: isRev2)

                var geometryOK = true
                let storedGeos = profile.floatGeometryVectors
                if !storedGeos.isEmpty, let liveGeo = self.extractGeometryVector(from: cgImage) {
                    let bestGeoDist = storedGeos.map { self.geometryDistance(liveGeo, $0) }.min() ?? 0
                    geometryOK = bestGeoDist <= strictness.geometryThreshold
                }

                self.captureQueue.async { [weak self] in
                    guard let self, self.currentSessionGeneration() == scanGen else { return }
                    if bestFeatureDist <= featureLimit && geometryOK {
                        self.matchStreak += 1
                        self.mismatchCount = 0
                        let normalized = max(0, min(1, 1.0 - (bestFeatureDist / (featureLimit * 1.45))))
                        let confidencePct = Int(round(84.0 + Double(normalized) * 15.0))
                        DispatchQueue.main.async { self.scanProgress = min(0.95, 0.78 + Double(self.matchStreak) * 0.1) }

                        if self.matchStreak >= 2 {
                            self.stopSessionOnCaptureQueue()
                            let detail: String
                            switch reason {
                            case .unlockPrivacy, .unlockShield: detail = "Unlocked"
                            case .wakeUnlock, .manual:          detail = "Owner Verified"
                            }
                            self.finishScanVerified(detail: detail, confidence: confidencePct, reason: reason)
                        }
                    } else {
                        self.matchStreak = 0
                        // Do not penalize early dark frames while the MacBook camera auto-exposure warms up.
                        guard CACurrentMediaTime() >= self.scanWarmupUntil else { return }
                        self.mismatchCount += 1
                        if self.mismatchCount >= 8 {
                            self.stopSessionOnCaptureQueue()
                            self.finishScanNotRecognized(reason: reason)
                        }
                    }
                }
            } else {
                // Un-enrolled live face detection mode
                self.captureQueue.async { [weak self] in
                    guard let self, self.currentSessionGeneration() == scanGen else { return }
                    self.matchStreak += 1
                    DispatchQueue.main.async { self.scanProgress = min(0.95, 0.55 + Double(self.matchStreak) * 0.18) }
                    if self.matchStreak >= 2 {
                        self.stopSessionOnCaptureQueue()
                        let detail = reason == .unlockShield || reason == .unlockPrivacy ? "Unlocked" : "Face Verified"
                        self.finishScanVerified(detail: detail, confidence: nil, reason: reason)
                    }
                }
            }
        }
    }

    /// Real-time 30 fps Apple Face ID-style 360° head-pose interactive enrollment.
    /// Tracks your face box + 3D yaw/pitch live at ~8 ms/frame, lighting up each of the 8 directional
    /// ring sectors as you actually turn your head, while encoding neural + geometric biometrics off-thread.
    private func processEnrollFrame(pixelBuffer: CVPixelBuffer, now: CFTimeInterval) {
        let faces = detectFaceRects(in: pixelBuffer)
        let pixW = CVPixelBufferGetWidth(pixelBuffer)
        let pixH = CVPixelBufferGetHeight(pixelBuffer)

        guard let face = faces.first else {
            DispatchQueue.main.async {
                guard self.isEnrolling else { return }
                self.enrollFaceLocked = false
                self.enrollFaceBox = nil
                self.enrollActiveSector = nil
                self.enrollStatusText = "Position your face inside the circle"
            }
            return
        }

        let squareBox = mirroredSquareRect(for: face.boundingBox, pixelWidth: pixW, pixelHeight: pixH)

        // Instant framing feedback (generous desk distance so it feels effortless)
        if face.boundingBox.width < 0.07 {
            DispatchQueue.main.async {
                guard self.isEnrolling else { return }
                self.enrollFaceLocked = false
                self.enrollFaceBox = squareBox
                self.enrollActiveSector = nil
                self.enrollStatusText = "Move closer to your MacBook camera"
            }
            return
        }
        if face.boundingBox.width > 0.85 {
            DispatchQueue.main.async {
                guard self.isEnrolling else { return }
                self.enrollFaceLocked = false
                self.enrollFaceBox = squareBox
                self.enrollActiveSector = nil
                self.enrollStatusText = "Move slightly back from camera"
            }
            return
        }
        if abs(squareBox.midX - 0.5) > 0.44 || abs(squareBox.midY - 0.5) > 0.44 {
            DispatchQueue.main.async {
                guard self.isEnrolling else { return }
                self.enrollFaceLocked = false
                self.enrollFaceBox = squareBox
                self.enrollActiveSector = nil
                self.enrollStatusText = "Center your face inside the circle"
            }
            return
        }

        let rawYaw = face.yaw?.doubleValue ?? 0
        let rawPitch = face.pitch?.doubleValue ?? 0
        let hasPitch = (face.pitch != nil)

        // Stage 1: Instant Center Calibration (2 locked frames = ~65 ms), clamped to natural straight-ahead bounds
        if !enrollCenterDone {
            enrollCenterFrames += 1
            let clampedYaw = max(-0.10, min(0.10, rawYaw))
            let clampedPitch = max(-0.08, min(0.14, rawPitch))
            if enrollCenterFrames == 1 {
                enrollBaselineYaw = clampedYaw
                enrollBaselinePitch = clampedPitch
                enrollBaselineMidY = squareBox.midY
            } else {
                enrollBaselineYaw = (enrollBaselineYaw + clampedYaw) * 0.5
                enrollBaselinePitch = (enrollBaselinePitch + clampedPitch) * 0.5
                enrollBaselineMidY = (enrollBaselineMidY + squareBox.midY) * 0.5
            }

            if enrollCenterFrames >= 2 {
                enrollCenterDone = true
                lastSectorCaptureAt = now
                if let cg = makeCGImage(from: pixelBuffer) {
                    enqueueBiometricEnrollSample(cgImage: cg, boundingBox: face.boundingBox, runID: activeEnrollRunID, isFinal: false)
                }
                DispatchQueue.main.async {
                    guard self.isEnrolling else { return }
                    self.enrollFaceLocked = true
                    self.enrollCenterCaptured = true
                    self.enrollFaceBox = squareBox
                    self.enrollHeadVector = .zero
                    self.enrollProgress = 0.08
                    self.enrollStatusText = "Move your head slowly in a circle"
                    self.resetEnrollmentTimeout()
                    Feedback.tap()
                }
            } else {
                DispatchQueue.main.async {
                    guard self.isEnrolling else { return }
                    self.enrollFaceLocked = true
                    self.enrollFaceBox = squareBox
                    self.enrollStatusText = "Hold steady — locking your face…"
                }
            }
            return
        }

        // Stage 2: 30 fps Interactive 360° Head-Control Tracking
        let relYaw = rawYaw - enrollBaselineYaw
        let relPitch: Double = hasPitch
            ? (rawPitch - enrollBaselinePitch)
            : Double(squareBox.midY - enrollBaselineMidY) * 0.75

        // Effortless MacBook head-turn calibration (~9° yaw / ~6° pitch reaches full ring edge)
        let targetX = CGFloat(max(-1.0, min(1.0, (-relYaw) / 0.16)))
        let targetY = CGFloat(max(-1.0, min(1.0, relPitch / 0.10)))

        enrollSmoothedX += (targetX - enrollSmoothedX) * 0.52
        enrollSmoothedY += (targetY - enrollSmoothedY) * 0.52

        let radius = hypot(enrollSmoothedX, enrollSmoothedY)
        var currentSector: Int? = nil
        var capturedNewSector = false

        if radius >= 0.28 {
            let theta = atan2(Double(enrollSmoothedY), Double(enrollSmoothedX))
            let clockwiseFromTop = (theta + .pi * 0.5 + 2.0 * .pi).truncatingRemainder(dividingBy: 2.0 * .pi)
            let sector = Int((clockwiseFromTop + .pi / 8.0) / (.pi / 4.0)) % Self.enrollSectorCount
            currentSector = sector

            if !enrollSectorsDone[sector], (now - lastSectorCaptureAt) >= 0.08 {
                enrollSectorsDone[sector] = true
                lastSectorCaptureAt = now
                capturedNewSector = true

                let doneCount = enrollSectorsDone.filter { $0 }.count
                let isFinal = (doneCount >= Self.enrollSectorCount)
                if let cg = makeCGImage(from: pixelBuffer) {
                    enqueueBiometricEnrollSample(cgImage: cg, boundingBox: face.boundingBox, runID: activeEnrollRunID, isFinal: isFinal)
                } else if isFinal {
                    finalizeEnrollmentIfReady(runID: activeEnrollRunID)
                }

                if isFinal {
                    stopSessionOnCaptureQueue()
                }
            }
        }

        let sectorsSnapshot = enrollSectorsDone
        let doneCount = sectorsSnapshot.filter { $0 }.count
        let remaining = (0..<Self.enrollSectorCount).filter { !sectorsSnapshot[$0] }
        let suggestedSector: Int? = (doneCount >= 5 && !remaining.isEmpty) ? remaining.first : nil
        let headVec = CGPoint(x: enrollSmoothedX, y: enrollSmoothedY)

        let desiredStatus: String = {
            if doneCount >= Self.enrollSectorCount {
                return "Encrypting in macOS Keychain…"
            } else if let nextSec = suggestedSector {
                return "\(Self.enrollSectorHints[nextSec]) (\(doneCount)/\(Self.enrollSectorCount))"
            } else {
                return "Move your head slowly in a circle (\(doneCount)/\(Self.enrollSectorCount))"
            }
        }()

        DispatchQueue.main.async {
            guard self.isEnrolling else { return }
            self.enrollFaceLocked = true
            self.enrollFaceBox = squareBox
            self.enrollHeadVector = headVec
            self.enrollActiveSector = currentSector
            self.enrollSuggestedSector = suggestedSector
            if self.enrollStatusText != desiredStatus {
                self.enrollStatusText = desiredStatus
            }

            if capturedNewSector {
                self.enrollCompletedSectors = sectorsSnapshot
                self.enrollProgress = 0.08 + (Double(doneCount) / Double(Self.enrollSectorCount)) * 0.92
                self.resetEnrollmentTimeout()
                if AppSettings.shared.haptics {
                    NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
                }
            }
        }
    }

    private func enqueueBiometricEnrollSample(cgImage: CGImage, boundingBox: CGRect, runID: UInt64, isFinal: Bool) {
        biometricQueue.async { [weak self] in
            guard let self, self.currentEnrollRunID() == runID else { return }
            if let (obs, rev) = self.computeFaceFeaturePrint(in: cgImage, boundingBox: boundingBox) {
                self.enrollCaptures.append(obs)
                self.enrollRevision = rev
            }
            if let geo = self.extractGeometryVector(from: cgImage) {
                self.enrollGeometries.append(geo)
            }
            if isFinal {
                self.finalizeEnrollmentOnBiometricQueue(runID: runID)
            }
        }
    }

    private func finalizeEnrollmentIfReady(runID: UInt64) {
        biometricQueue.async { [weak self] in
            self?.finalizeEnrollmentOnBiometricQueue(runID: runID)
        }
    }

    private func finalizeEnrollmentOnBiometricQueue(runID: UInt64) {
        guard currentEnrollRunID() == runID, !enrollFinalizing else { return }
        enrollFinalizing = true
        guard !enrollCaptures.isEmpty else {
            DispatchQueue.main.async {
                guard self.currentEnrollRunID() == runID else { return }
                self.isEnrolling = false
                self.enrollPreviewSession = nil
                self.enrollStatusText = "Could not capture clear biometric prints — please try again in good light."
            }
            return
        }

        let profile = StoredFaceProfile(
            revision: enrollRevision,
            observations: enrollCaptures,
            geometryVectors: enrollGeometries,
            enrolledAt: Date()
        )
        enrolledProfile = profile
        let inKeychain = saveProfile(profile)

        DispatchQueue.main.async {
            guard self.currentEnrollRunID() == runID else { return }
            self.activeTimeoutWork?.cancel()
            self.activeTimeoutWork = nil
            self.isEnrolling = false
            self.enrollFaceLocked = false
            self.enrollCenterCaptured = false
            self.enrollFaceBox = nil
            self.enrollHeadVector = .zero
            self.enrollActiveSector = nil
            self.enrollSuggestedSector = nil
            self.enrollPreviewSession = nil
            self.activeCameraName = ""
            self.isEnrolled = true
            self.storedInKeychain = inKeychain
            self.enrolledDate = profile.enrolledAt
            self.enrolledSampleCount = profile.observations.count
            self.isPrivacyUnlocked = true
            let ownerName = self.ownerDisplayName
            self.enrollStatusText = inKeychain
                ? "\(ownerName) enrolled & encrypted in macOS Keychain (\(profile.observations.count) angles)"
                : "\(ownerName) enrolled on-device (\(profile.observations.count) angles)"
            FaceScanSound.shared.play(.verified)
            if AppSettings.shared.haptics {
                NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
            }
        }
    }

    // MARK: - Scan Completion Helpers

    private func finishScanVerified(detail: String, confidence: Int?, reason: FaceScanReason) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.retryScanWork?.cancel()
            self.retryScanWork = nil
            self.activeTimeoutWork?.cancel()
            self.activeTimeoutWork = nil
            self.touchIDRevealWork?.cancel()
            self.touchIDRevealWork = nil
            self.scanAttempt = 1
            self.showTouchIDFallback = false
            self.isPrivacyUnlocked = true
            self.scanProgress = 1.0
            self.dismissPrivacyShield()
            self.phaseStartedAt = Date()
            self.phase = .verified(detail: detail, confidence: confidence)
            let logDetail = confidence.map { "\($0)% biometric match" } ?? "Live face verified"
            self.appendAudit(outcome: .verified, reason: reason.label, detail: logDetail)
            FaceScanSound.shared.play(.verified)
            if AppSettings.shared.haptics {
                NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
            }
            self.scheduleDismiss(after: 1.30)
        }
    }

    private func finishScanNotRecognized(reason: FaceScanReason) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.activeTimeoutWork?.cancel()
            self.activeTimeoutWork = nil
            self.touchIDRevealWork?.cancel()
            self.touchIDRevealWork = nil
            self.retryScanWork?.cancel()
            self.retryScanWork = nil

            let attempt = self.scanAttempt
            FaceScanSound.shared.play(.denied)
            if AppSettings.shared.haptics {
                NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
            }

            // Allow 3 full Face Scan attempts before switching to Touch ID / Password or locking macOS.
            if attempt < Self.maxScanAttempts {
                self.showTouchIDFallback = false
                self.phaseStartedAt = Date()
                self.phase = .notRecognized(
                    detail: "Try Again (\(attempt)/\(Self.maxScanAttempts))",
                    lockingMac: false
                )
                let retry = DispatchWorkItem { [weak self] in
                    guard let self, !self.isScreenLocked, !self.isEnrolling else { return }
                    self.scanAttempt = attempt + 1
                    self.beginCameraScan(reason: reason)
                }
                self.retryScanWork = retry
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.95, execute: retry)
                return
            }

            // All 3 Face Scan attempts failed -> escalate to macOS Lock or Touch ID / Password
            let shouldLockMac = AppSettings.shared.faceScanLockOnIntruder && self.isEnrolled && reason != .manual
            let allowTouchID = AppSettings.shared.faceScanTouchIDFallback && !shouldLockMac
            self.showTouchIDFallback = allowTouchID
            self.phaseStartedAt = Date()
            self.phase = .notRecognized(
                detail: shouldLockMac
                    ? "Not Recognized (3/3)"
                    : (allowTouchID ? "Use Touch ID / Password" : "Not Recognized (3/3)"),
                lockingMac: shouldLockMac
            )
            self.appendAudit(
                outcome: shouldLockMac ? .intruderLocked : .denied,
                reason: reason.label,
                detail: shouldLockMac
                    ? "3/3 failed scans — MacBook locked"
                    : "Face did not match owner (3/3 attempts)"
            )

            if shouldLockMac {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.15) { [weak self] in
                    self?.cancelScan(immediate: true)
                    QuickSystem.lockScreen()
                }
            } else if allowTouchID && (reason == .unlockShield || reason == .unlockPrivacy) {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.55) { [weak self] in
                    guard let self, self.phase != .idle else { return }
                    self.authenticateWithTouchID(reason: "Unlock MacBook after 3 failed Face Scan attempts")
                }
                self.scheduleDismiss(after: 4.0)
            } else {
                self.scheduleDismiss(after: 2.8)
            }
        }
    }

    private func finishScanShoulderAlert(count: Int) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.retryScanWork?.cancel()
            self.retryScanWork = nil
            self.activeTimeoutWork?.cancel()
            self.activeTimeoutWork = nil
            self.touchIDRevealWork?.cancel()
            self.touchIDRevealWork = nil
            self.scanAttempt = 1
            self.phaseStartedAt = Date()
            self.phase = .multipleFaces(count: count)
            self.appendAudit(outcome: .shoulderAlert, reason: self.activeReason.label, detail: "\(count) faces detected near screen")
            FaceScanSound.shared.play(.warning)
            if AppSettings.shared.haptics {
                NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
            }
            self.scheduleDismiss(after: 2.2)
        }
    }

    private func finishScanWithNoFace() {
        stopCameraCapture()
        touchIDRevealWork?.cancel()
        touchIDRevealWork = nil
        retryScanWork?.cancel()
        retryScanWork = nil
        guard case .scanning = phase else { return }

        let attempt = scanAttempt
        let reason = activeReason
        phaseStartedAt = Date()
        phase = .noFace

        // Retry up to 3 attempts on active unlock/manual scans before falling back to Touch ID / Password
        if attempt < Self.maxScanAttempts {
            showTouchIDFallback = false
            let retry = DispatchWorkItem { [weak self] in
                guard let self, !self.isScreenLocked, !self.isEnrolling else { return }
                self.scanAttempt = attempt + 1
                self.beginCameraScan(reason: reason)
            }
            retryScanWork = retry
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.85, execute: retry)
            return
        }

        let allowTouchID = AppSettings.shared.faceScanTouchIDFallback
        showTouchIDFallback = allowTouchID
        if allowTouchID && (isShieldActive || reason == .unlockPrivacy) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.55) { [weak self] in
                guard let self, self.phase != .idle else { return }
                self.authenticateWithTouchID(reason: "Unlock MacBook with Touch ID or Password")
            }
            scheduleDismiss(after: 3.5)
        } else {
            scheduleDismiss(after: isShieldActive ? 2.4 : 1.4)
        }
    }

    private func scheduleDismiss(after seconds: TimeInterval) {
        dismissWork?.cancel()
        let w = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.lastShieldScanEndedAt = CACurrentMediaTime()
            self.scanAttempt = 1
            self.phase = .idle
            self.faceOffset = .zero
            self.faceDetectedInFrame = false
            self.scanProgress = 0
            self.livenessPassed = false
            self.showTouchIDFallback = false
            self.onScanStateChanged?(false)
        }
        dismissWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: w)
    }

    // MARK: - Away Auto-Lock (Presence Guard)

    private func evaluateAwayGuardTick() {
        let s = AppSettings.shared
        guard s.faceScanEnabled, s.faceScanAwayAutoLock else { return }
        guard AVCaptureDevice.authorizationStatus(for: .video) == .authorized else { return }
        guard phase == .idle, !isEnrolling, !isScreenLocked, !isShieldActive, IslandState.shared?.showMirror != true else { return }
        guard awayCountdownSeconds == nil, !awayProbeInFlight else { return }

        let now = CACurrentMediaTime()
        let idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
        let awayDelay = max(15.0, s.faceScanAwayDelay)
        let probeStartIdle = min(15.0, max(5.0, awayDelay * 0.30))
        let probeInterval: TimeInterval = awayDelay <= 35.0 ? 4.0 : 6.0

        // Active keyboard/mouse input means the owner is clearly at the MacBook — zero camera checks.
        if idle < probeStartIdle {
            awayLastPresenceAt = now
            awayMissingSince = nil
            return
        }

        // If we already confirmed the user stepped away and the target delay (minus 3s countdown) elapsed,
        // run one final quick check before triggering the cancelable countdown.
        let triggerThreshold = max(5.0, awayDelay - 3.0)
        let readyToTrigger = (awayMissingSince != nil) && ((now - (awayMissingSince ?? now)) >= triggerThreshold)
        if !readyToTrigger, (now - awayLastProbeAt) < probeInterval {
            return
        }

        awayLastProbeAt = now
        awayProbeInFlight = true
        let gen = bumpSessionGeneration()
        captureQueue.async { [weak self] in
            guard let self, self.currentSessionGeneration() == gen else {
                DispatchQueue.main.async { self?.awayProbeInFlight = false }
                return
            }
            if case .none = self.captureMode {} else {
                DispatchQueue.main.async { self.awayProbeInFlight = false }
                return
            }
            self.lastFrameAnalyzedAt = 0
            let (ok, _) = self.startSessionOnCaptureQueue(mode: .presenceCheck, attachPreview: false)
            guard ok else {
                self.captureMode = .none
                DispatchQueue.main.async { self.awayProbeInFlight = false }
                return
            }
            // Allow 1.1 s for MacBook camera auto-exposure warm-up; stops immediately (~0.25 s) if a face is seen.
            self.captureQueue.asyncAfter(deadline: .now() + 1.15) { [weak self] in
                guard let self, self.currentSessionGeneration() == gen else {
                    DispatchQueue.main.async { self?.awayProbeInFlight = false }
                    return
                }
                if case .presenceCheck = self.captureMode {
                    self.stopSessionOnCaptureQueue()
                    DispatchQueue.main.async {
                        self.awayProbeInFlight = false
                        self.recordAwayAbsence()
                    }
                }
            }
        }
    }

    private func processPresenceFrame(pixelBuffer: CVPixelBuffer) {
        if let face = detectFaceRects(in: pixelBuffer).first, face.boundingBox.width >= 0.065 {
            stopSessionOnCaptureQueue()
            DispatchQueue.main.async {
                self.awayProbeInFlight = false
                self.awayLastPresenceAt = CACurrentMediaTime()
                self.awayMissingSince = nil
            }
        }
    }

    private func processShieldWatchFrame(pixelBuffer: CVPixelBuffer) {
        if let face = detectFaceRects(in: pixelBuffer).first, face.boundingBox.width >= 0.065 {
            stopSessionOnCaptureQueue()
            DispatchQueue.main.async {
                self.shieldProbeInFlight = false
                guard self.isShieldActive, !self.isScreenLocked, self.phase == .idle else { return }
                self.startScan(reason: .unlockShield)
            }
        }
    }

    private func recordAwayAbsence() {
        let s = AppSettings.shared
        guard s.faceScanEnabled, s.faceScanAwayAutoLock else { return }
        let now = CACurrentMediaTime()
        let idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
        if idle < 4.0 {
            awayLastPresenceAt = now
            awayMissingSince = nil
            return
        }
        if awayMissingSince == nil {
            // Anchor absence start to when the user actually stopped using / left the MacBook
            // (never earlier than the last confirmed face presence, so hands-free reading never locks early).
            let idleStart = now - idle
            let lastSeen = awayLastPresenceAt ?? idleStart
            awayMissingSince = max(idleStart, lastSeen)
        }
        let awayDelay = max(15.0, s.faceScanAwayDelay)
        let triggerThreshold = max(5.0, awayDelay - 3.0)
        if let since = awayMissingSince, (now - since) >= triggerThreshold {
            startAwayLockCountdown()
        }
    }

    private func startAwayLockCountdown() {
        cancelAwayCountdown()
        awayCountdownSeconds = 3
        let cancelOnActivity: () -> Void = { [weak self] in
            DispatchQueue.main.async {
                self?.awayLastPresenceAt = CACurrentMediaTime()
                self?.awayMissingSince = nil
                self?.cancelAwayCountdown()
                ActivityCenter.shared.dismiss(id: "facescan.away")
            }
        }
        awayGlobalMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .keyDown, .leftMouseDown]) { _ in
            cancelOnActivity()
        }
        awayLocalMonitor = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .keyDown, .leftMouseDown]) { event in
            cancelOnActivity()
            return event
        }
        postAwayCountdownHUD(seconds: 3)
        let timer = Timer(timeInterval: 1.0, repeats: true) { [weak self] t in
            guard let self else { t.invalidate(); return }
            let recentIdle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
            if recentIdle < 1.0 {
                t.invalidate()
                self.awayLastPresenceAt = CACurrentMediaTime()
                self.awayMissingSince = nil
                self.cancelAwayCountdown()
                ActivityCenter.shared.dismiss(id: "facescan.away")
                return
            }
            let next = (self.awayCountdownSeconds ?? 1) - 1
            if next <= 0 {
                t.invalidate()
                self.cancelAwayCountdown()
                self.awayMissingSince = nil
                ActivityCenter.shared.dismiss(id: "facescan.away")
                if AppSettings.shared.faceScanAwayLockMode == "system" {
                    self.appendAudit(outcome: .awayLocked, reason: "Presence Guard", detail: "Stepped away — MacBook locked")
                    QuickSystem.lockScreen()
                } else {
                    self.appendAudit(outcome: .awayLocked, reason: "Presence Guard", detail: "Stepped away — Privacy Shield active")
                    self.activatePrivacyShield(autoScan: false, enableAutoReturn: true)
                }
            } else {
                self.awayCountdownSeconds = next
                self.postAwayCountdownHUD(seconds: next)
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        awayCountdownTimer = timer
    }

    private func postAwayCountdownHUD(seconds: Int) {
        ActivityCenter.shared.show(LiveActivity(
            id: "facescan.away",
            kind: .custom,
            symbol: "lock.fill",
            title: "Stepping Away",
            subtitle: "Locking Mac in \(seconds)s · move mouse to cancel",
            progress: Double(seconds) / 3.0,
            tint: UI.warning,
            duration: 2.0
        ))
    }

    private func cancelAwayCountdown() {
        awayCountdownTimer?.invalidate()
        awayCountdownTimer = nil
        if let m = awayGlobalMonitor { NSEvent.removeMonitor(m); awayGlobalMonitor = nil }
        if let m = awayLocalMonitor { NSEvent.removeMonitor(m); awayLocalMonitor = nil }
        awayCountdownSeconds = nil
    }

    // MARK: - Keychain Persistence & Audit Log

    @discardableResult
    private func saveProfile(_ profile: StoredFaceProfile) -> Bool {
        guard let data = try? NSKeyedArchiver.archivedData(withRootObject: profile, requiringSecureCoding: true) else {
            return false
        }
        if FaceKeychainStore.save(data) {
            try? FileManager.default.removeItem(at: Self.legacyStorageURL)
            return true
        }
        // Fallback strictly with 0600 permissions if Keychain is unavailable
        let url = Self.legacyStorageURL
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        return false
    }

    private func loadProfile() {
        // Load asynchronously off the main thread so a macOS Keychain ACL prompt or slow securityd
        // response during startup can NEVER freeze the app or block Dynamic Island panels from appearing.
        let legacyURL = Self.legacyStorageURL
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            if let data = FaceKeychainStore.load(),
               let profile = try? NSKeyedUnarchiver.unarchivedObject(ofClass: StoredFaceProfile.self, from: data) {
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.enrolledProfile == nil else { return }
                    self.enrolledProfile = profile
                    self.isEnrolled = true
                    self.storedInKeychain = true
                    self.enrolledDate = profile.enrolledAt
                    self.enrolledSampleCount = profile.observations.count
                    self.syncAwayGuard()
                }
                return
            }
            // Auto-migrate any legacy disk file into macOS Keychain cleanly
            if let data = try? Data(contentsOf: legacyURL),
               let profile = try? NSKeyedUnarchiver.unarchivedObject(ofClass: StoredFaceProfile.self, from: data) {
                let migrated = FaceKeychainStore.save(data)
                if migrated {
                    try? FileManager.default.removeItem(at: legacyURL)
                }
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.enrolledProfile == nil else { return }
                    self.enrolledProfile = profile
                    self.isEnrolled = true
                    self.storedInKeychain = migrated
                    self.enrolledDate = profile.enrolledAt
                    self.enrolledSampleCount = profile.observations.count
                    self.syncAwayGuard()
                }
            }
        }
    }

    private func appendAudit(outcome: FaceSecurityEvent.Outcome, reason: String, detail: String) {
        let entry = FaceSecurityEvent(outcome: outcome, reason: reason, detail: detail)
        auditLog.insert(entry, at: 0)
        if auditLog.count > 12 { auditLog = Array(auditLog.prefix(12)) }
        if let data = try? JSONEncoder().encode(auditLog), let json = String(data: data, encoding: .utf8) {
            UserDefaults.standard.set(json, forKey: Self.auditDefaultsKey)
        }
    }

    private func loadAuditLog() {
        guard let json = UserDefaults.standard.string(forKey: Self.auditDefaultsKey),
              let data = json.data(using: .utf8),
              let items = try? JSONDecoder().decode([FaceSecurityEvent].self, from: data)
        else { return }
        auditLog = items
    }
}
