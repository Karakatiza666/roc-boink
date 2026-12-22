// The `list` element. A lazy list (WN8, the LAZY record) shows one item for each place and mounts only the rows near the view.
// The Android twin is Lazy.kt and `LazyRows` in Views.kt.
import SwiftUI

/// A mounted row of a lazy list at its place, with the rows that wait for their outro just before and after it.
struct PlacedRow {
    let place: Int
    let node: NodeModel
    var before: [NodeModel] = []
    var after: [NodeModel] = []
}

/// The items of a lazy list: one for each place, and one more for leaving rows that have no mounted row to go with.
struct LazyPlan {
    let len: Int
    /// In the order of their places.
    let rows: [PlacedRow]
    let orphans: [NodeModel]

    var count: Int { len + (orphans.isEmpty ? 0 : 1) }

    /// The mounted row at `place`, or nil for a placeholder.
    func rowAt(_ place: Int) -> PlacedRow? {
        var lo = 0, hi = rows.count - 1
        while lo <= hi {
            let mid = (lo + hi) / 2
            let p = rows[mid].place
            if p == place { return rows[mid] }
            if p < place { lo = mid + 1 } else { hi = mid - 1 }
        }
        return nil
    }
}

/// The plan of the lazy list `list` from its children and its LAZY numbers.
func lazyPlan(_ list: NodeModel) -> LazyPlan {
    guard let lz = list.lazy else { return LazyPlan(len: 0, rows: [], orphans: []) }
    // The children of a NodeModel have no anchors and no subscriptions (Screen.sync).
    let kids = list.kids
    let live = kids.filter { !$0.leaving }
    let len = lz.len
    let stop = min(lz.end, len)
    let inSlice = max(0, stop - lz.start)
    // One mounted row more than the slice: the row that holds the focus, out of the slice (before it, or after it).
    let pinned = live.count == inSlice + 1 && lz.pin != Wire.none && (lz.pin < lz.start || lz.pin >= stop)
    var places = live.indices.map { lz.start + $0 }
    if pinned {
        if lz.pin < lz.start {
            places = [lz.pin] + places.dropLast()
        } else {
            places[places.count - 1] = lz.pin
        }
    }
    var rows: [PlacedRow] = []
    var waiting: [NodeModel] = []
    for k in kids {
        if k.leaving {
            waiting.append(k)
            continue
        }
        rows.append(PlacedRow(place: places[rows.count], node: k, before: waiting))
        waiting = []
    }
    var orphans: [NodeModel] = []
    if !waiting.isEmpty {
        if rows.isEmpty { orphans = waiting } else { rows[rows.count - 1].after = waiting }
    }
    return LazyPlan(len: len, rows: rows, orphans: orphans)
}

struct ListView: View {
    let node: NodeModel

    var body: some View {
        Group {
            if node.lazy != nil {
                LazyRows(node: node)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: spacing) {
                        ForEach(node.kids) { NodeView(node: $0) }
                    }
                    .padding(node.insets)
                }
            }
        }
        .modifier(PaletteScope(node: node))
    }

    private var spacing: CGFloat { CGFloat(node.number("spacing") ?? 0) }
}

/// The identity of an item: the row when it is mounted, else its place.
private enum ItemID: Hashable {
    case row(NodeKey)
    case place(Int)
    case orphans
}

private struct PlaceItem: Identifiable {
    let place: Int
    let id: ItemID
}

extension LazyPlan {
    /// The one function for the identity of a place: the items and the scroll use it.
    fileprivate func id(_ place: Int) -> ItemID {
        if place >= len { return .orphans }
        return rowAt(place).map { .row($0.node.key) } ?? .place(place)
    }

    /// The place that the item `id` has now, or nil when the plan has no such item.
    fileprivate func place(of id: ItemID) -> Int? {
        switch id {
        case .row(let key): return rows.first { $0.node.key == key }?.place
        case .place(let i): return i < len && rowAt(i) == nil ? i : nil
        case .orphans: return nil
        }
    }
}

/// What the host must know again when it changes: the places in view and the slice of the engine.
private struct ViewRange: Equatable {
    let first, end, len, pin, start, stop: Int
}

private struct LazyRows: View {
    let node: NodeModel
    /// The height of a placeholder: the height of the last row that was laid out.
    @State private var rowHeight: CGFloat = 56
    /// SwiftUI gives no list of the visible items, so each item says when it comes and goes.
    /// The set holds identities, not places: a row can move, and the new item of a place can appear before the old one goes.
    @State private var shown: Set<ItemID> = []

    /// The private state makes the memberwise initializer private.
    init(node: NodeModel) { self.node = node }

    var body: some View {
        let plan = lazyPlan(node)
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: CGFloat(node.number("spacing") ?? 0)) {
                    ForEach((0..<plan.count).lazy.map { PlaceItem(place: $0, id: plan.id($0)) }) { item in
                        content(plan, item.place)
                            .onAppear { shown.insert(item.id) }
                            .onDisappear { shown.remove(item.id) }
                    }
                }
                .padding(node.insets)
            }
            .onChange(of: viewRange(plan), initial: true) { _, range in
                if let range { Render.host?.lazyView(node.key, first: range.first, end: range.end) }
            }
            // `initial` also runs a request that was there before the view.
            .onChange(of: node.scroll, initial: true) { _, request in
                // The next turn of the main queue: the items have their layout then.
                if request != nil { DispatchQueue.main.async { run(proxy) } }
            }
        }
    }

    @ViewBuilder private func content(_ plan: LazyPlan, _ place: Int) -> some View {
        if place >= plan.len {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(plan.orphans) { NodeView(node: $0) }
            }
        } else if let row = plan.rowAt(place) {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(row.before) { NodeView(node: $0) }
                NodeView(node: row.node)
                ForEach(row.after) { NodeView(node: $0) }
            }
            // `onGeometryChange` needs iOS 18, so a GeometryReader reads the height.
            .background(GeometryReader { size in
                Color.clear
                    .onAppear { measured(size.size.height) }
                    .onChange(of: size.size.height) { _, height in measured(height) }
            })
        } else {
            Color.clear.frame(height: rowHeight)
        }
    }

    private func measured(_ height: CGFloat) {
        if height > 0 { rowHeight = height }
    }

    private func viewRange(_ plan: LazyPlan) -> ViewRange? {
        guard let lz = node.lazy else { return nil }
        let places = shown.compactMap { plan.place(of: $0) }
        guard let first = places.min(), let last = places.max() else { return nil }
        return ViewRange(first: first, end: last + 1, len: lz.len, pin: lz.pin, start: lz.start, stop: lz.end)
    }

    /// Runs the scroll that the app asked for. It reads the node and the plan again, because this is a later turn.
    @MainActor private func run(_ proxy: ScrollViewProxy) {
        // Nil: an earlier call ran the request.
        guard let request = node.scroll else { return }
        let plan = lazyPlan(node)
        let id = plan.id(request.place)
        switch request.align {
        case "start": proxy.scrollTo(id, anchor: .top)
        case "center": proxy.scrollTo(id, anchor: .center)
        case "end": proxy.scrollTo(id, anchor: .bottom)
        default:
            // "nearest": an item that appeared counts as in view, also when only a part of it shows.
            let places = shown.compactMap { plan.place(of: $0) }
            if let first = places.min(), let last = places.max() {
                if request.place < first { proxy.scrollTo(id, anchor: .top) }
                if request.place > last { proxy.scrollTo(id, anchor: .bottom) }
            } else {
                proxy.scrollTo(id, anchor: .top)
            }
        }
        Render.host?.scrolled(node.key)
    }
}
