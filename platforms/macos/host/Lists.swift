// From roc-native-macos 1b4142f6f5ceea9915662bfb3568bdb12b0230c9, UPL 1.0 (see platforms/macos/LICENSE-UPL)
// `ui-list`: a view-based NSTableView whose rows are the element's element
// children, as the engine inserts, removes and moves them.

import AppKit

/// The table keeps its own row model (`rows`) in step with the node tree:
/// each child insert, remove or move the engine commands is one
/// `insertRows`, `removeRows` or `moveRow`, queued during the batch and
/// made at its end, each its own update. (Not one `beginUpdates` per
/// batch: with automatic row heights, the `endUpdates` of two new rows not
/// yet measured makes NSTableView cache one row's height inside the caching
/// of the other's, which it reports as a reentrant operation.) A batch that
/// changes more than `bulkLimit` rows (a mount, a new query, a `CLEAR`)
/// instead reloads the table once from the node tree.
/// A row's own view is its cell view; the table creates nothing. A row
/// from a row template has no views until the table first asks
/// for it (`Host.realize`), so a list of thousands of rows creates views
/// only for the rows scrolled into sight.
///
/// A windowed list (`Mac.each_window`, C3) has `list-gap` children among its rows: a
/// `list-gap` with `rows` = n stands for n table rows that are not mounted (it has no
/// view). The table's rows are the sum along the children: a gap adds its `rows`, a `row`
/// is the next index; so `numberOfRows` is the length of the whole list, and a row
/// outside the mounted ones is a placeholder until the engine mounts it. The list sends
/// `scroll` with "FIRST COUNT", the first row in sight and the rows in sight, once the
/// run loop is idle after the visible rows or the row count changed (A5). Each row sends
/// `focusin` and `focusout`, so the engine keeps the focused row mounted (the `pin` of
/// the schema's `window`).
final class ListBox: Box, NSTableViewDataSource, NSTableViewDelegate {
    static let bulkLimit = 64
    let table = NSTableView()
    unowned let host: Host
    /// The rows the list holds: every row, or a windowed list's window.
    private(set) var rows: [Node] = []
    private var cells: [ObjectIdentifier: (row: Node, cell: NSTableCellView)] = [:]

    /// Keep only the cells of rows `owner` still holds. A loop, not
    /// `cells.filter`: Swift 6.3 specializes Dictionary's rethrowing
    /// `filter` with typed-throws runtime calls.
    private func keepCells(of owner: Node) {
        var gone: [ObjectIdentifier] = []
        for (key, entry) in cells where entry.row.parent !== owner { gone.append(key) }
        for key in gone { cells.removeValue(forKey: key) }
    }
    private var bulk = false
    /// A row change of the batch, made at its end (`finish`).
    private enum Change {
        case insert(Node, Int)
        /// The row index, and whether the row fades out (an outro, Anim.swift).
        case remove(Int, Bool)
        case move(Int, Int)
    }
    /// Rows of a LEAVE record: their removal fades them out (step M16).
    private var fading = Set<ObjectIdentifier>()
    func fadeOut(_ n: Node) { fading.insert(ObjectIdentifier(n)) }
    private var queued: [Change] = []
    /// The rows after the batch's changes so far; nil before the first.
    private var next: [Node]?
    private var changes = 0
    /// Set while the host changes rows, so selection changes it causes are
    /// not reported as the user's.
    private var quiet = false

    // A windowed list (it has a `list-gap` child): its table rows, in runs.
    private(set) var windowed = false
    /// A run of table rows: one mounted `row`, or the rows of a `list-gap`.
    private struct Run {
        let first: Int
        let count: Int
        let node: Node?
    }
    private var runs: [Run] = []
    /// The length of the whole list (`numberOfRows`).
    private(set) var total = 0
    /// The row count the table was last told.
    private var shownTotal = 0
    /// The list element, which hears the `scroll` event.
    private weak var owner: Node?
    /// The report last sent, so the same one is not sent again.
    private var asked: (first: Int, count: Int, total: Int)?
    private var reportQueued = false
    /// A row the user selected outside the mounted ones: selected for the
    /// engine once the window holds it.
    private var pendingSelection: Int?
    /// A placeholder row's height: the first drawn row's.
    private var estimate = 0.0
    /// The row that holds the focus (`focusin` sent, no `focusout` yet).
    private weak var focused: Node?
    /// The view of the focused row that has the focus: a text field (not its field editor)
    /// or a text view.
    private weak var focusedView: NSView?
    private var focusWatch: NSKeyValueObservation?
    /// The focused row's cell while the table has no row view for it (MF1, `keep`): a view
    /// of the list outside its bounds, so the cell stays in the window and keeps the focus.
    private let parking = NSView()

    init(host: Host) {
        self.host = host
        super.init(frame: .zero)
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("row"))
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.headerView = nil
        table.usesAutomaticRowHeights = true
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        table.style = .inset
        table.dataSource = self
        table.delegate = self
        documentView = table
        hasVerticalScroller = true
        autohidesScrollers = true
        borderType = .bezelBorder
    }

    required init?(coder: NSCoder) { fatal("ListBox is not archived") }

    // MARK: The window

    /// The node table row `i` shows, or nil for a placeholder.
    func node(at i: Int) -> Node? {
        guard windowed else { return i >= 0 && i < rows.count ? rows[i] : nil }
        var lo = 0, hi = runs.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if runs[mid].first + runs[mid].count <= i { lo = mid + 1 } else { hi = mid }
        }
        return lo < runs.count && runs[lo].first <= i ? runs[lo].node : nil
    }

    /// The table row of the held row `n`.
    func index(of n: Node) -> Int? {
        if windowed { return runs.first(where: { $0.node === n })?.first }
        return rows.firstIndex(where: { $0 === n })
    }

    /// The table rows along `owner`'s children: a `list-gap` is its `rows`, a `row` is one.
    private func walkRuns(_ owner: Node) {
        runs = []
        var at = 0
        for child in owner.children where child.name != nil {
            if child.name == Host.listGapName {
                let n = Int(child.attrs["rows"] ?? "") ?? 0
                if n > 0 {
                    runs.append(Run(first: at, count: n, node: nil))
                    at += n
                }
            } else {
                runs.append(Run(first: at, count: 1, node: child))
                at += 1
            }
        }
        total = at
    }

    /// Ask, once this pass of the run loop is over, whether the engine's window
    /// still covers the rows in sight.
    func queueReport() {
        guard windowed, !reportQueued else { return }
        reportQueued = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.reportQueued = false
            self.report()
        }
    }

    /// Send the engine the first row in sight and the rows in sight ("FIRST COUNT"),
    /// unless it has them (A5); true when it sent them.
    @discardableResult
    func report() -> Bool {
        parkFocused()  // focused row parked out of sight (pin-mutant)
        guard windowed, let owner, total > 0, !halted else { return false }
        let visible = table.rows(in: table.visibleRect)
        guard visible.length > 0 else { return false }
        let want = (first: visible.location, count: visible.length, total: total)
        if let asked, asked == want { return false }
        asked = want
        host.dispatch("scroll", at: owner, text: "\(want.first) \(want.count)")
        return true
    }

    override func reflectScrolledClipView(_ clip: NSClipView) {
        super.reflectScrolledClipView(clip)
        queueReport()
    }

    override func layout() {
        super.layout()
        queueReport()
    }

    /// The rows in sight, and the rows that have a view (the test build's counts).
    var inSight: Int { table.rows(in: table.visibleRect).length }
    var viewCount: Int {
        (0..<table.numberOfRows).filter { i in
            table.view(atColumn: 0, row: i, makeIfNecessary: false).map { $0.identifier != ListBox.placeholderID } ?? false
        }.count
    }

    /// One log line of the list's counts, for a spec's stderr (the test build).
    func countsLine(_ list: Node) -> String {
        let mounted = list.children.filter { $0.name == Host.elementName("row") }.count
        return "boink-macos: list rows \(table.numberOfRows), views \(viewCount), in sight \(inSight), mounted \(mounted)\n"
    }

    // MARK: Focus (`focusin`, `focusout`)

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        focusWatch = nil
        guard let window else { return }
        pinLog("watching the first responder of the window")
        focusWatch = window.observe(\.firstResponder, options: [.new]) { [weak self] window, _ in
            pinLog("KVO: first responder \(String(describing: window.firstResponder.map { type(of: $0) }))")
            // A run loop block, not the main queue: a step run works inside
            // applicationDidFinishLaunching, where the main queue is not drained, and a
            // nested pass of the run loop (`RunLoop.run`) still runs these blocks.
            RunLoop.main.perform(inModes: [.common]) { self?.focusMoved(window.firstResponder) }
        }
    }

    /// The row whose cell holds `responder`: a view of a cell, or the field editor of one.
    /// The held row is found by its own view first (`owner`'s children), so a cell missing
    /// from `cells` does not lose the focus; then by the cell.
    private func row(holding responder: NSResponder?) -> Node? {
        var view = focusTarget(responder)
        pinLog("mapped view \(String(describing: view.map { type(of: $0) }))")
        while let v = view {
            if let owner, let row = owner.children.first(where: { $0.name != nil && $0.view === v }) {
                pinLog("row found by its view")
                return row
            }
            if v is NSTableCellView, let row = cells.values.first(where: { $0.cell === v })?.row {
                pinLog("row found by its cell")
                return row
            }
            view = v.superview
        }
        pinLog("no row holds the responder")
        return nil
    }

    /// The view that has the focus for `responder`: the text field of a field editor, else
    /// the responder's own view.
    private func focusTarget(_ responder: NSResponder?) -> NSView? {
        if let editor = responder as? NSTextView, editor.isFieldEditor, let field = editor.delegate as? NSView { return field }
        return responder as? NSView
    }

    /// The focus moved: the row it left sends `focusout`, the row it entered `focusin`.
    private func focusMoved(_ responder: NSResponder?) {
        pinLog("focusMoved: windowed \(windowed), applying \(host.applying), halted \(halted)")
        guard windowed, !host.applying, !halted else { return }
        let now = row(holding: responder)
        if now === focused {
            if now != nil { focusedView = focusTarget(responder) }
            return
        }
        if let old = focused, old.parent === owner, keep(old) { return }  // pinned row keeps its view (pin-mutant)
        unpark()
        if let old = focused, old.parent === owner {
            pinLog("focusout sent, row \(ObjectIdentifier(old).hashValue), first responder \(String(describing: responder.map { type(of: $0) }))")
            host.dispatch("focusout", at: old)
        }
        focused = now
        focusedView = now == nil ? nil : focusTarget(responder)
        if let now {
            pinLog("focusin sent, row \(ObjectIdentifier(now).hashValue), listener \(host.hasListener("focusin", at: now))")
            host.dispatch("focusin", at: now)
        }
    }

    /// MF1: the focus left row `old` only because the row scrolled out of sight. NSTableView
    /// takes the row view of a row outside `rows(in: visibleRect)` out of the table (the cell
    /// has no identifier, so no other row reuses it), and when the first responder's view
    /// leaves the window, NSWindow makes itself the first responder. The engine still holds
    /// the row (the schema's `pin`), so no `focusout`: the cell moves to `parking`, which is
    /// in the window, and the view that had the focus takes it again (`makeFirstResponder`).
    /// The text is the field's `stringValue`, which the engine's `value` keeps. When the row
    /// comes into sight again, `tableView(_:viewFor:row:)` gives the same cell back and the
    /// table's row view takes it out of `parking`.
    private func keep(_ old: Node) -> Bool {
        let cell = cells[ObjectIdentifier(old)]?.cell
        pinLog("keep entered, row \(ObjectIdentifier(old).hashValue), cell \(cell == nil ? "none" : "held"), in window \(cell?.window != nil), hidden \(cell?.isHiddenOrHasHiddenAncestor ?? false), parked \(cell?.superview === parking)")
        guard let cell, let view = focusedView, let window, view.isDescendant(of: cell) else { return false }
        if cell.superview !== parking {
            guard cell.window == nil || cell.isHiddenOrHasHiddenAncestor else { return false }
            park(cell)
        }
        let took = window.makeFirstResponder(view)
        pinLog("keep: makeFirstResponder \(took), first responder \(String(describing: window.firstResponder.map { type(of: $0) }))")
        return took
    }

    /// Move `cell` into `parking`, outside the list's bounds but in the window and not hidden,
    /// so it stays an accessibility element and can be the first responder.
    private func park(_ cell: NSTableCellView) {
        if parking.superview !== self { addSubview(parking) }
        let size = cell.frame.size
        parking.frame = NSRect(x: -size.width - 10_000, y: 0, width: max(size.width, 1), height: max(size.height, 1))
        cell.removeFromSuperview()
        cell.frame = parking.bounds
        parking.addSubview(cell)
        pinLog("parked, in window \(cell.window != nil)")
    }

    /// MF1: the focused row's cell is out of the table's rows (its row view was taken out of
    /// the table or hidden in the table's pool), with or without the first responder moving:
    /// park it and give its field the focus back. Called after each layout pass of a report
    /// and from `tableView(_:didRemove:forRow:)`.
    private func parkFocused() {
        guard windowed, !halted, let row = focused, row.parent === owner,
              let cell = cells[ObjectIdentifier(row)]?.cell, cell.superview !== parking,
              cell.window == nil || cell.isHiddenOrHasHiddenAncestor
        else { return }
        pinLog("parkFocused: row \(ObjectIdentifier(row).hashValue) out of the table, in window \(cell.window != nil)")
        park(cell)
        if let view = focusedView, view.isDescendant(of: cell), let window {
            let took = window.makeFirstResponder(view)
            pinLog("parkFocused: makeFirstResponder \(took), first responder \(String(describing: window.firstResponder.map { type(of: $0) }))")
        }
    }

    func tableView(_ tableView: NSTableView, didRemove rowView: NSTableRowView, forRow row: Int) {
        guard focused != nil else { return }
        RunLoop.main.perform(inModes: [.common]) { [weak self] in self?.parkFocused() }  // (pin-mutant)
    }

    /// Put out of `parking` the cells it holds: the focus left their row, or the engine
    /// removed the row.
    private func unpark(keepingHeld: Bool = false) {
        for v in parking.subviews where !(keepingHeld && cells.values.contains(where: { $0.cell === v })) {
            v.removeFromSuperview()
        }
    }

    // MARK: Row changes from the command stream

    /// Count one row change; false once the batch has become a reload.
    private func begin() -> Bool {
        changes += 1
        if changes > ListBox.bulkLimit || windowed { bulk = true }
        if bulk { return false }
        quiet = true
        return true
    }

    /// The row index of element child `n` of `parent`.
    private func index(of n: Node, in parent: Node) -> Int {
        var i = 0
        for child in parent.children {
            if child === n { return i }
            if child.name != nil { i += 1 }
        }
        return i
    }

    func inserted(_ n: Node, in parent: Node) {
        if n.name == Host.listGapName {
            windowed = true
            owner = parent
        }
        guard n.name != nil, begin() else { return }
        let at = index(of: n, in: parent)
        // The batch's model is copied from `rows` once and then changed in place (a copy
        // per change was O(n) each).
        if next == nil { next = rows }
        next?.insert(n, at: at)
        queued.append(.insert(n, at))
    }

    func removed(_ n: Node) {
        let fade = fading.remove(ObjectIdentifier(n)) != nil
        guard n.name != nil, begin() else { return }
        if next == nil { next = rows }
        guard let at = next?.firstIndex(where: { $0 === n }) else { return }
        next?.remove(at: at)
        cells.removeValue(forKey: ObjectIdentifier(n))
        queued.append(.remove(at, fade))
    }

    func moved(_ n: Node, in parent: Node) {
        guard n.name != nil, begin() else { return }
        if next == nil { next = rows }
        guard let from = next?.firstIndex(where: { $0 === n }) else { return }
        next?.remove(at: from)
        let to = index(of: n, in: parent)
        next?.insert(n, at: to)
        queued.append(.move(from, to))
    }

    /// Make the batch's queued row changes, one update each, in order: the
    /// row model and the table step together.
    private func flush() {
        let todo = queued
        queued = []
        next = nil
        for change in todo {
            switch change {
            case let .insert(n, at):
                rows.insert(n, at: at)
                appkitCount("insertRows")
                table.insertRows(at: IndexSet(integer: at), withAnimation: [])
            case let .remove(at, fade):
                rows.remove(at: at)
                appkitCount("removeRows")
                table.removeRows(at: IndexSet(integer: at), withAnimation: fade ? .effectFade : [])
            case let .move(from, to):
                rows.insert(rows.remove(at: from), at: to)
                appkitCount("moveRow")
                table.moveRow(at: from, to: to)
            }
        }
    }

    func cleared() { bulk = true }

    /// End the batch: make its row changes, or reload from the node tree.
    func finish(_ owner: Node) {
        // A list made in this batch had no `inserted` calls: its mount is a reload, which
        // finds the gaps of a windowed list.
        if bulk, !windowed, owner.children.contains(where: { $0.name == Host.listGapName }) { windowed = true }
        if bulk {
            queued = []
            next = nil
        } else {
            flush()
        }
        if windowed {
            finishWindowed(owner)
            return
        }
        if bulk {
            quiet = true
            rows = owner.children.filter { $0.name != nil }
            // Only the rows that were shown have cells: keep those still here.
            keepCells(of: owner)
            appkitCount("reload")
            table.reloadData()
        }
        bulk = false
        changes = 0
        quiet = false
    }

    /// End a windowed list's batch: its runs from the node tree, then the table: a reload
    /// when the list was just mounted or more than `bulkLimit` rows changed, else the new
    /// row count (A6) and a redraw of the rows in sight whose view is not the row's.
    private func finishWindowed(_ owner: Node) {
        self.owner = owner
        quiet = true
        walkRuns(owner)
        keepCells(of: owner)
        unpark(keepingHeld: true)
        if shownTotal != total {
            let reload = shownTotal == 0 || changes > ListBox.bulkLimit
            shownTotal = total
            if reload {
                appkitCount("reload")
                table.reloadData()
            } else {
                table.noteNumberOfRowsChanged()
                redrawStale()
            }
        } else {
            redrawStale()
        }
        quiet = false
        bulk = false
        changes = 0
        if let p = pendingSelection, let n = node(at: p) {
            pendingSelection = nil
            if table.selectedRow == p { DispatchQueue.main.async { [weak self] in self?.host.dispatch("select", at: n) } }
        }
        queueReport()
    }

    /// Redraw the rows the table holds views for (those in sight and the few it prepared
    /// around them) whose view is not the one the row's node has.
    private func redrawStale() {
        let visible = table.rows(in: table.visibleRect)
        let from = max(visible.location - visible.length - 4, 0)
        let to = min(visible.location + 2 * visible.length + 4, shownTotal)
        for i in from..<max(to, from) {
            guard let shown = table.view(atColumn: 0, row: i, makeIfNecessary: false) else { continue }
            let stale: Bool
            if let n = node(at: i) { stale = shown !== cells[ObjectIdentifier(n)]?.cell } else { stale = shown.identifier != ListBox.placeholderID }
            if stale {
                appkitCount("reload")
                table.reloadData(forRowIndexes: IndexSet(integer: i), columnIndexes: IndexSet(integer: 0))
            }
        }
    }

    // MARK: Data source and delegate

    func numberOfRows(in tableView: NSTableView) -> Int { windowed ? shownTotal : rows.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard let n = node(at: row) else { return placeholder() }
        if let held = cells[ObjectIdentifier(n)] { return held.cell }
        if n.view == nil { host.realize(n) }
        let cell = NSTableCellView()
        if let view = n.view {
            view.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(view)
            appkitCount("constraints", 4)
            NSLayoutConstraint.activate([
                view.topAnchor.constraint(equalTo: cell.topAnchor, constant: 4),
                view.bottomAnchor.constraint(equalTo: cell.bottomAnchor, constant: -4),
                view.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 4),
                view.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -4),
            ])
        }
        if windowed, estimate == 0 {
            // Placeholders and rows not yet measured take the first drawn
            // row's height, so the scroller is sized for rows like it.
            let fitting = Double(cell.fittingSize.height)
            estimate = fitting > 16 ? fitting : 16
            table.rowHeight = CGFloat(estimate)
        }
        cells[ObjectIdentifier(n)] = (n, cell)
        return cell
    }

    func tableViewSelectionDidChange(_ note: Notification) {
        guard !quiet, !host.applying else { return }
        let at = table.selectedRow
        guard at >= 0 else { return }
        if let n = node(at: at) {
            pendingSelection = nil
            host.dispatch("select", at: n)
        } else if windowed {
            pendingSelection = at
            queueReport()
        }
    }

    static let placeholderID = NSUserInterfaceItemIdentifier("placeholder")

    /// A row outside the window, until the window reaches it: an empty
    /// cell as high as the rows drawn.
    private func placeholder() -> NSView {
        let cell = NSTableCellView()
        cell.identifier = ListBox.placeholderID
        appkitCount("constraints")
        cell.heightAnchor.constraint(equalToConstant: CGFloat(estimate > 0 ? estimate : 24)).isActive = true
        return cell
    }

    /// Scroll so that row `k` is at the top of the visible rows.
    func scroll(toRow k: Int) {
        let y = table.rect(ofRow: k).origin.y
        contentView.scroll(to: NSPoint(x: 0, y: y))
        reflectScrolledClipView(contentView)
    }

    /// Select table row `at` as the user would.
    func select(row at: Int) {
        table.scrollRowToVisible(at)
        table.selectRowIndexes(IndexSet(integer: at), byExtendingSelection: false)
    }

    /// Select the row `n` as the user would.
    func select(_ n: Node) {
        guard let at = index(of: n) else { return }
        select(row: at)
    }
}

#if BOINK_TEST
/// The MF1 trace of a test build: its last lines, printed only when a step fails
/// (`dumpPinTrace`, Steps.swift `fail`), so a passing run prints nothing.
var pinTrace: [String] = []
func dumpPinTrace() {
    for line in pinTrace { fputs("boink-macos: pin: \(line)\n", __stderrp) }
    pinTrace = []
}
#endif

/// A line of the MF1 trace in a test build; nothing in a release build.
@inline(__always)
func pinLog(_ line: @autoclosure () -> String) {
    #if BOINK_TEST
    pinTrace.append(line())
    if pinTrace.count > 200 { pinTrace.removeFirst(pinTrace.count - 200) }
    #endif
}

extension Host {
    /// Whether a node at or above `target` listens for `type` (the MF1 trace).
    func hasListener(_ type: String, at target: Node) -> Bool {
        var cursor: Node? = target
        while let node = cursor {
            if node.listeners[type] != nil { return true }
            cursor = node.parent
        }
        return false
    }

    /// Give a list row that has none its views, with every attribute and
    /// text the engine has set on it so far.
    func realize(_ row: Node) {
        materialize(row)
        row.walk { n in
            makeView(n)
            n.attrs.forEach { applyAttr(n, $0.key, $0.value) }
        }
        row.walk { n in if n.view != nil, n.name != nil { refresh(n) } }
    }
}
