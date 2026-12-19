// The JSON of tests/mobile/parity.py state.jsonl: sorted keys, no spaces, UTF-8 kept (json.dumps ensure_ascii=False).
// Strings compare by code point, as Python's `str` does; Swift's `String` order is not that.

public indirect enum J: Equatable {
    case null
    case bool(Bool)
    case int(Int64)
    case uint(UInt64)
    case double(Double)
    case str(String)
    case arr([J])
    case obj([(String, J)])

    public static func == (a: J, b: J) -> Bool { write(a) == write(b) }

    // ------------------------------------------------------------ order

    /// Python's order of lists of numbers and strings: element by element, by code point or by value.
    public static func less(_ a: J, _ b: J) -> Bool { compare(a, b) < 0 }

    static func compare(_ a: J, _ b: J) -> Int {
        switch (a, b) {
        case (.str(let x), .str(let y)): return compareStrings(x, y)
        case (.arr(let x), .arr(let y)):
            for i in 0..<min(x.count, y.count) {
                let c = compare(x[i], y[i])
                if c != 0 { return c }
            }
            return x.count < y.count ? -1 : (x.count > y.count ? 1 : 0)
        default:
            guard let x = wide(a), let y = wide(b) else { return 0 }
            return x < y ? -1 : (x > y ? 1 : 0)
        }
    }

    /// A number as a pair that orders signed and unsigned values together.
    private static func wide(_ j: J) -> (Int, UInt64)? {
        switch j {
        case .int(let v): return v < 0 ? (-1, UInt64(bitPattern: v)) : (0, UInt64(v))
        case .uint(let v): return (0, v)
        default: return nil
        }
    }

    public static func compareStrings(_ a: String, _ b: String) -> Int {
        var x = a.unicodeScalars.makeIterator()
        var y = b.unicodeScalars.makeIterator()
        while true {
            switch (x.next(), y.next()) {
            case (nil, nil): return 0
            case (nil, _): return -1
            case (_, nil): return 1
            case (let p?, let q?):
                if p.value != q.value { return p.value < q.value ? -1 : 1 }
            }
        }
    }

    // ------------------------------------------------------------ write

    public static func write(_ v: J) -> String {
        var out = ""
        put(&out, v)
        return out
    }

    private static func put(_ out: inout String, _ v: J) {
        switch v {
        case .null: out += "null"
        case .bool(let b): out += b ? "true" : "false"
        case .int(let n): out += String(n)
        case .uint(let n): out += String(n)
        case .double(let d): out += String(d)
        case .str(let s): str(&out, s)
        case .obj(let kv):
            out += "{"
            let sorted = kv.sorted { compareStrings($0.0, $1.0) < 0 }
            for (i, e) in sorted.enumerated() {
                if i > 0 { out += "," }
                str(&out, e.0)
                out += ":"
                put(&out, e.1)
            }
            out += "}"
        case .arr(let xs):
            out += "["
            for (i, x) in xs.enumerated() {
                if i > 0 { out += "," }
                put(&out, x)
            }
            out += "]"
        }
    }

    private static func str(_ out: inout String, _ s: String) {
        out += "\""
        for u in s.unicodeScalars {
            switch u {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            case "\t": out += "\\t"
            case "\u{08}": out += "\\b"
            case "\u{0c}": out += "\\f"
            default:
                if u.value < 0x20 {
                    let h = String(u.value, radix: 16)
                    out += "\\u" + String(repeating: "0", count: 4 - h.count) + h
                } else {
                    out.unicodeScalars.append(u)
                }
            }
        }
        out += "\""
    }

    // ------------------------------------------------------------ read

    /// A small JSON reader for the test files (numbers that have no dot or exponent stay integers).
    public static func parse(_ text: String) throws -> J {
        var p = Reader(Array(text.utf8))
        let v = try p.value()
        p.space()
        try need(p.at == p.b.count, "json: text after the value")
        return v
    }

    private struct Reader {
        let b: [UInt8]
        var at = 0
        init(_ b: [UInt8]) { self.b = b }

        mutating func space() { while at < b.count, b[at] == 32 || b[at] == 10 || b[at] == 13 || b[at] == 9 { at += 1 } }

        mutating func value() throws -> J {
            space()
            try need(at < b.count, "json: end of text")
            switch b[at] {
            case UInt8(ascii: "{"):
                at += 1
                var kv: [(String, J)] = []
                space()
                if b[at] == UInt8(ascii: "}") { at += 1; return .obj(kv) }
                while true {
                    space()
                    let k = try string()
                    space()
                    try need(b[at] == UInt8(ascii: ":"), "json: colon")
                    at += 1
                    kv.append((k, try value()))
                    space()
                    if b[at] == UInt8(ascii: ",") { at += 1; continue }
                    try need(b[at] == UInt8(ascii: "}"), "json: brace")
                    at += 1
                    return .obj(kv)
                }
            case UInt8(ascii: "["):
                at += 1
                var xs: [J] = []
                space()
                if b[at] == UInt8(ascii: "]") { at += 1; return .arr(xs) }
                while true {
                    xs.append(try value())
                    space()
                    if b[at] == UInt8(ascii: ",") { at += 1; continue }
                    try need(b[at] == UInt8(ascii: "]"), "json: bracket")
                    at += 1
                    return .arr(xs)
                }
            case UInt8(ascii: "\""): return .str(try string())
            case UInt8(ascii: "t"): at += 4; return .bool(true)
            case UInt8(ascii: "f"): at += 5; return .bool(false)
            case UInt8(ascii: "n"): at += 4; return .null
            default:
                let s = at
                while at < b.count, "+-0123456789.eE".utf8.contains(b[at]) { at += 1 }
                let t = String(decoding: b[s..<at], as: UTF8.self)
                if let n = Int64(t) { return .int(n) }
                if let n = UInt64(t) { return .uint(n) }
                guard let d = Double(t) else { throw WireError("json: number \(t)") }
                return .double(d)
            }
        }

        mutating func string() throws -> String {
            try need(b[at] == UInt8(ascii: "\""), "json: string")
            at += 1
            var out: [UInt8] = []
            while b[at] != UInt8(ascii: "\"") {
                if b[at] == UInt8(ascii: "\\") {
                    at += 1
                    switch b[at] {
                    case UInt8(ascii: "n"): out.append(10)
                    case UInt8(ascii: "t"): out.append(9)
                    case UInt8(ascii: "r"): out.append(13)
                    case UInt8(ascii: "b"): out.append(8)
                    case UInt8(ascii: "f"): out.append(12)
                    case UInt8(ascii: "u"):
                        var code = UInt32(String(decoding: b[(at + 1)...(at + 4)], as: UTF8.self), radix: 16) ?? 0xFFFD
                        at += 4
                        if code >= 0xD800 && code < 0xDC00, b[at + 1] == UInt8(ascii: "\\"), b[at + 2] == UInt8(ascii: "u") {
                            let lo = UInt32(String(decoding: b[(at + 3)...(at + 6)], as: UTF8.self), radix: 16) ?? 0xFFFD
                            code = 0x10000 + ((code - 0xD800) << 10) + (lo - 0xDC00)
                            at += 6
                        }
                        out.append(contentsOf: Array(String(Unicode.Scalar(code) ?? "\u{FFFD}").utf8))
                    default: out.append(b[at])
                    }
                    at += 1
                } else {
                    out.append(b[at])
                    at += 1
                }
            }
            at += 1
            return String(decoding: out, as: UTF8.self)
        }
    }
}
