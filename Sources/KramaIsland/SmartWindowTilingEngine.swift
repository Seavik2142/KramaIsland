import AppKit
import ApplicationServices
import Combine
import CoreGraphics
import Foundation
import SwiftUI
import UniformTypeIdentifiers

// MARK: - 1. Accessibility Permission Manager

/// Single source of truth for macOS Accessibility trust required for Smart Window Tiling.
/// Never bypasses macOS permission checks.
enum AccessibilityPermissionManager {
    static var isGranted: Bool {
        AXIsProcessTrusted()
    }

    static func requestAndOpenSettings() {
        Permissions.ask(.accessibility, openPane: true)
    }
}

// MARK: - 2. Screen Geometry Provider

/// Multi-display geometry helper handling built-in displays, external monitors, HiDPI scaling,
/// different aspect ratios, Menu Bar, Dock insets, and AppKit ↔ CG/AX coordinate transforms.
enum ScreenGeometryProvider {
    /// Primary display's maxY defines the Y=0 origin for CGWindow & Accessibility coordinates.
    static var primaryMaxY: CGFloat {
        let mainID = CGMainDisplayID()
        if let main = NSScreen.screens.first(where: { $0.displayID == mainID }) {
            return main.frame.maxY
        }
        return NSScreen.screens.first?.frame.maxY ?? 0
    }

    static func screen(for displayID: CGDirectDisplayID) -> NSScreen? {
        NSScreen.screens.first { $0.displayID == displayID }
    }

    static func screen(containingAppKitPoint pt: NSPoint) -> NSScreen? {
        NSScreen.screens.first { $0.frame.contains(pt) } ?? NSScreen.main ?? NSScreen.screens.first
    }

    static func appKitToAX(_ pt: CGPoint) -> CGPoint {
        CGPoint(x: pt.x, y: primaryMaxY - pt.y)
    }

    static func axToAppKit(_ rect: CGRect) -> NSRect {
        NSRect(
            x: rect.origin.x,
            y: primaryMaxY - rect.maxY,
            width: rect.width,
            height: rect.height
        )
    }

    /// Usable working area in Accessibility/CG coordinates (respecting Menu Bar and Dock).
    static func axVisibleFrame(for screen: NSScreen) -> CGRect {
        let vf = screen.visibleFrame
        return CGRect(
            x: vf.minX,
            y: primaryMaxY - vf.maxY,
            width: vf.width,
            height: vf.height
        )
    }
}

// MARK: - 3. Layouts & Centralized WindowFrameCalculator

/// One rectangular slot inside a Smart Tiling layout, expressed in normalized visible-frame units `[0, 1]`.
struct SmartTileSlot: Identifiable, Equatable, Hashable {
    let index: Int
    let title: String
    let shortLabel: String
    /// Normalized `(x, y, w, h)` within the usable visible display area (top-left origin).
    let normalizedRect: CGRect
    /// Number of interior gaps bordering each side `(left, top, right, bottom)` in half-gap units.
    let insetEdges: (left: Bool, top: Bool, right: Bool, bottom: Bool)

    var id: Int { index }

    static func == (lhs: SmartTileSlot, rhs: SmartTileSlot) -> Bool {
        lhs.index == rhs.index && lhs.title == rhs.title && lhs.normalizedRect == rhs.normalizedRect
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(index)
        hasher.combine(title)
    }
}

/// All 7 Dynamic Island Smart Tiling layouts (4 single-window + 3 persistent multi-window layouts).
enum SmartTileLayout: String, CaseIterable, Identifiable, Equatable {
    case fillScreen
    case leftHalf
    case rightHalf
    case centered
    case threeColumns
    case fourGrid
    case focusTwoSide

    var id: String { rawValue }

    var title: String {
        switch self {
        case .fillScreen:   return "Fill Screen"
        case .leftHalf:     return "Left Half"
        case .rightHalf:    return "Right Half"
        case .centered:     return "Centered"
        case .threeColumns: return "Three Columns"
        case .fourGrid:     return "Four Grid (2×2)"
        case .focusTwoSide: return "Focus + Two Side"
        }
    }

    var shortLabel: String {
        switch self {
        case .fillScreen:   return "Fill"
        case .leftHalf:     return "Left"
        case .rightHalf:    return "Right"
        case .centered:     return "Center"
        case .threeColumns: return "3 Cols"
        case .fourGrid:     return "2×2 Grid"
        case .focusTwoSide: return "Focus + 2"
        }
    }

    var isMultiWindow: Bool { slots.count > 1 }

    var slots: [SmartTileSlot] {
        switch self {
        case .fillScreen:
            return [
                SmartTileSlot(index: 0, title: "Fill Screen", shortLabel: "Fill",
                              normalizedRect: CGRect(x: 0, y: 0, width: 1, height: 1),
                              insetEdges: (false, false, false, false))
            ]
        case .leftHalf:
            return [
                SmartTileSlot(index: 0, title: "Left Half", shortLabel: "Left",
                              normalizedRect: CGRect(x: 0, y: 0, width: 0.5, height: 1),
                              insetEdges: (false, false, true, false))
            ]
        case .rightHalf:
            return [
                SmartTileSlot(index: 0, title: "Right Half", shortLabel: "Right",
                              normalizedRect: CGRect(x: 0.5, y: 0, width: 0.5, height: 1),
                              insetEdges: (true, false, false, false))
            ]
        case .centered:
            return [
                SmartTileSlot(index: 0, title: "Centered Window", shortLabel: "Center",
                              normalizedRect: CGRect(x: 0.14, y: 0.09, width: 0.72, height: 0.82),
                              insetEdges: (false, false, false, false))
            ]
        case .threeColumns:
            let third = 1.0 / 3.0
            return [
                SmartTileSlot(index: 0, title: "Left Column", shortLabel: "Left",
                              normalizedRect: CGRect(x: 0, y: 0, width: third, height: 1),
                              insetEdges: (false, false, true, false)),
                SmartTileSlot(index: 1, title: "Center Column", shortLabel: "Center",
                              normalizedRect: CGRect(x: third, y: 0, width: third, height: 1),
                              insetEdges: (true, false, true, false)),
                SmartTileSlot(index: 2, title: "Right Column", shortLabel: "Right",
                              normalizedRect: CGRect(x: third * 2.0, y: 0, width: third, height: 1),
                              insetEdges: (true, false, false, false)),
            ]
        case .fourGrid:
            return [
                SmartTileSlot(index: 0, title: "Top Left", shortLabel: "Top L",
                              normalizedRect: CGRect(x: 0, y: 0, width: 0.5, height: 0.5),
                              insetEdges: (false, false, true, true)),
                SmartTileSlot(index: 1, title: "Top Right", shortLabel: "Top R",
                              normalizedRect: CGRect(x: 0.5, y: 0, width: 0.5, height: 0.5),
                              insetEdges: (true, false, false, true)),
                SmartTileSlot(index: 2, title: "Bottom Left", shortLabel: "Bot L",
                              normalizedRect: CGRect(x: 0, y: 0.5, width: 0.5, height: 0.5),
                              insetEdges: (false, true, true, false)),
                SmartTileSlot(index: 3, title: "Bottom Right", shortLabel: "Bot R",
                              normalizedRect: CGRect(x: 0.5, y: 0.5, width: 0.5, height: 0.5),
                              insetEdges: (true, true, false, false)),
            ]
        case .focusTwoSide:
            return [
                SmartTileSlot(index: 0, title: "Primary Focus", shortLabel: "Focus",
                              normalizedRect: CGRect(x: 0, y: 0, width: 0.62, height: 1.0),
                              insetEdges: (false, false, true, false)),
                SmartTileSlot(index: 1, title: "Side Top", shortLabel: "Side 1",
                              normalizedRect: CGRect(x: 0.62, y: 0, width: 0.38, height: 0.5),
                              insetEdges: (true, false, false, true)),
                SmartTileSlot(index: 2, title: "Side Bottom", shortLabel: "Side 2",
                              normalizedRect: CGRect(x: 0.62, y: 0.5, width: 0.38, height: 0.5),
                              insetEdges: (true, true, false, false)),
            ]
        }
    }
}

/// Centralized frame calculator guaranteeing exact non-overlapping, gap-aware, on-screen window
/// geometry across built-in MacBook screens, external displays, and HiDPI scales.
enum WindowFrameCalculator {
    static let minimumValidWidth: CGFloat = 120
    static let minimumValidHeight: CGFloat = 100

    static func axFrame(
        for layout: SmartTileLayout,
        slotIndex: Int,
        on screen: NSScreen,
        gap rawGap: CGFloat = CGFloat(AppSettings.shared.windowSnapGap)
    ) -> CGRect? {
        let slots = layout.slots
        guard slotIndex >= 0, slotIndex < slots.count else { return nil }
        let slot = slots[slotIndex]
        let visible = ScreenGeometryProvider.axVisibleFrame(for: screen)
        guard visible.width >= minimumValidWidth, visible.height >= minimumValidHeight else { return nil }

        let gap = max(0, min(rawGap, 24))
        // Fill Screen expands flush to 100% of the display's usable working area (zero outer margin).
        let outerInset: CGFloat = (layout == .fillScreen || layout == .centered) ? 0 : gap
        let usable = visible.insetBy(dx: outerInset, dy: outerInset)
        guard usable.width >= minimumValidWidth, usable.height >= minimumValidHeight else { return nil }

        let r = slot.normalizedRect
        let halfGap = (gap / 2.0).rounded()

        var x = usable.minX + usable.width * r.minX
        var y = usable.minY + usable.height * r.minY
        var w = usable.width * r.width
        var h = usable.height * r.height

        if slot.insetEdges.left { x += halfGap; w -= halfGap }
        if slot.insetEdges.right { w -= halfGap }
        if slot.insetEdges.top { y += halfGap; h -= halfGap }
        if slot.insetEdges.bottom { h -= halfGap }

        // Clamp strictly within visible display bounds and round to crisp points.
        let rect = CGRect(
            x: max(visible.minX, x.rounded()),
            y: max(visible.minY, y.rounded()),
            width: min(visible.width, max(minimumValidWidth, w.rounded())),
            height: min(visible.height, max(minimumValidHeight, h.rounded()))
        )

        guard rect.origin.x.isFinite, rect.origin.y.isFinite,
              rect.width.isFinite, rect.height.isFinite,
              rect.width >= minimumValidWidth, rect.height >= minimumValidHeight else {
            return nil
        }
        return rect
    }

    /// If an app enforced a minimum window size larger than the requested slot, shifts the origin
    /// so the window stays completely inside the display's usable visible area.
    static func clampedOrigin(for actualSize: CGSize, desiredOrigin: CGPoint, within visible: CGRect) -> CGPoint {
        let maxX = max(visible.minX, visible.maxX - actualSize.width)
        let maxY = max(visible.minY, visible.maxY - actualSize.height)
        return CGPoint(
            x: min(max(desiredOrigin.x, visible.minX), maxX).rounded(),
            y: min(max(desiredOrigin.y, visible.minY), maxY).rounded()
        )
    }
}

// MARK: - 4. Errors & Tracked Window Identity

enum WindowTilingError: LocalizedError, Equatable {
    case accessibilityPermissionDenied
    case noWindowDetected
    case unsupportedWindow(String)
    case attributesNotSettable(String)
    case windowClosed(String)
    case windowMinimized(String)
    case windowIsNativeFullScreen(String)
    case invalidTargetFrame
    case displayDisconnected
    case manipulationFailed(String)

    var errorDescription: String? {
        switch self {
        case .accessibilityPermissionDenied:
            return "Accessibility permission is required to arrange windows."
        case .noWindowDetected:
            return "No resizable application window was detected."
        case .unsupportedWindow(let app):
            return "\(app) does not expose a standard movable window."
        case .attributesNotSettable(let app):
            return "\(app) prevented resizing or moving this window."
        case .windowClosed(let app):
            return "\(app) closed before arrangement finished."
        case .windowMinimized(let app):
            return "\(app) was minimized during arrangement."
        case .windowIsNativeFullScreen(let app):
            return "\(app) is in native macOS Full Screen and cannot be tiled."
        case .invalidTargetFrame:
            return "Unable to compute a valid layout frame on this display."
        case .displayDisconnected:
            return "The target display was disconnected."
        case .manipulationFailed(let app):
            return "macOS refused window placement for \(app)."
        }
    }
}

/// Immutable identity of a real external macOS application window captured before Dynamic Island expands.
struct TrackedWindow: Identifiable, Equatable {
    let windowID: CGWindowID
    let pid: pid_t
    let appName: String
    let bundleID: String
    let windowTitle: String
    let appIcon: NSImage
    let axElement: AXUIElement?
    let originalAXFrame: CGRect

    var id: CGWindowID { windowID }

    var displayLabel: String {
        let cleanTitle = windowTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleanTitle.isEmpty || cleanTitle.caseInsensitiveCompare(appName) == .orderedSame {
            return appName
        }
        return "\(appName) — \(cleanTitle)"
    }

    static func == (lhs: TrackedWindow, rhs: TrackedWindow) -> Bool {
        lhs.windowID == rhs.windowID && lhs.pid == rhs.pid
    }
}

enum WindowValidationState {
    case valid
    case closed
    case minimized
    case fullScreen
}

// MARK: - 5. Native Window Detector

/// Captures external application windows on mouse-down using CoreGraphics + one-shot Accessibility
/// resolution, caching the `AXUIElement` for the entire drag session with zero per-frame AX IPC.
enum WindowDetector {
    private typealias AXGetWindowFn = @convention(c) (AXUIElement, UnsafeMutablePointer<CGWindowID>) -> AXError

    private static let axGetWindowFn: AXGetWindowFn? = {
        guard let handle = dlopen("/System/Library/Frameworks/ApplicationServices.framework/ApplicationServices", RTLD_LAZY),
              let sym = dlsym(handle, "_AXUIElementGetWindow") else { return nil }
        return unsafeBitCast(sym, to: AXGetWindowFn.self)
    }()

    private static let excludedOwnerNames: Set<String> = [
        "Window Server", "Dock", "Control Center", "Notification Center",
        "SystemUIServer", "Wallpaper", "Spotlight", "KramaIsland",
    ]

    static func windowID(for element: AXUIElement) -> CGWindowID? {
        guard let fn = axGetWindowFn else { return nil }
        var wid: CGWindowID = 0
        return fn(element, &wid) == .success && wid != 0 ? wid : nil
    }

    /// Fast single-window CGWindow bounds query (`< 0.1 ms`, zero AX IPC).
    static func currentCGFrame(for windowID: CGWindowID) -> CGRect? {
        guard let list = CGWindowListCopyWindowInfo([.optionIncludingWindow], windowID) as? [[String: Any]],
              let info = list.first,
              let dict = info[kCGWindowBounds as String] as? NSDictionary else {
            return nil
        }
        var rect = CGRect.zero
        return CGRectMakeWithDictionaryRepresentation(dict, &rect) ? rect : nil
    }

    /// Captures the topmost real external application window under an AppKit screen point BEFORE
    /// Dynamic Island expands or obscures it. Never returns KramaIsland, icons, or desktop surfaces.
    static func captureWindow(atAppKitPoint pt: NSPoint) -> TrackedWindow? {
        let cgPt = ScreenGeometryProvider.appKitToAX(pt)
        let myPID = ProcessInfo.processInfo.processIdentifier

        guard let list = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements],
            kCGNullWindowID
        ) as? [[String: Any]] else { return nil }

        for info in list {
            guard (info[kCGWindowLayer as String] as? Int) == 0,
                  let pid = info[kCGWindowOwnerPID as String] as? pid_t,
                  pid != myPID,
                  let wid = info[kCGWindowNumber as String] as? CGWindowID,
                  let boundsDict = info[kCGWindowBounds as String] as? NSDictionary else {
                continue
            }

            let owner = (info[kCGWindowOwnerName as String] as? String) ?? ""
            if excludedOwnerNames.contains(owner) { continue }

            var rect = CGRect.zero
            guard CGRectMakeWithDictionaryRepresentation(boundsDict, &rect),
                  rect.width >= 160, rect.height >= 100,
                  rect.contains(cgPt) else { continue }

            guard let app = NSRunningApplication(processIdentifier: pid),
                  app.activationPolicy == .regular,
                  !app.isTerminated else { continue }

            // Exclude Finder's full-screen desktop canvas window (it has no title and matches screen bounds).
            let rawTitle = (info[kCGWindowName as String] as? String) ?? ""
            if app.bundleIdentifier == "com.apple.finder" && rawTitle.isEmpty {
                let matchesFullScreen = NSScreen.screens.contains {
                    abs($0.frame.width - rect.width) < 4 && abs($0.frame.height - rect.height) < 4
                }
                if matchesFullScreen { continue }
            }

            let axWin = AccessibilityPermissionManager.isGranted
                ? resolveAXWindow(pid: pid, windowID: wid, expectedFrame: rect)
                : nil

            let resolvedTitle = axTitle(for: axWin) ?? rawTitle
            let resolvedFrame = (axWin.flatMap { WindowAccessibilityController.currentAXFrame(of: $0) }) ?? rect

            return TrackedWindow(
                windowID: wid,
                pid: pid,
                appName: app.localizedName ?? owner,
                bundleID: app.bundleIdentifier ?? "",
                windowTitle: resolvedTitle,
                appIcon: app.icon ?? NSWorkspace.shared.icon(for: .application),
                axElement: axWin,
                originalAXFrame: resolvedFrame
            )
        }
        return nil
    }

    /// Resolves the exact `AXUIElement` for a `CGWindowID` once per drag (with a 120 ms IPC timeout).
    static func resolveAXWindow(pid: pid_t, windowID: CGWindowID, expectedFrame: CGRect?) -> AXUIElement? {
        guard AccessibilityPermissionManager.isGranted else { return nil }
        let appEl = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(appEl, 0.12)

        var listRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(appEl, kAXWindowsAttribute as CFString, &listRef) == .success,
           let windows = listRef as? [AXUIElement] {
            // 1. Exact CGWindowID match via _AXUIElementGetWindow
            for win in windows {
                if Self.windowID(for: win) == windowID, isStandardWindow(win) {
                    AXUIElementSetMessagingTimeout(win, 0.12)
                    return win
                }
            }
            // 2. Geometry fallback if _AXUIElementGetWindow was unavailable for this element
            if let expected = expectedFrame {
                for win in windows where isStandardWindow(win) {
                    if let f = WindowAccessibilityController.currentAXFrame(of: win),
                       abs(f.origin.x - expected.origin.x) < 12,
                       abs(f.origin.y - expected.origin.y) < 12,
                       abs(f.width - expected.width) < 16 {
                        AXUIElementSetMessagingTimeout(win, 0.12)
                        return win
                    }
                }
            }
        }

        // 3. Fallback to focused window of that app if its role is standard window
        var focusedRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(appEl, kAXFocusedWindowAttribute as CFString, &focusedRef) == .success,
           let focusedRef, CFGetTypeID(focusedRef) == AXUIElementGetTypeID() {
            let win = focusedRef as! AXUIElement
            if isStandardWindow(win) {
                AXUIElementSetMessagingTimeout(win, 0.12)
                return win
            }
        }
        return nil
    }

    /// Lists eligible visible external windows (front-to-back) for manual slot picking or Auto-Fill.
    static func eligibleOpenWindows(excluding excludedIDs: Set<CGWindowID>, limit: Int = 10) -> [TrackedWindow] {
        let myPID = ProcessInfo.processInfo.processIdentifier
        guard let list = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements],
            kCGNullWindowID
        ) as? [[String: Any]] else { return [] }

        var result: [TrackedWindow] = []
        var seenWindowIDs = excludedIDs

        for info in list {
            guard (info[kCGWindowLayer as String] as? Int) == 0,
                  let pid = info[kCGWindowOwnerPID as String] as? pid_t,
                  pid != myPID,
                  let wid = info[kCGWindowNumber as String] as? CGWindowID,
                  !seenWindowIDs.contains(wid),
                  let boundsDict = info[kCGWindowBounds as String] as? NSDictionary else {
                continue
            }
            let owner = (info[kCGWindowOwnerName as String] as? String) ?? ""
            if excludedOwnerNames.contains(owner) { continue }

            var rect = CGRect.zero
            guard CGRectMakeWithDictionaryRepresentation(boundsDict, &rect),
                  rect.width >= 160, rect.height >= 100 else { continue }

            guard let app = NSRunningApplication(processIdentifier: pid),
                  app.activationPolicy == .regular,
                  !app.isTerminated,
                  !app.isHidden else { continue }

            let rawTitle = (info[kCGWindowName as String] as? String) ?? ""
            if app.bundleIdentifier == "com.apple.finder" && rawTitle.isEmpty {
                let isDesktop = NSScreen.screens.contains {
                    abs($0.frame.width - rect.width) < 4 && abs($0.frame.height - rect.height) < 4
                }
                if isDesktop { continue }
            }

            let axWin = AccessibilityPermissionManager.isGranted
                ? resolveAXWindow(pid: pid, windowID: wid, expectedFrame: rect)
                : nil
            if let axWin, WindowAccessibilityController.validate(axElement: axWin, pid: pid) != .valid {
                continue
            }

            seenWindowIDs.insert(wid)
            result.append(TrackedWindow(
                windowID: wid,
                pid: pid,
                appName: app.localizedName ?? owner,
                bundleID: app.bundleIdentifier ?? "",
                windowTitle: axTitle(for: axWin) ?? rawTitle,
                appIcon: app.icon ?? NSWorkspace.shared.icon(for: .application),
                axElement: axWin,
                originalAXFrame: axWin.flatMap { WindowAccessibilityController.currentAXFrame(of: $0) } ?? rect
            ))
            if result.count >= limit { break }
        }
        return result
    }

    private static func isStandardWindow(_ element: AXUIElement) -> Bool {
        var roleRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &roleRef) == .success,
              (roleRef as? String) == (kAXWindowRole as String) else {
            return false
        }
        var subroleRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(element, kAXSubroleAttribute as CFString, &subroleRef) == .success,
           let sub = subroleRef as? String {
            return sub == (kAXStandardWindowSubrole as String) || sub == (kAXDialogSubrole as String)
        }
        return true
    }

    private static func axTitle(for element: AXUIElement?) -> String? {
        guard let element else { return nil }
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXTitleAttribute as CFString, &ref) == .success,
              let s = ref as? String, !s.isEmpty else { return nil }
        return s
    }
}

// MARK: - 6. Window Accessibility Controller (Read, Validate, Animate & Undo)

/// Executes validated macOS Accessibility reads and geometry updates with settability checks,
/// Electron/Chromium enhanced-UI mitigation, smooth native interpolation, and structured errors.
enum WindowAccessibilityController {
    private static var activeAnimationTokens: [CGWindowID: UUID] = [:]

    static func currentAXFrame(of element: AXUIElement) -> CGRect? {
        var posRef: CFTypeRef?
        var sizeRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXPositionAttribute as CFString, &posRef) == .success,
              AXUIElementCopyAttributeValue(element, kAXSizeAttribute as CFString, &sizeRef) == .success,
              let posRef, let sizeRef else { return nil }
        var pt = CGPoint.zero
        var sz = CGSize.zero
        guard AXValueGetValue(posRef as! AXValue, .cgPoint, &pt),
              AXValueGetValue(sizeRef as! AXValue, .cgSize, &sz) else { return nil }
        return CGRect(origin: pt, size: sz)
    }

    static func validate(axElement: AXUIElement, pid: pid_t) -> WindowValidationState {
        guard let app = NSRunningApplication(processIdentifier: pid), !app.isTerminated else {
            return .closed
        }
        var roleRef: CFTypeRef?
        let roleErr = AXUIElementCopyAttributeValue(axElement, kAXRoleAttribute as CFString, &roleRef)
        if roleErr == .invalidUIElement || roleErr == .cannotComplete {
            return .closed
        }
        var minRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(axElement, kAXMinimizedAttribute as CFString, &minRef) == .success,
           (minRef as? Bool) == true {
            return .minimized
        }
        var fsRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(axElement, "AXFullScreen" as CFString, &fsRef) == .success,
           (fsRef as? Bool) == true {
            return .fullScreen
        }
        return .valid
    }

    /// Moves and resizes `tracked` to `targetAXFrame` within `screen`'s visible bounds.
    /// Verifies Accessibility permission, settability, window liveness, and post-move bounds clamping.
    static func arrange(
        window tracked: TrackedWindow,
        to targetAXFrame: CGRect,
        on screen: NSScreen,
        animate: Bool = true,
        completion: @escaping (Result<CGRect, WindowTilingError>) -> Void
    ) {
        guard AccessibilityPermissionManager.isGranted else {
            completion(.failure(.accessibilityPermissionDenied))
            return
        }
        guard let app = NSRunningApplication(processIdentifier: tracked.pid), !app.isTerminated else {
            completion(.failure(.windowClosed(tracked.appName)))
            return
        }
        guard let axWin = tracked.axElement ?? WindowDetector.resolveAXWindow(
            pid: tracked.pid, windowID: tracked.windowID, expectedFrame: nil
        ) else {
            completion(.failure(.unsupportedWindow(tracked.appName)))
            return
        }

        switch validate(axElement: axWin, pid: tracked.pid) {
        case .closed:
            completion(.failure(.windowClosed(tracked.appName)))
            return
        case .minimized:
            completion(.failure(.windowMinimized(tracked.appName)))
            return
        case .fullScreen:
            completion(.failure(.windowIsNativeFullScreen(tracked.appName)))
            return
        case .valid:
            break
        }

        var posSettable = DarwinBoolean(false)
        var sizeSettable = DarwinBoolean(false)
        let posCheck = AXUIElementIsAttributeSettable(axWin, kAXPositionAttribute as CFString, &posSettable)
        let sizeCheck = AXUIElementIsAttributeSettable(axWin, kAXSizeAttribute as CFString, &sizeSettable)
        guard (posCheck == .success && posSettable.boolValue) || (sizeCheck == .success && sizeSettable.boolValue) else {
            completion(.failure(.attributesNotSettable(tracked.appName)))
            return
        }

        let visibleAX = ScreenGeometryProvider.axVisibleFrame(for: screen)
        let token = UUID()
        activeAnimationTokens[tracked.windowID] = token

        if app.isHidden { app.unhide() }

        let applyAndVerify: (_ completionPass: Bool) -> Void = { isFinalPass in
            guard activeAnimationTokens[tracked.windowID] == token else { return }
            let ok = writeFrame(
                targetAXFrame,
                to: axWin,
                pid: tracked.pid,
                setPos: posSettable.boolValue,
                setSize: sizeSettable.boolValue
            )
            if !ok {
                if isFinalPass { completion(.failure(.manipulationFailed(tracked.appName))) }
                return
            }

            // Respect app minimum window size: clamp origin inside visible display bounds if app stayed wider/taller.
            var finalFrame = targetAXFrame
            if let actual = currentAXFrame(of: axWin) {
                let clamped = WindowFrameCalculator.clampedOrigin(
                    for: actual.size,
                    desiredOrigin: actual.origin,
                    within: visibleAX
                )
                if abs(clamped.x - actual.origin.x) > 1 || abs(clamped.y - actual.origin.y) > 1 {
                    var p = clamped
                    if let posVal = AXValueCreate(.cgPoint, &p) {
                        _ = AXUIElementSetAttributeValue(axWin, kAXPositionAttribute as CFString, posVal)
                    }
                    finalFrame = CGRect(origin: clamped, size: actual.size)
                } else {
                    finalFrame = actual
                }
            }

            if isFinalPass {
                _ = AXUIElementPerformAction(axWin, kAXRaiseAction as CFString)
                app.activate(options: [])
                completion(.success(finalFrame))
            }
        }

        // First deterministic write moves the window onto the target display and sets exact size.
        applyAndVerify(false)

        // Second settle pass (+85 ms) guarantees Chromium/Electron/AppKit windows adopt the exact
        // destination display's dimensions even after cross-display Retina scale changes or drag release.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.085) {
            applyAndVerify(true)
        }
    }

    /// Optional separate action for native macOS Full Screen (distinct from Fill Screen).
    @discardableResult
    static func enterNativeFullScreen(_ tracked: TrackedWindow) -> Bool {
        guard AccessibilityPermissionManager.isGranted,
              let axWin = tracked.axElement ?? WindowDetector.resolveAXWindow(
                pid: tracked.pid, windowID: tracked.windowID, expectedFrame: nil
              ) else { return false }
        var settable = DarwinBoolean(false)
        guard AXUIElementIsAttributeSettable(axWin, "AXFullScreen" as CFString, &settable) == .success,
              settable.boolValue else { return false }
        return AXUIElementSetAttributeValue(axWin, "AXFullScreen" as CFString, kCFBooleanTrue) == .success
    }

    private static func writeFrame(
        _ frame: CGRect,
        to window: AXUIElement,
        pid: pid_t,
        setPos: Bool,
        setSize: Bool
    ) -> Bool {
        let appEl = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(appEl, 0.12)
        AXUIElementSetMessagingTimeout(window, 0.12)

        var enhancedRef: CFTypeRef?
        let hadEnhanced = AXUIElementCopyAttributeValue(appEl, "AXEnhancedUserInterface" as CFString, &enhancedRef) == .success
            && (enhancedRef as? Bool) == true
        if hadEnhanced {
            AXUIElementSetAttributeValue(appEl, "AXEnhancedUserInterface" as CFString, kCFBooleanFalse)
        }
        defer {
            if hadEnhanced {
                AXUIElementSetAttributeValue(appEl, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
            }
        }

        var pos = frame.origin
        var size = frame.size
        guard let posVal = AXValueCreate(.cgPoint, &pos),
              let sizeVal = AXValueCreate(.cgSize, &size) else { return false }

        var rPos: AXError = .failure
        var rSize: AXError = .failure
        // Cross-display macOS Accessibility order: Position FIRST (moves window onto target display
        // so macOS uses THAT display's bounds/Retina scale), then Size, then Position again to
        // settle any aspect/min-size adjustment cleanly.
        if setPos { rPos = AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, posVal) }
        if setSize { rSize = AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, sizeVal) }
        if setPos { _ = AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, posVal) }
        return rPos == .success || rSize == .success
    }
}

// MARK: - 7. Multi-Window Layout Session Manager & Undo

struct SlotAssignment: Identifiable, Equatable {
    let slotIndex: Int
    let window: TrackedWindow
    let previousAXFrame: CGRect
    let appliedAXFrame: CGRect

    var id: Int { slotIndex }
}

struct AutoFillCandidate: Identifiable, Equatable {
    let slotIndex: Int
    let slotTitle: String
    let window: TrackedWindow

    var id: Int { slotIndex }
}

struct LayoutSession: Equatable {
    let id = UUID()
    let layout: SmartTileLayout
    let displayID: CGDirectDisplayID
    var assignments: [Int: SlotAssignment] = [:]

    var totalSlots: Int { layout.slots.count }
    var filledCount: Int { assignments.count }
    var isComplete: Bool { filledCount >= totalSlots }

    var firstEmptySlotIndex: Int? {
        layout.slots.first(where: { assignments[$0.index] == nil })?.index
    }

    var occupiedWindowIDs: Set<CGWindowID> {
        Set(assignments.values.map(\.window.windowID))
    }

    static func == (lhs: LayoutSession, rhs: LayoutSession) -> Bool {
        lhs.id == rhs.id && lhs.layout == rhs.layout && lhs.displayID == rhs.displayID && lhs.assignments == rhs.assignments
    }
}

struct UndoEntry {
    let window: TrackedWindow
    let restoreAXFrame: CGRect
    let displayID: CGDirectDisplayID
}

final class LayoutSessionManager {
    private(set) var activeSession: LayoutSession?
    private(set) var undoStack: [UndoEntry] = []

    var canUndo: Bool { !undoStack.isEmpty }

    func beginSession(layout: SmartTileLayout, displayID: CGDirectDisplayID) -> LayoutSession {
        let session = LayoutSession(layout: layout, displayID: displayID)
        activeSession = session
        return session
    }

    /// Assigns `window` into `slotIndex`. Deduplicates by `windowID` so a single window is never
    /// placed into two different slots simultaneously.
    @discardableResult
    func recordAssignment(
        slotIndex: Int,
        window: TrackedWindow,
        previousAXFrame: CGRect,
        appliedAXFrame: CGRect,
        displayID: CGDirectDisplayID
    ) -> LayoutSession? {
        undoStack.append(UndoEntry(window: window, restoreAXFrame: previousAXFrame, displayID: displayID))
        if undoStack.count > 16 { undoStack.removeFirst(undoStack.count - 16) }

        guard var session = activeSession else { return nil }
        // Remove the same window if it was previously occupying another slot in this session.
        for (existingSlot, existing) in session.assignments where existing.window.windowID == window.windowID {
            session.assignments.removeValue(forKey: existingSlot)
        }
        session.assignments[slotIndex] = SlotAssignment(
            slotIndex: slotIndex,
            window: window,
            previousAXFrame: previousAXFrame,
            appliedAXFrame: appliedAXFrame
        )
        activeSession = session
        return session
    }

    /// Removes slots whose application terminated or window closed.
    @discardableResult
    func pruneInvalidAssignments() -> LayoutSession? {
        guard var session = activeSession else { return nil }
        var changed = false
        for (slot, entry) in session.assignments {
            let app = NSRunningApplication(processIdentifier: entry.window.pid)
            if app == nil || app?.isTerminated == true {
                session.assignments.removeValue(forKey: slot)
                changed = true
            } else if let ax = entry.window.axElement,
                      WindowAccessibilityController.validate(axElement: ax, pid: entry.window.pid) == .closed {
                session.assignments.removeValue(forKey: slot)
                changed = true
            }
        }
        if changed { activeSession = session }
        return session
    }

    func buildAutoFillPreview() -> [AutoFillCandidate] {
        guard let session = activeSession else { return [] }
        let emptySlots = session.layout.slots.filter { session.assignments[$0.index] == nil }
        guard !emptySlots.isEmpty else { return [] }

        let candidates = WindowDetector.eligibleOpenWindows(
            excluding: session.occupiedWindowIDs,
            limit: emptySlots.count
        )
        return zip(emptySlots, candidates).map { slot, win in
            AutoFillCandidate(slotIndex: slot.index, slotTitle: slot.shortLabel, window: win)
        }
    }

    func popUndo() -> UndoEntry? {
        guard let last = undoStack.popLast() else { return nil }
        if var session = activeSession {
            for (slot, assigned) in session.assignments where assigned.window.windowID == last.window.windowID {
                session.assignments.removeValue(forKey: slot)
            }
            activeSession = session
        }
        return last
    }

    func clearSession() {
        activeSession = nil
    }
}

// MARK: - 8. Monochrome Target-Frame Ghost Preview Overlay

/// Subtle, click-through monochrome outline panel on the target display showing the exact
/// destination rectangle while hovering a layout or slot during a window drag.
final class TilingGhostOverlayController {
    private var panel: NSPanel?

    func show(axFrame: CGRect, label: String) {
        let appKitRect = ScreenGeometryProvider.axToAppKit(axFrame)
        guard appKitRect.width >= 80, appKitRect.height >= 60 else { hide(); return }

        if panel == nil {
            let p = NSPanel(
                contentRect: appKitRect,
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            p.level = .floating
            p.collectionBehavior = [.canJoinAllSpaces, .transient, .ignoresCycle]
            p.isOpaque = false
            p.backgroundColor = .clear
            p.hasShadow = false
            p.ignoresMouseEvents = true
            p.hidesOnDeactivate = false
            p.animationBehavior = .none
            panel = p
        }

        guard let panel else { return }
        let hosting = NSHostingView(rootView: TilingGhostFrameView(label: label))
        panel.contentView = hosting
        if panel.frame != appKitRect {
            panel.setFrame(appKitRect, display: true)
        }
        panel.orderFrontRegardless()
    }

    func hide() {
        panel?.orderOut(nil)
    }
}

private struct TilingGhostFrameView: View {
    let label: String

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color.white.opacity(0.08))
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.white.opacity(0.42), lineWidth: 1.5)
            Text(label)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Color.white.opacity(0.92))
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(Color.black.opacity(0.62), in: Capsule())
                .overlay(Capsule().strokeBorder(Color.white.opacity(0.20), lineWidth: 0.75))
        }
        .padding(2)
    }
}

// MARK: - 9. Drop Target & Interaction State Machine

enum SmartDropTarget: Equatable, Hashable {
    case layout(SmartTileLayout)
    case sessionSlot(Int)
}

enum SmartTilingPhase: Equatable {
    case idle
    case dragDetected(TrackedWindow)
    case islandHover(TrackedWindow, displayID: CGDirectDisplayID)
    case layoutHover(TrackedWindow, displayID: CGDirectDisplayID, target: SmartDropTarget)
    case dropAccepted(TrackedWindow, target: SmartDropTarget)
    case arranging(TrackedWindow, target: SmartDropTarget)
    case multiWindowSession(LayoutSession)
    case completed(message: String, canUndo: Bool, lastWindow: TrackedWindow?)
    case cancelled(message: String)
    case permissionNeeded
    case error(WindowTilingError)
}

/// Unifies `WindowDragMonitor`, `WindowDetector`, `WindowFrameCalculator`,
/// `WindowAccessibilityController`, `LayoutSessionManager`, and `TilingGhostOverlayController`
/// into a single reactive state machine driving Dynamic Island Smart Window Tiling.
final class WindowArrangementCoordinator: ObservableObject {
    static let shared = WindowArrangementCoordinator()

    @Published private(set) var phase: SmartTilingPhase = .idle
    @Published private(set) var activeDisplayID: CGDirectDisplayID?
    @Published private(set) var hoveredTarget: SmartDropTarget?
    @Published private(set) var session: LayoutSession?
    @Published var autoFillPreview: [AutoFillCandidate]? = nil
    @Published var manualPickerSlotIndex: Int? = nil
    @Published private(set) var eligibleWindowsForPicker: [TrackedWindow] = []

    /// Published screen-space hit-test frames for every visible layout card or session slot.
    private var dropTargetScreenFrames: [SmartDropTarget: NSRect] = [:]
    private let sessionManager = LayoutSessionManager()
    private let ghostOverlay = TilingGhostOverlayController()

    // Lightweight drag tracking state (zero AX IPC on normal mouse movement).
    private var candidateWindow: TrackedWindow?
    private var dragOriginDisplayID: CGDirectDisplayID?
    private var mouseDownPoint: NSPoint = .zero
    private var baselineDragPasteboardCount: Int = 0
    private var isWindowDragConfirmed = false
    private var lastCGPollTime: CFTimeInterval = 0

    // Event monitors & lifecycle observers
    private var globalMouseDownMonitor: Any?
    private var globalMouseDragMonitor: Any?
    private var globalMouseUpMonitor: Any?
    private var activeKeyGlobalMonitor: Any?
    private var activeKeyLocalMonitor: Any?
    private var appTerminateObserver: Any?
    private var screenParamsObserver: Any?
    private var autoCollapseWork: DispatchWorkItem?
    private var started = false

    /// True whenever the Dynamic Island should show the Smart Tiling UI.
    var isIslandVisible: Bool {
        switch phase {
        case .idle, .dragDetected:
            return false
        case .islandHover, .layoutHover, .dropAccepted, .arranging,
             .multiWindowSession, .completed, .cancelled, .permissionNeeded, .error:
            return true
        }
    }

    /// True while the user is actively holding down the mouse button dragging a window.
    /// During this window drag, `NotchPanel` keeps `ignoresMouseEvents = true` so we never
    /// interrupt macOS's native window drag session.
    var isActivelyDraggingWindow: Bool {
        isWindowDragConfirmed && (NSEvent.pressedMouseButtons & 1) != 0
    }

    /// Compact width tailored to the active Smart Tiling step.
    var preferredIslandWidth: CGFloat {
        switch phase {
        case .islandHover, .layoutHover, .dropAccepted, .arranging:
            return session != nil ? 560 : 668
        case .multiWindowSession:
            return 580
        case .completed, .cancelled, .permissionNeeded, .error:
            return 440
        case .idle, .dragDetected:
            return 420
        }
    }

    private init() {}

    func start() {
        guard !started else { return }
        started = true
        installDragMonitors()
        installEnvironmentObservers()
    }

    func stop() {
        started = false
        if let m = globalMouseDownMonitor { NSEvent.removeMonitor(m) }
        if let m = globalMouseDragMonitor { NSEvent.removeMonitor(m) }
        if let m = globalMouseUpMonitor { NSEvent.removeMonitor(m) }
        globalMouseDownMonitor = nil
        globalMouseDragMonitor = nil
        globalMouseUpMonitor = nil
        removeEscapeMonitors()
        if let o = appTerminateObserver { NSWorkspace.shared.notificationCenter.removeObserver(o) }
        if let o = screenParamsObserver { NotificationCenter.default.removeObserver(o) }
        appTerminateObserver = nil
        screenParamsObserver = nil
        ghostOverlay.hide()
    }

    // MARK: - Drop Target Registration from SwiftUI

    func updateDropTargetFrames(_ frames: [SmartDropTarget: NSRect]) {
        dropTargetScreenFrames = frames
    }

    // MARK: - Event Monitors (Zero Idle Overhead)

    private func installDragMonitors() {
        globalMouseDownMonitor = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown) { [weak self] _ in
            self?.handleGlobalMouseDown()
        }
        globalMouseDragMonitor = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDragged) { [weak self] _ in
            self?.handleGlobalMouseDragged()
        }
        globalMouseUpMonitor = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseUp) { [weak self] _ in
            self?.handleGlobalMouseUp()
        }
    }

    private func installEnvironmentObservers() {
        appTerminateObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.handleAppTerminated()
        }
        screenParamsObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.handleDisplaysChanged()
        }
    }

    private func installEscapeMonitorsIfNeeded() {
        guard activeKeyGlobalMonitor == nil else { return }
        activeKeyGlobalMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.keyCode == 53 { // Escape
                DispatchQueue.main.async { self?.cancelActiveOperation() }
            }
        }
        activeKeyLocalMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.keyCode == 53 {
                DispatchQueue.main.async { self?.cancelActiveOperation() }
                return nil
            }
            return event
        }
    }

    private func removeEscapeMonitors() {
        if let m = activeKeyGlobalMonitor { NSEvent.removeMonitor(m) }
        if let m = activeKeyLocalMonitor { NSEvent.removeMonitor(m) }
        activeKeyGlobalMonitor = nil
        activeKeyLocalMonitor = nil
    }

    // MARK: - Stage 1 & 2: Native Window Drag Detection

    private func handleGlobalMouseDown() {
        guard AppSettings.shared.smartTilingEnabled else { return }
        let pt = NSEvent.mouseLocation

        // Ignore clicks inside our own interactive Smart Tiling island bounds so clicking slots/buttons works cleanly,
        // without blocking grabs on external app title bars along the left/right edges of the screen.
        if isIslandVisible, let activeID = activeDisplayID, let screen = ScreenGeometryProvider.screen(for: activeID) {
            let islandW = preferredIslandWidth + 24
            let islandRect = NSRect(
                x: screen.frame.midX - islandW / 2,
                y: screen.frame.maxY - 220,
                width: islandW,
                height: 224
            )
            if islandRect.contains(pt) {
                return
            }
        }

        mouseDownPoint = pt
        dragOriginDisplayID = ScreenGeometryProvider.screen(containingAppKitPoint: pt)?.displayID
        baselineDragPasteboardCount = NSPasteboard(name: .drag).changeCount
        isWindowDragConfirmed = false
        lastCGPollTime = 0
        candidateWindow = WindowDetector.captureWindow(atAppKitPoint: pt)
    }

    private func handleGlobalMouseDragged() {
        guard AppSettings.shared.smartTilingEnabled else { return }
        guard let candidate = candidateWindow else { return }

        // Never hijack a Finder/browser file or image drag (belongs to AirDrop | File Shelf).
        if NSPasteboard(name: .drag).changeCount != baselineDragPasteboardCount {
            resetDragCandidateOnly()
            return
        }

        let pt = NSEvent.mouseLocation

        if !isWindowDragConfirmed {
            let movedDist = hypot(pt.x - mouseDownPoint.x, pt.y - mouseDownPoint.y)
            guard movedDist >= 6 else { return }

            let now = CACurrentMediaTime()
            guard now - lastCGPollTime >= 0.035 else { return }
            lastCGPollTime = now

            // Confirm the window's ACTUAL origin moved while its size remained constant (not a resize or text selection!).
            guard let liveRect = WindowDetector.currentCGFrame(for: candidate.windowID) else {
                resetDragCandidateOnly()
                return
            }
            let originShift = hypot(
                liveRect.origin.x - candidate.originalAXFrame.origin.x,
                liveRect.origin.y - candidate.originalAXFrame.origin.y
            )
            let sizeShift = abs(liveRect.width - candidate.originalAXFrame.width)
                + abs(liveRect.height - candidate.originalAXFrame.height)

            // Also catch a straight-up drag from a window already pinned right beneath the Menu Bar.
            let cgDown = ScreenGeometryProvider.appKitToAX(mouseDownPoint)
            let inTitleBarBand = (cgDown.y - candidate.originalAXFrame.minY) >= 0
                && (cgDown.y - candidate.originalAXFrame.minY) <= 44
            let pinnedAtTopAndEnteringNotch: Bool = {
                guard inTitleBarBand, sizeShift < 2,
                      let screen = (dragOriginDisplayID.flatMap { ScreenGeometryProvider.screen(for: $0) })
                        ?? ScreenGeometryProvider.screen(containingAppKitPoint: pt) else { return false }
                let sf = screen.frame
                return pt.y >= sf.maxY - 56 && pt.y <= sf.maxY + 28 && abs(pt.x - sf.midX) <= 260
            }()

            guard (originShift >= 4 && sizeShift < 4) || pinnedAtTopAndEnteringNotch else { return }

            isWindowDragConfirmed = true
            installEscapeMonitorsIfNeeded()
            if session == nil {
                transition(to: .dragDetected(candidate))
            }
        }

        // Check whether the dragged window entered or remains inside the Dynamic Island activation zone.
        evaluateIslandHover(for: candidate, at: pt)
    }

    private func evaluateIslandHover(for window: TrackedWindow, at pt: NSPoint) {
        // Resolve which display's Dynamic Island activation zone contains `pt`.
        // Crucial for stacked multi-display setups (e.g. external monitor directly above a MacBook):
        // allow a +28 pt vertical grace margin above the top edge of the currently expanded or
        // drag-origin display so pushing a window into the MacBook notch doesn't jump into the
        // bottom of the display stacked above it and prematurely cancel tiling.
        let matchedScreen: NSScreen? = {
            var orderedScreens = NSScreen.screens
            if let currentID = activeDisplayID, isIslandVisible,
               let idx = orderedScreens.firstIndex(where: { $0.displayID == currentID }) {
                let s = orderedScreens.remove(at: idx)
                orderedScreens.insert(s, at: 0)
            } else if let originID = dragOriginDisplayID,
                      let idx = orderedScreens.firstIndex(where: { $0.displayID == originID }) {
                let s = orderedScreens.remove(at: idx)
                orderedScreens.insert(s, at: 0)
            }

            for s in orderedScreens {
                let id = s.displayID
                let sf = s.frame
                let expandedHere = isIslandVisible && activeDisplayID == id
                let actW: CGFloat = expandedHere
                    ? min(sf.width - 16, max(preferredIslandWidth + 40, 460))
                    : min(sf.width - 32, max(380, min(sf.width * 0.48, 560)))
                let actH: CGFloat = expandedHere ? 215 : 92
                // Keep a generous +28 pt seam buffer above the MacBook notch when dragging from this display.
                let topOverflow: CGFloat = (expandedHere || id == dragOriginDisplayID) ? 28 : 8
                let zone = NSRect(
                    x: sf.midX - actW / 2,
                    y: sf.maxY - actH,
                    width: actW,
                    height: actH + topOverflow
                )
                if zone.contains(pt) { return s }
            }
            return nil
        }()

        if let screen = matchedScreen {
            let displayID = screen.displayID
            autoCollapseWork?.cancel()
            activeDisplayID = displayID

            // Dismiss Control Center Shade or Launcher cleanly if open so Smart Tiling takes focus.
            if let islandState = IslandState.shared {
                if islandState.isShadeOpen { islandState.closeShade() }
                if islandState.isLauncherOpen { islandState.closeLauncher() }
            }

            if !AccessibilityPermissionManager.isGranted {
                ghostOverlay.hide()
                hoveredTarget = nil
                transition(to: .permissionNeeded)
                return
            }

            // 1. Prefer live published SwiftUI frames (with generous padding to eliminate dead gaps).
            var matchedTarget = dropTargetScreenFrames.first { _, rect in
                rect.insetBy(dx: -5, dy: -8).contains(pt)
            }?.key

            // 2. Deterministic screen-space fallback for the 7 layout cards so hovering works on
            //    frame 1 even while the spring expansion animation is still in flight.
            if matchedTarget == nil, session == nil {
                matchedTarget = deterministicLayoutTarget(at: pt, on: screen)
            }

            if let target = matchedTarget {
                if hoveredTarget != target {
                    hoveredTarget = target
                    Feedback.tap()
                }
                transition(to: .layoutHover(window, displayID: displayID, target: target))
                showGhostPreview(for: target, on: screen)
            } else {
                hoveredTarget = nil
                ghostOverlay.hide()
                transition(to: .islandHover(window, displayID: displayID))
            }
        } else {
            // Dragged away from the Dynamic Island without dropping: collapse back smoothly.
            ghostOverlay.hide()
            hoveredTarget = nil
            if let existingSession = session {
                activeDisplayID = existingSession.displayID
                transition(to: .multiWindowSession(existingSession))
            } else if isIslandVisible {
                transition(to: .dragDetected(window))
            }
        }
    }

    /// Deterministic fallback hit-test mapping `pt` across the 7 evenly distributed layout cards
    /// inside the expanded Dynamic Island on `screen`.
    private func deterministicLayoutTarget(at pt: NSPoint, on screen: NSScreen) -> SmartDropTarget? {
        let geo = NotchGeometry(screen: screen)
        let sf = screen.frame
        let bodyW = min(max(360, sf.width - 48), preferredIslandWidth)
        let innerW = max(1, bodyW - 24) // 12 pt horizontal padding each side
        let leftX = sf.midX - innerW / 2
        let topOfCards = sf.maxY - geo.notchHeight - 26
        let bottomOfCards = sf.maxY - geo.notchHeight - 118
        guard pt.x >= leftX - 4, pt.x <= leftX + innerW + 4,
              pt.y >= bottomOfCards, pt.y <= topOfCards + 18 else {
            return nil
        }
        let layouts = SmartTileLayout.allCases
        let clampedX = min(max(pt.x - leftX, 0), innerW - 0.1)
        let index = min(layouts.count - 1, max(0, Int((clampedX / innerW) * CGFloat(layouts.count))))
        return .layout(layouts[index])
    }

    private func showGhostPreview(for target: SmartDropTarget, on screen: NSScreen) {
        switch target {
        case .layout(let layout):
            let slotIndex = 0
            if let axFrame = WindowFrameCalculator.axFrame(for: layout, slotIndex: slotIndex, on: screen) {
                let label = layout.isMultiWindow
                    ? "\(layout.title) · Slot 1"
                    : layout.title
                ghostOverlay.show(axFrame: axFrame, label: label)
            }
        case .sessionSlot(let slotIndex):
            if let session, slotIndex < session.layout.slots.count,
               let axFrame = WindowFrameCalculator.axFrame(for: session.layout, slotIndex: slotIndex, on: screen) {
                ghostOverlay.show(axFrame: axFrame, label: session.layout.slots[slotIndex].title)
            }
        }
    }

    // MARK: - Stage 4 & 5: Drop Execution & Multi-Window Session

    private func handleGlobalMouseUp() {
        defer {
            resetDragCandidateOnly()
        }
        guard isWindowDragConfirmed else { return }
        ghostOverlay.hide()

        switch phase {
        case .layoutHover(let window, let displayID, let target):
            hoveredTarget = nil
            executeDrop(window: window, target: target, displayID: displayID)

        case .islandHover:
            hoveredTarget = nil
            if let existing = session {
                transition(to: .multiWindowSession(existing))
            } else {
                collapseToIdle()
            }

        case .permissionNeeded:
            // Keep permission banner visible briefly so the user can click "Open Accessibility Settings".
            scheduleAutoCollapse(after: 6.0)

        case .dragDetected:
            if let existing = session {
                transition(to: .multiWindowSession(existing))
            } else {
                collapseToIdle()
            }

        default:
            break
        }
    }

    private func executeDrop(window: TrackedWindow, target: SmartDropTarget, displayID: CGDirectDisplayID) {
        guard let screen = ScreenGeometryProvider.screen(for: displayID) else {
            presentError(.displayDisconnected)
            return
        }

        transition(to: .dropAccepted(window, target: target))

        // Wait ~55 ms so macOS WindowServer completely finishes releasing its mouse-drag grab
        // before Accessibility writes the new position & size.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.055) { [weak self] in
            guard let self else { return }
            self.transition(to: .arranging(window, target: target))

            switch target {
            case .layout(let layout):
                guard let targetFrame = WindowFrameCalculator.axFrame(for: layout, slotIndex: 0, on: screen) else {
                    self.presentError(.invalidTargetFrame)
                    return
                }
                WindowAccessibilityController.arrange(window: window, to: targetFrame, on: screen) { result in
                    DispatchQueue.main.async {
                        switch result {
                        case .success(let applied):
                            Feedback.tap()
                            if layout.isMultiWindow {
                                _ = self.sessionManager.beginSession(layout: layout, displayID: displayID)
                                let updated = self.sessionManager.recordAssignment(
                                    slotIndex: 0,
                                    window: window,
                                    previousAXFrame: window.originalAXFrame,
                                    appliedAXFrame: applied,
                                    displayID: displayID
                                )
                                self.session = updated
                                self.autoFillPreview = nil
                                self.manualPickerSlotIndex = nil
                                if let updated {
                                    self.activeDisplayID = displayID
                                    self.transition(to: .multiWindowSession(updated))
                                }
                            } else {
                                _ = self.sessionManager.recordAssignment(
                                    slotIndex: 0,
                                    window: window,
                                    previousAXFrame: window.originalAXFrame,
                                    appliedAXFrame: applied,
                                    displayID: displayID
                                )
                                self.activeDisplayID = displayID
                                self.transition(to: .completed(
                                    message: "\(window.appName) → \(layout.title)",
                                    canUndo: self.sessionManager.canUndo,
                                    lastWindow: window
                                ))
                                self.scheduleAutoCollapse(after: 2.2)
                            }
                        case .failure(let err):
                            self.presentError(err)
                        }
                    }
                }

            case .sessionSlot(let slotIndex):
                guard let currentSession = self.sessionManager.activeSession,
                      let sessionScreen = ScreenGeometryProvider.screen(for: currentSession.displayID) else {
                    self.presentError(.displayDisconnected)
                    return
                }
                self.assignWindow(window, toSlot: slotIndex, in: currentSession, on: sessionScreen)
            }
        }
    }

    /// Assigns a window (via drag OR manual slot click) into `slotIndex` of an active multi-window session.
    func assignWindowManually(_ window: TrackedWindow, toSlot slotIndex: Int) {
        guard let currentSession = sessionManager.activeSession,
              let screen = ScreenGeometryProvider.screen(for: currentSession.displayID) else {
            presentError(.displayDisconnected)
            return
        }
        manualPickerSlotIndex = nil
        assignWindow(window, toSlot: slotIndex, in: currentSession, on: screen)
    }

    private func assignWindow(
        _ window: TrackedWindow,
        toSlot slotIndex: Int,
        in currentSession: LayoutSession,
        on screen: NSScreen
    ) {
        guard let targetFrame = WindowFrameCalculator.axFrame(
            for: currentSession.layout,
            slotIndex: slotIndex,
            on: screen
        ) else {
            presentError(.invalidTargetFrame)
            return
        }

        WindowAccessibilityController.arrange(window: window, to: targetFrame, on: screen) { [weak self] result in
            DispatchQueue.main.async {
                guard let self else { return }
                switch result {
                case .success(let applied):
                    Feedback.tap()
                    let updated = self.sessionManager.recordAssignment(
                        slotIndex: slotIndex,
                        window: window,
                        previousAXFrame: window.originalAXFrame,
                        appliedAXFrame: applied,
                        displayID: currentSession.displayID
                    )
                    self.session = updated
                    if let updated, updated.isComplete {
                        let title = updated.layout.title
                        self.sessionManager.clearSession()
                        self.session = nil
                        self.autoFillPreview = nil
                        self.manualPickerSlotIndex = nil
                        self.transition(to: .completed(
                            message: "\(title) complete (\(updated.totalSlots) windows)",
                            canUndo: self.sessionManager.canUndo,
                            lastWindow: nil
                        ))
                        self.scheduleAutoCollapse(after: 2.2)
                    } else if let updated {
                        self.activeDisplayID = updated.displayID
                        self.transition(to: .multiWindowSession(updated))
                    }
                case .failure(let err):
                    self.presentError(err)
                }
            }
        }
    }

    // MARK: - Manual Slot Picker & Auto-Fill Preview

    func toggleManualPicker(forSlot slotIndex: Int) {
        if manualPickerSlotIndex == slotIndex {
            manualPickerSlotIndex = nil
            return
        }
        autoFillPreview = nil
        let excluded = sessionManager.activeSession?.occupiedWindowIDs ?? []
        eligibleWindowsForPicker = WindowDetector.eligibleOpenWindows(excluding: excluded, limit: 8)
        manualPickerSlotIndex = slotIndex
    }

    func prepareAutoFillPreview() {
        manualPickerSlotIndex = nil
        let preview = sessionManager.buildAutoFillPreview()
        if preview.isEmpty {
            presentError(.noWindowDetected)
            return
        }
        autoFillPreview = preview
    }

    func cancelAutoFillPreview() {
        autoFillPreview = nil
    }

    func commitAutoFillPreview() {
        guard let preview = autoFillPreview,
              let currentSession = sessionManager.activeSession,
              let screen = ScreenGeometryProvider.screen(for: currentSession.displayID) else {
            autoFillPreview = nil
            return
        }
        autoFillPreview = nil

        for item in preview {
            assignWindow(item.window, toSlot: item.slotIndex, in: currentSession, on: screen)
        }
    }

    // MARK: - Stage 6: Cancel (Escape), Undo / Restore & Error Recovery

    func cancelActiveOperation() {
        autoCollapseWork?.cancel()
        ghostOverlay.hide()
        hoveredTarget = nil
        autoFillPreview = nil
        manualPickerSlotIndex = nil

        // If cancelling mid-drag before drop commit, restore the dragged window to its original frame.
        if isWindowDragConfirmed, let candidate = candidateWindow,
           let screen = ScreenGeometryProvider.screen(for: activeDisplayID ?? CGMainDisplayID()) {
            let restoreFrame = candidate.originalAXFrame
            resetDragCandidateOnly()
            WindowAccessibilityController.arrange(window: candidate, to: restoreFrame, on: screen, animate: false) { _ in }
            transition(to: .cancelled(message: "Cancelled · \(candidate.appName) restored"))
            scheduleAutoCollapse(after: 1.5)
            return
        }

        // Otherwise exit active multi-window session or error/permission prompt cleanly.
        sessionManager.clearSession()
        session = nil
        collapseToIdle()
    }

    func finishSessionKeepingWindows() {
        autoCollapseWork?.cancel()
        ghostOverlay.hide()
        autoFillPreview = nil
        manualPickerSlotIndex = nil
        sessionManager.clearSession()
        session = nil
        collapseToIdle()
    }

    func undoLastArrangement() {
        autoCollapseWork?.cancel()
        guard let entry = sessionManager.popUndo() else { return }
        guard let screen = ScreenGeometryProvider.screen(for: entry.displayID) ?? NSScreen.main else {
            presentError(.displayDisconnected)
            return
        }
        WindowAccessibilityController.arrange(
            window: entry.window,
            to: entry.restoreAXFrame,
            on: screen
        ) { [weak self] result in
            DispatchQueue.main.async {
                guard let self else { return }
                switch result {
                case .success:
                    Feedback.tap()
                    if let active = self.sessionManager.activeSession {
                        self.session = active
                        self.transition(to: .multiWindowSession(active))
                    } else {
                        self.transition(to: .cancelled(message: "Restored \(entry.window.appName)"))
                        self.scheduleAutoCollapse(after: 1.5)
                    }
                case .failure(let err):
                    self.presentError(err)
                }
            }
        }
    }

    func triggerNativeFullScreen(for window: TrackedWindow) {
        if WindowAccessibilityController.enterNativeFullScreen(window) {
            Feedback.tap()
            collapseToIdle()
        } else {
            presentError(.attributesNotSettable(window.appName))
        }
    }

    func dismissErrorOrPrompt() {
        autoCollapseWork?.cancel()
        if let active = sessionManager.activeSession {
            transition(to: .multiWindowSession(active))
        } else {
            collapseToIdle()
        }
    }

    private func presentError(_ error: WindowTilingError) {
        ghostOverlay.hide()
        hoveredTarget = nil
        if activeDisplayID == nil {
            activeDisplayID = NotchGeometry.activeCursorDisplayID
        }
        transition(to: .error(error))
        scheduleAutoCollapse(after: 3.6)
    }

    private func handleAppTerminated() {
        guard sessionManager.activeSession != nil else { return }
        if let updated = sessionManager.pruneInvalidAssignments() {
            session = updated
            if case .multiWindowSession = phase {
                transition(to: .multiWindowSession(updated))
            }
        }
    }

    private func handleDisplaysChanged() {
        guard let activeID = activeDisplayID else { return }
        if ScreenGeometryProvider.screen(for: activeID) == nil {
            sessionManager.clearSession()
            session = nil
            ghostOverlay.hide()
            presentError(.displayDisconnected)
        }
    }

    private func scheduleAutoCollapse(after seconds: TimeInterval) {
        autoCollapseWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.collapseToIdle()
        }
        autoCollapseWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }

    private func collapseToIdle() {
        autoCollapseWork?.cancel()
        ghostOverlay.hide()
        hoveredTarget = nil
        autoFillPreview = nil
        manualPickerSlotIndex = nil
        dropTargetScreenFrames = [:]
        activeDisplayID = nil
        removeEscapeMonitors()
        transition(to: .idle)
    }

    private func resetDragCandidateOnly() {
        candidateWindow = nil
        dragOriginDisplayID = nil
        isWindowDragConfirmed = false
        lastCGPollTime = 0
    }

    private func transition(to newPhase: SmartTilingPhase) {
        guard phase != newPhase else { return }
        let anim = UI.smoothTransition
        withAnimation(anim) {
            phase = newPhase
        }
        if case .idle = newPhase {
            removeEscapeMonitors()
        } else {
            installEscapeMonitorsIfNeeded()
        }
    }
}
