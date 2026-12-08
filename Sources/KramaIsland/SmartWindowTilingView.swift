import AppKit
import SwiftUI

// MARK: - Drop Target Frame Preference Key

private struct SmartDropFramePreferenceKey: PreferenceKey {
    static var defaultValue: [SmartDropTarget: CGRect] = [:]

    static func reduce(value: inout [SmartDropTarget: CGRect], nextValue: () -> [SmartDropTarget: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

private extension View {
    func publishDropTarget(_ target: SmartDropTarget) -> some View {
        background(
            GeometryReader { geo in
                Color.clear.preference(
                    key: SmartDropFramePreferenceKey.self,
                    value: [target: geo.frame(in: .global)]
                )
            }
        )
    }
}

// MARK: - Dynamic Island Smart Window Tiling View

/// Apple Native Monochrome Smart Window Tiling UI rendered directly inside the expanded Dynamic Island.
/// Supports dragging any window onto the island to pick from 7 layouts, persistent multi-window
/// slot sessions (3 Columns, 2×2 Grid, Focus + Two Side), manual slot assignment, Auto-Fill preview,
/// Escape cancel, Undo restore, and Accessibility permission / error states.
struct SmartTilingIslandView: View {
    @ObservedObject var coordinator: WindowArrangementCoordinator
    let displayID: CGDirectDisplayID

    var body: some View {
        Group {
            switch coordinator.phase {
            case .islandHover(let win, _),
                 .layoutHover(let win, _, _),
                 .dropAccepted(let win, _),
                 .arranging(let win, _):
                if let activeSession = coordinator.session {
                    multiWindowSessionBody(session: activeSession, draggingWindow: win)
                } else {
                    layoutPickerBody(window: win)
                }

            case .multiWindowSession(let activeSession):
                multiWindowSessionBody(session: activeSession, draggingWindow: nil)

            case .completed(let message, let canUndo, let lastWindow):
                completedBar(message: message, canUndo: canUndo, lastWindow: lastWindow)

            case .cancelled(let message):
                cancelledBar(message: message)

            case .permissionNeeded:
                permissionPromptBar

            case .error(let err):
                errorBar(err)

            case .idle, .dragDetected:
                EmptyView()
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 6)
        .padding(.bottom, 11)
        .foregroundStyle(UI.primaryText)
        .onPreferenceChange(SmartDropFramePreferenceKey.self) { localFrames in
            publishScreenFrames(localFrames)
        }
    }

    /// Converts SwiftUI `.global` rects (top-left origin inside `NotchPanel`) to AppKit screen coordinates.
    private func publishScreenFrames(_ localFrames: [SmartDropTarget: CGRect]) {
        guard let panelFrame = NSApp.windows.first(where: { ($0 as? NotchPanel)?.displayID == displayID })?.frame else {
            return
        }
        var screenFrames: [SmartDropTarget: NSRect] = [:]
        screenFrames.reserveCapacity(localFrames.count)
        for (target, r) in localFrames {
            screenFrames[target] = NSRect(
                x: panelFrame.minX + r.minX,
                y: panelFrame.maxY - r.maxY,
                width: r.width,
                height: r.height
            )
        }
        coordinator.updateDropTargetFrames(screenFrames)
    }

    // MARK: - 1. Seven-Layout Drag Picker

    private func layoutPickerBody(window: TrackedWindow) -> some View {
        let hoveredLayout: SmartTileLayout? = {
            if case .layout(let l) = coordinator.hoveredTarget { return l }
            return nil
        }()
        let isArranging: Bool = {
            if case .arranging = coordinator.phase { return true }
            return false
        }()

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 7) {
                Image(nsImage: window.appIcon)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 16, height: 16)
                Text(window.displayLabel)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(UI.primaryText)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .help(window.displayLabel)
                Spacer(minLength: 6)

                if isArranging {
                    HStack(spacing: 5) {
                        ProgressView().controlSize(.mini).scaleEffect(0.75)
                        Text("Arranging…")
                            .font(UI.metaFont)
                            .foregroundStyle(UI.secondaryText)
                    }
                } else if let hoveredLayout {
                    CompactStatusPill(
                        text: hoveredLayout.isMultiWindow ? "\(hoveredLayout.title) · Slot 1" : hoveredLayout.title,
                        emphasized: true
                    )
                } else {
                    Text("Drop onto a layout · Esc to cancel")
                        .font(UI.metaFont)
                        .foregroundStyle(UI.tertiaryText)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 2)

            HStack(spacing: 6) {
                ForEach(SmartTileLayout.allCases) { layout in
                    LayoutPreviewCard(
                        layout: layout,
                        isHovered: hoveredLayout == layout
                    )
                    .publishDropTarget(.layout(layout))
                }
            }
        }
    }

    // MARK: - 2. Persistent Multi-Window Session

    private func multiWindowSessionBody(session: LayoutSession, draggingWindow: TrackedWindow?) -> some View {
        let hoveredSlot: Int? = {
            if case .sessionSlot(let idx) = coordinator.hoveredTarget { return idx }
            return nil
        }()

        return VStack(alignment: .leading, spacing: 8) {
            // Session command header
            HStack(spacing: 7) {
                Image(systemName: "rectangle.split.3x1")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(UI.secondaryText)
                Text(session.layout.title)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(UI.primaryText)
                CompactStatusPill(text: "\(session.filledCount) / \(session.totalSlots)")

                if let draggingWindow {
                    HStack(spacing: 4) {
                        Image(nsImage: draggingWindow.appIcon)
                            .resizable()
                            .interpolation(.high)
                            .frame(width: 13, height: 13)
                        Text("Drop into any slot")
                            .font(UI.metaFont)
                            .foregroundStyle(UI.secondaryText)
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: 4)

                if draggingWindow == nil {
                    if !session.isComplete {
                        PillButton(
                            title: "Auto-Fill",
                            symbol: "sparkles",
                            small: true,
                            help: "Preview and arrange eligible open windows into remaining slots"
                        ) {
                            coordinator.prepareAutoFillPreview()
                        }
                    }
                    PillButton(
                        title: "Undo",
                        symbol: "arrow.uturn.backward",
                        small: true,
                        help: "Restore the previous window position"
                    ) {
                        coordinator.undoLastArrangement()
                    }
                    PillButton(
                        title: "Done",
                        prominent: true,
                        small: true,
                        help: "Finish session and keep arranged windows"
                    ) {
                        coordinator.finishSessionKeepingWindows()
                    }
                    IconButton(
                        symbol: "xmark",
                        size: 20,
                        help: "Close session (Esc)"
                    ) {
                        coordinator.cancelActiveOperation()
                    }
                }
            }
            .padding(.horizontal, 2)

            // Interactive spatial slot map matching the session's real geometry
            sessionSpatialSlots(session: session, hoveredSlot: hoveredSlot)

            // Inline manual window picker when user clicked a slot
            if let pickerSlot = coordinator.manualPickerSlotIndex, draggingWindow == nil {
                manualWindowPicker(slotIndex: pickerSlot, session: session)
                    .transition(.opacity)
            }

            // Explicit Auto-Fill confirmation preview
            if let preview = coordinator.autoFillPreview, draggingWindow == nil {
                autoFillPreviewBanner(candidates: preview)
                    .transition(.opacity)
            }
        }
    }

    @ViewBuilder
    private func sessionSpatialSlots(session: LayoutSession, hoveredSlot: Int?) -> some View {
        switch session.layout {
        case .threeColumns:
            HStack(spacing: 6) {
                ForEach(session.layout.slots) { slot in
                    sessionSlotTile(slot: slot, session: session, isHovered: hoveredSlot == slot.index)
                        .frame(height: 54)
                        .publishDropTarget(.sessionSlot(slot.index))
                }
            }

        case .fourGrid:
            VStack(spacing: 6) {
                HStack(spacing: 6) {
                    sessionSlotTile(slot: session.layout.slots[0], session: session, isHovered: hoveredSlot == 0)
                        .frame(height: 44)
                        .publishDropTarget(.sessionSlot(0))
                    sessionSlotTile(slot: session.layout.slots[1], session: session, isHovered: hoveredSlot == 1)
                        .frame(height: 44)
                        .publishDropTarget(.sessionSlot(1))
                }
                HStack(spacing: 6) {
                    sessionSlotTile(slot: session.layout.slots[2], session: session, isHovered: hoveredSlot == 2)
                        .frame(height: 44)
                        .publishDropTarget(.sessionSlot(2))
                    sessionSlotTile(slot: session.layout.slots[3], session: session, isHovered: hoveredSlot == 3)
                        .frame(height: 44)
                        .publishDropTarget(.sessionSlot(3))
                }
            }

        case .focusTwoSide:
            HStack(spacing: 6) {
                sessionSlotTile(slot: session.layout.slots[0], session: session, isHovered: hoveredSlot == 0)
                    .frame(maxWidth: .infinity)
                    .frame(height: 94)
                    .publishDropTarget(.sessionSlot(0))
                VStack(spacing: 6) {
                    sessionSlotTile(slot: session.layout.slots[1], session: session, isHovered: hoveredSlot == 1)
                        .frame(height: 44)
                        .publishDropTarget(.sessionSlot(1))
                    sessionSlotTile(slot: session.layout.slots[2], session: session, isHovered: hoveredSlot == 2)
                        .frame(height: 44)
                        .publishDropTarget(.sessionSlot(2))
                }
                .frame(width: 200)
            }

        default:
            EmptyView()
        }
    }

    private func sessionSlotTile(slot: SmartTileSlot, session: LayoutSession, isHovered: Bool) -> some View {
        let assigned = session.assignments[slot.index]
        let isPicking = coordinator.manualPickerSlotIndex == slot.index

        return Button {
            coordinator.toggleManualPicker(forSlot: slot.index)
        } label: {
            Group {
                if let assigned {
                    HStack(spacing: 7) {
                        Image(nsImage: assigned.window.appIcon)
                            .resizable()
                            .interpolation(.high)
                            .frame(width: 20, height: 20)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(assigned.window.appName)
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(isHovered ? UI.onActiveSurface : UI.primaryText)
                                .lineLimit(1)
                            Text(slot.shortLabel)
                                .font(.system(size: 9, weight: .medium))
                                .foregroundStyle(isHovered ? UI.onActiveSurface.opacity(0.72) : UI.secondaryText)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 2)
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(isHovered ? UI.onActiveSurface : UI.secondaryText)
                    }
                    .padding(.horizontal, 9)
                } else {
                    VStack(spacing: 2.5) {
                        HStack(spacing: 4) {
                            Image(systemName: isHovered ? "arrow.down.circle.fill" : "plus.circle")
                                .font(.system(size: 10, weight: .semibold))
                            Text(slot.title)
                                .font(.system(size: 10, weight: .semibold))
                                .lineLimit(1)
                        }
                        .foregroundStyle(isHovered ? UI.onActiveSurface : UI.primaryText.opacity(0.86))
                        Text(isHovered ? "Release to place" : "Drag window or click")
                            .font(.system(size: 9, weight: .regular))
                            .foregroundStyle(isHovered ? UI.onActiveSurface.opacity(0.72) : UI.tertiaryText)
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 6)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(
                isHovered ? UI.activeSurface
                    : (assigned != nil ? UI.tileActiveFill : (isPicking ? UI.tileHoverFill : UI.tileFill)),
                in: RoundedRectangle(cornerRadius: UI.tileRadius, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: UI.tileRadius, style: .continuous)
                    .strokeBorder(
                        isHovered ? Color.white.opacity(0.85)
                            : (assigned != nil ? UI.tileActiveStroke : Color.white.opacity(isPicking ? 0.30 : 0.14)),
                        style: assigned != nil || isHovered
                            ? StrokeStyle(lineWidth: 0.85)
                            : StrokeStyle(lineWidth: 0.85, dash: [4, 3])
                    )
            )
            .contentShape(RoundedRectangle(cornerRadius: UI.tileRadius, style: .continuous))
        }
        .buttonStyle(MonoPressableButtonStyle())
        .help(assigned.map { "\(slot.title): \($0.window.displayLabel) · Click to replace" } ?? "Drag a window onto \(slot.title) or click to choose an open window")
    }

    private func manualWindowPicker(slotIndex: Int, session: LayoutSession) -> some View {
        let slotTitle = session.layout.slots[safe: slotIndex]?.title ?? "Slot \(slotIndex + 1)"
        return VStack(alignment: .leading, spacing: 6) {
            HairlineDivider()
            HStack {
                Text("ASSIGN TO \(slotTitle.uppercased())")
                    .font(UI.sectionTitle)
                    .tracking(0.6)
                    .foregroundStyle(UI.secondaryText)
                Spacer()
                Button("Close") { coordinator.manualPickerSlotIndex = nil }
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(UI.secondaryText)
                    .buttonStyle(.plain)
            }
            if coordinator.eligibleWindowsForPicker.isEmpty {
                Text("No other open resizable windows found. Open another app or drag a window here.")
                    .font(UI.body(10.5))
                    .foregroundStyle(UI.secondaryText)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 5) {
                        ForEach(coordinator.eligibleWindowsForPicker) { win in
                            Button {
                                coordinator.assignWindowManually(win, toSlot: slotIndex)
                            } label: {
                                HStack(spacing: 5.5) {
                                    Image(nsImage: win.appIcon)
                                        .resizable()
                                        .interpolation(.high)
                                        .frame(width: 15, height: 15)
                                    Text(win.appName)
                                        .font(.system(size: 10, weight: .medium))
                                        .foregroundStyle(UI.primaryText)
                                        .lineLimit(1)
                                }
                                .padding(.horizontal, 8)
                                .frame(height: 26)
                                .background(UI.controlFill, in: RoundedRectangle(cornerRadius: UI.pillRadius, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: UI.pillRadius, style: .continuous)
                                        .strokeBorder(UI.tileStroke, lineWidth: 0.6)
                                )
                            }
                            .buttonStyle(MonoPressableButtonStyle())
                            .help("Place \(win.displayLabel) in \(slotTitle)")
                        }
                    }
                }
            }
        }
        .padding(.top, 2)
    }

    private func autoFillPreviewBanner(candidates: [AutoFillCandidate]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HairlineDivider()
            HStack(spacing: 6) {
                Text("AUTO-FILL PREVIEW")
                    .font(UI.sectionTitle)
                    .tracking(0.6)
                    .foregroundStyle(UI.secondaryText)
                Spacer()
                PillButton(title: "Cancel", small: true) {
                    coordinator.cancelAutoFillPreview()
                }
                PillButton(title: "Apply (\(candidates.count))", prominent: true, small: true) {
                    coordinator.commitAutoFillPreview()
                }
            }
            HStack(spacing: 6) {
                ForEach(candidates) { item in
                    HStack(spacing: 5) {
                        Image(nsImage: item.window.appIcon)
                            .resizable()
                            .interpolation(.high)
                            .frame(width: 14, height: 14)
                        VStack(alignment: .leading, spacing: 0.5) {
                            Text(item.window.appName)
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(UI.primaryText)
                                .lineLimit(1)
                            Text("→ \(item.slotTitle)")
                                .font(.system(size: 8.5, weight: .medium))
                                .foregroundStyle(UI.secondaryText)
                        }
                    }
                    .padding(.horizontal, 7)
                    .padding(.vertical, 4)
                    .background(UI.tileFill, in: RoundedRectangle(cornerRadius: UI.pillRadius, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: UI.pillRadius, style: .continuous)
                            .strokeBorder(UI.tileStroke, lineWidth: 0.6)
                    )
                }
            }
        }
        .padding(.top, 2)
    }

    // MARK: - 3. Feedback, Permission & Error Bars

    private func completedBar(message: String, canUndo: Bool, lastWindow: TrackedWindow?) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(UI.primaryText)
            Text(message)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(UI.primaryText)
                .lineLimit(1)
            Spacer(minLength: 4)
            if let lastWindow, message.contains(SmartTileLayout.fillScreen.title) {
                PillButton(title: "Full Screen", symbol: "arrow.up.left.and.arrow.down.right", small: true,
                           help: "Enter native macOS Full Screen space") {
                    coordinator.triggerNativeFullScreen(for: lastWindow)
                }
            }
            if canUndo {
                PillButton(title: "Undo", symbol: "arrow.uturn.backward", small: true, help: "Restore original window size & position") {
                    coordinator.undoLastArrangement()
                }
            }
            IconButton(symbol: "xmark", size: 20, help: "Dismiss") {
                coordinator.dismissErrorOrPrompt()
            }
        }
        .padding(.vertical, 2)
    }

    private func cancelledBar(message: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "arrow.uturn.backward.circle.fill")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(UI.secondaryText)
            Text(message)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(UI.secondaryText)
                .lineLimit(1)
            Spacer()
        }
        .padding(.vertical, 2)
    }

    private var permissionPromptBar: some View {
        HStack(spacing: 9) {
            Image(systemName: "accessibility")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(UI.primaryText)
                .frame(width: 26, height: 26)
                .background(UI.controlFill, in: Circle())
            VStack(alignment: .leading, spacing: 1) {
                Text("Accessibility Required")
                    .font(.system(size: 11.5, weight: .semibold))
                Text("Enable KramaIsland in Privacy & Security ▸ Accessibility to tile windows.")
                    .font(UI.body(10))
                    .foregroundStyle(UI.secondaryText)
                    .lineLimit(2)
            }
            Spacer(minLength: 4)
            PillButton(title: "Open Settings", prominent: true, small: true) {
                AccessibilityPermissionManager.requestAndOpenSettings()
                coordinator.dismissErrorOrPrompt()
            }
            IconButton(symbol: "xmark", size: 20, help: "Dismiss") {
                coordinator.dismissErrorOrPrompt()
            }
        }
        .padding(.vertical, 2)
    }

    private func errorBar(_ error: WindowTilingError) -> some View {
        HStack(spacing: 9) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(UI.semanticWarning)
            Text(error.localizedDescription)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(UI.primaryText)
                .lineLimit(2)
            Spacer(minLength: 4)
            if error == .accessibilityPermissionDenied {
                PillButton(title: "Open Settings", prominent: true, small: true) {
                    AccessibilityPermissionManager.requestAndOpenSettings()
                    coordinator.dismissErrorOrPrompt()
                }
            }
            IconButton(symbol: "xmark", size: 20, help: "Dismiss") {
                coordinator.dismissErrorOrPrompt()
            }
        }
        .padding(.vertical, 2)
    }
}

// MARK: - Monochrome Layout Preview Card & Mini Diagram

private struct LayoutPreviewCard: View {
    let layout: SmartTileLayout
    let isHovered: Bool

    var body: some View {
        VStack(spacing: 5) {
            LayoutMiniDiagram(layout: layout, highlighted: isHovered)
                .frame(height: 36)

            Text(layout.shortLabel)
                .font(.system(size: 9.5, weight: isHovered ? .semibold : .medium))
                .foregroundStyle(isHovered ? UI.primaryText : UI.secondaryText)
                .lineLimit(1)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity)
        .background(
            isHovered ? UI.tileActiveFill : UI.tileFill,
            in: RoundedRectangle(cornerRadius: UI.tileRadius, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: UI.tileRadius, style: .continuous)
                .strokeBorder(
                    isHovered ? Color.white.opacity(0.42) : UI.tileStroke,
                    lineWidth: isHovered ? 1.1 : 0.7
                )
        )
        .animation(UI.smoothTransition, value: isHovered)
    }
}

private struct LayoutMiniDiagram: View {
    let layout: SmartTileLayout
    let highlighted: Bool

    var body: some View {
        GeometryReader { geo in
            let pad: CGFloat = 3
            let innerW = max(1, geo.size.width - pad * 2)
            let innerH = max(1, geo.size.height - pad * 2)

            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(Color.white.opacity(0.035))
                    .overlay(
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .strokeBorder(Color.white.opacity(highlighted ? 0.22 : 0.08), lineWidth: 0.65)
                    )

                ForEach(layout.slots) { slot in
                    let r = slot.normalizedRect
                    let gap: CGFloat = 2
                    let x = pad + innerW * r.minX + (slot.insetEdges.left ? gap / 2 : 0)
                    let y = pad + innerH * r.minY + (slot.insetEdges.top ? gap / 2 : 0)
                    let w = max(4, innerW * r.width - (slot.insetEdges.left ? gap / 2 : 0) - (slot.insetEdges.right ? gap / 2 : 0))
                    let h = max(4, innerH * r.height - (slot.insetEdges.top ? gap / 2 : 0) - (slot.insetEdges.bottom ? gap / 2 : 0))
                    let isPrimarySlot = (slot.index == 0)

                    RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                        .fill(
                            highlighted
                                ? (isPrimarySlot ? UI.activeSurface : Color.white.opacity(0.30))
                                : (isPrimarySlot ? Color.white.opacity(0.28) : Color.white.opacity(0.14))
                        )
                        .frame(width: w, height: h)
                        .offset(x: x, y: y)
                }
            }
        }
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
