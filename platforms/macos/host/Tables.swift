// From roc-native-macos 0039172ee21a3c4ba0ce8ea326a69dbc15502186, UPL 1.0 (see platforms/macos/LICENSE-UPL)
// The columns of a `list` table (design 0010, step MC-S18): a `list` with `column` children
// has an NSTableColumn for each, with a header, and each row's children are its cells, one
// for each column in template order. `ColumnWidths` and `ColumnHeader` are upstream's
// `host/elements/ColumnWidths.swift` and `host/elements/ColumnHeader.swift`.
//
// The drag reorder of rows (step MC-S20), at the end of this file, is upstream's
// `host/elements/RowDrag.swift` for the rows of one list.
//
// Later steps hook in here: the selection model (S19, done) on `ListBox` (Lists.swift), an outline
// (S21, done: `OutlineBox`, Outline.swift) as a view of its own that takes `TableColumns` and
// `ColumnWidths` for its columns, and tiles (S22, done: `TilesBox`, Tiles.swift), which have no
// columns.

import AppKit
import BoinkEngine

extension Host {
    static let columnName = elementName("column")

    /// A `column` of a table: no view, the header of its `list`.
    static func isColumn(_ n: Node) -> Bool { n.name == columnName }

    /// A column's attribute changed: its list makes its header again at the batch's end
    /// (`ListBox.finish`). Called for the attributes of a node with no view (Applier.swift).
    func columnTouched(_ n: Node) {
        if Host.isColumn(n), n.parent?.view is ListBox { markChildren(n) }
    }

    /// A row's `selected` changed (MC-S19): its list shows the app's selection at the batch's
    /// end (`ListBox.finish`). Called for a row with a view or without one (Applier.swift); not
    /// when the table gives a row its views (`realize`), as the list read the value then.
    func rowSelectedTouched(_ n: Node, _ name: String) {
        if outlineRowTouched(n, name) { return }
        if tilesTouched(n, name) { return }  // Tiles.swift
        guard applying, name == "selected", n.name == Host.elementName("row"), let list = n.parent, let box = list.view as? ListBox else { return }
        box.usesSelected = true
        markChildren(list)
    }

    /// The attributes of a table that `applyAttr` does not handle. False: not one of them.
    func applyTableAttr(_ n: Node, _ name: String, _ value: String?) -> Bool {
        if outlineRowTouched(n, name) { return true }
        if tilesTouched(n, name) { return true }  // Tiles.swift
        if n.view is OutlineBox, ["sort", "autosave", "selection"].contains(name) {
            markChildren(n)
            return true
        }
        if name == "selected", n.name == Host.elementName("row"), n.parent?.view is ListBox {
            rowSelectedTouched(n, name)
            return true
        }
        guard n.view is ListBox, ["sort", "autosave", "selection", "reorder"].contains(name) else { return false }
        // `finish` reads them from the node, after the batch's columns.
        markChildren(n)
        return true
    }

    /// The list or outline that shows `row` as a row of a table with columns, or nil.
    func tableOf(row: Node) -> RowCells? {
        guard row.name == Host.elementName("row") else { return nil }
        if let box = row.parent?.view as? ListBox, box.columns != nil { return box }
        if let box = row.parent?.view as? OutlineBox, box.columns != nil { return box }
        return nil
    }
}

/// A table whose rows with columns show their children in the cells of the columns.
protocol RowCells: AnyObject {
    /// Row `row` changed: each cell the table has of it holds the row's child at its place again.
    func placeCells(_ row: Node)
}

/// Put `view` in `cell`, 4 points in from its edges; `align` (a column's `text-align`) puts it
/// at that edge (or the middle) when it is narrower than the column.
func holdInCell(_ view: NSView?, _ cell: NSTableCellView, align: String?) {
    for old in cell.subviews where old !== view { old.removeFromSuperview() }
    guard let view, view.superview !== cell else { return }
    view.removeFromSuperview()
    view.translatesAutoresizingMaskIntoConstraints = false
    cell.addSubview(view)
    appkitCount("constraints", 4)
    let leading = view.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 4)
    let trailing = view.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -4)
    var across = [leading, trailing]
    switch align {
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

/// The NSTableView of a `ListBox`: the columns that fill share the room again at each layout.
final class ListTable: NSTableView {
    weak var list: ListBox?

    override func layout() {
        list?.columns?.widths.shareUnlessDragged(in: self)
        super.layout()
    }

    /// Return or Enter with no modifier activates the selected rows (MC-S19), when one of them
    /// hears `activate`; any other key is the table's.
    override func keyDown(with event: NSEvent) {
        let returnKeys: Set<UInt16> = [36, 76]
        let plain = event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty
        if returnKeys.contains(event.keyCode), plain, list?.activateSelected() == true { return }
        super.keyDown(with: event)
    }
}

/// The columns of a table: the `column` nodes of its list, in template order (a column's
/// place, the `column` of `Input.SortEvent`), and the NSTableColumn of each. The user may show
/// them in another order and with other widths; AppKit keeps those under `autosave`.
final class TableColumns {
    let widths = ColumnWidths()
    /// The `column` nodes, in template order.
    private(set) var nodes: [Node] = []
    /// The table column of each node, in the same order.
    private var made: [NSTableColumn] = []
    /// The `width` word each column last had, so a batch does not undo the user's drag.
    private var widthWords: [ObjectIdentifier: String] = [:]
    private unowned let table: NSTableView
    unowned let host: Host
    /// The list element, which hears `sort`.
    private weak var list: Node?
    /// Set while the host sets the sort arrow, so the table's callback is not the user's.
    private var settingSort = false
    private var autosaved: String?

    init(table: NSTableView, host: Host) {
        self.table = table
        self.host = host
    }

    /// The `text-align` of the column at `place`, or nil.
    func textAlign(ofPlace place: Int) -> String? { place < nodes.count ? nodes[place].attrs["text-align"] : nil }

    /// The place of a table column among the columns, or nil.
    func place(of column: NSTableColumn?) -> Int? {
        guard let column else { return nil }
        return made.firstIndex { $0 === column }
    }

    /// Make the table's columns those of `owner`'s `column` children, with their attributes,
    /// and the sort arrow of its `sort`. True when the columns themselves changed: the table
    /// must load its rows again.
    func sync(_ owner: Node) -> Bool {
        list = owner
        let now = owner.children.filter(Host.isColumn)
        let same = now.count == nodes.count && zip(now, nodes).allSatisfy { $0 === $1 }
        if !same { rebuild(now) }
        for (place, n) in nodes.enumerated() { update(made[place], n, place) }
        applySort(owner.attrs["sort"])
        autosave(owner.attrs["autosave"])
        return !same
    }

    /// New columns: the old ones go, then one for each node.
    private func rebuild(_ now: [Node]) {
        for column in table.tableColumns { table.removeTableColumn(column) }
        widths.reset()
        widthWords = [:]
        nodes = now
        made = []
        for (place, n) in now.enumerated() {
            // The identifier is AppKit's autosave key: the column's `id`, else its title.
            let key = n.attrs["id"] ?? n.attrs["title"] ?? "column-\(place)"
            let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(key))
            made.append(column)
            table.addTableColumn(column)
        }
    }

    /// A column's header from its node's attributes.
    private func update(_ column: NSTableColumn, _ n: Node, _ place: Int) {
        let title = n.attrs["title"] ?? ""
        if column.title != title { column.title = title }
        column.headerCell.alignment = Host.textAlignment(n.attrs["text-align"] ?? "natural")
        column.headerToolTip = n.attrs["tooltip"].flatMap { $0.isEmpty ? nil : $0 }
        column.resizingMask = n.attrs["resizable"] == "false" ? [] : .userResizingMask
        let sortable = n.attrs["sortable"] != "false"
        if sortable != (column.sortDescriptorPrototype != nil) {
            column.sortDescriptorPrototype = sortable ? NSSortDescriptor(key: String(place), ascending: true) : nil
        }
        let word = n.attrs["width"] ?? "auto"
        if widthWords[ObjectIdentifier(n)] != word {
            widthWords[ObjectIdentifier(n)] = word
            setWidth(column, word)
        }
    }

    /// A column's `width` (`Mac.Length`): `fixed:N` is its opening width; the others take a
    /// share of the room the fixed columns leave, within their limits (`at-least`, `at-most`,
    /// `between`, `fill-at-least`, `fill-at-most`).
    private func setWidth(_ column: NSTableColumn, _ word: String) {
        let parts = word.split(separator: ":").map(String.init)
        var least = 16.0
        var most = Double(UInt32.max)
        var opening: Double?
        switch parts.first ?? "" {
        case "auto", "fill": break
        case "fixed" where parts.count == 2: opening = Double(Host.points(parts[1], "column width"))
        case "at-least" where parts.count == 2, "fill-at-least" where parts.count == 2: least = Double(Host.points(parts[1], "column width"))
        case "at-most" where parts.count == 2, "fill-at-most" where parts.count == 2: most = Double(Host.points(parts[1], "column width"))
        case "between" where parts.count == 3:
            least = Double(Host.points(parts[1], "column width"))
            most = Double(Host.points(parts[2], "column width"))
        default: fatal("column width \(word) is not in the grammar")
        }
        column.minWidth = CGFloat(least)
        column.maxWidth = CGFloat(max(most, least))
        column.width = CGFloat(opening ?? least)
        widths.declare(column.identifier, fills: opening == nil)
    }

    // MARK: Sort

    /// The sort arrow of `sort` (`none`, `asc:PLACE`, `desc:PLACE`): the app decides it.
    func applySort(_ word: String?) {
        var descriptors: [NSSortDescriptor] = []
        let parts = (word ?? "none").split(separator: ":").map(String.init)
        if parts.count == 2, parts[0] == "asc" || parts[0] == "desc", let place = Int(parts[1]), place >= 0, place < made.count {
            descriptors = [NSSortDescriptor(key: parts[1], ascending: parts[0] == "asc")]
        } else if parts != ["none"] {
            fatal("sort \(word ?? "") is not none, asc:COLUMN or desc:COLUMN of a column of the list")
        }
        let shown = table.sortDescriptors
        let same = shown.count == descriptors.count && zip(shown, descriptors).allSatisfy { $0.key == $1.key && $0.ascending == $1.ascending }
        if !same {
            settingSort = true
            table.sortDescriptors = descriptors
            settingSort = false
        }
        updateAccessibleSort()
    }

    /// The header's sort direction for VoiceOver, on the sorted column only.
    private func updateAccessibleSort() {
        let first = table.sortDescriptors.first
        for (place, column) in made.enumerated() where column.sortDescriptorPrototype != nil {
            var direction = NSAccessibilitySortDirection.unknown
            if let first, first.key == String(place) { direction = first.ascending ? .ascending : .descending }
            if column.headerCell.accessibilitySortDirection() != direction { column.headerCell.setAccessibilitySortDirection(direction) }
        }
    }

    /// The table's sort changed: a header click (or `pressColumn`). The arrow goes back to the
    /// app's `sort` and the list hears `sort` with the column and direction; the app's next
    /// batch moves the arrow if it sorts.
    func sortChanged() {
        guard !settingSort, let list else { return }
        let requested = table.sortDescriptors.first
        applySort(list.attrs["sort"])
        guard !host.applying, let requested, let key = requested.key, let place = Int(key) else { return }
        host.dispatch("sort", at: list, text: "\(requested.ascending ? "asc" : "desc"):\(place)")
    }

    /// A click on the header of `column`, as AppKit makes it: ascending, or descending when
    /// the table is sorted ascending by this column (the spec's `click` on a column header).
    func pressColumn(_ column: Node) {
        guard let place = nodes.firstIndex(where: { $0 === column }), let prototype = made[place].sortDescriptorPrototype, let key = prototype.key else { return }
        let current = table.sortDescriptors.first
        let flips = current?.key == key && current?.ascending == true
        table.sortDescriptors = [flips ? NSSortDescriptor(key: key, ascending: false) : prototype]
    }

    // MARK: Autosave

    /// `autosave="NAME"`: AppKit keeps the widths and the order of the columns in the user
    /// defaults under NAME. A test build never sets it, so a spec starts from the template's.
    private func autosave(_ name: String?) {
        guard let name, !name.isEmpty, autosaved != name else { return }
        autosaved = name
        #if !BOINK_TEST
        table.autosaveName = name
        table.autosaveTableColumns = true
        #endif
    }
}

/// Which columns of a table take the room that the others leave, and which have the width
/// that a person gave them. Upstream's, with Double in place of CGFloat in its collections
/// (a CGFloat in a Dictionary or an Array needs the CoreGraphics overlay, no link input).
final class ColumnWidths {
    private var filling: Set<NSUserInterfaceItemIdentifier> = []
    private var chosen: Set<NSUserInterfaceItemIdentifier> = []
    /// The width that each filling column got here.
    private var given: [NSUserInterfaceItemIdentifier: Double] = [:]
    private var isSharing = false

    func reset() {
        filling = []
        chosen = []
        given = [:]
    }

    /// A column that fills (takes a share of the room), or has the width the app gave it.
    func declare(_ identifier: NSUserInterfaceItemIdentifier, fills: Bool) {
        if fills && !chosen.contains(identifier) { filling.insert(identifier) } else { filling.remove(identifier) }
    }

    var sharesRoom: Bool { !filling.isEmpty }

    func fills(_ column: NSTableColumn) -> Bool { filling.contains(column.identifier) }

    func choose(_ identifier: NSUserInterfaceItemIdentifier) {
        chosen.insert(identifier)
        filling.remove(identifier)
        given.removeValue(forKey: identifier)
    }

    /// AppKit says this once at the end of a drag, and for each key press. False if the
    /// column only got its share of the room, of which AppKit can tell late.
    func resized(_ note: Notification, in table: NSTableView) -> Bool {
        guard let column = note.userInfo?["NSTableColumn"] as? NSTableColumn, given[column.identifier] != Double(column.width) else { return false }
        choose(column.identifier)
        share(in: table)
        return true
    }

    /// The columns keep still while a person drags an edge, because the edge would move
    /// away from the pointer.
    func shareUnlessDragged(in table: NSTableView) {
        if (table.headerView?.resizedColumn ?? -1) < 0 { share(in: table) }
    }

    private func share(in table: NSTableView) {
        guard sharesRoom, !isSharing, table.numberOfColumns > 0, let clip = table.enclosingScrollView?.contentView else { return }
        let columns = table.tableColumns
        let first = table.rect(ofColumn: 0), last = table.rect(ofColumn: columns.count - 1)
        var total = 0.0
        var taken = 0.0
        for column in columns {
            total += Double(column.width)
            if !fills(column) { taken += Double(column.width) }
        }
        // The spacing between the columns, and the margins of the table's style.
        let around = Double(first.minX + last.maxX) - total
        let open = columns.filter(fills)
        let limits = open.map { (least: Double($0.minWidth), most: Double($0.maxWidth)) }
        let widths = Self.shares(of: Double(clip.bounds.width) - around - taken, among: limits)
        isSharing = true
        defer { isSharing = false }
        var changed = false
        // AppKit would move the cells and the headings there over time.
        NSAnimationContext.beginGrouping()
        NSAnimationContext.current.duration = 0
        defer { NSAnimationContext.endGrouping() }
        for (column, width) in zip(open, widths) {
            given[column.identifier] = width
            guard Double(column.width) != width else { continue }
            column.width = CGFloat(width)
            changed = true
        }
        // AppKit makes the table narrower only when it tiles.
        if changed { table.tile() }
    }

    /// Equal shares in whole points. A column at one of its limits leaves the rest of its share
    /// to the others, or takes what it needs from them.
    static func shares(of room: Double, among limits: [(least: Double, most: Double)]) -> [Double] {
        var widths = [Double?](repeating: nil, count: limits.count)
        var room = max(0, room), count = limits.count
        while count > 0 {
            let share = room / Double(count)
            var excess = 0.0
            for (index, limit) in limits.enumerated() where widths[index] == nil {
                excess += min(limit.most, max(limit.least, share)) - share
            }
            // Settle only the columns whose limits decide it: the others may get another share.
            var settled = false
            for (index, limit) in limits.enumerated() where widths[index] == nil {
                let width: Double
                if excess >= 0, limit.least > share { width = limit.least }
                else if excess <= 0, limit.most < share { width = limit.most }
                else { continue }
                widths[index] = width
                room = max(0, room - width)
                count -= 1
                settled = true
            }
            if !settled { break }
        }
        var edge = 0.0
        let share = count > 0 ? room / Double(count) : 0
        return widths.map { width in
            if let width { return width }
            // Thirds of a point are not exact, and the last edge must not fall short.
            let start = (edge + 0.001).rounded(.down)
            edge += share
            return (edge + 0.001).rounded(.down) - start
        }
    }
}

/// The header of a table to which the app gave a background. AppKit draws all of it, on a
/// strip that is nearly white, or nearly black in dark mode. Here the strip takes the
/// table's colour and the titles, the lines and the arrow of the sorting stay. Upstream's,
/// as it is; a `list` has no background yet, so it draws as AppKit's until one does.
final class ColumnHeader: NSTableHeaderView {
    override func draw(_ dirtyRect: NSRect) {
        // The rows pass under the header, so a colour that lets them through stays AppKit's.
        guard let color = tableView?.backgroundColor, color.alphaComponent == 1, let context = NSGraphicsContext.current else {
            return super.draw(dirtyRect)
        }
        let isDark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        context.saveGraphicsState()
        defer { context.restoreGraphicsState() }
        context.cgContext.setFillColor(color.cgColor)
        context.cgContext.fill(dirtyRect)
        // In a light window the strip is white, or a light grey if the window is not active, which is
        // made white. It vanishes when multiplied. In a dark one it is grey, so it is taken away to
        // black, the titles made as much brighter, and both added to the list.
        context.cgContext.setBlendMode(isDark ? .plusLighter : .multiply)
        context.cgContext.beginTransparencyLayer(auxiliaryInfo: nil)
        super.draw(dirtyRect)
        if isDark {
            context.cgContext.setBlendMode(.plusDarker)
            context.cgContext.setFillColor(NSColor(white: 1 - Self.strip, alpha: 1).cgColor)
            context.cgContext.fill(dirtyRect)
            context.cgContext.setBlendMode(.colorDodge)
            context.cgContext.setFillColor(NSColor(white: Self.strip, alpha: 1).cgColor)
            context.cgContext.fill(dirtyRect)
        } else {
            context.cgContext.setBlendMode(.colorDodge)
            context.cgContext.setFillColor(NSColor(white: 1 - Self.paper, alpha: 1).cgColor)
            context.cgContext.fill(dirtyRect)
        }
        context.cgContext.endTransparencyLayer()
    }

    /// No grey of AppKit's strip in a dark window is lighter than this.
    private static let strip: CGFloat = 0.28
    /// No grey of the strip in a light window is darker than this.
    private static let paper: CGFloat = 0.94
}

// MARK: - Drag reorder (MC-S20)

/// What a dragged row puts on the pasteboard. The list keeps which rows the drag holds, so this
/// says nothing, and no other app can take it.
private final class LiftedRow: NSObject, NSPasteboardWriting {
    static let type = NSPasteboard.PasteboardType("boink.row")

    func writableTypes(for pasteboard: NSPasteboard) -> [NSPasteboard.PasteboardType] { [Self.type] }
    func pasteboardPropertyList(forType type: NSPasteboard.PasteboardType) -> Any? { NSNumber(value: 0) }
}

/// AppKit follows the pointer and draws the line between rows; the list hears which rows the
/// drag began with and where it ended, and sends `reorder` with both as places.
extension ListBox {
    /// The list has `reorder`: its rows can be dragged to another place in it.
    var reorders: Bool { table.registeredDraggedTypes.contains(LiftedRow.type) }

    func takesDrags(_ on: Bool) {
        guard on != reorders else { return }
        guard on else { return table.unregisterDraggedTypes() }
        table.registerForDraggedTypes([LiftedRow.type])
        table.setDraggingSourceOperationMask(.move, forLocal: true)
        table.setDraggingSourceOperationMask([], forLocal: false)
    }

    func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> (any NSPasteboardWriting)? {
        guard reorders, node(at: row)?.leaving != true else { return nil }
        return LiftedRow()
    }

    func tableView(_ tableView: NSTableView, draggingSession session: NSDraggingSession, willBeginAt point: NSPoint, forRowIndexes rows: IndexSet) {
        dragBegan(rows)
    }

    /// The drag takes the table rows `rows`: all selected rows when it began on one of them.
    func dragBegan(_ rows: IndexSet) {
        dragged = rows.map { (row: $0, node: node(at: $0)) }
    }

    func tableView(_ tableView: NSTableView, draggingSession session: NSDraggingSession, endedAt point: NSPoint, operation: NSDragOperation) {
        dragged = []
    }

    /// Rows go to another place in their own list only.
    private func takesRows(_ info: any NSDraggingInfo) -> Bool {
        reorders && (info.draggingSource as? ListTable) === table
    }

    func tableView(_ tableView: NSTableView, validateDrop info: any NSDraggingInfo, proposedRow row: Int,
                   proposedDropOperation operation: NSTableView.DropOperation) -> NSDragOperation {
        guard takesRows(info) else { return [] }
        if operation == .on {
            // A drop goes between rows: above or below the row the pointer is on.
            let isBelow = row >= 0 && table.convert(info.draggingLocation, from: nil).y > table.rect(ofRow: row).midY
            table.setDropRow(row < 0 ? table.numberOfRows : isBelow ? row + 1 : row, dropOperation: .above)
        }
        return .move
    }

    func tableView(_ tableView: NSTableView, acceptDrop info: any NSDraggingInfo, row: Int, dropOperation: NSTableView.DropOperation) -> Bool {
        guard takesRows(info), !host.applying, !halted, let owner else { return false }
        // A batch during the drag that put other rows where the dragged ones were ends it.
        guard dragged.allSatisfy({ node(at: $0.row) === $0.node }) else { return false }
        let from = places(ofRows: IndexSet(dragged.map { $0.row }))
        guard !from.isEmpty else { return false }
        let word = from.map(String.init).joined(separator: " ")
        host.dispatch("reorder", at: owner, text: "\(word)\t\(place(ofGap: row))")
        return true
    }
}
