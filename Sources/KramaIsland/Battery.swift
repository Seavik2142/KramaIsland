import Foundation
import IOKit.ps

enum Battery {
    struct Info: Equatable {
        let percent: Int
        let charging: Bool          // actively drawing charge
        let onAC: Bool              // power adapter connected (true even when full)
        let isCharged: Bool         // macOS reports battery fully charged
        let timeToFullMinutes: Int? // estimated minutes until 100% when charging
        let timeToEmptyMinutes: Int? // estimated minutes remaining on battery
    }

    static func read() -> Info {
        guard let snapshot = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(snapshot)?.takeRetainedValue() as? [CFTypeRef],
              !sources.isEmpty
        else {
            return Info(percent: 100, charging: false, onAC: true, isCharged: true,
                        timeToFullMinutes: nil, timeToEmptyMinutes: nil)
        }

        // Explicitly prefer the MacBook's original built-in InternalBattery even if an external UPS is attached.
        let descriptions: [[String: Any]] = sources.compactMap {
            IOPSGetPowerSourceDescription(snapshot, $0)?.takeUnretainedValue() as? [String: Any]
        }
        guard let desc = descriptions.first(where: { ($0[kIOPSTypeKey] as? String) == kIOPSInternalBatteryType })
            ?? descriptions.first
        else {
            return Info(percent: 100, charging: false, onAC: true, isCharged: true,
                        timeToFullMinutes: nil, timeToEmptyMinutes: nil)
        }

        let currentCap = desc[kIOPSCurrentCapacityKey] as? Int ?? 100
        let maxCap = desc[kIOPSMaxCapacityKey] as? Int ?? 100
        let rawPercent = maxCap > 0 ? Int((Double(currentCap) / Double(maxCap) * 100.0).rounded()) : currentCap
        let percent = min(max(rawPercent, 0), 100)
        let charging = (desc[kIOPSIsChargingKey] as? Bool) ?? false
        let onAC = (desc[kIOPSPowerSourceStateKey] as? String) == kIOPSACPowerValue
        let isCharged = (desc[kIOPSIsChargedKey] as? Bool) ?? (onAC && !charging && percent >= 100)

        let rawFull = desc[kIOPSTimeToFullChargeKey] as? Int ?? -1
        let rawEmpty = desc[kIOPSTimeToEmptyKey] as? Int ?? -1
        let toFull = (onAC && rawFull > 0 && rawFull < 1440) ? rawFull : nil
        let toEmpty = (!onAC && rawEmpty > 0 && rawEmpty < 2880) ? rawEmpty : nil

        return Info(
            percent: percent,
            charging: charging,
            onAC: onAC,
            isCharged: isCharged,
            timeToFullMinutes: toFull,
            timeToEmptyMinutes: toEmpty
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
