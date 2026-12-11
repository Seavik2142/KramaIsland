# Face Scan audit

Source review, 11 December 2026. The comparison covers DynamicNotch at `6653c67` and KramaIsland at `083ab9a`. It covers scan presentation and event history. Camera accuracy, wake timing and lock completion require a hardware test.

## What the reference implements

DynamicNotch keeps the current scan in a five-state model. Its animation view shares one idle animation across the idle, searching and scanning states, then selects separate animations for success and failure. The user can choose a compact or expanded presentation. I found no persistent, user-facing list of verification attempts in its Face ID or Lock Screen features. [Scan state](https://github.com/jackson-storm/DynamicNotch/blob/6653c67a132c73022c89279351e9c387d83a969d/DynamicNotch/Features/FaceID/Models/FaceIDState.swift) · [Animation selection](https://github.com/jackson-storm/DynamicNotch/blob/6653c67a132c73022c89279351e9c387d83a969d/DynamicNotch/Features/FaceID/Views/ScanAnimationView.swift) · [Presentation styles](https://github.com/jackson-storm/DynamicNotch/blob/6653c67a132c73022c89279351e9c387d83a969d/DynamicNotch/Features/FaceID/Models/FaceIDPresentationStyle.swift)

## KramaIsland findings

| Finding | Impact |
| --- | --- |
| The failed-match path records “MacBook locked” before the delayed lock request runs. The away-lock path also records that outcome before requesting the system lock. | A history entry can claim that the Mac locked when the code has only decided to request it. Record the request as such, or record completion on a confirmed lock notification. |
| Settings displays the newest five events. The store retains twelve. Clear removes the entire history. | Clearing the visible list also removes up to seven entries the user cannot inspect there. The UI could expose all retained entries or disclose the count before clearing. |
| Face-match attempts are grouped into a terminal denial after retries. The system-authentication fallback records success under a combined Touch ID/password description. | The history can answer how a scan session ended. It cannot count every attempt or identify which macOS authentication method succeeded. |
| Each event contains an ID, timestamp, outcome, reason and detail. The JSON history is persisted in user defaults and can be cleared in Settings. | This is a short, user-managed activity history. It does not establish a tamper-evident record. |

The local event type, writes and retention are in the [Face Scan engine](../Sources/KramaIsland/FaceScanEngine.swift). The visible list and Clear action are in [Face Scan settings](../Sources/KramaIsland/FaceScanSettingsView.swift).
