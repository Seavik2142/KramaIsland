import AppKit
import SwiftUI

/// Compact, Apple-native Dynamic Island alert card shown whenever KramaIsland detects a
/// suspicious file/download, unauthorized persistence agent, active remote intrusion, or
/// manual scan result.
struct SecurityAlertIslandView: View {
    @ObservedObject var engine: SecurityShieldEngine
    let alert: SecurityAlert

    private var accentColor: Color {
        alert.severity.tint
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .top, spacing: 10) {
                // Shield / spinner icon badge
                ZStack {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(accentColor.opacity(0.16))
                        .frame(width: 32, height: 32)
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .strokeBorder(accentColor.opacity(0.32), lineWidth: 0.75)
                        .frame(width: 32, height: 32)
                    if alert.severity == .info {
                        ActivityRing(progress: nil, tint: accentColor, size: 16)
                    } else {
                        Image(systemName: alert.severity.symbol)
                            .font(.system(size: 14.5, weight: .semibold))
                            .foregroundStyle(accentColor)
                    }
                }

                VStack(alignment: .leading, spacing: 2.5) {
                    HStack(spacing: 6) {
                        Text(alert.severity == .info ? "SCANNING" : alert.severity.badgeTitle)
                            .font(.system(size: 8.5, weight: .bold, design: .rounded))
                            .tracking(0.6)
                            .foregroundStyle(accentColor)
                            .padding(.horizontal, 5.5)
                            .padding(.vertical, 2)
                            .background(accentColor.opacity(0.16), in: Capsule())

                        Text(alert.category.label.uppercased())
                            .font(.system(size: 8.5, weight: .semibold))
                            .tracking(0.5)
                            .foregroundStyle(UI.tertiaryText)

                        Spacer(minLength: 4)

                        IconButton(symbol: "xmark", size: 20, help: "Dismiss security alert") {
                            engine.dismissIslandAlert()
                        }
                    }

                    Text(alert.title)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(UI.primaryText)
                        .lineLimit(1)

                    if !alert.subtitle.isEmpty {
                        Text(alert.subtitle)
                            .font(.system(size: 10.5, weight: .regular))
                            .foregroundStyle(UI.secondaryText)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }

            // Detected threat / verification indicator chips
            if !alert.indicators.isEmpty {
                HStack(spacing: 5) {
                    ForEach(alert.indicators.prefix(3), id: \.self) { chip in
                        Text(chip)
                            .font(.system(size: 9.5, weight: .medium))
                            .foregroundStyle(alert.severity >= .warning ? UI.primaryText.opacity(0.86) : UI.secondaryText)
                            .lineLimit(1)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(UI.tileFill, in: Capsule())
                            .overlay(Capsule().strokeBorder(UI.tileStroke, lineWidth: 0.6))
                    }
                    Spacer(minLength: 0)
                }
            }

            // Action strip (hidden while initial "Scanning…" progress state is running)
            if alert.severity != .info {
                HStack(spacing: 6) {
                    if alert.canTerminateProcess, let pid = alert.processPID {
                        Button {
                            engine.terminateProcess(alert)
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "stop.circle.fill")
                                    .font(.system(size: 9.5, weight: .semibold))
                                Text("Stop Process")
                                    .font(.system(size: 10.5, weight: .semibold))
                            }
                            .foregroundStyle(.white)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 5)
                            .background(UI.semanticCritical.opacity(0.92), in: Capsule())
                        }
                        .buttonStyle(MonoPressableButtonStyle())
                        .help("Terminate suspicious process (PID \(pid)) immediately")
                    }

                    if alert.canMoveToTrash {
                        Button {
                            engine.moveToTrash(alert)
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "trash.fill")
                                    .font(.system(size: 9.5, weight: .semibold))
                                Text("Move to Trash")
                                    .font(.system(size: 10.5, weight: .semibold))
                            }
                            .foregroundStyle(.white)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 5)
                            .background(UI.semanticCritical.opacity(0.84), in: Capsule())
                        }
                        .buttonStyle(MonoPressableButtonStyle())
                        .help("Move this suspicious file to Trash immediately")
                    }

                    if alert.canRevealInFinder {
                        Button {
                            engine.revealInFinder(alert)
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "folder")
                                    .font(.system(size: 9.5, weight: .semibold))
                                Text("Reveal")
                                    .font(.system(size: 10.5, weight: .medium))
                            }
                            .foregroundStyle(UI.primaryText)
                            .padding(.horizontal, 8.5)
                            .padding(.vertical, 5)
                            .background(UI.controlFill, in: Capsule())
                            .overlay(Capsule().strokeBorder(UI.tileStroke, lineWidth: 0.6))
                        }
                        .buttonStyle(MonoPressableButtonStyle())
                        .help("Reveal item in Finder")
                    }

                    if let settingsURL = alert.suggestedSettingsURL, let url = URL(string: settingsURL) {
                        Button {
                            NSWorkspace.shared.open(url)
                            engine.dismissIslandAlert()
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "gearshape")
                                    .font(.system(size: 9.5, weight: .semibold))
                                Text("macOS Settings")
                                    .font(.system(size: 10.5, weight: .medium))
                            }
                            .foregroundStyle(UI.primaryText)
                            .padding(.horizontal, 8.5)
                            .padding(.vertical, 5)
                            .background(UI.controlFill, in: Capsule())
                            .overlay(Capsule().strokeBorder(UI.tileStroke, lineWidth: 0.6))
                        }
                        .buttonStyle(MonoPressableButtonStyle())
                        .help("Open macOS System Settings for this item")
                    }

                    Spacer(minLength: 4)

                    Button {
                        engine.dismissIslandAlert()
                        SettingsWindowController.shared.show(tab: "security")
                    } label: {
                        HStack(spacing: 3.5) {
                            Image(systemName: "shield.lefthalf.filled")
                                .font(.system(size: 9.5, weight: .semibold))
                            Text("Security Guard")
                                .font(.system(size: 10.5, weight: .medium))
                        }
                        .foregroundStyle(UI.secondaryText)
                        .padding(.horizontal, 8.5)
                        .padding(.vertical, 5)
                        .background(UI.tileFill, in: Capsule())
                        .overlay(Capsule().strokeBorder(UI.tileStroke, lineWidth: 0.6))
                    }
                    .buttonStyle(MonoPressableButtonStyle())
                    .help("Open KramaIsland Security Guard report & posture audit")
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 8)
        .padding(.bottom, 12)
        .onHover { hovering in
            engine.isAlertHovered = hovering
        }
    }
}
