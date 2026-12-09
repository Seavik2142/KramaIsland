import Foundation
import IOKit
import IOKit.ps

enum Battery {
    enum PowerState: String {
        case charging = "Charging"
        case full = "Fully Charged"
        case hold = "Charging On Hold"
        case connected = "Power Connected"
        case lowPower = "Low Power Mode"
        case battery = "On Battery"
    }

    struct Info: Equatable {
        let percent: Int
        let charging: Bool              // actively drawing charge
        let onAC: Bool                  // power adapter connected (true even when full or on hold)
        let isCharged: Bool             // macOS reports battery fully charged
        let isOptimizedHold: Bool       // plugged in, not charging, below 100% (Optimized Battery Charging / hold)
        let isLowPowerMode: Bool        // macOS System Settings ▸ Battery ▸ Low Power Mode
        let timeToFullMinutes: Int?     // estimated minutes until 100% when charging
        let timeToEmptyMinutes: Int?    // estimated minutes remaining on battery
        let cycleCount: Int?            // AppleSmartBattery CycleCount
        let designCycleCount: Int?      // AppleSmartBattery DesignCycleCount9C (usually 1000)
        let maxCapacityPercent: Int?    // matches macOS System Settings ▸ Battery ▸ Maximum Capacity
        let condition: String           // "Normal" or "Service Recommended"
        let adapterWatts: Int?          // connected USB-C / MagSafe wattage (e.g. 67, 96, 140)
        let hasInternalBattery: Bool

        var powerState: PowerState {
            guard onAC else { return isLowPowerMode ? .lowPower : .battery }
            if isCharged { return .full }
            if charging { return .charging }
            return isOptimizedHold ? .hold : .connected
        }

        var detailText: String {
            var parts: [String] = []
            if onAC {
                if let w = adapterWatts, w > 0 { parts.append("\(w)W Adapter") }
                if powerState == .charging, let mins = timeToFullMinutes {
                    parts.append("\(Battery.formatMinutes(mins)) to full")
                }
                if isLowPowerMode { parts.append("Low Power Mode") }
            } else {
                if let mins = timeToEmptyMinutes {
                    parts.append("\(Battery.formatMinutes(mins)) left")
                }
            }
            return parts.joined(separator: " · ")
        }
    }

    // Cached official macOS System Settings Battery Health (refreshed off-main-thread via SPPowerDataType)
    private static let cacheLock = NSLock()
    private static var cachedOfficialMaxCapacity: Int?
    private static var cachedOfficialCondition: String?
    private static var lastOfficialRefreshAt: TimeInterval = 0

    /// Refreshes macOS's exact Battery Health (`Maximum Capacity %` and `Condition`) asynchronously on a
    /// utility queue so it matches System Settings ▸ Battery 1:1 without ever stalling the UI.
    static func refreshOfficialHealthAsync(force: Bool = false, completion: (() -> Void)? = nil) {
        let now = Date().timeIntervalSinceReferenceDate
        cacheLock.lock()
        let freshEnough = !force && cachedOfficialMaxCapacity != nil && (now - lastOfficialRefreshAt) < 600
        cacheLock.unlock()
        if freshEnough { return }

        DispatchQueue.global(qos: .utility).async {
            let task = Process()
            task.executableURL = URL(fileURLWithPath: "/usr/sbin/system_profiler")
            task.arguments = ["SPPowerDataType", "-json"]
            let pipe = Pipe()
            task.standardOutput = pipe
            task.standardError = FileHandle.nullDevice
            do {
                try task.run()
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                task.waitUntilExit()
                guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let entries = root["SPPowerDataType"] as? [[String: Any]] else { return }

                for entry in entries {
                    if let healthInfo = entry["sppower_battery_health_info"] as? [String: Any] {
                        var parsedCap: Int?
                        if let capStr = healthInfo["sppower_battery_health_maximum_capacity"] as? String {
                            let digits = capStr.filter(\.isNumber)
                            if let v = Int(digits), v > 0, v <= 100 { parsedCap = v }
                        }
                        var parsedCond: String?
                        if let rawCond = healthInfo["sppower_battery_health"] as? String {
                            switch rawCond.lowercased() {
                            case "good", "normal": parsedCond = "Normal"
                            default: parsedCond = "Service Recommended"
                            }
                        }
                        cacheLock.lock()
                        if let parsedCap { cachedOfficialMaxCapacity = parsedCap }
                        if let parsedCond { cachedOfficialCondition = parsedCond }
                        lastOfficialRefreshAt = Date().timeIntervalSinceReferenceDate
                        cacheLock.unlock()
                        if let completion {
                            DispatchQueue.main.async { completion() }
                        }
                        break
                    }
                }
            } catch {
                // Keep IOKit fallback silently
            }
        }
    }

    private struct SmartBatteryMetrics {
        var cycleCount: Int?
        var designCycleCount: Int?
        var rawHealthPercent: Int?
        var fullyCharged: Bool?
        var avgTimeToEmpty: Int?
        var avgTimeToFull: Int?
        var adapterWatts: Int?
        var optimizedHold: Bool
        var present: Bool
    }

    private static func readSmartBattery() -> SmartBatteryMetrics {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard service != 0 else {
            return SmartBatteryMetrics(cycleCount: nil, designCycleCount: nil, rawHealthPercent: nil,
                                       fullyCharged: nil, avgTimeToEmpty: nil, avgTimeToFull: nil,
                                       adapterWatts: nil, optimizedHold: false, present: false)
        }
        defer { IOObjectRelease(service) }

        var props: Unmanaged<CFMutableDictionary>?
        guard IORegistryEntryCreateCFProperties(service, &props, kCFAllocatorDefault, 0) == KERN_SUCCESS,
              let d = props?.takeRetainedValue() as? [String: Any]
        else {
            return SmartBatteryMetrics(cycleCount: nil, designCycleCount: nil, rawHealthPercent: nil,
                                       fullyCharged: nil, avgTimeToEmpty: nil, avgTimeToFull: nil,
                                       adapterWatts: nil, optimizedHold: false, present: false)
        }

        let bd = d["BatteryData"] as? [String: Any]
        let present = (d["BatteryInstalled"] as? Bool) ?? true
        let cycles = d["CycleCount"] as? Int
        let designCycles = d["DesignCycleCount9C"] as? Int
        let fullyCharged = d["FullyCharged"] as? Bool

        let designCap = (d["DesignCapacity"] as? Int) ?? (bd?["DesignCapacity"] as? Int)
        let nominalCap = (d["NominalChargeCapacity"] as? Int) ?? (bd?["NominalChargeCapacity"] as? Int)
        let rawMaxCap = (d["AppleRawMaxCapacity"] as? Int) ?? (bd?["AppleRawMaxCapacity"] as? Int)
        let effectiveMax = nominalCap ?? rawMaxCap
        var rawHealth: Int?
        if let eff = effectiveMax, let des = designCap, des > 0 {
            rawHealth = min(100, max(1, Int((Double(eff) / Double(des) * 100.0).rounded())))
        }

        let rawEmpty = (d["AvgTimeToEmpty"] as? Int) ?? (bd?["AvgTimeToEmpty"] as? Int) ?? -1
        let rawFull = (d["AvgTimeToFull"] as? Int) ?? -1
        let avgEmpty = (rawEmpty > 0 && rawEmpty < 2880) ? rawEmpty : nil
        let avgFull = (rawFull > 0 && rawFull < 1440) ? rawFull : nil

        let adapter = d["AdapterDetails"] as? [String: Any]
        let watts = adapter?["Watts"] as? Int
        let optimizedFlag = (d["OptimizedBatteryChargingEngaged"] as? Bool) ?? false

        return SmartBatteryMetrics(
            cycleCount: cycles,
            designCycleCount: designCycles,
            rawHealthPercent: rawHealth,
            fullyCharged: fullyCharged,
            avgTimeToEmpty: avgEmpty,
            avgTimeToFull: avgFull,
            adapterWatts: (watts ?? 0) > 0 ? watts : nil,
            optimizedHold: optimizedFlag,
            present: present
        )
    }

    static func read() -> Info {
        let lpmSystem = ProcessInfo.processInfo.isLowPowerModeEnabled
        let smart = readSmartBattery()

        cacheLock.lock()
        let officialMax = cachedOfficialMaxCapacity
        let officialCond = cachedOfficialCondition
        cacheLock.unlock()

        let resolvedMaxCap = officialMax ?? smart.rawHealthPercent
        let resolvedCondition = officialCond ?? ((resolvedMaxCap ?? 100) < 80 ? "Service Recommended" : "Normal")

        guard let snapshot = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(snapshot)?.takeRetainedValue() as? [CFTypeRef],
              !sources.isEmpty
        else {
            return Info(
                percent: 100, charging: false, onAC: true, isCharged: true,
                isOptimizedHold: false, isLowPowerMode: lpmSystem,
                timeToFullMinutes: nil, timeToEmptyMinutes: nil,
                cycleCount: smart.cycleCount, designCycleCount: smart.designCycleCount,
                maxCapacityPercent: resolvedMaxCap, condition: resolvedCondition,
                adapterWatts: smart.adapterWatts, hasInternalBattery: smart.present
            )
        }

        // Explicitly prefer the MacBook's original built-in InternalBattery even if an external UPS is attached.
        let descriptions: [[String: Any]] = sources.compactMap {
            IOPSGetPowerSourceDescription(snapshot, $0)?.takeUnretainedValue() as? [String: Any]
        }
        guard let desc = descriptions.first(where: { ($0[kIOPSTypeKey] as? String) == kIOPSInternalBatteryType })
            ?? descriptions.first
        else {
            return Info(
                percent: 100, charging: false, onAC: true, isCharged: true,
                isOptimizedHold: false, isLowPowerMode: lpmSystem,
                timeToFullMinutes: nil, timeToEmptyMinutes: nil,
                cycleCount: smart.cycleCount, designCycleCount: smart.designCycleCount,
                maxCapacityPercent: resolvedMaxCap, condition: resolvedCondition,
                adapterWatts: smart.adapterWatts, hasInternalBattery: smart.present
            )
        }

        let currentCap = desc[kIOPSCurrentCapacityKey] as? Int ?? 100
        let maxCap = desc[kIOPSMaxCapacityKey] as? Int ?? 100
        let rawPercent = maxCap > 0 ? Int((Double(currentCap) / Double(maxCap) * 100.0).rounded()) : currentCap
        let percent = min(max(rawPercent, 0), 100)
        let charging = (desc[kIOPSIsChargingKey] as? Bool) ?? false
        let onAC = (desc[kIOPSPowerSourceStateKey] as? String) == kIOPSACPowerValue
        let isCharged = (desc[kIOPSIsChargedKey] as? Bool)
            ?? smart.fullyCharged
            ?? (onAC && !charging && percent >= 100)
        let isOptimizedHold = onAC && !charging && !isCharged && (smart.optimizedHold || percent < 100)
        let lpmDict = (desc["LPM Active"] as? Bool) ?? false
        let isLowPowerMode = lpmSystem || lpmDict

        let rawFull = desc[kIOPSTimeToFullChargeKey] as? Int ?? -1
        let rawEmpty = desc[kIOPSTimeToEmptyKey] as? Int ?? -1
        let toFull = (onAC && charging)
            ? ((rawFull > 0 && rawFull < 1440) ? rawFull : smart.avgTimeToFull)
            : nil
        let toEmpty = !onAC
            ? ((rawEmpty > 0 && rawEmpty < 2880) ? rawEmpty : smart.avgTimeToEmpty)
            : nil

        return Info(
            percent: percent,
            charging: charging,
            onAC: onAC,
            isCharged: isCharged,
            isOptimizedHold: isOptimizedHold,
            isLowPowerMode: isLowPowerMode,
            timeToFullMinutes: toFull,
            timeToEmptyMinutes: toEmpty,
            cycleCount: smart.cycleCount,
            designCycleCount: smart.designCycleCount,
            maxCapacityPercent: resolvedMaxCap,
            condition: resolvedCondition,
            adapterWatts: onAC ? smart.adapterWatts : nil,
            hasInternalBattery: true
        )
    }

    static func formatMinutes(_ minutes: Int) -> String {
        let h = minutes / 60
        let m = minutes % 60
        if h > 0, m > 0 { return "\(h)h \(m)m" }
        if h > 0 { return "\(h)h" }
        return "\(m)m"
    }
}
