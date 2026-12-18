// Fixture of scripts/macos-overlay-check.sh --self-test: each code line keeps a geometry type in
// a collection and must be flagged (the comments here are not).
var saved: [Int: NSPoint] = [:]
let frames: [NSRect] = []
var widths = Array<CGFloat>()
var seen: [CGFloat: Int] = [:]
let pairs: [(x: CGFloat, y: CGFloat)] = []
var anchor: (place: Int, offset: CGFloat)?
