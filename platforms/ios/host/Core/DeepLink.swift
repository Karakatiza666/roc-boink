// A URL of the app's scheme (`scripts/ios.sh link --scheme NAME`) as the app's route: the rules of the macOS host
// (platforms/macos/host/Deeplink.swift), of Android (DeepLink.kt) and of Blitz, with the same vectors (tests/deeplink/cases.tsv).
// No UIKit here: ios-core-test runs it on Linux.

public enum DeepLink {
    /// The longest URL taken, in bytes.
    public static let maxBytes = 2048

    /// `NAME://posts/3?x#y` is the route `/posts/3?x#y`: the authority is the first segment. A link is untrusted input (any web page
    /// can open one), so nil for what is not a plain scheme URL: a user, a port or an address in the authority, a space, a control or
    /// replacement character, a backslash, over 2 KB.
    public static func route(_ url: String) -> String? {
        if url.utf8.count > maxBytes { return nil }
        for c in url.unicodeScalars {
            if c.properties.generalCategory == .control || c.properties.isWhitespace || c == "\u{FFFD}" || c == "\\" { return nil }
        }
        guard let split = url.range(of: "://") else { return nil }
        let scheme = url[url.startIndex..<split.lowerBound]
        let rest = url[split.upperBound...]
        guard isScheme(scheme) else { return nil }
        let end = rest.firstIndex(where: { $0 == "/" || $0 == "?" || $0 == "#" }) ?? rest.endIndex
        let authority = rest[rest.startIndex..<end]
        let tail = rest[end...]
        if authority.contains("@") || authority.contains(":") || authority.contains("[") { return nil }
        // `NAME:///about` is `/about`, never the network path `//about`.
        if authority.isEmpty { return tail.hasPrefix("/") ? String(tail) : "/" + String(tail) }
        return "/" + String(authority) + String(tail)
    }

    /// A letter, then letters, digits, `+`, `-` and `.` (ASCII).
    static func isScheme(_ s: Substring) -> Bool {
        guard let first = s.unicodeScalars.first, first.isASCII, first.properties.isAlphabetic else { return false }
        return s.unicodeScalars.allSatisfy { ($0.isASCII && ($0.properties.isAlphabetic || ("0"..."9").contains($0))) || $0 == "+" || $0 == "-" || $0 == "." }
    }

    /// At most 80 characters of a URL for a log line, a control character as `?`.
    public static func shown(_ url: String) -> String {
        String(url.prefix(80).map { $0.unicodeScalars.contains { $0.properties.generalCategory == .control } ? "?" : $0 })
    }
}
