// What a person sees of a running app, for scripts/macos.sh games:
//   look state NAME            the front app, whether NAME is active, and the windows over its window
//   look window NAME           the number of its first window, for `screencapture -l`
//   look cover SECONDS         an opaque window of this program over the whole screen
//   look colours PNG [PNG]     of the middle of a picture: its colours, and the pixels that differ from the second
import AppKit

let words = CommandLine.arguments
func windows() -> [[String: Any]] { CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? [] }
func owner(_ w: [String: Any]) -> String { w[kCGWindowOwnerName as String] as? String ?? "?" }
func layer(_ w: [String: Any]) -> Int { w[kCGWindowLayer as String] as? Int ?? 0 }

/// The colours at each fourth point of the game, which is 960 x 540 at 20, 48 in a window of 1000 points. The height
/// of a window changes a little when another app is in front.
func points(_ path: String) -> [UInt32] {
    guard let data = FileManager.default.contents(atPath: path), let p = NSBitmapImageRep(data: data) else { return [] }
    var all: [UInt32] = []
    let scale = p.pixelsWide / 1000
    for y in stride(from: 52 * scale, to: 584 * scale, by: 4) {
        for x in stride(from: 24 * scale, to: 976 * scale, by: 4) {
            guard let c = p.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
            all.append(UInt32(c.redComponent * 255) << 16 | UInt32(c.greenComponent * 255) << 8 | UInt32(c.blueComponent * 255))
        }
    }
    return all
}

switch words.count > 2 ? words[1] : "" {
case "state":
    let app = NSWorkspace.shared.runningApplications.first { $0.localizedName == words[2] }
    let over = windows().prefix { !(owner($0) == words[2] && layer($0) == 0) }
    let there = over.count < windows().count
    print("front \(NSWorkspace.shared.frontmostApplication?.localizedName ?? "none"), active \(app?.isActive ?? false), window \(there ? "on the screen" : "not on the screen"), over it: \(over.map { "\(owner($0)) \(layer($0))" }.joined(separator: ", "))")
case "window":
    for w in windows() where owner(w) == words[2] && layer(w) == 0 {
        print(w[kCGWindowNumber as String] as? Int ?? 0)
        break
    }
case "cover":
    let app = NSApplication.shared
    app.setActivationPolicy(.regular)
    let window = NSWindow(contentRect: NSScreen.main?.frame ?? .zero, styleMask: [.borderless], backing: .buffered, defer: false)
    window.backgroundColor = .darkGray
    window.isOpaque = true
    window.orderFrontRegardless()
    app.activate(ignoringOtherApps: true)
    DispatchQueue.main.asyncAfter(deadline: .now() + (Double(words[2]) ?? 5)) { exit(0) }
    app.run()
case "colours":
    let a = points(words[2]), b = words.count > 3 ? points(words[3]) : a
    print(Set(a).count, a.count == b.count ? zip(a, b).filter { $0 != $1 }.count : -1)
default:
    print("usage: look state|window|cover|colours ...")
    exit(2)
}
