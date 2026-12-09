import AppKit
import SwiftUI

/// Compact Dynamic Island notification banner:
/// - Sleek 332 pt capsule under the notch with subtle app-tinted dark glass
/// - Crisp 28×28 app icon with contextual micro-badge (OTP / Meeting / Private)
/// - Live relative timestamp, optional queue chip (`+N`), and hover quick actions
/// - Compact one-click `Copy OTP` and `Join / Open` action pills
/// - Ultra-thin bottom auto-dismiss hairline that pauses while hovering
struct NotificationBannerView: View {
    let note: NotchNotification
    let queueCount: Int
    let isHovered: Bool
    let duration: TimeInterval
    let onOpen: () -> Void
    let onDismiss: () -> Void
    let onOpenShade: () -> Void
    let onMuteApp: () -> Void
    let onCopyOTP: (String) -> Void
    let onOpenURL: (URL) -> Void

    @ObservedObject private var settings = AppSettings.shared
    @State private var copiedCode = false
    @State private var copiedText = false
    @State private var remainingFraction: CGFloat = 1.0

    private var hideBody: Bool { settings.privacyHideNotificationBody }
    private var showsSubtitle: Bool { !hideBody && !note.title.isEmpty && !note.subtitle.isEmpty && note.subtitle != note.sourceLabel }
    private var activeOTP: String? { (!hideBody && settings.notificationDetectOTP) ? note.otpCode : nil }
    private var activeURL: URL? { hideBody ? nil : note.actionURL }

    private var accentTint: Color {
        ArtworkPalette.color(for: note.icon) ?? note.category.tint
    }

    private var hasActions: Bool {
        activeOTP != nil || activeURL != nil || isHovered
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 9) {
                appIconBadge

                VStack(alignment: .leading, spacing: 1.5) {
                    // Compact eyebrow row: category dot, app/web source, time, queue chip, actions
                    HStack(spacing: 5) {
                        Circle()
                            .fill(note.category.tint)
                            .frame(width: 4.5, height: 4.5)
                        Text(note.sourceLabel.uppercased())
                            .font(.system(size: 8, weight: .semibold))
                            .tracking(0.55)
                            .foregroundStyle(.white.opacity(0.64))
                            .lineLimit(1)

                        Spacer(minLength: 4)

                        if queueCount > 0 {
                            Button(action: onOpenShade) {
                                Text("+\(queueCount)")
                                    .font(.system(size: 8.5, weight: .bold, design: .rounded))
                                    .monospacedDigit()
                                    .foregroundStyle(.white.opacity(0.92))
                                    .padding(.horizontal, 5)
                                    .frame(height: 15)
                                    .background(UI.controlFill, in: Capsule())
                                    .overlay(Capsule().strokeBorder(Color.white.opacity(0.16), lineWidth: 0.5))
                            }
                            .buttonStyle(MonoPressableButtonStyle())
                            .help("\(queueCount) more notification\(queueCount == 1 ? "" : "s") — click to open Inbox")
                        }

                        Text(Self.relative(note.date))
                            .font(.system(size: 8.5, weight: .medium))
                            .monospacedDigit()
                            .foregroundStyle(UI.tertiaryText)

                        if isHovered {
                            IconButton(symbol: "bell.slash.fill", size: 16, help: "Mute \(note.appName) in KramaIsland", action: onMuteApp)
                                .transition(.opacity.combined(with: .scale(scale: 0.88)))
                        }
                        IconButton(symbol: "xmark", size: 16, help: "Dismiss", action: onDismiss)
                    }

                    // Primary headline
                    Text(note.headline)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(UI.primaryText)
                        .lineLimit(1)

                    // Optional secondary subtitle
                    if showsSubtitle {
                        Text(note.subtitle)
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(.white.opacity(0.80))
                            .lineLimit(1)
                    }

                    // Compact body text or privacy shield
                    if hideBody {
                        HStack(spacing: 4) {
                            Image(systemName: "lock.fill")
                                .font(.system(size: 8, weight: .semibold))
                                .foregroundStyle(UI.semanticWarning)
                            Text("Notification preview hidden")
                                .font(.system(size: 10, weight: .regular))
                                .foregroundStyle(UI.secondaryText)
                        }
                    } else if !note.body.isEmpty {
                        Text(note.body)
                            .font(.system(size: 10, weight: .regular))
                            .foregroundStyle(.white.opacity(0.68))
                            .lineLimit(showsSubtitle ? 1 : 2)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    // Contextual compact action strip (OTP quick-copy, meeting join, hover open/copy)
                    if hasActions {
                        actionBar
                            .padding(.top, 3)
                            .transition(.opacity)
                    }
                }
            }
            .padding(.horizontal, 10)
            .padding(.top, 6)
            .padding(.bottom, 7)

            // Ultra-thin countdown bar (pauses cleanly while hovered)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Rectangle().fill(Color.white.opacity(0.06))
                    Rectangle()
                        .fill(
                            LinearGradient(
                                colors: [accentTint.opacity(0.70), accentTint],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                        .frame(width: geo.size.width * remainingFraction)
                }
            }
            .frame(height: 1.5)
            .padding(.horizontal, 14)
            .padding(.bottom, 4)
            .opacity(isHovered ? 0.30 : 0.78)
        }
        .background(
            LinearGradient(
                colors: [accentTint.opacity(0.11), Color.clear],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .allowsHitTesting(false)
        )
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .onTapGesture(perform: onOpen)
        .animation(Motion.quick, value: isHovered)
        .onAppear { startProgressBar() }
        .onChange(of: note.id) { _ in startProgressBar() }
        .onChange(of: isHovered) { hovering in
            if hovering {
                withAnimation(.easeOut(duration: 0.12)) {
                    remainingFraction = max(remainingFraction, 0.25)
                }
            } else {
                withAnimation(.linear(duration: 1.5)) {
                    remainingFraction = 0
                }
            }
        }
    }

    private var appIconBadge: some View {
        ZStack(alignment: .bottomTrailing) {
            Image(nsImage: note.icon)
                .resizable()
                .interpolation(.high)
                .frame(width: 28, height: 28)
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                .shadow(color: .black.opacity(0.30), radius: 4, y: 1.5)

            if let badge = cornerBadge {
                Image(systemName: badge.symbol)
                    .font(.system(size: 6.5, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 12, height: 12)
                    .background(badge.tint, in: Circle())
                    .overlay(Circle().strokeBorder(Color.black, lineWidth: 1.2))
                    .offset(x: 2, y: 2)
            }
        }
        .padding(.top, 1)
    }

    private var cornerBadge: (symbol: String, tint: Color)? {
        if hideBody { return ("lock.fill", UI.semanticWarning) }
        if activeOTP != nil { return ("key.fill", UI.info) }
        if activeURL != nil && note.isMeetingLink { return ("video.fill", UI.semanticPositive) }
        return nil
    }

    private var actionBar: some View {
        HStack(spacing: 5) {
            if let code = activeOTP {
                Button {
                    copiedCode = true
                    onCopyOTP(code)
                } label: {
                    HStack(spacing: 3.5) {
                        Image(systemName: copiedCode ? "checkmark" : "key.fill")
                            .font(.system(size: 8.5, weight: .bold))
                        Text(copiedCode ? "Copied \(code)" : "Copy \(code)")
                            .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .lineLimit(1)
                    }
                    .foregroundStyle(copiedCode ? UI.onActiveSurface : UI.primaryText)
                    .padding(.horizontal, 7)
                    .frame(height: 18)
                    .background(copiedCode ? UI.semanticPositive : UI.tileActiveFill, in: Capsule())
                    .overlay(Capsule().strokeBorder((copiedCode ? UI.semanticPositive : Color.white).opacity(0.28), lineWidth: 0.6))
                }
                .buttonStyle(MonoPressableButtonStyle())
            }

            if let url = activeURL {
                Button { onOpenURL(url) } label: {
                    HStack(spacing: 3.5) {
                        Image(systemName: note.isMeetingLink ? "video.fill" : "arrow.up.right")
                            .font(.system(size: 8.5, weight: .bold))
                        Text(note.isMeetingLink ? "Join" : "Open Link")
                            .font(.system(size: 9.5, weight: .semibold))
                            .lineLimit(1)
                    }
                    .foregroundStyle(UI.primaryText)
                    .padding(.horizontal, 7)
                    .frame(height: 18)
                    .background((note.isMeetingLink ? UI.semanticPositive.opacity(0.24) : UI.controlFill), in: Capsule())
                    .overlay(Capsule().strokeBorder((note.isMeetingLink ? UI.semanticPositive : Color.white).opacity(0.24), lineWidth: 0.6))
                }
                .buttonStyle(MonoPressableButtonStyle())
            }

            if isHovered {
                compactBannerAction(title: "Open", symbol: "arrow.up.forward.app.fill", action: onOpen)
                if !hideBody, !note.body.isEmpty || !note.title.isEmpty {
                    compactBannerAction(title: copiedText ? "Copied" : "Copy", symbol: copiedText ? "checkmark" : "doc.on.doc") {
                        let text = [note.title, note.subtitle, note.body].filter { !$0.isEmpty }.joined(separator: "\n")
                        let pb = NSPasteboard.general
                        pb.clearContents()
                        pb.setString(text, forType: .string)
                        Feedback.tap()
                        copiedText = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { copiedText = false }
                    }
                }
            }
            Spacer(minLength: 0)
        }
    }

    private func compactBannerAction(title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 3) {
                Image(systemName: symbol)
                    .font(.system(size: 8, weight: .semibold))
                Text(title)
                    .font(.system(size: 9, weight: .semibold))
                    .lineLimit(1)
                    .fixedSize()
            }
            .foregroundStyle(Color.white.opacity(0.86))
            .padding(.horizontal, 6.5)
            .frame(height: 18)
            .background(UI.controlFill, in: Capsule())
            .overlay(Capsule().strokeBorder(Color.white.opacity(0.10), lineWidth: 0.55))
        }
        .buttonStyle(MonoPressableButtonStyle())
    }

    private func startProgressBar() {
        copiedCode = false
        copiedText = false
        remainingFraction = 1.0
        guard !isHovered, duration > 0 else { return }
        DispatchQueue.main.async {
            withAnimation(.linear(duration: duration)) {
                remainingFraction = 0.0
            }
        }
    }

    private static let shortDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MMM d"
        return f
    }()

    static func relative(_ date: Date) -> String {
        let s = max(0, Int(Date().timeIntervalSince(date)))
        if s < 60 { return "now" }
        if s < 3600 { return "\(s / 60)m" }
        if s < 86400 { return "\(s / 3600)h" }
        let days = s / 86400
        if days < 7 { return "\(days)d" }
        return shortDateFormatter.string(from: date)
    }
}
