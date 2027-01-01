// From roc-native-macos 1b4142f6f5ceea9915662bfb3568bdb12b0230c9, UPL 1.0 (see platforms/macos/LICENSE-UPL)
// AppKit views for the `ui-*` elements, and AppKit events back into the engine.

import AppKit

/// A view whose origin is its top-left, so a scroll area's content starts at the top.
final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}

/// A scroll view that takes the window's slack: it opens at its
/// `opening-height` and, once the window has been sized for it (`settled`),
/// gives that up so the window can size it within its `height`.
class Box: NSScrollView {
    var settled = false
}

/// `ui-scroll`: a stack in a scrolling view along its `axis`: `vertical` (the default), a
/// `horizontal` row, or `both`, where the stack keeps its natural size and the view scrolls
/// either way.
final class ScrollBox: Box {
    let stack = NSStackView()

    init(axis: String) {
        super.init(frame: .zero)
        let horizontal = axis == "horizontal"
        let both = axis == "both"
        hasVerticalScroller = !horizontal
        hasHorizontalScroller = horizontal || both
        autohidesScrollers = true
        drawsBackground = false
        let document = FlippedView()
        document.translatesAutoresizingMaskIntoConstraints = false
        stack.orientation = horizontal ? .horizontal : .vertical
        stack.alignment = horizontal ? .centerY : .leading
        stack.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(stack)
        documentView = document
        appkitCount("constraints", 6)
        var pins = [
            stack.topAnchor.constraint(equalTo: document.topAnchor),
            stack.leadingAnchor.constraint(equalTo: document.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: document.trailingAnchor),
            stack.bottomAnchor.constraint(equalTo: document.bottomAnchor),
            document.topAnchor.constraint(equalTo: contentView.topAnchor),
            document.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
        ]
        if both {
            // The document is at least as big as the view, and as big as the stack when the stack is bigger.
            let wide = document.trailingAnchor.constraint(greaterThanOrEqualTo: contentView.trailingAnchor)
            let tall = document.bottomAnchor.constraint(greaterThanOrEqualTo: contentView.bottomAnchor)
            wide.priority = .init(750)
            tall.priority = .init(750)
            pins += [wide, tall]
        } else if horizontal {
            pins.append(document.bottomAnchor.constraint(equalTo: contentView.bottomAnchor))
        } else {
            pins.append(document.trailingAnchor.constraint(equalTo: contentView.trailingAnchor))
        }
        NSLayoutConstraint.activate(pins)
    }

    required init?(coder: NSCoder) { fatal("ScrollBox is not archived") }
}

/// `ui-text`: a label. A wrapping one (`overflow` `wrap`) has no width of
/// its own; it wraps to the width its frame is given (`width` `fill` or a
/// bound), and its height follows from that width.
final class Label: NSTextField {
    private var wraps: Bool { maximumNumberOfLines != 1 }

    override var intrinsicContentSize: NSSize {
        var size = super.intrinsicContentSize
        if wraps { size.width = NSView.noIntrinsicMetric }
        return size
    }

    override func layout() {
        super.layout()
        if wraps, preferredMaxLayoutWidth != frame.width {
            preferredMaxLayoutWidth = frame.width
            invalidateIntrinsicContentSize()
        }
    }
}

/// `ui-box`: one child inside `insets`, over a rounded fill with a border.
/// It draws with `NSColor`s in `draw(_:)`, where AppKit has set the view's
/// appearance, so a semantic or adaptive colour follows light and dark mode.
class Surface: NSView {
    var fill: NSColor = .clear { didSet { needsDisplay = true } }
    var border: Stroke = .none {
        didSet {
            // Drawn from here on: the layer stops drawing its own fill.
            if case .dashed = border, let layer {
                layer.backgroundColor = nil
                layer.borderWidth = 0
                layer.cornerRadius = 0
            }
            updateBackdrop()
            needsDisplay = true
        }
    }
    var radius: Double = 8 {
        didSet {
            updateBackdrop()
            needsDisplay = true
        }
    }
    /// A material, a gradient or a shadow (Looks.swift).
    var looks = BoxLooks() { didSet { updateBackdrop() } }
    /// The view of those looks and of single sides, behind the child.
    var backdrop: BoxBackdrop?
    private(set) var child: NSView?
    private var pins: [NSLayoutConstraint] = []
    /// Top, leading, bottom, trailing (Doubles: a stored NSEdgeInsets would
    /// make Swift emit field metadata naming CGFloat, an overlay symbol).
    var insets: [Double] = [12, 12, 12, 12] {
        didSet { place() }
    }

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
    }

    required init?(coder: NSCoder) { fatal("Surface is not archived") }

    /// Hold `view` (or nothing) as the child.
    func hold(_ view: NSView?) {
        if child === view { return }
        child?.removeFromSuperview()
        child = view
        guard let view else { pins = []; return }
        view.translatesAutoresizingMaskIntoConstraints = false
        addSubview(view)
        place()
    }

    private func place() {
        NSLayoutConstraint.deactivate(pins)
        guard let view = child else { pins = []; return }
        pins = [
            view.topAnchor.constraint(equalTo: topAnchor, constant: insets[0]),
            view.leadingAnchor.constraint(equalTo: leadingAnchor, constant: insets[1]),
            trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: insets[3]),
            bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: insets[2]),
        ]
        appkitCount("constraints", pins.count)
        NSLayoutConstraint.activate(pins)
    }

    /// A fill and a solid border are the layer's own properties: no
    /// backing store to draw into, which at 100,000 boxes was 1.5 GB of
    /// Core Animation memory and most of the first frame's time. A dashed
    /// border is drawn (`draw(_:)`).
    override var wantsUpdateLayer: Bool {
        if case .dashed = border { return false }
        return true
    }

    override func setFrameSize(_ size: NSSize) {
        super.setFrameSize(size)
        backdrop?.frame = bounds
    }

    override func updateLayer() {
        guard let layer else { return }
        var lineWidth: Double = 0
        var stroke = NSColor.clear
        if case let .solid(color, width) = border {
            lineWidth = width
            stroke = color
        }
        // As `draw(_:)` strokes a path inset by half the line: the outer
        // corner radius is the radius plus half the line.
        layer.cornerRadius = radius + lineWidth / 2
        layer.backgroundColor = fill.cgColor
        layer.borderWidth = lineWidth
        layer.borderColor = stroke.cgColor
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        var lineWidth: Double = 0
        switch border {
        case .none, .sides: break
        case let .solid(_, width), let .dashed(_, width): lineWidth = width
        }
        let rect = bounds.insetBy(dx: lineWidth / 2, dy: lineWidth / 2)
        let path = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
        fill.setFill()
        path.fill()
        switch border {
        case .none, .sides:
            break
        case let .solid(color, width):
            path.lineWidth = width
            color.setStroke()
            path.stroke()
        case let .dashed(color, width):
            path.lineWidth = width
            path.setLineDash([6, 4], count: 2, phase: 0)
            color.setStroke()
            path.stroke()
        }
    }
}

extension Host {
    // MARK: Views

    /// Give an element its AppKit view, decided once by its name.
    func makeView(_ n: Node) {
        // `ui-hover` has no view: its child's stands in its place (Hover.swift). Nor has the
        // implicit `app` element, which holds the windows (Windows.swift), or a `ui-form-row`,
        // whose cells its grid holds (Layouts.swift).
        guard n.view == nil, let name = n.name, name != "ui-hover", name != Host.appName, !Host.isMenuElement(n),
              !Host.isDialogPart(n), name != Host.formRowName, name != Host.dockTileName,
              !Host.isColumn(n) else { return }
        let view: NSView
        switch name {
        case "ui-hstack", "ui-vstack", "ui-form", "ui-row":
            let stack = Stack()  // Frames.swift
            let horizontal = name == "ui-hstack" || name == "ui-row"
            stack.orientation = horizontal ? .horizontal : .vertical
            stack.alignment = horizontal ? .centerY : .leading
            stack.spacing = 8
            view = stack
        case "ui-box":
            view = Surface()
        case "ui-flow", "ui-grid":
            let flow = FlowView(grid: name == "ui-grid")  // Layouts.swift
            flowViews.add(flow)
            view = flow
        case "ui-form-grid":
            view = FormGridView.make()  // Layouts.swift
        case "ui-scroll":
            let box = ScrollBox(axis: n.attrs["axis"] ?? "vertical")  // `axis` is static: the view is made with it
            box.setContentHuggingPriority(.init(1), for: .vertical)
            view = box
        case "ui-list":
            let box = ListBox(host: self)
            box.setContentHuggingPriority(.init(1), for: .vertical)
            view = box
        case "ui-outline":
            let box = OutlineBox(host: self)  // Outline.swift
            box.setContentHuggingPriority(.init(1), for: .vertical)
            view = box
        case "ui-tiles":
            let box = TilesBox(host: self)  // Tiles.swift
            box.setContentHuggingPriority(.init(1), for: .vertical)
            view = box
        case "ui-text":
            let label = Label(labelWithString: "")
            setOverflow(label, "truncate-tail")  // upstream's default, which a template that omits `overflow` relies on
            view = label
        case "ui-button":
            view = NSButton(title: "", target: self, action: #selector(pressed(_:)))
        case "ui-text-field":
            view = makeTextField(n)  // Fields.swift
        case "ui-token-field":
            view = makeTokenField(n)  // TokenInput.swift
        case "ui-editable-text":
            view = makeEditableText(n)  // EditableText.swift
        case "ui-search-field":
            view = makeSearchField(n)
        case "ui-combo-box":
            view = makeComboBox(n)
        case "ui-text-area":
            let scroll = NSTextView.scrollableTextView()
            scroll.borderType = .bezelBorder
            if let text = scroll.documentView as? NSTextView {
                text.isRichText = false
                text.allowsUndo = true
                text.font = .systemFont(ofSize: NSFont.systemFontSize)
                text.textContainerInset = NSSize(width: 4, height: 6)
                text.delegate = self
                byView[ObjectIdentifier(text)] = n
                watchSelections()
            }
            view = scroll
        case "ui-checkbox":
            view = ToggleButton(checkboxWithTitle: "", target: self, action: #selector(toggled(_:)))
        case "ui-radio":
            view = ToggleButton(radioButtonWithTitle: "", target: self, action: #selector(radioPicked(_:)))
        case "ui-slider":
            let slider = NSSlider(value: 0, minValue: 0, maxValue: 100, target: self, action: #selector(slid(_:)))
            slider.isContinuous = true
            view = slider
        case "ui-switch":
            view = makeSwitch(n)  // Choices.swift
        case "ui-stepper":
            view = makeStepper()
        case "ui-dropdown":
            let popup = NSPopUpButton(frame: .zero, pullsDown: false)
            popup.target = self
            popup.action = #selector(chose(_:))
            view = popup
        case "ui-menu-button":
            let popup = NSPopUpButton(frame: .zero, pullsDown: true)
            popup.menu = NodeMenu(node: n, host: self)  // Menus.swift
            view = popup
        case "ui-segmented":
            let control = NSSegmentedControl()
            control.trackingMode = .selectOne
            control.target = self
            control.action = #selector(segmentChanged(_:))
            view = control
        case "ui-image":
            let image = NSImageView()
            image.symbolConfiguration = NSImage.SymbolConfiguration(textStyle: .body, scale: .medium)
            view = image
        case "ui-asset-image":
            view = Picture()  // Assets.swift
        case "ui-progress":
            view = makeProgress(n)  // Groups.swift
        case "ui-date-picker":
            view = makePicker(showsDate: true)  // Pickers.swift
        case "ui-time-picker":
            view = makePicker(showsDate: false)
        case "ui-color-picker":
            view = makeColorPicker()
        case "ui-tabs":
            view = makeTabs()
        case "ui-tab":
            view = TabPage()
        case "ui-group-box":
            view = GroupBox()
        case "ui-disclosure":
            view = makeDisclosure(n)
        case "ui-link":
            view = makeLink()
        case "ui-meter":
            view = makeMeter()
        case "ui-shortcut":
            // Only its key handler matters; a hidden view takes no room in a stack.
            view = NSView()
            view.isHidden = true
        case "ui-divider":
            let box = NSBox()
            box.boxType = .separator
            view = box
        case "ui-spacer":
            let spacer = NSView()
            spacer.setContentHuggingPriority(.init(1), for: .horizontal)
            spacer.setContentHuggingPriority(.init(1), for: .vertical)
            view = spacer
        case "ui-file-button", "ui-drop-zone":
            view = makeFileView(name)  // Files.swift
        case "ui-drag-source":
            view = makeDragSource()  // DragSource.swift
        case "ui-surface":
            let surface = DrawingSurface()  // Drawing.swift
            // The shader status, as the surface's `shader` event. It is settled at the
            // batch's end (Drawing.swift `settleSurfaces`), so the event is queued and is
            // the next turn after the batch's.
            surface.onShaderStatus = { [weak self, weak n] status in
                guard let self, let n, n.view != nil else { return }
                self.dispatch("shader", at: n, text: status)
            }
            view = surface
            watchSurfaceSources()
        case "ui-overlay":
            view = Overlay(host: self)  // Drawing.swift
        case "ui-gpu-surface":
            let surface = GpuSurface(frame: .zero)  // GpuSurface.swift
            surface.onReport = { [weak self] in self?.frames.sync() }
            view = surface
        case "ui-sheet":
            // The sheet's root stack; its page and window come at its first sync (Dialogs.swift).
            let stack = Stack()  // Frames.swift
            stack.orientation = .vertical
            stack.alignment = .leading
            stack.spacing = 8
            view = stack
        case "ui-window":
            // The window's root stack; its page and NSWindow come at the batch's end (Windows.swift).
            view = makeWindowStack()
        case "ui-popover":
            // Its content; the NSPopover comes at the batch's end (Popovers.swift).
            view = makePopoverStack()
        case "ui-split":
            view = makeSplit()  // Panes.swift
        case "ui-panes", "ui-sidebar", "ui-inspector":
            // Stacks; the window's split view controller comes at the batch's end (Panes.swift).
            view = makePaneStack(n)
        default:
            fatal("<\(name)> is not a native element this host knows")
        }
        // What the view hugs and resists with before any `width`, `height`
        // or `squeeze` attribute, so `auto` and `standard` can return to it.
        n.natural = Natural(
            hugWidth: view.contentHuggingPriority(for: .horizontal),
            hugHeight: view.contentHuggingPriority(for: .vertical),
            resist: view.contentCompressionResistancePriority(for: .horizontal))
        n.view = view
        appkitCount("makeView")
        byView[ObjectIdentifier(view)] = n
    }

    func setAttr(_ n: Node, _ name: String, _ value: String?) {
        if let value { n.attrs[name] = value } else { n.attrs.removeValue(forKey: name) }
        if !Host.paintOnly(name) { relayout = true }
        applyAttr(n, name, value)
    }

    /// Attributes that change how a view draws but never its size or place:
    /// a batch that only sets these needs a display, not a layout pass.
    static func paintOnly(_ name: String) -> Bool {
        switch name {
        case "fill", "border", "radius", "color", "tint", "shadow", "material", "gradient": return true
        // A name or a tooltip is not drawn at all.
        case "aria-label", "tooltip": return true
        // Read when the text changes (`announceIfLive`).
        case "aria-live": return true
        // The invalid look is a border and a flag (FM11).
        case "invalid": return true
        // A drawing surface's scene and look redraw it alone (Drawing.swift).
        case "selection": return true
        case "scene", "background", "pacing", "trail", "reset", "space": return true
        default: return false
        }
    }

    /// Apply one attribute to the live control. A control's own state
    /// (`value`, `checked`) is only written when it differs, so an edit in
    /// progress is not disturbed by the engine echoing it back. Look
    /// attributes use the closed grammar in docs/architecture.adoc; a word
    /// outside it is a fatal error.
    func applyAttr(_ n: Node, _ name: String, _ value: String?) {
        // The menu elements have no view: their menu reads them (Menus.swift).
        if Host.isMenuElement(n) { return }
        // A toolbar's items are made from their nodes (Toolbar.swift).
        if Host.isToolbarPart(n) { return }
        if n.name == Host.formRowName { return }
        // A dialog's parts have views only while its alert is up (Dialogs.swift).
        if Host.isDialogPart(n) && n.view == nil { return }
        // What a menu button shows is the first item of its menu.
        if n.name == Host.menuButtonName, ["title", "icon", "title-display"].contains(name) {
            (n.view as? NSPopUpButton).flatMap { $0.menu as? NodeMenu }?.rebuild()
            // With its title hidden, the title still names the button.
            if n.attrs["title-display"] == "hidden" {
                (n.view as? NSPopUpButton)?.setAccessibilityLabel(Host.accessibleName(n.attrs["aria-label"]) ?? n.attrs["title"])
            }
            return
        }
        // Drawing surfaces and overlays (Drawing.swift).
        if applyDrawingAttr(n, name, value) { return }
        // A window's own attributes go to its NSWindow, once its page is made (Windows.swift).
        if n.name == Host.windowName, Host.windowAttributes.contains(name) {
            if let page = page(of: n) { applyWindowAttr(page, name, value) }
            return
        }
        // A popover's edge is read when it shows (Popovers.swift).
        if n.name == Host.popoverName, name == "edge" { return }
        // Split views and panes (Panes.swift).
        if applyPaneAttr(n, name, value) { return }
        // Switches, steppers and a slider's `step` (Choices.swift).
        if applyChoiceAttr(n, name, value) { return }
        // Date, time and color pickers (Pickers.swift).
        if applyPickerAttr(n, name, value) { return }
        // Links, meters and spinners (Groups.swift).
        if applyGroupAttr(n, name, value) { return }
        // The shadow, material and gradient of a box (Looks.swift).
        if applyLooksAttr(n, name, value) { return }
        // Flow and grid layouts (Layouts.swift).
        if applyLayoutAttr(n, name, value) { return }
        // The sort arrow and autosave name of a table (Tables.swift).
        if applyTableAttr(n, name, value) { return }
        // A `secure={Bool}` field is a container (Fields.swift): the frame is the container's,
        // every other attribute is the field's in it.
        let view = ["width", "height", "squeeze"].contains(name) ? n.view : n.control
        switch (view, name) {
        // Frame: any element
        case (let view?, "width"):
            setLength(view, n, .horizontal, value)
        case (let view?, "height"):
            setLength(view, n, .vertical, value)
        // FM11: `id` names the view (the target of `ctx.focus!("#id")`, and of UI tests);
        // `invalid` is the error state of a field after a failed check.
        case (let view?, "id"):
            view.setAccessibilityIdentifier(value)
        // MS-T1: the hover tip of any element; an empty one is none.
        case (let view?, "tooltip"):
            view.toolTip = value.flatMap { $0.isEmpty ? nil : $0 }
        case (let view?, "invalid"):
            setInvalid(view, value == "true")
        case (let view?, "squeeze"):
            let natural = n.natural?.resist ?? .init(750)
            let priority: NSLayoutConstraint.Priority
            switch value ?? "standard" {
            case "standard": priority = natural
            case "yield": priority = .init(250)
            case "resist": priority = .init(999)
            case let other: fatal("squeeze \(other) is not standard, yield or resist")
            }
            view.setContentCompressionResistancePriority(priority, for: .horizontal)
            if view is Stack { markChildren(n) }
        // GPU surfaces (GpuSurface.swift)
        case (let surface as GpuSurface, "name"):
            surface.setName(value ?? "")
        // Layout
        case (let stack as NSStackView, "spacing"), (let stack as NSStackView, "padding"),
             (let stack as NSStackView, "align"), (let stack as NSStackView, "distribution"):
            configure(stack, n)
        case (let box as ScrollBox, "spacing"), (let box as ScrollBox, "padding"):
            configure(box.stack, n)
        case (let box as Box, "opening-height"):
            setSize(box, "opening", value.map { Host.points($0, name) }, priority: .init(box.settled ? 49 : 300))
        case (let box as Box, "opening-width"):
            setSize(box, "width-opening", value.map { Host.points($0, name) }, priority: .init(box.settled ? 49 : 300))
        // Secure fields (Fields.swift)
        case (_, "secure"):
            (n.view as? SecureField)?.setSecure(value == "true", of: n, in: self)
        // Token fields and editable labels (TokenInput.swift, EditableText.swift)
        case (let field as TokenInput, "value"):
            if holdsValue(of: n) { break }
            field.show(Host.choices(value))
        case (let label as EditableLabel, "value"):
            label.write(value ?? "")
        case (let label as EditableLabel, "enabled"):
            label.locked = value == "false"
        case (let label as EditableLabel, "background"):
            label.ground = value.map(Host.color)
        // The caret of a text field or text area (Selection.swift)
        case (_, "selection"):
            applySelection(n)
        case (let field as NSTextField, "autofill"):
            field.contentType = value.flatMap(Host.contentType)
        // Surfaces
        case (let surface as Surface, "fill"):
            surface.fill = Host.color(value ?? "clear")
        case (let surface as Surface, "border"):
            surface.border = Host.stroke(value ?? "none")
        case (let surface as Surface, "radius"):
            surface.radius = Host.points(value ?? "0", name)
        case (let surface as Surface, "padding"):
            let e = Host.insets(value ?? "0 0 0 0")
            surface.insets = [e.top, e.left, e.bottom, e.right]
        // Text
        case (let label as NSTextField, "text-style"), (let label as NSTextField, "font-size"),
             (let label as NSTextField, "weight"), (let label as NSTextField, "design"),
             (let label as NSTextField, "face"):
            label.font = Host.font(n.attrs)
        case (let label as NSTextField, "color"):
            label.textColor = Host.color(value ?? "label")
        case (let label as NSTextField, "overflow"):
            setOverflow(label, value ?? "truncate-tail")
        case (let label as NSTextField, "text-align"):
            label.alignment = Host.textAlignment(value ?? "natural")
        // Symbols
        case (let image as NSImageView, "color"):
            image.contentTintColor = Host.color(value ?? "label")
        case (let image as NSImageView, "symbol"):
            image.image = value.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: Host.accessibleName(n.attrs["aria-label"]) ?? $0) }
        case (let image as NSImageView, "text-style"), (let image as NSImageView, "scale"):
            image.symbolConfiguration = NSImage.SymbolConfiguration(
                textStyle: Host.textStyle(n.attrs["text-style"] ?? "body"),
                scale: Host.symbolScale(n.attrs["scale"] ?? "medium"))
        // Asset images (Assets.swift)
        case (let picture as Picture, "asset"):
            picture.show(asset: value ?? "")
        case (let picture as Picture, "src"):
            picture.show(src: value ?? "")
        case (let picture as Picture, "scaling"):
            picture.scaling = Host.imageScaling(value ?? "fit")
        case (let picture as Picture, "aria-label"):
            picture.label(value ?? "")
        // Choices
        case (let combo as NSComboBox, "choices"):
            combo.removeAllItems()
            combo.addItems(withObjectValues: Host.choices(value))
        case (let popup as NSPopUpButton, "choices"):
            popup.removeAllItems()
            popup.addItems(withTitles: Host.choices(value))
            popup.selectItem(withTitle: n.attrs["value"] ?? "")
        case (let popup as NSPopUpButton, "value"):
            if popup.titleOfSelectedItem != value { popup.selectItem(withTitle: value ?? "") }
        case (let control as NSSegmentedControl, "choices"):
            let titles = Host.choices(value)
            control.segmentCount = titles.count
            for (i, title) in titles.enumerated() { control.setLabel(title, forSegment: i) }
            selectSegment(control, n.attrs["value"])
        case (let control as NSSegmentedControl, "value"):
            selectSegment(control, value)
        // Progress
        case (let bar as NSProgressIndicator, "max"):
            bar.maxValue = Double(value ?? "") ?? 100
        case (let bar as NSProgressIndicator, "indeterminate"):
            bar.isIndeterminate = value != nil
        case (let bar as NSProgressIndicator, "value"):
            if bar.isIndeterminate {
                if value == "1" { bar.startAnimation(nil) } else { bar.stopAnimation(nil) }
            } else {
                bar.doubleValue = Double(value ?? "") ?? 0
            }
        case (let bar as NSProgressIndicator, "size"):
            bar.controlSize = Host.controlSize(value ?? "regular")
        // Text area
        case (let scroll as NSScrollView, "value") where n.name == "ui-text-area":
            // A value written while an input method composes waits (TextEditing.swift).
            if holdsValue(of: n) { break }
            if let text = scroll.documentView as? NSTextView, text.string != (value ?? "") {
                text.string = value ?? ""
                applySelection(n)
            }
        // The accessible name (AXDescription: `accessibilityLabel`, NSAccessibilityProtocols.h).
        // A single-celled control is no element of its own ("NSControls are ignored when they
        // are single-celled", NSAccessibility.h `accessibilityIsIgnored`): its cell, which
        // conforms to NSAccessibility (NSCell.h), is the element the AX tree shows, so the name
        // goes on the cell too. A text field, slider, pop-up button and segmented control (its
        // radio group) answer through their cell. A text area's name is its text view's. Empty
        // or removed: nil, no name of our own. The host makes a node's view once (`makeView`)
        // and never replaces a control's cell, so nothing drops the name later.
        // A button, checkbox and file button (NSButton) take the control case below. An SF
        // Symbol image (NSImageView, single-celled) takes it on the view and cell, and its image
        // is made again with the name as its description, so the symbol name is never spoken
        // over it. A progress bar is a view with no cell. A list's name is its NSTableView's
        // (the table VoiceOver enters), not its scroll view's.
        case (let scroll as NSScrollView, "aria-label") where n.name == "ui-text-area":
            scroll.documentView?.setAccessibilityLabel(Host.accessibleName(value))
        case (let list as ListBox, "aria-label"):
            list.table.setAccessibilityLabel(Host.accessibleName(value))
        case (let outline as OutlineBox, "aria-label"):
            outline.table.setAccessibilityLabel(Host.accessibleName(value))
        // A named stack is a group to VoiceOver ("Size, group"), as the radios of a choice.
        case (let stack as Stack, "aria-label"):
            let label = Host.accessibleName(value)
            stack.setAccessibilityElement(label != nil)
            stack.setAccessibilityRole(.group)
            stack.setAccessibilityLabel(label)
        case (let bar as NSProgressIndicator, "aria-label"):
            bar.setAccessibilityLabel(Host.accessibleName(value))
        case (let image as NSImageView, "aria-label"):
            image.setAccessibilityLabel(Host.accessibleName(value))
            image.cell?.setAccessibilityLabel(Host.accessibleName(value))
            if n.attrs["symbol"] != nil { applyAttr(n, "symbol", n.attrs["symbol"]) }
        case (let control as NSControl, "aria-label"):
            control.setAccessibilityLabel(Host.accessibleName(value))
            control.cell?.setAccessibilityLabel(Host.accessibleName(value))  // the cell's name (ax-mutant)
        // Controls
        case (let field as NSTextField, "value"):
            if holdsValue(of: n) { break }
            if field.stringValue != (value ?? "") {
                appkitCount("stringValue")
                field.stringValue = value ?? ""
                applySelection(n)
            }
        case (let field as NSTextField, "placeholder"):
            field.placeholderString = value
        // FM11: the most characters the field takes. A formatter refuses the typing that would
        // pass it (an edit that cannot fit changes nothing, as a paste past the limit).
        case (let field as NSTextField, "maxlength"):
            field.formatter = value.flatMap { Int($0) }.map { MaxLength($0) }
        case (let field as NSTextField, "bezel"):
            field.isBezeled = true
            switch value ?? "square" {
            case "square": field.bezelStyle = .squareBezel
            case "rounded": field.bezelStyle = .roundedBezel
            case let other: fatal("text field bezel \(other) is not square or rounded")
            }
        case (let button as NSButton, "checked"):
            button.state = value == "true" ? .on : .off
        case (let button as NSButton, "title"):
            button.title = value ?? ""
        case (let button as NSButton, "bezel"):
            setBezel(button, value ?? "push")
            // Which part a `tint` colours depends on the bezel.
            applyTint(button, n.attrs["tint"])
        case (let button as NSButton, "role"):
            setRole(button, n, value ?? "normal")
        case (let button as NSButton, "submit"):
            setRole(button, n, n.attrs["role"] ?? "normal")
        case (let button as NSButton, "icon"):
            let icon = value ?? "none"
            if icon == "none" {
                button.image = nil
            } else if icon.hasPrefix("symbol:") {
                let symbol = String(icon.dropFirst("symbol:".count))
                button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: symbol)
            } else {
                fatal("icon \(icon) is not none or symbol:NAME")
            }
            setTitleDisplay(button, n.attrs["title-display"] ?? "visible")
        case (let button as NSButton, "title-display"):
            setTitleDisplay(button, value ?? "visible")
        case (let control as NSControl, "size"):
            let size = Host.controlSize(value ?? "regular")
            control.controlSize = size
            if !(control is NSSlider) { control.font = Host.controlFont(n.attrs) }
        case (let control as NSControl, "enabled"):
            // A field that goes disabled commits its composition first.
            if value == "false" { commitComposition(of: n) }
            switch value ?? "true" {
            case "true": control.isEnabled = true
            case "false": control.isEnabled = false
            case let other: fatal("enabled \(other) is not true or false")
            }
        // A slider clamps its value to its range, and attributes arrive in
        // any order: a new range applies the engine's value again, as a new
        // pop-up's choices select its value again.
        case (let slider as NSSlider, "min"):
            slider.minValue = Double(value ?? "") ?? 0
            setTicks(slider, n)
            applyAttr(n, "value", n.attrs["value"])
        case (let slider as NSSlider, "max"):
            slider.maxValue = Double(value ?? "") ?? 100
            setTicks(slider, n)
            applyAttr(n, "value", n.attrs["value"])
        case (let slider as NSSlider, "value"):
            let v = Double(value ?? "") ?? 0
            if slider.doubleValue != v { slider.doubleValue = v }
        default:
            break
        }
        // Setting a button's title, bezel or size can move its image, and
        // the attributes arrive in any order: place the image last.
        if let button = n.view as? NSButton, !(button is NSPopUpButton), ["title", "bezel", "size", "icon", "title-display"].contains(name) {
            setTitleDisplay(button, n.attrs["title-display"] ?? "visible")
        }
    }

    /// The invalid look (FM11): the error ring, and the state for VoiceOver. AppKit has no public
    /// setter of the `AXInvalid` attribute, so the state is the control's help text.
    func setInvalid(_ view: NSView, _ on: Bool) {
        let target = (view as? NSScrollView)?.documentView ?? view
        target.setAccessibilityHelp(on ? "Invalid" : nil)
        view.wantsLayer = true
        view.layer?.borderColor = NSColor.systemRed.cgColor
        view.layer?.borderWidth = on ? 2 : 0
        view.layer?.cornerRadius = on ? 4 : 0
    }

    /// A stack's `spacing`, `padding`, `align` and `distribution` attributes.
    func configure(_ stack: NSStackView, _ n: Node) {
        stack.spacing = Host.points(n.attrs["spacing"] ?? "8", "spacing")
        stack.edgeInsets = Host.insets(n.attrs["padding"] ?? "0 0 0 0")
        let align = n.attrs["align"]
        if stack.orientation == .vertical {
            switch align ?? "leading" {
            case "leading", "fill": stack.alignment = .leading
            case "center": stack.alignment = .centerX
            case "trailing": stack.alignment = .trailing
            case let other: fatal("vertical stack align \(other) is not leading, center, trailing or fill")
            }
        } else {
            switch align ?? "center" {
            case "top", "fill": stack.alignment = .top
            case "center": stack.alignment = .centerY
            case "bottom": stack.alignment = .bottom
            case "first-baseline": stack.alignment = .firstBaseline
            case let other: fatal("horizontal stack align \(other) is not top, center, bottom, first-baseline or fill")
            }
        }
        // `gravity` may become `.fill` in `layoutPass` (a stack holding a scroll area).
        switch n.attrs["distribution"] ?? "gravity" {
        case "gravity": break
        case "fill": stack.distribution = .fill
        case "fill-equally": stack.distribution = .fillEqually
        case "fill-proportionally": stack.distribution = .fillProportionally
        case "equal-spacing": stack.distribution = .equalSpacing
        case "equal-centering": stack.distribution = .equalCentering
        case let other: fatal("distribution \(other) is not in the grammar")
        }
        markChildren(n)
    }

    /// An `aria-label` as AppKit takes it: an empty one is no name.
    static func accessibleName(_ value: String?) -> String? {
        value?.isEmpty == false ? value : nil
    }

    static func choices(_ value: String?) -> [String] {
        guard let value, !value.isEmpty else { return [] }
        return value.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
    }

    func selectSegment(_ control: NSSegmentedControl, _ value: String?) {
        for i in 0..<control.segmentCount where control.label(forSegment: i) == value {
            if control.selectedSegment != i { control.selectedSegment = i }
            return
        }
        control.selectedSegment = -1
    }

    // MARK: Look grammar (docs/architecture.adoc)

    /// A whole number of points.
    static func points(_ text: String, _ what: String) -> CGFloat {
        guard let n = UInt32(text) else { fatal("\(what) \(text) is not a whole number of points") }
        return CGFloat(Double(n))
    }

    /// `TOP LEADING BOTTOM TRAILING`.
    static func insets(_ text: String) -> NSEdgeInsets {
        let parts = text.split(separator: " ").map(String.init)
        guard parts.count == 4 else { fatal("padding \(text) is not four numbers") }
        return NSEdgeInsets(
            top: points(parts[0], "padding"), left: points(parts[1], "padding"),
            bottom: points(parts[2], "padding"), right: points(parts[3], "padding"))
    }

    static func textStyle(_ word: String) -> NSFont.TextStyle {
        switch word {
        case "large-title": return .largeTitle
        case "title1": return .title1
        case "title2": return .title2
        case "title3": return .title3
        case "headline": return .headline
        case "subheadline": return .subheadline
        case "body": return .body
        case "callout": return .callout
        case "footnote": return .footnote
        case "caption1": return .caption1
        case "caption2": return .caption2
        default: fatal("text style \(word) is not one of AppKit's")
        }
    }

    /// The font a text's `text-style`, `font-size`, `weight` and `design`
    /// name. The style's own font when nothing overrides it; otherwise the
    /// system face at the style's (or the fixed) size, in the named weight
    /// (`standard` being the style's: bold for a headline, else regular).
    static func font(_ attrs: [String: String]) -> NSFont {
        let styleWord = attrs["text-style"] ?? "body"
        let base = NSFont.preferredFont(forTextStyle: textStyle(styleWord))
        let sizeWord = attrs["font-size"] ?? "standard"
        let size = sizeWord == "standard" ? base.pointSize : points(sizeWord, "font-size")
        // A packaged face is one face of one weight: `design` and `weight` do not change it.
        if let font = packagedFont(attrs["face"], size: size) { return font }
        let weightWord = attrs["weight"] ?? "standard"
        let design = attrs["design"] ?? "proportional"
        if weightWord == "standard" && design == "proportional" && sizeWord == "standard" { return base }
        let weight: NSFont.Weight
        switch weightWord {
        case "standard": weight = styleWord == "headline" ? .bold : .regular
        case "light": weight = .light
        case "regular": weight = .regular
        case "medium": weight = .medium
        case "semibold": weight = .semibold
        case "bold": weight = .bold
        case "heavy": weight = .heavy
        default: fatal("weight \(weightWord) is not in the grammar")
        }
        return systemFont(design: design, size: size, weight: weight)
    }

    static func textAlignment(_ word: String) -> NSTextAlignment {
        switch word {
        case "natural": return .natural
        case "leading": return NSApp.userInterfaceLayoutDirection == .rightToLeft ? .right : .left
        case "center": return .center
        case "trailing": return NSApp.userInterfaceLayoutDirection == .rightToLeft ? .left : .right
        case "justified": return .justified
        default: fatal("text align \(word) is not in the grammar")
        }
    }

    func setOverflow(_ label: NSTextField, _ word: String) {
        var lines = 1
        switch word {
        case "clip": label.lineBreakMode = .byClipping
        case "truncate-head": label.lineBreakMode = .byTruncatingHead
        case "truncate-middle": label.lineBreakMode = .byTruncatingMiddle
        case "truncate-tail": label.lineBreakMode = .byTruncatingTail
        case "wrap": label.lineBreakMode = .byWordWrapping; lines = 0
        default:
            guard word.hasPrefix("wrap:"), let n = Int(word.dropFirst("wrap:".count)), n > 0 else { fatal("overflow \(word) is not in the grammar") }
            label.lineBreakMode = .byWordWrapping
            lines = n
        }
        label.maximumNumberOfLines = lines
        label.cell?.wraps = lines != 1
        label.cell?.isScrollable = false
        label.cell?.truncatesLastVisibleLine = true
    }

    static func symbolScale(_ word: String) -> NSImage.SymbolScale {
        switch word {
        case "small": return .small
        case "medium": return .medium
        case "large": return .large
        default: fatal("symbol scale \(word) is not small, medium or large")
        }
    }

    static func controlSize(_ word: String) -> NSControl.ControlSize {
        switch word {
        case "mini": return .mini
        case "small": return .small
        case "regular": return .regular
        case "large": return .large
        default: fatal("control size \(word) is not mini, small, regular or large")
        }
    }

    /// A semantic colour, `clear`, or `adaptive:RRGGBB:RRGGBB` (light, dark).
    static func color(_ word: String) -> NSColor {
        switch word {
        case "label": return .labelColor
        case "secondary-label": return .secondaryLabelColor
        case "tertiary-label": return .tertiaryLabelColor
        case "quaternary-label": return .quaternaryLabelColor
        case "accent": return .controlAccentColor
        case "link": return .linkColor
        case "placeholder-text": return .placeholderTextColor
        case "separator": return .separatorColor
        case "window-background": return .windowBackgroundColor
        case "control-background": return .controlBackgroundColor
        case "under-page-background": return .underPageBackgroundColor
        case "text-background": return .textBackgroundColor
        case "selected-content-background": return .selectedContentBackgroundColor
        case "red": return .systemRed
        case "orange": return .systemOrange
        case "yellow": return .systemYellow
        case "green": return .systemGreen
        case "mint": return .systemMint
        case "teal": return .systemTeal
        case "cyan": return .systemCyan
        case "blue": return .systemBlue
        case "indigo": return .systemIndigo
        case "purple": return .systemPurple
        case "pink": return .systemPink
        case "brown": return .systemBrown
        case "gray": return .systemGray
        case "clear": return .clear
        default:
            let parts = word.split(separator: ":").map(String.init)
            if parts.count == 3, parts[0] == "rgba", let solid = rgb(parts[1]), let alpha = Int(parts[2]) {
                return solid.withAlphaComponent(CGFloat(alpha) / 255)
            }
            guard parts.count == 3, parts[0] == "adaptive", let light = rgb(parts[1]), let dark = rgb(parts[2]) else {
                fatal("colour \(word) is not a semantic colour, adaptive:RRGGBB:RRGGBB or rgba:RRGGBB:A")
            }
            return NSColor(name: nil) { appearance in
                appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            }
        }
    }

    /// Six hexadecimal digits as an sRGB colour.
    static func rgb(_ hex: String) -> NSColor? {
        guard hex.count == 6, let value = UInt32(hex, radix: 16) else { return nil }
        let red = Double((value >> 16) & 0xff) / 255, green = Double((value >> 8) & 0xff) / 255, blue = Double(value & 0xff) / 255
        return NSColor(srgbRed: red, green: green, blue: blue, alpha: 1)
    }

    func setBezel(_ button: NSButton, _ word: String) {
        button.isBordered = word != "borderless"
        switch word {
        case "push", "borderless": button.bezelStyle = .push
        case "flexible-push": button.bezelStyle = .flexiblePush
        case "toolbar": button.bezelStyle = .toolbar
        case "accessory-bar": button.bezelStyle = .accessoryBarAction
        case "badge": button.bezelStyle = .badge
        case "circular": button.bezelStyle = .circular
        case "small-square": button.bezelStyle = .smallSquare
        default: fatal("bezel \(word) is not in the grammar")
        }
    }

    /// `default` answers Return (as a form's submit button does), `cancel`
    /// answers Escape, `destructive` is drawn as destructive.
    func setRole(_ button: NSButton, _ n: Node, _ word: String) {
        let submits = n.attrs["submit"] != nil
        switch word {
        case "normal": button.keyEquivalent = submits ? "\r" : ""
        case "default": button.keyEquivalent = "\r"
        case "cancel": button.keyEquivalent = "\u{1b}"
        case "destructive": button.keyEquivalent = submits ? "\r" : ""
        default: fatal("role \(word) is not normal, default, cancel or destructive")
        }
        button.hasDestructiveAction = word == "destructive"
    }

    /// A hidden title still names the control to VoiceOver; only its symbol
    /// (or a checkbox's box, a radio's dot) is drawn.
    func setTitleDisplay(_ button: NSButton, _ word: String) {
        let marked = ["ui-checkbox", "ui-radio"].contains(byView[ObjectIdentifier(button)]?.name)
        switch word {
        case "visible": button.imagePosition = marked || button.image != nil ? .imageLeading : .noImage
        case "hidden": button.imagePosition = .imageOnly
        default: fatal("title display \(word) is not visible or hidden")
        }
    }

    // MARK: Constraints the host owns

    /// A side's `Length`: its size constraints, and how it hugs. `fill` hugs
    /// least, so the view takes its stack's spare room along the stack, and
    /// is stretched to the stack across it (`arrange`).
    func setLength(_ view: NSView, _ n: Node, _ axis: NSLayoutConstraint.Orientation, _ value: String?) {
        let word = value ?? "auto"
        let side = axis == .horizontal ? "width" : "height"
        var exact: CGFloat?
        var least: CGFloat?
        var most: CGFloat?
        var wanted: CGFloat?
        var fills = false
        let parts = word.split(separator: ":").map(String.init)
        switch parts.first ?? "" {
        case "auto" where parts.count == 1: break
        case "fill" where parts.count == 1: fills = true
        case "fill-at-least" where parts.count == 2: fills = true; least = Host.points(parts[1], side)
        case "fill-at-most" where parts.count == 2:
            // Not stretched by a required constraint (`stretches`): it takes `n` points where
            // there is room, a preference that the stack and the window override.
            fills = true
            most = Host.points(parts[1], side)
            wanted = most
        case "fixed" where parts.count == 2: exact = Host.points(parts[1], side)
        case "at-least" where parts.count == 2: least = Host.points(parts[1], side)
        case "at-most" where parts.count == 2: most = Host.points(parts[1], side)
        case "between" where parts.count == 3:
            least = Host.points(parts[1], side)
            most = Host.points(parts[2], side)
        default: fatal("\(side) \(word) is not in the grammar")
        }
        setSize(view, "\(side)-exact", exact)
        setSize(view, "\(side)-least", least)
        setSize(view, "\(side)-most", most)
        // Below NSLayoutConstraint.Priority.windowSizeStayPut (500), so the window does not grow for it.
        setSize(view, "\(side)-wanted", wanted, priority: .init(499))
        let natural = axis == .horizontal ? n.natural?.hugWidth : n.natural?.hugHeight
        view.setContentHuggingPriority(fills ? .init(1) : natural ?? .init(250), for: axis)
        if let parent = n.parent { markChildren(parent) }
        // Whether a stack is framed depends on its own lengths.
        if view is Stack { markChildren(n) }
    }

    /// Set (or, for nil, drop) one of a view's size constraints, by purpose:
    /// `KEY-exact`, `KEY-least` and `KEY-most` bound a side; `KEY-wanted` is
    /// the size of a `fill-at-most` side and `opening` a scroll area's starting
    /// height, both preferences.
    func setSize(_ view: NSView, _ key: String, _ value: CGFloat?, priority: NSLayoutConstraint.Priority = .required) {
        let id = ObjectIdentifier(view)
        constraints[id]?[key]?.isActive = false
        constraints[id]?[key] = nil
        guard let value else { return }
        let anchor = key.hasPrefix("width") ? view.widthAnchor : view.heightAnchor
        let c: NSLayoutConstraint
        if key.hasSuffix("-least") {
            c = anchor.constraint(greaterThanOrEqualToConstant: value)
        } else if key.hasSuffix("-most") {
            c = anchor.constraint(lessThanOrEqualToConstant: value)
        } else {
            c = anchor.constraint(equalToConstant: value)
        }
        c.priority = priority
        // A view its stack places by frame keeps the constraint for when
        // it is arranged again (Frames.swift).
        c.isActive = !framedViews.contains(id)
        if c.isActive { appkitCount("constraints") }
        constraints[id, default: [:]][key] = c
    }

    /// Whether a length word takes all the room its stack offers: `fill` or
    /// `fill-at-least`. A `fill-at-most` side asks for its limit instead.
    static func stretches(_ word: String) -> Bool { word == "fill" || word.hasPrefix("fill-at-least:") }

    /// Stretch `view` across `stack` (its width in a vertical stack, its
    /// height in a horizontal one), inside the stack's padding, or stop.
    func setFill(_ view: NSView, in stack: NSStackView, _ on: Bool) {
        let id = ObjectIdentifier(view)
        if let c = constraints[id]?["fill"], !on || c.secondItem !== stack {
            c.isActive = false
            constraints[id]?["fill"] = nil
        }
        guard on else { return }
        let vertical = stack.orientation == .vertical
        let inset = vertical ? -(stack.edgeInsets.left + stack.edgeInsets.right) : -(stack.edgeInsets.top + stack.edgeInsets.bottom)
        if let c = constraints[id]?["fill"] {
            c.constant = inset
            c.isActive = true
            appkitCount("constraints")
        } else {
            let c = vertical
                ? view.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: inset)
                : view.heightAnchor.constraint(equalTo: stack.heightAnchor, constant: inset)
            c.isActive = true
            appkitCount("constraints")
            constraints[id, default: [:]]["fill"] = c
        }
    }

    /// Note that `n`'s children or text changed, once per layout pass
    /// however many of them did (a list's million rows).
    func markChildren(_ n: Node) {
        menusTouched(n)
        if n.marked { return }
        n.marked = true
        dirty.append(n)
    }

    func markText(_ n: Node) { markChildren(n) }

    /// The most content the window may show: its screen's visible frame
    /// (less the menu bar and the Dock) less the title bar. A spec's window
    /// is on a virtual screen instead (`SpecScreen`), so the same steps size
    /// the window the same way on any display.
    func windowRoom() -> NSSize { windowRoom(window) }

    func windowRoom(_ window: NSWindow) -> NSSize {
        let unbounded = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        if driven { return SpecScreen.room }
        guard let screen = window.screen else { return unbounded }
        return window.contentRect(forFrameRect: screen.visibleFrame).size
    }

    /// Size the window again for the room it has now: after it moves to
    /// another screen, or a screen's arrangement or resolution changes.
    func refit() {
        relayout = true
        sync()
    }

    /// Bring every view touched by the batch up to date: a text-bearing
    /// control shows its subtree's text, a stack arranges its children's
    /// views, a list applies its row changes. Then size the window: to fit
    /// its content exactly, or, once it holds a scroll area or list, never
    /// smaller than its content needs (the scroll areas take the slack).
    /// A batch that changed no structure, text or layout attribute (a
    /// colour change, the common case of a hover or a timer) skips all of
    /// it: measuring the window rebuilds a constraint solver over every
    /// view, which at 10,000 views takes seconds.
    func sync() {
        guard relayout || !dirty.isEmpty else { return }
        relayout = false
        prepareModals()
        // Deepest first, so a stack is arranged after the stacks inside it
        // have decided whether they are framed and how big they are; one
        // that changes marks its parent, which a later round arranges.
        while !dirty.isEmpty {
            var seen = Set<ObjectIdentifier>()
            var owners: [(depth: Int, node: Node)] = []
            let pending = dirty
            dirty = []
            for start in pending { start.marked = false }
            for start in pending {
                // The nearest element with a view at or above the changed node.
                var cursor: Node? = start
                while let c = cursor, c.view == nil || c.name == nil { cursor = c.parent }
                guard let owner = cursor, seen.insert(ObjectIdentifier(owner)).inserted else { continue }
                var depth = 0
                var up = owner.parent
                while let u = up { depth += 1; up = u.parent }
                owners.append((depth, owner))
            }
            owners.sort { $0.depth > $1.depth }
            for (_, owner) in owners { refresh(owner) }
        }
        // A child of a flow may have a new size: place the children again. (`layoutPass` does
        // not go into a scroll area, so it cannot do this.)
        for flow in flowViews.allObjects { flow.needsLayout = true }
        var unsettled: [Box] = []
        syncing = true
        defer { syncing = false }
        // The implicit window while no `<window>` is mounted, else the page of each, then the
        // sheets'.
        for page in (pages.isEmpty ? [implicit!] : pages) + sheetPages {
            let top = page.node ?? root
            let isWindow = page.node?.name == Host.windowName
            let flexibleNow = layoutPass(top, &unsettled)
            if isWindow && !page.opened { beginOpening(page) }
            if let content = page.window.contentView {
                // Twice: the first pass gives wrapping labels their widths, and
                // with them their heights (`Label`).
                content.layoutSubtreeIfNeeded()
                content.layoutSubtreeIfNeeded()
                // What the content needs, measured on the page's document
                // alone; the window gives it that, within the room its screen
                // has, and the page scrolls what does not fit.
                let fit = panesFit(page, page.document.fittingSize)
                let current = content.frame.size
                let size: NSSize
                if isWindow {
                    size = windowContentSize(page, fit: fit, keepHeight: flexibleNow && page.flexible)
                } else {
                    let window = page.window
                    let room = windowRoom(window)
                    let height = flexibleNow && page.flexible ? max(fit.height, current.height) : fit.height
                    size = NSSize(width: min(max(fit.width, window.contentLayoutRect.width), room.width), height: min(height, room.height))
                    window.contentMinSize = NSSize(width: min(fit.width, room.width), height: min(fit.height, room.height))
                }
                if size != current { page.window.setContentSize(size) }
            }
            page.flexible = flexibleNow
            if isWindow && !page.opened { openWindow(page) }
        }
        // The dividers with a `first-size`, now that the windows have their sizes.
        for split in splitViews.allObjects {
            split.window?.contentView?.layoutSubtreeIfNeeded()
            split.placeFirst()
        }
        presentModals()
        // After the sheets are up: a popover in one needs its window on the screen.
        syncPopovers(&unsettled)
        // The window now has room for each new scroll area's opening
        // height; from here on the window decides it.
        for box in unsettled {
            box.settled = true
            constraints[ObjectIdentifier(box)]?["opening"]?.priority = .init(49)
            constraints[ObjectIdentifier(box)]?["width-opening"]?.priority = .init(49)
        }
    }

    /// Whether `n` holds a scroll area or list outside any other one. A
    /// vertical stack that does, and whose distribution is `gravity`, fills
    /// its height (`.fill`), so the scroll area, which hugs least, takes the
    /// slack; so does a stack with a child that fills along it. Any other
    /// keeps its children at their natural sizes (`.gravityAreas`).
    func layoutPass(_ n: Node, _ unsettled: inout [Box]) -> Bool {
        if let box = n.view as? Box {
            if !box.settled { unsettled.append(box) }
            return true
        }
        var any = false
        // A window's and a sheet's content are their own pages', a popover's its own (`sync`).
        for child in n.children where child.name != nil && child.name != Host.windowName && child.name != Host.popoverName && !Host.isModal(child) {
            if layoutPass(child, &unsettled) { any = true }
        }
        if let tabs = n.view as? TabsView { fitTabs(tabs, n) }
        // A split takes the slack of its stack, as a scroll area does (Panes.swift).
        if let split = n.view as? SplitBox {
            split.measure()
            any = true
        }
        if let stack = n.view as? NSStackView, (n.attrs["distribution"] ?? "gravity") == "gravity" {
            // A child that fills along the stack (a spacer, or a `fill`
            // width in a horizontal stack, height in a vertical one) takes
            // the stack's spare room: the stack fills (`.fill`) and the
            // child, which hugs least, grows.
            let along = stack.orientation == .vertical ? "height" : "width"
            let grows = n.children.compactMap(shownNode).contains {
                let takesRoom = $0.view is FlowView && along == "width" && ($0.attrs[along] ?? "auto") == "auto"
                return $0.name == "ui-spacer" || takesRoom || Host.stretches($0.attrs[along] ?? "auto")
            }
            let distribution: NSStackView.Distribution = grows || (any && stack.orientation == .vertical) ? .fill : .gravityAreas
            if stack.distribution != distribution { stack.distribution = distribution }
        }
        return any
    }

    func refresh(_ owner: Node) {
        attachContextMenus(owner)
        // A row of a table shows its children in the cells of its columns (Tables.swift).
        if let table = tableOf(row: owner) { table.placeCells(owner); return }
        switch owner.view {
        case let stack as NSStackView:
            // A window's or sheet's root stack stretches its children across it, as the
            // implicit window's, and so do the stacks of the panes (Panes.swift).
            arrange(stack, owner, fillAll: owner.name == Host.windowName || owner.name == Host.sheetName || owner.name == Host.panesName || Host.isSidePane(owner))
        case let split as SplitBox:
            holdSplit(split, owner)
        case let box as ScrollBox:
            arrange(box.stack, owner, fillAll: true)
        case let box as ListBox:
            box.finish(owner)
        case let box as OutlineBox:
            box.finish(owner)
        case let box as TilesBox:
            box.finish(owner)
        case let surface as Surface:
            surface.hold(childViews(owner).first)
            // A framed box that gains or loses its child changes how its
            // stack places it (Frames.swift).
            if framedViews.contains(ObjectIdentifier(surface)), let parent = owner.parent { markChildren(parent) }
        case let flow as FlowView:
            flow.hold(childViews(owner))
        case let grid as FormGridView:
            arrangeFormGrid(grid, owner)
        case let overlay as Overlay:
            let kids = owner.children.filter { $0.name != nil }
            overlay.hold(kids.first.flatMap(shownView), kids.dropFirst().compactMap { kid in shownView(kid).map { ($0, kid.attrs["anchor"]) } })
        case let tabs as TabsView:
            let pages = owner.children.compactMap { kid -> (title: String, view: NSView)? in
                guard kid.name == "ui-tab", let view = shownView(kid) else { return nil }
                return (kid.attrs["title"] ?? "", view)
            }
            tabs.show(pages, selected: owner.attrs["value"])
        case let box as GroupBox:
            box.hold(childViews(owner).first)
        case let disclosure as DisclosureView:
            disclosure.hold(childViews(owner).first)
        case let popup as NSPopUpButton where owner.name == Host.menuButtonName:
            (popup.menu as? NodeMenu)?.rebuild()
        case let link as LinkButton:
            link.show(owner.textContent)
        case let button as NSButton where owner.name == "ui-button" || owner.name == "ui-file-button" || owner.name == "ui-radio":
            button.title = owner.textContent
            setTitleDisplay(button, owner.attrs["title-display"] ?? "visible")
        case let label as NSTextField where !label.isEditable:
            appkitCount("stringValue")
            announceIfLive(label, owner)
            label.stringValue = owner.textContent
        default:
            break
        }
    }

    /// Announce the new text of a `<text aria-live>` before the label takes it. A label that is
    /// not in a window yet is new: its first text is not a change, as for a web live region.
    private func announceIfLive(_ label: NSTextField, _ n: Node) {
        guard let mode = n.attrs["aria-live"], mode != "off", label.window != nil else { return }
        let text = n.textContent
        if !text.isEmpty && text != label.stringValue { announce(text, mode: mode) }
    }

    /// Make `stack`'s arranged views exactly its node's children's views,
    /// and stretch across the stack each child that fills that way: every
    /// child when the stack's `align` is `fill`, else each whose `width` (in
    /// a vertical stack) or `height` (in a horizontal one) is a fill.
    func arrange(_ stack: NSStackView, _ owner: Node, fillAll: Bool = false) {
        // Fixed-size children are placed by frame (Frames.swift).
        if let stack = stack as? Stack {
            if let plan = framePlan(stack, owner) { placeByFrame(stack, owner, plan); return }
            unframe(stack, owner)
        }
        var fills: [ObjectIdentifier: Bool] = [:]
        let across = stack.orientation == .vertical ? "width" : "height"
        let all = fillAll || owner.attrs["align"] == "fill"
        let views: [NSView] = owner.children.compactMap { child in
            switch child.kind {
            case .element:
                guard let shown = shownNode(child), let v = shown.view else { return nil }
                let length = shown.attrs[across] ?? "auto"
                // A stretched `fill-at-most` view would break its own limit.
                // A flow or grid has no width of its own: it wraps to the room of its stack.
                let takesRoom = v is FlowView && across == "width" && length == "auto"
                fills[ObjectIdentifier(v)] = Host.stretches(length) || takesRoom || (all && !length.hasPrefix("fill-at-most:"))
                return v
            case .comment: return nil
            case .text:
                if child.text.isEmpty { return nil }
                if child.view == nil { child.view = NSTextField(labelWithString: "") }
                appkitCount("stringValue")
                (child.view as? NSTextField)?.stringValue = child.text
                return child.view
            }
        }
        if stack.arrangedSubviews != views {
            let keep = Set(views.map(ObjectIdentifier.init))
            for old in stack.arrangedSubviews where !keep.contains(ObjectIdentifier(old)) {
                stack.removeArrangedSubview(old)
                old.removeFromSuperview()
            }
            for (i, v) in views.enumerated() {
                if stack.arrangedSubviews.count > i, stack.arrangedSubviews[i] === v { continue }
                if v.superview === stack { stack.removeArrangedSubview(v) }
                stack.insertArrangedSubview(v, at: i)
            }
        }
        for v in views { setFill(v, in: stack, fills[ObjectIdentifier(v)] ?? all) }
        // Spacers in one stack share its spare room equally, so two of them
        // centre what is between them.
        let spacers = owner.children.filter { $0.name == "ui-spacer" }.compactMap { $0.view }
        for (i, v) in spacers.enumerated() {
            let id = ObjectIdentifier(v)
            constraints[id]?["share"]?.isActive = false
            constraints[id]?["share"] = nil
            guard i > 0 else { continue }
            let c = stack.orientation == .horizontal
                ? v.widthAnchor.constraint(equalTo: spacers[0].widthAnchor)
                : v.heightAnchor.constraint(equalTo: spacers[0].heightAnchor)
            c.isActive = true
            appkitCount("constraints")
            constraints[id, default: [:]]["share"] = c
        }
    }

    // MARK: AppKit events

    @objc func pressed(_ sender: NSButton) {
        guard let n = byView[ObjectIdentifier(sender)] else { return }
        if n.attrs["submit"] != nil {
            submit(from: n)
        } else {
            // Its own `click`; the elements around it get theirs after the release (Pointer.swift).
            buttonClick(n)
        }
    }

    @objc func toggled(_ sender: NSButton) {
        guard let n = byView[ObjectIdentifier(sender)] else { return }
        let on = sender.state == .on
        // Keep showing the engine's state until it answers.
        sender.state = n.attrs["checked"] == "true" ? .on : .off
        dispatch("change", at: n, flag: on)
    }

    @objc func slid(_ sender: NSSlider) {
        guard let n = byView[ObjectIdentifier(sender)] else { return }
        dispatch("input", at: n, text: String(Int(onScale(sender.doubleValue, sender, n).rounded())))
    }

    @objc func chose(_ sender: NSPopUpButton) {
        guard let n = byView[ObjectIdentifier(sender)], let title = sender.titleOfSelectedItem else { return }
        // Keep showing the engine's choice until it answers.
        sender.selectItem(withTitle: n.attrs["value"] ?? "")
        dispatch("change", at: n, text: title)
    }

    @objc func segmentChanged(_ sender: NSSegmentedControl) {
        guard let n = byView[ObjectIdentifier(sender)], sender.selectedSegment >= 0 else { return }
        let title = sender.label(forSegment: sender.selectedSegment) ?? ""
        selectSegment(sender, n.attrs["value"])
        dispatch("change", at: n, text: title)
    }

    /// A text field stops editing (Return, Tab, a click elsewhere): its `blur` (FM11).
    /// A text field stops editing (Return, Tab, a click elsewhere): a composition under way
    /// ends with the text AppKit kept, then the field's `blur` (FM11).
    func controlTextDidEndEditing(_ note: Notification) {
        guard let field = note.object as? NSTextField, let n = byView[ObjectIdentifier(field)] else { return }
        endComposition(of: n)
        // AppKit has made a token of the typed text.
        if let tokens = field as? TokenInput {
            tokens.forgetTyped()
            tellTokens(tokens, of: n)
        }
        dispatch("blur", at: n)
    }

    /// A change of a field's text: its `input`, but not while an input method composes
    /// (TextEditing.swift).
    func controlTextDidChange(_ note: Notification) {
        guard let field = note.object as? NSTextField, let n = byView[ObjectIdentifier(field)] else { return }
        let editor = note.userInfo?["NSFieldEditor"] as? NSTextView ?? field.currentEditor() as? NSTextView
        // Before the tokens are read, which validates the editing.
        if let tokens = field as? TokenInput, let editor { tokens.noteTyped(editor.string) }
        textChanged(at: n, in: editor) { text in
            if let tokens = field as? TokenInput {
                tellTokens(tokens, of: n)
                return
            }
            (field as? SearchField)?.reported = text
            dispatch("input", at: n, text: text)
        }
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        // A key of a composition is the input method's: Return does not submit then.
        if textView.hasMarkedText() { return false }
        // A token field's Return makes a token, and submits no form.
        guard selector == #selector(NSResponder.insertNewline(_:)), !(control is TokenInput),
              let n = byView[ObjectIdentifier(control)] else { return false }
        // A search field's Return is its own `submit`, not its form's.
        if n.name == Host.elementName("search-field") || n.name == Host.toolbarSearchName {
            if n.listeners["submit"] != nil { dispatch("submit", at: n) }
            return true
        }
        submit(from: n)
        return true
    }

    func submit(from n: Node) {
        var cursor: Node? = n
        while let c = cursor, c.name != "ui-form" { cursor = c.parent }
        if let form = cursor { dispatch("submit", at: form) }
    }
}

extension Host: NSTextViewDelegate {
    /// A text area's edit: the engine gets the whole text. The text view is
    /// left alone when the engine echoes the same text back.
    func textDidEndEditing(_ note: Notification) {
        guard let text = note.object as? NSTextView, let n = byView[ObjectIdentifier(text)] else { return }
        endComposition(of: n)
        dispatch("blur", at: n)
    }

    func textDidChange(_ note: Notification) {
        guard let text = note.object as? NSTextView, let n = byView[ObjectIdentifier(text)] else { return }
        textChanged(at: n, in: text) { dispatch("input", at: n, text: $0) }
    }
}

/// The limit of a text field's characters (`maxlength`, FM11): typing that would pass it is
/// refused, so the field keeps the text it had.
final class MaxLength: Formatter {
    let limit: Int

    init(_ limit: Int) {
        self.limit = limit
        super.init()
    }

    required init?(coder: NSCoder) { fatalError("MaxLength is made in code") }

    override func string(for obj: Any?) -> String? { obj as? String }

    override func getObjectValue(_ obj: AutoreleasingUnsafeMutablePointer<AnyObject?>?, for string: String, errorDescription error: AutoreleasingUnsafeMutablePointer<NSString?>?) -> Bool {
        obj?.pointee = string as NSString
        return true
    }

    override func isPartialStringValid(_ partial: String, newEditingString: AutoreleasingUnsafeMutablePointer<NSString?>?, errorDescription error: AutoreleasingUnsafeMutablePointer<NSString?>?) -> Bool {
        partial.count <= limit
    }
}
