// The views of the mobile elements (packages/mobile/boink.zon), shared by the replay app and the live app, and the layers of a node
// (docs/MOBILE_ANIMATION_DESIGN.md 2, 3.2). The controls are in Controls.swift, the lists in Lists.swift, the navigation in Stack.swift.
import SwiftUI

/// A screen from any node of the tree, not only from its root: a navigation container shows one page with it.
struct ScreenView: View {
    let node: NodeModel
    var body: some View {
        NodeView(node: node).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

struct NodeView: View {
    let node: NodeModel
    /// The first child of an `overlay` that has a height: a `gpu-surface` with no height of its own takes that height.
    var fillsHeight = false

    var body: some View {
        Group {
            switch node.tag {
            case "row": HStack(alignment: vertical, spacing: spacing) { kids }.padding(insets).modifier(PaletteScope(node: node))
            case "text": TextView(node: node)
            case "button": ButtonView(node: node)
            case "text-field": FieldView(node: node)
            // The `checkbox` of iOS is a switch already.
            case "checkbox", "switch": CheckboxView(node: node)
            case "slider": SliderView(node: node)
            case "scroll": ScrollBox(node: node)
            case "picker": PickerView(node: node)
            // `src`: a remote image (Remote.swift).
            case "image": if let src = node.attrs["src"] { RemoteImageView(node: node, src: src) } else { ImageView(node: node) }
            case "progress": progress
            // Nothing in the replay app.
            case "gpu-surface": Render.host?.gpuSurface(node, fillsHeight: fillsHeight)
            case "overlay": OverlayView(node: node)
            case "list": ListView(node: node)
            // The native stack and the tabs (Stack.swift, Navigation.swift). A `bar` and a `tab` are drawn by their screen and their tabs.
            case Screens.stackTag: StackView(node: node)
            case Screens.screenTag: ScreenPage(node: node)
            case Screens.tabsTag: TabsView(node: node)
            // GP4: a `dialog` is an alert over all (Dialog.swift), nothing in its place.
            case "bar", Screens.tabTag, Screens.dialogTag: EmptyView()
            case "": Text(node.text).allowsHitTesting(false)
            // `column`, `form` and the root.
            default: VStack(alignment: horizontal, spacing: spacing) { kids }.padding(insets).modifier(PaletteScope(node: node))
            }
        }
        .modifier(Sizes(node: node))
        .modifier(Filled(node: node))
        .modifier(Named(node: node))
        .modifier(Marked(node: node))
        .modifier(Layers(node: node))
        .modifier(Moves(node: node))
        // No input and no accessibility for the whole subtree of a leaving block (design 6.4).
        .allowsHitTesting(!node.leaving)
        .accessibilityHidden(node.leaving)
    }

    /// A native view gives the role and the value for accessibility; the name is `aria-label`.
    @ViewBuilder private var progress: some View {
        let bar = Group {
            if node.attrs["indeterminate"] != nil {
                ProgressView()
            } else {
                ProgressView(value: Props.fraction(node.attrs["value"], of: node.attrs["max"]))
            }
        }
        if let name = node.attrs["aria-label"], !name.isEmpty { bar.accessibilityLabel(Text(verbatim: name)) } else { bar }
    }

    private var kids: some View { ForEach(node.kids) { NodeView(node: $0) } }

    private var spacing: CGFloat { CGFloat(node.number("spacing") ?? 0) }
    private var insets: EdgeInsets { node.insets }
    private var horizontal: HorizontalAlignment { node.word("align") == "center" ? .center : (node.word("align") == "end" ? .trailing : .leading) }
    private var vertical: VerticalAlignment { node.word("align") == "top" ? .top : (node.word("align") == "bottom" ? .bottom : .center) }
}

/// The mark of an element for the fingers and the focus of a game, and the ring of that focus.
private struct Marked: ViewModifier {
    let node: NodeModel

    func body(content: Content) -> some View {
        if let mark = Render.host?.mark(node) {
            content.background(mark).overlay {
                if Render.host?.ring == node.key { RoundedRectangle(cornerRadius: 10).stroke(Color.accentColor, lineWidth: 3).padding(-3).allowsHitTesting(false) }
            }
        } else {
            content
        }
    }
}

/// `overlay`: the first child gives the size, or fills the size that the element has. The others lie on it, each at its `anchor`. A frame takes
/// no finger where it is empty, so a finger beside them is on the first child.
struct OverlayView: View {
    let node: NodeModel

    var body: some View {
        if let under = node.kids.first {
            NodeView(node: under, fillsHeight: node.attrs["height"] != nil)
                .frame(maxWidth: node.attrs["width"] == nil ? nil : .infinity, maxHeight: node.attrs["height"] == nil ? nil : .infinity, alignment: .topLeading)
                .overlay {
                    ZStack {
                        ForEach(node.kids.dropFirst()) { kid in
                            NodeView(node: kid).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: Self.place(kid.word("anchor")))
                        }
                    }
                    .padding(node.insets)
                    .environment(\.boinkOver, true)
                }
                .modifier(PaletteScope(node: node))
        }
    }

    private static func place(_ anchor: String?) -> Alignment {
        switch anchor {
        case "top": return .top
        case "top-end": return .topTrailing
        case "start": return .leading
        case "center": return .center
        case "end": return .trailing
        case "bottom-start": return .bottomLeading
        case "bottom": return .bottom
        case "bottom-end": return .bottomTrailing
        default: return .topLeading
        }
    }
}

/// `scroll`: a column that scrolls, and runs the `ctx.scroll_to!` of the app.
struct ScrollBox: View {
    let node: NodeModel

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: alignment, spacing: CGFloat(node.number("spacing") ?? 0)) {
                    ForEach(node.kids) { NodeView(node: $0) }
                }
                .padding(node.insets)
                .frame(maxWidth: .infinity, alignment: Alignment(horizontal: alignment, vertical: .top))
            }
            // `initial` also runs a request that was there before the view.
            .onChange(of: node.reveal, initial: true) { _, request in
                // The next turn of the main queue: the element has its layout then.
                if request != nil { DispatchQueue.main.async { run(proxy) } }
            }
        }
        .modifier(PaletteScope(node: node))
    }

    private var alignment: HorizontalAlignment { node.word("align") == "center" ? .center : (node.word("align") == "end" ? .trailing : .leading) }

    @MainActor private func run(_ proxy: ScrollViewProxy) {
        guard let request = node.reveal else { return }
        let anchor: UnitPoint?
        switch request.align {
        case "start": anchor = .top
        case "center": anchor = .center
        case "end": anchor = .bottom
        // "nearest": no anchor, the smallest move that shows it.
        default: anchor = nil
        }
        proxy.scrollTo(request.target, anchor: anchor)
        Render.host?.scrolled(node.key)
    }
}

/// `text`: the joined text of its children, in its `text-style` and `color` (the palette in effect).
struct TextView: View {
    let node: NodeModel
    @Environment(\.boinkPalette) private var palette
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Text(node.label).font(Style.font(node.word("text-style"))).foregroundStyle(Style.ink(node.prop("color"), palette, dark: scheme == .dark) ?? Style.token("on-surface", palette, dark: scheme == .dark))
            // As on Android: a finger on a text without a filled element around it is on what is under it in an `overlay`.
            .allowsHitTesting(false)
    }
}

extension NodeModel {
    /// The decoded value of an attribute (Props), or nil when it is absent or does not decode.
    func prop(_ name: String) -> Prop? { attrs[name].flatMap { try? Props.decode(tag: tag, attr: name, $0) } }
    func word(_ name: String) -> String? { if case .word(let w)? = prop(name) { return w } else { return nil } }
    func number(_ name: String) -> Int? { if case .number(let n)? = prop(name) { return n } else { return nil } }
    func flag(_ name: String) -> Bool? { if case .flag(let b)? = prop(name) { return b } else { return nil } }
    /// The attribute `enabled` (default true).
    var enabled: Bool { flag("enabled") ?? true }
    /// The joined text of the text children.
    var label: String { kids.filter { $0.tag.isEmpty }.map { $0.text }.joined() }
    var insets: EdgeInsets {
        guard case .insets(let i)? = prop("padding") else { return EdgeInsets() }
        return EdgeInsets(top: CGFloat(i.top), leading: CGFloat(i.start), bottom: CGFloat(i.bottom), trailing: CGFloat(i.end))
    }
}

/// The drawn parts, in the order of the composition: scale, then rotation, about the middle of the node, then the offset.
enum Part {
    case scale, rotation, offset, opacity

    @ViewBuilder func draw(_ content: some View, _ v: [Double]) -> some View {
        switch self {
        case .scale: content.scaleEffect(x: v[Field.sx.rawValue], y: v[Field.sy.rawValue])
        case .rotation: content.rotationEffect(.degrees(v[Field.rotate.rawValue]))
        case .offset: content.offset(x: v[Field.dx.rawValue], y: v[Field.dy.rawValue])
        case .opacity: content.opacity(v[Field.opacity.rawValue])
        }
    }
}

/// The layers of a node. A play changes one value of `now` in its own transaction, so it animates nothing else.
/// Scales and opacities multiply, offsets and angles add, because equal parts are side by side.
struct Layers: ViewModifier {
    let node: NodeModel
    @State private var now: LayerValues

    init(node: NodeModel) {
        self.node = node
        _now = State(initialValue: node.layers)
    }

    func body(content: Content) -> some View {
        if node.layered {
            content.modifier(parts(.scale)).modifier(parts(.rotation)).modifier(parts(.offset)).modifier(parts(.opacity))
                .modifier(LayerProbe(layer: node.enter, p: now.enter)).modifier(LayerProbe(layer: node.exit, p: now.exit))
                .modifier(LayerProbe(layer: node.pose, pose: now.pose))
                .onAppear {
                    if now != node.layers { now = node.layers }
                    node.appear { now = $0 }
                }
        } else {
            content
        }
    }

    private func parts(_ part: Part) -> Parts { Parts(node: node, now: now, part: part) }
}

struct Parts: ViewModifier {
    let node: NodeModel
    let now: LayerValues
    let part: Part
    func body(content: Content) -> some View {
        content.modifier(LayerPart(frames: node.enter?.frames, p: now.enter, rests: now.enterRests, part: part)).modifier(LayerPart(frames: node.exit?.frames, p: now.exit, rests: now.exitRests, part: part))
            .modifier(PosePart(there: node.pose != nil, pose: now.pose, part: part)).modifier(PlayPart(there: node.plays, loop: now.loop, part: part))
    }
}

/// The layer of a `play:`: a frame clock while it runs, the own state when it does not.
struct PlayPart: ViewModifier {
    let there: Bool
    let loop: PlayLoop?
    let part: Part
    func body(content: Content) -> some View {
        if there {
            TimelineView(.animation(paused: loop == nil)) { ctx in
                // The value of a frame is final: no transaction animates it.
                content.animation(nil) { part.draw($0, values(ctx.date)) }
            }
        } else {
            content
        }
    }

    private func values(_ date: Date) -> [Double] {
        guard let loop else { return Field.own }
        let p = loop.place(at: date)
        if part == .opacity { Trace.shared.add("loopframe", "\"id\":\(loop.id),\"p\":" + (p.map(Trace.num) ?? "null")) }
        return p.map { Anim.sampleAll(loop.spec.frames, pos: $0) } ?? Field.own
    }
}

struct LayerPart: ViewModifier {
    let frames: [Frame]?
    let p: Double
    let rests: Bool
    let part: Part
    func body(content: Content) -> some View {
        if let frames {
            if frames.count > 2 {
                content.modifier(FramesPart(p: p, frames: frames, rests: rests, part: part))
            } else {
                // Two states: SwiftUI animates its own modifier from one to the other, off the main thread.
                part.draw(content, rests ? Field.own : Anim.sampleAll(frames, pos: p))
            }
        } else {
            content
        }
    }
}

struct PosePart: ViewModifier {
    let there: Bool
    let pose: [Double]
    let part: Part
    func body(content: Content) -> some View {
        if there { part.draw(content, pose) } else { content }
    }
}

/// More than two frames: SwiftUI animates the progress, and each frame reads the table.
struct FramesPart: ViewModifier, Animatable {
    var p: Double
    let frames: [Frame]
    let rests: Bool
    let part: Part
    var animatableData: Double {
        get { p }
        set { p = newValue }
    }

    func body(content: Content) -> some View {
        // The value of a frame is final: a play that starts now must not animate it a second time.
        content.animation(nil) { part.draw($0, rests ? Field.own : Anim.sampleAll(frames, pos: p)) }
    }
}

/// A move (FLIP): SwiftUI animates the item from its old frame to the new one when the epoch changes.
struct Moves: ViewModifier {
    let node: NodeModel
    func body(content: Content) -> some View {
        if node.moves {
            content.animation(node.moveTiming, value: node.epoch)
        } else {
            content
        }
    }
}
