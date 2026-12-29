// What the macOS and the iOS host share for the devices of a game. The iOS host also compiles
// Pads.swift and TextEngine.swift (scripts/ios.sh `live_host`).

#if canImport(AppKit)
import AppKit
#else
import UIKit
#endif

/// A C function of a framework that the process has loaded, or nil. The link inputs of a macOS app
/// (platforms/macos/main.roc) have no stub for that framework.
func systemSymbol(_ name: String) -> UnsafeMutableRawPointer? {
    dlsym(UnsafeMutableRawPointer(bitPattern: -2), name)  // RTLD_DEFAULT
}

/// Where the focus goes for `Controls.port` (`boink_host_parts.focus`).
enum FocusOrder {
    /// The center of a box in window coordinates, y up. Not CGFloat: a collection of it needs a library that no app links.
    struct Center {
        let x: Double, y: Double
        init(_ box: CGRect) { (x, y) = (Double(box.midX), Double(box.midY)) }
    }

    /// The index of the box that gets the focus.
    static func next(_ boxes: [Center], from: Int?, _ action: UInt32) -> Int? {
        if boxes.isEmpty { return nil }
        guard let from else { return action == 1 ? boxes.count - 1 : 0 }
        if action == 0 { return (from + 1) % boxes.count }
        if action == 1 { return (from + boxes.count - 1) % boxes.count }
        let a = boxes[from]
        var best: (index: Int, cost: Double)?
        for (i, b) in boxes.enumerated() where i != from {
            let dx = b.x - a.x, dy = b.y - a.y
            let along: Double, across: Double
            switch action {
            case 2: (along, across) = (dy, abs(dx))
            case 3: (along, across) = (-dy, abs(dx))
            case 4: (along, across) = (-dx, abs(dy))
            default: (along, across) = (dx, abs(dy))
            }
            if along <= 1 { continue }
            let cost = along + 2 * across
            if best == nil || cost < best!.cost { best = (i, cost) }
        }
        return best?.index
    }
}
