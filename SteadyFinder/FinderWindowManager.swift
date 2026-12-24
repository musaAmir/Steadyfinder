import Cocoa
import Combine
import Carbon.HIToolbox
import ServiceManagement

class FinderWindowManager: ObservableObject {
    static let shared = FinderWindowManager()

    // MARK: - Published Properties

    @Published var isEnabled: Bool {
        didSet {
            UserDefaults.standard.set(isEnabled, forKey: "isEnabled")
            settingsChanged()
        }
    }

    @Published var windowWidth: CGFloat {
        didSet {
            UserDefaults.standard.set(windowWidth, forKey: "windowWidth")
            if windowWidth != oldValue { settingsChanged() }
        }
    }

    @Published var windowHeight: CGFloat {
        didSet {
            UserDefaults.standard.set(windowHeight, forKey: "windowHeight")
            if windowHeight != oldValue { settingsChanged() }
        }
    }

    @Published var applyOnNewWindows: Bool {
        didSet {
            UserDefaults.standard.set(applyOnNewWindows, forKey: "applyOnNewWindows")
        }
    }

    @Published var windowPosition: WindowPosition {
        didSet {
            UserDefaults.standard.set(windowPosition.rawValue, forKey: "windowPosition")
            if windowPosition != oldValue { settingsChanged() }
        }
    }

    /// Moves windows that would land exactly on top of another one a step to the side.
    @Published var cascadeWindows: Bool {
        didSet {
            UserDefaults.standard.set(cascadeWindows, forKey: "cascadeWindows")
            if cascadeWindows != oldValue { settingsChanged() }
        }
    }

    @Published var customX: CGFloat {
        didSet {
            UserDefaults.standard.set(customX, forKey: "customX")
            if customX != oldValue && windowPosition == .custom { settingsChanged() }
        }
    }

    @Published var customY: CGFloat {
        didSet {
            UserDefaults.standard.set(customY, forKey: "customY")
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
            UserDefaults.standard.set(showMenuBarIcon, forKey: "showMenuBarIcon")
            NotificationCenter.default.post(name: .menuBarVisibilityChanged, object: nil)
        }
    }

    @Published var globalShortcutEnabled: Bool {
        didSet {
            UserDefaults.standard.set(globalShortcutEnabled, forKey: "globalShortcutEnabled")
            if globalShortcutEnabled {
                registerGlobalShortcut()
            } else {
                unregisterGlobalShortcut()
            }
        }
    }

    @Published var relaunchFinderOnApply: Bool {
        didSet {
            UserDefaults.standard.set(relaunchFinderOnApply, forKey: "relaunchFinderOnApply")
        }
    }

    /// False until the user allows SteadyFinder under Accessibility. Nothing works before that.
    @Published private(set) var hasAccessibilityAccess = AXIsProcessTrusted()

    /// A short message for the settings window when an action couldn't be done.
    @Published private(set) var notice: String?

    // MARK: - Private Properties

    private var observer: AXObserver?
    private var finderProcess: NSRunningApplication?
    private var finderApp: AXUIElement?
    private var isReadingLoginItem = false
    private var isChangingSeveralSettings = false
    private var hasPendingChanges = false
    private var isMonitoring = false
    private var knownWindowIDs: Set<CGWindowID> = []
    private var pollTimer: Timer?
    private var eventHotKeyRef: EventHotKeyRef?
    private var hotKeyHandler: EventHandlerRef?

    // MARK: - Initialization

    private init() {
        let defaults = UserDefaults.standard
        let hasRunBefore = Bundle.main.bundleIdentifier.flatMap(defaults.persistentDomain(forName:))?.isEmpty == false
        let position = WindowPosition.initial(
            stored: defaults.object(forKey: "windowPosition") as? Int,
            hasRunBefore: hasRunBefore
        )

        self.isEnabled = defaults.object(forKey: "isEnabled") as? Bool ?? true
        self.windowWidth = SettingNumber.stored(defaults.object(forKey: "windowWidth") as? CGFloat, in: SettingNumber.size, fallback: 900)
        self.windowHeight = SettingNumber.stored(defaults.object(forKey: "windowHeight") as? CGFloat, in: SettingNumber.size, fallback: 600)
        self.applyOnNewWindows = defaults.object(forKey: "applyOnNewWindows") as? Bool ?? true
        self.windowPosition = position
        self.cascadeWindows = defaults.object(forKey: "cascadeWindows") as? Bool ?? false
        self.customX = SettingNumber.stored(defaults.object(forKey: "customX") as? CGFloat, in: SettingNumber.coordinate, fallback: 100)
        self.customY = SettingNumber.stored(defaults.object(forKey: "customY") as? CGFloat, in: SettingNumber.coordinate, fallback: 100)
        self.launchAtLogin = SMAppService.mainApp.status == .enabled
        self.showMenuBarIcon = UserDefaults.standard.object(forKey: "showMenuBarIcon") as? Bool ?? false
        self.globalShortcutEnabled = UserDefaults.standard.object(forKey: "globalShortcutEnabled") as? Bool ?? false
        self.relaunchFinderOnApply = UserDefaults.standard.object(forKey: "relaunchFinderOnApply") as? Bool ?? false

        // Saved now, because from the next launch on the app has run before.
        defaults.set(position.rawValue, forKey: "windowPosition")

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
    private func poll() {
        if finderProcess?.isTerminated ?? true {
            attachToFinder()
        } else if hasAccessibilityAccess {
            if observer == nil { setupObserver() }
            checkForNewWindows()
        } else if AXIsProcessTrusted() {
            attachToFinder()
        }
    }

    private func attachToFinder() {
        detachFromFinder()

        guard let finder = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first(where: { !$0.isTerminated }) else { return }
        finderProcess = finder
        finderApp = AXUIElementCreateApplication(finder.processIdentifier)

        setAccessibilityAccess(AXIsProcessTrusted())
        guard hasAccessibilityAccess else { return }

        setupObserver()
        if isEnabled {
            applyToAllFinderWindows()
        }
    }

    private func detachFromFinder() {
        if let observer {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .defaultMode)
        }
        observer = nil
        finderApp = nil
        finderProcess = nil
        knownWindowIDs.removeAll()
    }

    private func setAccessibilityAccess(_ hasAccess: Bool) {
        // Published values redraw the settings window, so only real changes are sent.
        if hasAccessibilityAccess != hasAccess { hasAccessibilityAccess = hasAccess }
    }

    private func setupObserver() {
        guard let finderApp, let pid = finderProcess?.processIdentifier else { return }

        var newObserver: AXObserver?
        let result = AXObserverCreate(pid, { _, _, _, refcon in
            guard let refcon else { return }
            let manager = Unmanaged<FinderWindowManager>.fromOpaque(refcon).takeUnretainedValue()
            // Finder needs a moment to finish the window before it can be moved.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                manager.checkForNewWindows()
            }
        }, &newObserver)

        // Finder can refuse this while it is starting. Then poll() tries again.
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        guard result == .success, let newObserver,
              AXObserverAddNotification(newObserver, finderApp, kAXWindowCreatedNotification as CFString, refcon) == .success
        else { return }
        observer = newObserver
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(newObserver), .defaultMode)
    }

    private func checkForNewWindows() {
        for window in finderWindows() {
            guard let windowID = windowID(of: window), !knownWindowIDs.contains(windowID) else { continue }

            // A window that can't be read yet is looked at again next time.
            let traits = traits(of: window)
            guard traits.role != nil else { continue }
            knownWindowIDs.insert(windowID)

            guard isEnabled, applyOnNewWindows, traits.isFileWindow, !traits.isTabInExistingWindow else { continue }
            applySettings(to: window, occupied: originsOfFileWindows(except: windowID))
        }
    }

    // MARK: - Reading Finder's Windows

    private func finderWindows() -> [AXUIElement] {
        guard let finderApp else { return [] }
        var value: CFTypeRef?
        let result = AXUIElementCopyAttributeValue(finderApp, kAXWindowsAttribute as CFString, &value)
        if result == .apiDisabled { setAccessibilityAccess(AXIsProcessTrusted()) }
        return result == .success ? value as? [AXUIElement] ?? [] : []
    }

    private func attribute(_ name: String, of element: AXUIElement) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
    }

    private func traits(of window: AXUIElement) -> FinderWindowTraits {
        var traits = FinderWindowTraits()
        traits.role = attribute(kAXRoleAttribute, of: window) as? String
        traits.identifier = attribute(kAXIdentifierAttribute, of: window) as? String
        traits.hasFullScreenButton = attribute(kAXFullScreenButtonAttribute, of: window) != nil

        let children = attribute(kAXChildrenAttribute, of: window) as? [AXUIElement] ?? []
        if let tabBar = children.first(where: { attribute(kAXRoleAttribute, of: $0) as? String == kAXTabGroupRole }) {
            let tabs = attribute(kAXChildrenAttribute, of: tabBar) as? [AXUIElement] ?? []
            traits.tabCount = tabs.filter { attribute(kAXRoleAttribute, of: $0) as? String == kAXRadioButtonRole }.count
        }
        return traits
    }

    private func windowID(of window: AXUIElement) -> CGWindowID? {
        var windowID: CGWindowID = 0
        guard _AXUIElementGetWindow(window, &windowID) == .success, windowID != 0 else { return nil }
        return windowID
    }

    private func size(of window: AXUIElement) -> CGSize? {
        guard let value = attribute(kAXSizeAttribute, of: window), CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        var size = CGSize.zero
        return AXValueGetValue(value as! AXValue, .cgSize, &size) ? size : nil
    }

    private func origin(of window: AXUIElement) -> CGPoint? {
        guard let value = attribute(kAXPositionAttribute, of: window), CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        var origin = CGPoint.zero
        return AXValueGetValue(value as! AXValue, .cgPoint, &origin) ? origin : nil
    }

    private func isMinimized(_ window: AXUIElement) -> Bool {
        attribute(kAXMinimizedAttribute, of: window) as? Bool ?? false
    }

    private func isFullScreen(_ window: AXUIElement) -> Bool {
        attribute("AXFullScreen", of: window) as? Bool ?? false
    }

    private func originsOfFileWindows(except windowID: CGWindowID) -> [CGPoint] {
        guard cascadeWindows else { return [] }
        return finderWindows()
            .filter { self.windowID(of: $0) != windowID && traits(of: $0).isFileWindow && !isMinimized($0) }
            .compactMap(origin(of:))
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
            let traits = traits(of: window)
            guard traits.role != nil, let windowID = windowID(of: window) else { continue }
            knownWindowIDs.insert(windowID)
            guard traits.isFileWindow else { continue }
            applySettings(to: window, occupied: occupied)
            if !isMinimized(window), let origin = origin(of: window) { occupied.append(origin) }
        }
    }

    private func applySettings(to window: AXUIElement, occupied: [CGPoint]) {
        guard !isFullScreen(window) else { return }

        // Read before anything moves, so that a window stays on the display it is on.
        let displays = usableDisplayAreas()
        let before = CGRect(origin: origin(of: window) ?? .zero, size: size(of: window) ?? .zero)
        guard let display = WindowLayout.display(for: before, in: displays) else { return }

        let wanted = CGSize(width: windowWidth, height: windowHeight)
        setSize(wanted, of: window)
        place(window, wantedSize: wanted, display: display, displays: displays, occupied: occupied)

        // A window near the edge of a display may not get its full size until it has moved.
        if windowPosition != .dontChange, let actual = size(of: window), actual != wanted {
            setSize(wanted, of: window)
            if size(of: window) != actual {
                place(window, wantedSize: wanted, display: display, displays: displays, occupied: occupied)
            }
        }
    }

    private func place(_ window: AXUIElement, wantedSize: CGSize, display: CGRect, displays: [CGRect], occupied: [CGPoint]) {
        // Finder has a smallest size of its own, so the real size decides the position.
        let actualSize = size(of: window) ?? wantedSize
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
        setOrigin(origin, of: window)
    }

    private func setSize(_ size: CGSize, of window: AXUIElement) {
        var size = size
        guard let value = AXValueCreate(.cgSize, &size) else { return }
        AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, value)
    }

    private func setOrigin(_ origin: CGPoint, of window: AXUIElement) {
        var origin = origin
        guard let value = AXValueCreate(.cgPoint, &origin) else { return }
        AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, value)
    }

    /// The part of every display that isn't covered by the menu bar or the Dock.
    private func usableDisplayAreas() -> [CGRect] {
        guard let primary = NSScreen.screens.first else { return [] }
        return NSScreen.screens.map {
            WindowLayout.accessibilityRect(fromCocoa: $0.visibleFrame, primaryDisplayHeight: primary.frame.height)
        }
    }

    // MARK: - Launch at Login

    private func updateLaunchAtLogin() {
        notice = nil
        do {
            if launchAtLogin {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            notice = "Launch at login couldn't be changed: \(error.localizedDescription)"
        }

        if launchAtLogin && SMAppService.mainApp.status == .requiresApproval {
            notice = "Allow SteadyFinder under Login Items in System Settings."
            SMAppService.openSystemSettingsLoginItems()
        }
        refreshLaunchAtLogin()
    }

    /// The login item can also be changed in System Settings, so macOS has the answer.
    func refreshLaunchAtLogin() {
        let isLoginItem = SMAppService.mainApp.status == .enabled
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
        let window = finderWindows().first { traits(of: $0).isFileWindow && !isMinimized($0) && !isFullScreen($0) }
        guard let window, let size = size(of: window), let origin = origin(of: window) else {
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

// MARK: - Notification Names

extension Notification.Name {
    static let menuBarVisibilityChanged = Notification.Name("menuBarVisibilityChanged")
}

// Private API to get window ID
@_silgen_name("_AXUIElementGetWindow")
func _AXUIElementGetWindow(_ element: AXUIElement, _ windowID: UnsafeMutablePointer<CGWindowID>) -> AXError
