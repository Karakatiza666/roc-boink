// The Swift wire against packages/mobile/boink_mobile.h, boink_engine.h and the vectors of tests/mobile/wire-v1.json.
import Foundation

private func group(_ header: String, _ g: String) -> [String] {
    var out: [String] = []
    let prefix = "#define BOINK_MOBILE_\(g)_"
    for line in header.split(separator: "\n") where line.hasPrefix(prefix) {
        guard let open = line.firstIndex(of: "\""), let close = line.lastIndex(of: "\""), open < close else { continue }
        out.append(String(line[line.index(after: open)..<close]).replacingOccurrences(of: "\\n", with: "\n"))
    }
    return out
}

/// BOINK_<prefix>_NAME = N in the engine header.
private func enums(_ header: String, _ prefix: String) -> [String: Int] {
    var out: [String: Int] = [:]
    for line in header.split(separator: "\n") {
        let t = line.trimmingCharacters(in: .whitespaces)
        guard t.hasPrefix("BOINK_\(prefix)_"), let eq = t.range(of: " = ") else { continue }
        let name = String(t[t.index(t.startIndex, offsetBy: "BOINK_\(prefix)_".count)..<eq.lowerBound])
        let digits = t[eq.upperBound...].prefix { $0.isNumber }
        if let n = Int(digits) { out[name] = n }
    }
    return out
}

private func number(_ header: String, _ name: String) -> Int? {
    for line in header.split(separator: "\n") where line.hasPrefix("#define BOINK_MOBILE_\(name) ") {
        var w = line.split(separator: " ")[2]
        if w.hasSuffix("u") { w = w.dropLast() }
        return w.hasPrefix("0x") ? Int(w.dropFirst(2), radix: 16) : Int(w)
    }
    return nil
}

func wireTests() {
    let mobile = readText("packages/mobile/boink_mobile.h")
    let engine = readText("platforms/macos/engine/boink_engine.h")

    test("wire: word groups are the header's") {
        same(Wire.tag, group(mobile, "TAG"), "TAG")
        same(Wire.attrNames, group(mobile, "ATTR"), "ATTR")
        same(Wire.event, group(mobile, "EVENT"), "EVENT")
        same(Wire.length, group(mobile, "LENGTH"), "LENGTH")
        same(Wire.halign, group(mobile, "HALIGN"), "HALIGN")
        same(Wire.valign, group(mobile, "VALIGN"), "VALIGN")
        same(Wire.anchorWords, group(mobile, "ANCHOR"), "ANCHOR")
        same(Wire.color, group(mobile, "COLOR"), "COLOR")
        same(Wire.styleWords, group(mobile, "STYLE"), "STYLE")
        same(Wire.variant, group(mobile, "VARIANT"), "VARIANT")
        same(Wire.barSize, group(mobile, "BARSIZE"), "BARSIZE")
        same(Wire.present, group(mobile, "PRESENT"), "PRESENT")
        same(Wire.role, group(mobile, "ROLE"), "ROLE")
        same(Wire.keyboard, group(mobile, "KEYBOARD"), "KEYBOARD")
        same(Wire.autofill, group(mobile, "AUTOFILL"), "AUTOFILL")
        same(Wire.boolWords, group(mobile, "BOOL"), "BOOL")
        same(Wire.sep, group(mobile, "SEP"), "SEP")
        same([Wire.corpusMagic], group(mobile, "CORPUS"), "CORPUS")
        same(number(mobile, "WIRE_VERSION"), Wire.version, "WIRE_VERSION")
        same(number(mobile, "RECORD_SIZE"), Wire.recordSize, "RECORD_SIZE")
        same(number(mobile, "ANIM_DURATION_MS"), Wire.animDurationMs, "ANIM_DURATION_MS")
        for (tok, light, dark) in Wire.paletteDefault {
            let t = tok.uppercased().replacingOccurrences(of: "-", with: "_")
            same(number(mobile, "PALETTE_\(t)_LIGHT"), light, "\(tok) light")
            same(number(mobile, "PALETTE_\(t)_DARK"), dark, "\(tok) dark")
        }
    }

    test("wire: record codes are the engine header's") {
        let mine: [String: Int] = ["TEMPLATE": Wire.template, "PROTO": Wire.proto, "ATTRDEF": Wire.attrdef, "HANDLER": Wire.handler, "SLOT": Wire.slot, "CLONE": Wire.clone,
            "TEXT": Wire.text, "ATTR": Wire.attr, "PROP": Wire.prop, "BOOL": Wire.bool, "STYLE": Wire.style, "SUB": Wire.sub, "UNSUB": Wire.unsub, "MOVE": Wire.move,
            "REMOVE": Wire.remove, "INTRO": Wire.intro, "LEAVE": Wire.leave, "REVIVE": Wire.revive, "FLIP": Wire.flip, "LAZY": Wire.lazy, "TIMER": Wire.timer, "TIMER_CANCEL": Wire.timerCancel]
        same(enums(engine, "OP"), mine, "ops")
        same(enums(engine, "PROTO"), ["ELEMENT": Wire.element, "TEXT": Wire.textNode, "HOLE_TEXT": Wire.holeText, "ANCHOR": Wire.anchor, "SUB": Wire.subNode], "proto kinds")
        same(enums(engine, "ATTR"), ["STATIC": Wire.staticAttr, "ATTR": Wire.holeAttr, "PROP": Wire.holeProp, "BOOL": Wire.holeBool, "STYLE": Wire.holeStyle], "attr codes")
        same(Set(enums(engine, "SLOT").values), Wire.slotKinds, "slot kinds")
    }

    test("wire: wire-v1.json vectors decode as the Python reference") {
        let wire = try J.parse(readText("tests/mobile/wire-v1.json"))
        let els = wire["elements"]!.array
        same(els.map { $0["tag"]!.string! }, Wire.elements.map { $0.tag }, "element tags")
        for (e, m) in zip(els, Wire.elements) {
            same(e["attrs"]!.array.map { $0.string! }, m.attrs, "attrs of \(m.tag)")
            same(e["events"]!.array.map { $0.string! }, m.events, "events of \(m.tag)")
        }
        same(wire["globals"]!.array.map { $0.string! }, Wire.globals, "globals")
        let vectors = wire["vectors"]!.array
        check(vectors.count > 20, "vectors: \(vectors.count)")
        for (k, v) in vectors.enumerated() {
            let what = "vector \(k) (\(v["tag"]!.string!) \(v["attr"]!.string!) \(v["wire"]!.string!))"
            do {
                let got = try Props.decode(tag: v["tag"]!.string!, attr: v["attr"]!.string!, v["wire"]!.string!)
                check(v["error"] == nil, "\(what): no error, want \(String(describing: v["error"]))")
                if let want = v["value"] { check(got.json == want, "\(what): got \(J.write(got.json)), want \(J.write(want))") }
            } catch let e as WireError {
                same(e.message, v["error"]?.string ?? "(no error)", what)
            }
        }
    }

    test("wire: the values of a slider are the Python reference's") {
        let rows = try J.parse(readText("tests/mobile/wire-v1.json"))["slider"]!.array
        check(rows.count > 15, "slider rows: \(rows.count)")
        for r in rows {
            let range = Props.SliderRange(min: r["min"]?.string, max: r["max"]?.string, step: r["step"]?.string)
            same(range.text(range.of(r["value"]?.string)), r["sent"]!.string!, J.write(r))
        }
    }

    test("wire: the drawn part of a progress is the Python reference's") {
        let rows = try J.parse(readText("tests/mobile/wire-v1.json"))["progress"]!.array
        check(rows.count > 20, "progress rows: \(rows.count)")
        for r in rows {
            let got = Props.fraction(r["value"]?.string, of: r["max"]?.string)
            same(J.int(Int64((got * 1000).rounded())), r["permille"]!, "\(J.write(r["value"]!)) of \(J.write(r["max"]!))")
        }
    }
}
