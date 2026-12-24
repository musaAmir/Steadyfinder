// Reads and presses things in other apps through the Accessibility API.
// Only used by check-with-finder.sh.
import Cocoa

@_silgen_name("_AXUIElementGetWindow")
func _AXUIElementGetWindow(_ element: AXUIElement, _ id: UnsafeMutablePointer<CGWindowID>) -> AXError

func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
    var value: CFTypeRef?
    return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
}
func text(_ element: AXUIElement, _ name: String) -> String { attribute(element, name) as? String ?? "" }
func children(_ element: AXUIElement) -> [AXUIElement] { attribute(element, "AXChildren") as? [AXUIElement] ?? [] }
func everything(under element: AXUIElement) -> [AXUIElement] {
    children(element).flatMap { [$0] + everything(under: $0) }
}
func fail(_ message: String) -> Never { print(message); exit(1) }

func running(_ name: String) -> NSRunningApplication {
    let apps = NSWorkspace.shared.runningApplications
    guard let app = apps.first(where: { $0.localizedName == name && !$0.isTerminated }) else { fail("\(name) is not running") }
    return app
}
func element(_ name: String) -> AXUIElement { AXUIElementCreateApplication(running(name).processIdentifier) }
func windows(_ name: String) -> [AXUIElement] {
    (attribute(element(name), "AXWindows") as? [AXUIElement] ?? []).filter { text($0, "AXRole") == "AXWindow" }
}
func frame(_ window: AXUIElement) -> CGRect {
    var frame = CGRect.zero
    if let value = attribute(window, "AXPosition") { AXValueGetValue(value as! AXValue, .cgPoint, &frame.origin) }
    if let value = attribute(window, "AXSize") { AXValueGetValue(value as! AXValue, .cgSize, &frame.size) }
    return frame
}
func menuItems(_ element: AXUIElement) -> [AXUIElement] {
    children(element).flatMap { text($0, "AXRole") == "AXMenu" ? children($0) : [$0] }
}
func press(_ element: AXUIElement) {
    guard AXUIElementPerformAction(element, "AXPress" as CFString) == .success else { fail("press failed") }
}

let arguments = Array(CommandLine.arguments.dropFirst())
switch arguments[0] {
case "trusted":
    print(AXIsProcessTrusted())
case "area": // usable screen area: left top right bottom
    let screen = NSScreen.screens[0], area = screen.visibleFrame
    print(Int(area.minX), Int(screen.frame.height - area.maxY), Int(area.maxX), Int(screen.frame.height - area.minY))
case "windows": // name x y width height, front to back
    for window in windows(arguments[1]) {
        let f = frame(window)
        print(text(window, "AXIdentifier"), Int(f.minX.rounded(.down)), Int(f.minY.rounded(.down)), Int(f.width), Int(f.height))
    }
case "move": // app x y width height
    let window = windows(arguments[1])[0], n = arguments[2...].map { Double($0)! }
    var size = CGSize(width: n[2], height: n[3]), origin = CGPoint(x: n[0], y: n[1])
    AXUIElementSetAttributeValue(window, "AXSize" as CFString, AXValueCreate(.cgSize, &size)!)
    AXUIElementSetAttributeValue(window, "AXPosition" as CFString, AXValueCreate(.cgPoint, &origin)!)
case "close":
    press(attribute(windows(arguments[1])[0], "AXCloseButton") as! AXUIElement)
case "menu": // app menu item
    var current = attribute(element(arguments[1]), "AXMenuBar") as! AXUIElement
    for title in arguments[2...] {
        guard let next = menuItems(current).first(where: { text($0, "AXTitle") == title }) else { fail("no menu item \(title)") }
        current = next
    }
    press(current)
case "status", "status-press": // the menu bar icon's menu
    guard let bar = attribute(element(arguments[1]), "AXExtrasMenuBar") else { fail("no menu bar icon") }
    let items = children(bar as! AXUIElement).flatMap(menuItems)
    if arguments[0] == "status" { print(items.map { text($0, "AXTitle") }.joined(separator: "|")); break }
    guard let item = items.first(where: { text($0, "AXTitle") == arguments[2] }) else { fail("no item \(arguments[2])") }
    press(item)
case "press": // app title
    let all = windows(arguments[1]).flatMap(everything(under:))
    guard let button = all.first(where: { [text($0, "AXTitle"), text($0, "AXDescription")].contains(arguments[2]) }) else { fail("no button \(arguments[2])") }
    press(button)
case "texts": // every text in the app's windows
    for item in windows(arguments[1]).flatMap(everything(under:)) {
        let words = [text(item, "AXTitle"), text(item, "AXDescription"), text(item, "AXValue"), (attribute(item, "AXValue") as? NSNumber)?.stringValue ?? ""].filter { !$0.isEmpty }
        if !words.isEmpty { let f = frame(item); print(text(item, "AXRole"), words, Int(f.minX), Int(f.minY), Int(f.width), Int(f.height)) }
    }
case "type": // app field-number text
    let field = windows(arguments[1]).flatMap(everything(under:)).filter { text($0, "AXRole") == "AXTextField" }[Int(arguments[2])!]
    running(arguments[1]).activate()
    usleep(300_000)
    AXUIElementSetAttributeValue(field, "AXFocused" as CFString, kCFBooleanTrue)
    usleep(300_000)
    func key(_ code: CGKeyCode, flags: CGEventFlags = [], characters: String? = nil) {
        for isDown in [true, false] {
            let event = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: isDown)!
            event.flags = flags
            if let characters {
                let units = Array(characters.utf16)
                event.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
            }
            event.post(tap: .cghidEventTap)
        }
        usleep(40_000)
    }
    key(0, flags: .maskCommand) // Select All
    for character in arguments[3] { key(0, characters: String(character)) }
default:
    fail("unknown command")
}
