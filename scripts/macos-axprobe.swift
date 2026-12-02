// The accessibility tree of a running app as another process sees it, as VoiceOver does (a
// report of the Mac job `axprobe`; scripts/macos-release.sh axprobe builds it, no host has it).
//
//     macos-axprobe PID
//
// First AXIsProcessTrusted: the reads of an untrusted client fail whatever the app does, so a
// tree it cannot read says nothing about the app (exit 3). Then a line per element: its role,
// subrole, title, description, placeholder, value and number of children; a control with no title, title
// element or description is marked UNNAMED (a placeholder is not a name; it is said when there is one). A read that fails is named with its AXError.
// Limits: 300 elements, 14 levels, 2 s a message, 25 s in all. Exit 0: the tree was read and has
// a control or a text in a window; 1: every read worked and it has none; 4: it has none, but reads
// failed or there is no window, so that says nothing. The window's own title bar (its buttons and its
// title) and plain containers do not count: every window has them.
import AppKit
import ApplicationServices

guard CommandLine.arguments.count == 2, let pid = pid_t(CommandLine.arguments[1]) else {
    print("usage: macos-axprobe PID")
    exit(2)
}

let names: [Int32: String] = [
    -25200: "failure", -25201: "illegal argument", -25202: "invalid element", -25203: "invalid observer",
    -25204: "cannot complete", -25205: "attribute unsupported", -25206: "action unsupported",
    -25207: "notification unsupported", -25208: "not implemented", -25211: "API disabled (no permission)",
    -25212: "no value", -25213: "parameterized attribute unsupported", -25214: "not enough precision",
]

func word(_ e: AXError) -> String { "AXError \(e.rawValue) \(names[e.rawValue] ?? "unknown")" }

/// The attributes an element may lack: their absence is not a failed read.
func absent(_ e: AXError) -> Bool { e == .noValue || e == .attributeUnsupported }

let deadline = Date().addingTimeInterval(25)
var elements = 0
var inWindows = 0
let titleBar: Set<String> = ["AXCloseButton", "AXMinimizeButton", "AXZoomButton", "AXFullScreenButton"]
let containers: Set<String> = ["AXGroup", "AXScrollArea", "AXScrollBar", "AXSplitGroup", "AXSplitter", "AXToolbar", "AXLayoutArea", "AXUnknown", "AXWindow", ""]
/// The roles a user acts on: each should have a name.
let acted: Set<String> = ["AXButton", "AXTextField", "AXTextArea", "AXCheckBox", "AXRadioButton", "AXRadioGroup", "AXPopUpButton", "AXMenuButton", "AXComboBox", "AXSlider", "AXIncrementor", "AXTabGroup", "AXLink"]
var unnamed = 0
var placeholderOnly = 0
var failed: [String: Int] = [:]
var cut = ""

func read(_ element: AXUIElement, _ name: String) -> (value: CFTypeRef?, error: AXError) {
    var value: CFTypeRef?
    let error = AXUIElementCopyAttributeValue(element, name as CFString, &value)
    if error != .success, !absent(error) { failed["\(name): \(word(error))", default: 0] += 1 }
    return (value, error)
}

func text(_ element: AXUIElement, _ name: String) -> String {
    let (value, error) = read(element, name)
    if error != .success { return absent(error) ? "" : " \(name)=<\(word(error))>" }
    guard let value else { return "" }
    var shown = "<other>"
    if let string = value as? String {
        shown = "\"\(string.prefix(60))\""
    } else if let number = value as? NSNumber {
        shown = "\(number)"
    }
    return shown == "\"\"" ? "" : " \(name)=\(shown)"
}

func plain(_ element: AXUIElement, _ name: String) -> String { (read(element, name).value as? String) ?? "" }

/// An element of the app itself: not the title bar's, not a container, with the window's title given.
func counts(_ element: AXUIElement, _ depth: Int, _ title: String) -> Bool {
    let role = plain(element, kAXRoleAttribute)
    if containers.contains(role) || titleBar.contains(plain(element, kAXSubroleAttribute)) { return false }
    return !(role == "AXStaticText" && depth == 2 && plain(element, kAXValueAttribute) == title)
}

func walk(_ element: AXUIElement, _ depth: Int, _ title: String) {
    if Date() > deadline { cut = "the 25 s limit"; return }
    if elements >= 300 { cut = "the limit of 300 elements"; return }
    elements += 1
    if depth > 1, counts(element, depth, title) { inWindows += 1 }
    let described = text(element, kAXTitleAttribute) + text(element, kAXDescriptionAttribute)
    let placeholder = text(element, kAXPlaceholderValueAttribute)
    var mark = ""
    if described.isEmpty, acted.contains(plain(element, kAXRoleAttribute)), !titleBar.contains(plain(element, kAXSubroleAttribute)),
        read(element, kAXTitleUIElementAttribute).value == nil {
        mark = placeholder.isEmpty ? " UNNAMED" : " UNNAMED (placeholder only)"
        unnamed += 1
        if !placeholder.isEmpty { placeholderOnly += 1 }
    }
    let (children, error) = read(element, kAXChildrenAttribute)
    let list = children as? [AXUIElement] ?? []
    let count = error == .success || absent(error) ? "\(list.count)" : "<\(word(error))>"
    print("\(String(repeating: "  ", count: depth))\(text(element, kAXRoleAttribute).trimmingCharacters(in: .whitespaces))\(text(element, kAXSubroleAttribute))\(described)\(placeholder)\(text(element, kAXValueAttribute)) children=\(count)\(mark)")
    if depth >= 14 { cut = "the limit of 14 levels"; return }
    // A title bar button's own children are the title bar's too.
    if depth > 1, titleBar.contains(plain(element, kAXSubroleAttribute)) { return }
    for child in list { walk(child, depth + 1, title) }
}

let trusted = AXIsProcessTrusted()
print("AXIsProcessTrusted: \(trusted)")
let running = NSRunningApplication(processIdentifier: pid)
print("app: \(running?.localizedName ?? "none") (\(running?.bundleIdentifier ?? "no bundle")), pid \(pid), active \(running?.isActive ?? false)")
let app = AXUIElementCreateApplication(pid)
print("messaging timeout: \(word(AXUIElementSetMessagingTimeout(app, 2)))".replacingOccurrences(of: "AXError 0 unknown", with: "set"))
// The windows, not the menu bar: the controls are what the question is about.
let (windows, windowsError) = read(app, kAXWindowsAttribute)
let list = windows as? [AXUIElement] ?? []
print("windows: \(windowsError == .success ? "\(list.count)" : word(windowsError))")
for window in list { walk(window, 1, plain(window, kAXTitleAttribute)) }
for (what, n) in failed.sorted(by: { $0.key < $1.key }) { print("failed reads: \(n) of \(what)") }
if !cut.isEmpty { print("cut at \(cut)") }
print("elements: \(list.count) windows, \(inWindows) controls and texts inside them")
print("unnamed: \(unnamed) controls, \(placeholderOnly) of them with a placeholder only")
if !trusted {
    print("verdict: UNTRUSTED client: what it could not read says nothing about the app")
    exit(3)
}
if inWindows == 0, !failed.isEmpty || list.isEmpty || !cut.isEmpty {
    print("verdict: no control read, but reads failed, or no window, or a limit: no statement")
    exit(4)
}
print(inWindows > 0 ? "verdict: another process sees the controls" : "verdict: a trusted client sees no control in a window")
exit(inWindows > 0 ? 0 : 1)
