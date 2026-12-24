import CoreGraphics
import Foundation

// Everything in this file is plain arithmetic, so it can be tested without Finder.
// All coordinates are the ones the Accessibility API uses: the origin is the top left
// corner of the primary display and y grows downwards.

enum WindowPosition: Int, CaseIterable {
    case dontChange = 0
    case center = 1
    case topLeft = 2
    case topRight = 3
    case bottomLeft = 4
    case bottomRight = 5
    case custom = 6

    var displayName: String {
        switch self {
        case .dontChange: return "Don't Change"
        case .center: return "Center"
        case .topLeft: return "Top Left"
        case .topRight: return "Top Right"
        case .bottomLeft: return "Bottom Left"
        case .bottomRight: return "Bottom Right"
        case .custom: return "Custom"
        }
    }
}

enum WindowLayout {
    /// Gap between a window and the edges of the usable screen area.
    static let margin: CGFloat = 20
    /// How far each window is moved when windows are cascaded.
    static let cascadeStep: CGFloat = 28
    private static let maxCascadeSlots = 12
    /// How much of a title bar has to be on a display for the window to be reachable.
    private static let reachableWidth: CGFloat = 60
    private static let titleBarHeight: CGFloat = 28

    /// Converts a Cocoa rectangle (origin at the bottom left of the primary display).
    static func accessibilityRect(fromCocoa rect: CGRect, primaryDisplayHeight: CGFloat) -> CGRect {
        CGRect(x: rect.minX, y: primaryDisplayHeight - rect.maxY, width: rect.width, height: rect.height)
    }

    /// The display a window is on: the one it covers most, or else the nearest one.
    static func display(for window: CGRect, in displays: [CGRect]) -> CGRect? {
        func overlap(_ display: CGRect) -> CGFloat {
            let shared = display.intersection(window)
            return shared.isNull ? 0 : shared.width * shared.height
        }
        func distance(_ display: CGRect) -> CGFloat {
            let dx = max(display.minX - window.midX, 0, window.midX - display.maxX)
            let dy = max(display.minY - window.midY, 0, window.midY - display.maxY)
            return dx * dx + dy * dy
        }
        guard let best = displays.max(by: { overlap($0) < overlap($1) }) else { return nil }
        if overlap(best) > 0 { return best }
        return displays.min { distance($0) < distance($1) }
    }

    /// Where the top left corner of a window goes, or nil when the position is left alone.
    /// `display` is the usable area, without the menu bar and the Dock.
    static func origin(
        for position: WindowPosition,
        custom: CGPoint,
        windowSize: CGSize,
        display: CGRect,
        allDisplays: [CGRect]
    ) -> CGPoint? {
        let left = display.minX + margin
        let right = display.maxX - windowSize.width - margin
        let top = display.minY + margin
        let bottom = display.maxY - windowSize.height - margin

        let wanted: CGPoint
        switch position {
        case .dontChange:
            return nil
        case .center:
            wanted = CGPoint(x: display.midX - windowSize.width / 2, y: display.midY - windowSize.height / 2)
        case .topLeft:
            wanted = CGPoint(x: left, y: top)
        case .topRight:
            wanted = CGPoint(x: right, y: top)
        case .bottomLeft:
            wanted = CGPoint(x: left, y: bottom)
        case .bottomRight:
            wanted = CGPoint(x: right, y: bottom)
        case .custom:
            if isReachable(origin: custom, windowSize: windowSize, displays: allDisplays) { return custom }
            wanted = custom
        }
        return clamped(wanted, windowSize: windowSize, to: display)
    }

    /// Moves a window so it doesn't land on top of another one. Windows step away from the
    /// edges the position is tied to, and start over when they reach the end of the display.
    static func cascaded(
        from base: CGPoint,
        position: WindowPosition,
        windowSize: CGSize,
        display: CGRect,
        occupied: [CGPoint]
    ) -> CGPoint {
        let dx: CGFloat = position == .topRight || position == .bottomRight ? -cascadeStep : cascadeStep
        let dy: CGFloat = position == .bottomLeft || position == .bottomRight ? -cascadeStep : cascadeStep

        var slots = [base]
        for step in 1..<maxCascadeSlots {
            let slot = CGPoint(x: base.x + dx * CGFloat(step), y: base.y + dy * CGFloat(step))
            guard display.contains(CGRect(origin: slot, size: windowSize)) else { break }
            slots.append(slot)
        }

        func windowsIn(_ slot: CGPoint) -> Int {
            occupied.filter { abs($0.x - slot.x) < cascadeStep / 2 && abs($0.y - slot.y) < cascadeStep / 2 }.count
        }
        // The first slot with the fewest windows. `min(by:)` keeps the earliest of equals.
        return slots.min { windowsIn($0) < windowsIn($1) } ?? base
    }

    /// Keeps a window inside the display. If it is too big, its title bar wins.
    private static func clamped(_ origin: CGPoint, windowSize: CGSize, to display: CGRect) -> CGPoint {
        CGPoint(
            x: max(display.minX, min(origin.x, display.maxX - windowSize.width)),
            y: max(display.minY, min(origin.y, display.maxY - windowSize.height))
        )
    }

    private static func isReachable(origin: CGPoint, windowSize: CGSize, displays: [CGRect]) -> Bool {
        let titleBar = CGRect(x: origin.x, y: origin.y, width: windowSize.width, height: titleBarHeight)
        return displays.contains { display in
            let shared = display.intersection(titleBar)
            return !shared.isNull && shared.width >= min(reachableWidth, windowSize.width) && shared.height > 0
        }
    }
}

/// Numbers typed into the settings window or read back from the preferences.
enum SettingNumber {
    static let size: ClosedRange<CGFloat> = 200...10_000
    static let coordinate: ClosedRange<CGFloat> = -20_000...20_000

    /// The number in `text`, or nil if it isn't a number the setting can hold.
    static func parse(_ text: String, in range: ClosedRange<CGFloat>) -> CGFloat? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard let value = Double(trimmed), value.isFinite, range.contains(CGFloat(value)) else { return nil }
        return CGFloat(value).rounded()
    }

    /// A stored number that is always safe to use.
    static func stored(_ value: CGFloat?, in range: ClosedRange<CGFloat>, fallback: CGFloat) -> CGFloat {
        guard let value, value.isFinite else { return fallback }
        return range.contains(value) ? value : fallback
    }
}

/// What the Accessibility API says about one of Finder's windows.
struct FinderWindowTraits: Equatable {
    var role: String?
    var identifier: String?
    var hasFullScreenButton = false
    var tabCount = 0

    /// Finder calls its file windows "FinderWindow". Get Info, Settings, Connect to Server,
    /// View Options and copy progress are windows too, but they have other names and no
    /// full screen button. The button is the fallback if Apple ever renames the windows.
    var isFileWindow: Bool {
        guard role == "AXWindow" else { return false }
        return identifier == "FinderWindow" || hasFullScreenButton
    }

    /// Finder gives every tab its own window number, so a new tab looks like a new window.
    var isTabInExistingWindow: Bool { tabCount > 1 }
}

extension WindowPosition {
    /// The position to start with. New installs are centered. Copies that ran before
    /// without a saved position have left windows where they were, so they keep doing that.
    static func initial(stored: Int?, hasRunBefore: Bool) -> WindowPosition {
        if let stored { return WindowPosition(rawValue: stored) ?? .center }
        return hasRunBefore ? .dontChange : .center
    }
}
