import Cocoa
import Combine
import Carbon.HIToolbox
import ServiceManagement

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

class FinderWindowManager: ObservableObject {
    static let shared = FinderWindowManager()

    // MARK: - Published Properties

    @Published var isEnabled: Bool {
        didSet {
            UserDefaults.standard.set(isEnabled, forKey: "isEnabled")
            if isEnabled {
                applyToAllFinderWindows()
            }
        }
    }

    @Published var windowWidth: CGFloat {
        didSet {
            UserDefaults.standard.set(windowWidth, forKey: "windowWidth")
            if isEnabled { applyToAllFinderWindows() }
        }
    }

    @Published var windowHeight: CGFloat {
        didSet {
            UserDefaults.standard.set(windowHeight, forKey: "windowHeight")
            if isEnabled { applyToAllFinderWindows() }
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
            if isEnabled { applyToAllFinderWindows() }
        }
    }

    @Published var customX: CGFloat {
        didSet {
            UserDefaults.standard.set(customX, forKey: "customX")
            if isEnabled && windowPosition == .custom { applyToAllFinderWindows() }
        }
    }

    @Published var customY: CGFloat {
        didSet {
            UserDefaults.standard.set(customY, forKey: "customY")
            if isEnabled && windowPosition == .custom { applyToAllFinderWindows() }
        }
    }

    @Published var launchAtLogin: Bool {
        didSet {
            UserDefaults.standard.set(launchAtLogin, forKey: "launchAtLogin")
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

    // MARK: - Private Properties

    private var observer: AXObserver?
    private var finderApp: AXUIElement?
    private var isMonitoring = false
    private var knownWindowIDs: Set<Int> = []
    private var pollTimer: Timer?
    private var eventHotKeyRef: EventHotKeyRef?

    // MARK: - Initialization

    private init() {
        self.isEnabled = UserDefaults.standard.object(forKey: "isEnabled") as? Bool ?? true
        self.windowWidth = UserDefaults.standard.object(forKey: "windowWidth") as? CGFloat ?? 900
        self.windowHeight = UserDefaults.standard.object(forKey: "windowHeight") as? CGFloat ?? 600
        self.applyOnNewWindows = UserDefaults.standard.object(forKey: "applyOnNewWindows") as? Bool ?? true
        self.windowPosition = WindowPosition(rawValue: UserDefaults.standard.integer(forKey: "windowPosition")) ?? .center
        self.customX = UserDefaults.standard.object(forKey: "customX") as? CGFloat ?? 100
        self.customY = UserDefaults.standard.object(forKey: "customY") as? CGFloat ?? 100
        self.launchAtLogin = UserDefaults.standard.object(forKey: "launchAtLogin") as? Bool ?? false
        self.showMenuBarIcon = UserDefaults.standard.object(forKey: "showMenuBarIcon") as? Bool ?? false
        self.globalShortcutEnabled = UserDefaults.standard.object(forKey: "globalShortcutEnabled") as? Bool ?? false
        self.relaunchFinderOnApply = UserDefaults.standard.object(forKey: "relaunchFinderOnApply") as? Bool ?? false

        if globalShortcutEnabled {
            registerGlobalShortcut()
        }
    }

    // MARK: - Monitoring

    func startMonitoring() {
        guard !isMonitoring else { return }
        isMonitoring = true

        guard let finder = NSWorkspace.shared.runningApplications.first(where: { $0.bundleIdentifier == "com.apple.finder" }) else {
            print("Finder not running")
            return
        }

        finderApp = AXUIElementCreateApplication(finder.processIdentifier)
        setupObserver(for: finder.processIdentifier)

        if isEnabled {
            applyToAllFinderWindows()
        }

        startPolling()

        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(finderLaunched),
            name: NSWorkspace.didLaunchApplicationNotification,
            object: nil
        )
    }

    func stopMonitoring() {
        isMonitoring = false
        pollTimer?.invalidate()
        pollTimer = nil
        observer = nil
        NSWorkspace.shared.notificationCenter.removeObserver(self)
    }

    private func setupObserver(for pid: pid_t) {
        var observer: AXObserver?
        let result = AXObserverCreate(pid, { (observer, element, notification, refcon) in
            let manager = Unmanaged<FinderWindowManager>.fromOpaque(refcon!).takeUnretainedValue()
            manager.handleNotification(notification as String, element: element)
        }, &observer)

        guard result == .success, let obs = observer else { return }
        self.observer = obs

        let refcon = UnsafeMutableRawPointer(Unmanaged.passUnretained(self).toOpaque())

        if let finderApp = finderApp {
            AXObserverAddNotification(obs, finderApp, kAXWindowCreatedNotification as CFString, refcon)
            AXObserverAddNotification(obs, finderApp, kAXFocusedWindowChangedNotification as CFString, refcon)
        }

        CFRunLoopAddSource(CFRunLoopGetCurrent(), AXObserverGetRunLoopSource(obs), .defaultMode)
    }

    private func handleNotification(_ notification: String, element: AXUIElement) {
        guard isEnabled else { return }

        if notification == kAXWindowCreatedNotification as String {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
                self?.applySettingsToWindow(element)
            }
        }
    }

    private func startPolling() {
        pollTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            guard let self = self, self.isEnabled, self.applyOnNewWindows else { return }
            self.checkForNewWindows()
        }
    }

    private func checkForNewWindows() {
        guard let finderApp = finderApp else { return }

        var windowsRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(finderApp, kAXWindowsAttribute as CFString, &windowsRef) == .success,
              let windows = windowsRef as? [AXUIElement] else { return }

        for window in windows {
            let windowID = getWindowID(window)
            if !knownWindowIDs.contains(windowID) {
                knownWindowIDs.insert(windowID)
                applySettingsToWindow(window)
            }
        }
    }

    private func getWindowID(_ window: AXUIElement) -> Int {
        var windowID: CGWindowID = 0
        _AXUIElementGetWindow(window, &windowID)
        return Int(windowID)
    }

    // MARK: - Apply Settings

    func applyToAllFinderWindows() {
        guard let finderApp = finderApp else { return }

        var windowsRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(finderApp, kAXWindowsAttribute as CFString, &windowsRef) == .success,
              let windows = windowsRef as? [AXUIElement] else { return }

        knownWindowIDs.removeAll()
        for window in windows {
            knownWindowIDs.insert(getWindowID(window))
            applySettingsToWindow(window)
        }
    }

    private func applySettingsToWindow(_ window: AXUIElement) {
        // Skip special windows
        var titleRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(window, kAXTitleAttribute as CFString, &titleRef) == .success,
           let title = titleRef as? String {
            if title.isEmpty { return }
        }

        var roleRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(window, kAXRoleAttribute as CFString, &roleRef) == .success,
           let role = roleRef as? String, role != kAXWindowRole as String {
            return
        }

        // Set size
        var size = CGSize(width: windowWidth, height: windowHeight)
        if let sizeValue = AXValueCreate(.cgSize, &size) {
            AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, sizeValue)
        }

        // Set position
        if windowPosition != .dontChange {
            let position = calculatePosition()
            var point = CGPoint(x: position.x, y: position.y)
            if let positionValue = AXValueCreate(.cgPoint, &point) {
                AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, positionValue)
            }
        }
    }

    private func calculatePosition() -> CGPoint {
        guard let screen = NSScreen.main else { return CGPoint(x: 100, y: 100) }
        let screenFrame = screen.visibleFrame
        let menuBarHeight = NSScreen.main!.frame.height - screenFrame.height - screenFrame.origin.y

        switch windowPosition {
        case .dontChange:
            return CGPoint(x: 0, y: 0)
        case .center:
            let x = screenFrame.origin.x + (screenFrame.width - windowWidth) / 2
            let y = menuBarHeight + (screenFrame.height - windowHeight) / 2
            return CGPoint(x: x, y: y)
        case .topLeft:
            return CGPoint(x: screenFrame.origin.x + 20, y: menuBarHeight + 20)
        case .topRight:
            return CGPoint(x: screenFrame.origin.x + screenFrame.width - windowWidth - 20, y: menuBarHeight + 20)
        case .bottomLeft:
            return CGPoint(x: screenFrame.origin.x + 20, y: screenFrame.origin.y + screenFrame.height - windowHeight + menuBarHeight - 20)
        case .bottomRight:
            return CGPoint(x: screenFrame.origin.x + screenFrame.width - windowWidth - 20, y: screenFrame.origin.y + screenFrame.height - windowHeight + menuBarHeight - 20)
        case .custom:
            return CGPoint(x: customX, y: customY)
        }
    }

    // MARK: - Launch at Login

    private func updateLaunchAtLogin() {
        if #available(macOS 13.0, *) {
            do {
                if launchAtLogin {
                    try SMAppService.mainApp.register()
                } else {
                    try SMAppService.mainApp.unregister()
                }
            } catch {
                print("Failed to update login item: \(error)")
            }
        }
    }

    // MARK: - Global Shortcut (Cmd+Ctrl+F)

    private func registerGlobalShortcut() {
        let hotKeyID = EventHotKeyID(signature: OSType(0x5346_4458), id: 1) // "SFDX"

        var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))

        InstallEventHandler(GetApplicationEventTarget(), { (_, event, _) -> OSStatus in
            FinderWindowManager.shared.applyToAllFinderWindows()
            return noErr
        }, 1, &eventType, nil, nil)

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
            try? workspace.launchApplication(at: finderURL, options: [], configuration: [:])
        }
    }

    func openNewFinderWindow() {
        let script = """
        tell application "Finder"
            make new Finder window
            activate
        end tell
        """
        if let appleScript = NSAppleScript(source: script) {
            var error: NSDictionary?
            appleScript.executeAndReturnError(&error)
        }
    }

    func captureCurrentWindowSettings() {
        guard let finderApp = finderApp else { return }

        var windowsRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(finderApp, kAXWindowsAttribute as CFString, &windowsRef) == .success,
              let windows = windowsRef as? [AXUIElement],
              let frontWindow = windows.first else { return }

        // Get current size
        var sizeRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(frontWindow, kAXSizeAttribute as CFString, &sizeRef) == .success {
            var size = CGSize.zero
            AXValueGetValue(sizeRef as! AXValue, .cgSize, &size)
            windowWidth = size.width
            windowHeight = size.height
        }

        // Get current position
        var positionRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(frontWindow, kAXPositionAttribute as CFString, &positionRef) == .success {
            var position = CGPoint.zero
            AXValueGetValue(positionRef as! AXValue, .cgPoint, &position)
            customX = position.x
            customY = position.y
            windowPosition = .custom
        }
    }

    @objc private func finderLaunched(_ notification: Notification) {
        guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
              app.bundleIdentifier == "com.apple.finder" else { return }

        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
            self?.stopMonitoring()
            self?.startMonitoring()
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
