// The attribute words of the V1 vocabulary (boink_mobile.h "Words"): the same decoder as tests/mobile/parity.py.

public enum Prop: Equatable {
    case word(String)
    case number(Int)
    case flag(Bool)
    case titles([String])
    case length(Length)
    case insets(Insets)
    case ink(Ink)
    case palette([PaletteEntry])

    public enum Length: Equatable {
        case wrap, fill
        case fixed(Int), atLeast(Int), atMost(Int)
    }

    public struct Insets: Equatable {
        public var start: Int, top: Int, end: Int, bottom: Int
    }

    /// A color: a palette token, or RGB.
    public enum Ink: Equatable {
        case token(String)
        case rgb(Int, alpha: Int = 255)
    }

    public struct PaletteEntry: Equatable {
        public let token: String
        public let light: Int
        public let dark: Int
    }

    /// The form that wire-v1.json shows for a value.
    public var json: J {
        switch self {
        case .word(let w): return .str(w)
        case .number(let n): return .int(Int64(n))
        case .flag(let b): return .bool(b)
        case .titles(let t): return .arr(t.map { .str($0) })
        case .length(let l):
            switch l {
            case .wrap: return .str("wrap")
            case .fill: return .str("fill")
            case .fixed(let n): return .obj([("fixed", .int(Int64(n)))])
            case .atLeast(let n): return .obj([("min", .int(Int64(n)))])
            case .atMost(let n): return .obj([("max", .int(Int64(n)))])
            }
        case .insets(let i): return .obj([("start", .int(Int64(i.start))), ("top", .int(Int64(i.top))), ("end", .int(Int64(i.end))), ("bottom", .int(Int64(i.bottom)))])
        case .ink(let k):
            switch k {
            case .token(let t): return .str(t)
            case .rgb(let v, let a): return .obj([("hex", .str("#" + hex6(v)))] + (a == 255 ? [] : [("alpha", .int(Int64(a)))]))
            }
        case .palette(let es):
            return .obj(es.map { ($0.token, .obj([("light", .str("#" + hex6($0.light))), ("dark", .str("#" + hex6($0.dark)))])) })
        }
    }

    private func hex6(_ v: Int) -> String {
        let h = String(v, radix: 16)
        return String(repeating: "0", count: 6 - h.count) + h
    }
}

public enum Props {
    private static func isDigits(_ w: String) -> Bool { !w.isEmpty && w.utf8.allSatisfy { $0 >= 48 && $0 <= 57 } }

    public static func number(_ w: String) throws -> Int {
        try need(isDigits(w), "not a number")
        try need(w == "0" || w.utf8.first != 48, "leading zero")
        try need(w.utf8.count <= 10 && Int(w)! <= 0xFFFF_FFFF, "number over 4294967295")
        return Int(w)!
    }

    private static func hexColor(_ w: String) throws -> Int {
        let b = Array(w.utf8)
        try need(b.count == 7 && b[0] == UInt8(ascii: "#") && b[1...].allSatisfy { ($0 >= 48 && $0 <= 57) || ($0 >= 97 && $0 <= 102) }, "not a color")
        return Int(String(w.dropFirst()), radix: 16)!
    }

    /// The number of a `value` or a `max` of a progress. `Double` alone also reads `nan`, `inf` and hex.
    private static func finite(_ w: String) -> Double? {
        guard let first = w.utf8.first(where: { $0 != UInt8(ascii: "-") }), first >= 48, first <= 57,
              w.utf8.allSatisfy({ ($0 >= 48 && $0 <= 57) || "+-.eE".utf8.contains($0) }), let v = Double(w), v.isFinite else { return nil }
        return v
    }

    /// The part of a `progress` bar that is drawn, 0 to 1 (nil: not given); the rules are in boink_mobile.h.
    public static func fraction(_ value: String?, of max: String?) -> Double {
        guard let v = finite(value ?? "0"), let m = finite(max ?? "100"), v > 0, m > 0 else { return 0 }
        return min(v / m, 1)
    }

    /// The range of a `slider` and the steps of its value (the rules are in boink_mobile.h).
    public struct SliderRange {
        public let min: Double
        public let max: Double
        public let step: Double
        private let digits: Int

        public init(min: String?, max: String?, step: String?) {
            let lo = Props.finite(min ?? "0") ?? 0
            self.min = lo
            self.max = Swift.max(Props.finite(max ?? "100") ?? 100, lo)
            let st = Props.finite(step ?? "1") ?? 1
            self.step = st
            digits = st > 0 ? Swift.max(Self.places(st), Self.places(lo)) : 10
        }

        /// `v` in the range, at a whole number of steps from `min`.
        public func snap(_ v: Double) -> Double {
            let x = Swift.min(Swift.max(v, min), max)
            if step <= 0 { return x }
            let at = min + ((x - min) / step + 0.5).rounded(.down) * step
            return at > max + step * 1e-9 ? at - step : at
        }

        /// The snapped value of the wire text `value` (absent or no number: `min`).
        public func of(_ value: String?) -> Double { snap(value.flatMap(Props.finite) ?? min) }

        /// The text of a drawn value: as many decimals as the step and the minimum have.
        public func text(_ v: Double) -> String { Self.fixed(v, digits) }

        /// `v` with at most `digits` decimals and no zero at the end. No Foundation: the Core builds on Linux alone.
        private static func fixed(_ v: Double, _ digits: Int) -> String {
            var d = digits
            var scale = 1.0
            for _ in 0..<d { scale *= 10 }
            while d > 0 && abs(v) * scale >= 9e18 {
                d -= 1
                scale /= 10
            }
            guard abs(v) * scale < 9e18 else { return String(v) }
            let n = UInt64((abs(v) * scale).rounded())
            let s = UInt64(scale)
            var frac = String(n % s)
            frac = String(repeating: "0", count: Swift.max(0, d - frac.count)) + frac
            while frac.last == "0" { frac.removeLast() }
            let sign = v < 0 && n != 0 ? "-" : ""
            return sign + String(n / s) + (d == 0 || frac.isEmpty ? "" : "." + frac)
        }

        private static func places(_ n: Double) -> Int {
            let t = fixed(n, 10)
            guard let dot = t.firstIndex(of: ".") else { return 0 }
            return t.distance(from: dot, to: t.endIndex) - 1
        }
    }

    /// The value of attribute `attr` of `tag` with wire text `w`; a WireError when the word is not V1.
    public static func decode(tag: String, attr: String, _ w: String) throws -> Prop {
        guard let local = Wire.localAttrs(tag) else { throw WireError("not a tag") }
        if Wire.animAttrs.contains(attr) { return .word(w) }
        try need(local.contains(attr) || Wire.globals.contains(attr), "attribute not on tag")
        switch attr {
        case "width", "height":
            if w == "wrap" { return .length(.wrap) }
            if w == "fill" { return .length(.fill) }
            for (p, make) in [("fixed", Prop.Length.fixed), ("min", Prop.Length.atLeast), ("max", Prop.Length.atMost)] where w.hasPrefix(p + ":") {
                return .length(make(try number(String(w.dropFirst(p.count + 1)))))
            }
            throw WireError("not a length")
        case "pose":
            try need(w.isEmpty || w.hasPrefix("pose "), "not a pose")
            return .word(w)
        case "data-control":
            let button = try number(w)
            try need(button < 32, "not a virtual button")
            return .number(button)
        case "spacing", "radius": return .number(try number(w))
        case "anchor":
            try need(Wire.anchorWords.contains(w), "not an anchor")
            return .word(w)
        case "fill":
            if Wire.color.contains(w) { return .ink(.token(w)) }
            guard w.utf8.count == 9 else { return .ink(.rgb(try hexColor(w))) }
            // The last two digits are the opacity.
            let rgb = try hexColor(String(w.dropLast(2)))
            return .ink(.rgb(rgb, alpha: try hexColor("#0000" + w.suffix(2))))
        case "padding":
            let parts = w.split(separator: " ", omittingEmptySubsequences: false).map(String.init)
            try need(parts.count == 4, "padding is four numbers")
            let n = try parts.map(number)
            return .insets(.init(start: n[0], top: n[1], end: n[2], bottom: n[3]))
        case "align":
            if tag == "row" { try need(Wire.valign.contains(w), "not a vertical alignment") } else { try need(Wire.halign.contains(w), "not a horizontal alignment") }
            return .word(w)
        case "color", "compose-ripple-color":
            return .ink(Wire.color.contains(w) ? .token(w) : .rgb(try hexColor(w)))
        case "palette":
            var out: [Prop.PaletteEntry] = []
            var last = -1
            for entry in (w.isEmpty ? [] : w.split(separator: ";", omittingEmptySubsequences: false).map(String.init)) {
                guard let eq = entry.firstIndex(of: "=") else { throw WireError("not a palette entry") }
                let tok = String(entry[..<eq])
                let v = String(entry[entry.index(after: eq)...])
                guard let at = Wire.paletteOrder.firstIndex(of: tok) else { throw WireError("not a palette token") }
                try need(at > last, "palette tokens out of order")
                last = at
                if let slash = v.firstIndex(of: "/") {
                    out.append(.init(token: tok, light: try hexColor(String(v[..<slash])), dark: try hexColor(String(v[v.index(after: slash)...]))))
                } else {
                    let c = try hexColor(v)
                    out.append(.init(token: tok, light: c, dark: c))
                }
            }
            return .palette(out)
        case "text-style":
            try need(Wire.styleWords.contains(w), "not a text style")
            return .word(w)
        case "variant":
            try need(Wire.variant.contains(w), "not a button variant")
            return .word(w)
        case "enabled", "checked":
            try need(Wire.boolWords.contains(w), "not true or false")
            return .flag(w == "true")
        case "size":
            try need(Wire.barSize.contains(w), "not a bar size")
            return .word(w)
        case "present":
            try need(Wire.present.contains(w), "not a presentation")
            return .word(w)
        case "role":
            try need(Wire.role.contains(w), "not a button role")
            return .word(w)
        case "keyboard":
            try need(Wire.keyboard.contains(w), "not a keyboard")
            return .word(w)
        case "autofill":
            try need(Wire.autofill.contains(w), "not an autofill hint")
            return .word(w)
        case "lines": return .number(try number(w))
        case "submit", "indeterminate", "hidden", "selected", "secure":
            try need(w.isEmpty, "\(attr) has no value")
            return .flag(true)
        case "choices":
            try need(!w.utf8.contains(13), "a title has a CR")
            return .titles(w.isEmpty ? [] : w.split(separator: "\n", omittingEmptySubsequences: false).map(String.init))
        default: return .word(w)
        }
    }
}
