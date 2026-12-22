// A URL of the app's scheme (`apk.sh` with `URL_SCHEME=NAME`) as the app's route: the rules of the Blitz host
// (platforms/blitz/host/src/deeplink.rs) and of macOS (Deeplink.swift), with the same vectors (tests/deeplink/cases.tsv).
package dev.boink.host

object DeepLink {
    /** The longest URL taken, in bytes. */
    const val MAX_BYTES = 2048

    private val SCHEME = Regex("[A-Za-z][A-Za-z0-9+.-]*")

    /**
     * `NAME://posts/3?x#y` is the route `/posts/3?x#y`: the authority is the first segment. A link is untrusted input (any
     * web page can open one), so null for what is not a plain scheme URL: a user, a port or an address in the authority, a
     * space, a control or replacement character, a backslash, over 2 KB.
     */
    fun route(url: String): String? {
        if (url.encodeToByteArray().size > MAX_BYTES) return null
        if (url.any { it.isISOControl() || it.isWhitespace() || Character.isSpaceChar(it) || it == '\uFFFD' || it == '\\' }) return null
        val split = url.indexOf("://")
        if (split < 0 || !SCHEME.matches(url.substring(0, split))) return null
        val rest = url.substring(split + 3)
        val end = rest.indexOfFirst { it == '/' || it == '?' || it == '#' }.let { if (it < 0) rest.length else it }
        val authority = rest.substring(0, end)
        val tail = rest.substring(end)
        if (authority.any { it == '@' || it == ':' || it == '[' }) return null
        // `NAME:///about` is `/about`, never the network path `//about`.
        return when {
            authority.isNotEmpty() -> "/$authority$tail"
            tail.startsWith("/") -> tail
            else -> "/$tail"
        }
    }
}
