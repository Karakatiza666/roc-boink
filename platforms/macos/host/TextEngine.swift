// The text engine of core `TextRaster` (`boink_text` of boink_engine.h): one line of text in a font of
// the system or of the app, drawn into the pixels of the engine. AppKit's string drawing is Core Text
// with the fonts for characters that the font has not, and with colours for emoji. UIKit has the same
// functions under other names, so the iOS host compiles this file too. The engine calls the four
// functions on one thread of its own.

#if canImport(AppKit)
import AppKit
#else
import UIKit
#endif
import BoinkEngine

#if !canImport(AppKit)
typealias NSColor = UIColor
typealias NSFont = UIFont
typealias NSFontDescriptor = UIFontDescriptor
#endif

enum TextEngine {
    /// The fonts of the app by their family, in lower case.
    private static var added: [String: NSFontDescriptor] = [:]

    static var table: boink_text {
        boink_text(
            add: { family, familyLen, bytes, len in
                autoreleasepool {
                    guard let family, let bytes else { return 0 }
                    return TextEngine.add(TextEngine.string(family, familyLen), Data(bytes: bytes, count: len)) ? 1 : 0
                }
            },
            metrics: { font, ascent, descent in
                autoreleasepool {
                    guard let font, let ascent, let descent else { return 0 }
                    let f = TextEngine.font(font.pointee)
                    ascent.pointee = Float(f.ascender)
                    descent.pointee = Float(-f.descender)
                    return 1
                }
            },
            measure: { font, text, len, advance in
                autoreleasepool {
                    guard let font, let advance else { return 0 }
                    let words = TextEngine.string(text, len)
                    if let between = words.firstIndex(of: "\u{1}") {
                        advance.pointee = TextEngine.kerning(font.pointee, words[..<between] + words[words.index(after: between)...])
                    } else {
                        advance.pointee = Float(TextEngine.line(font.pointee, text, len).size().width)
                    }
                    return 1
                }
            },
            draw: { font, text, len, x, y, rgba, w, h in
                autoreleasepool {
                    guard let font, let rgba, let space = CGColorSpace(name: CGColorSpace.sRGB),
                        let c = CGContext(data: rgba, width: Int(w), height: Int(h), bitsPerComponent: 8, bytesPerRow: 4 * Int(w), space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
                    else { return 0 }
                    // Smoothing for a screen makes the glyphs thicker.
                    c.setShouldSmoothFonts(false)
                    let line = TextEngine.line(font.pointee, text, len)
                    // Without `usesLineFragmentOrigin` the origin of the rectangle is on the baseline.
                    #if canImport(AppKit)
                    NSGraphicsContext.saveGraphicsState()
                    NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: false)
                    line.draw(with: CGRect(x: CGFloat(x), y: CGFloat(h) - CGFloat(y), width: 1e6, height: 1e6), options: [])
                    NSGraphicsContext.restoreGraphicsState()
                    #else
                    // UIKit draws with y down.
                    c.translateBy(x: 0, y: CGFloat(h))
                    c.scaleBy(x: 1, y: -1)
                    UIGraphicsPushContext(c)
                    line.draw(with: CGRect(x: CGFloat(x), y: CGFloat(y), width: 1e6, height: 1e6), options: [], context: nil)
                    UIGraphicsPopContext()
                    #endif
                    return 1
                }
            })
    }

    private static func string(_ p: UnsafePointer<UInt8>?, _ len: Int) -> String {
        String(decoding: UnsafeBufferPointer(start: p, count: p == nil ? 0 : len), as: UTF8.self)
    }

    private static func line(_ f: boink_font, _ text: UnsafePointer<UInt8>?, _ len: Int) -> NSAttributedString {
        NSAttributedString(string: string(text, len), attributes: [.font: font(f), .foregroundColor: NSColor.white])
    }

    /// The width of a pair less its width without kerning. A ligature of the pair does not count.
    private static func kerning(_ f: boink_font, _ pair: Substring) -> Float {
        let line = NSMutableAttributedString(string: String(pair), attributes: [.font: font(f), .ligature: 0])
        let width = Double(line.size().width)
        // 0 turns the kerning of the font off.
        line.addAttribute(.kern, value: 0, range: NSRange(location: 0, length: line.length))
        return Float(width - Double(line.size().width))
    }

    private typealias Describe = @convention(c) (UnsafeRawPointer) -> UnsafeMutableRawPointer?

    static func add(_ family: String, _ data: Data) -> Bool {
        // A function of Core Text, which AppKit and UIKit load. A CTFontDescriptor is an NSFontDescriptor
        // and a UIFontDescriptor.
        let bytes = data as NSData
        guard let describe = systemSymbol("CTFontManagerCreateFontDescriptorFromData").map({ unsafeBitCast($0, to: Describe.self) }),
            let made = withExtendedLifetime(bytes, { describe(Unmanaged.passUnretained(bytes).toOpaque()) })
        else { return false }
        added[family.lowercased()] = Unmanaged<NSFontDescriptor>.fromOpaque(made).takeRetainedValue()
        return true
    }

    /// The first family of the CSS list that is there, else the font of the system.
    static func font(_ f: boink_font) -> NSFont {
        let size = CGFloat(f.px)
        let weight = NSFont.Weight(rawValue: CGFloat(weightOf(f.weight)))
        for word in string(f.family, f.family_len).split(separator: ",") {
            let name = word.trimmingCharacters(in: CharacterSet(charactersIn: " \t\"'"))
            if let own = added[name.lowercased()], let font = made(own, size) { return font.font }
            switch name.lowercased() {
            case "sans-serif", "system-ui", "ui-sans-serif", "-apple-system": return NSFont.systemFont(ofSize: size, weight: weight)
            case "monospace", "ui-monospace": return NSFont.monospacedSystemFont(ofSize: size, weight: weight)
            case "serif", "ui-serif": return designed(.serif, size, weight)
            case "ui-rounded": return designed(.rounded, size, weight)
            default: break
            }
            let asked = NSFontDescriptor(fontAttributes: [.family: name, .traits: [NSFontDescriptor.TraitKey.weight: NSNumber(value: Double(weight.rawValue))]])
            // The system gives another font for a family that it has not.
            if let found = made(asked, size), found.family.lowercased() == name.lowercased() { return found.font }
        }
        return NSFont.systemFont(ofSize: size, weight: weight)
    }

    private static func designed(_ design: NSFontDescriptor.SystemDesign, _ size: CGFloat, _ weight: NSFont.Weight) -> NSFont {
        let system = NSFont.systemFont(ofSize: size, weight: weight)
        return system.fontDescriptor.withDesign(design).flatMap { made($0, size)?.font } ?? system
    }

    /// The font of a descriptor and its family. UIKit always gives one.
    private static func made(_ descriptor: NSFontDescriptor, _ size: CGFloat) -> (font: NSFont, family: String)? {
        #if canImport(AppKit)
        return NSFont(descriptor: descriptor, size: size).map { ($0, $0.familyName ?? "") }
        #else
        let font = UIFont(descriptor: descriptor, size: size)
        return (font, font.familyName)
        #endif
    }

    /// A CSS weight on the scale of AppKit, with straight lines between its nine names.
    static func weightOf(_ css: UInt32) -> Double {
        let steps: [Double] = [-0.8, -0.8, -0.6, -0.4, 0, 0.23, 0.3, 0.4, 0.56, 0.62, 0.62]
        let at = Double(min(css, 1000)) / 100
        let i = min(Int(at), 9)
        return steps[i] + (steps[i + 1] - steps[i]) * (at - Double(i))
    }
}
