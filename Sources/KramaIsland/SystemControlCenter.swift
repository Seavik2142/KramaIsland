import AppKit
import CoreGraphics
import Darwin
import Foundation
import IOBluetooth
import IOKit
import IOKit.pwr_mgt
import SwiftUI
import SystemConfiguration

// MARK: - Native System Power, Capture & Deep Links

extension QuickSystem {
    /// Puts the Mac to sleep immediately using native IOKit power management, with `pmset sleepnow` fallback.
    static func sleepMac() {
        let port = IOPMFindPowerManagement(mach_port_t(MACH_PORT_NULL))
        if port != 0 {
            let kr = IOPMSleepSystem(port)
            IOServiceClose(port)
            if kr == kIOReturnSuccess { return }
        }
        DispatchQueue.global(qos: .userInitiated).async {
            _ = run("/usr/bin/pmset", ["sleepnow"])
        }
    }

    /// True when the main display is actively mirroring another display (AirPlay / HDMI mirror).
    static var isScreenMirroringActive: Bool {
        CGDisplayIsInMirrorSet(CGMainDisplayID()) != 0
    }

    static func openScreenMirroringSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Displays-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }

    static func openVPNSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Network-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }

    /// Launches macOS's native interactive area screenshot (`screencapture -i`) saving to Desktop
    /// just like ⌘⇧4, after a brief delay so the Control Center closes out of the capture frame.
    static func captureInteractiveScreenshot() {
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        let filename = "Screenshot \(df.string(from: Date())).png"
        let desktop = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Desktop")
        let target = desktop.appendingPathComponent(filename).path

        DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + 0.22) {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            p.arguments = ["-i", "-x", target]
            try? p.run()
        }
    }

    /// Launches macOS's native Screenshot & Screen Recording floating toolbar (`Screenshot.app` / `⌘⇧5`).
    static func openScreenRecordingToolbar() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) {
            let appURL = URL(fileURLWithPath: "/System/Library/CoreServices/Applications/Screenshot.app")
            if FileManager.default.fileExists(atPath: appURL.path) {
                NSWorkspace.shared.openApplication(at: appURL, configuration: NSWorkspace.OpenConfiguration())
            } else if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.screenshot.launcher") {
                NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
            }
        }
    }
}

// MARK: - Display Brightness Controller (Native DisplayServices + IOKit Fallback)

final class DisplayBrightnessController: ObservableObject {
    static let shared = DisplayBrightnessController()

    @Published private(set) var isSupported: Bool = false
    @Published private(set) var brightness: Double = 0.5

    private typealias GetBrightnessFn = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
    private typealias SetBrightnessFn = @convention(c) (CGDirectDisplayID, Float) -> Int32

    private var getFn: GetBrightnessFn?
    private var setFn: SetBrightnessFn?
    private var targetDisplayID: CGDirectDisplayID = CGMainDisplayID()

    private init() {
        if let handle = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_LAZY) {
            if let g = dlsym(handle, "DisplayServicesGetBrightness") {
                getFn = unsafeBitCast(g, to: GetBrightnessFn.self)
            }
            if let s = dlsym(handle, "DisplayServicesSetBrightness") {
                setFn = unsafeBitCast(s, to: SetBrightnessFn.self)
            }
        }
        refresh()
    }

    /// Picks the built-in display first (always supports native brightness), else active/main display.
    private func resolveControllableDisplay() -> (CGDirectDisplayID, Float)? {
        guard let getFn else { return nil }
        var candidates: [CGDirectDisplayID] = []
        for screen in NSScreen.screens {
            let id = screen.displayID
            if CGDisplayIsBuiltin(id) != 0 {
                candidates.insert(id, at: 0)
            } else {
                candidates.append(id)
            }
        }
        if !candidates.contains(CGMainDisplayID()) {
            candidates.append(CGMainDisplayID())
        }
        for id in candidates {
            var val: Float = -1
            if getFn(id, &val) == 0, val >= 0, val <= 1.05 {
                return (id, min(max(val, 0), 1))
            }
        }
        return nil
    }

    func refresh() {
        if let (id, val) = resolveControllableDisplay() {
            targetDisplayID = id
            isSupported = (setFn != nil)
            brightness = Double(val)
        } else {
            isSupported = false
        }
    }

    func setBrightness(_ value: Double) {
        let clamped = min(max(value, 0.02), 1.0)
        brightness = clamped
        guard let setFn else { return }
        _ = setFn(targetDisplayID, Float(clamped))
    }
}

// MARK: - Keyboard Backlight Controller (Native Apple Silicon CoreBrightness)

final class KeyboardBacklightController: ObservableObject {
    static let shared = KeyboardBacklightController()

    @Published private(set) var isSupported: Bool = false
    @Published private(set) var brightness: Double = 0.0

    private typealias GetKbFn = @convention(c) (AnyObject, Selector, UInt64) -> Float
    private typealias SetKbFn = @convention(c) (AnyObject, Selector, Float, UInt64) -> Bool

    private var client: AnyObject?
    private let getSel = NSSelectorFromString("brightnessForKeyboard:")
    private let setSel = NSSelectorFromString("setBrightness:forKeyboard:")
    private var getImp: GetKbFn?
    private var setImp: SetKbFn?
    private let keyboardID: UInt64 = 1

    private init() {
        if dlopen("/System/Library/PrivateFrameworks/CoreBrightness.framework/CoreBrightness", RTLD_LAZY) != nil,
           let cls = NSClassFromString("KeyboardBrightnessClient") as? NSObject.Type {
            let instance = cls.init()
            if instance.responds(to: getSel), instance.responds(to: setSel) {
                client = instance
                getImp = unsafeBitCast(instance.method(for: getSel), to: GetKbFn.self)
                setImp = unsafeBitCast(instance.method(for: setSel), to: SetKbFn.self)
            }
        }
        refresh()
    }

    func refresh() {
        guard let client, let getImp else {
            isSupported = false
            return
        }
        let val = getImp(client, getSel, keyboardID)
        if val >= 0, val <= 1.05 {
            isSupported = true
            brightness = Double(min(max(val, 0), 1))
        } else {
            isSupported = false
        }
    }

    func setBrightness(_ value: Double) {
        let clamped = min(max(value, 0.0), 1.0)
        brightness = clamped
        guard let client, let setImp else { return }
        _ = setImp(client, setSel, Float(clamped), keyboardID)
    }
}

// MARK: - Bluetooth Toggle & Connected Devices Manager (Native IOBluetooth)

struct BluetoothDeviceItem: Identifiable, Equatable {
    let id: String              // normalized addressString
    let name: String
    let isConnected: Bool
    let symbol: String
    let batteryPercent: Int?
}

final class BluetoothControlManager: ObservableObject {
    static let shared = BluetoothControlManager()

    @Published private(set) var isPoweredOn: Bool = false
    @Published private(set) var canTogglePower: Bool = false
    @Published private(set) var devices: [BluetoothDeviceItem] = []
    @Published private(set) var busyDeviceID: String? = nil

    private typealias GetPowerFn = @convention(c) () -> Int32
    private typealias SetPowerFn = @convention(c) (Int32) -> Void

    private var getPowerFn: GetPowerFn?
    private var setPowerFn: SetPowerFn?
    private let workQueue = DispatchQueue(label: "com.kramaisland.bluetooth.ctrl", qos: .userInitiated)

    var connectedCount: Int { devices.filter(\.isConnected).count }

    var statusText: String {
        guard isPoweredOn else { return "Off" }
        let count = connectedCount
        if count == 1, let first = devices.first(where: \.isConnected) {
            return first.name
        }
        return count > 0 ? "\(count) Connected" : "On"
    }

    private init() {
        if let handle = dlopen("/System/Library/Frameworks/IOBluetooth.framework/IOBluetooth", RTLD_LAZY) {
            if let g = dlsym(handle, "IOBluetoothPreferenceGetControllerPowerState") {
                getPowerFn = unsafeBitCast(g, to: GetPowerFn.self)
            }
            if let s = dlsym(handle, "IOBluetoothPreferenceSetControllerPowerState") {
                setPowerFn = unsafeBitCast(s, to: SetPowerFn.self)
            }
        }
        canTogglePower = (setPowerFn != nil)
        refresh()
    }

    func refresh() {
        workQueue.async { [weak self] in
            guard let self else { return }
            let powered: Bool
            if let getPowerFn = self.getPowerFn {
                powered = getPowerFn() != 0
            } else {
                powered = (IOBluetoothHostController.default()?.powerState == kBluetoothHCIPowerStateON)
            }

            let rawPaired = (IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice]) ?? []
            var items: [BluetoothDeviceItem] = rawPaired.compactMap { dev in
                guard let addr = dev.addressString, !addr.isEmpty else { return nil }
                let name = (dev.name?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 } ?? addr
                let connected = dev.isConnected()
                let symbol = Self.symbolForDevice(dev, name: name)
                return BluetoothDeviceItem(
                    id: addr,
                    name: name,
                    isConnected: connected,
                    symbol: symbol,
                    batteryPercent: nil
                )
            }
            items.sort { lhs, rhs in
                if lhs.isConnected != rhs.isConnected { return lhs.isConnected }
                return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
            }

            DispatchQueue.main.async {
                self.isPoweredOn = powered
                self.devices = items
            }
        }
    }

    func togglePower() {
        guard let setPowerFn else {
            PrivacyPane.open(PrivacyPane.bluetooth)
            return
        }
        let targetOn = !isPoweredOn
        isPoweredOn = targetOn
        workQueue.async { [weak self] in
            setPowerFn(targetOn ? 1 : 0)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.75) {
                self?.refresh()
            }
        }
    }

    func toggleConnection(for item: BluetoothDeviceItem) {
        guard busyDeviceID == nil else { return }
        busyDeviceID = item.id
        workQueue.async { [weak self] in
            guard let self else { return }
            if let paired = IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice],
               let dev = paired.first(where: { $0.addressString == item.id }) {
                if dev.isConnected() {
                    _ = dev.closeConnection()
                } else {
                    _ = dev.openConnection()
                }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.65) {
                self.busyDeviceID = nil
                self.refresh()
            }
        }
    }

    private static func symbolForDevice(_ device: IOBluetoothDevice, name: String) -> String {
        let lower = name.lowercased()
        if lower.contains("airpods max") { return "airpodsmax" }
        if lower.contains("airpods pro") { return "airpodspro" }
        if lower.contains("airpods") { return "airpods" }
        if lower.contains("beats") || lower.contains("headphone") || lower.contains("bose") || lower.contains("sony") || lower.contains("wh-") {
            return "headphones"
        }
        if lower.contains("speaker") || lower.contains("homepod") || lower.contains("jbl") || lower.contains("marshall") {
            return "hifispeaker.fill"
        }
        if lower.contains("mouse") || lower.contains("mx master") || lower.contains("trackpad") {
            return "computermouse.fill"
        }
        if lower.contains("keyboard") || lower.contains("keychron") {
            return "keyboard.fill"
        }
        if lower.contains("iphone") { return "iphone" }
        if lower.contains("ipad") { return "ipad" }
        if lower.contains("controller") || lower.contains("dualsense") || lower.contains("xbox") {
            return "gamecontroller.fill"
        }
        let major = device.deviceClassMajor
        if major == kBluetoothDeviceClassMajorAudio { return "headphones" }
        if major == kBluetoothDeviceClassMajorPeripheral { return "computermouse.fill" }
        return "dot.radiowaves.left.and.right"
    }
}

// MARK: - Live Network Speed & VPN Monitor (Zero Idle CPU — Polls Only While Shade Is Open)

final class NetworkAndVPNMonitor: ObservableObject {
    static let shared = NetworkAndVPNMonitor()

    @Published private(set) var downloadBytesPerSec: Double = 0
    @Published private(set) var uploadBytesPerSec: Double = 0
    @Published private(set) var vpnConnected: Bool = false
    @Published private(set) var vpnServiceName: String? = nil

    private var timer: Timer?
    private var lastRX: UInt64 = 0
    private var lastTX: UInt64 = 0
    private var lastSampleTime: CFTimeInterval = 0
    private let queue = DispatchQueue(label: "com.kramaisland.netvpn", qos: .utility)

    var downloadLabel: String { Self.formatRate(downloadBytesPerSec) }
    var uploadLabel: String { Self.formatRate(uploadBytesPerSec) }

    func startLive() {
        guard timer == nil else { return }
        sampleNow(resetBaseline: true)
        let t = Timer(timeInterval: 1.5, repeats: true) { [weak self] _ in
            self?.sampleNow(resetBaseline: false)
        }
        t.tolerance = 0.25
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func stopLive() {
        timer?.invalidate()
        timer = nil
        lastSampleTime = 0
    }

    private func sampleNow(resetBaseline: Bool) {
        queue.async { [weak self] in
            guard let self else { return }
            let now = CACurrentMediaTime()
            let (rx, tx, activeIPv4Utun) = Self.readInterfaceStats()
            let (vpnOn, vpnName) = Self.readVPNStatus(activeIPv4Utun: activeIPv4Utun)

            var dl: Double = 0
            var ul: Double = 0
            if !resetBaseline, self.lastSampleTime > 0 {
                let dt = max(0.25, now - self.lastSampleTime)
                if rx >= self.lastRX { dl = Double(rx - self.lastRX) / dt }
                if tx >= self.lastTX { ul = Double(tx - self.lastTX) / dt }
            }
            self.lastRX = rx
            self.lastTX = tx
            self.lastSampleTime = now

            DispatchQueue.main.async {
                self.downloadBytesPerSec = dl
                self.uploadBytesPerSec = ul
                self.vpnConnected = vpnOn
                self.vpnServiceName = vpnName
            }
        }
    }

    private static func readInterfaceStats() -> (UInt64, UInt64, [String]) {
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return (0, 0, []) }
        defer { freeifaddrs(first) }

        var rx: UInt64 = 0
        var tx: UInt64 = 0
        var ipv4Utuns: [String] = []
        var cur: UnsafeMutablePointer<ifaddrs>? = first
        while let p = cur {
            let name = String(cString: p.pointee.ifa_name)
            let flags = Int32(p.pointee.ifa_flags)
            let up = (flags & IFF_UP) != 0 && (flags & IFF_RUNNING) != 0
            if up, let addr = p.pointee.ifa_addr {
                let family = addr.pointee.sa_family
                if family == UInt8(AF_LINK), let data = p.pointee.ifa_data {
                    if name.hasPrefix("en") || name.hasPrefix("pdp_ip") {
                        let ifd = data.assumingMemoryBound(to: if_data.self).pointee
                        rx &+= UInt64(ifd.ifi_ibytes)
                        tx &+= UInt64(ifd.ifi_obytes)
                    }
                } else if family == UInt8(AF_INET), name.hasPrefix("utun") {
                    // Check non-link-local IPv4 address assigned to a utun interface (WireGuard, Tailscale, OpenVPN, etc.)
                    var sin = sockaddr_in()
                    memcpy(&sin, addr, MemoryLayout<sockaddr_in>.size)
                    var buf = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
                    var ip = sin.sin_addr
                    if inet_ntop(AF_INET, &ip, &buf, socklen_t(INET_ADDRSTRLEN)) != nil {
                        let ipStr = String(cString: buf)
                        if !ipStr.hasPrefix("169.254.") && !ipStr.hasPrefix("127.") {
                            ipv4Utuns.append(name)
                        }
                    }
                }
            }
            cur = p.pointee.ifa_next
        }
        return (rx, tx, ipv4Utuns)
    }

    private static func readVPNStatus(activeIPv4Utun: [String]) -> (Bool, String?) {
        // 1. Check macOS native SystemConfiguration VPN / IPSec / PPP services first.
        if let store = SCDynamicStoreCreate(nil, "com.kramaisland.vpn" as CFString, nil, nil),
           let keys = SCDynamicStoreCopyKeyList(store, "State:/Network/Service/.*" as CFString) as? [String] {
            for key in keys where key.hasSuffix("/PPP") || key.hasSuffix("/IPSec") || key.hasSuffix("/VPN") {
                if let dict = SCDynamicStoreCopyValue(store, key as CFString) as? [String: Any] {
                    let status = (dict["Status"] as? Int) ?? (dict["CommRemoteAddress"] != nil ? 8 : 0)
                    let connected = (status == 8) || ((dict["State"] as? String)?.lowercased() == "running")
                    if connected {
                        // Resolve human-readable service name from Setup store if available
                        let parts = key.split(separator: "/")
                        if parts.count >= 4 {
                            let setupKey = "Setup:/Network/Service/\(parts[3])"
                            if let setup = SCDynamicStoreCopyValue(store, setupKey as CFString) as? [String: Any],
                               let name = setup["UserDefinedName"] as? String, !name.isEmpty {
                                return (true, name)
                            }
                        }
                        return (true, "VPN")
                    }
                }
            }
        }
        // 2. Fallback: active IPv4 utun tunnel (Tailscale, WireGuard, OpenVPN, Cloudflare WARP, etc.)
        if let tunnel = activeIPv4Utun.first {
            return (true, tunnel.uppercased())
        }
        return (false, nil)
    }

    static func formatRate(_ bytesPerSec: Double) -> String {
        if bytesPerSec < 1024 {
            return "\(Int(bytesPerSec)) B/s"
        } else if bytesPerSec < 1024 * 1024 {
            return String(format: "%.0f KB/s", bytesPerSec / 1024.0)
        } else if bytesPerSec < 1024 * 1024 * 100 {
            return String(format: "%.1f MB/s", bytesPerSec / (1024.0 * 1024.0))
        } else {
            return String(format: "%.0f MB/s", bytesPerSec / (1024.0 * 1024.0))
        }
    }
}

// MARK: - Quick File Access (Recent Desktop / Downloads / Documents)

enum QuickFileScope: String, CaseIterable, Identifiable {
    case recent = "Recent"
    case downloads = "Downloads"
    case desktop = "Desktop"
    case documents = "Documents"

    var id: String { rawValue }
}

struct QuickFileItem: Identifiable, Equatable {
    let url: URL
    let modified: Date
    var id: URL { url }
    var name: String { url.lastPathComponent }
    var folderName: String { url.deletingLastPathComponent().lastPathComponent }
}

final class QuickFilesStore: ObservableObject {
    static let shared = QuickFilesStore()

    @Published var scope: QuickFileScope = .recent {
        didSet { refresh() }
    }
    @Published private(set) var items: [QuickFileItem] = []

    private let queue = DispatchQueue(label: "com.kramaisland.quickfiles", qos: .utility)

    func refresh() {
        let activeScope = scope
        queue.async {
            let fm = FileManager.default
            let home = fm.homeDirectoryForCurrentUser
            let dirs: [URL]
            switch activeScope {
            case .recent:
                dirs = [
                    home.appendingPathComponent("Downloads"),
                    home.appendingPathComponent("Desktop"),
                    home.appendingPathComponent("Documents"),
                ]
            case .downloads:
                dirs = [home.appendingPathComponent("Downloads")]
            case .desktop:
                dirs = [home.appendingPathComponent("Desktop")]
            case .documents:
                dirs = [home.appendingPathComponent("Documents")]
            }

            var collected: [QuickFileItem] = []
            let keys: [URLResourceKey] = [.contentModificationDateKey, .isHiddenKey, .isPackageKey]
            for dir in dirs {
                guard let urls = try? fm.contentsOfDirectory(
                    at: dir,
                    includingPropertiesForKeys: keys,
                    options: [.skipsHiddenFiles]
                ) else { continue }
                for url in urls {
                    let vals = try? url.resourceValues(forKeys: Set(keys))
                    if vals?.isHidden == true { continue }
                    let mod = vals?.contentModificationDate ?? .distantPast
                    collected.append(QuickFileItem(url: url, modified: mod))
                }
            }
            collected.sort { $0.modified > $1.modified }
            let top = Array(collected.prefix(6))
            DispatchQueue.main.async {
                if self.scope == activeScope {
                    self.items = top
                }
            }
        }
    }
}
