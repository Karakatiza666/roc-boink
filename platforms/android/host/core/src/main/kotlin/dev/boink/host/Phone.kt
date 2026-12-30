// The phone effects of `Mobile` (packages/mobile/Mobile.roc): `boink:` URLs of the `load` ask. And the clipboard
// of core Clipboard (kinds 40 and 41), which jni.zig sends as the effects EFFECT_CLIPBOARD_READ and _WRITE.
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

/** The system clipboard (the app: ClipboardManager). Called on the main thread. */
interface SystemClipboard {
    /** The plain text on the clipboard, or null when it has none (or the system keeps it from the app). */
    fun text(): String?

    fun setText(text: String)
}

/**
 * The answer of a clipboard call: [write] the text to put on it, or null to read it. Status 200 (the text of a read),
 * 7 empty, 5 the system refused (a SecurityException), 3 no clipboard in this session or another failure; the text
 * of 5 and 3 says why.
 */
fun clipboardCall(clipboard: SystemClipboard?, write: String?): Pair<Int, String> {
    if (clipboard == null) return 3 to "the clipboard: not in this session"
    return try {
        if (write != null) {
            clipboard.setText(write)
            200 to ""
        } else {
            clipboard.text()?.let { 200 to it } ?: (7 to "")
        }
    } catch (e: SecurityException) {
        5 to "the clipboard: ${e.message ?: "denied"}"
    } catch (e: RuntimeException) {
        // A text too large for a system transaction, among others.
        3 to "the clipboard: ${e.javaClass.simpleName}"
    }
}
