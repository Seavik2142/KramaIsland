import XCTest
@testable import KramaIsland

final class BatteryTests: XCTestCase {
    private func reading(onAC: Bool = true, charging: Bool = false, full: Bool = false,
                         hold: Bool = false, lowPower: Bool = false) -> Battery.Info {
        Battery.Info(percent: 80, charging: charging, onAC: onAC, isCharged: full,
                     isOptimizedHold: hold, isLowPowerMode: lowPower,
                     timeToFullMinutes: 75, timeToEmptyMinutes: 180,
                     cycleCount: nil, designCycleCount: nil, maxCapacityPercent: nil,
                     condition: "Normal", adapterWatts: 67, hasInternalBattery: true)
    }

    func testOnlyActiveChargingShowsTimeToFull() {
        let charging = reading(charging: true)
        XCTAssertEqual(charging.powerState, .charging)
        XCTAssertEqual(charging.detailText, "67W Adapter · 1h 15m to full")
        for (sample, state) in [(reading(hold: true), Battery.PowerState.hold),
                                (reading(full: true), .full), (reading(), .connected)] {
            XCTAssertEqual(sample.powerState, state)
            XCTAssertEqual(sample.detailText, "67W Adapter")
        }
    }

    func testUnpluggingTakesPrecedenceOverStaleChargeFlags() {
        let sample = reading(onAC: false, charging: true, full: true)
        XCTAssertEqual(sample.powerState, .battery)
        XCTAssertEqual(sample.detailText, "3h left")
        XCTAssertEqual(reading(onAC: false, lowPower: true).powerState, .lowPower)
    }
}
