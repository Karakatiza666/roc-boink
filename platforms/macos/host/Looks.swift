// From roc-native-macos 0039172ee21a3c4ba0ce8ea326a69dbc15502186, UPL 1.0 (see platforms/macos/LICENSE-UPL)
// The looks of a `ui-box` beyond a fill and a line around it: a material, a gradient, a
// shadow and lines on single sides (design 0010 mac-controls 3.11). The words are those of
// `Mac.roc` (`border_word`, `shadow_word`, `material_word`, `gradient_word`).

import AppKit

/// A line drawn around a surface.
enum Stroke {
    case none
    case solid(NSColor, Double)
    case dashed(NSColor, Double)
    /// Straight lines along the edges, where `left` is leading.
    case sides(NSColor, NSEdgeInsets)
}

struct BoxGradient {
    let from: NSColor
    let to: NSColor
    /// Degrees, as in CSS: 0 goes up, 90 goes toward the trailing side.
    let angle: Double

    /// Where the first and the last colour are, in the unit space of a layer whose y goes up.
    func ends(mirrored: Bool) -> (CGPoint, CGPoint) {
        let radians = angle * .pi / 180
        let across = sin(radians) * (mirrored ? -1 : 1), up = cos(radians)
        // To the edge of the unit square, so that the diagonals reach the corners.
        let reach = 0.5 / max(abs(across), abs(up))
        return (CGPoint(x: 0.5 - across * reach, y: 0.5 - up * reach), CGPoint(x: 0.5 + across * reach, y: 0.5 + up * reach))
    }
}

struct BoxShadow {
    let color: NSColor
    let opacity: Double
    let radius: Double
    /// Points to the right, and down.
    let x: Double
    let y: Double
}

/// The looks of a box that its layer cannot draw.
struct BoxLooks {
    var material: NSVisualEffectView.Material?
    var gradient: BoxGradient?
    var shadow: BoxShadow?
}

/// What a box shows behind its child beyond a colour and one line around it. Only a box
/// that has one of these looks has this view. It takes no click.
final class BoxBackdrop: NSView {
    struct Look {
        var looks = BoxLooks()
        /// Lines on single sides, or the dashes over a material or a gradient.
        var border: Stroke = .none
        /// The radius of the box's outline, and of the path that dashes follow.
        var radius = 0.0
        var pathRadius = 0.0
    }

    var look = Look() {
        didSet {
            updateMaterial()
            needsDisplay = true
        }
    }
    private var effect: NSVisualEffectView?
    private var maskRadius = 0.0
    private var parts: [CALayer] = []

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
    }

    required init?(coder: NSCoder) { fatal("BoxBackdrop is not archived") }

    override var wantsUpdateLayer: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func setFrameSize(_ size: NSSize) {
        super.setFrameSize(size)
        effect?.frame = bounds
        needsDisplay = true
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    private var mirrored: Bool { userInterfaceLayoutDirection == .rightToLeft }

    private func updateMaterial() {
        guard let material = look.looks.material else {
            effect?.removeFromSuperview()
            effect = nil
            return
        }
        let view = effect ?? NSVisualEffectView(frame: bounds)
        view.material = material
        view.blendingMode = .withinWindow
        view.state = .followsWindowActiveState
        if effect == nil {
            effect = view
            maskRadius = 0
            addSubview(view)
        }
    }

    /// The layers are made again for each change of look, size or appearance, so that
    /// their colours follow the appearance that is current here.
    override func updateLayer() {
        guard let layer else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        for part in parts { part.removeFromSuperlayer() }
        parts = []
        guard bounds.width > 0, bounds.height > 0 else { return }
        let radius = Surface.fitting(look.radius, in: bounds)
        if let effect, maskRadius != radius {
            maskRadius = radius
            effect.maskImage = radius > 0 ? Self.mask(radius) : nil
        }
        if let shadow = look.looks.shadow { parts.append(shade(shadow, radius)) }
        if let gradient = look.looks.gradient { parts.append(band(gradient, radius)) }
        switch look.border {
        case .none, .solid: break
        case let .sides(color, widths): parts.append(lines(color, widths, radius))
        case let .dashed(color, width): parts.append(dashes(color, width))
        }
        for part in parts { layer.addSublayer(part) }
    }

    private func band(_ gradient: BoxGradient, _ radius: Double) -> CALayer {
        let part = CAGradientLayer()
        part.frame = bounds
        part.cornerRadius = radius
        part.colors = [gradient.from.cgColor, gradient.to.cgColor]
        (part.startPoint, part.endPoint) = gradient.ends(mirrored: mirrored)
        return part
    }

    /// Straight lines along the edges, cut off by the rounded outline.
    private func lines(_ color: NSColor, _ widths: NSEdgeInsets, _ radius: Double) -> CALayer {
        let outline = CALayer()
        outline.frame = bounds
        outline.zPosition = 1
        if radius > 0 {
            outline.cornerRadius = radius
            outline.masksToBounds = true
        }
        let across = Double(bounds.width), height = Double(bounds.height)
        // The lines at the sides end where those at the top and the bottom begin.
        let top = min(Double(widths.top), height), bottom = min(Double(widths.bottom), height - top)
        let between = height - top - bottom
        let left = min(Double(mirrored ? widths.right : widths.left), across)
        let right = min(Double(mirrored ? widths.left : widths.right), across)
        func line(_ x: Double, _ y: Double, _ width: Double, _ tall: Double) {
            guard width > 0, tall > 0 else { return }
            let part = CALayer()
            part.frame = CGRect(x: x, y: y, width: width, height: tall)
            part.backgroundColor = color.cgColor
            outline.addSublayer(part)
        }
        line(0, height - top, across, top)
        line(0, 0, across, bottom)
        line(0, bottom, left, between)
        line(across - right, bottom, right, between)
        return outline
    }

    private func dashes(_ color: NSColor, _ width: Double) -> CALayer {
        let part = CAShapeLayer()
        part.frame = bounds
        part.zPosition = 1
        let rect = bounds.insetBy(dx: min(width, bounds.width) / 2, dy: min(width, bounds.height) / 2)
        let radius = Surface.fitting(look.pathRadius, in: rect)
        part.path = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).cgPath
        part.fillColor = nil
        part.strokeColor = color.cgColor
        part.lineWidth = width
        part.lineDashPattern = [NSNumber(value: 6), NSNumber(value: 4)]
        return part
    }

    /// The shadow outside the box alone, so that it does not darken a fill that lets
    /// something through: the box's outline is cut out of the layer that casts it.
    private func shade(_ shadow: BoxShadow, _ radius: Double) -> CALayer {
        let outline = NSBezierPath(roundedRect: bounds, xRadius: radius, yRadius: radius)
        let part = CALayer()
        part.frame = bounds
        part.zPosition = -1
        part.shadowPath = outline.cgPath
        part.shadowColor = shadow.color.cgColor
        part.shadowOpacity = Float(shadow.opacity)
        part.shadowRadius = shadow.radius
        // This layer's y goes up.
        part.shadowOffset = CGSize(width: mirrored ? -shadow.x : shadow.x, height: -shadow.y)
        let reach = 3 * shadow.radius + max(abs(shadow.x), abs(shadow.y)) + 2
        let outside = NSBezierPath(rect: bounds.insetBy(dx: -reach, dy: -reach))
        outside.append(outline)
        let cut = CAShapeLayer()
        cut.frame = bounds
        cut.path = outside.cgPath
        cut.fillRule = .evenOdd
        part.mask = cut
        return part
    }

    /// A rounded square whose middle AppKit stretches over the material.
    private static func mask(_ radius: Double) -> NSImage {
        let side = 2 * radius + 1
        let image = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            return true
        }
        image.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
        image.resizingMode = .stretch
        return image
    }
}

extension Surface {
    /// A larger radius than half the box gives pointed ends, because Core Animation takes
    /// it as it is.
    static func fitting(_ radius: Double, in box: NSRect) -> Double {
        max(0, min(radius, Double(box.width) / 2, Double(box.height) / 2))
    }

    /// Make, change or remove the view behind the child after a change of look.
    func updateBackdrop() {
        var look = BoxBackdrop.Look(looks: looks)
        let hasBacking = looks.material != nil || looks.gradient != nil
        look.pathRadius = radius
        switch border {
        case .none:
            look.radius = radius
        case let .solid(_, width):
            look.radius = radius + width / 2
        case let .dashed(_, width):
            look.radius = radius + width / 2
            if hasBacking { look.border = border }
        case .sides:
            look.radius = radius
            look.border = border
        }
        var isNeeded = hasBacking || looks.shadow != nil
        if case .sides = border { isNeeded = true }
        guard isNeeded else {
            backdrop?.removeFromSuperview()
            backdrop = nil
            return
        }
        if let backdrop {
            backdrop.look = look
            return
        }
        let view = BoxBackdrop()
        view.frame = bounds
        view.look = look
        backdrop = view
        addSubview(view, positioned: .below, relativeTo: nil)
    }
}

extension Host {
    /// `shadow`, `material` and `gradient` of a `ui-box`.
    func applyLooksAttr(_ n: Node, _ name: String, _ value: String?) -> Bool {
        guard let surface = n.view as? Surface else { return false }
        let word = value ?? "none"
        switch name {
        case "material": surface.looks.material = Host.material(word)
        case "gradient": surface.looks.gradient = Host.gradient(word)
        case "shadow": surface.looks.shadow = Host.shadow(word)
        default: return false
        }
        return true
    }

    static func material(_ word: String) -> NSVisualEffectView.Material? {
        switch word {
        case "none": return nil
        case "sidebar": return .sidebar
        case "menu": return .menu
        case "popover": return .popover
        case "hud-window": return .hudWindow
        case "header-view": return .headerView
        case "content-background": return .contentBackground
        case "under-window-background": return .underWindowBackground
        default: fatal("material \(word) is not in the grammar")
        }
    }

    /// `none`, or `linear:ANGLE:FROM,TO`.
    static func gradient(_ word: String) -> BoxGradient? {
        if word == "none" { return nil }
        let parts = word.split(separator: ":", maxSplits: 2).map(String.init)
        let colors = parts.count == 3 ? parts[2].split(separator: ",").map { color(String($0)) } : []
        guard parts.count == 3, parts[0] == "linear", let angle = Double(parts[1]), colors.count == 2 else {
            fatal("gradient \(word) is not none or linear:ANGLE:FROM,TO")
        }
        return BoxGradient(from: colors[0], to: colors[1], angle: angle)
    }

    /// `none`, or `drop:RADIUS X Y OPACITY:COLOUR`.
    static func shadow(_ word: String) -> BoxShadow? {
        if word == "none" { return nil }
        let parts = word.split(separator: ":", maxSplits: 2).map(String.init)
        let numbers = parts.count == 3 ? parts[1].split(separator: " ").compactMap { Double(String($0)) } : []
        guard numbers.count == 4, parts[0] == "drop" else { fatal("shadow \(word) is not none or drop:RADIUS X Y OPACITY:COLOUR") }
        return BoxShadow(color: color(parts[2]), opacity: max(0, min(numbers[3], 1)), radius: numbers[0], x: numbers[1], y: numbers[2])
    }

    /// `none`, `line:WIDTH:COLOUR`, `dashed:WIDTH:COLOUR` or `sides:TOP LEADING BOTTOM TRAILING:COLOUR`.
    static func stroke(_ word: String) -> Stroke {
        if word == "none" { return .none }
        let parts = word.split(separator: ":", maxSplits: 2).map(String.init)
        guard parts.count == 3 else { fatal("border \(word) is not none, line:W:COLOUR, dashed:W:COLOUR or sides:T L B T:COLOUR") }
        if parts[0] == "sides" { return .sides(color(parts[2]), insets(parts[1])) }
        let width = points(parts[1], "border width")
        switch parts[0] {
        case "line": return .solid(color(parts[2]), width)
        case "dashed": return .dashed(color(parts[2]), width)
        default: fatal("border \(word) is not none, line:W:COLOUR, dashed:W:COLOUR or sides:T L B T:COLOUR")
        }
    }
}
