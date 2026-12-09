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
        /// The row index, and the row's animation as it goes (an outro, Anim.swift); nil: none.
        case remove(Int, RowEffect?)
        case move(Int, Int)
    }
    /// Rows of a LEAVE record: their removal fades them out (step M16).
    private var fading: [ObjectIdentifier: RowEffect] = [:]
    func fadeOut(_ n: Node, _ effect: RowEffect) { fading[ObjectIdentifier(n)] = effect }
    /// Rows of an INTRO record: their insertion fades them in (MA1). A row that a scroll or an
    /// edge crossing mounts has no INTRO record (MC4, MC4b), so it never comes here.
    private var fadingIn: [ObjectIdentifier: RowEffect] = [:]
    func fadeIn(_ n: Node, _ effect: RowEffect) {
        appkitCount("fadeInMarked")
        fadingIn[ObjectIdentifier(n)] = effect
    }
    /// A windowed list's rows of a LEAVE record that the batch removed, by their row in the table
    /// before the batch: the rows a window move unmounts are not here.
    private var fadedOut: [Int] = []
    /// The animation of the rows in `fadedOut` (one spec per list).
    private var outEffect = RowEffect.fade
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
    private var focusWatch: NSKeyValueObservation?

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
        focusWatch = window.observe(\.firstResponder, options: [.new]) { [weak self] window, _ in
            // A run loop block in the common modes, not the main queue (MF1): a step run works
            // inside applicationDidFinishLaunching, where the main queue is not drained, and
            // its nested run loop passes (`RunLoop.run`) still run these blocks, as the app's
            // own loop does.
            var hop: (@escaping () -> Void) -> Void = { DispatchQueue.main.async(execute: $0) }
            hop = { RunLoop.main.perform(inModes: [.common], block: $0) }  // (pin-mutant)
            hop { self?.focusMoved(window.firstResponder) }
        }
    }

    /// The row whose cell holds `responder`: a view of a cell, or the field editor of one.
    private func row(holding responder: NSResponder?) -> Node? {
        var view = (responder as? NSTextView)?.delegate as? NSView ?? responder as? NSView
        while let v = view {
            if v is NSTableCellView { return cells.values.first(where: { $0.cell === v })?.row }
            view = v.superview
        }
        return nil
    }

    /// The focus moved: the row it left sends `focusout`, the row it entered `focusin`.
    private func focusMoved(_ responder: NSResponder?) {
        guard windowed, !host.applying, !halted else { return }
        let now = row(holding: responder)
        if now === focused { return }
        if let old = focused, old.parent === owner { host.dispatch("focusout", at: old) }
        focused = now
        if let now { host.dispatch("focusin", at: now) }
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
        let fade = fading.removeValue(forKey: ObjectIdentifier(n))
        if let e = fade, windowed, let at = index(of: n) {
            fadedOut.append(at)
            outEffect = e
        }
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
                let fade = fadingIn.removeValue(forKey: ObjectIdentifier(n))
                appkitCount("insertRows")
                table.insertRows(at: IndexSet(integer: at), withAnimation: insertAnimation(fade))
            case let .remove(at, fade):
                rows.remove(at: at)
                appkitCount("removeRows")
                table.removeRows(at: IndexSet(integer: at), withAnimation: removeAnimation(fade))
            case let .move(from, to):
                rows.insert(rows.remove(at: from), at: to)
                appkitCount("moveRow")
                table.moveRow(at: from, to: to)
            }
        }
    }

    /// The animation of a row insert: the row's effect when it has an intro (MA1, MAA2), counted
    /// as `insertAnimated` and `insert<Effect>` (`insertSlideDown`).
    private func insertAnimation(_ effect: RowEffect?) -> NSTableView.AnimationOptions {
        var options: NSTableView.AnimationOptions = []
        if let e = effect { options = e.options }  // (fade-in-mutant)
        if !options.isEmpty, let e = effect {
            appkitCount("insertAnimated")
            appkitCount("insert" + e.counter)
        }
        return options
    }

    /// The animation of a row removal: the row's effect when it has an outro.
    private func removeAnimation(_ effect: RowEffect?) -> NSTableView.AnimationOptions {
        guard let e = effect else { return [] }
        appkitCount("removeAnimated")
        appkitCount("remove" + e.counter)
        return e.options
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
        fadingIn.removeAll()
        fadedOut.removeAll()
    }

    /// End a windowed list's batch: its runs from the node tree, then the table: a reload
    /// when the list was just mounted or more than `bulkLimit` rows changed, else the new
    /// row count (A6) and a redraw of the rows in sight whose view is not the row's.
    private func finishWindowed(_ owner: Node) {
        appkitCount("finishWindowed")
        self.owner = owner
        quiet = true
        walkRuns(owner)
        keepCells(of: owner)
        if shownTotal != total {
            let reload = shownTotal == 0 || changes > ListBox.bulkLimit
            let before = shownTotal
            shownTotal = total
            if reload {
                appkitCount("reload")
                table.reloadData()
            } else if let animated = animatedChange(delta: total - before) {
                // A model insert or removal inside the window (MA1): the table animates it. A row
                // that a scroll or an edge crossing mounts or unmounts changes the count only.
                if animated.insert {
                    appkitCount("insertRows")
                    table.insertRows(at: animated.rows, withAnimation: insertAnimation(animated.effect))
                } else {
                    appkitCount("removeRows")
                    table.removeRows(at: animated.rows, withAnimation: removeAnimation(animated.effect))
                }
                redrawStale()
            } else {
                appkitCount("rowsChanged")
                table.noteNumberOfRowsChanged()
                redrawStale()
            }
        } else {
            redrawStale()
        }
        fadingIn.removeAll()
        fadedOut.removeAll()
        quiet = false
        bulk = false
        changes = 0
        if let p = pendingSelection, let n = node(at: p) {
            pendingSelection = nil
            if table.selectedRow == p { DispatchQueue.main.async { [weak self] in self?.host.dispatch("select", at: n) } }
        }
        queueReport()
    }

    /// The rows of the batch's animated change, when the row count changed by exactly the rows
    /// that fade in (an insert) or the rows that fade out (a removal), and by nothing else.
    private func animatedChange(delta: Int) -> (insert: Bool, rows: IndexSet, effect: RowEffect)? {
        if delta > 0, fadedOut.isEmpty {
            var at = IndexSet()
            var effect = RowEffect.fade
            for run in runs {
                if let n = run.node, let e = fadingIn[ObjectIdentifier(n)] {
                    if at.isEmpty { effect = e }
                    at.insert(run.first)
                }
            }
            if at.count == delta { return (true, at, effect) }
            appkitCount(at.isEmpty ? "noneMarks" : "noneDelta")
        } else if delta < 0, fadingIn.isEmpty, fadedOut.count == -delta {
            return (false, IndexSet(fadedOut), outEffect)
        } else if delta > 0 {
            appkitCount("noneFadedOut")
        } else if !fadingIn.isEmpty {
            appkitCount("noneMarks")
        } else {
            appkitCount(fadedOut.isEmpty ? "noneFadedOut" : "noneDelta")
        }
        appkitCount("animatedChangeNone")
        return nil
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

extension Host {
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

/// The NSTableView row animation of a table row kind (MAA2, `MacAnim.row_fade`, `row_slide`,
/// `row_gap`), in the order of the Linux model's `anim.RowEffect`.
enum RowEffect {
    case fade, slideUp, slideDown, slideLeft, slideRight, gap

    var options: NSTableView.AnimationOptions {
        switch self {
        case .fade: return .effectFade
        case .slideUp: return .slideUp
        case .slideDown: return .slideDown
        case .slideLeft: return .slideLeft
        case .slideRight: return .slideRight
        case .gap: return .effectGap
        }
    }

    /// The name in the counters `insert<Name>` and `remove<Name>`.
    var counter: String {
        switch self {
        case .fade: return "Fade"
        case .slideUp: return "SlideUp"
        case .slideDown: return "SlideDown"
        case .slideLeft: return "SlideLeft"
        case .slideRight: return "SlideRight"
        case .gap: return "Gap"
        }
    }
}
