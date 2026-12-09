import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Settings ▸ Security — Native On-Device File Threat Scanner, Very High Security Guard,
/// 10-Point macOS Security Posture Audit, and Recent Alerts History.
struct SecuritySettingsView: View {
    @ObservedObject private var settings = AppSettings.shared
    @ObservedObject private var engine = SecurityShieldEngine.shared
    @State private var isDropTargeted = false
    @State private var copiedHashID: String?
    @State private var copiedReport = false

    private var activeLevel: SecurityProtectionLevel {
        SecurityProtectionLevel(rawValue: settings.securityProtectionLevel) ?? .veryHigh
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            heroStatusCard
            protectionLevelCard
            fileDropZoneCard
            realTimeProtectionSection
            macPostureSection
            findingsLogSection
        }
        .onAppear {
            if engine.posture.isEmpty {
                engine.refreshPostureAsync()
            }
        }
    }

    // MARK: - Hero Status & Quick Scan Actions

    private var heroStatusCard: some View {
        let threatCount = engine.unacknowledgedThreatCount
        let accent: Color = {
            if !settings.securityGuardEnabled { return .secondary }
            if threatCount > 0 { return engine.highestActiveSeverity.tint }
            return Color(red: 0.19, green: 0.82, blue: 0.35)
        }()
        let statusHeadline: String = {
            if engine.isScanning { return engine.scanningLabel.isEmpty ? "Scanning…" : engine.scanningLabel }
            if !settings.securityGuardEnabled { return "Security Guard Paused" }
            if threatCount > 0 { return "\(threatCount) Security Alert\(threatCount == 1 ? "" : "s") Need Review" }
            return "MacBook Protected · \(activeLevel.title)"
        }()

        return HStack(alignment: .center, spacing: 16) {
            ZStack {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(accent.opacity(0.14))
                    .frame(width: 52, height: 52)
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(accent.opacity(0.28), lineWidth: 1)
                    .frame(width: 52, height: 52)
                if engine.isScanning {
                    ProgressView()
                        .controlSize(.regular)
                } else {
                    Image(systemName: threatCount > 0 ? "exclamationmark.shield.fill" : "checkmark.shield.fill")
                        .font(.system(size: 23, weight: .semibold))
                        .foregroundStyle(accent)
                }
            }

            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 8) {
                    Text(statusHeadline)
                        .font(.system(size: 14.5, weight: .semibold))
                    if let summary = engine.lastScanSummary {
                        Text("Checked \(summary.scannedAt.formatted(date: .omitted, time: .shortened))")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    } else if let hidden = engine.lastHiddenScanSummary {
                        Text("Hidden scan \(hidden.scannedAt.formatted(date: .omitted, time: .shortened)) · \(hidden.itemsInspected) items")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                }
                Text("100% on-device macOS defense: hidden dotfiles & chflags UF_HIDDEN scanner, patched/dylib-injected app detector, fake Apple app & cache malware hunter, BTM login items, browser debug port 9222 cookie guard, RAT detection, and 10-point system posture.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: 8) {
                    Button {
                        engine.runFullMacSecurityCheck(showResultInIsland: true)
                    } label: {
                        Label("Run Deep Mac Check", systemImage: "checkmark.shield.fill")
                            .font(.system(size: 11.5, weight: .medium))
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(engine.isScanning)

                    Button {
                        engine.runDeepHiddenFilesScan(showResultInIsland: true)
                    } label: {
                        Label("Hidden Files Scan", systemImage: "eye.slash.fill")
                            .font(.system(size: 11.5, weight: .medium))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(engine.isScanning)

                    Button {
                        engine.pickAndScanFile()
                    } label: {
                        Label("Scan File…", systemImage: "doc.badge.gearshape")
                            .font(.system(size: 11.5, weight: .medium))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    Button {
                        engine.copySecurityReport()
                        copiedReport = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) {
                            copiedReport = false
                        }
                    } label: {
                        Label(copiedReport ? "Copied" : "Copy Report", systemImage: copiedReport ? "checkmark" : "doc.on.doc")
                            .font(.system(size: 11.5, weight: .medium))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
                .padding(.top, 2)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(threatCount > 0 ? accent.opacity(0.35) : Color.primary.opacity(0.08), lineWidth: 1)
        )
    }

    // MARK: - Protection Level Selector (Standard / High / Very High)

    private var protectionLevelCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text("SECURITY PROTECTION LEVEL")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .tracking(0.5)
                Spacer()
                Text(activeLevel.shortBadge)
                    .font(.system(size: 9.5, weight: .bold, design: .rounded))
                    .foregroundStyle(activeLevel == .veryHigh ? Color(red: 0.16, green: 0.78, blue: 0.54) : .secondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2.5)
                    .background(
                        (activeLevel == .veryHigh ? Color(red: 0.16, green: 0.78, blue: 0.54) : Color.primary).opacity(0.12),
                        in: Capsule()
                    )
            }

            VStack(alignment: .leading, spacing: 9) {
                Picker("Protection Level", selection: Binding(
                    get: { activeLevel },
                    set: { newLevel in
                        settings.securityProtectionLevel = newLevel.rawValue
                        engine.syncWithSettings()
                        engine.refreshPostureAsync()
                    }
                )) {
                    ForEach(SecurityProtectionLevel.allCases) { level in
                        Text(level.title).tag(level)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .disabled(!settings.securityGuardEnabled)

                Text(activeLevel.summary)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(13)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
            )
            .opacity(settings.securityGuardEnabled ? 1 : 0.55)
        }
    }

    // MARK: - Interactive Drag & Drop File Threat Scanner

    private var fileDropZoneCard: some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        return HStack(spacing: 12) {
            Image(systemName: isDropTargeted ? "arrow.down.doc.fill" : "doc.viewfinder")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(isDropTargeted ? Color.accentColor : .secondary)
                .frame(width: 34, height: 34)
                .background(
                    (isDropTargeted ? Color.accentColor.opacity(0.16) : Color.primary.opacity(0.06)),
                    in: RoundedRectangle(cornerRadius: 9, style: .continuous)
                )

            VStack(alignment: .leading, spacing: 2) {
                Text(isDropTargeted ? "Drop to Scan Immediately" : "Drop Any File, App, DMG, Installer, or Script Here")
                    .font(.system(size: 12.5, weight: .semibold))
                Text("Checks code signing, fake Apple bundle impersonation, hidden background malware, Mach-O stealer strings & SHA-256.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 8)

            Button("Choose File…") {
                engine.pickAndScanFile()
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity)
        .background(
            isDropTargeted ? Color.accentColor.opacity(0.08) : Color(nsColor: .controlBackgroundColor).opacity(0.75),
            in: shape
        )
        .overlay(
            shape.strokeBorder(
                isDropTargeted ? Color.accentColor.opacity(0.75) : Color.primary.opacity(0.14),
                style: StrokeStyle(lineWidth: isDropTargeted ? 1.5 : 1, dash: isDropTargeted ? [] : [5, 4])
            )
        )
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
            ShelfStore.resolveDroppedURLs(from: providers) { urls, _ in
                for url in urls {
                    engine.scanFile(url, isManual: true)
                }
            }
            return true
        }
    }

    // MARK: - Real-Time Protection Toggles

    private var realTimeProtectionSection: some View {
        SettingSection("Real-Time Dynamic Island Protection") {
            SettingToggleRow(
                symbol: "shield.lefthalf.filled",
                tint: Color(red: 0.16, green: 0.78, blue: 0.54),
                title: "Enable Security Guard",
                subtitle: "Real-time file threat, malware drop & Mac intrusion protection with Dynamic Island alerts",
                isOn: $settings.securityGuardEnabled
            )
            SettingDivider()
            SettingToggleRow(
                symbol: "arrow.down.circle.fill",
                tint: .blue,
                title: "Auto-Scan New Downloads (~/Downloads)",
                subtitle: "Automatically inspects downloaded apps, installers, scripts, spoofed files & Mach-O infostealers",
                isOn: $settings.securityAutoScanDownloads
            )
            .disabled(!settings.securityGuardEnabled)
            .opacity(settings.securityGuardEnabled ? 1 : 0.55)
            SettingDivider()
            SettingToggleRow(
                symbol: "folder.badge.questionmark",
                tint: .red,
                title: "Cache Malware Drop Guard (~/Library/Caches)",
                subtitle: "Real-time watch for fake Apple apps (e.g. Finder.app) or unsigned stealth bundles dropped in Caches",
                isOn: $settings.securityWatchCacheDrops
            )
            .disabled(!settings.securityGuardEnabled || activeLevel == .standard)
            .opacity(settings.securityGuardEnabled && activeLevel != .standard ? 1 : 0.55)
            SettingDivider()
            SettingToggleRow(
                symbol: "bolt.shield.fill",
                tint: .orange,
                title: "Persistence Guard (LaunchAgents, Daemons & BTM)",
                subtitle: "Alerts immediately on new/modified startup agents, com.apple.* fakes & setuid-root escalation risks",
                isOn: $settings.securityWatchPersistence
            )
            .disabled(!settings.securityGuardEnabled)
            .opacity(settings.securityGuardEnabled ? 1 : 0.55)
            SettingDivider()
            SettingToggleRow(
                symbol: "network.badge.shield.half.filled",
                tint: .red,
                title: "Process, Remote Access & RAT Monitor",
                subtitle: "Detects SSH/VNC intrusions, active AnyDesk/TeamViewer/RustDesk, reverse shells & unsigned stealth processes",
                isOn: $settings.securityWatchIntrusion
            )
            .disabled(!settings.securityGuardEnabled)
            .opacity(settings.securityGuardEnabled ? 1 : 0.55)
            SettingDivider()
            SettingToggleRow(
                symbol: "globe.badge.chevron.backward",
                tint: .yellow,
                title: "Browser Session-Hijack Guard (Port 9222 CDP)",
                subtitle: "Monitors open Chrome/Chromium remote debugging ports that let local malware steal login cookies",
                isOn: $settings.securityWatchBrowserDebug
            )
            .disabled(!settings.securityGuardEnabled || activeLevel == .standard)
            .opacity(settings.securityGuardEnabled && activeLevel != .standard ? 1 : 0.55)
            SettingDivider()
            SettingToggleRow(
                symbol: "camera.fill",
                tint: .purple,
                title: "Camera Activation Alert",
                subtitle: "Warn in the Dynamic Island whenever another app activates your MacBook camera",
                isOn: $settings.securityCameraAlertEnabled
            )
            .disabled(!settings.securityGuardEnabled)
            .opacity(settings.securityGuardEnabled ? 1 : 0.55)
            SettingDivider()
            SettingToggleRow(
                symbol: "mic.fill",
                tint: .pink,
                title: "Microphone Activation Alert",
                subtitle: "Warn in the Dynamic Island whenever an app begins recording audio from your microphone",
                isOn: $settings.securityMicrophoneAlertEnabled
            )
            .disabled(!settings.securityGuardEnabled)
            .opacity(settings.securityGuardEnabled ? 1 : 0.55)
            SettingDivider()
            SettingToggleRow(
                symbol: "speaker.wave.2.fill",
                tint: .indigo,
                title: "Security Alert Sound",
                subtitle: "Play a crisp alert tone when a threat or intrusion is detected",
                isOn: $settings.securityAlertSoundEnabled
            )
            SettingDivider()
            SettingToggleRow(
                symbol: "bell.badge.fill",
                tint: .teal,
                title: "Break Through Quiet Mode",
                subtitle: "Always show Warning & Critical security alerts even while Quiet Mode is active",
                isOn: $settings.securityBreakthroughQuiet
            )
        }
    }

    // MARK: - 10-Point macOS System Security Posture

    private var macPostureSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("MACOS SECURITY POSTURE (10 CHECKS)")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .tracking(0.5)
                Spacer()
                Button("Refresh") {
                    engine.refreshPostureAsync()
                }
                .buttonStyle(.borderless)
                .font(.system(size: 11, weight: .medium))
            }

            VStack(spacing: 0) {
                if engine.posture.isEmpty {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("Checking macOS defenses…")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    ForEach(Array(engine.posture.enumerated()), id: \.element.id) { idx, item in
                        if idx > 0 { SettingDivider() }
                        postureRow(item)
                    }
                }
            }
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
            )
        }
    }

    private func postureRow(_ item: SystemPostureItem) -> some View {
        HStack(spacing: 11) {
            Image(systemName: item.severity.symbol)
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(item.severity.tint)
                .frame(width: 22)

            VStack(alignment: .leading, spacing: 1.5) {
                Text(item.title)
                    .font(.system(size: 12.5, weight: .medium))
                Text(item.detail)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 8)

            Text(item.statusText)
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .foregroundStyle(item.severity.tint)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(item.severity.tint.opacity(0.12), in: Capsule())

            if item.severity != .safe, let urlStr = item.settingsURL, let url = URL(string: urlStr) {
                Button("Fix…") {
                    NSWorkspace.shared.open(url)
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
            }
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 9.5)
    }

    // MARK: - Recent Security Events & Findings

    private var findingsLogSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("RECENT SCANS & SECURITY ALERTS")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .tracking(0.5)
                Spacer()
                Button("Test Alert") {
                    engine.triggerPreviewAlert()
                }
                .buttonStyle(.borderless)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
                if !engine.alerts.isEmpty {
                    if engine.unacknowledgedThreatCount > 0 {
                        Button("Mark Reviewed") {
                            engine.acknowledgeAll()
                        }
                        .buttonStyle(.borderless)
                        .font(.system(size: 11, weight: .medium))
                    }
                    Button("Clear") {
                        engine.clearHistory()
                    }
                    .buttonStyle(.borderless)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                }
            }

            VStack(spacing: 0) {
                if engine.alerts.isEmpty {
                    HStack(spacing: 10) {
                        Image(systemName: "checkmark.shield")
                            .font(.system(size: 15))
                            .foregroundStyle(.secondary)
                        Text("No scans or threats recorded yet. Drop a file above or click Run Deep Mac Check.")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    ForEach(Array(engine.alerts.prefix(20).enumerated()), id: \.element.id) { idx, alert in
                        if idx > 0 { SettingDivider() }
                        alertHistoryRow(alert)
                    }
                }
            }
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
            )
        }
    }

    private func alertHistoryRow(_ alert: SecurityAlert) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: alert.severity.symbol)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(alert.severity.tint)
                    .padding(.top, 1)

                VStack(alignment: .leading, spacing: 2.5) {
                    HStack(spacing: 6) {
                        Text(alert.title)
                            .font(.system(size: 12.5, weight: .semibold))
                            .lineLimit(1)
                        Text(alert.severity.badgeTitle)
                            .font(.system(size: 9, weight: .bold, design: .rounded))
                            .foregroundStyle(alert.severity.tint)
                            .padding(.horizontal, 5.5)
                            .padding(.vertical, 1.5)
                            .background(alert.severity.tint.opacity(0.14), in: Capsule())
                        Text(alert.category.label)
                            .font(.system(size: 9.5, weight: .medium))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text(alert.timestamp.formatted(date: .omitted, time: .shortened))
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                    }

                    Text(alert.subtitle)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)

                    if !alert.details.isEmpty {
                        Text(alert.details)
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(.secondary.opacity(0.9))
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.top, 2)
                    }

                    HStack(spacing: 6) {
                        if alert.canTerminateProcess, let pid = alert.processPID {
                            Button("Stop PID \(pid)") {
                                engine.terminateProcess(alert)
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(.red)
                            .controlSize(.mini)
                        }
                        if alert.canMoveToTrash {
                            Button("Move to Trash") {
                                engine.moveToTrash(alert)
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(.red)
                            .controlSize(.mini)
                        }
                        if alert.canRevealInFinder {
                            Button("Reveal in Finder") {
                                engine.revealInFinder(alert)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                        }
                        if let sha = alert.sha256 {
                            Button(copiedHashID == alert.id ? "Copied SHA-256" : "Copy SHA-256") {
                                engine.copyHash(sha)
                                copiedHashID = alert.id
                                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                                    if copiedHashID == alert.id { copiedHashID = nil }
                                }
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)

                            Button("Lookup Hash on VirusTotal ↗") {
                                engine.openVirusTotalSearch(sha256: sha)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                            .help("Opens VirusTotal in your browser using only the SHA-256 hash — KramaIsland never uploads your file")
                        }
                    }
                    .padding(.top, 3)
                }
            }
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 10)
    }
}
