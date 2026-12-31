// The controls and the images of the mobile elements, the palette, the text styles and the common modifiers.
// The Android twin is Views.kt, Theme.kt and Navigation.kt (AssetImage).
import SwiftUI
import UIKit

// MARK: Palette

/// The palette in effect: token to (light, dark) RGB.
struct PaletteColors {
    private(set) var colors: [String: (light: Int, dark: Int)]

    static let standard = PaletteColors(colors: Dictionary(uniqueKeysWithValues: Wire.paletteDefault.map { ($0.0, (light: $0.1, dark: $0.2)) }))

    /// This palette with the entries of a `palette` attribute over it.
    func merged(_ entries: [Prop.PaletteEntry]) -> PaletteColors {
        var out = self
        for e in entries { out.colors[e.token] = (light: e.light, dark: e.dark) }
        return out
    }
}

private struct PaletteKey: EnvironmentKey {
    static let defaultValue = PaletteColors.standard
}

extension EnvironmentValues {
    var boinkPalette: PaletteColors {
        get { self[PaletteKey.self] }
        set { self[PaletteKey.self] = newValue }
    }
}

private struct OverKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// The element is over the first child of an `overlay`.
    var boinkOver: Bool {
        get { self[OverKey.self] }
        set { self[OverKey.self] = newValue }
    }
}

// MARK: Style

enum Style {
    /// The font of a `text-style` word, with the sizes of Material 3 in points.
    static func font(_ word: String?) -> Font {
        switch word {
        // The pixel tests of the replay app need this exact font.
        case "display-large": return .system(size: 57, weight: .black)
        case "headline-medium": return .system(size: 28)
        case "title-large": return .system(size: 22)
        case "body-medium": return .system(size: 14)
        case "label-large": return .system(size: 14, weight: .medium)
        case "label-small": return .system(size: 11, weight: .medium)
        default: return .body
        }
    }

    /// The color of a `color` attribute, or nil when there is none.
    static func ink(_ prop: Prop?, _ palette: PaletteColors, dark: Bool) -> Color? {
        guard case .ink(let ink)? = prop else { return nil }
        switch ink {
        case .rgb(let v, let alpha): return rgb(v).opacity(Double(alpha) / 255)
        case .token(let t): return t == "transparent" ? .clear : token(t, palette, dark: dark)
        }
    }

    /// The color of a palette token. An unknown name gives on-surface.
    static func token(_ name: String, _ palette: PaletteColors, dark: Bool) -> Color {
        guard let pair = palette.colors[name] ?? palette.colors["on-surface"] else { return .primary }
        return rgb(dark ? pair.dark : pair.light)
    }

    private static func rgb(_ v: Int) -> Color {
        Color(.sRGB, red: Double(v >> 16 & 255) / 255, green: Double(v >> 8 & 255) / 255, blue: Double(v & 255) / 255)
    }
}

// MARK: Common modifiers

/// A node with its own `palette` gives the merged palette to its subtree.
struct PaletteScope: ViewModifier {
    let node: NodeModel
    @Environment(\.boinkPalette) private var palette

    func body(content: Content) -> some View {
        if case .palette(let entries)? = node.prop("palette"), !entries.isEmpty {
            content.environment(\.boinkPalette, palette.merged(entries))
        } else {
            content
        }
    }
}

/// `fill` and `radius`, with the element's own `palette`.
struct Filled: ViewModifier {
    let node: NodeModel
    private static let controls: Set = ["button", "checkbox", "switch", "slider", "picker", "text-field"]

    func body(content: Content) -> some View {
        if node.attrs["fill"] != nil { content.modifier(Ground(node: node)).modifier(PaletteScope(node: node)) } else if Self.controls.contains(node.tag) { content.modifier(Held()) } else { content }
    }
}

/// A finger on a control or on the ground of an element over a picture stays there. The hit test of UIKit does not see a color, a
/// `contentShape` or a button of SwiftUI, and finds the UIView under it, as the surface of a game.
private struct Plate: UIViewRepresentable {
    func makeUIView(context: Context) -> UIView { UIView() }
    func updateUIView(_ view: UIView, context: Context) {}
}

private struct Held: ViewModifier {
    @Environment(\.boinkOver) private var over

    func body(content: Content) -> some View { content.background { if over { Plate() } } }
}

private struct Ground: ViewModifier {
    let node: NodeModel
    @Environment(\.boinkPalette) private var palette
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        if let color = Style.ink(node.prop("fill"), palette, dark: scheme == .dark) {
            content.background(color, in: RoundedRectangle(cornerRadius: CGFloat(node.number("radius") ?? 0)))
                .modifier(Held())
        } else {
            content
        }
    }
}

/// The attributes `width` and `height`.
struct Sizes: ViewModifier {
    let node: NodeModel

    func body(content: Content) -> some View {
        if node.attrs["width"] == nil && node.attrs["height"] == nil {
            content
        } else {
            let w = limits("width")
            let h = limits("height")
            content.frame(minWidth: w.min, maxWidth: w.max, minHeight: h.min, maxHeight: h.max, alignment: alignment)
        }
    }

    /// A button, an image and a spinner stay in the middle of their room. Other content starts at the top and the leading edge.
    private var alignment: Alignment {
        switch node.tag {
        case "button", "image", "progress": return .center
        default: return .topLeading
        }
    }

    private func limits(_ name: String) -> (min: CGFloat?, max: CGFloat?) {
        guard case .length(let length)? = node.prop(name) else { return (nil, nil) }
        switch length {
        case .wrap: return (nil, nil)
        case .fill: return (nil, .infinity)
        case .fixed(let n): return (CGFloat(n), CGFloat(n))
        case .atLeast(let n): return (CGFloat(n), nil)
        case .atMost(let n): return (nil, CGFloat(n))
        }
    }
}

/// The attribute `aria-label`.
struct Named: ViewModifier {
    let node: NodeModel

    func body(content: Content) -> some View {
        // A `progress` names itself (Views.swift).
        if node.tag != "progress", let name = node.attrs["aria-label"], !name.isEmpty {
            // A named container stays a group, so its children keep their own names.
            if ["column", "row", "form", "list", "scroll", "overlay"].contains(node.tag) {
                content.accessibilityElement(children: .contain).accessibilityLabel(Text(verbatim: name))
            } else {
                content.accessibilityLabel(Text(verbatim: name))
            }
        } else {
            content
        }
    }
}

// MARK: Controls

/// `button`, in its `variant`.
struct ButtonView: View {
    let node: NodeModel
    @Environment(\.boinkPalette) private var palette
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let dark = scheme == .dark
        let variant = node.word("variant") ?? "filled"
        let enabled = node.enabled
        let button = Button {
            Render.host?.press(node.key)
        } label: {
            // The label of a filled button is on-primary. A disabled button keeps the system gray.
            if variant == "filled" && enabled {
                title.foregroundStyle(Style.token("on-primary", palette, dark: dark))
            } else {
                title
            }
        }
        Group {
            switch variant {
            case "tonal":
                button.buttonStyle(.bordered)
            case "outlined":
                button.buttonStyle(OutlinedButtonStyle(ink: Style.token("primary", palette, dark: dark), line: Style.token("outline", palette, dark: dark)))
            case "text":
                button.buttonStyle(.borderless)
            case "elevated":
                button.buttonStyle(.bordered)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Style.token("surface", palette, dark: dark)).shadow(color: .black.opacity(enabled ? 0.3 : 0), radius: 2, y: 1))
            default:
                button.buttonStyle(.borderedProminent)
            }
        }
        .tint(Style.token("primary", palette, dark: dark))
        .disabled(!enabled)
    }

    /// The label fills the width of a button with `width` fill or fixed, so the shape of the button fills it too.
    @ViewBuilder private var title: some View {
        switch node.prop("width") {
        case .length(.fill)?, .length(.fixed)?:
            Text(node.label).frame(maxWidth: .infinity)
        default:
            Text(node.label)
        }
    }
}

/// SwiftUI has no outlined button style.
private struct OutlinedButtonStyle: ButtonStyle {
    let ink: Color
    let line: Color

    func makeBody(configuration: Configuration) -> some View {
        Outline(configuration: configuration, ink: ink, line: line)
    }

    /// A view, because it reads `isEnabled` from the environment.
    private struct Outline: View {
        let configuration: ButtonStyleConfiguration
        let ink: Color
        let line: Color
        @Environment(\.isEnabled) private var enabled

        var body: some View {
            configuration.label
                .foregroundStyle(enabled ? ink : Color.secondary)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(enabled ? line : line.opacity(0.4), lineWidth: 1))
                .contentShape(Rectangle())
                .opacity(configuration.isPressed ? 0.6 : 1)
        }
    }
}

/// `text-field`: one line, or `lines` lines; a `secure` one hides its text. The view holds the text, and the engine writes `value` over it.
struct FieldView: View {
    let node: NodeModel
    @State private var text: String
    @FocusState private var focused: Bool
    @Environment(\.boinkPalette) private var palette
    @Environment(\.colorScheme) private var scheme

    init(node: NodeModel) {
        self.node = node
        _text = State(initialValue: node.attrs["value"] ?? "")
    }

    var body: some View {
        // Only the user calls `set`: a write of the engine sends no `input`.
        let edit = Binding<String>(
            get: { text },
            set: { new in
                guard new != text else { return }
                text = new
                // A field with no `value` sends each change, also the change back to empty.
                let value = node.attrs["value"]
                if value == nil || new != value { Render.host?.event(node.key, "input", new) }
            })
        field(edit)
            .textFieldStyle(.roundedBorder)
            .keyboardType(keyboard)
            .textContentType(contentType)
            .textInputAutocapitalization(exact ? .never : nil)
            .autocorrectionDisabled(exact)
            .focused($focused)
            .tint(Style.token("primary", palette, dark: scheme == .dark))
            .disabled(!node.enabled)
            // An equal value changes nothing, so the caret stays. `initial` covers a change while the view is away.
            .onChange(of: node.attrs["value"], initial: true) { old, new in
                // At the start of a field with no `value`, the text of the user stays.
                if old == nil && new == nil { return }
                let value = new ?? ""
                if text != value { text = value }
            }
            .onChange(of: focused) { _, has in
                Render.host?.focused(node.key, has)
            }
    }

    @ViewBuilder private func field(_ edit: Binding<String>) -> some View {
        let prompt = node.attrs["placeholder"].map { Text(verbatim: $0) }
        let lines = max(node.number("lines") ?? 1, 1)
        if secure {
            SecureField("", text: edit, prompt: prompt)
        } else if lines > 1 {
            TextField("", text: edit, prompt: prompt, axis: .vertical).lineLimit(lines, reservesSpace: true)
        } else {
            TextField("", text: edit, prompt: prompt)
        }
    }

    private var secure: Bool { node.flag("secure") ?? false }

    /// The text is taken as typed: no capital at the start and no correction.
    private var exact: Bool { secure || node.word("keyboard") == "email" || node.word("keyboard") == "url" }

    private var keyboard: UIKeyboardType {
        switch node.word("keyboard") {
        case "number": return .numberPad
        case "decimal": return .decimalPad
        case "email": return .emailAddress
        case "phone": return .phonePad
        case "url": return .URL
        default: return .default
        }
    }

    private var contentType: UITextContentType? {
        switch node.word("autofill") {
        case "username": return .username
        case "password": return .password
        case "new-password": return .newPassword
        case "one-time-code": return .oneTimeCode
        case "email": return .emailAddress
        case "name": return .name
        case "phone": return .telephoneNumber
        default: return nil
        }
    }
}

/// `slider`: the engine holds the value of a slider with `value`; else the view holds what the user set.
struct SliderView: View {
    let node: NodeModel
    @State private var own: String?
    @Environment(\.boinkPalette) private var palette
    @Environment(\.colorScheme) private var scheme

    init(node: NodeModel) { self.node = node }

    var body: some View {
        let range = Props.SliderRange(min: node.attrs["min"], max: node.attrs["max"], step: node.attrs["step"])
        let value = Binding<Double>(
            get: { range.of(node.attrs["value"] ?? own) },
            set: { x in
                let next = range.text(range.snap(x))
                guard next != range.text(range.of(node.attrs["value"] ?? own)) else { return }
                own = next
                Render.host?.event(node.key, "input", next)
            })
        // SwiftUI takes no empty range.
        Slider(value: value, in: range.min...max(range.max, range.min + 1))
            .tint(Style.token("primary", palette, dark: scheme == .dark))
            .disabled(!node.enabled || range.max <= range.min)
    }
}

/// `checkbox` and `switch`: a switch. The engine holds the state.
struct CheckboxView: View {
    let node: NodeModel
    @Environment(\.boinkPalette) private var palette
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let on = Binding<Bool>(
            get: { node.flag("checked") ?? false },
            set: { Render.host?.event(node.key, "change", $0 ? "true" : "false") })
        Toggle(node.attrs["title"] ?? "", isOn: on)
            .toggleStyle(.switch)
            .tint(Style.token("primary", palette, dark: scheme == .dark))
            .disabled(!node.enabled)
    }
}

/// `picker`: a menu of the titles. Its label is the selected title.
struct PickerView: View {
    let node: NodeModel
    @Environment(\.boinkPalette) private var palette
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Menu {
            ForEach(Array(choices.enumerated()), id: \.offset) { item in
                Button(item.element) {
                    Render.host?.event(node.key, "change", item.element)
                }
            }
        } label: {
            HStack(spacing: 6) {
                Text(node.attrs["value"] ?? "")
                Image(systemName: "chevron.down").imageScale(.small).accessibilityHidden(true)
            }
        }
        .menuOrder(.fixed)
        .buttonStyle(.bordered)
        .tint(Style.token("primary", palette, dark: scheme == .dark))
        .disabled(!node.enabled)
    }

    private var choices: [String] {
        if case .titles(let titles)? = node.prop("choices") { return titles }
        return []
    }
}

// MARK: Image

/// `image`: the image `asset` of the app, else an SF Symbol, else nothing. With `tint` (a tab icon) it takes the color of its place.
struct ImageView: View {
    let node: NodeModel
    let tint: Bool

    init(node: NodeModel, tint: Bool = false) {
        self.node = node
        self.tint = tint
    }

    /// The Material names that have another SF Symbol name (the reverse of ALIASES on Android).
    private static let symbols = [
        "home": "house", "person": "person", "search": "magnifyingglass", "favorite": "heart", "star": "star",
        "list": "list.bullet", "add": "plus", "info": "info.circle", "notifications": "bell", "settings": "gearshape",
    ]

    var body: some View {
        if let image {
            let drawn = tint ? image.renderingMode(.template) : image
            let name = node.attrs["aria-label"] ?? ""
            Group {
                // With no size attribute the image has its natural size.
                if node.attrs["width"] != nil || node.attrs["height"] != nil {
                    drawn.resizable().scaledToFit()
                } else {
                    drawn
                }
            }
            .accessibilityLabel(Text(verbatim: name))
            .accessibilityHidden(name.isEmpty)
        }
    }

    private var image: Image? { Self.resolve(node) }

    /// The image of an `image` node: the app's image of the name `asset`, else the SF Symbol of `ios-symbol`, of the Material name or
    /// of the name itself; nil for a name that the host does not know.
    static func resolve(_ node: NodeModel) -> Image? {
        let asset = node.attrs["asset"] ?? ""
        if !asset.isEmpty, let own = UIImage(named: asset) { return Image(uiImage: own) }
        if let symbol = node.attrs["ios-symbol"], !symbol.isEmpty { return Image(systemName: symbol) }
        return named(asset)
    }

    /// The image of an asset name with no `ios-symbol`; also the placeholder of a remote image (Remote.swift).
    static func named(_ asset: String) -> Image? {
        if !asset.isEmpty, let own = UIImage(named: asset) { return Image(uiImage: own) }
        if let symbol = Self.symbols[asset] { return Image(systemName: symbol) }
        if UIImage(systemName: asset) != nil { return Image(systemName: asset) }
        return nil
    }
}
