// Fixture of scripts/macos-overlay-check.sh --self-test: each code line keeps a geometry type in
// a collection, a stored property or an associated value and must be flagged (the comments and
// the lines that only open or close a block are not).
var saved: [Int: NSPoint] = [:]
let frames: [NSRect] = []
var widths = Array<CGFloat>()
var seen: [CGFloat: Int] = [:]
let pairs: [(x: CGFloat, y: CGFloat)] = []
var anchor: (place: Int, offset: CGFloat)?
final class Split {
    private var needs = NSSize.zero
    var firstSize: CGFloat?
    var padding = NSEdgeInsets() { didSet { needs = .zero } }
    func held() {
        struct Frame {
            let origin: NSPoint
        }
    }
}
enum Stroke {
    case sides(NSColor, NSEdgeInsets)
}
