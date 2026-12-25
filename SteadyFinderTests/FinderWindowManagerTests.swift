import SwiftUI
import XCTest

/// Runs the window rules against a pretend desktop. See FakeDesktop.swift.
@MainActor
final class FinderWindowManagerTests: XCTestCase {
    @MainActor
    private struct Fixture {
        let settings: FakeSettings
        let desktop = FakeDesktop()
        let login: FakeLoginItem
        let clock = FakeClock()
        let manager: FinderWindowManager

        init(_ values: [String: Any] = ["windowPosition": 1], hasRunBefore: Bool = true, login: FakeLoginItem = FakeLoginItem()) {
            settings = FakeSettings(values, hasRunBefore: hasRunBefore)
            self.login = login
            manager = FinderWindowManager(settings: settings, desktop: desktop, loginItem: login, schedule: clock.schedule)
        }

        /// Starts with these windows open, frontmost first.
        func start(_ windows: FakeWindow...) {
            desktop.openWindows = windows
            manager.startMonitoring()
        }
    }

    private let size = CGSize(width: 900, height: 600)
    private let centered = CGPoint(x: 270, y: 127.5)

    // MARK: Displays

    func testPresetsUseTheDisplayTheWindowIsOn() {
        let f = Fixture(["windowPosition": WindowPosition.bottomRight.rawValue])
        f.desktop.usableDisplayAreas = [FakeDesktop.laptop, FakeDesktop.upper, FakeDesktop.left]
        let windows = [FakeWindow(1), FakeWindow(2, origin: CGPoint(x: 700, y: -700)), FakeWindow(3, origin: CGPoint(x: -900, y: 300))]
        f.start(windows[0], windows[1], windows[2])
        XCTAssertEqual(windows.map(\.origin), [CGPoint(x: 520, y: 210), CGPoint(x: 1200, y: -620), CGPoint(x: -920, y: 460)])
        XCTAssertEqual(windows.map(\.size), [size, size, size])
    }

    func testDontChangeResizesWithoutMoving() {
        let f = Fixture(["windowPosition": 0]), window = FakeWindow(1)
        f.start(window)
        XCTAssertEqual(window.size, size)
        XCTAssertEqual(window.origin, CGPoint(x: 333, y: 222))
    }

    func testCustomPositionSurvivesADisconnectedDisplay() {
        let f = Fixture(["windowPosition": 6, "customX": -1500.0, "customY": 300.0]), window = FakeWindow(1)
        f.start(window)
        XCTAssertEqual(window.origin, CGPoint(x: 0, y: 230))
        XCTAssertEqual(f.manager.customX, -1500, "The saved position must be kept")
        f.desktop.usableDisplayAreas.append(FakeDesktop.left)
        f.manager.applyToAllFinderWindows()
        XCTAssertEqual(window.origin, CGPoint(x: -1500, y: 300))
    }

    func testFindersSmallestSizeDecidesThePosition() {
        let f = Fixture(["windowPosition": WindowPosition.bottomRight.rawValue, "windowWidth": 300, "windowHeight": 200])
        let window = FakeWindow(1)
        window.smallestSize = CGSize(width: 440, height: 260)
        f.start(window)
        XCTAssertEqual(window.origin, CGPoint(x: 1440 - 440 - 20, y: 830 - 260 - 20))
    }

    func testCascadeLeavesEveryTitleBarVisible() {
        let f = Fixture(["windowPosition": WindowPosition.topLeft.rawValue, "cascadeWindows": true])
        let front = FakeWindow(1), back = FakeWindow(2), minimized = FakeWindow(3)
        minimized.isMinimized = true
        f.start(front, back, minimized)
        XCTAssertEqual(back.origin, CGPoint(x: 20, y: 45))
        XCTAssertEqual(front.origin, CGPoint(x: 48, y: 73))
        let new = FakeWindow(4)
        f.desktop.open(new)
        f.clock.advance(1)
        XCTAssertEqual(new.origin, CGPoint(x: 76, y: 101))
    }

    // MARK: Which windows are managed

    func testOtherFinderWindowsAndFullScreenAreLeftAlone() {
        let f = Fixture()
        let info = FakeWindow(1, identifier: "Info"), desktopElement = FakeWindow(2, role: "AXScrollArea"), full = FakeWindow(3)
        full.isFullScreen = true
        f.start(info, desktopElement, full)
        f.manager.applyToAllFinderWindows()
        XCTAssertEqual([info, desktopElement, full].map(\.changes), [0, 0, 0])
    }

    func testANewTabDoesNotMoveTheWindow() {
        let f = Fixture()
        f.start(FakeWindow(1))
        let tab = FakeWindow(2)
        tab.traits.tabCount = 2
        f.desktop.open(tab)
        f.clock.advance(1)
        f.manager.poll()
        XCTAssertEqual(tab.changes, 0)
    }

    // MARK: New windows

    func testANewWindowIsHandledOnce() {
        let f = Fixture(), window = FakeWindow(2)
        f.start(FakeWindow(1))
        f.desktop.open(window)
        f.clock.advance(0.1)
        XCTAssertEqual(window.size, size)
        XCTAssertEqual(window.origin, centered)
        // The user moves it right away.
        window.origin = CGPoint(x: 5, y: 50)
        f.manager.poll()
        f.clock.advance(5)
        XCTAssertEqual(window.origin, CGPoint(x: 5, y: 50))
    }

    func testANewWindowThatFinderIsStillPlacingEndsUpRight() {
        let f = Fixture(), window = FakeWindow(2)
        f.start(FakeWindow(1))
        f.desktop.open(window)
        // The regular check can come before Finder is done with the window.
        f.manager.poll()
        window.origin = CGPoint(x: 333, y: 222)
        window.size = CGSize(width: 500, height: 400)
        f.clock.advance(0.1)
        XCTAssertEqual(window.size, size)
        XCTAssertEqual(window.origin, centered)
    }

    func testANewWindowIsFoundWithoutANotification() {
        let f = Fixture(), window = FakeWindow(2)
        f.desktop.refusesObserver = true
        f.start(FakeWindow(1))
        f.desktop.open(window)
        f.manager.poll()
        XCTAssertEqual(window.size, size)
        f.desktop.refusesObserver = false
        f.manager.poll()
        XCTAssertTrue(f.desktop.isObserving, "Finder must be asked again")
    }

    func testAWindowThatCannotBeReadYetIsHandledLater() {
        let f = Fixture(), window = FakeWindow(2, role: nil)
        f.start(FakeWindow(1))
        f.desktop.open(window)
        f.clock.advance(1)
        XCTAssertEqual(window.changes, 0)
        window.traits.role = "AXWindow"
        f.manager.poll()
        XCTAssertEqual(window.size, size)
    }

    func testNewWindowsAreLeftAloneWhileTurnedOffAndAfterwards() {
        for key in ["applyOnNewWindows", "isEnabled"] {
            let f = Fixture(["windowPosition": 1, key: false]), window = FakeWindow(2)
            f.start(FakeWindow(1))
            f.desktop.open(window)
            f.clock.advance(1)
            f.manager.poll()
            XCTAssertEqual(window.changes, 0, key)
        }
        let f = Fixture(["windowPosition": 1, "applyOnNewWindows": false]), window = FakeWindow(2)
        f.start(FakeWindow(1))
        f.desktop.open(window)
        f.clock.advance(1)
        f.manager.applyOnNewWindows = true
        f.manager.poll()
        XCTAssertEqual(window.changes, 0, "It was already open when the option was turned on")
    }

    func testPausingCancelsANewWindowThatIsWaiting() {
        let f = Fixture(), window = FakeWindow(2)
        f.start(FakeWindow(1))
        f.desktop.open(window)
        f.manager.isEnabled = false
        f.clock.advance(1)
        XCTAssertEqual(window.changes, 0)
    }

    // MARK: Finder and Accessibility access

    func testFinderMayStartLaterAndBeRelaunched() {
        let f = Fixture()
        f.desktop.finderIsRunning = false
        f.start()
        for id in 1...2 {
            let window = FakeWindow(CGWindowID(id))
            f.desktop.openWindows = [window]
            f.desktop.finderIsRunning = true
            f.manager.poll()
            XCTAssertEqual(window.size, size, "Launch \(id)")
            f.desktop.quitFinder()
            f.manager.poll()
        }
    }

    func testAccessCanBeGivenAndTakenAwayWhileRunning() {
        let f = Fixture(), window = FakeWindow(1)
        f.desktop.isTrusted = false
        let manager = FinderWindowManager(settings: f.settings, desktop: f.desktop, loginItem: f.login, schedule: f.clock.schedule)
        f.desktop.openWindows = [window]
        manager.startMonitoring()
        defer { manager.stopMonitoring() }
        XCTAssertFalse(manager.hasAccessibilityAccess)
        XCTAssertEqual(window.changes, 0)
        f.desktop.isTrusted = true
        manager.poll()
        XCTAssertTrue(manager.hasAccessibilityAccess)
        XCTAssertEqual(window.size, size)
        f.desktop.isTrusted = false
        manager.poll()
        XCTAssertFalse(manager.hasAccessibilityAccess)
    }

    // MARK: Capture and settings

    func testCaptureSavesWhereTheWindowWasBeforeAnythingMoved() {
        let f = Fixture(), info = FakeWindow(1, identifier: "Info"), window = FakeWindow(2)
        f.start(info, window)
        window.size = CGSize(width: 640, height: 480)
        window.origin = CGPoint(x: 40, y: 60)
        f.manager.captureCurrentWindowSettings()
        XCTAssertEqual([f.manager.windowWidth, f.manager.windowHeight, f.manager.customX, f.manager.customY], [640, 480, 40, 60])
        XCTAssertEqual(f.manager.windowPosition, .custom)
        XCTAssertEqual(window.origin, CGPoint(x: 40, y: 60))
        XCTAssertEqual(info.changes, 0)
        f.desktop.openWindows = [info]
        f.manager.captureCurrentWindowSettings()
        XCTAssertNotNil(f.manager.notice)
    }

    func testSettingsSurviveARelaunch() {
        let first = Fixture(["isEnabled": false], hasRunBefore: false)
        XCTAssertEqual(first.manager.windowPosition, .center)
        first.manager.windowWidth = 777
        first.manager.customX = -12
        first.manager.windowPosition = .bottomRight
        first.manager.cascadeWindows = true
        let second = Fixture(first.settings.values).manager
        XCTAssertEqual([second.windowWidth, second.windowHeight, second.customX], [777, 600, -12])
        XCTAssertEqual(second.windowPosition, .bottomRight)
        XCTAssertEqual([second.isEnabled, second.cascadeWindows], [false, true])
    }

    func testSettingsOfOtherTypesStillLoad() {
        let manager = Fixture(["windowWidth": 800, "windowHeight": "tall", "windowPosition": 99, "isEnabled": 0, "customX": Double.nan]).manager
        XCTAssertEqual([manager.windowWidth, manager.windowHeight, manager.customX], [800, 600, 100])
        XCTAssertEqual(manager.windowPosition, .center)
        XCTAssertFalse(manager.isEnabled)
    }

    func testOpeningTheSettingsDoesNotMoveWindowsOrRewriteNumbers() {
        let f = Fixture(["windowPosition": 6, "windowWidth": 900.5, "customX": 40.5]), window = FakeWindow(1)
        f.start(window)
        let changes = window.changes
        _ = NSApplication.shared
        // The window is never shown.
        let host = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 760, height: 620), styleMask: [.titled], backing: .buffered, defer: false)
        host.isReleasedWhenClosed = false
        for view in [AnyView(ContentView()), AnyView(PositionTabView())] {
            let hosting = NSHostingView(rootView: view.environmentObject(f.manager))
            host.contentView = hosting
            hosting.layoutSubtreeIfNeeded()
            // The fields use a typed number after 0.6 seconds.
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.8))
        }
        XCTAssertEqual(window.changes, changes)
        XCTAssertEqual([f.manager.windowWidth, f.manager.customX], [900.5, 40.5])
    }

    // MARK: Launch at login

    func testLaunchAtLoginFollowsTheSystem() {
        let login = FakeLoginItem()
        login.isEnabled = true
        let f = Fixture(login: login)
        XCTAssertTrue(f.manager.launchAtLogin)
        login.isEnabled = false
        f.manager.refreshLaunchAtLogin()
        XCTAssertFalse(f.manager.launchAtLogin)
        XCTAssertEqual(login.calls, [], "Reading the state must not change it")
        f.manager.launchAtLogin = true
        XCTAssertTrue(f.manager.launchAtLogin)
        f.manager.launchAtLogin = false
        XCTAssertEqual(login.calls, ["register", "unregister"])
    }

    func testLaunchAtLoginSwitchesBackWhenTheSystemRefuses() {
        let refused = Fixture()
        refused.login.refuses = true
        refused.manager.launchAtLogin = true
        XCTAssertFalse(refused.manager.launchAtLogin)
        XCTAssertNotNil(refused.manager.notice)

        let approval = Fixture()
        approval.login.asksForApproval = true
        approval.manager.launchAtLogin = true
        XCTAssertFalse(approval.manager.launchAtLogin)
        XCTAssertEqual(approval.login.calls, ["register", "open settings"])
        XCTAssertNotNil(approval.manager.notice)
    }
}
