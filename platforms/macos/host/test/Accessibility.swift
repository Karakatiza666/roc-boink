// The accessibility step of the test build's step mode (runner QA item 3): the window's
// accessibility tree, read in-process through the NSAccessibility protocol of its views and
// elements (`accessibilityRole()`, `accessibilityChildren()`, ...) and, for an old-style child
// (NSTableRow, NSTableColumn), `accessibilityAttributeValue(_:)`: method calls in the app's
// own process, so no TCC permission and no AXUIElement client. The Linux test host has none.
//
//     ax                the tree, one line per element, no `=` line:
//
//     # ax APP light 360x200
//     window "todos_tpl"
//       textfield value="" unnamed
//       button "Add"
//     # unnamed: 1
//
// The first line names the program, the appearance and the content size. Then one line per
// element that is an accessibility element (an ignored one gives its children to its
// parent), two spaces per depth, no frames: `ROLE "NAME" FLAGS`. ROLE is the AX role without
// `AX`, lower case, with the subrole after a dot (`button.closebutton`). NAME is the label,
// else the title, else a static text's value; none is printed when it has none. FLAGS:
// `value="..."` for an input, `disabled`, `focused`, `selected`, and `unnamed` on a control a
// person must be able to name (a button, checkbox, text field or area, slider, image, pop-up
// button, combo box or segmented control) that has no name. A group with no name and one
// child is left out (its child takes its place). At most 4000 elements, 40 deep. The last
// line counts the unnamed controls.

import AppKit

extension StepRun {
    static let axVerbs: Set<String> = ["ax"]
    static let axMaxElements = 4_000
    static let axMaxDepth = 40
    /// The roles whose value is printed.
    static let axInputs: Set<String> = ["textfield", "textarea", "slider", "checkbox", "radiobutton", "combobox", "popupbutton", "incrementor", "colorwell"]
    /// The roles that must have a name.
    static let axNamed: Set<String> = ["button", "checkbox", "textfield", "textarea", "slider", "image", "popupbutton", "combobox", "radiogroup", "tabgroup"]
    /// The title bar's buttons, which the system names.
    static let axSystemSubroles: Set<String> = ["closebutton", "minimizebutton", "zoombutton", "fullscreenbutton"]

    /// Run `w` if it is the accessibility step; false for any other verb.
    func axStep(_ w: [String]) throws -> Bool {
        guard w[0] == "ax" else { return false }
        if w.count != 1 { throw Stop.bad }
        axDump()
        return true
    }

    /// `WxH` of a size, in whole points.
    static func sizeWord(_ size: NSSize?) -> String {
        guard let size else { return "none" }
        return "\(Int(Double(size.width).rounded()))x\(Int(Double(size.height).rounded()))"
    }

    /// A quoted string, escaped as `Transcript.quoted` escapes it.
    static func axQuoted(_ s: String) -> String {
        var r = "\""
        for c in s.unicodeScalars {
            switch c {
            case "\"": r += "\\\""
            case "\\": r += "\\\\"
            case "\n": r += "\\n"
            case "\t": r += "\\t"
            case let c where c.value < 0x20:
                let hex = String(c.value, radix: 16)
                r += "\\x" + (hex.count < 2 ? "0" + hex : hex)
            default: r.unicodeScalars.append(c)
            }
        }
        return r + "\""
    }

    /// An AX role or subrole as a word: no `AX`, lower case.
    static func axWord(_ raw: String?) -> String? {
        guard var s = raw, !s.isEmpty else { return nil }
        if s.hasPrefix("AX") { s = String(s.dropFirst(2)) }
        return s.lowercased()
    }

    /// An AX value as text: a string, an attributed string's text, or a number.
    static func axText(_ v: Any?) -> String? {
        guard let v else { return nil }
        if let s = v as? String { return s }
        if let a = v as? NSAttributedString { return a.string }
        if let n = v as? NSNumber { return n.stringValue }
        return nil
    }

    /// An element's name as the tree prints it: its label (AXDescription), else its title, else a
    /// static text's value. Nil: none. The spec locators read names with it too (Spec.swift).
    static func axName(_ e: NSAccessibilityProtocol, _ role: String) -> String? {
        if let s = e.accessibilityLabel(), !s.isEmpty { return s }
        if let s = e.accessibilityTitle(), !s.isEmpty { return s }
        if role == "statictext", let s = axText(e.accessibilityValue()), !s.isEmpty { return s }
        return nil
    }

    /// The accessibility elements among `list`: an element that is not one gives its own
    /// children (at most 8 levels down). `others` counts the objects of no NSAccessibility
    /// protocol, by class.
    func axElements(_ list: [Any]?, _ level: Int, _ found: inout [NSAccessibilityProtocol], _ others: inout [String]) {
        for item in list ?? [] {
            guard let e = item as? NSAccessibilityProtocol else {
                others.append(NSStringFromClass(type(of: item as AnyObject)))
                continue
            }
            if e.isAccessibilityElement() {
                found.append(e)
            } else if level < 8 {
                axElements(e.accessibilityChildren(), level + 1, &found, &others)
            }
        }
    }

    /// The accessibility elements of the tree walk: `axLines` reads a node of the NSAccessibility
    /// protocol and an old-style one (an NSObject of AppKit's informal protocol, as NSTableRow and
    /// NSTableColumn are) alike. The old style is read with the deprecated
    /// `accessibilityAttributeValue(_:)`, which VoiceOver reaches through the AX API too.
    struct AXNode {
        let proto: NSAccessibilityProtocol?
        let old: NSObject?

        /// An old-style attribute's value.
        private func attr(_ a: NSAccessibility.Attribute) -> Any? { old?.accessibilityAttributeValue(a) }

        /// An old-style object counts when it answers a role as text; else it is `not NSAccessibility`.
        static func oldStyle(_ o: NSObject) -> AXNode? {
            guard o.accessibilityAttributeValue(.role) is String else { return nil }
            return AXNode(proto: nil, old: o)
        }

        var role: String? { proto != nil ? proto!.accessibilityRole()?.rawValue : attr(.role) as? String }
        var subrole: String? { proto != nil ? proto!.accessibilitySubrole()?.rawValue : attr(.subrole) as? String }
        var label: String? { proto != nil ? proto!.accessibilityLabel() : attr(.description) as? String }
        var title: String? { proto != nil ? proto!.accessibilityTitle() : attr(.title) as? String }
        var value: Any? { proto != nil ? proto!.accessibilityValue() : attr(.value) }
        var enabled: Bool { proto != nil ? proto!.isAccessibilityEnabled() : (attr(.enabled) as? NSNumber)?.boolValue ?? true }
        var focused: Bool { proto != nil ? proto!.isAccessibilityFocused() : (attr(.focused) as? NSNumber)?.boolValue ?? false }
        var selected: Bool { proto != nil ? proto!.isAccessibilitySelected() : (attr(.selected) as? NSNumber)?.boolValue ?? false }
        var isElement: Bool { proto != nil ? proto!.isAccessibilityElement() : !(old!.accessibilityIsIgnored()) }
        var children: [Any]? { proto != nil ? proto!.accessibilityChildren() : attr(.children) as? [Any] }
    }

    /// The elements among `list`, protocol or old-style, as `axElements` finds them: an object
    /// that is not an element gives its own children (at most 8 levels down). `others` names the
    /// objects that answer neither API, by class.
    func axNodes(_ list: [Any]?, _ level: Int, _ found: inout [AXNode], _ others: inout [String]) {
        for item in list ?? [] {
            let node: AXNode
            if let e = item as? NSAccessibilityProtocol {
                node = AXNode(proto: e, old: nil)
            } else if let o = item as? NSObject, let n = AXNode.oldStyle(o) {
                node = n
            } else {
                others.append(NSStringFromClass(type(of: item as AnyObject)))
                continue
            }
            if node.isElement {
                found.append(node)
            } else if level < 8 {
                axNodes(node.children, level + 1, &found, &others)
            }
        }
    }

    /// `ax`: the tree of the window.
    func axDump() {
        let window = host.window
        let dark = window.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        out.line("# ax \(ProcessInfo.processInfo.processName) \(dark ? "dark" : "light") \(StepRun.sizeWord(window.contentView?.bounds.size))")
        var budget = StepRun.axMaxElements
        var unnamed = 0
        axLines(AXNode(proto: window, old: nil), 0, &budget, &unnamed)
        out.line("# unnamed: \(unnamed)")
    }

    func axLines(_ e: AXNode, _ depth: Int, _ budget: inout Int, _ unnamed: inout Int) {
        let indent = String(repeating: "  ", count: depth)
        if budget <= 0 {
            out.line(indent + "# cut: more than \(StepRun.axMaxElements) elements")
            return
        }
        budget -= 1
        var kids: [AXNode] = []
        var others: [String] = []
        axNodes(e.children, 0, &kids, &others)
        let role = StepRun.axWord(e.role) ?? "none"
        let subrole = StepRun.axWord(e.subrole)
        var name: String?
        if let s = e.label, !s.isEmpty {
            name = s
        } else if let s = e.title, !s.isEmpty {
            name = s
        } else if role == "statictext", let s = StepRun.axText(e.value), !s.isEmpty {
            name = s
        }
        if role == "group", subrole == nil, name == nil, kids.count == 1, others.isEmpty {
            axLines(kids[0], depth, &budget, &unnamed)
            return
        }
        var line = indent + role + (subrole.map { "." + $0 } ?? "")
        if let name { line += " " + StepRun.axQuoted(name) }
        if StepRun.axInputs.contains(role) { line += " value=" + StepRun.axQuoted(StepRun.axText(e.value) ?? "") }
        if !e.enabled { line += " disabled" }
        if e.focused { line += " focused" }
        if e.selected { line += " selected" }
        if name == nil, StepRun.axNamed.contains(role), !StepRun.axSystemSubroles.contains(subrole ?? "") {
            line += " unnamed"
            unnamed += 1
        }
        out.line(line)
        if !others.isEmpty { out.line(indent + "  # not NSAccessibility: " + others.joined(separator: " ")) }
        if depth >= StepRun.axMaxDepth {
            if !kids.isEmpty { out.line(indent + "  # cut: deeper than \(StepRun.axMaxDepth)") }
            return
        }
        for k in kids { axLines(k, depth + 1, &budget, &unnamed) }
    }
}
