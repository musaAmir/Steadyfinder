import Cocoa
import Combine
import SwiftUI

class AppDelegate: NSObject, NSApplicationDelegate {
    var statusItem: NSStatusItem?
    private var menuBarObserver: NSObjectProtocol?
    private var menuObserver: AnyCancellable?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Request accessibility permissions if needed
        requestAccessibilityPermissions()

        // Start monitoring Finder windows
        FinderWindowManager.shared.startMonitoring()

        // Setup menu bar icon if enabled
        updateMenuBarIcon()

        // Listen for menu bar visibility changes
        menuBarObserver = NotificationCenter.default.addObserver(
            forName: .menuBarVisibilityChanged,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.updateMenuBarIcon()
        }

        // Keep the menu in step with changes made in the settings window
        menuObserver = FinderWindowManager.shared.$isEnabled
            .combineLatest(FinderWindowManager.shared.$hasAccessibilityAccess)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.updateMenu() }

        // Stay out of the way at login, unless there is something left to set up
        let staysHidden = wasLaunchedAtLogin && FinderWindowManager.shared.hasAccessibilityAccess
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            if staysHidden {
                self?.settingsWindow?.orderOut(nil)
            } else {
                self?.showSettingsWindow()
            }
        }
    }

    /// Without this, closing the settings window quits the app, and Finder windows are no
    /// longer managed.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        FinderWindowManager.shared.refreshLaunchAtLogin()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showSettingsWindow()
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        FinderWindowManager.shared.stopMonitoring()
        if let observer = menuBarObserver {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    // MARK: - Menu Bar

    private func updateMenuBarIcon() {
        if FinderWindowManager.shared.showMenuBarIcon {
            setupMenuBarIcon()
        } else {
            removeMenuBarIcon()
        }
    }

    private func setupMenuBarIcon() {
        guard statusItem == nil else { return }

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)

        if let button = statusItem?.button {
            button.image = NSImage(systemSymbolName: "folder.fill", accessibilityDescription: "SteadyFinder")
            button.image?.size = NSSize(width: 16, height: 16)
        }

        updateMenu()
    }

    private func updateMenu() {
        guard statusItem != nil else { return }

        let menu = NSMenu()

        // Status
        let status: String
        if !FinderWindowManager.shared.hasAccessibilityAccess {
            status = "Needs Accessibility Access"
        } else {
            status = FinderWindowManager.shared.isEnabled ? "● Active" : "○ Paused"
        }
        let stateItem = NSMenuItem(title: status, action: nil, keyEquivalent: "")
        stateItem.isEnabled = false
        menu.addItem(stateItem)

        menu.addItem(NSMenuItem.separator())

        // Toggle
        let toggleItem = NSMenuItem(
            title: FinderWindowManager.shared.isEnabled ? "Pause" : "Enable",
            action: #selector(toggleEnabled),
            keyEquivalent: "e"
        )
        toggleItem.target = self
        menu.addItem(toggleItem)

        // Apply Now
        let applyItem = NSMenuItem(title: "Apply to All Windows", action: #selector(applyNow), keyEquivalent: "a")
        applyItem.target = self
        menu.addItem(applyItem)

        menu.addItem(NSMenuItem.separator())

        // New Finder Window
        let newWindowItem = NSMenuItem(title: "New Finder Window", action: #selector(openNewWindow), keyEquivalent: "n")
        newWindowItem.target = self
        menu.addItem(newWindowItem)

        // Relaunch Finder
        let relaunchItem = NSMenuItem(title: "Relaunch Finder", action: #selector(relaunchFinder), keyEquivalent: "r")
        relaunchItem.target = self
        menu.addItem(relaunchItem)

        menu.addItem(NSMenuItem.separator())

        // Settings
        let settingsItem = NSMenuItem(title: "Settings...", action: #selector(openSettings), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)

        menu.addItem(NSMenuItem.separator())

        // Quit
        let quitItem = NSMenuItem(title: "Quit SteadyFinder", action: #selector(quitApp), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        self.statusItem?.menu = menu
    }

    private func removeMenuBarIcon() {
        if let statusItem = statusItem {
            NSStatusBar.system.removeStatusItem(statusItem)
            self.statusItem = nil
        }
    }

    // MARK: - Menu Actions

    @objc private func toggleEnabled() {
        FinderWindowManager.shared.isEnabled.toggle()
    }

    @objc private func applyNow() {
        FinderWindowManager.shared.applyToAllFinderWindows()
    }

    @objc private func openNewWindow() {
        FinderWindowManager.shared.openNewFinderWindow()
    }

    @objc private func relaunchFinder() {
        FinderWindowManager.shared.relaunchFinder()
    }

    @objc private func openSettings() {
        showSettingsWindow()
    }

    @objc private func quitApp() {
        NSApp.terminate(nil)
    }

    // MARK: - Settings Window

    private var settingsWindow: NSWindow? {
        NSApp.windows.first(where: { $0.canBecomeKey })
    }

    private func showSettingsWindow() {
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    /// macOS marks the event that opens an app as a login item.
    private var wasLaunchedAtLogin: Bool {
        guard let event = NSAppleEventManager.shared().currentAppleEvent,
              event.eventID == AEEventID(kAEOpenApplication) else { return false }
        return event.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue == OSType(keyAELaunchedAsLogInItem)
    }

    // MARK: - Permissions

    private func requestAccessibilityPermissions() {
        let options: NSDictionary = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true]
        AXIsProcessTrustedWithOptions(options)
    }
}
