// The phone effects of `Mobile` (packages/mobile/Mobile.roc): `boink:` URLs of the `load` ask, and the app state.
// The Kotlin twin is platforms/android/host/core Phone.kt.

public enum PhoneCommand: Equatable, Sendable {
    public enum Haptic: String, Sendable { case tap, success, warning, error }

    case share(String), copy(String), haptic(Haptic)

    public static let scheme = "boink:"

    /// "boink:share:TEXT", "boink:copy:TEXT", "boink:haptic:KIND"; nil for anything else.
    public init?(url: String) {
        guard url.hasPrefix(Self.scheme) else { return nil }
        let rest = url.dropFirst(Self.scheme.count)
        guard let colon = rest.firstIndex(of: ":") else { return nil }
        let arg = String(rest[rest.index(after: colon)...])
        switch rest[..<colon] {
        case "share": self = .share(arg)
        case "copy": self = .copy(arg)
        case "haptic":
            guard let kind = Haptic(rawValue: arg) else { return nil }
            self = .haptic(kind)
        default: return nil
        }
    }

    /// The log line: no text of the app.
    public var log: String {
        switch self {
        case .share(let text): "phone: share, \(text.count) chars"
        case .copy(let text): "phone: copy, \(text.count) chars"
        case .haptic(let kind): "phone: haptic \(kind.rawValue)"
        }
    }
}

/// What each `<boink:media feature="app-state">` subscription was told last.
public struct AppStateSubs {
    private var told: [Mirror.SubKey: Bool] = [:]

    public init() {}

    /// The subscriptions to tell now, in mount order: the new ones and those that were told the other state.
    public mutating func due(_ mirror: Mirror, background: Bool) -> [(block: UInt64, sub: Int)] {
        let subs = mirror.appStateSubs()
        told = told.filter { subs.contains($0.key) }
        let due = subs.filter { told[$0] != background }
        for key in due { told[key] = background }
        return due.map { (block: $0.block, sub: $0.index) }
    }
}
