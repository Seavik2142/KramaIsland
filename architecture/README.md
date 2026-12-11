# KramaIsland architecture

KramaIsland runs as a macOS accessory app. One shared `IslandState` coordinates features and user interactions. Each managed display has its own AppKit panel hosting a SwiftUI island. This lets a battery reading be shared across displays while Controls opens on the display where the user clicked.

| If you are working on… | Start here |
| --- | --- |
| Startup, screen selection, or how an event reaches the island | [Runtime and display ownership](runtime.md) |
| A feature, animation, preference, or macOS integration | [Feature and source map](source-map.md) |
| What Face Scan records and how its history compares with DynamicNotch | [Face Scan audit](face-scan-audit.md) |

## Build boundaries

Most feature code lives in one Swift executable target. The other production targets serve two specific integration needs. [Swift package manifest](../Package.swift)

| Target | Responsibility |
| --- | --- |
| [KramaIsland](../Sources/KramaIsland) | AppKit lifecycle and panels, SwiftUI surfaces, feature models and system integrations. |
| [KramaIslandInfoPlist](../Sources/KramaIslandInfoPlist/info.c) | C target linked into the executable. Embeds app identity and privacy usage descriptions for a bare SwiftPM launch. The packaged app also has a [bundle plist](../Resources/Info.plist). |
| [MediaRemoteAdapter](../Sources/MediaRemoteAdapter/adapter.m) | Objective-C dynamic library for system Now Playing. The build packages it into the app’s Frameworks directory. A helper process loads it at runtime and streams updates to the [Swift bridge](../Sources/KramaIsland/MediaRemoteBridge.swift). |
| [KramaIslandTests](../Tests/KramaIslandTests) | XCTest target covering battery state, quick-note titles and weather presentation. Run it from the repository root with `swift test`. |
