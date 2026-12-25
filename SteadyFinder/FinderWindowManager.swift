import Cocoa
import Combine
import Carbon.HIToolbox
import ServiceManagement

// The manager reaches Finder, the displays, the login item and the saved settings only
// through these, so tests can run it against a pretend desktop.

protocol FinderWindow {
    var id: CGWindowID? { get }
    var traits: FinderWindowTraits { get }
    var size: CGSize? { get }
    var origin: CGPoint? { get }
    var isMinimized: Bool { get }
    var isFullScreen: Bool { get }
    func setSize(_ size: CGSize)
    func setOrigin(_ origin: CGPoint)
}

protocol FinderDesktop: AnyObject {
    /// Whether the user allows SteadyFinder under Accessibility.
    var isTrusted: Bool { get }
    /// Whether the Finder found by `attach()` is still running.
    var isAttached: Bool { get }
    var isObserving: Bool { get }
    /// The part of every display that isn't covered by the menu bar or the Dock.
    var usableDisplayAreas: [CGRect] { get }
    /// Finds the running Finder. Returns false if there is none.
    func attach() -> Bool
    func detach()
    /// Finder can refuse this while it is starting. Then `isObserving` stays false.
    func observe(onWindowCreated: @escaping (FinderWindow) -> Void)
    /// Frontmost first, or nil when macOS refuses because Accessibility access is missing.
    func windows() -> [FinderWindow]?
}

protocol LoginItem {
    var isEnabled: Bool { get }
    var needsApproval: Bool { get }
    func register() throws
    func unregister() throws
    func openSystemSettings()
}

protocol SettingsStore: AnyObject {
    var hasRunBefore: Bool { get }
    func object(forKey key: String) -> Any?
    func set(_ value: Any?, forKey key: String)
}

class FinderWindowManager: ObservableObject {
    static let shared = FinderWindowManager()

    // MARK: - Published Properties

    @Published var isEnabled: Bool {
        didSet {
            settings.set(isEnabled, forKey: "isEnabled")
            settingsChanged()
        }
    }

    @Published var windowWidth: CGFloat {
        didSet {
            settings.set(windowWidth, forKey: "windowWidth")
            if windowWidth != oldValue { settingsChanged() }
        }
    }

    @Published var windowHeight: CGFloat {
        didSet {
            settings.set(windowHeight, forKey: "windowHeight")
            if windowHeight != oldValue { settingsChanged() }
        }
    }

    @Published var applyOnNewWindows: Bool {
        didSet {
            settings.set(applyOnNewWindows, forKey: "applyOnNewWindows")
        }
    }

    @Published var windowPosition: WindowPosition {
        didSet {
            settings.set(windowPosition.rawValue, forKey: "windowPosition")
            if windowPosition != oldValue { settingsChanged() }
        }
    }

    /// Moves windows that would land exactly on top of another one a step to the side.
    @Published var cascadeWindows: Bool {
        didSet {
            settings.set(cascadeWindows, forKey: "cascadeWindows")
            if cascadeWindows != oldValue { settingsChanged() }
        }
    }

    @Published var customX: CGFloat {
        didSet {
            settings.set(customX, forKey: "customX")
            if customX != oldValue && windowPosition == .custom { settingsChanged() }
        }
    }

    @Published var customY: CGFloat {
        didSet {
            settings.set(customY, forKey: "customY")
            if customY != oldValue && windowPosition == .custom { settingsChanged() }
        }
    }

    @Published var launchAtLogin: Bool {
        didSet {
            guard launchAtLogin != oldValue, !isReadingLoginItem else { return }
            updateLaunchAtLogin()
        }
    }

    @Published var showMenuBarIcon: Bool {
        didSet {
            settings.set(showMenuBarIcon, forKey: "showMenuBarIcon")
            NotificationCenter.default.post(name: .menuBarVisibilityChanged, object: nil)
        }
    }

    @Published var globalShortcutEnabled: Bool {
        didSet {
            settings.set(globalShortcutEnabled, forKey: "globalShortcutEnabled")
            if globalShortcutEnabled {
                registerGlobalShortcut()
            } else {
                unregisterGlobalShortcut()
            }
        }
    }

    @Published var relaunchFinderOnApply: Bool {
        didSet {
            settings.set(relaunchFinderOnApply, forKey: "relaunchFinderOnApply")
        }
    }

    /// False until the user allows SteadyFinder under Accessibility. Nothing works before that.
    @Published private(set) var hasAccessibilityAccess: Bool

    /// A short message for the settings window when an action couldn't be done.
    @Published private(set) var notice: String?

    // MARK: - Private Properties

    private let settings: SettingsStore
    private let desktop: FinderDesktop
    private let loginItem: LoginItem
    private let schedule: (TimeInterval, @escaping () -> Void) -> Void
    private var isReadingLoginItem = false
    private var isChangingSeveralSettings = false
    private var hasPendingChanges = false
    private var isMonitoring = false
    private var knownWindowIDs: Set<CGWindowID> = []
    /// New windows that Finder may still be placing.
    private var unfinishedWindowIDs: Set<CGWindowID> = []
    private var pollTimer: Timer?
    private var eventHotKeyRef: EventHotKeyRef?
    private var hotKeyHandler: EventHandlerRef?

    // MARK: - Initialization

    init(
        settings: SettingsStore = UserDefaults.standard,
        desktop: FinderDesktop = SystemFinderDesktop(),
        loginItem: LoginItem = SystemLoginItem(),
        schedule: @escaping (TimeInterval, @escaping () -> Void) -> Void = { delay, work in
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
        }
    ) {
        let position = WindowPosition.initial(
            stored: settings.object(forKey: "windowPosition") as? Int,
            hasRunBefore: settings.hasRunBefore
        )

        self.settings = settings
        self.desktop = desktop
        self.loginItem = loginItem
        self.schedule = schedule
        self.hasAccessibilityAccess = desktop.isTrusted
        self.isEnabled = settings.object(forKey: "isEnabled") as? Bool ?? true
        self.windowWidth = SettingNumber.stored(settings.object(forKey: "windowWidth") as? CGFloat, in: SettingNumber.size, fallback: 900)
        self.windowHeight = SettingNumber.stored(settings.object(forKey: "windowHeight") as? CGFloat, in: SettingNumber.size, fallback: 600)
        self.applyOnNewWindows = settings.object(forKey: "applyOnNewWindows") as? Bool ?? true
        self.windowPosition = position
        self.cascadeWindows = settings.object(forKey: "cascadeWindows") as? Bool ?? false
        self.customX = SettingNumber.stored(settings.object(forKey: "customX") as? CGFloat, in: SettingNumber.coordinate, fallback: 100)
        self.customY = SettingNumber.stored(settings.object(forKey: "customY") as? CGFloat, in: SettingNumber.coordinate, fallback: 100)
        self.launchAtLogin = loginItem.isEnabled
        self.showMenuBarIcon = settings.object(forKey: "showMenuBarIcon") as? Bool ?? false
        self.globalShortcutEnabled = settings.object(forKey: "globalShortcutEnabled") as? Bool ?? false
        self.relaunchFinderOnApply = settings.object(forKey: "relaunchFinderOnApply") as? Bool ?? false

        // Saved now, because from the next launch on the app has run before.
        settings.set(position.rawValue, forKey: "windowPosition")

        if globalShortcutEnabled {
            registerGlobalShortcut()
        }
    }

    // MARK: - Changing Settings

    /// Changes several settings and moves the windows once, when all of them are in place.
    func changeSettings(_ changes: () -> Void) {
        isChangingSeveralSettings = true
        changes()
        isChangingSeveralSettings = false
        if hasPendingChanges { settingsChanged() }
    }

    private func settingsChanged() {
        hasPendingChanges = isChangingSeveralSettings
        guard !isChangingSeveralSettings, isEnabled else { return }
        applyToAllFinderWindows()
    }

    // MARK: - Monitoring

    func startMonitoring() {
        guard !isMonitoring else { return }
        isMonitoring = true

        attachToFinder()
        pollTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            self?.poll()
        }
    }

    func stopMonitoring() {
        isMonitoring = false
        pollTimer?.invalidate()
        pollTimer = nil
        detachFromFinder()
    }

    /// Runs twice a second. It also catches what no notification tells: that access was
    /// given or taken away, and that Finder was relaunched or started after SteadyFinder.
    func poll() {
        if !desktop.isAttached {
            attachToFinder()
        } else if hasAccessibilityAccess {
            if !desktop.isObserving { setupObserver() }
            checkForNewWindows()
        } else if desktop.isTrusted {
            attachToFinder()
        }
    }

    private func attachToFinder() {
        detachFromFinder()

        guard desktop.attach() else { return }
        setAccessibilityAccess(desktop.isTrusted)
        guard hasAccessibilityAccess else { return }

        setupObserver()
        if isEnabled {
            applyToAllFinderWindows()
        }
    }

    private func detachFromFinder() {
        desktop.detach()
        knownWindowIDs.removeAll()
    }

    private func setAccessibilityAccess(_ hasAccess: Bool) {
        // Published values redraw the settings window, so only real changes are sent.
        if hasAccessibilityAccess != hasAccess { hasAccessibilityAccess = hasAccess }
    }

    private func setupObserver() {
        desktop.observe { [weak self] window in
            guard let self else { return }
            // Finder needs a moment to finish the window before it can be moved. Until then
            // poll() leaves it alone too.
            let windowID = window.id
            if let windowID { self.unfinishedWindowIDs.insert(windowID) }
            self.schedule(0.1) { [weak self] in
                if let windowID { self?.unfinishedWindowIDs.remove(windowID) }
                self?.checkForNewWindows()
            }
        }
    }

    private func checkForNewWindows() {
        for window in finderWindows() {
            guard let windowID = window.id, !knownWindowIDs.contains(windowID), !unfinishedWindowIDs.contains(windowID) else { continue }

            // A window that can't be read yet is looked at again next time.
            let traits = window.traits
            guard traits.role != nil else { continue }
            knownWindowIDs.insert(windowID)

            guard isEnabled, applyOnNewWindows, traits.isFileWindow, !traits.isTabInExistingWindow else { continue }
            applySettings(to: window, occupied: originsOfFileWindows(except: windowID))
        }
    }

    // MARK: - Reading Finder's Windows

    private func finderWindows() -> [FinderWindow] {
        guard let windows = desktop.windows() else {
            setAccessibilityAccess(desktop.isTrusted)
            return []
        }
        return windows
    }

    private func originsOfFileWindows(except windowID: CGWindowID) -> [CGPoint] {
        guard cascadeWindows else { return [] }
        return finderWindows()
            .filter { $0.id != windowID && $0.traits.isFileWindow && !$0.isMinimized }
            .compactMap(\.origin)
    }

    // MARK: - Apply Settings

    func applyToAllFinderWindows() {
        // Windows on other desktops aren't in this list. Forgetting the known ones means
        // they get the settings when they come into view.
        knownWindowIDs.removeAll()

        // Finder lists the frontmost window first. Starting from the back leaves every
        // title bar visible when the windows are cascaded.
        var occupied: [CGPoint] = []
        for window in finderWindows().reversed() {
            let traits = window.traits
            guard traits.role != nil, let windowID = window.id else { continue }
            knownWindowIDs.insert(windowID)
            guard traits.isFileWindow else { continue }
            applySettings(to: window, occupied: occupied)
            if !window.isMinimized, let origin = window.origin { occupied.append(origin) }
        }
    }

    private func applySettings(to window: FinderWindow, occupied: [CGPoint]) {
        guard !window.isFullScreen else { return }

        // Read before anything moves, so that a window stays on the display it is on.
        let displays = desktop.usableDisplayAreas
        let before = CGRect(origin: window.origin ?? .zero, size: window.size ?? .zero)
        guard let display = WindowLayout.display(for: before, in: displays) else { return }

        let wanted = CGSize(width: windowWidth, height: windowHeight)
        window.setSize(wanted)
        place(window, wantedSize: wanted, display: display, displays: displays, occupied: occupied)

        // A window near the edge of a display may not get its full size until it has moved.
        if windowPosition != .dontChange, let actual = window.size, actual != wanted {
            window.setSize(wanted)
            if window.size != actual {
                place(window, wantedSize: wanted, display: display, displays: displays, occupied: occupied)
            }
        }
    }

    private func place(_ window: FinderWindow, wantedSize: CGSize, display: CGRect, displays: [CGRect], occupied: [CGPoint]) {
        // Finder has a smallest size of its own, so the real size decides the position.
        let actualSize = window.size ?? wantedSize
        guard var origin = WindowLayout.origin(
            for: windowPosition,
            custom: CGPoint(x: customX, y: customY),
            windowSize: actualSize,
            display: display,
            allDisplays: displays
        ) else { return }

        if cascadeWindows {
            let target = WindowLayout.display(for: CGRect(origin: origin, size: actualSize), in: displays) ?? display
            origin = WindowLayout.cascaded(
                from: origin, position: windowPosition, windowSize: actualSize, display: target, occupied: occupied
            )
        }
        window.setOrigin(origin)
    }

    // MARK: - Launch at Login

    private func updateLaunchAtLogin() {
        notice = nil
        do {
            if launchAtLogin {
                try loginItem.register()
            } else {
                try loginItem.unregister()
            }
        } catch {
            notice = "Launch at login couldn't be changed: \(error.localizedDescription)"
        }

        if launchAtLogin && loginItem.needsApproval {
            notice = "Allow SteadyFinder under Login Items in System Settings."
            loginItem.openSystemSettings()
        }
        refreshLaunchAtLogin()
    }

    /// The login item can also be changed in System Settings, so macOS has the answer.
    func refreshLaunchAtLogin() {
        let isLoginItem = loginItem.isEnabled
        guard launchAtLogin != isLoginItem else { return }
        isReadingLoginItem = true
        launchAtLogin = isLoginItem
        isReadingLoginItem = false
    }

    // MARK: - Global Shortcut (Cmd+Ctrl+F)

    private func registerGlobalShortcut() {
        guard eventHotKeyRef == nil else { return }

        let hotKeyID = EventHotKeyID(signature: OSType(0x5346_4458), id: 1) // "SFDX"

        var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))

        // The handler stays when the shortcut is turned off. A second one would run the
        // action twice for each press.
        if hotKeyHandler == nil {
            InstallEventHandler(GetApplicationEventTarget(), { (_, _, _) -> OSStatus in
                FinderWindowManager.shared.applyToAllFinderWindows()
                return noErr
            }, 1, &eventType, nil, &hotKeyHandler)
        }

        // Cmd+Ctrl+F
        let modifiers: UInt32 = UInt32(cmdKey | controlKey)
        let keyCode: UInt32 = 3 // 'F' key

        RegisterEventHotKey(keyCode, modifiers, hotKeyID, GetApplicationEventTarget(), 0, &eventHotKeyRef)
    }

    private func unregisterGlobalShortcut() {
        if let hotKeyRef = eventHotKeyRef {
            UnregisterEventHotKey(hotKeyRef)
            eventHotKeyRef = nil
        }
    }

    // MARK: - Finder Actions

    func relaunchFinder() {
        let workspace = NSWorkspace.shared
        guard let finderURL = workspace.urlForApplication(withBundleIdentifier: "com.apple.finder") else { return }

        // Quit Finder
        for app in workspace.runningApplications where app.bundleIdentifier == "com.apple.finder" {
            app.terminate()
        }

        // Relaunch after a short delay
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            workspace.openApplication(at: finderURL, configuration: NSWorkspace.OpenConfiguration())
        }
    }

    func openNewFinderWindow() {
        let script = """
        tell application "Finder"
            make new Finder window
            activate
        end tell
        """
        var error: NSDictionary?
        NSAppleScript(source: script)?.executeAndReturnError(&error)
        notice = error == nil ? nil : "Allow SteadyFinder to control Finder under Automation in System Settings."
    }

    func captureCurrentWindowSettings() {
        let window = finderWindows().first { $0.traits.isFileWindow && !$0.isMinimized && !$0.isFullScreen }
        guard let window, let size = window.size, let origin = window.origin else {
            notice = "Open a Finder window first, then try again."
            return
        }

        // Both are read before anything is set, because each setting moves the windows.
        notice = nil
        changeSettings {
            windowWidth = size.width
            windowHeight = size.height
            customX = origin.x
            customY = origin.y
            windowPosition = .custom
        }
    }
}

// MARK: - Live System Access

extension UserDefaults: SettingsStore {
    var hasRunBefore: Bool {
        Bundle.main.bundleIdentifier.flatMap(persistentDomain(forName:))?.isEmpty == false
    }
}

private struct SystemLoginItem: LoginItem {
    var isEnabled: Bool { SMAppService.mainApp.status == .enabled }
    var needsApproval: Bool { SMAppService.mainApp.status == .requiresApproval }
    func register() throws { try SMAppService.mainApp.register() }
    func unregister() throws { try SMAppService.mainApp.unregister() }
    func openSystemSettings() { SMAppService.openSystemSettingsLoginItems() }
}

private struct SystemFinderWindow: FinderWindow {
    let element: AXUIElement

    var id: CGWindowID? {
        var windowID: CGWindowID = 0
        guard _AXUIElementGetWindow(element, &windowID) == .success, windowID != 0 else { return nil }
        return windowID
    }

    var traits: FinderWindowTraits {
        var traits = FinderWindowTraits()
        traits.role = attribute(kAXRoleAttribute) as? String
        traits.identifier = attribute(kAXIdentifierAttribute) as? String
        traits.hasFullScreenButton = attribute(kAXFullScreenButtonAttribute) != nil

        let children = attribute(kAXChildrenAttribute) as? [AXUIElement] ?? []
        if let tabBar = children.first(where: { attribute(kAXRoleAttribute, of: $0) as? String == kAXTabGroupRole }) {
            let tabs = attribute(kAXChildrenAttribute, of: tabBar) as? [AXUIElement] ?? []
            traits.tabCount = tabs.filter { attribute(kAXRoleAttribute, of: $0) as? String == kAXRadioButtonRole }.count
        }
        return traits
    }

    var size: CGSize? {
        guard let value = attribute(kAXSizeAttribute), CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        var size = CGSize.zero
        return AXValueGetValue(value as! AXValue, .cgSize, &size) ? size : nil
    }

    var origin: CGPoint? {
        guard let value = attribute(kAXPositionAttribute), CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        var origin = CGPoint.zero
        return AXValueGetValue(value as! AXValue, .cgPoint, &origin) ? origin : nil
    }

    var isMinimized: Bool { attribute(kAXMinimizedAttribute) as? Bool ?? false }
    var isFullScreen: Bool { attribute("AXFullScreen") as? Bool ?? false }

    func setSize(_ size: CGSize) {
        var size = size
        guard let value = AXValueCreate(.cgSize, &size) else { return }
        AXUIElementSetAttributeValue(element, kAXSizeAttribute as CFString, value)
    }

    func setOrigin(_ origin: CGPoint) {
        var origin = origin
        guard let value = AXValueCreate(.cgPoint, &origin) else { return }
        AXUIElementSetAttributeValue(element, kAXPositionAttribute as CFString, value)
    }

    private func attribute(_ name: String, of other: AXUIElement? = nil) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(other ?? element, name as CFString, &value) == .success ? value : nil
    }
}

private final class SystemFinderDesktop: FinderDesktop {
    private var observer: AXObserver?
    private var finderProcess: NSRunningApplication?
    private var finderApp: AXUIElement?
    private var onWindowCreated: ((FinderWindow) -> Void)?

    var isTrusted: Bool { AXIsProcessTrusted() }
    var isAttached: Bool { !(finderProcess?.isTerminated ?? true) }
    var isObserving: Bool { observer != nil }

    var usableDisplayAreas: [CGRect] {
        guard let primary = NSScreen.screens.first else { return [] }
        return NSScreen.screens.map {
            WindowLayout.accessibilityRect(fromCocoa: $0.visibleFrame, primaryDisplayHeight: primary.frame.height)
        }
    }

    func attach() -> Bool {
        guard let finder = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first(where: { !$0.isTerminated }) else { return false }
        finderProcess = finder
        finderApp = AXUIElementCreateApplication(finder.processIdentifier)
        return true
    }

    func detach() {
        if let observer {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .defaultMode)
        }
        observer = nil
        finderApp = nil
        finderProcess = nil
        onWindowCreated = nil
    }

    func observe(onWindowCreated: @escaping (FinderWindow) -> Void) {
        guard let finderApp, let pid = finderProcess?.processIdentifier else { return }
        self.onWindowCreated = onWindowCreated

        var newObserver: AXObserver?
        let result = AXObserverCreate(pid, { _, element, _, refcon in
            guard let refcon else { return }
            let desktop = Unmanaged<SystemFinderDesktop>.fromOpaque(refcon).takeUnretainedValue()
            desktop.onWindowCreated?(SystemFinderWindow(element: element))
        }, &newObserver)

        let refcon = Unmanaged.passUnretained(self).toOpaque()
        guard result == .success, let newObserver,
              AXObserverAddNotification(newObserver, finderApp, kAXWindowCreatedNotification as CFString, refcon) == .success
        else { return }
        observer = newObserver
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(newObserver), .defaultMode)
    }

    func windows() -> [FinderWindow]? {
        guard let finderApp else { return [] }
        var value: CFTypeRef?
        let result = AXUIElementCopyAttributeValue(finderApp, kAXWindowsAttribute as CFString, &value)
        if result == .apiDisabled { return nil }
        return result == .success ? (value as? [AXUIElement] ?? []).map(SystemFinderWindow.init) : []
    }
}

// MARK: - Notification Names

extension Notification.Name {
    static let menuBarVisibilityChanged = Notification.Name("menuBarVisibilityChanged")
}

// Private API to get window ID
@_silgen_name("_AXUIElementGetWindow")
func _AXUIElementGetWindow(_ element: AXUIElement, _ windowID: UnsafeMutablePointer<CGWindowID>) -> AXError
