// Spec mode of the test build's step run (step M3): a file whose first line is `test "NAME"`
// is a spec in the canonical step lines of `packages/spec` (`Emit.driver`, host `macos`:
// `tests/spec/emit.roc --host macos --driver`), which the other runners read too. The host
// runs the spec on the real AppKit applier and prints its verdict lines (docs/BOINK_SPECS.md
// 3.4) on stdout; the `dump` step's tree and the log go to stderr.
//
// It is the Swift twin of the spec mode of platforms/macos/engine/linux_host.zig (read the
// two side by side): the same locators, the same steps, the same reasons. Locators:
// `role R "NAME"`, `label "T"`, `text "T"`, `css "TAG"` or `css "#ID"`, each with an optional `@N`. The fake
// clock fires TIMER records and `every` subscriptions (SUB records) on `advance`.
//
// Test only, as Steps.swift.

import AppKit
import BoinkEngine
import BoinkEngineTest

enum SpecBy { case role, label, text, testId, css }

struct SpecLoc {
    var by: SpecBy
    /// The role (`role`) or the locator's word.
    var name: String
    var arg: String
    var nth: Int?
}

extension StepRun {
    /// `await-work` (spec and step mode): a test build never wakes the main thread for an answer,
    /// so deliver each one here, a turn each, until no job is in flight (at most 30 s of real
    /// time per answer).
    func awaitWork() throws {
        var answers = 0
        while true {
            let r = boink_engine_test_work_wait(30_000)
            if r == 0 { break }
            if r != 1 { throw fail("a worker job is still in flight after 30 s") }
            answers += 1
            if answers > 10_000 { throw fail("more than 10000 worker answers in one await-work") }
            host.turn(.event) {
                boink_engine_work_done()
                return 1
            }
            host.drain()
        }
    }

    static let setupVerbs: Set<String> = ["app", "args", "seed", "initial-location", "file", "folder", "local-storage", "session-storage"]

    static func isSpec(_ text: String) -> Bool {
        for raw in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = raw.trimmingCharacters(in: CharacterSet(charactersIn: " \t\r"))
            if line.isEmpty || line.hasPrefix("#") { continue }
            return line.hasPrefix("test ")
        }
        return false
    }

    /// The macOS element tags of an accessibility role (the vocabulary of `packages/macos`).
    static func roleTags(_ role: String) -> [String]? {
        switch role {
        case "button": return ["button", "file-button", "menu-button", "toolbar-button", "toolbar-menu"]
        case "toolbar": return ["toolbar"]
        case "menubar": return ["menu-bar"]
        case "menu": return ["menu", "context-menu"]
        case "menuitem": return ["menu-item"]
        case "checkbox": return ["checkbox"]
        case "textbox": return ["text-field", "text-area", "token-field"]
        case "slider": return ["slider"]
        case "switch": return ["switch"]
        case "radio": return ["radio"]
        case "group": return ["vstack", "hstack", "group-box"]
        case "spinbutton": return ["stepper"]
        case "combobox": return ["dropdown", "combo-box"]
        case "listbox": return ["dropdown"]
        case "searchbox": return ["search-field", "toolbar-search"]
        case "radiogroup": return ["segmented"]
        case "tablist": return ["segmented", "tabs"]
        case "tab": return ["tab"]
        case "progressbar": return ["progress"]
        case "link": return ["link"]
        case "meter": return ["meter"]
        case "img": return ["image", "asset-image"]
        case "separator": return ["divider"]
        // MC-S22: tiles are a list to VoiceOver, each tile a cell.
        case "list": return ["list", "tiles"]
        case "listitem": return ["row"]
        case "cell": return ["row"]
        // MC-S18: a `list` with columns is a table; a column is its header.
        case "table", "grid": return ["list"]
        case "row": return ["row"]
        case "columnheader": return ["column"]
        // MC-S21: an outline is a tree, its rows are its items.
        case "tree": return ["outline"]
        case "treeitem": return ["row"]
        case "window": return ["window"]
        case "dialog": return ["dialog"]
        case "sheet": return ["sheet"]
        case "popover": return ["popover"]
        default: return nil
        }
    }

    /// The locator at the front of `a` and the words it used.
    func specLoc(_ a: [String]) throws -> (SpecLoc, Int) {
        guard a.count >= 2 else { throw Stop.bad }
        var loc: SpecLoc
        var used = 2
        if a[0] == "role" {
            guard a.count >= 3, !StepRun.isQuoted(a[1]), StepRun.isQuoted(a[2]) else { throw Stop.bad }
            loc = SpecLoc(by: .role, name: a[1], arg: StepRun.unquoted(a[2]), nth: nil)
            used = 3
        } else {
            guard StepRun.isQuoted(a[1]) else { throw Stop.bad }
            let by: SpecBy
            switch a[0] {
            case "label": by = .label
            case "text": by = .text
            case "test-id": by = .testId
            case "css": by = .css
            default: throw Stop.bad
            }
            loc = SpecLoc(by: by, name: a[0], arg: StepRun.unquoted(a[1]), nth: nil)
        }
        if a.count > used, a[used].count > 1, a[used].hasPrefix("@") {
            guard let k = Int(a[used].dropFirst()), k >= 0 else { throw Stop.bad }
            loc.nth = k
            used += 1
        }
        return (loc, used)
    }

    /// The tags whose spec checks read the accessibility element, as VoiceOver does: the
    /// controls a person names and operates. Their name and role (the `role` and `label`
    /// locators), value (text field, text area, slider, pop-up, segmented), checked state
    /// (checkbox) and enabled state (not the text area: its NSTextView answers AXEnabled false
    /// while it takes text) come from the element. The node's attributes are only the Linux
    /// test host's model of them. The other tags are read from the node.
    static let axTags: Set<String> = ["button", "file-button", "checkbox", "switch", "radio", "link", "text-field", "text-area", "search-field", "combo-box", "slider", "stepper", "dropdown", "segmented"]
    static let axValueTags: Set<String> = ["text-field", "text-area", "search-field", "combo-box", "slider", "stepper", "dropdown", "segmented"]
    /// The elements named by their `title`, not by the text of what they hold.
    static let titledTags: Set<String> = ["group-box", "disclosure", "tab"]
    static let pickerTags: Set<String> = ["date-picker", "time-picker", "color-picker"]
    static let checkableTags: Set<String> = ["checkbox", "switch", "radio"]

    /// The AX roles (as the `ax` tree prints them) of a spec role, for the tags of `axTags`.
    static func axRoles(_ role: String) -> Set<String> {
        switch role {
        case "button": return ["button"]
        case "checkbox": return ["checkbox"]
        case "textbox": return ["textfield", "textarea"]
        case "slider": return ["slider"]
        // An NSSwitch is AXCheckBox, and AXButton from macOS 15, each with the subrole switch.
        case "switch": return ["button", "checkbox", "switch"]
        case "radio": return ["radiobutton"]
        case "link": return ["link"]
        case "spinbutton": return ["incrementor"]
        case "combobox", "listbox": return ["popupbutton", "combobox"]
        case "searchbox": return ["textfield"]
        case "radiogroup", "tablist": return ["radiogroup", "tabgroup"]
        default: return []
        }
    }

    /// The accessibility element of node `n`: the object the `ax` tree prints for it. The view
    /// when it is an element, else the first element among its accessibility children, as the
    /// tree descends (a single-celled control's cell); a text area's is its text view's. Nil:
    /// a tag not in `axTags`, or no element.
    func axElement(_ n: Node) -> NSAccessibilityProtocol? {
        guard StepRun.axTags.contains(StepRun.tag(n)), var view = n.control else { return nil }
        if StepRun.tag(n) == "text-area", let text = (view as? NSScrollView)?.documentView { view = text }
        if view.isAccessibilityElement() { return view }
        var found: [NSAccessibilityProtocol] = []
        var others: [String] = []
        axElements(view.accessibilityChildren(), 0, &found, &others)
        return found.first
    }

    static func axRole(_ e: NSAccessibilityProtocol) -> String {
        axWord(e.accessibilityRole()?.rawValue) ?? "none"
    }

    /// The value VoiceOver reads of an element of `axValueTags`: its AX value as text; a radio
    /// group's (a segmented control's) is the name of its selected segment.
    func axValue(_ e: NSAccessibilityProtocol) -> String {
        let role = StepRun.axRole(e)
        guard role == "radiogroup" || role == "tabgroup" else { return StepRun.axText(e.accessibilityValue()) ?? "" }
        var kids: [NSAccessibilityProtocol] = []
        var others: [String] = []
        axElements(e.accessibilityChildren(), 0, &kids, &others)
        guard let on = kids.first(where: { $0.isAccessibilitySelected() || StepRun.axText($0.accessibilityValue()) == "1" }) else { return "" }
        return StepRun.axName(on, StepRun.axRole(on)) ?? ""
    }

    /// The Linux test host's model of an element's accessible name: its `aria-label`, else its
    /// text nodes, else its `title` (first for an element that has a title and holds other
    /// elements), else an SF Symbol image's symbol (its NSImage description).
    /// An empty `aria-label` is none, and a placeholder is not a name (the `nameOf` twin). For a
    /// tag of `axTags` the spec reads the element instead.
    func accessibleName(_ n: Node) -> String {
        if let name = Host.accessibleName(n.attrs["aria-label"]) { return name }
        // A window's name is its title (NSWindow's AXTitle), not the text of its content.
        if n.name == Host.windowName { return n.attrs["title"] ?? "" }
        if n.name == Host.dialogName { return n.attrs["title"] ?? "" }
        // A popover has no name but its `aria-label`.
        if n.name == Host.popoverName { return "" }
        // A menu's name is its title, a standard menu's the menu's.
        if Host.holdsMenu(n) { return Host.menuTitle(n) }
        if StepRun.titledTags.contains(StepRun.tag(n)), let title = n.attrs["title"] { return title }
        var out = ""
        var gap = false
        textWords(n, &out, &gap)
        if !out.isEmpty { return out }
        if let title = n.attrs["title"] { return title }
        return StepRun.tag(n) == "image" ? n.attrs["symbol"] ?? "" : ""
    }

    func specMatch(_ n: Node, _ l: SpecLoc) -> Bool {
        guard n.name != nil, n !== host.root else { return false }
        switch l.by {
        case .css:
            // A tag, or `#ID`: the element whose `id` is ID.
            if l.arg.count > 1, l.arg.hasPrefix("#") { return n.attrs["id"] == String(l.arg.dropFirst()) }
            return StepRun.tag(n) == l.arg
        case .role:
            guard let tags = StepRun.roleTags(l.name), tags.contains(StepRun.tag(n)) else { return false }
            // A tree's item is a row of an outline (MC-S21), not of a list.
            if l.name == "treeitem", n.parent?.name != Host.outlineName { return false }
            // A cell is a tile (MC-S22), not a row of a list.
            if l.name == "cell", n.parent?.name != Host.tilesName { return false }
            if StepRun.axTags.contains(StepRun.tag(n)) {
                // The element's AX role and name, not the node's.
                guard let e = axElement(n) else { return false }
                let role = StepRun.axRole(e)
                guard StepRun.axRoles(l.name).contains(role) else { return false }
                return l.arg.isEmpty || (StepRun.axName(e, role) ?? "") == l.arg
            }
            return l.arg.isEmpty || accessibleName(n) == l.arg
        case .label:
            if StepRun.axTags.contains(StepRun.tag(n)) {
                guard let e = axElement(n), let name = StepRun.axName(e, StepRun.axRole(e)) else { return false }
                return name == l.arg
            }
            guard let t = Host.accessibleName(n.attrs["aria-label"]) ?? n.attrs["title"] else { return false }
            return t == l.arg
        case .text:
            // The innermost element whose text is exactly the string.
            if text(n) != l.arg { return false }
            for kid in n.children where kid.name != nil && text(kid) == l.arg { return false }
            return true
        case .testId:
            return false
        }
    }

    func specAll(_ n: Node, _ l: SpecLoc, _ found: inout [Node]) {
        // A dialog or sheet that waits for its turn is not on the screen (Dialogs.swift).
        if host.isWaitingModal(n) { return }
        if specMatch(n, l) { found.append(n) }
        if hidesChildren(n) { return }
        for kid in n.children { specAll(kid, l, &found) }
    }

    /// Whether what `n` holds is out of sight, so no locator finds it: a closed disclosure, a page of `<tabs>`
    /// that is not selected.
    func hidesChildren(_ n: Node) -> Bool {
        if let tabs = n.parent?.view as? TabsView, StepRun.tag(n) == "tab" { return tabs.selectedTabViewItem?.view !== n.view }
        return (n.view as? DisclosureView)?.isOpen == false
    }

    /// The one element of the locator (with `@N`, the Nth).
    func specOne(_ l: SpecLoc) throws -> Node {
        if l.by == .testId { throw fail("the macOS runner has no test ids") }
        var found: [Node] = []
        specAll(host.root, l, &found)
        if let k = l.nth {
            if k >= found.count { throw fail("\(l.name) \"\(l.arg)\" @\(k): \(found.count) found") }
            return found[k]
        }
        if found.count != 1 { throw fail("\(l.name) \"\(l.arg)\": \(found.count) found, 1 expected") }
        return found[0]
    }

    func specCount(_ l: SpecLoc) throws -> Int {
        if l.by == .testId { throw fail("the macOS runner has no test ids") }
        var found: [Node] = []
        specAll(host.root, l, &found)
        if let k = l.nth { return k < found.count ? 1 : 0 }
        return found.count
    }

    /// The records of the last action that write the tree.
    func writes() -> Int {
        let codes: [UInt32] = [
            UInt32(BOINK_OP_CLONE), UInt32(BOINK_OP_TEXT), UInt32(BOINK_OP_ATTR), UInt32(BOINK_OP_PROP),
            UInt32(BOINK_OP_BOOL), UInt32(BOINK_OP_STYLE), UInt32(BOINK_OP_MOVE), UInt32(BOINK_OP_REMOVE),
        ]
        return codes.reduce(0) { $0 + (probe.counts[$1] ?? 0) }
    }

    func expectNum(_ what: String, _ got: Int, _ want: UInt64) throws {
        if UInt64(got) != want { throw fail("\(what): got \(got)") }
    }

    func expectStr(_ got: String, _ want: String) throws {
        if got != want { throw fail("got \"\(got)\"") }
    }

    func num(_ w: String) throws -> UInt64 {
        guard let k = UInt64(w) else { throw Stop.bad }
        return k
    }

    func text1(_ w: [String], _ at: Int) throws -> String {
        guard at < w.count, StepRun.isQuoted(w[at]) else { throw Stop.bad }
        return StepRun.unquoted(w[at])
    }

    /// A step at the recovery sheet (TextEditing.swift), found by its labels: its message
    /// (`expect-visible`, `expect-absent`, `expect-count`) and its buttons (`click (label
    /// "Discard")` or `"Copy Text"`, of the first sheet). False for any other step or locator.
    func lostTextStep(_ verb: String, _ l: SpecLoc, _ args: [String]) throws -> Bool {
        if l.by != .label { return false }
        let sheets = host.lostTexts.count
        if verb == "click" {
            guard let lost = host.lostTexts.first, l.arg == "Discard" || l.arg == "Copy Text" else { return false }
            probe.reset()
            (l.arg == "Discard" ? lost.discardButton : lost.copyButton).performClick(nil)
            return true
        }
        if l.arg != LostText.message { return false }
        switch verb {
        case "expect-absent":
            guard args.isEmpty else { throw Stop.bad }
            if sheets != 0 { throw fail("\(sheets) found") }
        case "expect-count":
            guard args.count == 1 else { throw Stop.bad }
            try expectNum("count", sheets, try num(args[0]))
        case "expect-visible":
            guard args.isEmpty else { throw Stop.bad }
            if sheets != 1 { throw fail("label \"\(l.arg)\": \(sheets) found, 1 expected") }
            if host.lostTexts.first?.window.isVisible != true { throw fail("the recovery sheet is not on the screen") }
        default:
            return false
        }
        return true
    }

    /// `close-window`: the close button of the main window (Windows.swift `closeAsked`, MS-L1).
    /// A close that would end the app ends the spec's app instead (`expect-quit done`); the
    /// window stays.
    func closeWindowStep() throws {
        if quitState == "done" { throw fail("the app has ended") }
        if host.question != nil { throw fail("the sheet \"\(DiscardQuestion.message)\" is open") }
        probe.reset()
        host.takeDiscardedClose = { [weak self] _ in self?.appEnded() }
        if host.closeAsked(host.main) {
            appEnded()
            return
        }
        closeHeld = true
        host.drain()
        settleSheets()
    }

    /// `quit`: Mod+Q (App.swift `applicationShouldTerminate`). The spec takes the answer that
    /// AppKit would get.
    func quitStep() throws {
        if quitState == "done" { throw fail("the app has ended") }
        if quitState == "waiting" { throw fail("a quit is under way") }
        probe.reset()
        takeQuitReply()
        if host.lostTextsKeepApp() {
            if !out.spec { out.line("quit: canceled by the recovery sheet") }
            quitState = "canceled"
            return
        }
        quitState = "waiting"
        switch host.quitAsked() {
        case .terminateNow: quitState = "done"
        case .terminateCancel: quitState = "canceled"
        default: settleSheets()
        }
    }

    private func takeQuitReply() {
        host.takeQuitReply = { [weak self] done in self?.quitState = done ? "done" : "canceled" }
    }

    /// `answer-question "Discard"` or `"Cancel"`: a button of the sheet "Discard unsaved changes?".
    func answerQuestion(_ title: String) throws {
        guard let question = host.question else { throw fail("no question is open") }
        guard let button = question.button(title) else { throw fail("the question has the buttons Discard and Cancel, not \"\(title)\"") }
        probe.reset()
        button.performClick(nil)
        settleSheets()
    }

    /// The close of the main window, a close after Discard, or the unmount of the last
    /// `<window>` ends the app.
    private func appEnded() {
        closeHeld = false
        takeQuitReply()
        quitState = host.waitsForWork() ? "waiting" : "done"
    }

    /// Passes of the run loop until the Discard sheet is on the screen, or no sheet is open and
    /// no quit is under way: the answers of a sheet and the steps of a quit run between turns
    /// (Windows.swift).
    private func settleSheets() {
        for _ in 0..<50 {
            RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.01))
            if let question = host.question {
                if question.alert.window.isVisible { return }
            } else if host.quitMarks == nil {
                return
            }
        }
    }

    /// A `lost text "..."` line for each new recovery sheet, as the Linux test host prints.
    func recordLostTexts() {
        for lost in host.lostTexts where !lost.recorded {
            lost.recorded = true
            out.put("lost text ")
            out.quoted(lost.text)
            out.put("\n")
        }
    }

    /// The events a host can send (`host-event`). A NAME may carry a channel after a space.
    static let hostEvents: Set<String> = ["paste-text", "paste-files", "open-files", "notification-click", "notification-permission", "region", "media", "drag-out", "quit"]

    /// `host-event "NAME" "DATA"`: the outside world acts. The service of an event adds what
    /// its subscriptions hear; with none, the event changes nothing.
    func hostEvent(_ name: String, _ data: String) throws {
        let head = String(name.prefix { $0 != " " })
        guard StepRun.hostEvents.contains(head) else { throw fail("the test host has no event \"\(head)\"") }
        let times = name.split(separator: " ").dropFirst().first.map(String.init)
        if head == "paste-text" || head == "paste-files" { try pasteEvent(head, times, data) }
        if head == "open-files" { try openEvent(data) }
        if head == "drag-out" { try dragOutEvent(times, data) }
        if head == "media" { try mediaEvent(data) }
        if head == "region" { try regionEvent(data) }
        if head == "notification-click" { clickEvent(data) }
        if head == "notification-permission" { try permissionEvent(data) }
        if head == "quit" { try quitStep() }
    }

    /// `host-event "paste-text" "TEXT"` (`"paste-text N"`: TEXT N times) and `host-event
    /// "paste-files" "NAME\tNAME"`: the user pastes where no text field takes it.
    func pasteEvent(_ what: String, _ times: String?, _ data: String) throws {
        var payload = ""
        var files: [() -> String?] = []
        if what == "paste-text" {
            guard let n = times.map({ Int($0) }) ?? 1 else { throw Stop.bad }
            payload = data.utf8.count * n > maxPasteBytes ? "too-large" : "text\n" + String(repeating: data, count: n)
        } else {
            files = try setupAdders(data)
        }
        probe.reset()
        // A paste that nothing listens to is lost: no handles.
        if host.pasteSubs.isEmpty { return }
        if what == "paste-files" { payload = "files\n" + pickedPayload(files.map { $0() }) }
        host.deliverPaste(payload)
    }

    /// `host-event "open-files" "NAME\tNAME"`: Finder or the Dock opens files with the app.
    func openEvent(_ data: String) throws {
        let files = try setupAdders(data)
        probe.reset()
        keepOpened(files)
        host.drain()
        // App.swift `openFiles`.
        if host.openSubs.isEmpty && !host.hasWindowInSight { host.reopen() }
    }

    /// `host-event "drag-out" "NAME"`: the user drags the file NAME out of its `<drag-source>`
    /// and drops it in another place; with the channel `cancel` the drag ends with no drop.
    func dragOutEvent(_ channel: String?, _ name: String) throws {
        if let channel, channel != "cancel" { throw fail("drag-out has no channel \"\(channel)\"") }
        guard let n = host.byView.values.first(where: { dragFileName($0) == name }) else {
            throw fail("no drag-source holds a file \"\(name)\"")
        }
        let line = Array("drag file \(name)".utf8)
        line.withUnsafeBufferPointer { boink_engine_test_host_record($0.baseAddress, $0.count) }
        probe.reset()
        if channel == nil { host.dispatch("dragged", at: n) }
    }

    /// The name of the file of a `<drag-source>`; nil for another node or a gone handle.
    private func dragFileName(_ n: Node) -> String? {
        guard n.name == Host.elementName("drag-source"), let id = UInt32(n.attrs["file"] ?? "") else { return nil }
        var len = 0
        guard let p = boink_engine_test_file_name(id, &len) else { return nil }
        return String(decoding: UnsafeBufferPointer(start: p, count: len), as: UTF8.self)
    }

    /// The setup files of `data`, tab-separated names, each as a file to add to the engine.
    private func setupAdders(_ data: String) throws -> [() -> String?] {
        try data.split(separator: "\t", omittingEmptySubsequences: false).map { part -> () -> String? in
            let name = String(part)
            guard let f = setupFiles.first(where: { $0.name == name }) else { throw fail("no file \"\(name)\" in the setup") }
            return { StepRun.addSetupFile(f.name, f.mime, f.text) }
        }
    }

    /// Give the setup file a handle: its `ID\tSIZE\tMIME\tNAME` line, or nil when refused.
    static func addSetupFile(_ name: String, _ mime: String, _ text: String) -> String? {
        let nm = Array(name.utf8), m = Array(mime.utf8), b = Array(text.utf8)
        let id = nm.withUnsafeBufferPointer { np in
            m.withUnsafeBufferPointer { mp in
                b.withUnsafeBufferPointer { bp in boink_engine_test_file_add(np.baseAddress, np.count, mp.baseAddress, mp.count, bp.baseAddress, bp.count) }
            }
        }
        return id == 0 ? nil : "\(id)\t\(b.count)\t\(mime)\t\(name)"
    }

    /// `host-event "region" "ID"`: the user picks another region (engine/svc_region.zig).
    func regionEvent(_ id: String) throws {
        probe.reset()
        let bytes = Array(id.utf8)
        let known = bytes.withUnsafeBufferPointer { boink_engine_test_region($0.baseAddress, $0.count) }
        guard known else { throw fail("the test host has no region \"\(id)\"") }
        host.drain()
    }

    /// `host-event "notification-click" "ID"` or `"ID\tACTION"`: the user clicks the
    /// notification `ID`, or its action.
    func clickEvent(_ data: String) {
        let parts = data.split(separator: "\t", maxSplits: 1, omittingEmptySubsequences: false)
        probe.reset()
        keepClick(String(parts[0]), parts.count > 1 ? String(parts[1]) : "")
        host.drain()
    }

    /// `host-event "notification-permission" "granted|denied"`: the user answers the oldest
    /// open question of the system.
    func permissionEvent(_ data: String) throws {
        guard data == "granted" || data == "denied" else { throw fail("a permission is granted or denied, not \"\(data)\"") }
        guard !heldQuestions.isEmpty else { throw fail("no notification question is open") }
        probe.reset()
        host.desktopDone(heldQuestions.removeFirst(), data == "granted" ? 200 : 5, "")
    }

    /// `host-event "media" "FEATURE VALUE"`: a change of a system setting. The accessibility
    /// features take their keyword from the host's override (Host.mediaWord), as on the Linux host.
    func mediaEvent(_ data: String) throws {
        probe.reset()
        switch data {
        case "prefers-color-scheme dark", "prefers-color-scheme light":
            NSApp.appearance = NSAppearance(named: data.hasSuffix("dark") ? .darkAqua : .aqua)
            host.drain()
        case "prefers-reduced-motion reduce", "prefers-reduced-motion no-preference":
            host.anim.reduceOverride = data.hasSuffix(" reduce")
            host.anim.reduceChanged()
            host.drain()
        case "prefers-contrast more", "prefers-contrast no-preference",
             "prefers-reduced-transparency reduce", "prefers-reduced-transparency no-preference",
             "inverted-colors inverted", "inverted-colors none":
            let parts = data.split(separator: " ", maxSplits: 1).map(String.init)
            host.mediaOverride[parts[0]] = parts[1]
            host.drain()
        default:
            throw fail("the test host has no media setting \"\(data)\"")
        }
    }

    /// `folder "NAME" "PATH" "TEXT" ...`: the files of a setup folder (engine/spec_host.zig).
    func addFolder(_ w: [String]) -> Bool {
        guard w.count % 2 == 1, w.allSatisfy(StepRun.isQuoted) else { return false }
        let words = w.map { Array(StepRun.unquoted($0).utf8) }
        let pairs = words.count == 1 ? [([UInt8](), [UInt8]())] : stride(from: 1, to: words.count, by: 2).map { (words[$0], words[$0 + 1]) }
        for (path, text) in pairs {
            words[0].withUnsafeBufferPointer { f in
                path.withUnsafeBufferPointer { p in
                    text.withUnsafeBufferPointer { t in
                        boink_engine_test_folder_file(f.baseAddress, f.count, p.baseAddress, p.count, t.baseAddress, t.count)
                    }
                }
            }
        }
        return true
    }

    /// One step of a spec: the verbs of `Step.macos_runs`. A failed expect is `Stop.failed`
    /// with its reason in `reason`; a verb the runner does not read is `Stop.bad`.
    func specStep(_ w: [String]) throws {
        let verb = w[0]
        let rest = Array(w.dropFirst())
        switch verb {
        case "advance":
            guard rest.count == 1 else { throw Stop.bad }
            probe.reset()
            try advance(Int64(try num(rest[0])))
            return
        case "stub-http":
            // `stub-http "LABEL" "URL" STATUS "BODY" ["NAME" "VALUE"]...`: simulated HTTP (tasks.zig).
            guard rest.count >= 4, (rest.count - 4) % 2 == 0, StepRun.isQuoted(rest[0]), StepRun.isQuoted(rest[1]), StepRun.isQuoted(rest[3]) else { throw Stop.bad }
            var head = ""
            var k = 4
            while k < rest.count {
                guard StepRun.isQuoted(rest[k]), StepRun.isQuoted(rest[k + 1]) else { throw Stop.bad }
                head += StepRun.unquoted(rest[k]) + "\t" + StepRun.unquoted(rest[k + 1]) + "\n"
                k += 2
            }
            let status = try num(rest[2])
            let label = Array(StepRun.unquoted(rest[0]).utf8), url = Array(StepRun.unquoted(rest[1]).utf8)
            let body = Array(StepRun.unquoted(rest[3]).utf8), headers = Array(head.utf8)
            label.withUnsafeBufferPointer { l in
                url.withUnsafeBufferPointer { u in
                    headers.withUnsafeBufferPointer { h in
                        body.withUnsafeBufferPointer { b in
                            boink_engine_test_stub_http(l.baseAddress, l.count, u.baseAddress, u.count, UInt32(status), h.baseAddress, h.count, b.baseAddress, b.count)
                        }
                    }
                }
            }
            return
        case "stub-http-reject":
            // `stub-http-reject "LABEL" network|timeout "DETAIL"`
            guard rest.count == 3, StepRun.isQuoted(rest[0]), StepRun.isQuoted(rest[2]) else { throw Stop.bad }
            let kind: UInt32
            switch rest[1] {
            case "network": kind = 1
            case "timeout": kind = 2
            default: throw Stop.bad
            }
            let label = Array(StepRun.unquoted(rest[0]).utf8), detail = Array(StepRun.unquoted(rest[2]).utf8)
            label.withUnsafeBufferPointer { l in
                detail.withUnsafeBufferPointer { d in
                    boink_engine_test_stub_reject(l.baseAddress, l.count, kind, d.baseAddress, d.count)
                }
            }
            return
        case "run-effect":
            // Request N (one-based, in send order) gets its stub: an engine entry, so a turn.
            guard rest.count == 1 else { throw Stop.bad }
            let n = try num(rest[0])
            probe.reset()
            var why = ""
            host.turn(.event) {
                var len = 0
                let p = boink_engine_test_run_effect(n, &len)
                why = len == 0 ? "" : String(decoding: UnsafeBufferPointer(start: p, count: len), as: UTF8.self)
                return 1
            }
            if !why.isEmpty { throw fail(why) }
            return
        case "worker-pool":
            // Workers (M18): at most N threads, before the first job.
            guard rest.count == 1 else { throw Stop.bad }
            boink_engine_test_worker_pool(UInt32(try num(rest[0])))
            return
        case "await-work":
            guard rest.isEmpty else { throw Stop.bad }
            probe.reset()
            try awaitWork()
            return
        case "expect-workers":
            // `expect-workers "NAME" N ...`: upstream's counts.
            guard !rest.isEmpty, rest.count % 2 == 0 else { throw Stop.bad }
            let names = ["limit", "live", "running", "queued", "started", "answered", "lost", "stopped", "timed-out", "dropped"]
            var got = [UInt64](repeating: 0, count: 10)
            got.withUnsafeMutableBufferPointer { boink_engine_test_workers($0.baseAddress) }
            for k in stride(from: 0, to: rest.count, by: 2) {
                let name = try text1(rest, k)
                guard let i = names.firstIndex(of: name) else { throw Stop.bad }
                let want = try num(rest[k + 1])
                if got[i] != want {
                    let all = zip(names, got).map { "\($0) \($1)" }.joined(separator: " ")
                    throw fail("\(name): got \(got[i]) (workers: \(all))")
                }
            }
            return
        case "expect-pending-effects":
            guard rest.count == 1 else { throw Stop.bad }
            try expectNum("pending effects", Int(boink_engine_test_pending_effects()), try num(rest[0]))
            return
        case "reload":
            // A fresh start with the same store (upstream `reload`): the engine again, its views,
            // picked files, timers and tasks gone; the fake clock goes on.
            guard rest.isEmpty else { throw Stop.bad }
            probe.reset()
            clock.timers.removeAll()
            clock.everies.removeAll()
            clock.subs = 0
            host.reload(flags: specFlags)
            return
        case "expect-storage", "expect-no-storage":
            let wantValue = verb == "expect-storage"
            guard rest.count == (wantValue ? 2 : 1) else { throw Stop.bad }
            let key = try text1(rest, 0)
            let got = StepRun.engineText(key) { k, kn, len in boink_engine_test_storage_get(k, kn, len) }
            if !wantValue {
                if let got { throw fail("\"\(key)\" is \"\(got)\"") }
                return
            }
            guard let got else { throw fail("no \"\(key)\" in storage") }
            try expectStr(got, try text1(rest, 1))
            return
        case "expect-saved":
            guard rest.count == 2 else { throw Stop.bad }
            let name = try text1(rest, 0)
            guard let got = StepRun.engineText(name, { n, nn, len in boink_engine_test_saved(n, nn, len) }) else { throw fail("no save to \"\(name)\"") }
            if got != (try text1(rest, 1)) { throw fail("\"\(name)\" has \"\(got)\"") }
            return
        case "navigate", "back", "forward":
            // The router's history (RT6): the host's own push, Back and Forward (engine/nav.zig).
            let push = verb == "navigate"
            guard rest.count == (push ? 1 : 0), !push || StepRun.isQuoted(rest[0]) else { throw Stop.bad }
            probe.reset()
            if push {
                let url = Array(try text1(rest, 0).utf8)
                host.turn(.event) {
                    url.withUnsafeBufferPointer { boink_engine_nav_push($0.baseAddress, $0.count) }
                    return 1
                }
                host.drain()
            } else {
                host.navGo(verb == "back" ? -1 : 1)
            }
            return
        case "expect-current-location":
            guard rest.count == 1 else { throw Stop.bad }
            var n = 0
            let got = boink_engine_nav_url(&n).map { String(decoding: UnsafeBufferPointer(start: $0, count: n), as: UTF8.self) } ?? ""
            try expectStr(got, try text1(rest, 0))
            return
        case "host-answer":
            // `host-answer "NAME" "TEXT" [:status N] [:hold]` (engine/spec_host.zig).
            guard rest.count >= 2 else { throw Stop.bad }
            let name = Array(try text1(rest, 0).utf8), answer = Array(try text1(rest, 1).utf8)
            var status: UInt16 = 200, hold: UInt32 = 0
            var k = 2
            while k < rest.count {
                if rest[k] == ":hold" {
                    hold = 1
                } else if rest[k] == ":status", k + 1 < rest.count {
                    k += 1
                    guard let s = UInt16(exactly: try num(rest[k])) else { throw Stop.bad }
                    status = s
                } else {
                    throw Stop.bad
                }
                k += 1
            }
            name.withUnsafeBufferPointer { n in
                answer.withUnsafeBufferPointer { t in
                    boink_engine_test_host_answer(n.baseAddress, n.count, status, t.baseAddress, t.count, hold)
                }
            }
            return
        case "host-event":
            guard rest.count == 2 else { throw Stop.bad }
            try hostEvent(try text1(rest, 0), try text1(rest, 1))
            return
        case "expect-host":
            guard rest.count <= 1 else { throw Stop.bad }
            var len = 0
            if rest.isEmpty {
                if let r = boink_engine_test_host_unexpected(&len) {
                    throw fail("the host has the request \(String(decoding: UnsafeBufferPointer(start: r, count: len), as: UTF8.self))")
                }
                return
            }
            let want = try text1(rest, 0)
            let line = Array(want.utf8)
            if line.withUnsafeBufferPointer({ boink_engine_test_host_expect($0.baseAddress, $0.count) }) == 1 { return }
            guard let r = boink_engine_test_host_unexpected(&len) else { throw fail("no request \"\(want)\": the log is empty") }
            throw fail("no request \"\(want)\"; the oldest one is \(String(decoding: UnsafeBufferPointer(start: r, count: len), as: UTF8.self))")
        case "host":
            // `host "sim"`: no record mode here (tasks run from their start); `host "expect" "running" "N"`;
            // `host "expect" "fork-copies" "N"` and `"job-copies"`: lists the job glue copied (hostlib/jobs);
            // `"job-heaps"` and `"job-heap-bytes"`: the heaps of jobs and services (hostlib/jobs/heap.zig).
            let words = try (0..<rest.count).map { try text1(rest, $0) }
            if words == ["sim"] { return }
            if try selectionStep(words) { return }
            if try selectRowsStep(words) { return }
            if try dragRowStep(words) { return }
            let counters = ["fork-copies", "job-copies", "job-heaps", "job-heap-bytes"]
            if words.count == 3, words[0] == "expect", let which = counters.firstIndex(of: words[1]), let want = UInt64(words[2]) {
                try expectNum(words[1], Int(boink_engine_test_copies(UInt32(which))), want)
                return
            }
            guard words.count == 3, words[0] == "expect", words[1] == "running", let want = UInt64(words[2]) else { throw Stop.bad }
            try expectNum("running tasks", Int(boink_engine_test_tasks()), want)
            return
        case "menu", "expect-menu-item":
            try menuStep(w)
            return
        case "status-item":
            _ = try statusStep(w)
            return
        case "context-menu", "menu-button":
            // `context-menu LOC "ITEM"...`, `menu-button LOC "ITEM"...`.
            let (l, used) = try specLoc(rest)
            probe.reset()
            try chooseMenu(verb, at: try specOne(l), Array(rest[used...]))
            return
        case "expect-law":
            guard rest.isEmpty else { throw Stop.bad }
            if out.violations != 0 { throw fail("\(out.violations) convention reports") }
            return
        case "dump":
            guard rest.isEmpty else { throw Stop.bad }
            let before = out.count
            dump(host.root, 0)
            out.put("\n")
            out.moveToStderr(from: before)
            return
        case "close-window":
            guard rest.isEmpty else { throw Stop.bad }
            try closeWindowStep()
            return
        case "expect-held":
            guard rest.count == 1 else { throw Stop.bad }
            let got = closeHeld ? "close" : "none"
            if got != (try text1(rest, 0)) { throw fail("the outcome is \"\(got)\"") }
            return
        case "quit":
            guard rest.isEmpty else { throw Stop.bad }
            try quitStep()
            return
        case "answer-question":
            guard rest.count == 1 else { throw Stop.bad }
            try answerQuestion(try text1(rest, 0))
            return
        case "expect-quit":
            guard rest.count == 1 else { throw Stop.bad }
            // A quit that waited for a sheet or for work goes on in a later turn.
            if quitState == "waiting" {
                host.finishing?.check()
                settleSheets()
            }
            if quitState != rest[0] { throw fail("the quit is \(quitState)") }
            return
        case "reopen":
            guard rest.isEmpty else { throw Stop.bad }
            if quitState == "done" { throw fail("the app has ended") }
            probe.reset()
            host.reopen()
            return
        case "expect-running":
            guard rest.isEmpty else { throw Stop.bad }
            if quitState == "done" { throw fail("the app has ended") }
            if !host.hasWindowInSight && !host.keepsRunning() { throw fail("no window is in sight and nothing keeps the app") }
            return
        case "expect-leaving":
            guard rest.count == 1 else { throw Stop.bad }
            try expectNum("leaving", host.anim.leaving.count, try num(rest[0]))
            return
        case "frame":
            // The controlled frame clock on by MS, and one frame for each display-paced
            // surface on it (Drawing.swift `FrameClock`; upstream's `frame` step).
            guard rest.count == 1 else { throw Stop.bad }
            probe.reset()
            FrameClock.shared.advance(Double(try num(rest[0])) / 1000)
            return
        case "step-source":
            // A synthetic source on by N steps; the on-demand surfaces that read it draw anew.
            guard rest.count == 2, StepRun.isQuoted(rest[0]) else { throw Stop.bad }
            let name = StepRun.unquoted(rest[0])
            guard let source = SyntheticSource.named[name] else {
                throw fail("\(name) is not a synthetic source; they are \(SyntheticSource.named.keys.sorted().joined(separator: ", "))")
            }
            source.step(Int(try num(rest[1])))
            for surface in host.allSurfaces() where !surface.ticking && surface.reads(name) { surface.wantFrame() }
            return
        case "expect-surfaces":
            // The surfaces shown, those on the frame clock, and the clock's time in ms.
            guard rest.count == 3 else { throw Stop.bad }
            let shown = host.allSurfaces().count
            let ticking = FrameClock.shared.tickingCount
            let time = Int((FrameClock.shared.manualTime * 1000).rounded())
            let want = try (num(rest[0]), num(rest[1]), num(rest[2]))
            if UInt64(shown) != want.0 || UInt64(ticking) != want.1 || UInt64(time) != want.2 {
                throw fail("got shown \(shown) ticking \(ticking) time \(time)")
            }
            return
        case "scheme":
            // `scheme dark|light`: the app's appearance changes; each `media` subscription is told.
            guard rest.count == 1, rest[0] == "dark" || rest[0] == "light" else { throw Stop.bad }
            probe.reset()
            NSApp.appearance = NSAppearance(named: rest[0] == "dark" ? .darkAqua : .aqua)
            host.drain()
            return
        case "motion":
            guard rest.count == 1, rest[0] == "reduce" || rest[0] == "no-preference" else { throw Stop.bad }
            host.anim.reduceOverride = rest[0] == "reduce"
            host.anim.reduceChanged()
            return
        case "screenshot":
            guard rest.count == 1, StepRun.isQuoted(rest[0]) else { throw Stop.bad }
            let name = StepRun.unquoted(rest[0])
            let dir = ProcessInfo.processInfo.environment["BOINK_SHOT_DIR"] ?? FileManager.default.currentDirectoryPath
            // The layer tree shows the animations in flight; without one, `cacheDisplay` draws the
            // views (a progress bar draws only there).
            screenshot(name.hasPrefix("/") ? name : dir + "/" + name, layers: !host.anim.plays.isEmpty || !host.anim.leaving.isEmpty)
            return
        case "press":
            // A chord at the focus (C4): `press focused "Meta+n"`; the locator form is not read.
            guard rest.count == 2, rest[0] == "focused", StepRun.isQuoted(rest[1]) else { throw Stop.bad }
            probe.reset()
            let chord = StepRun.unquoted(rest[1])
            guard let word = StepRun.chordWord(chord) else { throw fail("\"\(chord)\" is not a shortcut of Mac.Key") }
            // Return and Escape in a token field or an editable label are the field editor's:
            // a driven window is not key, so AppKit's own delivery is not used.
            if word == "return" || word == "escape", let editor = host.window.firstResponder as? NSTextView,
               // The control as an NSView: the delegate's type rules out the final classes.
               let control = editor.delegate as? NSView, control is TokenInput || control is EditableLabel {
                editor.doCommand(by: word == "return" ? #selector(NSResponder.insertNewline(_:)) : #selector(NSResponder.cancelOperation(_:)))
                RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.02))
                return
            }
            // Return at the list, outline or tiles of the last row click (MC-S19, MC-S22), and Right
            // and Left at an outline (MC-S21): the table's key, after the shortcuts, while no text
            // has the focus.
            let tableKey = word == "return" || ((word == "right" || word == "left") && lastTable is OutlineTable)
            if tableKey, let table = lastTable, table.window != nil, !(host.window.firstResponder is NSText) {
                if !host.hearKey(word, isRepeat: false), let event = StepRun.keyEvent(word, windowNumber: host.window.windowNumber) {
                    table.keyDown(with: event)
                }
                RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.02))
                return
            }
            try pressKey(word)
            return
        case "ime":
            // `ime preedit "TEXT" [CURSOR]`, `ime commit "TEXT"`, `ime clear-commit "TEXT"`
            // (MC-S9): the calls of an input method (NSTextInputClient) on the editor of the
            // focused field, then a pass of the run loop, in which a cancel ends
            // (TextEditing.swift). CURSOR counts the bytes of TEXT (UTF-8), as on every runner.
            guard rest.count >= 2, StepRun.isQuoted(rest[1]) else { throw Stop.bad }
            guard let editor = host.window.firstResponder as? NSTextView, editor.isEditable else {
                throw fail("no text field or text area has the focus")
            }
            probe.reset()
            let text = StepRun.unquoted(rest[1])
            let atMarks = NSRange(location: NSNotFound, length: 0)
            switch (rest[0], rest.count) {
            case ("preedit", 2), ("preedit", 3):
                let bytes = Array(text.utf8)
                let cursor = rest.count == 3 ? Int(try num(rest[2])) : bytes.count
                guard cursor <= bytes.count, let head = String(bytes: bytes[..<cursor], encoding: .utf8) else {
                    throw fail("the cursor \(cursor) is not between two characters of the preedit")
                }
                // A composition begins at the caret (the end of a selection), as on the Linux
                // test host, which has no selection.
                let replacing = editor.hasMarkedText() ? atMarks : NSRange(location: NSMaxRange(editor.selectedRange()), length: 0)
                editor.setMarkedText(text, selectedRange: NSRange(location: head.utf16.count, length: 0), replacementRange: replacing)
                if text.isEmpty { editor.unmarkText() }
                // A direct call of setMarkedText tells no delegate; the key path of an input
                // method does.
                editor.didChangeText()
            case ("commit", 2):
                // With no preedit, the text goes in at the caret, as a preedit does.
                let at = editor.hasMarkedText() ? atMarks : NSRange(location: NSMaxRange(editor.selectedRange()), length: 0)
                editor.insertText(text, replacementRange: at)
            case ("clear-commit", 2):
                editor.setMarkedText("", selectedRange: NSRange(location: 0, length: 0), replacementRange: atMarks)
                editor.didChangeText()
                editor.insertText(text, replacementRange: atMarks)
            default:
                throw Stop.bad
            }
            RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.02))
            return
        case "expect-appkit":
            // `expect-appkit COUNTER MIN MAX` (step M17): the AppKit work since the last action,
            // and its engine, apply and layout time on stderr (reported, not judged).
            guard rest.count == 3 else { throw Stop.bad }
            let counter = rest[0]
            let got: Int
            switch counter {
            case "ops": got = writes()
            case "handler": got = probe.counts[UInt32(BOINK_OP_HANDLER)] ?? 0
            default:
                guard StepRun.appkitCounters.contains(counter) else { throw Stop.bad }
                got = probe.appkit[counter] ?? 0
            }
            func ms(_ s: Double) -> String { String(format: "%.2f", s * 1000) }
            // The engine time leaves out the convention check, which is printed after it.
            fputs("boink-macos: appkit \(counter) \(got) | engine \(ms(probe.engine - probe.check)) ms check \(ms(probe.check)) ms apply \(ms(probe.apply)) ms layout \(ms(probe.layout)) ms\n", __stderrp)
            if Probe.splitting {
                let names: [(UInt32, String)] = [
                    (UInt32(BOINK_OP_TEMPLATE), "TEMPLATE"), (UInt32(BOINK_OP_CLONE), "CLONE"), (UInt32(BOINK_OP_TEXT), "TEXT"),
                    (UInt32(BOINK_OP_ATTR), "ATTR"), (UInt32(BOINK_OP_PROP), "PROP"), (UInt32(BOINK_OP_BOOL), "BOOL"),
                    (UInt32(BOINK_OP_MOVE), "MOVE"), (UInt32(BOINK_OP_REMOVE), "REMOVE"), (UInt32.max, "finish"),
                ]
                let known = Set(names.map(\.0))
                let other = probe.split.filter { !known.contains($0.key) }.values.reduce(0, +)
                let parts = names.map { "\($0.1) \(ms(probe.split[$0.0] ?? 0))" } + ["other \(ms(other))"]
                fputs("boink-macos: split \(counter) | \(parts.joined(separator: " ")) ms\n", __stderrp)
            }
            let fewest = Int(try num(rest[1]))
            let most = Int(try num(rest[2]))
            if got < fewest || got > most { throw fail("\(counter): got \(got)") }
            return
        case "expect-document-title":
            // The main window's title: its `title`, else the text of the last mounted
            // `<boink:title>`, "" with none.
            guard rest.count == 1, StepRun.isQuoted(rest[0]) else { throw Stop.bad }
            let got = host.main.node?.attrs["title"] ?? host.titles.last { $0.alive }?.text ?? ""
            if got != StepRun.unquoted(rest[0]) { throw fail("the title is \"\(got)\"") }
            return
        case "expect-calls", "expect-writes", "expect-blocks", "expect-subs":
            guard rest.count == 1 else { throw Stop.bad }
            let want = try num(rest[0])
            switch verb {
            case "expect-calls": try expectNum("calls", Int(probe.calls), want)
            case "expect-writes": try expectNum("writes", writes(), want)
            case "expect-blocks": try expectNum("blocks", Int(boink_engine_live_blocks()), want)
            default: try expectNum("subs", clock.subs, want)
            }
            return
        default:
            break
        }
        let (l, used) = try specLoc(rest)
        let args = Array(rest[used...])
        if try lostTextStep(verb, l, args) { return }
        // Checks that need no single element.
        if verb == "expect-absent" {
            guard args.isEmpty else { throw Stop.bad }
            let n = try specCount(l)
            if n != 0 { throw fail("\(n) found") }
            return
        }
        if verb == "expect-count" {
            guard args.count == 1 else { throw Stop.bad }
            try expectNum("count", try specCount(l), try num(args[0]))
            return
        }
        let n = try specOne(l)
        switch verb {
        case "expect-visible":
            guard args.isEmpty else { throw Stop.bad }
            return
        case "expect-text":
            guard args.count == 1 else { throw Stop.bad }
            try expectStr(text(n), try text1(args, 0))
            return
        case "expect-value":
            guard args.count == 1 else { throw Stop.bad }
            // AppKit gives VoiceOver no value of a secure field.
            if n.control is NSSecureTextField { throw fail("a secure field has no value to read") }
            if StepRun.axValueTags.contains(StepRun.tag(n)) {
                guard let e = axElement(n) else { throw fail("\(StepRun.tag(n)) has no accessibility element") }
                try expectStr(axValue(e), try text1(args, 0))
                return
            }
            if let tokens = n.view as? TokenInput {
                try expectStr(tokens.tokens.joined(separator: ", "), try text1(args, 0))
                return
            }
            if let draft = (n.view as? EditableLabel)?.draft {
                try expectStr(draft, try text1(args, 0))
                return
            }
            try expectStr(n.attrs["value"] ?? text(n), try text1(args, 0))
            return
        case "expect-attr":
            guard args.count == 2 else { throw Stop.bad }
            let name = try text1(args, 0)
            guard let got = n.attrs[name] else { throw fail("no attribute \"\(name)\"") }
            try expectStr(got, try text1(args, 1))
            return
        case "expect-rect":
            // X Y W H of the element's view in the window's content, from its top left, in points.
            guard args.count == 4 else { throw Stop.bad }
            let want = args.compactMap { Double($0) }
            guard want.count == 4 else { throw Stop.bad }
            guard let view = n.view, let content = view.window?.contentView else { throw fail("\(StepRun.tag(n)) is not on screen") }
            let frame = view.convert(view.bounds, to: content)
            let top = content.isFlipped ? Double(frame.origin.y) : Double(content.bounds.size.height - frame.origin.y - frame.size.height)
            let got = [Double(frame.origin.x), top, Double(frame.size.width), Double(frame.size.height)]
            if zip(got, want).contains(where: { abs($0 - $1) > 0.5 }) {
                throw fail("the rect is \(got.map { Host.decimal($0) }.joined(separator: " "))")
            }
            return
        case "expect-no-attr":
            guard args.count == 1 else { throw Stop.bad }
            let name = try text1(args, 0)
            if let v = n.attrs[name] { throw fail("attribute \"\(name)\" is \"\(v)\"") }
            return
        case "expect-rows":
            // The table's rows (C3): the whole list, mounted or not.
            guard args.count == 1 else { throw Stop.bad }
            guard let box = n.view as? ListBox else { throw fail("not a list") }
            fputs(box.countsLine(n), __stderrp)
            try expectNum("rows", box.table.numberOfRows, try num(args[0]))
            return
        case "expect-views":
            // The cell views the table holds (C2): only the rows in sight have one.
            guard args.count == 2 else { throw Stop.bad }
            guard let box = n.view as? ListBox else { throw fail("not a list") }
            let got = box.viewCount
            fputs(box.countsLine(n), __stderrp)
            let fewest = Int(try num(args[0]))
            let most = Int(try num(args[1]))
            if got < fewest || got > most { throw fail("views: got \(got)") }
            return
        case "expect-anim":
            guard args.count == 1 else { throw Stop.bad }
            try expectAnim(n, try text1(args, 0))
            return
        case "expect-scene":
            // The surface's last frame in scene units (Drawing.swift `sceneText`).
            guard args.count == 1 else { throw Stop.bad }
            guard let surface = n.view as? DrawingSurface else { throw fail("\(StepRun.tag(n)) is not a surface") }
            fputs("boink-macos: surface \(surface.dumpHead)\n\(surface.sceneForms().joined(separator: "\n"))\n", __stderrp)
            try expectStr(surface.sceneText, try text1(args, 0))
            return
        case "expect-focused":
            guard args.isEmpty else { throw Stop.bad }
            fputs("boink-macos: first responder \(StepRun.className(host.window.firstResponder))\n", __stderrp)
            if !hasFocus(n) { throw fail("it does not have the focus") }
            return
        case "expect-checked", "expect-disabled":
            guard args.count == 1, args[0] == "true" || args[0] == "false" else { throw Stop.bad }
            let want = args[0] == "true"
            let tag = StepRun.tag(n)
            var got = verb == "expect-checked" ? checked(n) : n.attrs["enabled"] == "false"
            // A checkbox's, switch's or radio's AX value is 1 when it is on; a control's AXEnabled (not a text area's).
            if StepRun.axTags.contains(tag), verb == "expect-checked" ? StepRun.checkableTags.contains(tag) : tag != "text-area" {
                guard let e = axElement(n) else { throw fail("\(tag) has no accessibility element") }
                got = verb == "expect-checked" ? StepRun.axText(e.accessibilityValue()) == "1" : !e.isAccessibilityEnabled()
            }
            if got != want { throw fail("got \(got ? "true" : "false")") }
            return
        default:
            break
        }
        // Actions: one event at the element.
        probe.reset()
        if host.isBlocked(n) { throw fail("it waits behind a dialog or sheet") }
        switch verb {
        case "submit":
            guard args.isEmpty else { throw Stop.bad }
            try send(n, verb, "")
        case "click", "context-click":
            if verb == "click", let label = n.view as? EditableLabel {
                guard args.isEmpty else { throw Stop.bad }
                _ = label.begin()
                break
            }
            if verb == "click", Host.isColumn(n), n.parent?.view is ListBox || n.parent?.view is OutlineBox {
                // A click on a column's header (MC-S18): the table's sort changes as AppKit
                // changes it, and the list or outline hears `sort`.
                guard args.isEmpty else { throw Stop.bad }
                (n.parent?.view as? ListBox)?.pressColumn(n)
                (n.parent?.view as? OutlineBox)?.pressColumn(n)
                break
            }
            if verb == "click", n.name == Host.elementName("row"), let box = n.parent?.view as? TilesBox {
                // A click on a tile (MC-S22) selects it as on a table row.
                let (i, _, _) = try pointerOptions(args, at: n)
                guard i.mods & ~3 == 0 else { throw Stop.bad }
                box.select(n, extend: i.mods & 2 != 0, toggle: i.mods & 1 != 0)
                lastTable = box.collection
                break
            }
            if verb == "click", n.name == Host.elementName("row"), n.parent?.view is ListBox || n.parent?.view is OutlineBox {
                // A click on a table row selects it, as the user does: the table's selection;
                // `:mods "Shift"` extends it from the last click, `:mods "Primary"` toggles the row.
                let (i, _, _) = try pointerOptions(args, at: n)
                guard i.mods & ~3 == 0 else { throw Stop.bad }
                if let box = n.parent?.view as? ListBox {
                    box.select(n, extend: i.mods & 2 != 0, toggle: i.mods & 1 != 0)
                    lastTable = box.table
                } else if let box = n.parent?.view as? OutlineBox {
                    box.select(n, extend: i.mods & 2 != 0, toggle: i.mods & 1 != 0)
                    lastTable = box.table
                }
                break
            }
            // Any other element gets the pointer's click (EV7): the pointer moves onto it, goes down and up.
            let (parsed, _, pressure) = try pointerOptions(args, at: n)
            var i = parsed
            if verb == "context-click" { i.button = 3 }
            let path = host.nodePath(of: n)
            pointerHover(i, path)
            var down = i
            down.pressure = pressure ?? 0.5
            var count = host.pointerDown(down, path: path).count
            var up = i
            up.pressure = pressure ?? 0
            count += host.pointerUp(up, path: path, spec: true)
            if count == 0 { throw fail("no click handler on \(StepRun.tag(n))") }
        case "pointer-down", "pointer-up", "pointer-cancel":
            let (parsed, _, pressure) = try pointerOptions(args, at: n)
            var i = parsed
            let path = host.nodePath(of: n)
            switch verb {
            case "pointer-down":
                i.pressure = pressure ?? 0.5
                host.pointerDown(i, path: path)
            case "pointer-up":
                i.pressure = pressure ?? 0
                host.pointerUp(i, path: path, spec: true)
            default:
                host.pointerCancel(i, path: path)
            }
        case "wheel":
            guard let first = args.first, let dy = Int(first) else { throw Stop.bad }
            let (i, zoom, _) = try pointerOptions(Array(args.dropFirst()), at: n)
            host.wheel(path: host.nodePath(of: n), x: i.x, y: i.y, dx: 0, dy: Double(dy), zoom: zoom || i.mods & 8 != 0, mods: i.mods)
        case "scroll":
            // The list scrolled so row FIRST is the first in sight; the list then reports
            // the rows it sees (A5; a lazy list asks the engine for them). COUNT is the Linux
            // test host's, which has no table: the places it mounts.
            guard args.count == 2, let first = Int(args[0]), Int(args[1]) != nil else { throw Stop.bad }
            if let tiles = n.view as? TilesBox {
                // Tiles (MC-S22): the line of place FIRST at the top.
                host.window.display()
                tiles.scroll(toPlace: first)
                settleLists()
                break
            }
            guard let box = n.view as? ListBox else { throw fail("not a list") }
            host.window.display()
            box.scroll(toRow: first)
            settleLists()
        case "pointer-move":
            // The pointer is at the element: the hover chain changes (Hover.swift `hover`),
            // without the window server, as upstream's `hover` step does, then its `pointermove`
            // (a samples reader's held moves go out at once).
            let (parsed, _, pressure) = try pointerOptions(args, at: n)
            var i = parsed
            i.button = 0
            let pressing = host.pointers.held[i.id].map { $0.bits != 0 } ?? false
            i.pressure = pressure ?? (pressing ? 0.5 : 0)
            host.pointerMoved(i, path: host.nodePath(of: n))
            host.flushMoves()
        case "focus":
            // The element becomes the window's first responder; one that takes no focus keeps
            // it where it was (the Linux host's `takesFocus`).
            guard args.isEmpty else { throw Stop.bad }
            guard let view = focusView(n), !hasFocus(n) else { return }
            if !(view.window ?? host.window).makeFirstResponder(view) { throw fail("\(StepRun.tag(n)) does not take the focus") }
            settleFocus()
        case "blur":
            // The element leaves the focus to the window when it has it.
            guard args.isEmpty else { throw Stop.bad }
            guard hasFocus(n) else { return }
            _ = (n.control?.window ?? host.window).makeFirstResponder(nil)
            settleFocus()
        case "fill":
            guard args.count == 1 else { throw Stop.bad }
            if let tokens = n.view as? TokenInput {
                // The words between commas are the field's tokens.
                let list = try text1(args, 0).split(separator: ",").map { TokenInput.clean($0) }.filter { !$0.isEmpty }
                tokens.objectValue = list.map { TokenText($0) }
                host.tellTokens(tokens, of: n)
                break
            }
            if let label = n.view as? EditableLabel {
                // The text is the draft of the label's edit, which a commit sends.
                guard label.begin(), let editor = label.currentEditor() as? NSTextView else { break }
                editor.insertText(try text1(args, 0), replacementRange: NSRange(location: 0, length: editor.string.utf16.count))
                break
            }
            // A picker tells of a new value with `change`.
            try send(n, StepRun.pickerTags.contains(StepRun.tag(n)) ? "change" : "input", try text1(args, 0))
        case "select-option":
            guard args.count == 1 else { throw Stop.bad }
            // A combo box's pick is its text too (Fields.swift `comboBoxSelectionDidChange`).
            if n.name == Host.elementName("combo-box"), n.listeners["input"] != nil { try send(n, "input", try text1(args, 0)) }
            if n.name != Host.elementName("combo-box") || n.listeners["change"] != nil { try send(n, "change", try text1(args, 0)) }
        case "slide":
            // The NSSlider takes the value inside its range; its value goes to `input`, as a
            // drag does.
            guard args.count == 1, var v = Double(args[0]) else { throw Stop.bad }
            if let slider = n.view as? NSSlider {
                slider.doubleValue = v
                v = host.onScale(slider.doubleValue, slider, n)
            }
            try send(n, "input", String(Int(v.rounded())))
        case "dblclick":
            // A double click on a table row (MC-S19): the click selects it, the table's
            // `doubleAction` activates it.
            guard args.isEmpty else { throw Stop.bad }
            guard n.name == Host.elementName("row") else { throw fail("the macOS runner double clicks a list row only, not \(StepRun.tag(n))") }
            if let box = n.parent?.view as? TilesBox, let at = box.index(of: n) {
                // A tile (MC-S22): the collection's double click.
                box.select(place: at)
                lastTable = box.collection
                RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.02))
                if !box.activate(places: [at]) { throw fail("no activate handler on the row") }
                break
            }
            if let box = n.parent?.view as? OutlineBox, let at = box.index(of: n) {
                box.select(row: at)
                lastTable = box.table
                RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.02))
                if !box.activate(rows: IndexSet(integer: at)) { throw fail("no activate handler on the row") }
                break
            }
            guard let box = n.parent?.view as? ListBox, let at = box.index(of: n) else {
                throw fail("the macOS runner double clicks a list row only, not \(StepRun.tag(n))")
            }
            box.select(row: at)
            lastTable = box.table
            RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.02))
            if !box.activate(rows: IndexSet(integer: at)) { throw fail("no activate handler on the row") }
        case "check", "uncheck":
            guard args.isEmpty else { throw Stop.bad }
            let want = verb == "check"
            if checked(n) != want { try send(n, "change", want ? "true" : "false") }
        case "files", "drop":
            try pick(n, dropped: verb == "drop", args)
        default:
            throw Stop.bad
        }
    }

    /// `host "select" "#ID" A B`: the user selects the scalars A to B of the field `id`;
    /// `host "expect" "selection" "#ID" A B` reads the field's selection. False for another
    /// host line. The linux_host.zig `selectionStep` twin.
    func selectionStep(_ words: [String]) throws -> Bool {
        let expects = words.count == 5 && words[0] == "expect" && words[1] == "selection"
        guard expects || (words.count == 4 && words[0] == "select") else { return false }
        let rest = words.dropFirst(expects ? 2 : 1)
        let locator = rest[rest.startIndex]
        guard let a = UInt64(rest[rest.startIndex + 1]), let b = UInt64(rest[rest.startIndex + 2]) else { throw Stop.bad }
        let n = try specOne(SpecLoc(by: .css, name: "css", arg: locator, nth: nil))
        guard let view = focusView(n) else { throw fail("\(StepRun.tag(n)) is no text field or text area") }
        if !hasFocus(n), !(view.window ?? host.window).makeFirstResponder(view) { throw fail("\(StepRun.tag(n)) does not take the focus") }
        settleFocus()
        guard let editor = host.textEditor(of: n) else { throw fail("\(StepRun.tag(n)) has no editor") }
        let wanted = ScalarSelection(a, b)
        if expects {
            let got = ScalarSelection(range: editor.selectedRange(), in: editor.string)
            if got != wanted { throw fail("selection: got \(got.start) \(got.end)") }
            return true
        }
        probe.reset()
        editor.setSelectedRange(wanted.range(in: editor.string))
        RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.02))
        return true
    }

    /// `host "select-rows" "#ID" PLACE...` (MC-S19): the user selects the rows at the places of
    /// the list `id`, places of a lazy list that are not mounted too, as Command-A or a Shift
    /// click past the mounted rows does. False for another host line. The linux_host.zig
    /// `selectRowsStep` twin.
    func selectRowsStep(_ words: [String]) throws -> Bool {
        guard words.count >= 2, words[0] == "select-rows" else { return false }
        let places = try words.dropFirst(2).map { word -> Int in
            guard let place = Int(word), place >= 0 else { throw Stop.bad }
            return place
        }
        let n = try specOne(SpecLoc(by: .css, name: "css", arg: words[1], nth: nil))
        if places.count > 1, n.attrs["selection"] != "multiple" { throw fail("the list takes one selected row (selection is not multiple)") }
        if let box = n.view as? TilesBox {
            // Tiles (MC-S22): a place of a lazy each that is not mounted too.
            if let last = places.max(), last >= box.total { throw fail("the list has no place \(last)") }
            probe.reset()
            box.select(places: places)
            lastTable = box.collection
            RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.02))
            return true
        }
        if let box = n.view as? OutlineBox {
            // An outline (MC-S21): its places are the rows it shows.
            if let last = places.max(), last >= box.rows.count { throw fail("the list has no place \(last)") }
            probe.reset()
            box.select(places: places)
            lastTable = box.table
            RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.02))
            return true
        }
        guard let box = n.view as? ListBox else { throw fail("\(StepRun.tag(n)) is not a list") }
        if let last = places.max(), box.row(ofPlace: last) >= box.table.numberOfRows {
            throw fail("the list has no place \(last)")
        }
        probe.reset()
        box.select(places: places)
        lastTable = box.table
        RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.02))
        return true
    }

    /// `host "drag-row" "#ID" PLACE GAP` (MC-S20): the user drags the row at `PLACE` of the list
    /// `id` and drops it before the row at `GAP`, through the calls AppKit makes of the table's
    /// data source. The press selects the row unless it is selected, and the drag takes all
    /// selected rows. False for another host line. The linux_host.zig `dragRowStep` twin.
    func dragRowStep(_ words: [String]) throws -> Bool {
        guard words.count == 4, words[0] == "drag-row" else { return false }
        guard let place = Int(words[2]), let gap = Int(words[3]), place >= 0, gap >= 0 else { throw Stop.bad }
        let n = try specOne(SpecLoc(by: .css, name: "css", arg: words[1], nth: nil))
        guard let box = n.view as? ListBox else { throw fail("\(StepRun.tag(n)) is not a list") }
        guard box.reorders else { throw fail("the list has no reorder") }
        let row = box.row(ofPlace: place), gapRow = box.row(ofPlace: gap)
        if gapRow > box.table.numberOfRows { throw fail("the list has no place \(gap)") }
        if row >= box.table.numberOfRows || box.node(at: row) == nil { throw fail("the list has no mounted row at place \(place)") }
        probe.reset()
        lastTable = box.table
        if !box.table.isRowSelected(row) { box.select(row: row) }
        let rows = box.table.isRowSelected(row) ? box.table.selectedRowIndexes : IndexSet(integer: row)
        for dragged in rows where box.tableView(box.table, pasteboardWriterForRow: dragged) == nil {
            throw fail("the row at table row \(dragged) cannot be dragged")
        }
        box.dragBegan(rows)
        let info = DragInfo(from: box.table)
        if box.tableView(box.table, validateDrop: info, proposedRow: gapRow, proposedDropOperation: .above) != .move {
            throw fail("the list refused the rows")
        }
        if !box.tableView(box.table, acceptDrop: info, row: gapRow, dropOperation: .above) { throw fail("the list did not take the rows") }
        box.dragged = []
        RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.02))
        return true
    }

    /// `files LOC NAME...` (a file button) and `drop LOC NAME...` (a drop zone): the setup's
    /// files get handles in the engine (past 64 live they are refused) and the element gets its
    /// `files` event, as Files.swift `deliverFiles` gives it. On a button with `folder` the NAME
    /// is a setup folder. The linux_host.zig `pick` twin.
    func pick(_ n: Node, dropped: Bool, _ names: [String]) throws {
        guard !names.isEmpty else { throw Stop.bad }
        let want = dropped ? "drop-zone" : "file-button"
        guard n.name == Host.elementName(want) else { throw fail("\(dropped ? "drop" : "files") needs a \(want), got \(StepRun.tag(n))") }
        var lines: [String?] = []
        for w in names {
            guard StepRun.isQuoted(w) else { throw Stop.bad }
            let name = StepRun.unquoted(w)
            let folder = n.attrs["folder"] == "true"
            guard let f = folder ? (name: name, mime: "inode/directory", text: "") : setupFiles.first(where: { $0.name == name })
            else { throw fail("no file \"\(name)\" in the setup") }
            lines.append(StepRun.addSetupFile(f.name, f.mime, f.text))
        }
        try send(n, "files", pickedPayload(lines))
    }

    /// A string the engine lends (`boink_engine_test_storage_get`, `_saved`), or nil.
    static func engineText(_ key: String, _ call: (UnsafePointer<UInt8>?, Int, UnsafeMutablePointer<Int>) -> UnsafePointer<UInt8>?) -> String? {
        let k = Array(key.utf8)
        var len = 0
        let p = k.withUnsafeBufferPointer { call($0.baseAddress, $0.count, &len) }
        guard let p else { return nil }
        return String(decoding: UnsafeBufferPointer(start: p, count: len), as: UTF8.self)
    }

    /// The wire word of a spec chord (`Control+Alt+Shift+Meta+KEY`, the canonical key syntax of
    /// packages/spec): the modifiers `ctrl`, `option`, `shift`, `cmd`, then the key of `Mac.Key`
    /// (docs/BOINK_SCHEMA.md 21.2). Nil: not a key of `Mac.Key`.
    static func chordWord(_ chord: String) -> String? {
        var rest = Substring(chord)
        var held: Set<String> = []
        // `Primary+` is the platform's shortcut key (row KE0): Command, as `Meta+`.
        let prefixes = [("Control+", "ctrl"), ("Alt+", "option"), ("Shift+", "shift"), ("Meta+", "cmd"), ("Primary+", "cmd")]
        scan: while true {
            for (prefix, word) in prefixes where rest.hasPrefix(prefix) && rest.count > prefix.count {
                held.insert(word)
                rest = rest.dropFirst(prefix.count)
                continue scan
            }
            break
        }
        let names: [String: String] = [
            "Enter": "return", "Escape": "escape", " ": "space", "Tab": "tab", "Backspace": "delete",
            "Delete": "forward-delete", "Home": "home", "End": "end", "PageUp": "page-up",
            "PageDown": "page-down", "ArrowUp": "up", "ArrowDown": "down", "ArrowLeft": "left",
            "ArrowRight": "right", "-": "minus", "=": "equal", ",": "comma", ".": "period", "/": "slash",
        ]
        var key: String
        if let named = names[String(rest)] {
            key = named
        } else if rest.count == 1, rest.unicodeScalars.allSatisfy({ $0.isASCII && CharacterSet.alphanumerics.contains($0) }) {
            key = rest.lowercased()
        } else if rest.count >= 2, rest.count <= 3, rest.hasPrefix("F"), let k = Int(rest.dropFirst()), k >= 1, k <= 12 {
            key = "f\(k)"
        } else {
            return nil
        }
        for (_, word) in prefixes.reversed() where held.contains(word) { key = word + "+" + key }
        return key
    }

    /// The key down of a word (`cmd+n`): modifiers, a key code for the keys with no
    /// character, a character for the others.
    static func keyEvent(_ word: String, windowNumber: Int) -> NSEvent? {
        var flags: NSEvent.ModifierFlags = []
        var key = Substring(word)
        while let plus = key.firstIndex(of: "+") {
            switch key[..<plus] {
            case "ctrl": flags.insert(.control)
            case "option": flags.insert(.option)
            case "shift": flags.insert(.shift)
            case "cmd": flags.insert(.command)
            default: return nil
            }
            key = key[key.index(after: plus)...]
        }
        var code: UInt16 = 0
        var chars = String(key)
        if let named = Host.namedKeys.first(where: { $0.value == chars }) {
            code = named.key
        } else if let punctuation = Host.punctuationKeys.first(where: { $0.value == chars }) {
            chars = punctuation.key
        }
        return NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: windowNumber, context: nil, characters: chars, charactersIgnoringModifiers: chars,
            isARepeat: false, keyCode: code)
    }

    /// The pointer options after the locator of a pointer step (`Step.Ptr`): `:button`, `:mods`, `:kind`
    /// (mouse or pen), `:pressure`, `:id`, `:clicks` and `:zoom`. The point is the centre of the element's
    /// box, the time now; the button is the primary one. The linux_host.zig `parsePtr` twin.
    func pointerOptions(_ args: [String], at n: Node) throws -> (PointerInput, Bool, Double?) {
        var i = PointerInput()
        i.button = 1
        var zoom = false
        var pressure: Double?
        var id = 0
        var k = 0
        while k < args.count {
            let key = args[k]
            k += 1
            if key == ":zoom" {
                zoom = true
                continue
            }
            guard k < args.count else { throw Stop.bad }
            let v = args[k]
            k += 1
            switch key {
            case ":button":
                guard let b = ["primary", "middle", "secondary", "back", "forward"].firstIndex(of: v) else { throw Stop.bad }
                i.button = b + 1
            case ":mods":
                guard StepRun.isQuoted(v) else { throw Stop.bad }
                for m in StepRun.unquoted(v).split(separator: "+") {
                    switch m {
                    case "Primary", "Meta": i.mods |= 1
                    case "Shift": i.mods |= 2
                    case "Alt": i.mods |= 4
                    case "Control": i.mods |= 8
                    default: throw Stop.bad
                    }
                }
            case ":kind":
                switch v {
                case "mouse": i.kind = 0
                case "pen": i.kind = 1
                default: throw Stop.bad
                }
            case ":pressure":
                guard let p = Double(v) else { throw Stop.bad }
                pressure = p
            case ":id":
                guard let x = Int(v) else { throw Stop.bad }
                id = x
            case ":clicks":
                guard let x = Int(v) else { throw Stop.bad }
                i.clicks = x
            default:
                throw Stop.bad
            }
        }
        i.id = id != 0 ? id : (i.kind == 1 ? 2 : 1)
        let b = host.box(of: n)
        i.x = Double(b.midX)
        i.y = Double(b.midY)
        i.time = Bench.now()
        return (i, zoom, pressure)
    }

    /// The pointer moves onto the element's path: the hover chain, unless the pointer is captured or locked.
    func pointerHover(_ i: PointerInput, _ path: [Node]) {
        if host.pointers.held[i.id]?.capture == nil, host.pointers.lock == nil { host.hover(host.hoverChain(path), time: i.time) }
    }

    /// A key down of `word` through the application's event path, so the key monitor of
    /// Shortcuts.swift sees it first (no real keyboard; the window is not made key).
    func pressKey(_ word: String) throws {
        guard let event = StepRun.keyEvent(word, windowNumber: host.window.windowNumber) else {
            throw fail("no key event for \(word)")
        }
        let seen = host.keysHeard
        let chosen = Menus.chosen
        NSApp.sendEvent(event)
        if host.keysHeard == seen {
            fputs("boink-macos: the key monitor did not see \(word): the matcher gets it directly\n", __stderrp)
            _ = host.hear(event)
        }
        // The window of a driven run is not key, so AppKit may give the key to no menu: the
        // bar gets it here, when no `shortcut` took it and no item of the app ran.
        if Menus.barHasKeys && !host.keyTaken && Menus.chosen == chosen,
            let menuEvent = StepRun.menuKeyEvent(word, windowNumber: host.window.windowNumber) {
            var took = NSApp.mainMenu?.performKeyEquivalent(with: menuEvent) == true
            // AppKit matches the DEL of a real Delete key to an equivalent of backspace; for a
            // made event it may not.
            if !took, menuEvent.charactersIgnoringModifiers == "\u{7f}", let other = StepRun.backspaceEvent(menuEvent) {
                fputs("boink-macos: press \(word): no item took DEL, sending backspace\n", __stderrp)
                took = NSApp.mainMenu?.performKeyEquivalent(with: other) == true
            }
            if !took { fputs("boink-macos: press \(word): no item of the menu bar took it\n", __stderrp) }
        }
    }

    /// The view that takes the keyboard focus for node `n`: an enabled, editable text field, or
    /// a text area's text view (the views of the key view loop without Full Keyboard Access);
    /// nil for any other element.
    func focusView(_ n: Node) -> NSView? {
        if Host.textFieldNames.contains(n.name ?? ""), let field = n.control as? NSTextField, field.isEditable, field.isEnabled {
            return field
        }
        if n.name == Host.elementName("text-area"), let text = (n.view as? NSScrollView)?.documentView as? NSTextView, text.isEditable {
            return text
        }
        return nil
    }

    /// Node `n` has the focus: the window's first responder is its text area's text view, or
    /// the field editor of its text field (mapped back to the field by its delegate).
    func hasFocus(_ n: Node) -> Bool {
        var responder: NSResponder? = (n.control?.window ?? n.view?.window ?? host.window).firstResponder
        if let editor = responder as? NSTextView, editor.isFieldEditor, let field = editor.delegate as? NSTextField {
            responder = field
        }
        guard let responder else { return false }
        if n.name == Host.elementName("text-area") {
            return responder === (n.view as? NSScrollView)?.documentView
        }
        return responder === n.control
    }

    /// A pass of the run loop, so the lists' first-responder observation (Lists.swift
    /// `focusMoved`, queued on the main queue) sends `focusin` and `focusout` within the step,
    /// then the lists report the rows in sight.
    func settleFocus() {
        RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.02))
        settleLists()
    }

    /// Let each windowed list report the rows in sight, as it does once the run loop is idle
    /// (`ListBox.queueReport`), until the engine has them: a report draws the rows it names.
    func settleLists() {
        for _ in 0..<4 {
            var lists: [ListBox] = []
            var tiles: [TilesBox] = []
            host.root.walk { n in
                if let box = n.view as? ListBox, box.windowed { lists.append(box) }
                if let box = n.view as? TilesBox, box.windowed { tiles.append(box) }
            }
            host.window.display()
            var sent = false
            for box in lists where box.report() { sent = true }
            for box in tiles where box.report() { sent = true }
            if !sent { return }
        }
    }

    /// The fields of node `n`'s layer now, from `presentation()` (the own state when it has
    /// no layer): `opacity`, `dx`, `dy` (the translation), `sx`, `sy`, `rotate`; a FLIP's
    /// translation is `mx`, `my` (multiples of its delta; nil on an axis with no delta).
    ///
    /// The signed geometry on screen (M16), which a ratio or a magnitude cannot see:
    /// - `m12`, `m21`: the off-diagonal terms of the layer's transform, read as CSS reads
    ///   `matrix(a b c d e f)` in a plane with y down. `rotate(90)` is clockwise on screen
    ///   (`m12=1 m21=-1`, as `rotate(90deg)` in CSS), the same turn as `fly`'s positive `dy`
    ///   going down. `CATransform3DMakeRotation(+a, 0, 0, 1)` turns x toward the layer space's
    ///   +y: clockwise on screen when the superview is flipped (y down), counterclockwise when
    ///   it is not (the Mac run: it is not, so Anim.swift negates the angle and `dy`). The transform is in the superlayer's space, which AppKit gives the
    ///   superview's `isFlipped` (the `geometryFlipped` of its layer), so the terms are
    ///   multiplied by `screenDown` (1 for a flipped superview, -1 else).
    /// - `fx`, `fy`: a FLIP's offset on screen (y down) in multiples of its delta's length per
    ///   axis (`abs`). The delta is the old place less the new one in the superview's
    ///   coordinates, and the offset plays from the old place: a row that moved down starts
    ///   above its new place (`fy=-1`), one that moved up starts below it (`fy=1`).
    func animFields(_ n: Node) throws -> [String: Double?] {
        var f: [String: Double?] = ["opacity": 1, "dx": 0, "dy": 0, "mx": 0, "my": 0, "sx": 1, "sy": 1, "rotate": 0, "m12": 0, "m21": 0, "fx": 0, "fy": 0]
        guard let layer = n.view?.layer else { return f }
        CATransaction.flush()
        let play = host.anim.play(of: n)
        guard let p = layer.presentation() else {
            if play != nil { throw fail("node \(n.id ?? noHandle) plays but its layer has no presentation()") }
            return f
        }
        let t = p.transform
        let tx = Double(t.m41), ty = Double(t.m42)
        f["opacity"] = Double(p.opacity)
        f["sx"] = (Double(t.m11) * Double(t.m11) + Double(t.m12) * Double(t.m12)).squareRoot()
        f["sy"] = (Double(t.m21) * Double(t.m21) + Double(t.m22) * Double(t.m22)).squareRoot()
        let superview = n.view?.superview
        let screenDown: Double = (superview?.isFlipped ?? true) ? 1 : -1
        // The author's CSS angle: the layer's own angle is negated in a y-up space.
        f["rotate"] = screenDown * atan2(Double(t.m12), Double(t.m11)) * 180 / Double.pi
        f["m12"] = screenDown * Double(t.m12)
        f["m21"] = screenDown * Double(t.m21)
        if let d = play?.flip {
            f.updateValue(abs(d.x) >= 0.5 ? tx / abs(d.x) : nil, forKey: "fx")
            f.updateValue(abs(d.y) >= 0.5 ? screenDown * ty / abs(d.y) : nil, forKey: "fy")
            f["dx"] = 0
            f["dy"] = 0
            // `updateValue`: a nil value is kept (a subscript set of nil removes the key).
            f.updateValue(abs(d.x) >= 0.5 ? tx / d.x : nil, forKey: "mx")
            f.updateValue(abs(d.y) >= 0.5 ? ty / d.y : nil, forKey: "my")
        } else {
            f["dx"] = tx
            f["dy"] = screenDown * ty
        }
        fputs("boink-macos: anim node \(n.id ?? noHandle): opacity \(Double(p.opacity)) tx \(tx) ty \(ty) delta \(play?.flip.map { "\($0.x) \($0.y)" } ?? "none") progress \(play.map { host.anim.progress($0) } ?? -1) reduced \(host.anim.reduced) superview flipped \(superview?.isFlipped.description ?? "none") superlayer geometryFlipped \(layer.superlayer?.isGeometryFlipped.description ?? "none") m12 \(Double(t.m12)) m21 \(Double(t.m21))\n", __stderrp)
        return f
    }

    /// A value as `expect-anim` prints it: 2 decimals, no trailing zeros.
    static func fmt2(_ x: Double) -> String {
        var r = (x * 100).rounded() / 100
        if r == 0 { r = 0 }
        var s = String(format: "%.2f", r)
        while s.hasSuffix("0") { s.removeLast() }
        if s.hasSuffix(".") { s.removeLast() }
        return s
    }

    /// `expect-anim LOC "NAME=NUMBER ..."`: each named field equals the layer's to 2 decimals.
    func expectAnim(_ n: Node, _ want: String) throws {
        let have = try animFields(n)
        var ok = true
        var got: [String] = []
        for w in want.split(separator: " ") {
            let parts = w.split(separator: "=", omittingEmptySubsequences: false)
            guard parts.count == 2, let x = Double(parts[1]), let entry = have[String(parts[0])] else { throw Stop.bad }
            guard let v = entry else {
                ok = false
                got.append("\(parts[0])=none (no delta on that axis)")
                continue
            }
            if (v * 100).rounded() != (x * 100).rounded() { ok = false }
            got.append("\(parts[0])=\(StepRun.fmt2(v))")
        }
        if !ok { throw fail("got \(got.joined(separator: " "))") }
    }

    /// Run a spec: the verdict lines on stdout. Exit 0 passed, 1 a failed step, 2 a bad file.
    func spec(_ text: String) -> Int32 {
        out.spec = true
        var name = ""
        var flags = ""
        var route = ""
        var list: [(text: String, place: String, w: [String])] = []
        var lineNo = 0
        let ws = CharacterSet(charactersIn: " \t\r")
        for raw in text.split(separator: "\n", omittingEmptySubsequences: false) {
            lineNo += 1
            let line = raw.trimmingCharacters(in: ws)
            if line.isEmpty || line.hasPrefix("#") { continue }
            guard let (w, cut) = try? StepRun.wordsCut(line), !w.isEmpty else {
                fputs("bad line \(lineNo)\n", __stderrp)
                return 2
            }
            let bytes = Array(line.utf8)
            let head = String(decoding: bytes[0..<cut], as: UTF8.self).trimmingCharacters(in: ws)
            let place = cut < bytes.count ? String(decoding: bytes[(cut + 1)...], as: UTF8.self).trimmingCharacters(in: ws) : ""
            if w[0] == "test" {
                guard w.count == 2, StepRun.isQuoted(w[1]), name.isEmpty else {
                    fputs("bad spec near line \(lineNo)\n", __stderrp)
                    return 2
                }
                name = String(head.dropFirst("test ".count)).trimmingCharacters(in: ws)
                continue
            }
            if StepRun.setupVerbs.contains(w[0]) {
                if w[0] == "args", w.count == 2, StepRun.isQuoted(w[1]) { flags = StepRun.unquoted(w[1]) }
                // RT6: the start route is the flags' first line, then the entry index (App.swift `--route=`).
                if w[0] == "initial-location", w.count == 2, StepRun.isQuoted(w[1]) { route = StepRun.unquoted(w[1]) }
                if w[0] == "file", w.count == 4 {
                    setupFiles.append((StepRun.unquoted(w[1]), StepRun.unquoted(w[2]), StepRun.unquoted(w[3])))
                }
                if w[0] == "folder", !addFolder(Array(w.dropFirst())) {
                    fputs("bad spec near line \(lineNo)\n", __stderrp)
                    return 2
                }
                if w[0] == "local-storage" || w[0] == "session-storage", w.count == 3 {
                    // The spec's own store (Files.swift: a test build never reads the defaults).
                    let k = Array(StepRun.unquoted(w[1]).utf8), v = Array(StepRun.unquoted(w[2]).utf8)
                    let area: UInt32 = w[0] == "session-storage" ? 1 : 0
                    k.withUnsafeBufferPointer { kp in
                        v.withUnsafeBufferPointer { vp in boink_engine_storage_put(area, kp.baseAddress, kp.count, vp.baseAddress, vp.count) }
                    }
                }
                continue
            }
            if list.count >= StepRun.maxSteps {
                fputs("more than \(StepRun.maxSteps) steps\n", __stderrp)
                return 2
            }
            list.append((head, place, w))
        }
        guard !name.isEmpty, !list.isEmpty else {
            fputs("bad spec near line \(lineNo)\n", __stderrp)
            return 2
        }
        if !route.isEmpty { flags = "\(route)\n0\n" + flags }
        started = true
        // Requests wait in the engine's simulation for `run-effect`; none goes out (Http.swift).
        boink_engine_test_http_sim(1)
        // A save is recorded under its suggested name, with no save panel (store.zig).
        boink_engine_test_files_sim(1)
        // The stub captures nothing, so `audio.level` reads the engine's test value.
        SurfaceSources.shared.register(AudioLevelSource { [boink_engine_test_audio_level()] })
        specFlags = flags
        // The app ends when its last `<window>` goes (MS-W2): `expect-quit done`.
        host.takeAppEnd = { [weak self] in self?.appEnded() }
        host.start(flags: flags, check: true)
        out.line("test \(name)")
        var failed: Int?
        for (i, st) in list.enumerated() {
            let k = i + 1
            if failed != nil {
                out.line("skip \(k) \(st.text)")
                continue
            }
            do {
                try specStep(st.w)
                recordLostTexts()
                // One display pass, as the window server would give a shown window.
                host.window.display()
                settleLists()
                out.line("ok \(k) \(st.text)")
            } catch {
                failed = k
                let why = (error as? Stop) == .bad ? "the macOS runner does not read this step" : reason
                out.line("fail \(k) \(st.text) # \(st.place): \(why)")
            }
        }
        if let k = failed {
            out.line("failed at step \(k) of \(list.count)")
            return 1
        }
        out.line("passed \(list.count) of \(list.count)")
        return 0
    }
}

extension Host {
    /// The spec step `reload` (test only; decision O6: the app has no reload): the engine's
    /// teardown, the views of the old mount gone, then a start with the same flags. The store
    /// stays in the engine (store.zig).
    func reload(flags: String) {
        http.cancelAll()
        for timer in timers.values { timer.invalidate() }
        for source in sources.values { source.invalidate() }
        timers.removeAll()
        sources.removeAll()
        media.removeAll()
        clickSubs.removeAll()
        reopenSubs.removeAll()
        pasteSubs.removeAll()
        openSubs.removeAll()
        heldQuestions.removeAll()
        boink_engine_ops_clear()
        boink_engine_deinit()
        boink_engine_ops_clear()
        for child in root.children { forget(child) }
        root.removeAllChildren()
        nodes = [0: root]
        templates.removeAll()
        fresh.removeAll()
        dirty.removeAll()
        queued.removeAll()
        hovered.removeAll()
        dirtySurfaces.removeAll()
        anim = AnimPlayer(self)
        // The engine's teardown turned the HTTP simulation off.
        boink_engine_test_http_sim(1)
        start(flags: flags, check: true)
    }
}

/// What AppKit tells a table about a drag of its own rows (MC-S20). Upstream's `DragInfo`
/// (host/tests/RowDragTests.swift). The protocol gives it the main actor, as a preconcurrency
/// isolation, so the step runner can make it.
final class DragInfo: NSObject, NSDraggingInfo {
    private let source: NSView?

    init(from source: NSView?) { self.source = source }

    var draggingSource: Any? { source }
    var draggingPasteboard: NSPasteboard { NSPasteboard(name: .drag) }
    var draggingDestinationWindow: NSWindow? { source?.window }
    let draggingSourceOperationMask: NSDragOperation = .move
    var draggingLocation: NSPoint { .zero }
    var draggedImageLocation: NSPoint { .zero }
    let draggedImage: NSImage? = nil
    let draggingSequenceNumber = 1
    var draggingFormation = NSDraggingFormation.default
    var animatesToDestination = false
    var numberOfValidItemsForDrop = 1
    let springLoadingHighlight = NSSpringLoadingHighlight.none
    func slideDraggedImage(to point: NSPoint) {}
    func resetSpringLoading() {}
    func enumerateDraggingItems(options: NSDraggingItemEnumerationOptions, for view: NSView?, classes: [AnyClass],
                                searchOptions: [NSPasteboard.ReadingOptionKey: Any], using block: (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void) {}
}
