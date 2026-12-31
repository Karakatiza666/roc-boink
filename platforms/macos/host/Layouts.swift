// From roc-native-macos 0039172ee21a3c4ba0ce8ea326a69dbc15502186, UPL 1.0 (see platforms/macos/LICENSE-UPL)
// The layouts whose children AppKit has no container for: `flow` (lines that wrap) and `grid`
// (equal columns). `FlowLayout` says where each child goes, from the sizes of the children;
// `FlowView` holds the children there with constraints, inside the Auto Layout of the window.
// `form-grid` (upstream `Grid.swift`) is an NSGridView, `FormGridView`.

import AppKit

/// Placement in lines, in the reading order, from the leading edge.
struct FlowLayout {
    enum Alignment: String {
        case leading, center, trailing

        var fraction: Double {
            switch self {
            case .leading: return 0
            case .center: return 0.5
            case .trailing: return 1
            }
        }
    }

    enum Mode {
        case wrap
        case fixedColumns(Int)
        case autoFill(Double)
    }

    struct Frame {
        var x = 0.0
        var y = 0.0
        var width = 0.0
        var height = 0.0
    }

    var mode: Mode
    var alignment = Alignment.leading
    var spacingX = 8.0
    var spacingY = 8.0
    var top = 0.0
    var leading = 0.0
    var bottom = 0.0
    var trailing = 0.0

    /// The width of each column of a grid `width` wide, or nil for a flow.
    func columnWidth(width: Double) -> Double? {
        guard let columns = columns(width: width) else { return nil }
        return max(0, (innerWidth(width) - Double(columns - 1) * spacingX) / Double(columns))
    }

    private func innerWidth(_ width: Double) -> Double { max(0, width - leading - trailing) }

    private func columns(width: Double) -> Int? {
        switch mode {
        case .wrap: return nil
        case let .fixedColumns(count): return count
        case let .autoFill(minWidth):
            let fit = ((innerWidth(width) + spacingX) / (minWidth + spacingX)).rounded(.down)
            return max(1, Int(exactly: fit) ?? 1)
        }
    }

    /// Where `sizes`, the natural sizes of the children, go in a flow or grid `width` wide, and
    /// the height they take. In a grid each child is as wide as its column.
    func place(width: Double, sizes: [(width: Double, height: Double)]) -> (frames: [Frame], height: Double) {
        let inner = innerWidth(width)
        let columns = columns(width: width)
        let column = columnWidth(width: width)
        var frames: [Frame] = []
        frames.reserveCapacity(sizes.count)
        var start = 0
        var y = top
        var lineWidth = 0.0
        var lineHeight = 0.0

        func finishLine(_ end: Int) {
            let offset = leading + (inner - lineWidth) * alignment.fraction
            for i in start..<end { frames[i].x += offset }
            start = end
            y += lineHeight + spacingY
            lineWidth = 0
            lineHeight = 0
        }

        for i in sizes.indices {
            let childWidth = column ?? min(sizes[i].width, inner)
            if i > start, columns == nil, lineWidth + spacingX + childWidth > inner { finishLine(i) }
            let x = i > start ? lineWidth + spacingX : 0
            frames.append(Frame(x: x, y: y, width: childWidth, height: sizes[i].height))
            lineWidth = x + childWidth
            lineHeight = max(lineHeight, sizes[i].height)
            if let columns, i - start + 1 == columns { finishLine(i + 1) }
        }
        if start < sizes.count { finishLine(sizes.count) }
        return (frames, y + bottom - (sizes.isEmpty ? 0 : spacingY))
    }
}

/// `ui-flow` and `ui-grid`: the children in lines. It has no width of its own; its height
/// follows from the width its stack or frame gives it.
final class FlowView: NSView {
    var rules: FlowLayout { didSet { needsLayout = true } }
    let isGrid: Bool
    private var items: [Item] = []
    private var height = 0.0

    /// A child and the constraints that place it.
    private struct Item {
        let view: NSView
        let x: NSLayoutConstraint
        let y: NSLayoutConstraint
        /// The width of a grid cell, or of a child wider than its line.
        let width: NSLayoutConstraint
    }

    init(grid: Bool) {
        isGrid = grid
        rules = FlowLayout(mode: grid ? .autoFill(220) : .wrap)
        super.init(frame: .zero)
        // A control's shadow lies outside its frame.
        clipsToBounds = false
        // In a horizontal stack it takes the room that the other children leave.
        setContentHuggingPriority(.init(1), for: .horizontal)
    }

    required init?(coder: NSCoder) { fatal("FlowView is not archived") }

    nonisolated override var isFlipped: Bool { true }

    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: height)
    }

    /// Hold exactly `views`, in this order, which is also the order of the subviews (the key
    /// view loop and accessibility). A child that keeps its place is not taken out, so it keeps
    /// the focus.
    func hold(_ views: [NSView]) {
        needsLayout = true
        if items.map(\.view) == views { return }
        var old = items
        items = []
        for item in old where !views.contains(item.view) {
            item.width.isActive = false
            // A child that moved to another container is not removed from it.
            if item.view.superview === self { item.view.removeFromSuperview() }
        }
        old.removeAll { $0.view.superview !== self }
        for (i, view) in views.enumerated() {
            if i < subviews.count, subviews[i] === view, let kept = old.first(where: { $0.view === view }) {
                items.append(kept)
                continue
            }
            // Taken out, a view drops its constraints to this one.
            if view.superview === self { view.removeFromSuperview() }
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view, positioned: i == 0 ? .below : .above, relativeTo: i == 0 ? nil : subviews[i - 1])
            items.append(attach(view))
        }
    }

    private func attach(_ view: NSView) -> Item {
        let x = view.leadingAnchor.constraint(equalTo: leadingAnchor)
        let y = view.topAnchor.constraint(equalTo: topAnchor)
        // Below required, so a child's own `width` wins.
        let width = view.widthAnchor.constraint(equalToConstant: 0)
        width.priority = .init(999)
        NSLayoutConstraint.activate([x, y])
        appkitCount("constraints", 2)
        return Item(view: view, x: x, y: y, width: width)
    }

    override func layout() {
        place()
        super.layout()
    }

    /// Set each child's constraints for the current width. Nothing changes on a second pass at
    /// the same width, so the layout settles.
    private func place() {
        let width = Double(bounds.size.width)
        // No width yet: a child cannot be measured for a line.
        if width <= 0 { return }
        let column = rules.columnWidth(width: width)
        let shown = items.filter { !$0.view.isHidden }
        let sizes = shown.map { item in size(of: item, column: column, width: width) }
        let placed = rules.place(width: width, sizes: sizes)
        for (item, frame) in zip(shown, placed.frames) {
            if Double(item.x.constant) != frame.x { item.x.constant = frame.x }
            if Double(item.y.constant) != frame.y { item.y.constant = frame.y }
        }
        if placed.height != height {
            height = placed.height
            invalidateIntrinsicContentSize()
        }
    }

    /// The natural size of a child, after it has the width of its cell.
    private func size(of item: Item, column: Double?, width: Double) -> (width: Double, height: Double) {
        if let column {
            setWidth(item, column)
            let fit = item.view.fittingSize
            return (column, Double(fit.height))
        }
        item.width.isActive = false
        var fit = item.view.fittingSize
        let room = max(0, width - rules.leading - rules.trailing)
        // A child wider than a line gets the line's width, and a height for it.
        if Double(fit.width) > room {
            setWidth(item, room)
            fit = item.view.fittingSize
        }
        return (min(Double(fit.width), room), Double(fit.height))
    }

    private func setWidth(_ item: Item, _ width: Double) {
        if Double(item.width.constant) != width { item.width.constant = width }
        if !item.width.isActive { item.width.isActive = true }
    }
}

/// `ui-form-grid`: each `ui-form-row` is a row, its children the cells. The first column is
/// trailing, the others leading. In a row with fewer cells than the grid has columns, the last
/// cell takes the rest of the row.
final class FormGridView: NSGridView {
    /// The views of each row, as the grid holds them.
    private var held: [[NSView]] = []
    /// Top, leading, bottom, trailing (Doubles, as `StoredSize`).
    private var sides = [0.0, 0, 0, 0] { didSet { pad() } }
    var padding: NSEdgeInsets {
        get { NSEdgeInsets(top: sides[0], left: sides[1], bottom: sides[2], right: sides[3]) }
        set { sides = [Double(newValue.top), Double(newValue.left), Double(newValue.bottom), Double(newValue.right)] }
    }

    static func make() -> FormGridView {
        let grid = FormGridView(frame: .zero)
        grid.rowSpacing = 8
        grid.columnSpacing = 8
        grid.rowAlignment = .firstBaseline
        return grid
    }

    /// Hold exactly `rows`. A row that stays is not taken out, so its cells keep the focus.
    func hold(_ rows: [[NSView]]) {
        let columns = rows.map(\.count).max() ?? 0
        let old = held.flatMap { $0 }
        // A merged cell cannot be split: with another number of columns every row is made again.
        let remake = columns != numberOfColumns
        for i in held.indices.reversed() where remake || !rows.contains(held[i]) {
            removeRow(at: i)
            held.remove(at: i)
        }
        let kept = rows.flatMap { $0 }
        for view in old where !kept.contains(view) && view.superview === self { view.removeFromSuperview() }
        while numberOfColumns > columns { removeColumn(at: numberOfColumns - 1) }
        while numberOfColumns < columns { addColumn(with: []) }
        for (i, row) in rows.enumerated() {
            if i < held.count, held[i] == row { continue }
            if let j = held.indices.first(where: { $0 > i && held[$0] == row }) {
                moveRow(at: j, to: i)
                held.insert(held.remove(at: j), at: i)
                continue
            }
            let added = insertRow(at: i, with: row)
            if !row.isEmpty, row.count < columns {
                added.mergeCells(in: NSRange(location: row.count - 1, length: columns - row.count + 1))
            }
            held.insert(row, at: i)
        }
        for i in 0..<numberOfColumns { column(at: i).xPlacement = i == 0 ? .trailing : .leading }
        pad()
    }

    /// NSGridView has no insets: the outer rows and columns take the padding.
    private func pad() {
        for i in 0..<numberOfColumns {
            column(at: i).leadingPadding = i == 0 ? padding.left : 0
            column(at: i).trailingPadding = i == numberOfColumns - 1 ? padding.right : 0
        }
        for i in 0..<numberOfRows {
            row(at: i).topPadding = i == 0 ? padding.top : 0
            row(at: i).bottomPadding = i == numberOfRows - 1 ? padding.bottom : 0
        }
    }
}

extension Host {
    static let formRowName = elementName("form-row")

    /// Make `grid`'s rows and cells those of its node's rows. A cell with a filling `width`
    /// is as wide as its column.
    func arrangeFormGrid(_ grid: FormGridView, _ owner: Node) {
        let rows = owner.children.filter { $0.name == Host.formRowName }
            .map { row in row.children.compactMap { $0.name == nil ? nil : shownNode($0) } }
        grid.hold(rows.map { $0.compactMap(\.view) })
        for cell in rows.flatMap({ $0 }) {
            guard let view = cell.view else { continue }
            let width = cell.attrs["width"] ?? "auto"
            grid.cell(for: view)?.xPlacement = Host.stretches(width) ? .fill : .inherited
            // An editable field has no width of its own, so its column has none from it.
            if (cell.control as? NSTextField)?.isEditable == true {
                let wanted: CGFloat? = width == "auto" || Host.stretches(width) ? 200 : nil
                setSize(view, "width-form", wanted, priority: .defaultLow)
            }
        }
    }

    /// The attributes of a `flow`, `grid` or `form-grid`. False for any other element or
    /// attribute.
    func applyLayoutAttr(_ n: Node, _ name: String, _ value: String?) -> Bool {
        if let grid = n.view as? FormGridView { return applyFormGridAttr(grid, name, value) }
        guard let flow = n.view as? FlowView else { return false }
        switch name {
        case "spacing":
            let points = Double(Host.points(value ?? "8", name))
            flow.rules.spacingX = points
            if flow.isGrid { flow.rules.spacingY = points }
        case "line-spacing":
            flow.rules.spacingY = Double(Host.points(value ?? "8", name))
        case "padding":
            let insets = Host.insets(value ?? "0 0 0 0")
            flow.rules.top = Double(insets.top)
            flow.rules.leading = Double(insets.left)
            flow.rules.bottom = Double(insets.bottom)
            flow.rules.trailing = Double(insets.right)
        case "align":
            // `fill` has no meaning for lines of natural widths: as `leading`.
            let word = value == "fill" ? "leading" : value ?? "leading"
            guard let alignment = FlowLayout.Alignment(rawValue: word) else { fatal("flow align \(word) is not leading, center or trailing") }
            flow.rules.alignment = alignment
        case "columns":
            flow.rules.mode = Host.gridMode(value ?? "at-least:220")
        default:
            return false
        }
        return true
    }

    private func applyFormGridAttr(_ grid: FormGridView, _ name: String, _ value: String?) -> Bool {
        switch name {
        case "spacing":
            let points = Host.points(value ?? "8", name)
            grid.rowSpacing = points
            grid.columnSpacing = points
        case "padding":
            grid.padding = Host.insets(value ?? "0 0 0 0")
        default:
            return false
        }
        return true
    }

    /// `fixed:N` or `at-least:POINTS`.
    static func gridMode(_ word: String) -> FlowLayout.Mode {
        let parts = word.split(separator: ":").map(String.init)
        guard parts.count == 2, let count = UInt32(parts[1]), count > 0 else {
            fatal("grid columns \(word) must be a positive count or minimum width")
        }
        switch parts[0] {
        case "fixed": return .fixedColumns(Int(count))
        case "at-least": return .autoFill(Double(count))
        default: fatal("grid columns \(word) is not fixed or at-least")
        }
    }
}
