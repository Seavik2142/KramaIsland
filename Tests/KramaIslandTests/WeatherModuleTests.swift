import XCTest
@testable import KramaIsland

final class WeatherModuleTests: XCTestCase {
    func testWeatherCodesMapToReadableConditions() {
        XCTAssertEqual(IslandWeather.description(for: 0), "Clear")
        XCTAssertEqual(IslandWeather.description(for: 61), "Rain")
        XCTAssertEqual(IslandWeather.description(for: 95), "Thunderstorm")
        XCTAssertEqual(IslandWeather.description(for: -1), "Conditions unavailable")
    }

    func testClearWeatherUsesDayOrNightSymbol() {
        XCTAssertEqual(IslandWeather.symbol(for: 0, isDay: true), "sun.max.fill")
        XCTAssertEqual(IslandWeather.symbol(for: 0, isDay: false), "moon.stars.fill")
    }
}
