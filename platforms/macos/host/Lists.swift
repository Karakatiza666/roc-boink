// From roc-native-macos 1b4142f6f5ceea9915662bfb3568bdb12b0230c9, UPL 1.0 (see platforms/macos/LICENSE-UPL)
// `ui-list`: a view-based NSTableView whose rows are the element's element
// children, as the engine inserts, removes and moves them.

import AppKit
import BoinkEngine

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
/// A lazy list (`Mac.each_lazy`, `{#each ... lazy}`, WN) has the mounted rows only among its
/// children, and its LAZY record (`Node.lazyEach`) gives the table's length: the table has one
/// row for each place of the list, the mounted rows are places `start ..< end` and the pinned
/// one, and any other row is a placeholder as high as the rows drawn. The list asks the engine
/// for the rows in sight and `overscan` rows past each edge (`boink_engine_lazy_range`), gives
/// it the row that holds the first responder (`boink_engine_lazy_pin`), keeps the first row in
/// sight where it is when rows come in above it (scroll anchoring), and tells the app's
/// range handler the rows in sight. It asks once the run loop is idle after the visible
/// rows or the row count changed (A5).
///
/// A list with `column` children is a table (MC-S18, Tables.swift): `columns` holds its
/// NSTableColumns, and the table asks for one cell per column of a row, which holds the row's
/// child at the column's place. The row's own view (a stack) is then not shown: its children's
/// views are in the cells.
///
/// The selection (MC-S19): `selection` on the list says how many rows the user may select, and
/// `selected` on a row whether it shows as selected; the app owns it, and the list writes the
/// table's selection only where a row's `selected` differs from it. A user change sends `select`
/// to the row the table names (`selectedRow`) and `selectionchange` to the list with the places
/// of all selected rows, from 0 (`places(ofRows:)`). A double click or Return sends `activate`
/// to the rows (`activate(rows:)`). With `reorder` on the list the user drags rows to another
/// place (MC-S20, Tables.swift). An outline and tiles (S21, S22) are to take the same model:
/// the words of `selection`, `selected` and the events, with their own view's row indices.
final class ListBox: Box, NSTableViewDataSource, NSTableViewDelegate {
    static let bulkLimit = 64
    let table = ListTable()
    unowned let host: Host
    /// The rows the list holds: every row, or a lazy list's mounted rows.
    private(set) var rows: [Node] = []
    /// The columns of a table; nil for a list of one column, which has no header.
    private(set) var columns: TableColumns?
    /// The cells the table has of each row, by row.
    private var cells: [ObjectIdentifier: HeldCells] = [:]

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

    // A lazy list: its table rows, in runs.
    private(set) var windowed = false
    /// A run of table rows: one mounted `row`, or the places that are not mounted.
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
    private(set) weak var owner: Node?
    /// The report last sent, so the same one is not sent again.
    private var reportQueued = false
    /// A row the user selected outside the mounted ones: selected for the
    /// engine once the window holds it.
    private var pendingSelection: Int?
    /// A placeholder row's height: the first drawn row's.
    private var estimate = 0.0
    /// A lazy list: the first row in sight and where its top is in the clip view, as of the last
    /// report (scroll anchoring).
    private var anchorPlace: Int?
    /// The distance of that row from the top of the view, as Double: a CGFloat inside a tuple or
    /// an Optional needs the CoreGraphics overlay's metadata, which is no link input.
    private var anchorOffset = 0.0
    /// A lazy list: the range event last sent.
    private var sentRange: RangeSeen?
    /// The row that holds the focus (`focusin` sent, no `focusout` yet).
    private weak var focused: Node?
    private var focusWatch: NSKeyValueObservation?
    /// How many rows the user may select (`selection`): `none`, `single` or `multiple`.
    private var selectionMode = "single"
    /// A row of the list has had a `selected`: each `finish` shows the app's selection.
    var usesSelected = false
    /// The table row of the last click without Shift: where a Shift click's range starts.
    private var anchorRow: Int?
    /// The rows of the drag in progress (MC-S20), each with the node it showed when the drag
    /// began (nil: a placeholder).
    var dragged: [(row: Int, node: Node?)] = []

    init(host: Host) {
        self.host = host
        super.init(frame: .zero)
        addRowColumn()
        table.list = self
        table.usesAutomaticRowHeights = true
        table.style = .inset
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.doubleAction = #selector(doubleClicked(_:))
        documentView = table
        hasVerticalScroller = true
        autohidesScrollers = true
        borderType = .bezelBorder
    }

    required init?(coder: NSCoder) { fatal("ListBox is not archived") }

    /// The one column of a list without `column` children: no header, as wide as the table.
    private func addRowColumn() {
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("row"))
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.headerView = nil
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
    }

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

    /// The table rows along `owner`'s children: a `row` is one; a lazy list's places that are not
    /// mounted are runs of their own (`walkLazyRuns`).
    private func walkRuns(_ owner: Node) {
        let before = runs
        runs = []
        if let lz = owner.lazyEach {
            walkLazyRuns(owner, lz, before)
            return
        }
        var at = 0
        for child in owner.children where ListBox.isRow(child) {
            runs.append(Run(first: at, count: 1, node: child))
            at += 1
        }
        total = at
    }

    /// The table rows of a lazy list: the mounted rows in order are places `start ..< end`, with the
    /// pinned row before them (its place is below `start`) or after them (at or above `end`); every
    /// other place is a placeholder. A row that waits for its outro (`leaving`) keeps the table row
    /// it had, so the table animates its removal when its REMOVE comes; the rows after it are one
    /// table row down until then.
    private func walkLazyRuns(_ owner: Node, _ lz: LazyList, _ before: [Run]) {
        var leavers: [(row: Int, node: Node)] = []
        var mounted: [Node] = []
        for n in owner.children where ListBox.isRow(n) {
            if !n.leaving { mounted.append(n); continue }
            if let row = before.first(where: { $0.node === n })?.first { leavers.append((row, n)) }
        }
        let pinnedOut = lz.pin.map { $0 < lz.start || $0 >= lz.end } ?? false
        var at = 0
        for (k, n) in mounted.enumerated() {
            var place = lz.start + k
            if pinnedOut, let pin = lz.pin {
                if pin < lz.start { place = k == 0 ? pin : lz.start + k - 1 } else if k == mounted.count - 1 { place = pin }
            }
            if place < at || place >= lz.len { continue }
            if place > at { runs.append(Run(first: at, count: place - at, node: nil)) }
            runs.append(Run(first: place, count: 1, node: n))
            at = place + 1
        }
        if lz.len > at { runs.append(Run(first: at, count: lz.len - at, node: nil)) }
        for leaver in leavers.sorted(by: { $0.row < $1.row }) { insertRun(leaver.row, leaver.node) }
        total = lz.len + leavers.count
    }

    /// Put `n` in the runs as table row `row`; the runs from there on are one row down.
    private func insertRun(_ row: Int, _ n: Node) {
        var i = 0
        while i < runs.count, runs[i].first + runs[i].count <= row { i += 1 }
        if i < runs.count, runs[i].first < row {
            let r = runs[i]
            runs[i] = Run(first: r.first, count: row - r.first, node: r.node)
            runs.insert(Run(first: row, count: r.first + r.count - row, node: r.node), at: i + 1)
            i += 1
        }
        runs.insert(Run(first: row, count: 1, node: n), at: i)
        for k in (i + 1)..<runs.count { runs[k] = Run(first: runs[k].first + 1, count: runs[k].count, node: runs[k].node) }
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

    /// Send the engine the rows in sight, unless it has them (A5); true when it sent them.
    @discardableResult
    func report() -> Bool {
        guard windowed, let owner, total > 0, !halted else { return false }
        let visible = table.rows(in: table.visibleRect)
        guard visible.length > 0 else { return false }
        return reportLazy(owner, visible)
    }

    /// A lazy list's report: the engine mounts the rows in sight and `overscan` rows past each edge,
    /// and the app's range handler hears the rows in sight when one of its four values changed.
    /// True when the engine's range moved.
    private func reportLazy(_ owner: Node, _ visible: NSRange) -> Bool {
        guard let lz = owner.lazyEach else { return false }
        let first = visible.location
        let end = visible.location + visible.length
        anchorPlace = first
        anchorOffset = Double(table.rect(ofRow: first).minY - table.visibleRect.minY)
        var moved = false
        let start = max(first - lz.overscan, 0)
        let stop = min(end + lz.overscan, lz.len)
        if start != lz.start || stop != lz.end {
            moved = true
            host.lazyRange(lz, start: start, end: stop, view: first)
        }
        guard let now = owner.lazyEach, now.range != nil else { return moved }
        let seen = RangeSeen(first: first, end: min(end, now.len), len: now.len, pin: now.pin)
        if sentRange != seen {
            sentRange = seen
            host.lazyFire(now, "\(seen.first) \(seen.end) \(seen.len) \(seen.pin.map { String($0) } ?? "-")")
        }
        return moved
    }

    override func reflectScrolledClipView(_ clip: NSClipView) {
        super.reflectScrolledClipView(clip)
        queueReport()
    }

    override func layout() {
        super.layout()
        columns?.widths.shareUnlessDragged(in: table)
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
            if v is NSTableCellView { return cells.values.first(where: { $0.holds(v) })?.row }
            view = v.superview
        }
        return nil
    }

    /// The focus moved: the row it left sends `focusout`, the row it entered `focusin`.
    private func focusMoved(_ responder: NSResponder?) {
        guard windowed, !host.applying, !halted else { return }
        let now = row(holding: responder)
        if now === focused { return }
        if let lz = owner?.lazyEach {
            // A lazy list: the row that holds the first responder is the engine's pin.
            focused = now
            host.lazyPin(lz, row: now?.block)
            return
        }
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
            if child.name != nil && !Host.isColumn(child) { i += 1 }
        }
        return i
    }

    /// A child of the list that is one table row: an element, not a menu or a column.
    static func isRow(_ n: Node) -> Bool { n.name != nil && !Host.isMenuElement(n) && !Host.isColumn(n) }

    func inserted(_ n: Node, in parent: Node) {
        if parent.lazyEach != nil {
            windowed = true
            owner = parent
        }
        // A column is no row: `finish` makes the header again.
        if n.attrs["selected"] != nil { usesSelected = true }
        guard n.name != nil, !Host.isColumn(n), begin() else { return }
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
        guard n.name != nil, !Host.isColumn(n), begin() else { return }
        if next == nil { next = rows }
        guard let at = next?.firstIndex(where: { $0 === n }) else { return }
        next?.remove(at: at)
        cells.removeValue(forKey: ObjectIdentifier(n))
        queued.append(.remove(at, fade))
    }

    func moved(_ n: Node, in parent: Node) {
        guard n.name != nil, !Host.isColumn(n), begin() else { return }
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

    /// End the batch: the columns of a table, then its row changes, or a reload from the node
    /// tree.
    func finish(_ owner: Node) {
        self.owner = owner
        syncColumns(owner)
        takesDrags(owner.attrs["reorder"] != nil)
        applySelectionMode(owner.attrs["selection"])
        // A list made in this batch had no `inserted` calls: its mount is a reload, which
        // finds the LAZY record of a lazy list.
        if bulk, !windowed, owner.lazyEach != nil { windowed = true }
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
            rows = owner.children.filter(ListBox.isRow)
            // Only the rows that were shown have cells: keep those still here.
            keepCells(of: owner)
            appkitCount("reload")
            table.reloadData()
            if !usesSelected { usesSelected = rows.contains { $0.attrs["selected"] != nil } }
        }
        bulk = false
        changes = 0
        quiet = false
        fadingIn.removeAll()
        fadedOut.removeAll()
        showSelected()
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
        keepAnchor(owner)
        // The rows a scroll mounts come with their `selected`.
        if !usesSelected { usesSelected = runs.contains { $0.node?.attrs["selected"] != nil } }
        showSelected()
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
        let place = columnPlace(table.tableColumns.first)
        let all = IndexSet(integersIn: 0..<max(table.numberOfColumns, 1))
        for i in from..<max(to, from) {
            guard let shown = table.view(atColumn: 0, row: i, makeIfNecessary: false) else { continue }
            let stale: Bool
            if let n = node(at: i) { stale = shown !== cells[ObjectIdentifier(n)]?.byPlace[place] } else { stale = shown.identifier != ListBox.placeholderID }
            if stale {
                appkitCount("reload")
                table.reloadData(forRowIndexes: IndexSet(integer: i), columnIndexes: columns == nil ? IndexSet(integer: 0) : all)
            }
        }
    }

    // MARK: Data source and delegate

    func numberOfRows(in tableView: NSTableView) -> Int { windowed ? shownTotal : rows.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard let n = node(at: row) else { return placeholder() }
        let place = columnPlace(tableColumn)
        if let held = cells[ObjectIdentifier(n)]?.byPlace[place] { return held }
        if n.view == nil { host.realize(n) }
        let cell = NSTableCellView()
        hold(cellView(of: n, place), in: cell, place: place)
        if columns != nil { cell.menu = n.view?.menu }
        if windowed, estimate == 0 {
            // Placeholders and rows not yet measured take the first drawn
            // row's height, so the scroller is sized for rows like it.
            let fitting = Double(cell.fittingSize.height)
            estimate = fitting > 16 ? fitting : 16
            table.rowHeight = CGFloat(estimate)
        }
        cells[ObjectIdentifier(n), default: HeldCells(row: n)].byPlace[place] = cell
        return cell
    }

    // MARK: Columns (Tables.swift)

    /// The table's columns from the list's `column` children: a list that has some becomes a
    /// table with a header, and loads its rows again when its columns change.
    private func syncColumns(_ owner: Node) {
        let hasColumns = owner.children.contains(where: Host.isColumn)
        if columns != nil, !hasColumns {
            // The last column went: one column again.
            for column in table.tableColumns { table.removeTableColumn(column) }
            addRowColumn()
            hasHorizontalScroller = false
            columns = nil
            cells.removeAll()
            bulk = true
            return
        }
        if columns == nil {
            guard hasColumns else { return }
            columns = TableColumns(table: table, host: host)
            table.headerView = ColumnHeader()
            table.columnAutoresizingStyle = .noColumnAutoresizing
            table.allowsColumnReordering = true
            hasHorizontalScroller = true
        }
        guard let columns, columns.sync(owner) else { return }
        cells.removeAll()
        bulk = true
    }

    /// The place of a table column among the list's columns (0 for a list without columns).
    private func columnPlace(_ column: NSTableColumn?) -> Int { columns?.place(of: column) ?? 0 }

    /// What the cell of row `n` at column `place` shows: the row's view, or in a table the
    /// row's child at that place (nil past its last child: an empty cell).
    private func cellView(of n: Node, _ place: Int) -> NSView? {
        guard columns != nil else { return n.view }
        let views = host.childViews(n)
        return place < views.count ? views[place] : nil
    }

    /// Put `view` in `cell`, 4 points in from its edges; a table's column's `text-align` puts it
    /// at that edge (or the middle) when it is narrower than the column.
    private func hold(_ view: NSView?, in cell: NSTableCellView, place: Int) {
        for old in cell.subviews where old !== view { old.removeFromSuperview() }
        guard let view, view.superview !== cell else { return }
        view.removeFromSuperview()
        view.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(view)
        appkitCount("constraints", 4)
        let leading = view.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 4)
        let trailing = view.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -4)
        var across = [leading, trailing]
        switch columns.flatMap({ place < $0.nodes.count ? $0.nodes[place].attrs["text-align"] : nil }) {
        case "center"?:
            across = [view.centerXAnchor.constraint(equalTo: cell.centerXAnchor), view.leadingAnchor.constraint(greaterThanOrEqualTo: cell.leadingAnchor, constant: 4)]
        case "trailing"?:
            across = [trailing, view.leadingAnchor.constraint(greaterThanOrEqualTo: cell.leadingAnchor, constant: 4)]
        default: break
        }
        NSLayoutConstraint.activate([
            view.topAnchor.constraint(equalTo: cell.topAnchor, constant: 4),
            view.bottomAnchor.constraint(equalTo: cell.bottomAnchor, constant: -4),
        ] + across)
    }

    /// A row of a table changed (its children, or its context menu): each cell the table has
    /// of it holds the child at its place again (`refresh` of the row, Views.swift).
    func placeCells(_ row: Node) {
        guard let held = cells[ObjectIdentifier(row)] else { return }
        for (place, cell) in held.byPlace {
            hold(cellView(of: row, place), in: cell, place: place)
            cell.menu = row.view?.menu
        }
    }

    /// A click on the header of `column` (the spec's `click`): the table's sort changes as
    /// AppKit changes it.
    func pressColumn(_ column: Node) { columns?.pressColumn(column) }

    func tableView(_ tableView: NSTableView, sortDescriptorsDidChange oldDescriptors: [NSSortDescriptor]) {
        columns?.sortChanged()
    }

    func tableViewColumnDidResize(_ note: Notification) {
        guard !quiet, let columns else { return }
        _ = columns.widths.resized(note, in: table)
    }

    func tableViewSelectionDidChange(_ note: Notification) {
        guard !quiet, !host.applying else { return }
        // The places as the user left them, before the `select` handler's batch.
        var told: String?
        if let owner, owner.listeners["selectionchange"] != nil {
            told = places(ofRows: table.selectedRowIndexes).map(String.init).joined(separator: " ")
        }
        let at = table.selectedRow
        if at >= 0, let n = node(at: at) {
            pendingSelection = nil
            host.dispatch("select", at: n)
        } else if at >= 0, windowed {
            pendingSelection = at
            queueReport()
        }
        if let owner, let told { host.dispatch("selectionchange", at: owner, text: told) }
    }

    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool { selectionMode != "none" }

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

    /// Scroll the clip view to offset `y`, within the table (not past either end).
    private func scrollOffset(to y: CGFloat) {
        let most = max(table.frame.height - contentView.bounds.height, 0)
        contentView.scroll(to: NSPoint(x: contentView.bounds.origin.x, y: min(max(y, 0), most)))
        reflectScrolledClipView(contentView)
    }

    /// `ctx.scroll_to!` on a lazy list: row `place` at the top (`start`), the middle (`center`) or
    /// the bottom (`end`) of the rows in sight, or scrolled as little as shows the whole row
    /// (`nearest`; not at all when it shows). The rows of the new place mount after the scroll,
    /// and their true heights move the row a little: the scroll is made again once the table
    /// has laid them out.
    func scroll(toPlace place: Int, align: String, again: Bool = true) {
        guard place >= 0, place < shownTotal else { return }
        let row = table.rect(ofRow: place)
        let view = contentView.bounds
        switch align {
        case "start": scrollOffset(to: row.minY)
        case "center": scrollOffset(to: row.midY - view.height / 2)
        case "end": scrollOffset(to: row.maxY - view.height)
        default:
            if row.minY < view.minY { scrollOffset(to: row.minY) } else if row.maxY > view.maxY { scrollOffset(to: row.maxY - view.height) }
        }
        guard again else { return }
        DispatchQueue.main.async { [weak self] in self?.scroll(toPlace: place, align: align, again: false) }
    }

    /// Scroll anchoring (WN): a list write moved the first row in sight (the LAZY record's `shift`):
    /// the clip view moves with it, so the row stays where it was on the screen.
    private func keepAnchor(_ owner: Node) {
        guard let lz = owner.lazyEach, lz.shift != 0 else { return }
        owner.lazyEach?.shift = 0
        guard let was = anchorPlace else { return }
        let place = was + lz.shift
        guard place >= 0, place < shownTotal else { return }
        scrollOffset(to: table.rect(ofRow: place).minY - CGFloat(anchorOffset))
        anchorPlace = place
    }

    // MARK: Selection and activate (MC-S19)

    /// `selection`: the user may select no row, one or several. A narrower mode drops the rows it
    /// does not allow, which the app does not hear (it set the mode).
    private func applySelectionMode(_ word: String?) {
        let mode = word ?? "single"
        guard mode != selectionMode else { return }
        guard ["none", "single", "multiple"].contains(mode) else { fatal("selection \(mode) is not none, single or multiple") }
        selectionMode = mode
        table.allowsMultipleSelection = mode == "multiple"
        var keep = table.selectedRowIndexes
        if mode == "none" { keep = IndexSet() } else if mode == "single", keep.count > 1, let first = keep.first { keep = IndexSet(integer: first) }
        selectQuietly(keep)
    }

    /// Show the app's selection at the batch's end: each mounted row with a `selected` attribute
    /// is selected or not as it says; every other row keeps the table's selection (a row with no
    /// `selected`, a lazy list's places that are not mounted). With `single` the first row the
    /// app selects wins. Insertions and removals move the selected rows (AppKit).
    private func showSelected() {
        guard usesSelected else { return }
        let shown = table.selectedRowIndexes
        var want = shown
        var chosen: Int?
        for (row, n) in mountedRows() {
            switch n.attrs["selected"] {
            case "true"?:
                want.insert(row)
                if chosen == nil { chosen = row }
            case "false"?: want.remove(row)
            default: break
            }
        }
        if selectionMode == "none" {
            want = IndexSet()
        } else if selectionMode == "single", want.count > 1, let one = chosen ?? want.first {
            want = IndexSet(integer: one)
        }
        selectQuietly(want)
    }

    /// Select the table rows `rows`, which is not the user's change: the app hears nothing.
    private func selectQuietly(_ rows: IndexSet) {
        guard rows != table.selectedRowIndexes else { return }
        let was = quiet
        quiet = true
        table.selectRowIndexes(rows, byExtendingSelection: false)
        quiet = was
    }

    /// The table row and node of each mounted row that is not waiting for its outro.
    private func mountedRows() -> [(row: Int, node: Node)] {
        var mounted: [(row: Int, node: Node)] = []
        if windowed {
            for run in runs { if let n = run.node, !n.leaving { mounted.append((row: run.first, node: n)) } }
        } else {
            for (row, n) in rows.enumerated() where !n.leaving { mounted.append((row: row, node: n)) }
        }
        return mounted
    }

    /// The table rows of rows that wait for their outro, in order: they are no place.
    private func leavingRows() -> [Int] {
        if windowed { return runs.compactMap { $0.node?.leaving == true ? $0.first : nil } }
        return rows.indices.filter { rows[$0].leaving }
    }

    /// The places of the table rows `selected`, in order: the place of a row in the list from 0,
    /// which a row waiting for its outro does not count.
    func places(ofRows selected: IndexSet) -> [Int] {
        let leavers = leavingRows()
        var before = 0
        var places: [Int] = []
        for row in selected {
            while before < leavers.count, leavers[before] < row { before += 1 }
            if before < leavers.count, leavers[before] == row { continue }
            places.append(row - before)
        }
        return places
    }

    /// The place before which the gap above table row `row` is: the rows above it that do not
    /// wait for their outro.
    func place(ofGap row: Int) -> Int { row - leavingRows().filter { $0 < row }.count }

    /// The table row of `place`.
    func row(ofPlace place: Int) -> Int {
        var row = place
        for leaver in leavingRows() where leaver <= row { row += 1 }
        return row
    }

    /// Select table row `at` as a click does: alone; with `extend` (Shift, `multiple` only) also
    /// the rows from the last click to it; with `toggle` (Command, `multiple` only) it goes in or
    /// out of the selection.
    func select(row at: Int, extend: Bool = false, toggle: Bool = false) {
        guard selectionMode != "none" else { return }
        table.scrollRowToVisible(at)
        let several = selectionMode == "multiple"
        if several, extend, let from = anchorRow {
            table.selectRowIndexes(IndexSet(integersIn: min(from, at)...max(from, at)), byExtendingSelection: true)
            return
        }
        anchorRow = at
        if several, toggle, table.isRowSelected(at) {
            table.deselectRow(at)
            return
        }
        table.selectRowIndexes(IndexSet(integer: at), byExtendingSelection: several && toggle)
    }

    /// Select the row `n` as a click does (`select(row:extend:toggle:)`).
    func select(_ n: Node, extend: Bool = false, toggle: Bool = false) {
        guard let at = index(of: n) else { return }
        select(row: at, extend: extend, toggle: toggle)
    }

    /// Select the rows at `places` as the user does, a lazy list's places that are not mounted
    /// too (the spec's `host "select-rows"`).
    func select(places: [Int]) {
        guard selectionMode != "none" else { return }
        let rows = IndexSet(places.map(row(ofPlace:)).filter { $0 < table.numberOfRows })
        table.selectRowIndexes(rows, byExtendingSelection: false)
    }

    /// The table's `doubleAction`: a double click on a row activates it.
    @objc private func doubleClicked(_ sender: Any?) {
        let at = table.clickedRow
        if at >= 0 { _ = activate(rows: IndexSet(integer: at)) }
    }

    /// Return in the table: each selected row activates, in order. False when no mounted
    /// selected row hears `activate`, so the key goes on.
    func activateSelected() -> Bool { activate(rows: table.selectedRowIndexes) }

    /// `activate` at each mounted row of `rows` that hears it, in order; false when none does.
    func activate(rows: IndexSet) -> Bool {
        guard !host.applying, !halted else { return false }
        var sent = false
        for row in rows {
            guard let n = node(at: row), !n.leaving, n.listeners["activate"] != nil else { continue }
            host.dispatch("activate", at: n)
            sent = true
        }
        return sent
    }
}

/// The cell views the table has of one row, by the place of their column (0 alone for a list
/// without columns).
private struct HeldCells {
    let row: Node
    var byPlace: [Int: NSTableCellView] = [:]

    func holds(_ view: NSView) -> Bool { byPlace.values.contains { $0 === view } }
}

/// The rows in sight of a lazy list, as the range handler last heard them.
private struct RangeSeen: Equatable {
    let first: Int
    let end: Int
    let len: Int
    let pin: Int?
}

/// A lazy each's LAZY record (boink_engine.h): its table has `len` rows; places `start ..< end`
/// are mounted, and the row at `pin` when it is out of them.
struct LazyList {
    /// The block (64 bits) and slot that name the each in the engine's entries.
    let block: UInt64
    let slot: UInt32
    let len: Int
    let start: Int
    let end: Int
    let pin: Int?
    /// How many places the first row in sight moved in the write (scroll anchoring); 0 once used.
    var shift: Int
    /// The SUB record of the range handler (the `onrange`), if it has one.
    let range: UInt32?
    let initial: Int
    let overscan: Int
    let stripe: Int
}

extension Host {
    /// `boink_engine_lazy_range`: the lazy each mounts places `start ..< end`, as a window move.
    func lazyRange(_ lz: LazyList, start: Int, end: Int, view: Int) {
        if halted || applying { return }
        turn(.scroll) {
            boink_engine_lazy_range(lz.block, lz.slot, UInt32(start), UInt32(end), UInt32(view))
            return 1
        }
        drain()
    }

    /// `boink_engine_lazy_pin`: the row (its block handle) that holds the first responder, or none.
    func lazyPin(_ lz: LazyList, row: UInt64?) {
        if halted || applying { return }
        turn(.event) {
            boink_engine_lazy_pin(lz.block, lz.slot, row ?? noBlock)
            return 1
        }
        drain()
    }

    /// `boink_engine_lazy_find`: the place of the row with key `key`, or nil.
    func lazyFind(_ lz: LazyList, key: String) -> Int? {
        if halted || applying { return nil }
        let bytes = Array(key.utf8)
        var place = noHandle
        turn(.event, layout: false) {
            place = bytes.withUnsafeBufferPointer { boink_engine_lazy_find(lz.block, lz.slot, $0.baseAddress, $0.count) }
            return 1
        }
        return place == noHandle ? nil : Int(place)
    }

    /// The range event: the app's range handler (the SUB record named by the LAZY record) gets the
    /// rows in sight, "FIRST END LEN PINNED" (`-` for no pin).
    func lazyFire(_ lz: LazyList, _ data: String) {
        guard let sub = lz.range, !halted, !applying else { return }
        let bytes = Array(data.utf8)
        turn(.event) { bytes.withUnsafeBufferPointer { boink_engine_fire(lz.block, sub, $0.baseAddress, $0.count) } }
        drain()
    }

    /// `ctx.scroll_to!` (`SELECTOR\nk KEY ALIGN` or `SELECTOR\ni INDEX ALIGN`): the first lazy list at or
    /// in the first element that `SELECTOR` (`#id`, or an element's name) matches scrolls so that the row
    /// shows. A key that the list does not show does nothing.
    func scrollTo(_ text: String) {
        guard let nl = text.firstIndex(of: "\n") else { return }
        let selector = String(text[..<nl])
        let request = String(text[text.index(after: nl)...])
        guard let space = request.lastIndex(of: " "), request.count > 4, request.distance(from: request.startIndex, to: space) >= 2 else { return }
        let align = String(request[request.index(after: space)...])
        let what = String(request[request.index(request.startIndex, offsetBy: 2)..<space])
        func hit(_ n: Node) -> Bool {
            selector.hasPrefix("#") ? n.attrs["id"] == String(selector.dropFirst()) : n.name == Host.elementName(selector)
        }
        // The first lazy list at or in a match.
        func lazyIn(_ n: Node, _ inside: Bool) -> Node? {
            let here = inside || hit(n)
            if here, n.lazyEach != nil, n.view is ListBox { return n }
            for child in n.children {
                if let found = lazyIn(child, here) { return found }
            }
            return nil
        }
        // The first element that matches decides: its subtree is searched, then the search ends.
        func firstMatch(_ n: Node) -> Node? {
            if hit(n) { return n }
            for child in n.children {
                if let found = firstMatch(child) { return found }
            }
            return nil
        }
        var target: Node?
        if let match = firstMatch(root) { target = lazyIn(match, true) }
        guard let list = target, let lz = list.lazyEach, let box = list.view as? ListBox, lz.len > 0 else { return }
        let place: Int
        if request.hasPrefix("i") {
            place = min(Int(what) ?? 0, lz.len - 1)
        } else if request.hasPrefix("k") {
            guard let found = lazyFind(lz, key: what) else { return }
            place = found
        } else {
            return
        }
        box.scroll(toPlace: place, align: align)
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
