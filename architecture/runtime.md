# Runtime and display ownership

`main.swift` creates the accessory application and installs its delegate. On launch the delegate creates the panel manager with a shared `IslandState`, shows the panels, starts the state’s feature observers, and wires the menu bar and global hotkeys. [Entry point](../Sources/KramaIsland/main.swift) · [App delegate](../Sources/KramaIsland/AppDelegate.swift)

```mermaid
flowchart LR
    D[AppDelegate] --> P[NotchPanelManager]
    D --> S[IslandState]
    M[Menu actions and hotkeys] --> S
    W[Feature monitors] --> S
    P -->|one per managed display| N[NotchPanel]
    N -->|hosts| V[NotchView]
    S -->|layout for display ID| V
    V -->|user actions| S
```

## Why the window and the island have different sizes

`NotchPanel` keeps a large, transparent window at the top of its display. The SwiftUI surface expands and contracts inside it. Pointer hit testing uses the visible island’s bounds so clicks outside it reach the application underneath. When diagnosing a misplaced click target, trace the rendered size reported by the view back to the panel. [SwiftUI surface](../Sources/KramaIsland/NotchView.swift) · [Panel and hit testing](../Sources/KramaIsland/NotchPanel.swift)

`NotchGeometry` measures the display and selects the screens that should host a panel. `IslandState.layout(for:)` chooses the mode for a particular display and applies that display’s size preferences. `IslandLayout` supplies the dimensions used by both window and view code. For example, opening the launcher expands the interactive display while another display can continue showing its compact island. [Screen geometry](../Sources/KramaIsland/NotchGeometry.swift) · [Mode selection](../Sources/KramaIsland/IslandState.swift) · [Layout dimensions](../Sources/KramaIsland/IslandLayout.swift)

## Trace a charger connection

1. `BatteryWatcher` reads a battery snapshot. Its `onChange` callback updates the shared status reading. When a power transition qualifies for an alert, its separate `onEvent` callback carries a live activity and an optional chime. [Battery model](../Sources/KramaIsland/Battery.swift) · [Watcher](../Sources/KramaIsland/Monitors.swift)
2. `IslandState.presentBatteryEvent` applies alert and Quiet settings before submitting the activity. This is the place to investigate when the percentage updates correctly but the alert stays hidden. [Event handling](../Sources/KramaIsland/IslandState.swift)
3. `ActivityCenter` publishes the activity. The island selects a presentation for the target display, and the activity HUD renders its content. A change to the shape or color of the battery indicator belongs in the shared gauge. [Activity center and HUD](../Sources/KramaIsland/LiveActivity.swift) · [Battery gauge](../Sources/KramaIsland/BatteryGauge.swift)
