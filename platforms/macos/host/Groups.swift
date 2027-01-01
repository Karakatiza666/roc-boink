// The elements that show a value or hold other views: `ui-link`, `ui-meter`, the spinner of
// `ui-progress`, `ui-group-box`, `ui-disclosure`, `ui-tabs` and `ui-tab`.

import AppKit

/// A `<link>`: a borderless button that reads as a link.
final class LinkButton: NSButton {
    override var isEnabled: Bool {
        didSet { show(attributedTitle.string) }
    }
    // The attributed title carries the colour and the font, so a new one makes it again.
    override var font: NSFont? {
        didSet { show(attributedTitle.string) }
    }
    var tint: NSColor? {
        didSet { show(attributedTitle.string) }
    }

    func show(_ text: String) {
        attributedTitle = NSAttributedString(string: text, attributes: [
            .foregroundColor: isEnabled ? tint ?? .linkColor : .disabledControlTextColor,
            .font: font ?? NSFont.systemFont(ofSize: NSFont.systemFontSize),
        ])
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: isEnabled ? .pointingHand : .arrow)
    }
}

/// A `<group-box>`: an NSBox with one child as its content, inside its `padding`.
final class GroupBox: NSBox {
    private var child: NSView?
    private var pins: [NSLayoutConstraint] = []
    /// Top, leading, bottom, trailing (Doubles: a stored NSEdgeInsets would make Swift emit
    /// metadata naming CGFloat, an overlay symbol).
    var insets: [Double] = [8, 8, 8, 8] {
        didSet { place() }
    }

    func hold(_ view: NSView?) {
        if child === view { return }
        child?.removeFromSuperview()
        child = view
        if let view {
            view.translatesAutoresizingMaskIntoConstraints = false
            contentView?.addSubview(view)
        }
        place()
    }

    private func place() {
        NSLayoutConstraint.deactivate(pins)
        guard let view = child, let content = contentView else { pins = []; return }
        pins = [
            view.topAnchor.constraint(equalTo: content.topAnchor, constant: insets[0]),
            view.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: insets[1]),
            content.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: insets[3]),
            content.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: insets[2]),
        ]
        appkitCount("constraints", pins.count)
        NSLayoutConstraint.activate(pins)
    }
}

/// A `<disclosure>`: a row of the triangle and the title, then the child, hidden while closed.
/// The child stays mounted, as in html's `details`. The triangle is the element (`Node.control`).
final class DisclosureView: NSView {
    let button = NSButton()
    let caption = NSTextField(labelWithString: "")
    private let column = NSStackView()
    private var child: NSView?

    var isOpen: Bool {
        get { button.state == .on }
        set {
            button.state = newValue ? .on : .off
            button.cell?.setAccessibilityExpanded(newValue)
            child?.isHidden = !newValue
        }
    }

    init() {
        super.init(frame: .zero)
        button.setButtonType(.pushOnPushOff)
        button.bezelStyle = .disclosure
        button.title = ""
        let header = NSStackView(views: [button, caption])
        header.spacing = 4
        column.orientation = .vertical
        column.alignment = .leading
        column.spacing = 8
        column.addArrangedSubview(header)
        column.translatesAutoresizingMaskIntoConstraints = false
        addSubview(column)
        let pins = [
            column.topAnchor.constraint(equalTo: topAnchor),
            column.leadingAnchor.constraint(equalTo: leadingAnchor),
            column.trailingAnchor.constraint(equalTo: trailingAnchor),
            column.bottomAnchor.constraint(equalTo: bottomAnchor),
        ]
        appkitCount("constraints", pins.count)
        NSLayoutConstraint.activate(pins)
    }

    required init?(coder: NSCoder) { fatal("DisclosureView is not archived") }

    func hold(_ view: NSView?) {
        if child === view { return }
        child?.removeFromSuperview()
        child = view
        guard let view else { return }
        column.addArrangedSubview(view)
        view.isHidden = !isOpen
    }
}

/// The page of a `<tab>`: one child inside a margin, the view of an NSTabViewItem.
final class TabPage: Surface {
    override init() {
        super.init()
        radius = 0
        insets = [8, 8, 8, 8]
    }

    required init?(coder: NSCoder) { fatal("TabPage is not archived") }
}

/// A `<tabs>`: an NSTabView with one item for each `<tab>` child.
final class TabsView: NSTabView {
    /// True while the host selects an item, so the delegate hears only the user.
    private(set) var isSelecting = false

    /// Make the items those of `pages`, in order, and select the one titled `value`. With no
    /// item of that title, the selection stays.
    func show(_ pages: [(title: String, view: NSView)], selected value: String?) {
        isSelecting = true
        defer { isSelecting = false }
        if tabViewItems.map({ $0.view }) != pages.map({ $0.view as NSView? }) {
            let shown = selectedTabViewItem?.view
            for item in tabViewItems { removeTabViewItem(item) }
            for page in pages {
                let item = NSTabViewItem(identifier: nil)
                item.view = page.view
                addTabViewItem(item)
            }
            if let item = tabViewItems.first(where: { $0.view === shown }) { selectTabViewItem(item) }
        }
        for (item, page) in zip(tabViewItems, pages) { item.label = page.title }
        select(value)
    }

    func select(_ value: String?) {
        guard let value, let item = tabViewItems.first(where: { $0.label == value }), item !== selectedTabViewItem else { return }
        isSelecting = true
        defer { isSelecting = false }
        selectTabViewItem(item)
    }
}

extension Host: NSTabViewDelegate {
    func makeTabs() -> NSView {
        let tabs = TabsView()
        tabs.tabViewType = .topTabsBezelBorder
        tabs.delegate = self
        return tabs
    }

    func tabView(_ tabView: NSTabView, didSelect item: NSTabViewItem?) {
        guard let tabs = tabView as? TabsView, !tabs.isSelecting, let item, let n = byView[ObjectIdentifier(tabs)] else { return }
        let title = item.label
        // With a `value`, keep showing the engine's tab until it answers.
        tabs.select(n.attrs["value"])
        dispatch("change", at: n, text: title)
    }

    /// An NSTabView does not size itself to its pages: it is at least as large as the largest
    /// page, plus its bezel and its row of tabs.
    func fitTabs(_ tabs: TabsView, _ n: Node) {
        var width = 0.0
        var height = 0.0
        for kid in n.children {
            guard let page = shownView(kid) as? TabPage, let child = page.child else { continue }
            let size = child.fittingSize
            width = max(width, Double(size.width) + page.insets[1] + page.insets[3])
            height = max(height, Double(size.height) + page.insets[0] + page.insets[2])
        }
        let chromeWidth = 20.0
        let chromeHeight = 40.0
        setSize(tabs, "width-pages-least", CGFloat(width + chromeWidth))
        setSize(tabs, "height-pages-least", CGFloat(height + chromeHeight))
    }

    func makeDisclosure(_ n: Node) -> NSView {
        let view = DisclosureView()
        view.button.target = self
        view.button.action = #selector(disclosed(_:))
        byView[ObjectIdentifier(view.button)] = n
        return view
    }

    @objc func disclosed(_ sender: NSButton) {
        guard let n = byView[ObjectIdentifier(sender)], let view = n.view as? DisclosureView else { return }
        let open = sender.state == .on
        if let held = n.attrs["open"] {
            // Keep showing the engine's state until it answers.
            view.isOpen = held == "true"
        } else {
            view.isOpen = open
            relayout = true
            sync()
        }
        dispatch("toggle", at: n, flag: open)
    }

    func makeLink() -> NSView {
        let link = LinkButton(frame: .zero)
        link.isBordered = false
        link.setButtonType(.momentaryChange)
        link.target = self
        link.action = #selector(followed(_:))
        // A single-celled control's AX element is its cell.
        link.setAccessibilityRole(.link)
        link.cell?.setAccessibilityRole(.link)
        return link
    }

    @objc func followed(_ sender: NSButton) {
        guard let n = byView[ObjectIdentifier(sender)] else { return }
        buttonClick(n)
        follow(n)
    }

    /// Where a link goes, after its `click` handlers: an `href` from `/` is a push of the route,
    /// any other opens with the system (not in a driven run).
    func follow(_ n: Node) {
        guard let href = n.attrs["href"], !href.isEmpty else { return }
        if Host.isRoute(href) {
            pushRoute(href)
        } else if !driven, let url = URL(string: href) {
            NSWorkspace.shared.open(url)
        }
    }

    /// `/path`, but not `//host`.
    static func isRoute(_ href: String) -> Bool {
        href.hasPrefix("/") && !href.hasPrefix("//")
    }

    func makeMeter() -> NSView {
        let meter = NSLevelIndicator()
        meter.levelIndicatorStyle = .continuousCapacity
        meter.isEditable = false
        meter.minValue = 0
        meter.maxValue = 1
        meter.isContinuous = false
        meter.target = self
        meter.action = #selector(leveled(_:))
        return meter
    }

    @objc func leveled(_ sender: NSLevelIndicator) {
        guard let n = byView[ObjectIdentifier(sender)] else { return }
        let picked = sender.doubleValue
        // With a `value`, keep showing the engine's until it answers.
        if let held = n.attrs["value"].flatMap({ Double($0) }) { sender.doubleValue = held }
        dispatch("change", at: n, text: picked == picked.rounded() ? String(Int(picked)) : String(picked))
    }

    /// `ui-progress spinner`: a ring, indeterminate (and turning) without a `value`.
    func makeProgress(_ n: Node) -> NSView {
        let bar = NSProgressIndicator()
        bar.isIndeterminate = false
        bar.minValue = 0
        if n.attrs["spinner"] == nil {
            bar.style = .bar
            return bar
        }
        bar.style = .spinning
        if n.attrs["value"] == nil {
            bar.isIndeterminate = true
            bar.startAnimation(nil)
        }
        return bar
    }

    /// The attributes of these elements that `applyAttr` does not handle. False: not one of them.
    func applyGroupAttr(_ n: Node, _ name: String, _ value: String?) -> Bool {
        switch (n.view, name) {
        case (let tabs as TabsView, "value"):
            tabs.select(value)
        case (let tabs as TabsView, "aria-label"):
            tabs.setAccessibilityLabel(Host.accessibleName(value))
        // The title of a page is its item's label (`refresh` of the tabs).
        case (is TabPage, "title"):
            if let parent = n.parent { markChildren(parent) }
        case (let box as GroupBox, "title"):
            box.title = value ?? ""
        case (let box as GroupBox, "padding"):
            let e = Host.insets(value ?? "8 8 8 8")
            box.insets = [Double(e.top), Double(e.left), Double(e.bottom), Double(e.right)]
        case (let view as DisclosureView, "title"):
            view.caption.stringValue = value ?? ""
            view.button.setAccessibilityLabel(Host.accessibleName(value))
            view.button.cell?.setAccessibilityLabel(Host.accessibleName(value))
        case (let view as DisclosureView, "open"):
            view.isOpen = value == "true"
        // The link is titled by its text (`refresh`); `href` is read when it is followed.
        case (is LinkButton, "href"):
            break
        case (let meter as NSLevelIndicator, "min"):
            meter.minValue = Double(value ?? "") ?? 0
            setMeter(meter, n)
        case (let meter as NSLevelIndicator, "max"):
            meter.maxValue = Double(value ?? "") ?? 1
            setMeter(meter, n)
        case (let meter as NSLevelIndicator, "value"), (let meter as NSLevelIndicator, "low"),
             (let meter as NSLevelIndicator, "high"), (let meter as NSLevelIndicator, "optimum"):
            setMeter(meter, n)
        case (let meter as NSLevelIndicator, "kind"):
            switch value ?? "continuous" {
            case "continuous": meter.levelIndicatorStyle = .continuousCapacity
            case "discrete": meter.levelIndicatorStyle = .discreteCapacity
            case "rating": meter.levelIndicatorStyle = .rating
            case "relevancy": meter.levelIndicatorStyle = .relevancy
            case let other: fatal("meter kind \(other) is not continuous, discrete, rating or relevancy")
            }
        case (let meter as NSLevelIndicator, "editable"):
            meter.isEditable = value != nil
        case (let bar as NSProgressIndicator, "value") where bar.style == .spinning:
            if let value {
                bar.stopAnimation(nil)
                bar.isIndeterminate = false
                bar.doubleValue = Double(value) ?? 0
            } else {
                bar.isIndeterminate = true
                bar.startAnimation(nil)
            }
        default:
            return false
        }
        return true
    }

    /// The level and its colours, after any of the numbers changed: attributes arrive in any
    /// order. As html: with `optimum` under `low`, high levels are bad; over `high`, low levels.
    private func setMeter(_ meter: NSLevelIndicator, _ n: Node) {
        func number(_ name: String) -> Double? { n.attrs[name].flatMap { Double($0) } }
        let low = number("low") ?? meter.minValue
        let high = number("high") ?? meter.maxValue
        // A level the value never reaches: no warning and no critical colour.
        var warning = meter.maxValue + 1
        var critical = meter.maxValue + 1
        if let optimum = number("optimum") {
            if optimum < low {
                warning = low
                critical = high
            } else if optimum > high {
                warning = high
                critical = low
            }
        }
        meter.warningValue = warning
        meter.criticalValue = critical
        meter.doubleValue = number("value") ?? meter.minValue
    }
}
