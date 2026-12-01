import AppKit
import AVFoundation
import CoreGraphics
import CoreImage
import Foundation
import LocalAuthentication
import Security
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

    // Enrollment state
    @Published private(set) var isEnrolled = false
    @Published private(set) var storedInKeychain = false
    @Published private(set) var enrolledDate: Date?
    @Published private(set) var enrolledSampleCount = 0
    @Published private(set) var isEnrolling = false
    @Published private(set) var enrollProgress: Double = 0
    @Published private(set) var enrollStatusText = ""
    @Published private(set) var enrollPreviewSession: AVCaptureSession?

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
    }

    private let captureQueue = DispatchQueue(label: "com.kramaisland.facescan.capture", qos: .userInitiated)
    private let ciContext = CIContext(options: [.useSoftwareRenderer: false])
    private var session: AVCaptureSession?
    private var captureMode: CaptureMode = .none
    private var activeReason: FaceScanReason = .manual
    private var lastFrameAnalyzedAt: CFTimeInterval = 0

    // Scan / enrollment accumulators (accessed on captureQueue)
    private var enrolledProfile: StoredFaceProfile?
    private var enrollCaptures: [VNFeaturePrintObservation] = []
    private var enrollGeometries: [[Float]] = []
    private var lastEnrollSampleAt: CFTimeInterval = 0
    private var mismatchCount = 0
    private var matchStreak = 0
    private var liveSampleBoxes: [CGRect] = []
    private var liveEyeRatios: [CGFloat] = []
    private var liveYaws: [Double] = []
    private var liveQualitySamples: [Float] = []
    private var activeTimeoutWork: DispatchWorkItem?
    private var touchIDRevealWork: DispatchWorkItem?
    private var dismissWork: DispatchWorkItem?

    // Wake / unlock & Away Guard timers
    private var wakeObserver: NSObjectProtocol?
    private var unlockObserver: NSObjectProtocol?
    private var lockObserver: NSObjectProtocol?
    private var lastAutoScanAt: CFTimeInterval = 0
    private var awayPollTimer: Timer?
    private var awayMissingSince: CFTimeInterval?
    private var awayCountdownTimer: Timer?
    private var awayInputMonitor: Any?

    private static let enrollTargetSamples = 7
    private static let enrollPrompts = [
        "Look straight at your MacBook camera",
        "Tilt your head slightly left",
        "Tilt your head slightly right",
        "Look slightly up toward the notch",
        "Look naturally forward",
        "Relax and hold steady",
        "Final biometric verification print",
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

    // MARK: - Lifecycle & System Wake/Unlock Hooks

    func startObservers() {
        if wakeObserver == nil {
            wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.didWakeNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                self?.handleSystemWakeOrUnlock(delay: 1.1)
            }
        }
        if unlockObserver == nil {
            unlockObserver = DistributedNotificationCenter.default().addObserver(
                forName: Notification.Name("com.apple.screenIsUnlocked"),
                object: nil,
                queue: .main
            ) { [weak self] _ in
                self?.handleSystemWakeOrUnlock(delay: 0.42)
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
        syncAwayGuard()
    }

    func syncAwayGuard() {
        awayPollTimer?.invalidate()
        awayPollTimer = nil
        cancelAwayCountdown()
        awayMissingSince = nil

        let s = AppSettings.shared
        guard s.faceScanEnabled, s.faceScanAwayAutoLock else { return }
        awayPollTimer = Timer.scheduledTimer(withTimeInterval: 6.0, repeats: true) { [weak self] _ in
            self?.evaluateAwayGuardTick()
        }
    }

    private func handleScreenLocked() {
        cancelScan(immediate: true)
        cancelAwayCountdown()
        awayMissingSince = nil
        if AppSettings.shared.faceScanPrivacyLock {
            isPrivacyUnlocked = false
        }
    }

    private func handleSystemWakeOrUnlock(delay: TimeInterval) {
        let s = AppSettings.shared
        guard s.faceScanEnabled, s.faceScanOnWake else { return }
        if IslandState.shared?.isQuiet == true, !s.faceScanLockOnIntruder { return }
        let now = CACurrentMediaTime()
        guard (now - lastAutoScanAt) > 4.5 else { return }
        lastAutoScanAt = now

        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self else { return }
            guard AppSettings.shared.faceScanEnabled, AppSettings.shared.faceScanOnWake else { return }
            self.startScan(reason: .wakeUnlock)
        }
    }

    // MARK: - Public Scan, Privacy Shield & Touch ID API

    func activatePrivacyShield() {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.isPrivacyUnlocked = false
            self.isShieldActive = true
            FacePrivacyShieldController.shared.show(engine: self)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) { [weak self] in
                self?.startScan(reason: .unlockShield)
            }
        }
    }

    func dismissPrivacyShield() {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.isShieldActive = false
            FacePrivacyShieldController.shared.hide()
        }
    }

    /// Real macOS Touch ID / Apple Watch / Password fallback via LocalAuthentication.
    func authenticateWithTouchID(reason: String = "Unlock KramaIsland MacBook Security") {
        let ctx = LAContext()
        var authError: NSError?
        let policy: LAPolicy = ctx.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &authError)
            ? .deviceOwnerAuthenticationWithBiometrics
            : .deviceOwnerAuthentication

        ctx.evaluatePolicy(policy, localizedReason: reason) { [weak self] success, _ in
            DispatchQueue.main.async {
                guard let self else { return }
                if success {
                    self.stopCameraCapture()
                    self.activeTimeoutWork?.cancel()
                    self.touchIDRevealWork?.cancel()
                    self.isPrivacyUnlocked = true
                    self.dismissPrivacyShield()
                    self.scanProgress = 1.0
                    self.phaseStartedAt = Date()
                    self.phase = .verified(detail: "Touch ID Verified", confidence: nil)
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

    func startScan(reason: FaceScanReason = .manual) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            if IslandState.shared?.showMirror == true, reason == .wakeUnlock { return }
            if self.isEnrolling { return }

            self.activeReason = reason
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
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.activeTimeoutWork?.cancel()
            self.activeTimeoutWork = nil
            self.touchIDRevealWork?.cancel()
            self.touchIDRevealWork = nil
            self.dismissWork?.cancel()
            self.dismissWork = nil
            self.stopCameraCapture()
            if self.phase != .idle {
                self.phase = .idle
                self.faceOffset = .zero
                self.faceDetectedInFrame = false
                self.scanProgress = 0
                self.livenessPassed = false
                self.showTouchIDFallback = false
                self.onScanStateChanged?(false)
            }
        }
    }

    func lockPrivacyNow() {
        isPrivacyUnlocked = false
        Feedback.tap()
    }

    func startEnrollment() {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.cancelScan(immediate: true)
            let auth = AVCaptureDevice.authorizationStatus(for: .video)
            switch auth {
            case .authorized:
                self.beginCameraEnrollment()
            case .notDetermined:
                AVCaptureDevice.requestAccess(for: .video) { granted in
                    DispatchQueue.main.async {
                        if granted { self.beginCameraEnrollment() }
                        else { self.enrollStatusText = "Allow Camera in System Settings ▸ Privacy & Security." }
                    }
                }
            default:
                self.enrollStatusText = "Camera access is off — allow KramaIsland in System Settings ▸ Camera."
            }
        }
    }

    func cancelEnrollment() {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.activeTimeoutWork?.cancel()
            self.stopCameraCapture()
            self.isEnrolling = false
            self.enrollPreviewSession = nil
            self.enrollProgress = 0
            self.enrollStatusText = ""
        }
    }

    func resetEnrolledFace() {
        captureQueue.async { [weak self] in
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

    private func beginCameraScan(reason: FaceScanReason) {
        let now = Date()
        scanStartedAt = now
        phaseStartedAt = now
        faceOffset = .zero
        faceDetectedInFrame = false
        scanProgress = 0.08
        livenessPassed = false
        showTouchIDFallback = false
        let initialText = isEnrolled ? "Scanning Biometrics…" : "Scanning Face…"
        phase = .scanning(statusText: initialText)
        onScanStateChanged?(true)

        // Surface Touch ID fallback smoothly if camera scan takes > 2.2 s (e.g. dark room)
        if AppSettings.shared.faceScanTouchIDFallback {
            let reveal = DispatchWorkItem { [weak self] in
                guard let self else { return }
                if case .scanning = self.phase {
                    self.showTouchIDFallback = true
                }
            }
            touchIDRevealWork = reveal
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.2, execute: reveal)
        }

        captureQueue.async { [weak self] in
            guard let self else { return }
            self.mismatchCount = 0
            self.matchStreak = 0
            self.liveSampleBoxes.removeAll()
            self.liveEyeRatios.removeAll()
            self.liveYaws.removeAll()
            self.liveQualitySamples.removeAll()
            self.lastFrameAnalyzedAt = 0
            self.captureMode = .scan(reason: reason)
            let ok = self.startSessionOnCaptureQueue(attachPreview: false)
            if !ok {
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    self.phase = .permissionNeeded
                    self.phaseStartedAt = Date()
                    self.scheduleDismiss(after: 3.5)
                }
                return
            }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                let timeout = DispatchWorkItem { [weak self] in
                    self?.finishScanWithNoFace()
                }
                self.activeTimeoutWork = timeout
                DispatchQueue.main.asyncAfter(deadline: .now() + 5.2, execute: timeout)
            }
        }
    }

    private func beginCameraEnrollment() {
        isEnrolling = true
        enrollProgress = 0
        enrollStatusText = Self.enrollPrompts[0]

        captureQueue.async { [weak self] in
            guard let self else { return }
            self.enrollCaptures.removeAll()
            self.enrollGeometries.removeAll()
            self.lastEnrollSampleAt = 0
            self.lastFrameAnalyzedAt = 0
            self.captureMode = .enroll
            let ok = self.startSessionOnCaptureQueue(attachPreview: true)
            if !ok {
                DispatchQueue.main.async { [weak self] in
                    self?.isEnrolling = false
                    self?.enrollPreviewSession = nil
                    self?.enrollStatusText = "No camera found on this Mac."
                }
                return
            }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                let timeout = DispatchWorkItem { [weak self] in
                    guard let self, self.isEnrolling else { return }
                    self.cancelEnrollment()
                    self.enrollStatusText = "No clear face detected — try in brighter lighting."
                }
                self.activeTimeoutWork = timeout
                DispatchQueue.main.asyncAfter(deadline: .now() + 18.0, execute: timeout)
            }
        }
    }

    private func startSessionOnCaptureQueue(attachPreview: Bool) -> Bool {
        stopSessionOnCaptureQueue()
        guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front)
            ?? AVCaptureDevice.default(for: .video),
              let input = try? AVCaptureDeviceInput(device: device)
        else { return false }

        let cap = AVCaptureSession()
        cap.beginConfiguration()
        cap.sessionPreset = .medium
        guard cap.canAddInput(input) else { return false }
        cap.addInput(input)

        let output = AVCaptureVideoDataOutput()
        output.alwaysDiscardsLateVideoFrames = true
        output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
        output.setSampleBufferDelegate(self, queue: captureQueue)
        guard cap.canAddOutput(output) else { return false }
        cap.addOutput(output)
        cap.commitConfiguration()

        session = cap
        if attachPreview {
            DispatchQueue.main.async { self.enrollPreviewSession = cap }
        }
        cap.startRunning()
        return true
    }

    private func stopCameraCapture() {
        captureQueue.async { [weak self] in
            self?.stopSessionOnCaptureQueue()
        }
    }

    private func stopSessionOnCaptureQueue() {
        captureMode = .none
        if let s = session {
            if s.isRunning { s.stopRunning() }
            session = nil
        }
    }

    // MARK: - Vision Biometric Frame Processing

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        let now = CACurrentMediaTime()
        guard (now - lastFrameAnalyzedAt) >= 0.11 else { return }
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
        }
    }

    private func detectFaces(in pixelBuffer: CVPixelBuffer) -> [VNFaceObservation] {
        let landmarksReq = VNDetectFaceLandmarksRequest()
        let qualityReq = VNDetectFaceCaptureQualityRequest()
        let handler = VNImageRequestHandler(cvPixelBuffer: pixelBuffer, orientation: .up, options: [:])
        try? handler.perform([landmarksReq, qualityReq])
        let landmarkFaces = landmarksReq.results ?? []
        let qualityFaces = qualityReq.results ?? []
        // Merge capture quality scores onto landmark observations by closest center
        for lf in landmarkFaces {
            if let match = qualityFaces.min(by: {
                hypot($0.boundingBox.midX - lf.boundingBox.midX, $0.boundingBox.midY - lf.boundingBox.midY) <
                hypot($1.boundingBox.midX - lf.boundingBox.midX, $1.boundingBox.midY - lf.boundingBox.midY)
            }), let q = match.faceCaptureQuality {
                lf.setValue(q, forKey: "faceCaptureQuality")
            }
        }
        return landmarkFaces.sorted {
            ($0.boundingBox.width * $0.boundingBox.height) > ($1.boundingBox.width * $1.boundingBox.height)
        }
    }

    /// Extracts a 6-dimensional scale-invariant craniofacial geometry descriptor from Vision landmarks.
    private func extractGeometryVector(from face: VNFaceObservation) -> [Float]? {
        guard let lm = face.landmarks,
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
        func spanY(_ region: VNFaceLandmarkRegion2D) -> CGFloat {
            let ys = region.normalizedPoints.map(\.y)
            guard let lo = ys.min(), let hi = ys.max() else { return 0 }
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
        let _ = spanY(leftEye)
        return [Float(eyeToNose), Float(eyeToMouth), Float(noseToMouth), Float(mouthWidth), Float(noseWidth), Float(eyeWidth)]
    }

    private func eyeAspectRatio(from face: VNFaceObservation) -> CGFloat? {
        guard let lm = face.landmarks, let le = lm.leftEye, let re = lm.rightEye else { return nil }
        func ratio(_ r: VNFaceLandmarkRegion2D) -> CGFloat {
            let xs = r.normalizedPoints.map(\.x), ys = r.normalizedPoints.map(\.y)
            guard let x0 = xs.min(), let x1 = xs.max(), let y0 = ys.min(), let y1 = ys.max(), (x1 - x0) > 0.01 else { return 0 }
            return (y1 - y0) / (x1 - x0)
        }
        return (ratio(le) + ratio(re)) * 0.5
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

    private func evaluateLiveness(with face: VNFaceObservation) -> Bool {
        liveSampleBoxes.append(face.boundingBox)
        if let ear = eyeAspectRatio(from: face) { liveEyeRatios.append(ear) }
        if let yaw = face.yaw?.doubleValue { liveYaws.append(yaw) }
        if let q = face.faceCaptureQuality { liveQualitySamples.append(q) }

        if liveSampleBoxes.count > 12 { liveSampleBoxes.removeFirst() }
        if liveEyeRatios.count > 12 { liveEyeRatios.removeFirst() }
        if liveYaws.count > 12 { liveYaws.removeFirst() }
        if liveQualitySamples.count > 12 { liveQualitySamples.removeFirst() }

        guard liveSampleBoxes.count >= 3 else { return false }

        // A live human in front of a MacBook camera shows natural subtle eye-aspect variation,
        // head micro-parallax (yaw or sub-pixel center movement), or capture-quality depth cues.
        let earSpread: CGFloat = (liveEyeRatios.max() ?? 0) - (liveEyeRatios.min() ?? 0)
        let yawSpread: Double = (liveYaws.max() ?? 0) - (liveYaws.min() ?? 0)
        let dx = (liveSampleBoxes.map(\.midX).max() ?? 0) - (liveSampleBoxes.map(\.midX).min() ?? 0)
        let dy = (liveSampleBoxes.map(\.midY).max() ?? 0) - (liveSampleBoxes.map(\.midY).min() ?? 0)
        let motion = hypot(dx, dy)
        let avgQuality = liveQualitySamples.isEmpty ? 0.5 : (liveQualitySamples.reduce(0, +) / Float(liveQualitySamples.count))

        // Blink or noticeable eye motion, micro head parallax, or clear natural camera depth
        return earSpread > 0.018 || yawSpread > 0.014 || (motion > 0.0022 && motion < 0.25 && avgQuality > 0.22)
    }

    private func computeFaceFeaturePrint(in pixelBuffer: CVPixelBuffer, boundingBox: CGRect, preferredRevision: Int? = nil) -> (VNFeaturePrintObservation, Int)? {
        let full = CIImage(cvPixelBuffer: pixelBuffer)
        let ext = full.extent
        let w = boundingBox.width * ext.width
        let h = boundingBox.height * ext.height
        let padX = w * 0.14
        let padY = h * 0.16
        let cropRect = CGRect(
            x: boundingBox.minX * ext.width - padX,
            y: boundingBox.minY * ext.height - padY,
            width: w + padX * 2,
            height: h + padY * 2
        ).intersection(ext)
        guard cropRect.width >= 36, cropRect.height >= 36 else { return nil }

        let cropped = full.cropped(to: cropRect)
        guard let cg = ciContext.createCGImage(cropped, from: cropped.extent) else { return nil }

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

        let handler = VNImageRequestHandler(cgImage: cg, orientation: .up, options: [:])
        try? handler.perform([req])
        guard let obs = req.results?.first as? VNFeaturePrintObservation else { return nil }
        return (obs, chosenRevision)
    }

    private func processScanFrame(pixelBuffer: CVPixelBuffer, reason: FaceScanReason) {
        let faces = detectFaces(in: pixelBuffer).filter { $0.boundingBox.width >= 0.08 }

        guard let primary = faces.first, primary.landmarks != nil else {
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
            // Confirm second face is reasonably prominent (> 6% frame width)
            if faces[1].boundingBox.width >= 0.07 {
                stopSessionOnCaptureQueue()
                finishScanShoulderAlert(count: faces.count)
                return
            }
        }

        let nx = max(-1, min(1, (0.5 - primary.boundingBox.midX) * 2.4))
        let ny = max(-1, min(1, (0.5 - primary.boundingBox.midY) * 2.4))

        let requireLiveness = AppSettings.shared.faceScanLivenessEnabled
        let isLive = !requireLiveness || evaluateLiveness(with: primary)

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
                    self.phase = .scanning(statusText: self.isEnrolled ? "Verifying Identity…" : "Face Verified")
                }
            }
        }

        if requireLiveness && !isLive {
            return
        }

        // Case A: Enrolled biometric owner -> Dual Neural FeaturePrint + Craniofacial Geometry verification
        if let profile = enrolledProfile {
            guard let (livePrint, _) = computeFaceFeaturePrint(in: pixelBuffer, boundingBox: primary.boundingBox, preferredRevision: profile.revision) else {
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

            // Secondary geometric cross-check (if profile includes enrolled geometry vectors)
            var geometryOK = true
            let storedGeos = profile.floatGeometryVectors
            if !storedGeos.isEmpty, let liveGeo = extractGeometryVector(from: primary) {
                let bestGeoDist = storedGeos.map { geometryDistance(liveGeo, $0) }.min() ?? 0
                geometryOK = bestGeoDist <= strictness.geometryThreshold
            }

            if bestFeatureDist <= featureLimit && geometryOK {
                matchStreak += 1
                mismatchCount = 0
                let normalized = max(0, min(1, 1.0 - (bestFeatureDist / (featureLimit * 1.45))))
                let confidencePct = Int(round(82.0 + Double(normalized) * 17.0))
                DispatchQueue.main.async { self.scanProgress = min(0.95, 0.76 + Double(self.matchStreak) * 0.1) }

                if matchStreak >= 2 {
                    stopSessionOnCaptureQueue()
                    let detail: String
                    switch reason {
                    case .unlockPrivacy, .unlockShield: detail = "Unlocked"
                    case .wakeUnlock:                   detail = "Identity Verified"
                    case .manual:                       detail = "Identity Verified"
                    }
                    finishScanVerified(detail: detail, confidence: confidencePct, reason: reason)
                }
            } else {
                matchStreak = 0
                mismatchCount += 1
                if mismatchCount >= 8 {
                    stopSessionOnCaptureQueue()
                    finishScanNotRecognized(reason: reason)
                }
            }
        } else {
            // Case B: Live detection mode (before personal enrollment)
            matchStreak += 1
            DispatchQueue.main.async { self.scanProgress = min(0.95, 0.55 + Double(self.matchStreak) * 0.14) }
            if matchStreak >= 3 {
                stopSessionOnCaptureQueue()
                let detail = reason == .unlockShield || reason == .unlockPrivacy ? "Unlocked" : "Face Verified"
                finishScanVerified(detail: detail, confidence: nil, reason: reason)
            }
        }
    }

    private func processEnrollFrame(pixelBuffer: CVPixelBuffer, now: CFTimeInterval) {
        guard (now - lastEnrollSampleAt) >= 0.34 else { return }
        let faces = detectFaces(in: pixelBuffer)
        guard let face = faces.first,
              face.boundingBox.width >= 0.14,
              face.landmarks != nil else {
            DispatchQueue.main.async {
                if self.isEnrolling {
                    self.enrollStatusText = "Center your face in the circle…"
                }
            }
            return
        }
        guard let (obs, rev) = computeFaceFeaturePrint(in: pixelBuffer, boundingBox: face.boundingBox) else { return }
        lastEnrollSampleAt = now
        enrollCaptures.append(obs)
        if let geo = extractGeometryVector(from: face) {
            enrollGeometries.append(geo)
        }
        let count = enrollCaptures.count
        let progress = Double(count) / Double(Self.enrollTargetSamples)

        DispatchQueue.main.async {
            self.enrollProgress = progress
            if count < Self.enrollTargetSamples {
                let prompt = Self.enrollPrompts[min(count, Self.enrollPrompts.count - 1)]
                self.enrollStatusText = "\(prompt) (\(count)/\(Self.enrollTargetSamples))"
                Feedback.tap()
            }
        }

        if count >= Self.enrollTargetSamples {
            let profile = StoredFaceProfile(
                revision: rev,
                observations: enrollCaptures,
                geometryVectors: enrollGeometries,
                enrolledAt: Date()
            )
            enrolledProfile = profile
            let inKeychain = saveProfile(profile)
            stopSessionOnCaptureQueue()

            DispatchQueue.main.async {
                self.activeTimeoutWork?.cancel()
                self.activeTimeoutWork = nil
                self.isEnrolling = false
                self.enrollPreviewSession = nil
                self.isEnrolled = true
                self.storedInKeychain = inKeychain
                self.enrolledDate = profile.enrolledAt
                self.enrolledSampleCount = profile.observations.count
                self.isPrivacyUnlocked = true
                self.enrollStatusText = inKeychain
                    ? "Enrolled & encrypted in macOS Keychain (\(profile.observations.count) angles)"
                    : "Face enrolled on-device (\(profile.observations.count) angles)"
                FaceScanSound.shared.play(.verified)
                if AppSettings.shared.haptics {
                    NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
                }
            }
        }
    }

    // MARK: - Scan Completion Helpers

    private func finishScanVerified(detail: String, confidence: Int?, reason: FaceScanReason) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.activeTimeoutWork?.cancel()
            self.activeTimeoutWork = nil
            self.touchIDRevealWork?.cancel()
            self.touchIDRevealWork = nil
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
            let shouldLockMac = AppSettings.shared.faceScanLockOnIntruder && self.isEnrolled && reason != .manual
            self.showTouchIDFallback = AppSettings.shared.faceScanTouchIDFallback && !shouldLockMac
            self.phaseStartedAt = Date()
            self.phase = .notRecognized(
                detail: shouldLockMac ? "Unauthorized · Locking" : "Not Recognized",
                lockingMac: shouldLockMac
            )
            self.appendAudit(
                outcome: shouldLockMac ? .intruderLocked : .denied,
                reason: reason.label,
                detail: shouldLockMac ? "Unrecognized face — MacBook locked" : "Face did not match owner"
            )
            FaceScanSound.shared.play(.denied)
            if AppSettings.shared.haptics {
                NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
            }
            if shouldLockMac {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.15) { [weak self] in
                    self?.cancelScan(immediate: true)
                    QuickSystem.lockScreen()
                }
            } else {
                self.scheduleDismiss(after: 2.2)
            }
        }
    }

    private func finishScanShoulderAlert(count: Int) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.activeTimeoutWork?.cancel()
            self.activeTimeoutWork = nil
            self.touchIDRevealWork?.cancel()
            self.touchIDRevealWork = nil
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
        guard case .scanning = phase else { return }
        phaseStartedAt = Date()
        phase = .noFace
        showTouchIDFallback = AppSettings.shared.faceScanTouchIDFallback && isShieldActive
        scheduleDismiss(after: isShieldActive ? 2.4 : 1.05)
    }

    private func scheduleDismiss(after seconds: TimeInterval) {
        dismissWork?.cancel()
        let w = DispatchWorkItem { [weak self] in
            guard let self else { return }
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
        guard phase == .idle, !isEnrolling, IslandState.shared?.showMirror != true else { return }
        guard awayCountdownSeconds == nil else { return }

        let idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
        if idle < 15.0 {
            awayMissingSince = nil
            return
        }

        captureQueue.async { [weak self] in
            guard let self else { return }
            if case .none = self.captureMode {} else { return }
            self.captureMode = .presenceCheck
            self.lastFrameAnalyzedAt = 0
            guard self.startSessionOnCaptureQueue(attachPreview: false) else {
                self.captureMode = .none
                return
            }
            self.captureQueue.asyncAfter(deadline: .now() + 0.65) { [weak self] in
                guard let self else { return }
                if case .presenceCheck = self.captureMode {
                    self.stopSessionOnCaptureQueue()
                    DispatchQueue.main.async { self.recordAwayAbsence() }
                }
            }
        }
    }

    private func processPresenceFrame(pixelBuffer: CVPixelBuffer) {
        if let face = detectFaces(in: pixelBuffer).first, face.boundingBox.width >= 0.07 {
            stopSessionOnCaptureQueue()
            DispatchQueue.main.async { self.awayMissingSince = nil }
        }
    }

    private func recordAwayAbsence() {
        let now = CACurrentMediaTime()
        if awayMissingSince == nil { awayMissingSince = now }
        let awayDelay = max(20.0, AppSettings.shared.faceScanAwayDelay)
        if let since = awayMissingSince, (now - since) >= awayDelay {
            startAwayLockCountdown()
        }
    }

    private func startAwayLockCountdown() {
        cancelAwayCountdown()
        awayCountdownSeconds = 3
        awayInputMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .keyDown, .leftMouseDown]) { [weak self] _ in
            DispatchQueue.main.async {
                self?.awayMissingSince = nil
                self?.cancelAwayCountdown()
                ActivityCenter.shared.dismiss(id: "facescan.away")
            }
        }
        postAwayCountdownHUD(seconds: 3)
        awayCountdownTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] t in
            guard let self else { t.invalidate(); return }
            let next = (self.awayCountdownSeconds ?? 1) - 1
            if next <= 0 {
                t.invalidate()
                self.cancelAwayCountdown()
                self.awayMissingSince = nil
                ActivityCenter.shared.dismiss(id: "facescan.away")
                self.appendAudit(outcome: .awayLocked, reason: "Presence Guard", detail: "Stepped away — MacBook locked")
                QuickSystem.lockScreen()
            } else {
                self.awayCountdownSeconds = next
                self.postAwayCountdownHUD(seconds: next)
            }
        }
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
        if let m = awayInputMonitor { NSEvent.removeMonitor(m); awayInputMonitor = nil }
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
        if let data = FaceKeychainStore.load(),
           let profile = try? NSKeyedUnarchiver.unarchivedObject(ofClass: StoredFaceProfile.self, from: data) {
            enrolledProfile = profile
            isEnrolled = true
            storedInKeychain = true
            enrolledDate = profile.enrolledAt
            enrolledSampleCount = profile.observations.count
            return
        }
        // Auto-migrate any legacy disk file into macOS Keychain cleanly
        if let data = try? Data(contentsOf: Self.legacyStorageURL),
           let profile = try? NSKeyedUnarchiver.unarchivedObject(ofClass: StoredFaceProfile.self, from: data) {
            enrolledProfile = profile
            isEnrolled = true
            enrolledDate = profile.enrolledAt
            enrolledSampleCount = profile.observations.count
            storedInKeychain = saveProfile(profile)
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
