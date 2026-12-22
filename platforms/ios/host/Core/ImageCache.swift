// The rules and the disk cache of remote images (`<image src>`), with no UIKit, so ios-core-test covers them on Linux. The same
// rules as ImageStore.kt and imageSample on Android. Views of it: Render/Remote.swift.
import Foundation

public enum ImageRules {
    /// The largest response that is taken.
    public static let maxBytes = 16 << 20
    static let maxSide = 4096.0

    /// The URL of `src`, or nil when it is not an http or https URL.
    public static func remoteURL(_ src: String) -> URL? {
        guard let url = URL(string: src), let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https", url.host != nil else { return nil }
        return url
    }

    /// `src` as a log may show it: scheme, host and path, with no user, query or fragment; any other scheme is not shown.
    public static func loggedURL(_ src: String) -> String {
        let lower = src.lowercased()
        guard lower.hasPrefix("http://") || lower.hasPrefix("https://") else { return "(not an http URL)" }
        let bare = src.prefix { $0 != "?" && $0 != "#" }
        guard let start = bare.range(of: "://")?.upperBound else { return String(bare) }
        let end = bare[start...].firstIndex(of: "/") ?? bare.endIndex
        guard let at = bare[start..<end].lastIndex(of: "@") else { return String(bare) }
        return String(bare[..<start]) + String(bare[bare.index(after: at)...])
    }

    /// The log line of a load of `src`, or nil in a release build, which logs no image URL. `what` may quote the URL.
    public static func logLine(debug: Bool, _ src: String, _ what: String) -> String? {
        if !debug { return nil }
        let shown = loggedURL(src)
        let text = src.isEmpty ? what : what.replacingOccurrences(of: src, with: shown)
        return "boink image: \(shown): " + String(text.prefix { $0 != "?" && $0 != "#" })
    }

    /// A response with this `Cache-Control` is not written to the disk.
    public static func noStore(_ cacheControl: String?) -> Bool { cacheControl?.lowercased().contains("no-store") ?? false }

    /// The largest side, in pixels, to decode a `width` x `height` image to, so that it keeps the pixels that a box of
    /// `boxWidth` x `boxHeight` shows (nil: no limit on that side). Never more than the image has, or than 4096.
    public static func decodeSide(width: Int, height: Int, boxWidth: Double?, boxHeight: Double?) -> Int {
        var scale = 1.0
        if let boxWidth { scale = min(scale, boxWidth / Double(width)) }
        if let boxHeight { scale = min(scale, boxHeight / Double(height)) }
        return max(1, Int(min((Double(max(width, height)) * scale).rounded(.up), maxSide)))
    }

    /// The file name of a URL: two FNV-1a hashes of its bytes, from two starts.
    public static func fileName(_ url: String) -> String {
        var a: UInt64 = 0xcbf2_9ce4_8422_2325
        var b: UInt64 = 0x6c62_272e_07bb_0142
        for byte in url.utf8 {
            a = (a ^ UInt64(byte)) &* 0x0000_0100_0000_01b3
            b = (b ^ UInt64(byte)) &* 0x0000_0100_0000_01b3
        }
        return String(a, radix: 16) + "-" + String(b, radix: 16)
    }
}

/// The bytes of URLs in `dir`, at most `maxTotal` bytes; the oldest use goes first. A cache that cannot be written is only no cache.
public struct ImageDisk: Sendable {
    public let dir: URL
    public let maxTotal: Int

    public init(dir: URL, maxTotal: Int = 50 << 20) {
        self.dir = dir
        self.maxTotal = maxTotal
    }

    private func file(_ url: String) -> URL { dir.appendingPathComponent(ImageRules.fileName(url)) }

    public func read(_ url: String) -> Data? {
        let file = file(url)
        guard let data = try? Data(contentsOf: file) else { return nil }
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: file.path)
        return data
    }

    public func write(_ url: String, _ data: Data) {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        guard (try? data.write(to: file(url), options: .atomic)) != nil else { return }
        trim()
    }

    /// The bytes of `url` were not an image: the next load asks the server again.
    public func drop(_ url: String) { try? FileManager.default.removeItem(at: file(url)) }

    private func trim() {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
        var files: [(path: String, size: Int, used: Date)] = []
        for name in names {
            let path = dir.appendingPathComponent(name).path
            guard let a = try? FileManager.default.attributesOfItem(atPath: path) else { continue }
            files.append((path, (a[.size] as? Int) ?? 0, (a[.modificationDate] as? Date) ?? .distantPast))
        }
        var total = files.reduce(0) { $0 + $1.size }
        for f in files.sorted(by: { $0.used < $1.used }) {
            if total <= maxTotal { break }
            total -= f.size
            try? FileManager.default.removeItem(atPath: f.path)
        }
    }
}
