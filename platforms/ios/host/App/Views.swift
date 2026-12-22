// The views of the replay app: `column`, `row`, `text`, `button` and `progress` (docs/MOBILE_ANIMATION_DESIGN.md 9), and the layers of a node (2, 3.2).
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

    var body: some View {
        Group {
            switch node.tag {
            case "row": HStack(alignment: vertical, spacing: spacing) { kids }.padding(insets)
            case "text": Text(label).font(font).foregroundStyle(ink)
            case "button": Button(label) {}
            case "progress": progress
            case "": Text(node.text)
            default: VStack(alignment: horizontal, spacing: spacing) { kids }.padding(insets)
            }
        }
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
    private var label: String { node.kids.map { $0.text }.joined() }

    private func prop(_ name: String) -> Prop? { node.attrs[name].flatMap { try? Props.decode(tag: node.tag, attr: name, $0) } }
    private func word(_ name: String) -> String? { if case .word(let w)? = prop(name) { return w } else { return nil } }

    private var spacing: CGFloat { if case .number(let n)? = prop("spacing") { return CGFloat(n) } else { return 0 } }
    private var insets: EdgeInsets {
        guard case .insets(let i)? = prop("padding") else { return EdgeInsets() }
        return EdgeInsets(top: CGFloat(i.top), leading: CGFloat(i.start), bottom: CGFloat(i.bottom), trailing: CGFloat(i.end))
    }
    private var horizontal: HorizontalAlignment { word("align") == "center" ? .center : (word("align") == "end" ? .trailing : .leading) }
    private var vertical: VerticalAlignment { word("align") == "top" ? .top : (word("align") == "bottom" ? .bottom : .center) }
    private var font: Font { word("text-style") == "display-large" ? .system(size: 57, weight: .black) : .body }
    private var ink: Color {
        guard case .ink(.rgb(let v))? = prop("color") else { return .black }
        return Color(.sRGB, red: Double(v >> 16 & 255) / 255, green: Double(v >> 8 & 255) / 255, blue: Double(v & 255) / 255)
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
