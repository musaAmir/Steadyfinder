import Cocoa
import SwiftUI

class AppDelegate: NSObject, NSApplicationDelegate {
    var statusItem: NSStatusItem?
    private var menuBarObserver: NSObjectProtocol?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Request accessibility permissions if needed
        requestAccessibilityPermissions()

        // Start monitoring Finder windows
        FinderWindowManager.shared.startMonitoring()

        // Hide dock icon (we're a background app)
        NSApp.setActivationPolicy(.accessory)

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

        // Show settings window on first launch
        showSettingsWindow()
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

        let menu = NSMenu()

        // Status
        let statusItem = NSMenuItem(title: FinderWindowManager.shared.isEnabled ? "● Active" : "○ Paused", action: nil, keyEquivalent: "")
        statusItem.isEnabled = false
        menu.addItem(statusItem)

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
        updateMenuBarIcon()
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

    private func showSettingsWindow() {
        if let window = NSApp.windows.first(where: { $0.identifier?.rawValue == "main" }) {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    // MARK: - Permissions

    private func requestAccessibilityPermissions() {
        let options: NSDictionary = [kAXTrustedCheckOptionPrompt.takeRetainedValue() as String: true]
        let accessEnabled = AXIsProcessTrustedWithOptions(options)

        if !accessEnabled {
            print("Accessibility permissions required for SteadyFinder to work.")
        }
    }
}
