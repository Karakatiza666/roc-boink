// The record grammar and words of packages/mobile/boink_mobile.h and boink_engine.h (WireTests checks them).
// No SwiftUI and no UIKit: the Core builds and tests on Linux.

public enum Wire {
    public static let version = 1
    public static let recordSize = 48
    public static let none = 0xFFFF_FFFF
    /// No block: BOINK_NONE as a 64-bit block handle (index BOINK_NONE, generation 0).
    public static let noBlock: UInt64 = 0xFFFF_FFFF
    public static let taskTimer = 0xFFFFF

    // BOINK_OP_*
    public static let template = 1
    public static let proto = 2
    public static let attrdef = 3
    public static let handler = 4
    public static let slot = 5
    public static let clone = 6
    public static let text = 7
    public static let attr = 8
    public static let prop = 9
    public static let bool = 10
    public static let style = 11
    public static let sub = 12
    public static let unsub = 13
    public static let move = 14
    public static let remove = 15
    public static let intro = 16
    public static let leave = 17
    public static let revive = 18
    public static let flip = 19
    public static let lazy = 20
    public static let timer = 32
    public static let timerCancel = 33

    /// The records that name a block (in the 64-bit field `block`).
    public static let blockCodes: Set<Int> = [clone, sub, unsub, leave, revive, lazy]

    // BOINK_PROTO_*
    public static let element = 0
    public static let textNode = 1
    public static let holeText = 2
    public static let anchor = 3
    public static let subNode = 4

    // BOINK_ATTR_*
    public static let staticAttr = 10
    public static let holeAttr = 11
    public static let holeProp = 12
    public static let holeBool = 13
    public static let holeStyle = 14

    public static let slotKinds: Set<Int> = [0, 1, 2, 4, 5, 6, 7, 16, 17]

    // The word groups (BOINK_MOBILE_<GROUP>_<NAME>), in header order.
    public static let tag = ["column", "row", "list", "form", "text", "button", "text-field", "checkbox", "picker", "image", "progress", "stack", "screen", "bar", "tabs", "tab", "dialog", "scroll", "switch", "slider", "gpu-surface", "overlay"]
    public static let attrNames = ["id", "width", "height", "aria-label", "pose", "data-control", "anchor", "spacing", "padding", "align", "palette", "text-style", "color", "variant", "enabled", "submit", "compose-ripple-color", "value", "placeholder", "title", "checked", "choices", "asset", "ios-symbol", "max", "indeterminate", "size", "hidden", "present", "selected", "src", "role", "secure", "keyboard", "lines", "autofill", "min", "step", "name", "fill", "radius"]
    public static let event = ["click", "input", "change", "submit", "close"]
    public static let length = ["wrap", "fill", "fixed:", "min:", "max:"]
    public static let halign = ["start", "center", "end"]
    public static let valign = ["top", "center", "bottom"]
    public static let anchorWords = ["top-start", "top", "top-end", "start", "center", "end", "bottom-start", "bottom", "bottom-end"]
    public static let color = ["primary", "on-primary", "surface", "on-surface", "secondary", "error", "outline", "transparent"]
    public static let styleWords = ["display-large", "headline-medium", "title-large", "body-large", "body-medium", "label-large", "label-small"]
    public static let variant = ["filled", "tonal", "outlined", "text", "elevated"]
    public static let barSize = ["small", "large"]
    public static let present = ["push", "sheet", "half-sheet", "cover"]
    public static let role = ["default", "cancel", "destructive"]
    public static let keyboard = ["text", "number", "decimal", "email", "phone", "url"]
    public static let autofill = ["username", "password", "new-password", "one-time-code", "email", "name", "phone"]
    public static let boolWords = ["true", "false"]
    public static let sep = ["\n", ";"]
    public static let corpusMagic = "BMOB"

    public static let paletteOrder = ["primary", "on-primary", "surface", "on-surface", "secondary", "error", "outline"]
    /// The default palette (D4): token to light and dark RGB.
    public static let paletteDefault: [(String, Int, Int)] = [
        ("primary", 0x6750a4, 0xd0bcff),
        ("on-primary", 0xffffff, 0x381e72),
        ("surface", 0xfef7ff, 0x141218),
        ("on-surface", 0x1d1b20, 0xe6e0e9),
        ("secondary", 0x625b71, 0xccc2dc),
        ("error", 0xb3261e, 0xf2b8b5),
        ("outline", 0x79747e, 0x938f99),
    ]
    public static let animDurationMs = 400

    public static let globals = ["id", "width", "height", "aria-label", "pose", "data-control", "anchor"]
    public static let animAttrs = ["data-boink-t", "data-boink-in", "data-boink-out", "data-boink-animate", "data-boink-play"]

    /// The local attributes and events of each tag.
    public static let elements: [(tag: String, attrs: [String], events: [String])] = [
        ("column", ["spacing", "padding", "align", "palette", "fill", "radius"], []),
        ("row", ["spacing", "padding", "align", "palette", "fill", "radius"], []),
        ("list", ["spacing", "padding", "palette"], []),
        ("form", ["spacing", "padding", "align", "palette", "fill", "radius"], ["submit"]),
        ("text", ["text-style", "color"], []),
        ("button", ["variant", "enabled", "submit", "compose-ripple-color", "role"], ["click"]),
        ("text-field", ["value", "placeholder", "enabled", "secure", "keyboard", "lines", "autofill"], ["input"]),
        ("checkbox", ["title", "checked", "enabled"], ["change"]),
        ("picker", ["choices", "value", "enabled"], ["change"]),
        ("image", ["asset", "ios-symbol", "src", "placeholder"], []),
        ("progress", ["value", "max", "indeterminate"], []),
        ("stack", [], []),
        ("screen", ["present"], []),
        ("bar", ["size", "hidden"], []),
        ("tabs", [], []),
        ("tab", ["title", "selected"], []),
        ("dialog", ["title"], ["close"]),
        ("scroll", ["spacing", "padding", "align", "palette", "fill", "radius"], []),
        ("switch", ["title", "checked", "enabled"], ["change"]),
        ("slider", ["value", "min", "max", "step", "enabled"], ["input"]),
        ("gpu-surface", ["name"], []),
        ("overlay", ["padding", "palette"], []),
    ]

    public static func localAttrs(_ tag: String) -> [String]? { elements.first { $0.tag == tag }?.attrs }
}

/// A batch, a word or a step that breaks the wire contract: the session halts.
public struct WireError: Error, CustomStringConvertible {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var description: String { message }
}

@inline(__always)
func need(_ ok: Bool, _ why: @autoclosure () -> String) throws {
    if !ok { throw WireError(why()) }
}
