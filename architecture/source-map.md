# Feature and source map

These are responsibilities inside the `KramaIsland` executable. Use the first column to find the owner of the behavior and the linked files to follow it into the UI.

| Area | Behavior and state | Presentation |
| --- | --- | --- |
| Island and Controls | [IslandState](../Sources/KramaIsland/IslandState.swift) selects the active surface. [SystemControlCenter](../Sources/KramaIsland/SystemControlCenter.swift) implements system controls. | [NotchView](../Sources/KramaIsland/NotchView.swift) and [ShadeView](../Sources/KramaIsland/ShadeView.swift) |
| Media and volume | [MediaController](../Sources/KramaIsland/MediaController.swift) coordinates playback sources. [VolumeController](../Sources/KramaIsland/VolumeController.swift) handles volume changes. | [Media views](../Sources/KramaIsland/MediaViews.swift) |
| Alerts and notifications | [LiveActivity](../Sources/KramaIsland/LiveActivity.swift) contains the activity model and center. [NotificationWatcher](../Sources/KramaIsland/NotificationWatcher.swift) observes system notifications. | [Activity HUD](../Sources/KramaIsland/LiveActivity.swift) and [notification banner](../Sources/KramaIsland/NotificationBannerView.swift) |
| Launcher and window tiling | [LauncherEngine](../Sources/KramaIsland/LauncherEngine.swift) handles searches. [SmartWindowTilingEngine](../Sources/KramaIsland/SmartWindowTilingEngine.swift) coordinates tiling. | [LauncherView](../Sources/KramaIsland/LauncherView.swift) and [SmartWindowTilingView](../Sources/KramaIsland/SmartWindowTilingView.swift) |
| Calendar, weather and notes | [CalendarModule](../Sources/KramaIsland/CalendarModule.swift), [WeatherModule](../Sources/KramaIsland/WeatherModule.swift) and [QuickNotes](../Sources/KramaIsland/QuickNotes.swift) own their feature data. | [ShadeView](../Sources/KramaIsland/ShadeView.swift) composes the open panel. |
| Face Scan | [FaceScanEngine](../Sources/KramaIsland/FaceScanEngine.swift) owns the scanning lifecycle. | [Scan view](../Sources/KramaIsland/FaceScanView.swift), [animated glyph](../Sources/KramaIsland/FaceScanGlyph.swift) and [settings](../Sources/KramaIsland/FaceScanSettingsView.swift) |
| Settings and appearance | [Support](../Sources/KramaIsland/Support.swift) contains `AppSettings`, the preference wrapper and shared motion helpers. | [Settings window](../Sources/KramaIsland/SettingsWindow.swift) and [design system](../Sources/KramaIsland/DesignSystem.swift) |

## Example change: the Christmas animation

To change Santa’s stride or sleigh artwork, edit [SantaSleigh](../Sources/KramaIsland/SantaSleigh.swift). To change snow density, wind or the animation clock, edit [ChristmasTheme](../Sources/KramaIsland/ChristmasTheme.swift). The scene receives elapsed time from a shared timeline and renders a still composition when Reduce Motion is active.

To change **where** the theme appears, follow the theme preference into [NotchView](../Sources/KramaIsland/NotchView.swift). It attaches the seasonal artwork behind the controls and passes notch dimensions into the scene. A purely decorative change can stay within these views without adding state to the app coordinator.
