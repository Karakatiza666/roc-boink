// URL schemes for deep links (RT13, `boink build --url-scheme=NAME`): the mapping of a scheme
// URL to the app's route. The same rules as the Blitz host's (platforms/blitz/host/src/
// deeplink.rs) and the same test vectors (tests/deeplink/cases.tsv; `scripts/macos.sh deeplink`).
//
// `NAME://posts/3?x#y` is the route `/posts/3?x#y`: the authority is the first segment. A deep
// link is untrusted input (any web page can open one), so what is not a plain scheme URL is
// dropped, with a log line: a user, a port or an address in the authority, a space, a control
// character or a replacement character (invalid UTF-8) anywhere, a backslash, over 2 KB. The
// route goes through `Route.parse` like any URL; it never reaches `Router.load!`.
//
// No AppKit here: the file is compiled alone by the unit test (`deeplink-test/main.swift`).

import Foundation

enum Deeplink {
    /// The longest URL taken, in bytes.
    static let maxLength = 2048

    /// The route of the scheme URL, or why it is dropped. A URL that is not `SCHEME://...` is
    /// dropped too: a `/path` route is the caller's.
    static func map(_ url: String) -> Result<String, Dropped> {
        if url.utf8.count > maxLength { return .failure(Dropped("over 2048 bytes")) }
        for c in url.unicodeScalars {
            if c.properties.generalCategory == .control || c.properties.isWhitespace || c == "\u{FFFD}" || c == "\\" {
                return .failure(Dropped("a space, a control character, a backslash or invalid UTF-8"))
            }
        }
        guard let split = url.range(of: "://") else { return .failure(Dropped("not a scheme URL")) }
        let scheme = url[url.startIndex..<split.lowerBound]
        let rest = url[split.upperBound...]
        guard isScheme(scheme) else { return .failure(Dropped("not a scheme URL")) }
        let end = rest.firstIndex(where: { $0 == "/" || $0 == "?" || $0 == "#" }) ?? rest.endIndex
        let authority = rest[rest.startIndex..<end]
        let tail = rest[end...]
        if authority.contains("@") || authority.contains(":") || authority.contains("[") {
            return .failure(Dropped("a user, a port or an address in the authority"))
        }
        if authority.isEmpty {
            // `NAME:///about` is `/about`, never the network path `//about`.
            return .success(tail.hasPrefix("/") ? String(tail) : "/" + String(tail))
        }
        return .success("/" + String(authority) + String(tail))
    }

    /// A letter, then letters, digits, `+`, `-` and `.` (ASCII).
    static func isScheme(_ s: Substring) -> Bool {
        guard let first = s.unicodeScalars.first, first.isASCII, first.properties.isAlphabetic else { return false }
        return s.unicodeScalars.allSatisfy { ($0.isASCII && ($0.properties.isAlphabetic || ("0"..."9").contains($0))) || $0 == "+" || $0 == "-" || $0 == "." }
    }

    /// The route of a URL the system opened (`application(_:open:)`), or nil with a log line.
    static func route(_ url: String) -> String? {
        switch map(url) {
        case .success(let route): return route
        case .failure(let why):
            FileHandle.standardError.write(Data("[host] deep link dropped (\(why.reason)): \(shown(url))\n".utf8))
            return nil
        }
    }

    /// At most 80 characters of a URL for a log line, a control character as `?`.
    static func shown(_ url: String) -> String {
        String(url.prefix(80).map { $0.unicodeScalars.contains { $0.properties.generalCategory == .control } ? "?" : $0 })
    }

    struct Dropped: Error {
        let reason: String
        init(_ reason: String) { self.reason = reason }
    }
}
