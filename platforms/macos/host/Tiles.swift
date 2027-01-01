// From roc-native-macos 0039172ee21a3c4ba0ce8ea326a69dbc15502186, UPL 1.0 (see platforms/macos/LICENSE-UPL)
// `tiles` (design 0010, step MC-S22): an NSCollectionView with a flow layout whose items are the
// element's `row` children, one tile each, `tile-width` by `tile-height` points. After upstream's
// `host/elements/Tiles.swift`: the tile with its selection behind the content (`TileView`,
// `TileSelection`), the item, the clip view that keeps one tile wide, the collection that takes
// Return and the double click, and the arithmetic of the tiles in view (`columns`,
// `visibleBand`, `scroll(toPlace:)`).
//
// The selection, activate and lazy each are those of a `list` (Lists.swift): a place is a tile's
// index among the items, from 0. A lazy each has one item for each place; a place that is not
// mounted is an empty tile, and the tiles ask the engine for the places in view
// (`boink_engine_lazy_range`). Tiles have no row animations, no focus pin and no drag reorder.

import AppKit

extension Host {
    static let tilesName = elementName("tiles")

    /// An attribute of tiles, or a tile's `selected` with or without its views: the tiles read
    /// it at the batch's end (`TilesBox.finish`). False: not one of them.
    func tilesTouched(_ n: Node, _ name: String) -> Bool {
        if let box = n.view as? TilesBox, TilesBox.ownAttributes.contains(name) {
            if name == "aria-label" { box.collection.setAccessibilityLabel(Host.accessibleName(n.attrs[name])) }
            markChildren(n)
            return true
        }
        guard name == "selected", n.name == Host.elementName("row"), let tiles = n.parent, tiles.view is TilesBox else { return false }
        if applying { markChildren(tiles) }
        return true
    }
}

/// The selection of a tile, behind its content. It reaches into the gaps around the tile.
private final class TileSelection: NSView {
    weak var tiles: TilesBox?

    init() {
        super.init(frame: .zero)
        autoresizingMask = [.width, .height]
    }

    required init?(coder: NSCoder) { fatal("TileSelection is not archived") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    // AppKit draws no selection in a collection. As in Finder and Photos, the content keeps its
    // colours on a grey ground, and a ring shows that the tiles have the keyboard.
    override func draw(_ dirtyRect: NSRect) {
        let radius = min(8, bounds.width / 4, bounds.height / 4)
        NSColor.unemphasizedSelectedContentBackgroundColor.setFill()
        NSBezierPath(roundedRect: bounds, xRadius: radius, yRadius: radius).fill()
        guard let tiles, tiles.hasFocus else { return }
        let line: CGFloat = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast ? 3 : 2
        let inner = max(0, radius - line / 2)
        let ring = NSBezierPath(roundedRect: bounds.insetBy(dx: line / 2, dy: line / 2), xRadius: inner, yRadius: inner)
        ring.lineWidth = line
        NSColor.controlAccentColor.setStroke()
        ring.stroke()
    }
}

/// The view of one item: the row's view (its content), and the selection behind it.
private final class TileView: NSView {
    weak var tiles: TilesBox?
    var selected = false {
        didSet {
            if selected != oldValue {
                showSelection()
                setAccessibilitySelected(selected)
            }
        }
    }
    private let selection = TileSelection()
    /// What the app put in the tile.
    var content: NSView? { subviews.first { $0 !== selection } }

    override var isFlipped: Bool { true }

    /// Show `view` (a row's view; nil: an empty tile, a place that is not mounted) filling the tile.
    func hold(_ view: NSView?) {
        for old in subviews where old !== selection && old !== view { old.removeFromSuperview() }
        selection.tiles = tiles
        defer { showSelection() }
        guard let view, view.superview !== self else { return }
        view.removeFromSuperview()
        view.translatesAutoresizingMaskIntoConstraints = false
        addSubview(view)
        appkitCount("constraints", 4)
        NSLayoutConstraint.activate([
            view.topAnchor.constraint(equalTo: topAnchor),
            view.bottomAnchor.constraint(equalTo: bottomAnchor),
            view.leadingAnchor.constraint(equalTo: leadingAnchor),
            view.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
    }

    func showSelection() {
        guard selected, let tiles = selection.tiles else { return selection.removeFromSuperview() }
        let room = CGFloat(tiles.selectionRoom)
        selection.frame = bounds.insetBy(dx: -room, dy: -room)
        selection.needsDisplay = true
        if selection.superview !== self { addSubview(selection, positioned: .below, relativeTo: content) }
    }
}

private final class TileItem: NSCollectionViewItem {
    /// The row the item shows, or nil (a place that is not mounted).
    weak var row: Node?

    override func loadView() {
        let tile = TileView()
        // The selection reaches out of the tile.
        tile.clipsToBounds = false
        tile.setAccessibilityElement(true)
        tile.setAccessibilityRole(.cell)
        view = tile
    }

    override var isSelected: Bool {
        didSet { (view as? TileView)?.selected = isSelected }
    }
}

/// The clip view of tiles: at least one tile wide, as the flow layout checks the width of the
/// clip view while the frame changes.
private final class TileClip: NSClipView {
    var minimumWidth = 2.0

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(NSSize(width: max(CGFloat(minimumWidth), newSize.width), height: newSize.height))
    }
}

/// The NSCollectionView of a `TilesBox`. Return activates the selected tiles, a double click the
/// tile under the pointer.
final class TileCollection: NSCollectionView {
    weak var tiles: TilesBox?
    override var isFlipped: Bool { true }

    override func becomeFirstResponder() -> Bool {
        guard super.becomeFirstResponder() else { return false }
        tiles?.showFocus()
        return true
    }

    override func resignFirstResponder() -> Bool {
        guard super.resignFirstResponder() else { return false }
        tiles?.showFocus()
        return true
    }

    override func keyDown(with event: NSEvent) {
        let plain = event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty
        if plain, event.keyCode == 36 || event.keyCode == 76, tiles?.activateSelected() == true { return }
        super.keyDown(with: event)
    }

    override func mouseDown(with event: NSEvent) {
        super.mouseDown(with: event)
        guard event.clickCount == 2, let at = indexPathForItem(at: convert(event.locationInWindow, from: nil))?.item else { return }
        _ = tiles?.activate(places: [at])
    }
}

final class TilesBox: Box, NSCollectionViewDataSource, NSCollectionViewDelegate {
    /// The attributes of the tiles element that `finish` reads.
    static let ownAttributes: Set<String> = ["selection", "tile-width", "tile-height", "spacing", "aria-label"]
    private static let itemID = NSUserInterfaceItemIdentifier("tile")
    /// The most room that a selected tile has around its content.
    private static let mostRoom: CGFloat = 4

    let collection = TileCollection()
    private let clip = TileClip()
    private let flow = NSCollectionViewFlowLayout()
    unowned let host: Host
    /// The tiles element, which hears `selectionchange`.
    private(set) weak var owner: Node?
    /// The mounted tiles that do not wait for an outro, by place, and the place of each.
    private var byPlace: [Int: Node] = [:]
    private var places: [ObjectIdentifier: Int] = [:]
    /// The number of items: a lazy each's length, else the mounted tiles.
    private(set) var total = 0
    /// Room around a selected tile's content, in the gaps between the tiles.
    fileprivate private(set) var selectionRoom = 0.0
    /// The tiles on one line, as of the last layout.
    private(set) var perLine = 1
    /// Set while the host changes the collection, so its callbacks are not the user's.
    private var quiet = false
    private var selectionMode = "single"
    /// The place of the last click without Shift: where a Shift click's range starts.
    private var anchorPlace: Int?
    /// The places of the selection the app last heard or set: a user change sends them once.
    private var told: [Int] = []
    private var tellQueued = false
    private var reportQueued = false
    /// A lazy each: the range event last sent ("FIRST END LEN PIN").
    private var sentRange: String?

    var windowed: Bool { owner?.lazyEach != nil }

    init(host: Host) {
        self.host = host
        super.init(frame: .zero)
        contentView = clip
        flow.itemSize = NSSize(width: 96, height: 96)
        collection.tiles = self
        collection.collectionViewLayout = flow
        collection.dataSource = self
        collection.delegate = self
        collection.register(TileItem.self, forItemWithIdentifier: TilesBox.itemID)
        collection.isSelectable = true
        collection.allowsEmptySelection = true
        documentView = collection
        hasVerticalScroller = true
        autohidesScrollers = true
        borderType = .bezelBorder
    }

    required init?(coder: NSCoder) { fatal("TilesBox is not archived") }

    // MARK: Size of the tiles

    /// `tile-width`, `tile-height` and `spacing`: the flow layout's item size, the gaps, and half
    /// a gap around the tiles. The layout is made again only when one changed.
    private func configure(_ owner: Node) {
        let width = Host.points(owner.attrs["tile-width"] ?? "96", "tile-width")
        let height = Host.points(owner.attrs["tile-height"] ?? "96", "tile-height")
        guard width > 0, height > 0 else { fatal("tiles \(owner.id ?? 0): a tile is \(Double(width)) by \(Double(height)) points; both must be more than 0") }
        let spacing = Host.points(owner.attrs["spacing"] ?? "8", "spacing")
        let size = NSSize(width: width, height: height)
        guard flow.itemSize != size || flow.minimumInteritemSpacing != spacing else { return }
        let edge = spacing / 2
        flow.itemSize = size
        flow.minimumInteritemSpacing = spacing
        flow.minimumLineSpacing = spacing
        flow.sectionInset = NSEdgeInsets(top: edge, left: edge, bottom: edge, right: edge)
        selectionRoom = Double(min(TilesBox.mostRoom, edge))
        // The scroll view crops a clip view wider than itself at its edge.
        clip.minimumWidth = Double(width + spacing + 1)
        clip.setFrameSize(clip.frame.size)
        flow.invalidateLayout()
        updateViewport()
    }

    /// The collection as wide as the clip view and at least as high; the tiles on a line.
    private func updateViewport() {
        let documentWidth = clip.bounds.width
        let insets = flow.sectionInset.left + flow.sectionInset.right
        let shown = TilesBox.columns(width: min(bounds.width, documentWidth), insets: insets, tile: flow.itemSize.width, spacing: flow.minimumInteritemSpacing)
        let targetHeight = max(clip.bounds.height, flow.collectionViewContentSize.height)
        if collection.frame.width != documentWidth || collection.frame.height != targetHeight {
            collection.setFrameSize(NSSize(width: documentWidth, height: targetHeight))
        }
        if shown != perLine {
            perLine = shown
            flow.invalidateLayout()
        }
    }

    /// The tiles on one line of `width` points.
    static func columns(width: CGFloat, insets: CGFloat, tile: CGFloat, spacing: CGFloat) -> Int {
        max(1, Int(floor((width - insets + spacing) / (tile + spacing))))
    }

    /// The places in view: the lines a band of `height` points from `y` crosses, `columns` places
    /// each, at most `total`.
    static func visibleBand(y: CGFloat, height: CGFloat, inset: CGFloat, tile: CGFloat,
                            spacing: CGFloat, columns: Int, total: Int) -> Range<Int> {
        let pitch = tile + spacing
        let first = max(0, Int(floor((y - inset - tile) / pitch)) + 1)
        let end = height > 0 ? max(first, Int(ceil((y + height - inset) / pitch))) : first
        return min(first * columns, total)..<min(end * columns, total)
    }

    /// The places in view now.
    func visiblePlaces() -> Range<Int> {
        let rect = documentVisibleRect
        guard bounds.width > 0, rect.width > 0 else { return 0..<0 }
        return TilesBox.visibleBand(y: rect.minY, height: rect.height, inset: flow.sectionInset.top,
                                    tile: flow.itemSize.height, spacing: flow.minimumLineSpacing,
                                    columns: perLine, total: total)
    }

    override func tile() {
        super.tile()
        updateViewport()
        queueReport()
    }

    override func reflectScrolledClipView(_ clip: NSClipView) {
        super.reflectScrolledClipView(clip)
        updateViewport()
        queueReport()
    }

    // MARK: The tiles

    /// The row the item at `place` shows, or nil (a place that is not mounted).
    func node(at place: Int) -> Node? { byPlace[place] }

    /// The place of tile `n`, or nil.
    func index(of n: Node) -> Int? { places[ObjectIdentifier(n)] }

    /// The places of the mounted tiles of `owner`: in order; with a lazy each places
    /// `start ..< end`, and the pinned tile before or after them (Lists.swift `walkLazyRuns`).
    private func indexTiles(_ owner: Node) {
        let mounted = owner.children.filter { ListBox.isRow($0) && !$0.leaving }
        byPlace = [:]
        places = [:]
        guard let lz = owner.lazyEach else {
            for (place, n) in mounted.enumerated() { put(n, at: place) }
            total = mounted.count
            return
        }
        let pinnedOut = lz.pin.map { $0 < lz.start || $0 >= lz.end } ?? false
        for (k, n) in mounted.enumerated() {
            var place = lz.start + k
            if pinnedOut, let pin = lz.pin {
                if pin < lz.start { place = k == 0 ? pin : lz.start + k - 1 } else if k == mounted.count - 1 { place = pin }
            }
            if place < lz.len { put(n, at: place) }
        }
        total = lz.len
    }

    private func put(_ n: Node, at place: Int) {
        byPlace[place] = n
        places[ObjectIdentifier(n)] = place
    }

    /// End the batch: the size of the tiles, the items, then the app's selection.
    func finish(_ owner: Node) {
        self.owner = owner
        quiet = true
        defer { quiet = false }
        configure(owner)
        applySelectionMode(owner.attrs["selection"])
        let kept = selectedPlaces()
        let before = byPlace
        let count = total
        indexTiles(owner)
        if total != count {
            appkitCount("reload")
            collection.reloadData()
        } else {
            // The same number of items: only those whose tile changed are made again.
            let changed = Set(before.keys).union(byPlace.keys).filter { before[$0] !== byPlace[$0] }
            if !changed.isEmpty {
                appkitCount("reload")
                collection.reloadItems(at: Set(changed.map(TilesBox.path)))
            }
        }
        showSelected(keeping: kept.filter { $0 < total })
        told = selectedPlaces()
        queueReport()
    }

    // MARK: Data source and delegate

    private static func path(_ place: Int) -> IndexPath { IndexPath(item: place, section: 0) }

    func numberOfSections(in collectionView: NSCollectionView) -> Int { 1 }

    func collectionView(_ collectionView: NSCollectionView, numberOfItemsInSection section: Int) -> Int { total }

    func collectionView(_ collectionView: NSCollectionView, itemForRepresentedObjectAt indexPath: IndexPath) -> NSCollectionViewItem {
        guard let item = collectionView.makeItem(withIdentifier: TilesBox.itemID, for: indexPath) as? TileItem else {
            fatal("tiles \(owner?.id ?? 0): AppKit returned an unknown item")
        }
        let row = node(at: indexPath.item)
        item.row = row
        if let row, row.view == nil { host.realize(row) }
        (item.view as? TileView)?.tiles = self
        (item.view as? TileView)?.hold(row?.view)
        return item
    }

    fileprivate var hasFocus: Bool { window?.isKeyWindow == true && window?.firstResponder === collection }

    fileprivate func showFocus() {
        for path in collection.selectionIndexPaths { (collection.item(at: path)?.view as? TileView)?.showSelection() }
    }

    // MARK: Lazy each

    /// Ask, once this pass of the run loop is over, whether the engine's window still covers the
    /// places in view.
    func queueReport() {
        guard windowed, !reportQueued else { return }
        reportQueued = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.reportQueued = false
            self.report()
        }
    }

    /// Send the engine the places in view and `overscan` lines past each edge, unless it has them;
    /// the app's range handler hears the places in view when they changed. True when the
    /// engine's range moved (`ListBox.reportLazy`).
    @discardableResult
    func report() -> Bool {
        guard let owner, let lz = owner.lazyEach, total > 0, !halted else { return false }
        let visible = visiblePlaces()
        guard !visible.isEmpty else { return false }
        let margin = lz.overscan * perLine
        let start = max(visible.lowerBound - margin, 0)
        let stop = min(visible.upperBound + margin, lz.len)
        var moved = false
        if start != lz.start || stop != lz.end {
            moved = true
            host.lazyRange(lz, start: start, end: stop, view: visible.lowerBound)
        }
        guard let now = owner.lazyEach, now.range != nil else { return moved }
        let seen = "\(visible.lowerBound) \(min(visible.upperBound, now.len)) \(now.len) \(now.pin.map { String($0) } ?? "-")"
        if sentRange != seen {
            sentRange = seen
            host.lazyFire(now, seen)
        }
        return moved
    }

    /// Scroll so that the line of `place` is at the top (`start`; the spec's `scroll`), in the
    /// middle (`center`) or at the bottom (`end`) of the tiles in sight, or as little as shows the
    /// whole line (`nearest`; not at all when it shows). The tiles have one size, so a place
    /// does not move when its tile mounts.
    func scroll(toPlace place: Int, align: String = "start") {
        guard place >= 0, place < total else { return }
        let pitch = flow.itemSize.height + flow.minimumLineSpacing
        let top = flow.sectionInset.top + CGFloat(place / perLine) * pitch
        let bottom = top + flow.itemSize.height
        let view = clip.bounds
        let y: CGFloat
        switch align {
        case "start": y = top
        case "center": y = (top + bottom - view.height) / 2
        case "end": y = bottom - view.height
        default:
            if top < view.minY { y = top } else if bottom > view.maxY { y = bottom - view.height } else { return }
        }
        let most = max(collection.frame.height - view.height, 0)
        clip.scroll(to: NSPoint(x: 0, y: min(max(y, 0), most)))
        reflectScrolledClipView(clip)
    }

    // MARK: Selection and activate (as ListBox, MC-S19)

    /// The places of the selected items, in order.
    func selectedPlaces() -> [Int] { collection.selectionIndexPaths.map(\.item).sorted() }

    /// `selection`: the user may select no tile, one or several.
    private func applySelectionMode(_ word: String?) {
        let mode = word ?? "single"
        guard mode != selectionMode else { return }
        guard ["none", "single", "multiple"].contains(mode) else { fatal("selection \(mode) is not none, single or multiple") }
        selectionMode = mode
        collection.isSelectable = mode != "none"
        collection.allowsMultipleSelection = mode == "multiple"
        var keep = selectedPlaces()
        if mode == "none" { keep = [] } else if mode == "single", let first = keep.first { keep = [first] }
        selectQuietly(keep)
    }

    /// Show the app's selection: the places in `kept` (the selection before the batch) stay
    /// selected, then each mounted tile with a `selected` is selected or not as it says. With
    /// `single` the first tile the app selects wins.
    private func showSelected(keeping kept: [Int]) {
        var want = Set(kept)
        var chosen: Int?
        for (place, n) in byPlace.sorted(by: { $0.key < $1.key }) {
            switch n.attrs["selected"] {
            case "true"?:
                want.insert(place)
                if chosen == nil { chosen = place }
            case "false"?: want.remove(place)
            default: break
            }
        }
        if selectionMode == "none" {
            want = []
        } else if selectionMode == "single", want.count > 1, let one = chosen ?? want.min() {
            want = [one]
        }
        selectQuietly(want.sorted())
    }

    /// Select the places `chosen`, which is not the user's change: the app hears nothing.
    private func selectQuietly(_ chosen: [Int]) {
        let paths = Set(chosen.map(TilesBox.path))
        guard collection.selectionIndexPaths != paths else { return }
        let was = quiet
        quiet = true
        collection.selectionIndexPaths = paths
        quiet = was
    }

    // AppKit calls these for the user's changes only: a click deselects, then selects. The app
    // hears the selection once both are made (`tellSoon`).
    func collectionView(_ collectionView: NSCollectionView, didSelectItemsAt indexPaths: Set<IndexPath>) { tellSoon() }

    func collectionView(_ collectionView: NSCollectionView, didDeselectItemsAt indexPaths: Set<IndexPath>) { tellSoon() }

    private func tellSoon() {
        guard !quiet, !tellQueued else { return }
        tellQueued = true
        RunLoop.main.perform(inModes: [.common]) { [weak self] in
            guard let self else { return }
            self.tellQueued = false
            self.tell()
        }
    }

    /// The user changed the selection (`ListBox.tableViewSelectionDidChange`): `select` at the
    /// first selected tile when it is mounted, then `selectionchange` with the places. Nothing
    /// when the places are those the app last heard or set.
    private func tell() {
        guard !host.applying, !halted else { return }
        let now = selectedPlaces()
        guard now != told else { return }
        told = now
        let word = now.map(String.init).joined(separator: " ")
        let owner = self.owner
        if let first = now.first, let n = node(at: first) { host.dispatch("select", at: n) }
        if let owner, owner.listeners["selectionchange"] != nil { host.dispatch("selectionchange", at: owner, text: word) }
    }

    /// Select `place` as a click does: alone; with `extend` (Shift, `multiple` only) also the
    /// places from the last click to it; with `toggle` (Command, `multiple` only) it goes in or
    /// out of the selection. The app hears it at once.
    func select(place: Int, extend: Bool = false, toggle: Bool = false) {
        guard selectionMode != "none", place >= 0, place < total else { return }
        var next = Set(selectedPlaces())
        let several = selectionMode == "multiple"
        if several, extend, let from = anchorPlace {
            next.formUnion(min(from, place)...max(from, place))
        } else {
            anchorPlace = place
            if several, toggle {
                if next.contains(place) { next.remove(place) } else { next.insert(place) }
            } else {
                next = [place]
            }
        }
        selectQuietly(next.sorted())
        collection.scrollToItems(at: [TilesBox.path(place)], scrollPosition: .nearestHorizontalEdge)
        tell()
    }

    func select(_ n: Node, extend: Bool = false, toggle: Bool = false) {
        guard let place = index(of: n) else { return }
        select(place: place, extend: extend, toggle: toggle)
    }

    /// Select `chosen` as the user does, places that are not mounted too (the spec's
    /// `host "select-rows"`).
    func select(places chosen: [Int]) {
        guard selectionMode != "none" else { return }
        selectQuietly(chosen.filter { $0 < total })
        tell()
    }

    /// Return: each selected tile activates, in order. False when none hears `activate`.
    func activateSelected() -> Bool { activate(places: selectedPlaces()) }

    /// `activate` at each mounted tile of `chosen` that hears it, in order; false when none does.
    func activate(places chosen: [Int]) -> Bool {
        guard !host.applying, !halted else { return false }
        var sent = false
        for place in chosen {
            guard let n = node(at: place), n.listeners["activate"] != nil else { continue }
            host.dispatch("activate", at: n)
            sent = true
        }
        return sent
    }
}
