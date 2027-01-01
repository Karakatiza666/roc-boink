// The `<split>` and `<panes>` elements (design 0010 mac-shell 3.13, step MS-SP1).
//
// A `split` is an NSSplitView of exactly two children (`SplitBox`): the user drags its
// divider, and the second pane takes the changes of the window's size first.
//
// A `panes` is the one view of its window (or of the app's implicit window). At the batch's
// end the host makes the window's content an NSSplitViewController (`Panes`): its `sidebar`,
// the page of the window as the content, its `inspector`. The page keeps its scroll view,
// document and root stack; only its place moves, into the content pane. The `panes` element's
// own view is a vertical stack in the root stack, with its children other than the two side
// panes. View > Show Sidebar and Show Inspector, the `toolbar-toggle` items (Toolbar.swift) and
// a drag of the edge show and hide the side panes. The app is not told of a change (open
// question Q5 of the design). With `remember`, AppKit keeps the widths and the collapsed panes.

import AppKit

/// `ui-split`: an NSSplitView of two stable panes, each holding one child's view, so the
/// divider moves without the node tree changing.
final class SplitBox: NSSplitView, NSSplitViewDelegate {
    let panes = [FlippedView(), FlippedView()]
    /// The children's views, in their panes.
    private(set) var held: [NSView] = []
    /// What each child needs (`measure`): the divider stops there, and the split is never
    /// smaller than both and the divider.
    /// Two fields, not an array: an array of NSSize needs the CoreGraphics overlay at the link
    /// (scripts/macos-overlay-check.sh).
    private var firstNeeds = StoredSize()
    private var secondNeeds = StoredSize()
    private var least = StoredSize()
    /// `first-size`: the first pane's opening size along the axis, set once the split has room
    /// for it (`placeFirst`), unless AppKit restored a remembered divider (`placed`).
    var firstSize: Double?
    private var placed = false

    init() {
        super.init(frame: .zero)
        isVertical = true
        dividerStyle = .thin
        for pane in panes { addArrangedSubview(pane) }
        delegate = self
        // The second pane takes the window's changes first.
        setHoldingPriority(.init(260), forSubviewAt: 0)
        setHoldingPriority(.init(250), forSubviewAt: 1)
        setContentHuggingPriority(.init(1), for: .horizontal)
        setContentHuggingPriority(.init(1), for: .vertical)
    }

    required init?(coder: NSCoder) { fatal("SplitBox is made in code") }

    /// Put `views` (two) in the panes, moving only what changed.
    func hold(_ views: [NSView]) {
        held = views
        for (pane, view) in zip(panes, views) {
            for old in pane.subviews where old !== view { old.removeFromSuperview() }
            if view.superview === pane { continue }
            view.removeFromSuperview()
            view.translatesAutoresizingMaskIntoConstraints = false
            pane.addSubview(view)
            NSLayoutConstraint.activate([
                view.topAnchor.constraint(equalTo: pane.topAnchor),
                view.leadingAnchor.constraint(equalTo: pane.leadingAnchor),
                view.trailingAnchor.constraint(equalTo: pane.trailingAnchor),
                view.bottomAnchor.constraint(equalTo: pane.bottomAnchor),
            ])
        }
    }

    /// The layout pass (Views.swift `layoutPass`): what each child needs now.
    func measure() {
        firstNeeds = held.count > 0 ? StoredSize(held[0].fittingSize) : StoredSize()
        secondNeeds = held.count > 1 ? StoredSize(held[1].fittingSize) : StoredSize()
        let along = Double(dividerThickness) + (isVertical ? firstNeeds.width + secondNeeds.width : firstNeeds.height + secondNeeds.height)
        let across = isVertical ? max(firstNeeds.height, secondNeeds.height) : max(firstNeeds.width, secondNeeds.width)
        let next = StoredSize(isVertical ? NSSize(width: along, height: across) : NSSize(width: across, height: along))
        if next != least {
            least = next
            invalidateIntrinsicContentSize()
        }
    }

    override var intrinsicContentSize: NSSize { least.size }

    /// The `remember` name: AppKit saves the divider under it, and a saved one wins over
    /// `first-size`.
    func remember(_ name: String?) {
        guard let name, !name.isEmpty else { return }
        if UserDefaults.standard.object(forKey: "NSSplitView Subview Frames \(name)") != nil { placed = true }
        autosaveName = name
    }

    override func layout() {
        super.layout()
        // A split that gets its room after the sync (a tab not yet shown). Not from inside
        // the layout pass, which can undo the position.
        guard !placed, firstSize != nil else { return }
        onNextPass { [weak self] in self?.placeFirst() }
    }

    /// Put the divider at `first-size`: once, when there is room. The end of a sync calls it,
    /// when the windows have their sizes and the panes are in place (Views.swift `sync`).
    func placeFirst() {
        guard !placed, let size = firstSize else { return }
        let extent = isVertical ? bounds.width : bounds.height
        guard extent > CGFloat(size) + dividerThickness else { return }
        placed = true
        setPosition(CGFloat(size), ofDividerAt: 0)
    }

    /// The size of the first pane along the axis.
    var firstExtent: CGFloat { isVertical ? panes[0].frame.width : panes[0].frame.height }

    // The divider keeps what each child needs on its side.
    func splitView(_ splitView: NSSplitView, constrainMinCoordinate proposed: CGFloat, ofSubviewAt index: Int) -> CGFloat {
        max(proposed, CGFloat(isVertical ? firstNeeds.width : firstNeeds.height))
    }

    func splitView(_ splitView: NSSplitView, constrainMaxCoordinate proposed: CGFloat, ofSubviewAt index: Int) -> CGFloat {
        let extent = isVertical ? bounds.width : bounds.height
        return min(proposed, extent - dividerThickness - CGFloat(isVertical ? secondNeeds.width : secondNeeds.height))
    }
}

/// A mounted `panes` element and the NSSplitViewController of its window.
final class Panes {
    let node: Node
    let controller = NSSplitViewController()
    /// The window's content view controller: its view is the window's content view, which
    /// holds the controller's split view.
    let holder = NSViewController()
    /// The content pane: the window's page is in it.
    let center = NSView()
    let contentItem: NSSplitViewItem
    /// The side panes, each with its node.
    var sides: [(node: Node, item: NSSplitViewItem)] = []
    /// The page whose window it is on.
    weak var page: Page?

    init(_ node: Node) {
        self.node = node
        let content = NSViewController()
        content.view = center
        contentItem = NSSplitViewItem(viewController: content)
    }

    /// The item of the `sidebar` or `inspector` (`role`).
    func side(_ role: String) -> NSSplitViewItem? { sides.first { $0.node.name == Host.elementName(role) }?.item }
}

extension Host {
    static let splitName = elementName("split")
    static let panesName = elementName("panes")
    static let sidebarName = elementName("sidebar")
    static let inspectorName = elementName("inspector")

    /// A `sidebar` or an `inspector`: its view is in a pane of the window, not in a stack.
    static func isSidePane(_ n: Node) -> Bool { n.name == sidebarName || n.name == inspectorName }

    func makeSplit() -> SplitBox {
        let split = SplitBox()
        splitViews.add(split)
        return split
    }

    /// The view of a `panes` element (its content) and of a side pane: a vertical stack.
    func makePaneStack(_ n: Node) -> NSStackView {
        let stack = Stack()  // Frames.swift
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = n.name == Host.panesName ? 12 : 8
        if Host.isSidePane(n) { stack.edgeInsets = NSEdgeInsets(top: 12, left: 12, bottom: 12, right: 12) }
        return stack
    }

    func addPanes(_ n: Node) { panesList.append(Panes(n)) }

    /// The node `n` is removed: the page of its window goes back to the window's content.
    func removePanes(_ n: Node) {
        guard let at = panesList.firstIndex(where: { $0.node === n }) else { return }
        uninstall(panesList.remove(at: at))
        relayout = true
    }

    /// The attributes of a split and of the panes; true when `name` was one of them.
    func applyPaneAttr(_ n: Node, _ name: String, _ value: String?) -> Bool {
        if let split = n.view as? SplitBox {
            switch name {
            case "axis":
                let word = value ?? "side-by-side"
                guard ["side-by-side", "stacked"].contains(word) else { fatal("axis \(word) is not side-by-side or stacked") }
                split.isVertical = word == "side-by-side"
                split.adjustSubviews()
            case "divider":
                switch value ?? "thin" {
                case "thin": split.dividerStyle = .thin
                case "thick": split.dividerStyle = .thick
                case "pane-splitter": split.dividerStyle = .paneSplitter
                case let word: fatal("divider \(word) is not thin, thick or pane-splitter")
                }
            case "remember":
                split.remember(value)
            case "first-size":
                split.firstSize = value.flatMap { UInt32($0) }.map { Double($0) }
            default:
                return false
            }
            return true
        }
        // Read at the batch's end (`syncPanes`).
        if n.name == Host.panesName, name == "remember" { return true }
        if Host.isSidePane(n), ["min-width", "max-width", "opening"].contains(name) { return true }
        return false
    }

    /// A split's children (Views.swift `refresh`): exactly two views.
    func holdSplit(_ split: SplitBox, _ owner: Node) {
        let views = childViews(owner)
        if views.count != 2 { fatal("<split> has \(views.count) children: it takes exactly two (put more in a stack)") }
        split.hold(views)
    }

    /// The batch's end, after the windows: each `panes` is the one view of its window, with at
    /// most one sidebar and one inspector, and the window's content is its controller.
    func syncPanes() {
        for panes in panesList {
            let n = panes.node
            guard let parent = n.parent else { continue }
            if parent !== root && parent.name != Host.windowName { fatal("<panes> is in a <\(Host.tag(parent))>: it is the one view of a <window> or of the app") }
            for other in parent.children where other !== n && other.name != nil && other.name != Host.shortcutName && shownNode(other) != nil {
                fatal("<\(Host.tag(other))> is beside a <panes>: a <panes> is the one view of its window")
            }
            for name in [Host.sidebarName, Host.inspectorName] {
                let count = n.children.filter { $0.name == name }.count
                if count > 1 { fatal("<panes> has \(count) <\(name.dropFirst("ui-".count))> children: it takes at most one") }
            }
            guard let page = parent === root ? implicit : page(of: parent) else { continue }
            if panes.page !== page {
                uninstall(panes)
                install(panes, on: page)
            }
            updateSides(panes)
            // After the side panes are items, so AppKit restores them too.
            if let name = n.attrs["remember"], !name.isEmpty, panes.controller.splitView.autosaveName != name {
                panes.controller.splitView.autosaveName = name
            }
        }
        Menus.showPaneItems(sidebar: panesList.contains { $0.side("sidebar") != nil }, inspector: panesList.contains { $0.side("inspector") != nil }, target: self)
    }

    /// The element name of `n` without its `ui-` prefix.
    static func tag(_ n: Node) -> String { String((n.name ?? "").dropFirst("ui-".count)) }

    /// Make `panes`' controller the content of `page`'s window, and move the page into its
    /// content pane.
    private func install(_ panes: Panes, on page: Page) {
        let window = page.window
        guard let content = window.contentView else { return }
        let scroll = page.page
        scroll.removeFromSuperview()
        panes.center.addSubview(scroll)
        pin(scroll, in: panes.center)
        if !panes.controller.splitViewItems.contains(panes.contentItem) { panes.controller.addSplitViewItem(panes.contentItem) }
        panes.holder.view = content
        panes.holder.addChild(panes.controller)
        panes.controller.view.frame = content.bounds
        panes.controller.view.autoresizingMask = [.width, .height]
        content.addSubview(panes.controller.view)
        window.contentViewController = panes.holder
        panes.page = page
        relayout = true
    }

    /// Give `panes`' window back its page.
    private func uninstall(_ panes: Panes) {
        guard let page = panes.page else { return }
        panes.page = nil
        let window = page.window
        panes.controller.view.removeFromSuperview()
        panes.controller.removeFromParent()
        let content = panes.holder.view
        window.contentViewController = nil
        window.contentView = content
        let scroll = page.page
        scroll.removeFromSuperview()
        content.addSubview(scroll)
        pin(scroll, in: content)
    }

    private func pin(_ view: NSView, in parent: NSView) {
        view.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            view.topAnchor.constraint(equalTo: parent.topAnchor),
            view.leadingAnchor.constraint(equalTo: parent.leadingAnchor),
            view.trailingAnchor.constraint(equalTo: parent.trailingAnchor),
            view.bottomAnchor.constraint(equalTo: parent.bottomAnchor),
        ])
    }

    /// The side panes of `panes` are those of its nodes: a new one is collapsed as its
    /// `opening` says; the widths follow `min-width` and `max-width`.
    private func updateSides(_ panes: Panes) {
        let nodes = panes.node.children.filter(Host.isSidePane)
        if nodes.map(ObjectIdentifier.init) != panes.sides.map({ ObjectIdentifier($0.node) }) {
            let kept = panes.sides
            for side in panes.sides { panes.controller.removeSplitViewItem(side.item) }
            panes.sides = nodes.map { n in kept.first { $0.node === n } ?? (n, makeSideItem(n)) }
            // The sidebar, the content, the inspector.
            for side in panes.sides {
                if side.node.name == Host.sidebarName {
                    panes.controller.insertSplitViewItem(side.item, at: 0)
                } else {
                    panes.controller.addSplitViewItem(side.item)
                }
            }
        }
        for side in panes.sides {
            let attrs = side.node.attrs
            if let least = attrs["min-width"].flatMap({ UInt32($0) }), side.item.minimumThickness != CGFloat(least) {
                side.item.minimumThickness = CGFloat(least)
            }
            let most = attrs["max-width"].flatMap { UInt32($0) }.map { CGFloat($0) } ?? NSSplitViewItem.unspecifiedDimension
            if side.item.maximumThickness != most { side.item.maximumThickness = most }
        }
    }

    /// The item of a side pane: its stack in a scroll view, as a window's page.
    private func makeSideItem(_ n: Node) -> NSSplitViewItem {
        guard let stack = n.view as? NSStackView else { fatal("<\(Host.tag(n))> has no stack") }
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        let document = FlippedView()
        document.translatesAutoresizingMaskIntoConstraints = false
        stack.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(stack)
        scroll.documentView = document
        let clip = scroll.contentView
        // As the page (Host.swift `Page`): the stack fills the pane, and what does not fit
        // scrolls.
        let fillHeight = document.heightAnchor.constraint(equalTo: clip.heightAnchor)
        fillHeight.priority = .init(490)
        NSLayoutConstraint.activate([
            document.topAnchor.constraint(equalTo: clip.topAnchor),
            document.leadingAnchor.constraint(equalTo: clip.leadingAnchor),
            document.widthAnchor.constraint(equalTo: clip.widthAnchor),
            document.heightAnchor.constraint(greaterThanOrEqualTo: clip.heightAnchor),
            fillHeight,
            stack.topAnchor.constraint(equalTo: document.topAnchor),
            stack.leadingAnchor.constraint(equalTo: document.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: document.trailingAnchor),
            stack.bottomAnchor.constraint(equalTo: document.bottomAnchor),
        ])
        let controller = NSViewController()
        controller.view = scroll
        let item = n.name == Host.sidebarName
            ? NSSplitViewItem(sidebarWithViewController: controller)
            : NSSplitViewItem(inspectorWithViewController: controller)
        item.canCollapse = true
        item.isCollapsed = n.attrs["opening"] == "collapsed"
        return item
    }

    /// The window's content size for its page's need (Views.swift `sync`): the shown side
    /// panes are beside the page.
    func panesFit(_ page: Page, _ fit: NSSize) -> NSSize {
        guard let panes = panesList.first(where: { $0.page === page }) else { return fit }
        var size = fit
        for side in panes.sides where !side.item.isCollapsed {
            let need = side.node.view?.fittingSize ?? .zero
            size.width += max(side.item.minimumThickness, need.width) + panes.controller.splitView.dividerThickness
            size.height = max(size.height, need.height)
        }
        return size
    }

    /// The panes of the key window.
    var keyPanes: Panes? {
        let page = keyPage
        return panesList.first { $0.page === page }
    }

    /// Show or hide the side pane `role` of `page`'s window (of the key window for nil).
    func togglePane(_ role: String, of page: Page? = nil) {
        let page = page ?? keyPage
        guard let item = panesList.first(where: { $0.page === page })?.side(role) else { return }
        if driven || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            item.isCollapsed.toggle()
        } else {
            item.animator().isCollapsed = !item.isCollapsed
        }
    }

    // View > Show Sidebar and Show Inspector (Menus.swift `showPaneItems`).
    @objc func toggleSidebarPane(_ sender: Any?) { togglePane("sidebar") }
    @objc func toggleInspectorPane(_ sender: Any?) { togglePane("inspector") }

    /// The item of a side pane in the View menu: there while the key window has the pane, and
    /// titled by its state now. nil for another item.
    func validatePaneItem(_ item: NSMenuItem) -> Bool? {
        let role: String
        switch item.action {
        case #selector(toggleSidebarPane(_:))?: role = "sidebar"
        case #selector(toggleInspectorPane(_:))?: role = "inspector"
        default: return nil
        }
        let side = keyPanes?.side(role)
        let label = role == "sidebar" ? "Sidebar" : "Inspector"
        item.title = "\(side?.isCollapsed == false ? "Hide" : "Show") \(label)"
        return side != nil
    }
}

/// The `toolbar-toggle` items are AppKit's: they send `toggleSidebar:` and `toggleInspector:`
/// along the responder chain, which reaches the split view controller from a view in its
/// panes. With no such first responder, the window's delegate takes them.
extension Page {
    @objc func toggleSidebar(_ sender: Any?) { host?.togglePane("sidebar", of: self) }
    @objc func toggleInspector(_ sender: Any?) { host?.togglePane("inspector", of: self) }
}
