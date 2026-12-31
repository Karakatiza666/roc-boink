// From roc-native-macos 1b4142f6f5ceea9915662bfb3568bdb12b0230c9, UPL 1.0 (see platforms/macos/LICENSE-UPL)
// Drawing surfaces (`ui-surface`) and overlays (`ui-overlay`), step M19 of the macOS parity
// plan.
//
// A surface is one view that draws an ordered scene (`Mac.Mark`s, one per line of its
// `scene` attribute, `Mac.scene_word`) with Core Graphics. A new scene redraws this view
// alone: no view per shape, and no layout pass (`scene` is a paint-only attribute). Each
// frame the surface draws is a logical frame: it resolves the scene, reading every native
// source it names (SurfaceSource.swift) at the frame's time, and keeps the result, so an
// ordinary AppKit repaint shows that same frame again.
//
// A new frame is drawn when the scene, the look or the size changes (at the next repaint),
// and, for a display-paced surface, at each refresh of its display (`FrameClock`), while it
// is in a window and not hidden. The display link calls on the main thread, between engine
// turns, and never calls the engine. A refresh the main thread was too busy for is skipped,
// not queued: the next frame covers the time since the last one. In a driven run (a spec or
// a step list) the frames come from the controlled clock only (`frame` steps).
//
// With a trail, a surface keeps two bitmaps: each frame clears one to the background, draws
// the previous frame (the other) into it moved and faded by the time since that frame, then
// the scene over it, and shows it as the layer's contents. They are at most `historyPixels`
// pixels each, at the backing scale or below it for a large surface, and are let go when the
// surface leaves its window.
//
// Changed from upstream host/Drawing.swift: Core Graphics only. The Metal renderer
// (SurfaceMetal.swift), the shader stages (SurfaceShaders.swift) and the AV timing
// (AVTiming.swift) are not taken yet (D12): a surface whose app asks for shaders reports
// `fallback`, as upstream does on a Mac without a Metal device, and draws its marks and its
// trail. The shader status is settled once at the end of each batch (`Host.settleSurfaces`,
// called by the applier), not on the next run loop turn, so its `shader` event is the next
// turn in every run, driven or not. The spec steps (`frame`, `step-source`, `expect-surfaces`,
// `expect-scene`) are in host/test/Spec.swift; `expect-scene` reads `sceneText`, the forms of
// `sceneForms` without the `space` line (the Linux test host has no layout:
// platforms/macos/engine/scene_eval.zig gives the same text).

import AppKit
import QuartzCore


// MARK: - The scene

/// A number of a scene: `offset`, plus `scale` times a source's scalar, or,
/// with an `index`, times that value of the source's series.
struct SceneNumber {
    let offset: Double
    let source: String?
    let scale: Double
    var index: Int? = nil
}

/// A step of a path, in scene units.
enum PathStep {
    case move(Double, Double)
    case line(Double, Double)
    case quad(Double, Double, Double, Double)
    case curve(Double, Double, Double, Double, Double, Double)
    case close
}

enum SceneShape {
    /// A fixed path.
    case path([PathStep])
    /// A source's series as a polyline across x y w h (`values`: x y w h low high).
    case wave(String, [Double])
    /// Around a centre (`values`: x y radius depth low high).
    case ring(String, [Double])
    /// One series against another, as a polyline in x y w h (`values`: x y w h low high).
    case lissajous(String, String, [Double])
    /// As bars (`values`: x y w h low high gap).
    case bars(String, [Double])
}

enum SceneMark {
    case fill(SceneShape, NSColor, String)
    case stroke(SceneShape, NSColor, String, SceneNumber)
    case save
    case restore
    case translate(SceneNumber, SceneNumber)
    case rotate(SceneNumber)
    case scale(SceneNumber, SceneNumber)
    case matrix(Double, Double, Double, Double, Double, Double)
    case opacity(SceneNumber)
}

/// The grammar of the `scene` attribute, and its bounds.
enum Scene {
    /// The most points a frame may draw, a source's series included.
    static let maxPoints = 65_536
    /// The largest coordinate, in scene units, either side of zero.
    static let maxCoordinate = 1_000_000.0

    static func parse(_ text: String) -> [SceneMark] {
        var marks: [SceneMark] = []
        var points = 0
        var depth = 0
        for (i, line) in text.split(separator: "\n").enumerated() {
            var w = Words(line: String(line), number: i + 1)
            let verb = w.word("a mark")
            switch verb {
            case "fill":
                let word = w.word("a colour")
                marks.append(.fill(w.shape(&points), Host.color(word), word))
            case "stroke":
                let word = w.word("a colour")
                // A constant width is not negative; a bound one below 0
                // draws as 0.
                let width = w.sceneNumber()
                if width.source == nil, width.offset < 0 { w.fail("a line width is not negative") }
                marks.append(.stroke(w.shape(&points), Host.color(word), word, width))
            case "save":
                depth += 1
                marks.append(.save)
            case "restore":
                if depth == 0 { w.fail("restore has no save before it") }
                depth -= 1
                marks.append(.restore)
            case "translate": marks.append(.translate(w.sceneNumber(), w.sceneNumber()))
            case "rotate": marks.append(.rotate(w.sceneNumber()))
            case "scale": marks.append(.scale(w.sceneNumber(), w.sceneNumber()))
            case "matrix":
                let v = (0..<6).map { _ in w.number("a matrix entry") }
                marks.append(.matrix(v[0], v[1], v[2], v[3], v[4], v[5]))
            case "opacity": marks.append(.opacity(w.sceneNumber()))
            default: w.fail("\(verb) is not a mark")
            }
            w.end()
            if points > maxPoints { w.fail("the scene has more than \(maxPoints) points") }
        }
        return marks
    }

    /// The words of one line of a scene.
    struct Words {
        let line: String
        let number: Int
        private let words: [String]
        private var at = 0

        init(line: String, number: Int) {
            self.line = line
            self.number = number
            words = line.split(separator: " ").map(String.init)
        }

        func fail(_ why: String) -> Never {
            fatal("surface scene line \(number) (\(words.first ?? "empty")): \(why) (docs/architecture.adoc, \"Drawing surfaces\")")
        }

        mutating func word(_ what: String) -> String {
            guard at < words.count else { fail("it ends where \(what) belongs") }
            defer { at += 1 }
            return words[at]
        }

        mutating func number(_ what: String) -> Double {
            let text = word(what)
            guard let v = Double(text), v.isFinite, abs(v) <= Scene.maxCoordinate else { fail("\(text) is not \(what), a finite number within ±\(Int(Scene.maxCoordinate))") }
            return v
        }

        mutating func count() -> Int {
            let text = word("a count")
            guard let n = Int(text), n >= 0, n <= Scene.maxPoints else { fail("\(text) is not a count up to \(Scene.maxPoints)") }
            return n
        }

        mutating func source() -> String {
            let name = word("a source name")
            if !SurfaceSources.valid(name) { fail("\(name) is not a source name") }
            return name
        }

        /// A constant, `@source:scale:offset`, or `@source[index]:scale:offset`.
        mutating func sceneNumber() -> SceneNumber {
            let text = word("a number")
            guard text.hasPrefix("@") else {
                at -= 1
                return SceneNumber(offset: number("a number"), source: nil, scale: 0)
            }
            let parts = text.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
            let name = parts.first?.split(separator: "@").map(String.init) ?? []
            // `source[index]`: one value of a series.
            let element = name.first?.split(separator: "[", omittingEmptySubsequences: false).map(String.init) ?? []
            guard parts.count == 3, name.count == 1, element.count == 1 || element.count == 2, SurfaceSources.valid(element[0]),
                  let scale = Double(parts[1]), let offset = Double(parts[2]), scale.isFinite, offset.isFinite
            else { fail("\(text) is not @source:scale:offset or @source[index]:scale:offset") }
            guard element.count == 2 else { return SceneNumber(offset: offset, source: element[0], scale: scale) }
            let digits = element[1].split(separator: "]", omittingEmptySubsequences: false).map(String.init)
            guard digits.count == 2, digits[1].isEmpty, let index = Int(digits[0]), index >= 0, index < SurfaceSample.maxSeries
            else { fail("\(text) does not index its source from 0 below \(SurfaceSample.maxSeries)") }
            return SceneNumber(offset: offset, source: element[0], scale: scale, index: index)
        }

        mutating func shape(_ points: inout Int) -> SceneShape {
            let kind = word("a shape")
            switch kind {
            case "rect", "oval":
                let x = number("x"), y = number("y"), width = number("a width"), height = number("a height")
                if width < 0 || height < 0 { fail("a \(kind)'s size is not negative") }
                points += kind == "rect" ? 4 : 13
                if kind == "rect" { return .path([.move(x, y), .line(x + width, y), .line(x + width, y + height), .line(x, y + height), .close]) }
                return .path(Scene.oval(x, y, width, height))
            case "line", "polygon":
                let n = count()
                var steps: [PathStep] = []
                steps.reserveCapacity(n + 1)
                for i in 0..<n {
                    let x = number("x"), y = number("y")
                    steps.append(i == 0 ? .move(x, y) : .line(x, y))
                }
                if kind == "polygon", n > 0 { steps.append(.close) }
                points += n
                return .path(steps)
            case "path":
                let n = count()
                var steps: [PathStep] = []
                for _ in 0..<n {
                    let op = word("a path step")
                    switch op {
                    case "M": steps.append(.move(number("x"), number("y"))); points += 1
                    case "L": steps.append(.line(number("x"), number("y"))); points += 1
                    case "Q": steps.append(.quad(number("x"), number("y"), number("x"), number("y"))); points += 2
                    case "C": steps.append(.curve(number("x"), number("y"), number("x"), number("y"), number("x"), number("y"))); points += 3
                    case "Z": steps.append(.close)
                    default: fail("\(op) is not a path step (M, L, Q, C or Z)")
                    }
                }
                if case .move = steps.first {} else if !steps.isEmpty { fail("a path starts with M") }
                return .path(steps)
            case "lissajous":
                let across = source(), down = source()
                var v = (0..<4).map { _ in number("x, y, width or height") }
                v.append(number("low"))
                v.append(number("high"))
                if v[2] < 0 || v[3] < 0 { fail("a lissajous's size is not negative") }
                if v[4] == v[5] { fail("low and high are different numbers") }
                return .lissajous(across, down, v)
            case "wave", "bars":
                let name = source()
                var v = (0..<4).map { _ in number("x, y, width or height") }
                v.append(number("low"))
                v.append(number("high"))
                if kind == "bars" { v.append(number("a gap")) }
                if v[2] < 0 || v[3] < 0 { fail("a \(kind)'s size is not negative") }
                if v[4] == v[5] { fail("low and high are different numbers") }
                return kind == "wave" ? .wave(name, v) : .bars(name, v)
            case "ring":
                let name = source()
                let v = ["x", "y", "a radius", "a depth", "low", "high"].map { number($0) }
                if v[4] == v[5] { fail("low and high are different numbers") }
                return .ring(name, v)
            default:
                fail("\(kind) is not a shape")
            }
        }

        func end() {
            if at < words.count { fail("\(words[at]) is left over") }
        }
    }

    /// An ellipse in a rectangle as four cubic curves (the usual 0.5523
    /// control distance), from its top.
    static func oval(_ x: Double, _ y: Double, _ width: Double, _ height: Double) -> [PathStep] {
        let k = 0.5522847498, rx = width / 2, ry = height / 2, cx = x + rx, cy = y + ry
        return [
            .move(cx, y),
            .curve(cx + k * rx, y, x + width, cy - k * ry, x + width, cy),
            .curve(x + width, cy + k * ry, cx + k * rx, y + height, cx, y + height),
            .curve(cx - k * rx, y + height, x, cy + k * ry, x, cy),
            .curve(x, cy - k * ry, cx - k * rx, y, cx, y),
            .close,
        ]
    }
}

// MARK: - A frame

/// One drawing step of a resolved frame: every number read, every source
/// sampled.
enum DrawStep {
    case figure(fill: Bool, color: NSColor, word: String, width: Double, path: [PathStep])
    case save
    case restore
    case transform(Double, Double, Double, Double, Double, Double)
    case opacity(Double)
}

/// A surface's scene units in view points: `x' = x * scale + dx`.
struct Mapping {
    let scale: Double
    let dx: Double
    let dy: Double
}

extension DrawingSurface {
    /// The scene at `time`: each source it names asked once per mark.
    static func resolve(_ marks: [SceneMark], at time: Double) -> [DrawStep] {
        var steps: [DrawStep] = []
        steps.reserveCapacity(marks.count)
        var points = 0
        func series(_ name: String) -> [Float] {
            guard let sample = SurfaceSources.shared.source(name)?.latest(at: time) else { return [] }
            guard case let .series(values) = sample else { fatal("surface source \(name) gave a number where the scene needs a series") }
            if values.count > SurfaceSample.maxSeries { fatal("surface source \(name) gave \(values.count) values, more than the \(SurfaceSample.maxSeries) a series may hold") }
            return values
        }
        func value(_ n: SceneNumber) -> Double {
            guard let name = n.source else { return n.offset }
            if let index = n.index {
                // One value of the series; past its end, it reads 0.
                let values = series(name)
                return index < values.count ? n.offset + n.scale * Double(values[index]) : n.offset
            }
            guard let sample = SurfaceSources.shared.source(name)?.latest(at: time) else { return n.offset }
            guard case let .scalar(v) = sample else { fatal("surface source \(name) gave a series where the scene needs a number") }
            return n.offset + n.scale * Double(v)
        }
        func path(_ shape: SceneShape) -> [PathStep] {
            switch shape {
            case let .path(fixed):
                return fixed
            case let .wave(name, v):
                let values = series(name)
                let n = values.count
                var out: [PathStep] = []
                out.reserveCapacity(n)
                for (i, value) in values.enumerated() {
                    let t = (Double(value) - v[4]) / (v[5] - v[4])
                    let x = v[0] + (n == 1 ? 0 : v[2] * Double(i) / Double(n - 1))
                    let y = v[1] + v[3] * (1 - t)
                    out.append(i == 0 ? .move(x, y) : .line(x, y))
                }
                if n == 1, case let .move(x, y) = out[0] { out.append(.line(x, y)) }
                return out
            case let .lissajous(across, down, v):
                let xs = series(across), ys = series(down)
                let n = min(xs.count, ys.count)
                var out: [PathStep] = []
                out.reserveCapacity(n)
                for i in 0..<n {
                    let tx = (Double(xs[i]) - v[4]) / (v[5] - v[4]), ty = (Double(ys[i]) - v[4]) / (v[5] - v[4])
                    let x = v[0] + v[2] * tx, y = v[1] + v[3] * (1 - ty)
                    out.append(i == 0 ? .move(x, y) : .line(x, y))
                }
                if n == 1, case let .move(x, y) = out[0] { out.append(.line(x, y)) }
                return out
            case let .ring(name, v):
                let values = series(name)
                let n = values.count
                var out: [PathStep] = []
                out.reserveCapacity(n + 1)
                for (i, value) in values.enumerated() {
                    let t = (Double(value) - v[4]) / (v[5] - v[4])
                    let r = v[2] + v[3] * t
                    let angle = 2 * Double.pi * Double(i) / Double(n)
                    let x = v[0] + r * sin(angle), y = v[1] - r * cos(angle)
                    out.append(i == 0 ? .move(x, y) : .line(x, y))
                }
                if n > 0 { out.append(.close) }
                return out
            case let .bars(name, v):
                let values = series(name)
                let n = values.count
                guard n > 0 else { return [] }
                let pitch = v[2] / Double(n), width = max(0, pitch - v[6]), bottom = v[1] + v[3]
                var out: [PathStep] = []
                out.reserveCapacity(n * 5)
                for (i, value) in values.enumerated() {
                    let t = min(1, max(0, (Double(value) - v[4]) / (v[5] - v[4])))
                    let x = v[0] + pitch * Double(i) + (pitch - width) / 2, top = bottom - v[3] * t
                    out += [.move(x, bottom), .line(x + width, bottom), .line(x + width, top), .line(x, top), .close]
                }
                return out
            }
        }
        for mark in marks {
            switch mark {
            case let .fill(shape, color, word):
                let p = path(shape)
                points += p.count
                if !p.isEmpty { steps.append(.figure(fill: true, color: color, word: word, width: 0, path: p)) }
            case let .stroke(shape, color, word, width):
                let p = path(shape)
                points += p.count
                if !p.isEmpty { steps.append(.figure(fill: false, color: color, word: word, width: max(0, value(width)), path: p)) }
            case .save: steps.append(.save)
            case .restore: steps.append(.restore)
            case let .translate(x, y): steps.append(.transform(1, 0, 0, 1, value(x), value(y)))
            case let .rotate(angle):
                let a = value(angle)
                steps.append(.transform(cos(a), sin(a), -sin(a), cos(a), 0, 0))
            case let .scale(x, y): steps.append(.transform(value(x), 0, 0, value(y), 0, 0))
            case let .matrix(a, b, c, d, tx, ty): steps.append(.transform(a, b, c, d, tx, ty))
            case let .opacity(amount): steps.append(.opacity(min(1, max(0, value(amount)))))
            }
        }
        if points > Scene.maxPoints { fatal("a surface frame draws \(points) points, more than \(Scene.maxPoints)") }
        return steps
    }

    /// Draw `steps` into `c`, the current graphics context's, whose
    /// transform is the scene's space. Colours resolve in the current
    /// drawing appearance.
    static func render(_ steps: [DrawStep], in c: CGContext) {
        var alpha = 1.0
        var saved: [Double] = []
        for step in steps {
            switch step {
            case let .figure(fill, color, _, width, path):
                let shape = NSBezierPath()
                for p in path {
                    switch p {
                    case let .move(x, y): shape.move(to: NSPoint(x: x, y: y))
                    case let .line(x, y): shape.line(to: NSPoint(x: x, y: y))
                    case let .quad(cx, cy, x, y): shape.curve(to: NSPoint(x: x, y: y), controlPoint: NSPoint(x: cx, y: cy))
                    case let .curve(ax, ay, bx, by, x, y): shape.curve(to: NSPoint(x: x, y: y), controlPoint1: NSPoint(x: ax, y: ay), controlPoint2: NSPoint(x: bx, y: by))
                    case .close: shape.close()
                    }
                }
                c.setAlpha(alpha)
                if fill {
                    color.setFill()
                    shape.fill()
                } else {
                    shape.lineWidth = width
                    shape.lineJoinStyle = .round
                    shape.lineCapStyle = .round
                    color.setStroke()
                    shape.stroke()
                }
            case .save:
                saved.append(alpha)
                c.saveGState()
            case .restore:
                alpha = saved.popLast() ?? 1
                c.restoreGState()
            case let .transform(a, b, cc, d, tx, ty):
                c.concatenate(CGAffineTransform(a: a, b: b, c: cc, d: d, tx: tx, ty: ty))
            case let .opacity(amount):
                alpha *= amount
            }
        }
        for _ in saved { c.restoreGState() }
    }

    /// Draw `image`, made from a bitmap of this surface's history, over
    /// `width` by `height` points from the top-left corner of the current
    /// graphics context (flipped), at `fraction` of its opacity.
    static func drawImage(_ image: CGImage, width: Double, height: Double, fraction: Double = 1) {
        let rect = NSRect(x: 0, y: 0, width: width, height: height)
        NSImage(cgImage: image, size: rect.size).draw(in: rect, from: NSRect(x: 0, y: 0, width: 0, height: 0), operation: .sourceOver, fraction: fraction, respectFlipped: true, hints: nil)
    }

    /// Run `draw` with `c` as the current graphics context (its transform
    /// y down), in this surface's appearance.
    func drawing(into c: CGContext, _ draw: () -> Void) {
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: true)
        effectiveAppearance.performAsCurrentDrawingAppearance(draw)
        NSGraphicsContext.restoreGraphicsState()
    }
}

// MARK: - The surface

/// A trail: how the previous frame is drawn beneath each new one.
struct TrailSpec: Equatable {
    let halfLifeMs: Double
    let zoom: Double
    let turn: Double
    let shiftX: Double
    let shiftY: Double
}


/// What the app asks of a surface's shader stages (upstream SurfaceShaders.swift
/// `ShaderRequest`, less the Metal parts): the sources and the params.
struct ShaderRequest {
    var warp = ""
    var composite = ""
    /// Each param's name and its number, in order.
    var params: [(String, SceneNumber)] = []

    var wanted: Bool { !warp.isEmpty || !composite.isEmpty }

    /// `shader-params`: one `NAME NUMBER` a line, NUMBER as a scene number.
    static func parseParams(_ text: String) -> [(String, SceneNumber)] {
        var out: [(String, SceneNumber)] = []
        for (i, line) in text.split(separator: "\n").enumerated() {
            var w = Scene.Words(line: String(line), number: i + 1)
            let name = w.word("a param name")
            let number = w.sceneNumber()
            w.end()
            out.append((name, number))
        }
        return out
    }
}

/// `ui-surface`: a drawing surface (see the top of this file).
final class DrawingSurface: NSView {
    /// The most pixels one history bitmap holds; a larger surface keeps its
    /// history below its backing scale. Measured on Apple silicon (M-series,
    /// Core Graphics on the CPU), compositing the previous frame costs about
    /// 14 ms a megapixel, so this keeps a trail's frame near 7 ms.
    static let historyPixels = 500_000.0
    static let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!

    /// The pixels a point covers in what the surface draws: its window's
    /// backing scale, except in a driven run, which draws at 2 on any display,
    /// so a screenshot has the same pixels on a 1x screen as on a Retina one.
    private var drawingScale: Double { driven ? 2 : Double(window?.backingScaleFactor ?? 2) }

    private var marks: [SceneMark] = []
    /// Scene units in points: nil for `points`, else the fitted width and height.
    private var space: (width: Double, height: Double)?
    private var background: NSColor = .clear
    private(set) var displayPaced = false
    private var trail: TrailSpec?
    private var resetWord: String?
    private(set) var label = ""

    /// Logical frames drawn so far, and the last one's time and steps.
    private(set) var frames = 0
    private var lastTime: Double?
    private var last: [DrawStep] = []
    /// Whether the next repaint draws a new frame first.
    private var due = true

    /// The two history bitmaps, the one the next frame draws into, the
    /// latest frame's image (from the other) and the scale they are at.
    private var bitmaps: [CGContext] = []
    private var next = 0
    private var current: CGImage?
    private var historyScale = 1.0
    private var historySize = (width: 0, height: 0)

    /// The shaders the app asks for, the status last reported, and whether a
    /// shader attribute changed since (`settleShaders`).
    private var shaders = ShaderRequest()
    private var reported: String?
    private(set) var shadersDirty = false
    /// Reports the shader status (`none` or `fallback` here) as the `shader`
    /// event's payload.
    var onShaderStatus: ((String) -> Void)?

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        // What a scene draws outside the surface is not shown.
        clipsToBounds = true
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        _ = FrameClock.shared
    }

    required init?(coder: NSCoder) { fatal("DrawingSurface is not archived") }

    override var isFlipped: Bool { true }

    /// The attributes a surface reads (all of them paint only).
    static let attributes = ["scene", "space", "background", "pacing", "trail", "reset", "aria-label", "shader-warp", "shader-composite", "shader-params"]

    func apply(_ name: String, _ value: String?) {
        let word = value ?? ""
        switch name {
        case "scene":
            marks = Scene.parse(word)
        case "space":
            let parts = word.split(separator: " ").map(String.init)
            if word.isEmpty || word == "points" {
                space = nil
            } else if parts.count == 3, parts[0] == "fit", let w = Double(parts[1]), let h = Double(parts[2]), w > 0, h > 0, w.isFinite, h.isFinite {
                space = (w, h)
            } else {
                fatal("surface space \(word) is not points or fit WIDTH HEIGHT")
            }
        case "background":
            background = Host.color(value ?? "clear")
        case "pacing":
            switch value ?? "on-demand" {
            case "on-demand": displayPaced = false
            case "display": displayPaced = true
            default: fatal("surface pacing \(word) is not on-demand or display")
            }
            updateTicking()
        case "trail":
            let parts = word.split(separator: " ").map(String.init)
            let was = trail
            if word.isEmpty || word == "none" {
                trail = nil
            } else if parts.count == 6, parts[0] == "trail" {
                let v = parts.dropFirst().compactMap { Double($0) }.filter { $0.isFinite }
                guard v.count == 5, v[0] > 0, v[1] > 0 else { fatal("surface trail \(word) is not trail HALF-LIFE ZOOM TURN SHIFT-X SHIFT-Y, a positive half-life and zoom") }
                trail = TrailSpec(halfLifeMs: v[0], zoom: v[1], turn: v[2], shiftX: v[3], shiftY: v[4])
            } else {
                fatal("surface trail \(word) is not none or trail HALF-LIFE ZOOM TURN SHIFT-X SHIFT-Y")
            }
            if (was == nil) != (trail == nil) {
                // Starting or ending a trail starts from an empty history.
                releaseHistory()
                layer?.contents = nil
            }
        case "reset":
            // A new value (not the first) clears the trail.
            if resetWord != nil, resetWord != value { clearHistory() }
            resetWord = value
        case "aria-label":
            label = word
            setAccessibilityLabel(Host.accessibleName(value))
        case "shader-warp", "shader-composite", "shader-params":
            if name == "shader-warp" { shaders.warp = word }
            if name == "shader-composite" { shaders.composite = word }
            if name == "shader-params" { shaders.params = ShaderRequest.parseParams(word) }
            // Once for all three attributes of a batch, at its end (`Host.settleSurfaces`).
            shadersDirty = true
        default:
            break
        }
        wantFrame()
    }

    /// Draw a new frame at the next repaint.
    func wantFrame() {
        due = true
        needsDisplay = true
    }

    /// Forget the trail: the next frame draws over the background alone.
    func clearHistory() {
        current = nil
        wantFrame()
    }

    private func releaseHistory() {
        bitmaps = []
        current = nil
        historySize = (0, 0)
    }

    // MARK: Frames

    /// A display refresh (or a spec's `frame`): one new frame now.
    func tick(at time: Double, link: (tick: Double, target: Double)? = nil) {
        produce(at: time)
        needsDisplay = true
    }

    /// The new frame, if one is due. A surface on the frame clock draws
    /// its frames at its ticks alone, so a change waits for the next one.
    func produceIfDue() {
        if due, !ticking { produce(at: FrameClock.shared.now) }
    }

    /// How long after its display-link target a frame reaches the glass:
    /// 0 for Core Graphics.
    var presentLag: Double { 0 }

    /// Draw one logical frame at `time`.
    private func produce(at time: Double) {
        let steps = DrawingSurface.resolve(marks, at: time)
        if let trail { composite(steps, trail, at: time) }
        last = steps
        lastTime = time
        frames += 1
        due = false
    }

    /// Into the bitmap the previous frame is not in: the background, the
    /// previous frame moved and faded by the time since it, then the scene.
    private func composite(_ steps: [DrawStep], _ trail: TrailSpec, at time: Double) {
        let width = Double(bounds.width), height = Double(bounds.height)
        guard width >= 1, height >= 1 else { releaseHistory(); return }
        let scale = min(drawingScale, (DrawingSurface.historyPixels / (width * height)).squareRoot())
        let size = (width: Int((width * scale).rounded(.up)), height: Int((height * scale).rounded(.up)))
        if bitmaps.isEmpty || size != historySize || scale != historyScale {
            bitmaps = (0..<2).compactMap { _ in
                let c = CGContext(data: nil, width: size.width, height: size.height, bitsPerComponent: 8, bytesPerRow: size.width * 4,
                                  space: DrawingSurface.sRGB, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
                // Points, from the top-left corner, y down.
                c?.translateBy(x: 0, y: Double(size.height))
                c?.scaleBy(x: scale, y: -scale)
                return c
            }
            if bitmaps.count != 2 { fatal("could not make a \(size.width)x\(size.height) history bitmap for a drawing surface") }
            historySize = size
            historyScale = scale
            current = nil
            next = 0
        }
        let c = bitmaps[next]
        let imageWidth = Double(size.width) / scale, imageHeight = Double(size.height) / scale
        drawing(into: c) {
            c.saveGState()
            c.clear(CGRect(x: 0, y: 0, width: imageWidth, height: imageHeight))
            c.setFillColor(background.cgColor)
            c.fill(CGRect(x: 0, y: 0, width: imageWidth, height: imageHeight))
            if let previous = current, let lastTime {
                let dt = max(0, time - lastTime)
                c.saveGState()
                c.translateBy(x: trail.shiftX * dt, y: trail.shiftY * dt)
                c.translateBy(x: width / 2, y: height / 2)
                c.rotate(by: trail.turn * dt)
                let zoom = pow(trail.zoom, dt)
                c.scaleBy(x: zoom, y: zoom)
                c.translateBy(x: -width / 2, y: -height / 2)
                c.interpolationQuality = .low
                DrawingSurface.drawImage(previous, width: imageWidth, height: imageHeight, fraction: pow(0.5, dt * 1000 / trail.halfLifeMs))
                c.restoreGState()
            }
            c.saveGState()
            let m = mapping()
            c.translateBy(x: m.dx, y: m.dy)
            c.scaleBy(x: m.scale, y: m.scale)
            DrawingSurface.render(steps, in: c)
            c.restoreGState()
            c.restoreGState()
        }
        current = c.makeImage()
        next = 1 - next
    }

    // MARK: Shaders

    /// The shader attributes changed in this batch: report the status they give.
    func settleShaders() {
        guard shadersDirty else { return }
        shadersDirty = false
        updateShaders()
    }

    /// Core Graphics: the marks and the trail alone, so a surface with a stage
    /// reports `fallback` (upstream's status on a Mac without a Metal device).
    func updateShaders() {
        report(shaders.wanted ? "fallback" : "none")
    }

    private func report(_ status: String) {
        guard status != reported else { return }
        // The first `none` of a surface without shaders says nothing.
        if reported == nil, status == "none" { reported = status; return }
        reported = status
        onShaderStatus?(status)
    }

    /// The status word a dump shows: fallback or pending.
    var shaderWord: String? {
        guard shaders.wanted else { return nil }
        guard let r = reported, r != "none" else { return "pending" }
        return r.split(separator: "\n").first.map(String.init)
    }

    /// Which renderer draws this surface.
    var rendererName: String { "core graphics" }

    /// The scene's units in this view's points.
    func mapping() -> Mapping {
        guard let space else { return Mapping(scale: 1, dx: 0, dy: 0) }
        let width = Double(bounds.width), height = Double(bounds.height)
        let s = min(width / space.width, height / space.height)
        return Mapping(scale: s, dx: (width - space.width * s) / 2, dy: (height - space.height * s) / 2)
    }

    // MARK: Showing it

    /// With a trail the layer shows the latest history bitmap; without one,
    /// `draw(_:)` draws the frame at the backing scale.
    override var wantsUpdateLayer: Bool { trail != nil }

    override func updateLayer() {
        produceIfDue()
        layer?.contents = current
    }

    override func draw(_ dirtyRect: NSRect) {
        produceIfDue()
        guard let c = NSGraphicsContext.current?.cgContext else { return }
        c.setFillColor(background.cgColor)
        c.fill(bounds)
        let m = mapping()
        c.saveGState()
        c.translateBy(x: m.dx, y: m.dy)
        c.scaleBy(x: m.scale, y: m.scale)
        DrawingSurface.render(last, in: c)
        c.restoreGState()
    }

    override func setFrameSize(_ newSize: NSSize) {
        let changed = newSize != frame.size
        super.setFrameSize(newSize)
        if changed { clearHistory() }
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        clearHistory()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        wantFrame()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            // Removed: let go of the history and stop the frames.
            releaseHistory()
            layer?.contents = nil
            lastTime = nil
        }
        updateTicking()
        wantFrame()
    }

    override func viewDidHide() {
        super.viewDidHide()
        updateTicking()
    }

    override func viewDidUnhide() {
        super.viewDidUnhide()
        updateTicking()
    }

    /// Display-paced, in a window and not hidden: on the frame clock.
    private func updateTicking() {
        let wants = displayPaced && window != nil && !isHiddenOrHasHiddenAncestor
        if wants { FrameClock.shared.start(self) } else { FrameClock.shared.stop(self) }
    }

    var ticking: Bool { FrameClock.shared.isTicking(self) }

    /// Whether a mark of the scene reads `source`.
    func reads(_ source: String) -> Bool {
        func shape(_ s: SceneShape) -> Bool {
            switch s {
            case .path: return false
            case let .wave(name, _), let .ring(name, _), let .bars(name, _): return name == source
            case let .lissajous(across, down, _): return across == source || down == source
            }
        }
        func number(_ n: SceneNumber) -> Bool { n.source == source }
        if shaders.params.contains(where: { number($0.1) }) { return true }
        return marks.contains { mark in
            switch mark {
            case let .fill(s, _, _): return shape(s)
            case let .stroke(s, _, _, width): return shape(s) || number(width)
            case let .translate(x, y), let .scale(x, y): return number(x) || number(y)
            case let .rotate(n), let .opacity(n): return number(n)
            case .save, .restore, .matrix: return false
            }
        }
    }

    /// The surface's head in a dump: its label, size, pacing and trail
    /// (`:trail held` once its trail has a bitmap, `empty` before).
    var dumpHead: String {
        let pacing = displayPaced ? "display" : "on-demand"
        // `if case`, not `current != nil`: Swift 6.3 resolves `!=` on an
        // optional CF type to `Equatable`'s, through the CoreFoundation
        // overlay's `_CFObject` conformance, which the catalog does not own.
        var hasImage = false
        if case .some = current { hasImage = true }
        let history = trail == nil ? "" : " :trail \(hasImage ? "held" : "empty")"
        let shading = shaderWord.map { " :shader \($0)" } ?? ""
        return "\(Host.quote(label)) :width \(Int(bounds.width)) :height \(Int(bounds.height)) :pacing \(pacing)\(displayPaced ? " :ticking \(ticking ? "#t" : "#f")" : "")\(history)\(shading)"
    }

    /// The last frame's scene, one form a line: the space it maps from, then
    /// each step in the order it drew.
    func sceneForms() -> [String] {
        guard !last.isEmpty || space != nil else { return [] }
        let m = mapping()
        let head: String
        if let space {
            head = "(space :fit \(Host.decimal(space.width)) \(Host.decimal(space.height)) :scale \(Host.decimal(m.scale, 3)) :offset \(Host.decimal(m.dx)) \(Host.decimal(m.dy)))"
        } else {
            head = "(space :points)"
        }
        return [head] + stepForms()
    }

    /// The last frame's drawing steps as forms, in scene units (`expect-scene`).
    func stepForms() -> [String] {
        var lines: [String] = []
        for step in last {
            switch step {
            case let .figure(fill, _, word, width, path):
                var ends: [String] = []
                for p in path {
                    switch p {
                    case let .move(x, y), let .line(x, y), let .quad(_, _, x, y), let .curve(_, _, _, _, x, y):
                        ends.append("\(Host.decimal(x)),\(Host.decimal(y))")
                    case .close: ends.append("close")
                    }
                }
                let paint = fill ? "fill \(Host.atom(word))" : "stroke \(Host.atom(word)) \(Host.decimal(width))"
                lines.append("(\(paint) \(ends.joined(separator: " ")))")
            case .save: lines.append("(save)")
            case .restore: lines.append("(restore)")
            case let .transform(a, b, c, d, tx, ty):
                lines.append("(transform \([a, b, c, d, tx, ty].map { Host.decimal($0, 3) }.joined(separator: " ")))")
            case let .opacity(amount): lines.append("(opacity \(Host.decimal(amount, 3)))")
            }
        }
        return lines
    }

    /// The last frame, as `expect-scene` reads it: the step forms joined by a space. An
    /// on-demand surface draws its due frame first, as a repaint would.
    var sceneText: String {
        produceIfDue()
        return stepForms().joined(separator: " ")
    }
}

// MARK: - The frame clock

/// Each display-paced surface's frames: at its display's refresh
/// (`NSView.displayLink`, on the main run loop in its common modes), or,
/// under a spec, only when a `frame` step advances the controlled clock,
/// so a spec runs the same everywhere.
final class FrameClock {
    static let shared = FrameClock()

    /// Whether frames come from `frame` steps rather than the display.
    private(set) var manual = Host.scripted
    /// The controlled clock's time, in seconds.
    private(set) var manualTime = 0.0
    /// The surfaces on the clock, in the order they started.
    private var ticking: [DrawingSurface] = []
    private var links: [ObjectIdentifier: FrameLink] = [:]
    init() {
        SyntheticSource.followsTime = !manual
        SyntheticSource.registerAll()
    }

    /// The time a new frame is drawn at: monotonic seconds.
    var now: Double { manual ? manualTime : ProcessInfo.processInfo.systemUptime }

    func isTicking(_ s: DrawingSurface) -> Bool { ticking.contains { $0 === s } }

    var tickingCount: Int { ticking.count }

    func start(_ s: DrawingSurface) {
        guard !isTicking(s) else { return }
        ticking.append(s)
        if !manual { links[ObjectIdentifier(s)] = FrameLink(view: s) }
    }

    func stop(_ s: DrawingSurface) {
        ticking.removeAll { $0 === s }
        links.removeValue(forKey: ObjectIdentifier(s))?.stop()
    }

    /// The controlled clock on by `seconds`, and one frame for every
    /// surface on it.
    func advance(_ seconds: Double) {
        manualTime += seconds
        for s in ticking { s.tick(at: manualTime) }
    }

    /// Frames from the display from here on (`clock:display`), or from
    /// `frame` steps (`clock:manual`).
    func use(manual: Bool) {
        guard manual != self.manual else { return }
        let surfaces = ticking
        for s in surfaces { stop(s) }
        self.manual = manual
        if manual { manualTime = ProcessInfo.processInfo.systemUptime }
        SyntheticSource.followsTime = !manual
        for s in surfaces { start(s) }
    }
}

/// A surface's display link. AppKit's (macOS 14) follows the screen the view
/// is on, calls on the main thread, and skips refreshes the main thread was
/// too busy for.
final class FrameLink: NSObject {
    private var link: CADisplayLink?
    private weak var surface: DrawingSurface?

    init(view: DrawingSurface) {
        surface = view
        super.init()
        let link = view.displayLink(target: self, selector: #selector(fire(_:)))
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    @objc func fire(_ link: CADisplayLink) {
        guard let surface else { stop(); return }
        // The frame is drawn for when it will be on the screen, not for
        // now: the refresh it targets, plus how far behind their targets
        // its last frames reached the glass (Metal's presented times). Its
        // sources read the sound heard then, and its shaders' time and dt
        // count in the same refreshes.
        surface.tick(at: link.targetTimestamp + surface.presentLag, link: (link.timestamp, link.targetTimestamp))
    }

    func stop() {
        link?.invalidate()
        link = nil
    }
}

// MARK: - Overlay

/// `ui-overlay`: a background filling the view and sizing it, and the
/// others over it, inside `padding`, each placed by its `anchor`, else by
/// `horizontal` and `vertical`. They are drawn by their own views, above the
/// background's layer, so it never enters a surface's history.
final class Overlay: NSView {
    private(set) var back: NSView?
    private(set) var fronts: [(view: NSView, anchor: String?)] = []
    private var pins: [NSLayoutConstraint] = []
    private var horizontal = "fill"
    private var vertical = "bottom"
    private var insets: [Double] = [16, 16, 16, 16]
    private weak var host: Host?

    init(host: Host) {
        self.host = host
        super.init(frame: .zero)
        wantsLayer = true
    }

    required init?(coder: NSCoder) { fatal("Overlay is not archived") }

    /// As on the phones: a text, an image or a container with no `fill` lets the pointer through to what is under it.
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let hit = super.hitTest(point), let host, hit !== self, hit === self else { return super.hitTest(point) }
        let local = convert(point, from: superview)
        for front in fronts.reversed() {
            if let v = front.view.hitTest(local), host.keepsPointer(v, in: self) { return v }
        }
        return back?.hitTest(local) ?? hit
    }

    override var isFlipped: Bool { true }

    func configure(_ attrs: [String: String]) {
        horizontal = attrs["horizontal"] ?? "fill"
        vertical = attrs["vertical"] ?? "bottom"
        if !["leading", "center", "trailing", "fill"].contains(horizontal) { fatal("overlay horizontal \(horizontal) is not leading, center, trailing or fill") }
        if !["top", "center", "bottom", "fill"].contains(vertical) { fatal("overlay vertical \(vertical) is not top, center, bottom or fill") }
        let e = Host.insets(attrs["padding"] ?? "16 16 16 16")
        insets = [Double(e.top), Double(e.left), Double(e.bottom), Double(e.right)]
        place()
    }

    /// Hold `background` (which may be nil) and `foregrounds`, the last on top.
    func hold(_ background: NSView?, _ foregrounds: [(view: NSView, anchor: String?)]) {
        let same = back === background && fronts.count == foregrounds.count
            && !zip(fronts, foregrounds).contains { $0.view !== $1.view || $0.anchor != $1.anchor }
        if same { return }
        let held = ([background] + foregrounds.map { $0.view }).compactMap { $0 }
        for old in subviews where !held.contains(where: { $0 === old }) { old.removeFromSuperview() }
        back = background
        fronts = foregrounds
        var under: NSView?
        for v in held {
            v.translatesAutoresizingMaskIntoConstraints = false
            if v.superview !== self || under != nil { addSubview(v, positioned: under == nil ? .below : .above, relativeTo: under) }
            under = v
        }
        place()
    }

    private func place() {
        NSLayoutConstraint.deactivate(pins)
        pins = []
        if let back {
            pins += [
                back.topAnchor.constraint(equalTo: topAnchor),
                back.leadingAnchor.constraint(equalTo: leadingAnchor),
                back.trailingAnchor.constraint(equalTo: trailingAnchor),
                back.bottomAnchor.constraint(equalTo: bottomAnchor),
            ]
        }
        for (front, anchor) in fronts {
            let (horizontal, vertical) = anchor.map(Overlay.sides) ?? (self.horizontal, self.vertical)
            let top = front.topAnchor, bottom = bottomAnchor, lead = front.leadingAnchor, trail = trailingAnchor
            // Always inside the padding.
            pins += [
                top.constraint(greaterThanOrEqualTo: topAnchor, constant: insets[0]),
                lead.constraint(greaterThanOrEqualTo: leadingAnchor, constant: insets[1]),
                bottom.constraint(greaterThanOrEqualTo: front.bottomAnchor, constant: insets[2]),
                trail.constraint(greaterThanOrEqualTo: front.trailingAnchor, constant: insets[3]),
            ]
            switch horizontal {
            case "leading": pins.append(lead.constraint(equalTo: leadingAnchor, constant: insets[1]))
            case "trailing": pins.append(trail.constraint(equalTo: front.trailingAnchor, constant: insets[3]))
            case "center": pins.append(front.centerXAnchor.constraint(equalTo: centerXAnchor, constant: (insets[1] - insets[3]) / 2))
            default:
                pins.append(lead.constraint(equalTo: leadingAnchor, constant: insets[1]))
                pins.append(trail.constraint(equalTo: front.trailingAnchor, constant: insets[3]))
            }
            switch vertical {
            case "top": pins.append(top.constraint(equalTo: topAnchor, constant: insets[0]))
            case "bottom": pins.append(bottom.constraint(equalTo: front.bottomAnchor, constant: insets[2]))
            case "center": pins.append(front.centerYAnchor.constraint(equalTo: centerYAnchor, constant: (insets[0] - insets[2]) / 2))
            default:
                pins.append(top.constraint(equalTo: topAnchor, constant: insets[0]))
                pins.append(bottom.constraint(equalTo: front.bottomAnchor, constant: insets[2]))
            }
        }
        NSLayoutConstraint.activate(pins)
    }

    /// The `horizontal` and the `vertical` of an `anchor`.
    private static func sides(_ anchor: String) -> (String, String) {
        switch anchor {
        case "top-leading": return ("leading", "top")
        case "top": return ("center", "top")
        case "top-trailing": return ("trailing", "top")
        case "leading": return ("leading", "center")
        case "center": return ("center", "center")
        case "trailing": return ("trailing", "center")
        case "bottom-leading": return ("leading", "bottom")
        case "bottom": return ("center", "bottom")
        case "bottom-trailing": return ("trailing", "bottom")
        default: fatal("anchor \(anchor) is not a side, a corner or center")
        }
    }
}

// MARK: - The host's part

extension Host {
    /// Whether an element from `view` up to the overlay takes the pointer: a control, a `fill`, a handler or a `data-control`.
    fileprivate func keepsPointer(_ view: NSView, in overlay: Overlay) -> Bool {
        for n in nodePath(under: view) {
            if n.view === overlay { return false }
            if n.attrs["fill"] != nil || n.attrs["data-control"] != nil || !n.listeners.isEmpty { return true }
            switch n.name {
            case nil, "ui-hstack", "ui-vstack", "ui-form", "ui-row", "ui-box", "ui-overlay", "ui-text", "ui-image", "ui-asset-image", "ui-spacer", "ui-divider", "ui-hover": break
            default: return true
            }
        }
        return false
    }

    /// A surface's or an overlay's own attribute, applied; false for any
    /// other. Not inlined into `applyAttr`, whose size would leave the
    /// string helpers this uses out of line (symbols the catalog does not own).
    @inline(never)
    func applyDrawingAttr(_ n: Node, _ name: String, _ value: String?) -> Bool {
        if let surface = n.view as? DrawingSurface, DrawingSurface.attributes.contains(name) {
            surface.apply(name, value)
            if surface.shadersDirty { dirtySurfaces.append(surface) }
            return true
        }
        if let overlay = n.view as? Overlay, ["horizontal", "vertical", "padding"].contains(name) {
            overlay.configure(n.attrs)
            return true
        }
        if name == "anchor" {
            if let parent = n.parent, parent.view is Overlay { markChildren(parent) }
            return true
        }
        return false
    }

    /// The batch's end: each surface whose shader attributes it wrote reports its status
    /// (its `shader` event is queued, as any event that comes while a batch applies).
    func settleSurfaces() {
        guard !dirtySurfaces.isEmpty else { return }
        let surfaces = dirtySurfaces
        dirtySurfaces = []
        for s in surfaces { s.settleShaders() }
    }

    /// A source's change redraws the on-demand surfaces that read it.
    func watchSurfaceSources() {
        SurfaceSources.shared.onChange = { [weak self] name in
            for s in self?.allSurfaces() ?? [] where !s.ticking && s.reads(name) { s.wantFrame() }
        }
    }

    func allSurfaces() -> [DrawingSurface] {
        var found: [DrawingSurface] = []
        root.walk { if let s = $0.view as? DrawingSurface { found.append(s) } }
        return found
    }

    /// `value` to `places` decimal places, without a negative zero.
    static func decimal(_ value: Double, _ places: Int = 1) -> String {
        var factor = 1.0
        for _ in 0..<places { factor *= 10 }
        let n = Int((value * factor).rounded())
        let whole = abs(n) / Int(factor), part = abs(n) % Int(factor)
        let digits = String(part)
        return "\(n < 0 ? "-" : "")\(whole).\(String(repeating: "0", count: places - digits.count))\(digits)"
    }

    /// A string, quoted with the escapes a spec reads.
    static func quote(_ s: String) -> String {
        "\"" + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"").replacingOccurrences(of: "\n", with: "\\n").replacingOccurrences(of: "\t", with: "\\t") + "\""
    }

    /// A value as a bare word when it is one (`secondary-label`,
    /// `adaptive:ff0000:ff0000`, `64`), and quoted otherwise.
    static func atom(_ s: String) -> String {
        let plain = !s.isEmpty && s.unicodeScalars.allSatisfy { c in
            (c >= "a" && c <= "z") || (c >= "A" && c <= "Z") || (c >= "0" && c <= "9") || c == "-" || c == ":" || c == "." || c == "_"
        }
        return plain ? s : quote(s)
    }
}
