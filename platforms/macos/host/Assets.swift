// From roc-native-macos 1b4142f6f5ceea9915662bfb3568bdb12b0230c9, UPL 1.0 (see platforms/macos/LICENSE-UPL)
// Assets: the files an app ships in its `assets/` directory, found by name, and the view
// that draws one of them or a picked file.

import AppKit
import CoreText

// MARK: - Finding an asset

/// An app's assets are the files of the `assets/` directory beside its
/// `main.roc`. `macos.roc build` copies them into
/// `<name>.app/Contents/Resources/assets/`, and beside the bare program it
/// builds (`.macos/assets/`); `scripts/build.roc` leaves a repository
/// example's program beside its own. The host looks, in order, in
///
/// 1. `ROC_ASSETS`, when it is set: a program run away from its assets (the
///    release tests run bare programs from one directory);
/// 2. `Contents/Resources/assets` of the `.app` the program is in;
/// 3. `assets/` beside the program;
/// 4. for a bare program, `assets/` of the current directory: `roc main.roc`
///    builds its program in Roc's cache, away from `main.roc`, and runs it
///    in the directory it was started from.
///
/// An asset is read when a view first shows it, on the main thread, and an
/// image is kept by name for the life of the process. A missing asset, or a
/// file AppKit cannot read as an image, is a fatal error naming it.
enum Assets {
    /// The directories looked in, in order.
    static let searched: [String] = {
        if let dir = ProcessInfo.processInfo.environment["ROC_ASSETS"] { return [dir] }
        let program = Bundle.main.executablePath.flatMap(resolved) ?? "."
        let dir = String(program[..<(program.lastIndex(of: "/") ?? program.endIndex)])
        let inApp = dir.hasSuffix(".app/Contents/MacOS")
        return inApp ? ["\(dir.dropLast("MacOS".count))Resources/assets", "\(dir)/assets"] : ["\(dir)/assets", "assets"]
    }()

    /// The first of `searched` that is a directory, if any, resolved.
    static let directory: String? = searched.lazy.compactMap(resolved).first { kind($0) == 0o040000 }

    private static var images: [String: NSImage] = [:]

    /// The file an asset name stands for. A name is a path inside `assets/`
    /// (`logo.png`, `icons/star.pdf`), never outside it.
    static func path(_ name: String) -> String {
        switch lookup(name) {
        case .found(let path): return path
        case .missing(let why): fatal(why)
        }
    }

    /// Where an asset name leads: the file, or why there is none, for a
    /// caller that reports it rather than stopping (`Audio`'s `LoadAsset`).
    enum Lookup { case found(String), missing(String) }

    static func lookup(_ name: String) -> Lookup {
        let parts = name.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        if name.isEmpty || parts.contains(where: { $0.isEmpty || $0 == "." || $0 == ".." }) {
            return .missing("asset \"\(name)\" is not a name inside the app's assets/ directory (such as logo.png or icons/star.pdf)")
        }
        guard let directory else {
            let looked = ProcessInfo.processInfo.environment["ROC_ASSETS"].map { ["ROC_ASSETS=\($0)"] } ?? searched
            return .missing("asset \"\(name)\": the app has no assets directory (looked in \(looked.joined(separator: ", "))). Run the program from the app's directory, which holds assets/ beside src/, or set ROC_ASSETS to the app's assets directory.")
        }
        let path = "\(directory)/\(name)"
        guard kind(path) == 0o100000 else {
            return .missing("asset \"\(name)\" is not in the app's assets (\(directory)). Put it in the app's assets/ directory, beside src/.")
        }
        return .found(path)
    }

    /// An image asset, read once.
    static func image(_ name: String) -> NSImage {
        if let image = images[name] { return image }
        let file = path(name)
        guard let image = NSImage(contentsOfFile: file), image.isDrawable else {
            fatal("asset \"\(name)\" is not an image AppKit can read (\(file))")
        }
        images[name] = image
        return image
    }

    /// An absolute path with no symbolic links, `.` or `..`, or nil if
    /// nothing is there.
    private static func resolved(_ path: String) -> String? {
        guard let real = realpath(path, nil) else { return nil }
        defer { free(real) }
        return String(cString: real)
    }

    /// The `S_IFMT` bits of what is at `path` (POSIX <sys/stat.h>:
    /// `0o040000` a directory, `0o100000` a regular file), or 0 if nothing.
    private static func kind(_ path: String) -> UInt16 {
        var info = stat()
        return stat(path, &info) == 0 ? info.st_mode & 0o170000 : 0
    }
}

// MARK: - Fonts

extension Assets {
    /// Registers every TTF and OTF file of `assets/fonts/` for this process, at the first
    /// `face` the app shows.
    private static let registeredFonts: Void = {
        guard let directory else { return }
        let folder = "\(directory)/fonts"
        for name in (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? [] {
            let lower = name.lowercased()
            guard lower.hasSuffix(".ttf") || lower.hasSuffix(".otf") else { continue }
            let url = NSURL(fileURLWithPath: "\(folder)/\(name)") as CFURL
            if !CTFontManagerRegisterFontsForURL(url, .process, nil) {
                fputs("boink-macos: Core Text does not register the font file assets/fonts/\(name)\n", __stderrp)
            }
        }
    }()

    private static var unknownFonts: Set<String> = []

    /// The font of the PostScript name `name` among the app's and the system's, or nil (logged
    /// once for a name).
    static func font(_ name: String, size: CGFloat) -> NSFont? {
        _ = registeredFonts
        if let font = NSFont(name: name, size: size) { return font }
        if unknownFonts.insert(name).inserted {
            fputs("boink-macos: no font has the PostScript name \"\(name)\" (a face of assets/fonts/): the system font is used\n", __stderrp)
        }
        return nil
    }
}

// MARK: - The view

private extension NSImage {
    /// AppKit read it as an image with a size. Not on `Picture`: it is asked off the main thread too.
    var isDrawable: Bool { isValid && size.width > 0 && size.height > 0 }
}

/// `ui-asset-image`: an image from the app's assets (`asset`) or of a file (`src`, a
/// `file://` URL of `file_url!`), drawn in its frame; `src` wins.
/// Its natural size is the image's size in points. With only one side
/// bound it keeps the image's aspect ratio (a constraint at 760, above the
/// 750 the view hugs and resists with); `scaling` decides how it fits a
/// frame of another shape. `aria-label` names it to VoiceOver; without one it is
/// decorative and VoiceOver skips it.
final class Picture: NSView {
    private var asset = ""
    private var src = ""
    private(set) var image: NSImage?
    private var aspect: NSLayoutConstraint?
    var scaling = "fit" { didSet { needsDisplay = true } }

    init() {
        super.init(frame: .zero)
        setContentHuggingPriority(.init(750), for: .horizontal)
        setContentHuggingPriority(.init(750), for: .vertical)
        setContentCompressionResistancePriority(.init(750), for: .horizontal)
        setContentCompressionResistancePriority(.init(750), for: .vertical)
        setAccessibilityElement(false)
        setAccessibilityRole(.image)
    }

    required init?(coder: NSCoder) { fatal("Picture is not archived") }

    /// Show the asset `name`, unless the view has a `src`.
    func show(asset name: String) {
        asset = name
        if src.isEmpty { showAsset() }
    }

    /// Show the file of the URL `url`, read off the main thread; empty: the asset again. A
    /// URL that is not `file://`, or a file that is no image, shows nothing and is logged.
    func show(src url: String) {
        if url == src { return }
        src = url
        if url.isEmpty { return showAsset() }
        display(nil)
        guard url.hasPrefix("file://") else {
            fputs("boink-macos: asset-image src \"\(url)\" is not a file:// URL (file_url! gives one)\n", __stderrp)
            return
        }
        // `file_url!` does not percent-encode the path, so it is not parsed as a URL.
        let file = URL(fileURLWithPath: String(url.dropFirst("file://".count)))
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let loaded = NSImage(contentsOf: file).flatMap { $0.isDrawable ? $0 : nil }
            DispatchQueue.main.async {
                // A later `src` may have replaced this one while the file was read.
                guard let self, self.src == url else { return }
                if loaded == nil {
                    fputs("boink-macos: asset-image src \"\(url)\" is not an image AppKit can read\n", __stderrp)
                }
                self.display(loaded)
            }
        }
    }

    private func showAsset() {
        display(asset.isEmpty ? nil : Assets.image(asset))
    }

    private func display(_ image: NSImage?) {
        if image === self.image { return }
        self.image = image
        aspect?.isActive = false
        aspect = nil
        if let image {
            let ratio = image.size.width / image.size.height
            aspect = widthAnchor.constraint(equalTo: heightAnchor, multiplier: ratio)
            aspect?.priority = .init(760)
            aspect?.isActive = true
            appkitCount("constraints")
        }
        invalidateIntrinsicContentSize()
        needsDisplay = true
    }

    /// Name the image to VoiceOver, or (empty) leave it out as decorative.
    func label(_ text: String) {
        setAccessibilityLabel(text.isEmpty ? nil : text)
        setAccessibilityElement(!text.isEmpty)
    }

    override var intrinsicContentSize: NSSize {
        image?.size ?? NSSize(width: NSView.noIntrinsicMetric, height: NSView.noIntrinsicMetric)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let image else { return }
        let size = image.size
        let box = bounds
        var width = size.width
        var height = size.height
        switch scaling {
        case "stretch":
            width = box.width
            height = box.height
        case "fit", "fill":
            let across = box.width / size.width
            let down = box.height / size.height
            let factor = scaling == "fill" ? max(across, down) : min(across, down)
            width = size.width * factor
            height = size.height * factor
        default:  // original
            break
        }
        let rect = NSRect(x: box.origin.x + (box.width - width) / 2, y: box.origin.y + (box.height - height) / 2, width: width, height: height)
        NSBezierPath(rect: box).addClip()
        image.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    }

    /// The image's size in pixels, from its first bitmap (a PDF has none,
    /// and answers its size in points).
    var pixels: (Int, Int) {
        guard let image else { return (0, 0) }
        if let rep = image.representations.first, rep.pixelsWide > 0 { return (rep.pixelsWide, rep.pixelsHigh) }
        return (Int(image.size.width), Int(image.size.height))
    }
}

extension Host {
    /// The words of an image's `scaling` attribute.
    static func imageScaling(_ word: String) -> String {
        switch word {
        case "fit", "fill", "stretch", "original": return word
        default: fatal("image scaling \(word) is not fit, fill, stretch or original")
        }
    }
}
