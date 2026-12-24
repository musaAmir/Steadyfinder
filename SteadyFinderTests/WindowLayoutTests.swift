import XCTest

final class WindowLayoutTests: XCTestCase {
    // A 1440 x 900 display with a 25 pt menu bar and a 70 pt Dock at the bottom.
    private let main = CGRect(x: 0, y: 25, width: 1440, height: 805)
    // A display to the right of it, a little higher up.
    private let second = CGRect(x: 1440, y: -200, width: 1920, height: 1055)
    private let size = CGSize(width: 900, height: 600)

    private func origin(_ position: WindowPosition, custom: CGPoint = .zero, size: CGSize? = nil, on display: CGRect? = nil) -> CGPoint? {
        WindowLayout.origin(
            for: position, custom: custom, windowSize: size ?? self.size,
            display: display ?? main, allDisplays: [main, second]
        )
    }

    // MARK: Positions

    func testBottomPositionsStayAboveTheDock() {
        XCTAssertEqual(origin(.bottomLeft), CGPoint(x: 20, y: 210))
        XCTAssertEqual(origin(.bottomRight), CGPoint(x: 520, y: 210))
    }

    func testTopAndCenterPositions() {
        XCTAssertEqual(origin(.topLeft), CGPoint(x: 20, y: 45))
        XCTAssertEqual(origin(.topRight), CGPoint(x: 520, y: 45))
        XCTAssertEqual(origin(.center), CGPoint(x: 270, y: 127.5))
        XCTAssertNil(origin(.dontChange))
    }

    func testEveryPresetStaysOnTheSecondDisplay() {
        for position in [WindowPosition.center, .topLeft, .topRight, .bottomLeft, .bottomRight] {
            let point = origin(position, on: second)!
            XCTAssertTrue(second.contains(CGRect(origin: point, size: size)), "\(position)")
        }
    }

    func testAWindowBiggerThanTheDisplayKeepsItsTitleBarVisible() {
        let huge = CGSize(width: 2000, height: 1500)
        for position in [WindowPosition.center, .topRight, .bottomLeft, .bottomRight] {
            XCTAssertEqual(origin(position, size: huge), CGPoint(x: 0, y: 25), "\(position)")
        }
    }

    func testCustomPositionIsUsedAsGivenOnAnyDisplay() {
        XCTAssertEqual(origin(.custom, custom: CGPoint(x: 1600, y: -150)), CGPoint(x: 1600, y: -150))
        // Partly outside is fine as long as the title bar can be reached.
        XCTAssertEqual(origin(.custom, custom: CGPoint(x: -300, y: 100)), CGPoint(x: -300, y: 100))
    }

    func testCustomPositionOnADisconnectedDisplayComesBack() {
        let point = WindowLayout.origin(
            for: .custom, custom: CGPoint(x: 3000, y: 100), windowSize: size, display: main, allDisplays: [main]
        )
        XCTAssertEqual(point, CGPoint(x: 540, y: 100))
    }

    // MARK: Displays

    func testCocoaRectsAreFlipped() {
        // The visible area of a 1440 x 900 display with a 70 pt Dock and a 25 pt menu bar.
        XCTAssertEqual(
            WindowLayout.accessibilityRect(fromCocoa: CGRect(x: 0, y: 70, width: 1440, height: 805), primaryDisplayHeight: 900),
            main
        )
        XCTAssertEqual(
            WindowLayout.accessibilityRect(fromCocoa: CGRect(x: 1440, y: 45, width: 1920, height: 1055), primaryDisplayHeight: 900),
            second
        )
    }

    func testDisplayIsTheOneTheWindowCoversMost() {
        let displays = [main, second]
        XCTAssertEqual(WindowLayout.display(for: CGRect(x: 1300, y: 50, width: 900, height: 600), in: displays), second)
        XCTAssertEqual(WindowLayout.display(for: CGRect(x: 700, y: 50, width: 900, height: 600), in: displays), main)
        XCTAssertEqual(WindowLayout.display(for: CGRect(x: 9000, y: 50, width: 900, height: 600), in: displays), second)
        XCTAssertNil(WindowLayout.display(for: .zero, in: []))
    }

    // MARK: Cascade

    private func fill(_ position: WindowPosition, count: Int) -> [CGPoint] {
        let base = origin(position)!
        var taken: [CGPoint] = []
        for _ in 0..<count {
            taken.append(WindowLayout.cascaded(from: base, position: position, windowSize: size, display: main, occupied: taken))
        }
        return taken
    }

    func testCascadeStartsAtThePositionAndStepsAwayFromItsEdges() {
        XCTAssertEqual(fill(.topLeft, count: 3), [CGPoint(x: 20, y: 45), CGPoint(x: 48, y: 73), CGPoint(x: 76, y: 101)])
        XCTAssertEqual(fill(.topRight, count: 2).last, CGPoint(x: 492, y: 73))
        XCTAssertEqual(fill(.bottomLeft, count: 2).last, CGPoint(x: 48, y: 182))
        XCTAssertEqual(fill(.bottomRight, count: 2).last, CGPoint(x: 492, y: 182))
    }

    func testCascadeNeverLeavesTheDisplayAndSpreadsWindowsEvenly() {
        for position in [WindowPosition.center, .topLeft, .topRight, .bottomLeft, .bottomRight] {
            let points = fill(position, count: 30)
            for point in points {
                XCTAssertTrue(main.contains(CGRect(origin: point, size: size)), "\(position) \(point)")
            }
            let counts = Dictionary(grouping: points, by: { "\($0)" }).mapValues(\.count).values
            XCTAssertLessThanOrEqual(counts.max()! - counts.min()!, 1, "\(position)")
        }
    }

    func testCascadeReusesTheSlotOfAClosedWindow() {
        let base = CGPoint(x: 20, y: 45)
        let point = WindowLayout.cascaded(
            from: base, position: .topLeft, windowSize: size, display: main, occupied: [CGPoint(x: 48, y: 73)]
        )
        XCTAssertEqual(point, base)
    }

    // MARK: Numbers

    func testNumbersThatWouldCrashOrBreakTheAppAreRefused() {
        for text in ["", "-", "abc", "nan", "inf", "-infinity", "1e30", "99999999999999999999", "0", "1", "12", "-900"] {
            XCTAssertNil(SettingNumber.parse(text, in: SettingNumber.size), text)
        }
        XCTAssertEqual(SettingNumber.parse(" 1200 ", in: SettingNumber.size), 1200)
        XCTAssertEqual(SettingNumber.parse("900.4", in: SettingNumber.size), 900)
        XCTAssertEqual(SettingNumber.parse("-1440", in: SettingNumber.coordinate), -1440)
    }

    func testABrokenStoredNumberFallsBack() {
        XCTAssertEqual(SettingNumber.stored(1e30, in: SettingNumber.size, fallback: 900), 900)
        XCTAssertEqual(SettingNumber.stored(.infinity, in: SettingNumber.size, fallback: 900), 900)
        XCTAssertEqual(SettingNumber.stored(.nan, in: SettingNumber.size, fallback: 900), 900)
        XCTAssertEqual(SettingNumber.stored(nil, in: SettingNumber.size, fallback: 900), 900)
        XCTAssertEqual(SettingNumber.stored(700, in: SettingNumber.size, fallback: 900), 700)
    }

    func testFirstPosition() {
        XCTAssertEqual(WindowPosition.initial(stored: nil, hasRunBefore: false), .center)
        XCTAssertEqual(WindowPosition.initial(stored: nil, hasRunBefore: true), .dontChange)
        XCTAssertEqual(WindowPosition.initial(stored: 0, hasRunBefore: false), .dontChange)
        XCTAssertEqual(WindowPosition.initial(stored: 5, hasRunBefore: true), .bottomRight)
        XCTAssertEqual(WindowPosition.initial(stored: 99, hasRunBefore: true), .center)
    }

    // MARK: Finder's windows (values read from Finder on macOS 15.8 and 26.7)

    func testOnlyFileWindowsAreManaged() {
        XCTAssertTrue(FinderWindowTraits(role: "AXWindow", identifier: "FinderWindow", hasFullScreenButton: true).isFileWindow)
        for name in ["Info", "FinderSettings", "_NS:182", "ViewOptions"] {
            XCTAssertFalse(FinderWindowTraits(role: "AXWindow", identifier: name).isFileWindow, name)
        }
        XCTAssertFalse(FinderWindowTraits(role: "AXScrollArea").isFileWindow, "the desktop")
        XCTAssertTrue(FinderWindowTraits(role: "AXWindow", identifier: "Renamed", hasFullScreenButton: true).isFileWindow)
    }

    func testANewTabIsNotANewWindow() {
        XCTAssertTrue(FinderWindowTraits(role: "AXWindow", identifier: "FinderWindow", tabCount: 2).isTabInExistingWindow)
        XCTAssertFalse(FinderWindowTraits(role: "AXWindow", identifier: "FinderWindow", tabCount: 1).isTabInExistingWindow)
        XCTAssertFalse(FinderWindowTraits(role: "AXWindow", identifier: "FinderWindow").isTabInExistingWindow)
    }
}
