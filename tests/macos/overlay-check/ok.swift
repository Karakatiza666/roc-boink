// Fixture of scripts/macos-overlay-check.sh --self-test: nothing here may be flagged.
// An `[NSRect]` or `[Int: NSPoint]` in a comment is not code.
var saved: [Int: (x: Double, y: Double)] = [:]
let frames: [(x: Double, y: Double, w: Double, h: Double)] = []
var exact: CGFloat?
let size = NSSize(width: 10, height: 20)
func box(of n: Int) -> NSRect { NSRect(x: 0, y: 0, width: 1, height: 1) }
let names: [String: Int] = [:]
var anchored: (place: Int, offset: Double)?
var handler: ((CGFloat) -> Void)?
final class Split {
    private var sides = [0.0, 0, 0, 0]
    var extent: CGFloat { 0 }
    var padding: NSEdgeInsets {
        get { NSEdgeInsets() }
    }
    static let strip: CGFloat = 0.28
    class func make() {
        let size: NSSize = .zero
    }
    func fit() -> String {
        let room: CGFloat = 0
        return "\(Double(room)) {"
    }
}
