import Cocoa

// A pretend desktop, login item, settings store and clock. Nothing here touches Finder,
// the displays, System Settings or the real preferences.

final class FakeWindow: FinderWindow {
    let id: CGWindowID?
    var traits: FinderWindowTraits
    var size: CGSize?
    var origin: CGPoint?
    var isMinimized = false
    var isFullScreen = false
    /// Finder doesn't make its windows smaller than this.
    var smallestSize = CGSize.zero
    private(set) var changes = 0

    init(_ id: CGWindowID?, identifier: String? = "FinderWindow", role: String? = "AXWindow",
         size: CGSize = CGSize(width: 500, height: 400), origin: CGPoint = CGPoint(x: 333, y: 222)) {
        self.id = id
        self.traits = FinderWindowTraits(role: role, identifier: identifier)
        self.size = size
        self.origin = origin
    }

    func setSize(_ size: CGSize) {
        self.size = CGSize(width: max(size.width, smallestSize.width), height: max(size.height, smallestSize.height))
        changes += 1
    }

    func setOrigin(_ origin: CGPoint) {
        self.origin = origin
        changes += 1
    }
}

final class FakeDesktop: FinderDesktop {
    // The usable part of a 1440 x 900 display with a 25 pt menu bar and a 70 pt Dock.
    static let laptop = CGRect(x: 0, y: 25, width: 1440, height: 805)
    // Displays above it and to the left of it.
    static let upper = CGRect(x: 200, y: -1055, width: 1920, height: 1055)
    static let left = CGRect(x: -1920, y: 25, width: 1920, height: 1055)

    var usableDisplayAreas = [laptop]
    var isTrusted = true
    var finderIsRunning = true
    /// Finder can refuse to be observed while it is starting.
    var refusesObserver = false
    /// Frontmost first, like Finder's own list.
    var openWindows: [FakeWindow] = []
    private(set) var isAttached = false
    private var onWindowCreated: ((FinderWindow) -> Void)?

    var isObserving: Bool { onWindowCreated != nil }

    func attach() -> Bool {
        isAttached = finderIsRunning
        return isAttached
    }

    func detach() {
        isAttached = false
        onWindowCreated = nil
    }

    func observe(onWindowCreated: @escaping (FinderWindow) -> Void) {
        if !refusesObserver { self.onWindowCreated = onWindowCreated }
    }

    func windows() -> [FinderWindow]? {
        guard isTrusted else { return nil }
        return isAttached ? openWindows : []
    }

    func open(_ window: FakeWindow) {
        openWindows.insert(window, at: 0)
        onWindowCreated?(window)
    }

    func quitFinder() {
        finderIsRunning = false
        isAttached = false
        openWindows = []
    }
}

final class FakeLoginItem: LoginItem {
    struct Refused: Error {}
    var isEnabled = false
    var needsApproval = false
    var refuses = false
    var asksForApproval = false
    private(set) var calls: [String] = []

    func register() throws {
        calls.append("register")
        if refuses { throw Refused() }
        needsApproval = asksForApproval
        isEnabled = !asksForApproval
    }

    func unregister() throws {
        calls.append("unregister")
        if refuses { throw Refused() }
        isEnabled = false
    }

    func openSystemSettings() { calls.append("open settings") }
}

final class FakeSettings: SettingsStore {
    var hasRunBefore: Bool
    private(set) var values: [String: Any]

    // Stored as objects because UserDefaults does the same, so 800 can be read back as a CGFloat.
    init(_ values: [String: Any] = [:], hasRunBefore: Bool = true) {
        self.values = values.mapValues { $0 as AnyObject }
        self.hasRunBefore = hasRunBefore
    }

    func object(forKey key: String) -> Any? { values[key] }
    func set(_ value: Any?, forKey key: String) { values[key] = value.map { $0 as AnyObject } }
}

final class FakeClock {
    private var now: TimeInterval = 0
    private var pending: [(due: TimeInterval, work: () -> Void)] = []

    func schedule(_ delay: TimeInterval, _ work: @escaping () -> Void) {
        pending.append((now + delay, work))
    }

    func advance(_ seconds: TimeInterval) {
        let end = now + seconds
        while let index = pending.indices.filter({ pending[$0].due <= end }).min(by: { pending[$0].due < pending[$1].due }) {
            let next = pending.remove(at: index)
            now = max(now, next.due)
            next.work()
        }
        now = end
    }
}
