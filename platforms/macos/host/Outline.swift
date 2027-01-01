// From roc-native-macos 0039172ee21a3c4ba0ce8ea326a69dbc15502186, UPL 1.0 (see platforms/macos/LICENSE-UPL)
// `outline` (design 0010, step MC-S21): an NSOutlineView whose rows are the element's `row`
// children. The app gives the rows it shows, in pre-order, each with its `depth`; a `branch`
// row has a disclosure triangle and is `open` or not. The app owns `open`: a click on the
// triangle, or Right and Left, sends `toggle` to the row, and the app's next batch opens or
// closes it and gives its children or takes them away. So the outline needs no lazy children.
// After upstream's `host/elements/Outline.swift`: the tree from the depths (`indexRows`), the
// data source over it, and a disclosure that asks the app (`shouldExpandItem` is false while
// the user asks, and true while the host opens a row the app opened).
//
// The selection, activate and columns are those of a `list` (Lists.swift, Tables.swift), with
// the outline's rows: a place is a row's place among the rows it shows, from 0.

import AppKit
import BoinkEngine

extension Host {
    static let outlineName = elementName("outline")

    /// The attributes of an outline row that its outline reads at the batch's end.
    static let outlineRowAttributes: Set<String> = ["depth", "branch", "open", "selected"]

    /// An attribute of an outline row changed, with or without its views: the outline reads
    /// the rows again at the batch's end (`OutlineBox.finish`). Not when the table gives a row
    /// its views (`realize`), as the outline read the value then. False: not one of them.
    func outlineRowTouched(_ n: Node, _ name: String) -> Bool {
        guard Host.outlineRowAttributes.contains(name), n.name == Host.elementName("row"), let outline = n.parent, outline.view is OutlineBox else { return false }
        if applying { markChildren(outline) }
        return true
    }
}

/// The NSOutlineView of an `OutlineBox`. Return activates the selected rows; Right and Left
/// ask the app to open or close them, and Left on a row that is not open selects its parent.
final class OutlineTable: NSOutlineView {
    weak var outline: OutlineBox?

    override func layout() {
        outline?.columns?.widths.shareUnlessDragged(in: self)
        super.layout()
    }

    override func keyDown(with event: NSEvent) {
        let plain = event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty
        if plain, let outline {
            switch event.keyCode {
            case 36, 76: if outline.activateSelected() { return }
            case 124: if outline.discloseSelected(open: true) { return }
            case 123: if outline.discloseSelected(open: false) { return }
            default: break
            }
        }
        super.keyDown(with: event)
    }
}

final class OutlineBox: Box, NSOutlineViewDataSource, NSOutlineViewDelegate, RowCells {
    /// A row as the outline read it.
    private struct Entry {
        let depth: Int
        let branch: Bool
        let open: Bool
    }

    let table = OutlineTable()
    unowned let host: Host
    /// The outline element, which hears `selectionchange` and `sort`.
    private(set) weak var owner: Node?
    /// The rows the outline shows, in order: its `row` children that do not wait for an outro.
    private(set) var rows: [Node] = []
    private var entries: [Entry] = []
    /// The place of each row.
    private var indexes: [ObjectIdentifier: Int] = [:]
    /// The children of each row, and the top rows under nil: AppKit's tree.
    private var children: [ObjectIdentifier?: [Node]] = [:]
    /// The cells the table has of each row, by the place of their column.
    private var cells: [ObjectIdentifier: OutlineCells] = [:]
    private(set) var columns: TableColumns?
    /// Set while the host changes the table, so its callbacks are not the user's.
    private var quiet = false
    private var selectionMode = "single"
    /// The table row of the last click without Shift: where a Shift click's range starts.
    private var anchorRow: Int?

    init(host: Host) {
        self.host = host
        super.init(frame: .zero)
        addRowColumn()
        table.outline = self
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

    required init?(coder: NSCoder) { fatal("OutlineBox is not archived") }

    /// The one column of an outline without `column` children: no header, as wide as the table.
    private func addRowColumn() {
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("row"))
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.outlineTableColumn = column
        table.headerView = nil
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
    }

    override func layout() {
        super.layout()
        columns?.widths.shareUnlessDragged(in: table)
    }

    // MARK: The rows

    /// The row that table row `i` shows, or nil.
    func node(at i: Int) -> Node? { i >= 0 ? table.item(atRow: i) as? Node : nil }

    /// The table row of row `n`, or nil.
    func index(of n: Node) -> Int? {
        let i = table.row(forItem: n)
        return i >= 0 ? i : nil
    }

    private func invalidRow(_ index: Int, _ detail: String) -> Never {
        fatal("outline \(owner?.id ?? 0): row \(index) \(detail)")
    }

    /// Read the rows and their tree from `owner`'s children: a row is the child of the last row
    /// before it of one depth less, which must be an open branch. True when the rows or the tree
    /// changed, so the table must load them again.
    private func indexRows(_ owner: Node) -> Bool {
        let now = owner.children.filter { ListBox.isRow($0) && !$0.leaving }
        var next: [Entry] = []
        var nextIndexes: [ObjectIdentifier: Int] = [:]
        var nextChildren: [ObjectIdentifier?: [Node]] = [:]
        var ancestors: [(row: Node, entry: Entry)] = []
        for (index, row) in now.enumerated() {
            let word = row.attrs["depth"] ?? "0"
            guard let depth = Int(word), depth >= 0, depth <= ancestors.count else {
                invalidRow(index, "has depth \(word): a row is at most one deeper than the row before it")
            }
            ancestors.removeLast(ancestors.count - depth)
            if let parent = ancestors.last, !(parent.entry.branch && parent.entry.open) {
                invalidRow(index, "is under a row that is not an open branch")
            }
            let entry = Entry(depth: depth, branch: row.attrs["branch"] == "true", open: row.attrs["open"] == "true")
            next.append(entry)
            nextIndexes[ObjectIdentifier(row)] = index
            nextChildren[ancestors.last.map { ObjectIdentifier($0.row) }, default: []].append(row)
            ancestors.append((row, entry))
        }
        let changed = now.count != rows.count || zip(now, rows).contains { $0 !== $1 } || zip(next, entries).contains { $0.depth != $1.depth }
        // A row that gains or loses its triangle and keeps its place is loaded again alone.
        let flipped: [Int] = changed ? [] : now.indices.filter { next[$0].branch != entries[$0].branch }
        rows = now
        entries = next
        indexes = nextIndexes
        children = nextChildren
        for i in flipped { table.reloadItem(rows[i]) }
        return changed
    }

    /// End the batch: the columns, the rows and their tree, the open rows, then the selection.
    func finish(_ owner: Node) {
        self.owner = owner
        quiet = true
        defer { quiet = false }
        let columnsChanged = syncColumns(owner)
        applySelectionMode(owner.attrs["selection"])
        // The rows the table selected, to select again after a reload moved them.
        let kept = table.selectedRowIndexes.compactMap(node(at:))
        if indexRows(owner) || columnsChanged {
            var gone: [ObjectIdentifier] = []
            for (key, entry) in cells where indexes[ObjectIdentifier(entry.row)] == nil { gone.append(key) }
            for key in gone { cells.removeValue(forKey: key) }
            table.reloadData()
        }
        // Parents come before their children, so each row to open is in the table when it opens.
        for (row, entry) in zip(rows, entries) where entry.branch && entry.open != table.isItemExpanded(row) {
            if entry.open { table.expandItem(row) } else { table.collapseItem(row) }
        }
        showSelected(keeping: kept)
    }

    // MARK: Data source and delegate

    private func key(_ item: Any?) -> ObjectIdentifier? { (item as? Node).map { ObjectIdentifier($0) } }

    private func entry(of item: Any) -> Entry? {
        guard let id = key(item), let index = indexes[id] else { return nil }
        return entries[index]
    }

    func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        children[key(item)]?.count ?? 0
    }

    func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        guard let siblings = children[key(item)], index >= 0, index < siblings.count else {
            fatal("outline \(owner?.id ?? 0): AppKit asked for a child that the outline does not have")
        }
        return siblings[index]
    }

    func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
        entry(of: item)?.branch ?? false
    }

    func outlineView(_ outlineView: NSOutlineView, shouldExpandItem item: Any) -> Bool {
        shouldDisclose(item, open: true)
    }

    func outlineView(_ outlineView: NSOutlineView, shouldCollapseItem item: Any) -> Bool {
        shouldDisclose(item, open: false)
    }

    /// The host opens and closes rows as the app says. A click on the triangle asks the app
    /// instead, after AppKit's gesture: its batch must not change the tree inside AppKit's call.
    private func shouldDisclose(_ item: Any, open: Bool) -> Bool {
        if quiet { return true }
        if let row = item as? Node {
            RunLoop.main.perform(inModes: [.common]) { [weak self] in _ = self?.ask(row, open: open) }
        }
        return false
    }

    /// `toggle` at `row` with `open`, when it is a branch that is not so already and it hears
    /// `toggle`. False: nothing sent.
    private func ask(_ row: Node, open: Bool) -> Bool {
        guard !host.applying, !halted, let index = indexes[ObjectIdentifier(row)], row.listeners["toggle"] != nil else { return false }
        let entry = entries[index]
        guard entry.branch, entry.open != open else { return false }
        host.dispatch("toggle", at: row, flag: open)
        return true
    }

    /// Right (`open`) or Left at the selected rows: each branch that is not so already asks the
    /// app. Left with none to close selects the parent of the first selected row. False when no
    /// row is selected, so the key goes on.
    func discloseSelected(open: Bool) -> Bool {
        let selected = table.selectedRowIndexes
        guard !selected.isEmpty, !host.applying, !halted else { return false }
        var asked = false
        for at in selected {
            if let row = node(at: at), ask(row, open: open) { asked = true }
        }
        if !open, !asked, let first = selected.first, let row = node(at: first), let parent = table.parent(forItem: row) {
            let at = table.row(forItem: parent)
            if at >= 0 { select(row: at) }
        }
        return true
    }

    func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
        guard let row = item as? Node else { return nil }
        let place = columns?.place(of: tableColumn) ?? 0
        let id = ObjectIdentifier(row)
        if let held = cells[id]?.byPlace[place] { return held }
        if row.view == nil { host.realize(row) }
        let cell = NSTableCellView()
        holdInCell(cellView(of: row, place), cell, align: columns?.textAlign(ofPlace: place))
        if columns != nil { cell.menu = row.view?.menu }
        cells[id, default: OutlineCells(row: row)].byPlace[place] = cell
        return cell
    }

    /// What the cell of row `n` at column `place` shows: the row's view, or with columns the
    /// row's child at that place (nil past its last child: an empty cell).
    private func cellView(of n: Node, _ place: Int) -> NSView? {
        guard columns != nil else { return n.view }
        let views = host.childViews(n)
        return place < views.count ? views[place] : nil
    }

    /// A row with columns changed: each cell the table has of it holds the child at its place again.
    func placeCells(_ row: Node) {
        guard let held = cells[ObjectIdentifier(row)] else { return }
        for (place, cell) in held.byPlace {
            holdInCell(cellView(of: row, place), cell, align: columns?.textAlign(ofPlace: place))
            cell.menu = row.view?.menu
        }
    }

    // MARK: Columns (Tables.swift)

    /// The columns from the outline's `column` children, as a list's: the first is the one that
    /// shows the triangles. True when they changed, so the rows load again.
    private func syncColumns(_ owner: Node) -> Bool {
        let hasColumns = owner.children.contains(where: Host.isColumn)
        if columns != nil, !hasColumns {
            for column in table.tableColumns { table.removeTableColumn(column) }
            addRowColumn()
            hasHorizontalScroller = false
            columns = nil
            cells.removeAll()
            return true
        }
        if columns == nil {
            guard hasColumns else { return false }
            columns = TableColumns(table: table, host: host)
            table.headerView = ColumnHeader()
            table.columnAutoresizingStyle = .noColumnAutoresizing
            table.allowsColumnReordering = true
            hasHorizontalScroller = true
        }
        guard let columns, columns.sync(owner) else { return false }
        table.outlineTableColumn = table.tableColumns.first
        cells.removeAll()
        return true
    }

    /// A click on the header of `column` (the spec's `click`).
    func pressColumn(_ column: Node) { columns?.pressColumn(column) }

    func outlineView(_ outlineView: NSOutlineView, sortDescriptorsDidChange oldDescriptors: [NSSortDescriptor]) {
        columns?.sortChanged()
    }

    func outlineViewColumnDidResize(_ note: Notification) {
        guard !quiet, let columns else { return }
        _ = columns.widths.resized(note, in: table)
    }

    // MARK: Selection and activate (as ListBox, MC-S19)

    func outlineView(_ outlineView: NSOutlineView, shouldSelectItem item: Any) -> Bool { selectionMode != "none" }

    func outlineViewSelectionDidChange(_ note: Notification) {
        guard !quiet, !host.applying, !halted else { return }
        // The places as the user left them, before the `select` handler's batch.
        var told: String?
        if let owner, owner.listeners["selectionchange"] != nil {
            told = places(ofRows: table.selectedRowIndexes).map(String.init).joined(separator: " ")
        }
        if let row = node(at: table.selectedRow) { host.dispatch("select", at: row) }
        if let owner, let told { host.dispatch("selectionchange", at: owner, text: told) }
    }

    /// The places of the table rows `selected`, in order.
    func places(ofRows selected: IndexSet) -> [Int] {
        selected.compactMap { node(at: $0).flatMap { indexes[ObjectIdentifier($0)] } }
    }

    /// `selection`: the user may select no row, one or several.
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

    /// Show the app's selection: the rows in `kept` (the table's selection before the batch)
    /// stay selected where they still are, then each row with a `selected` is selected or not
    /// as it says. With `single` the first row the app selects wins.
    private func showSelected(keeping kept: [Node]) {
        var want = IndexSet(kept.compactMap(index(of:)))
        var chosen: Int?
        for row in rows {
            guard let at = index(of: row) else { continue }
            switch row.attrs["selected"] {
            case "true"?:
                want.insert(at)
                if chosen == nil { chosen = at }
            case "false"?: want.remove(at)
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

    /// Select table row `at` as a click does (`ListBox.select(row:extend:toggle:)`).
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

    func select(_ n: Node, extend: Bool = false, toggle: Bool = false) {
        guard let at = index(of: n) else { return }
        select(row: at, extend: extend, toggle: toggle)
    }

    /// Select the rows at `places` as the user does (the spec's `host "select-rows"`).
    func select(places: [Int]) {
        guard selectionMode != "none" else { return }
        let picked = places.compactMap { $0 < rows.count ? index(of: rows[$0]) : nil }
        table.selectRowIndexes(IndexSet(picked), byExtendingSelection: false)
    }

    /// The table's `doubleAction`: a double click on a row activates it.
    @objc private func doubleClicked(_ sender: Any?) {
        let at = table.clickedRow
        if at >= 0 { _ = activate(rows: IndexSet(integer: at)) }
    }

    /// Return: each selected row activates, in order. False when none hears `activate`.
    func activateSelected() -> Bool { activate(rows: table.selectedRowIndexes) }

    /// `activate` at each row of `rows` that hears it, in order; false when none does.
    func activate(rows: IndexSet) -> Bool {
        guard !host.applying, !halted else { return false }
        var sent = false
        for at in rows {
            guard let n = node(at: at), n.listeners["activate"] != nil else { continue }
            host.dispatch("activate", at: n)
            sent = true
        }
        return sent
    }
}

/// The cell views the table has of one row, by the place of their column.
private struct OutlineCells {
    let row: Node
    var byPlace: [Int: NSTableCellView] = [:]
}
