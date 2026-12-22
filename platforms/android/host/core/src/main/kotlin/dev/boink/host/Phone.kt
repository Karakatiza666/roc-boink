// The phone effects of `Mobile` (packages/mobile/Mobile.roc): `boink:` URLs of the `load` ask.
package dev.boink.host

sealed class PhoneCommand {
    data class Share(val text: String) : PhoneCommand()
    data class Copy(val text: String) : PhoneCommand()
    data class Haptic(val kind: Kind) : PhoneCommand()

    enum class Kind { TAP, SUCCESS, WARNING, ERROR }

    /** The log line: no text of the app. */
    fun log(): String = when (this) {
        is Share -> "phone: share, ${text.length} chars"
        is Copy -> "phone: copy, ${text.length} chars"
        is Haptic -> "phone: haptic ${kind.name.lowercase()}"
    }

    companion object {
        const val SCHEME = "boink:"

        /** "boink:share:TEXT", "boink:copy:TEXT", "boink:haptic:KIND"; null for anything else. */
        fun parse(url: String): PhoneCommand? {
            val rest = url.removePrefix(SCHEME).takeIf { it.length < url.length } ?: return null
            val colon = rest.indexOf(':')
            if (colon < 0) return null
            val arg = rest.substring(colon + 1)
            return when (rest.substring(0, colon)) {
                "share" -> Share(arg)
                "copy" -> Copy(arg)
                "haptic" -> Kind.entries.firstOrNull { it.name.lowercase() == arg }?.let { Haptic(it) }
                else -> null
            }
        }
    }
}
