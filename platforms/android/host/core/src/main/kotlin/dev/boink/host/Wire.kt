// The record grammar and words of packages/mobile/boink_mobile.h and boink_engine.h (WireHeaderTest checks them).
package dev.boink.host

object Wire {
    const val VERSION = 1
    const val RECORD_SIZE = 48
    const val NONE = -1 // BOINK_NONE as an Int bit pattern

    /** No block: BOINK_NONE as a 64-bit block handle (index BOINK_NONE, generation 0). */
    const val NO_BLOCK = 0xFFFFFFFFL

    /** The records that name a block (in the 64-bit field `block`). */
    val BLOCK_CODES = setOf(CLONE, SUB, UNSUB, LEAVE, REVIVE, LAZY)
    const val TASK_TIMER = 0xFFFFF

    // BOINK_OP_*
    const val TEMPLATE = 1
    const val PROTO = 2
    const val ATTRDEF = 3
    const val HANDLER = 4
    const val SLOT = 5
    const val CLONE = 6
    const val TEXT = 7
    const val ATTR = 8
    const val PROP = 9
    const val BOOL = 10
    const val STYLE = 11
    const val SUB = 12
    const val UNSUB = 13
    const val MOVE = 14
    const val REMOVE = 15
    const val INTRO = 16
    const val LEAVE = 17
    const val REVIVE = 18
    const val FLIP = 19
    const val LAZY = 20 // the extension of WN8: a lazy each was refreshed
    const val TIMER = 32
    const val TIMER_CANCEL = 33

    // BOINK_PROTO_*
    const val ELEMENT = 0
    const val TEXT_NODE = 1
    const val HOLE_TEXT = 2
    const val ANCHOR = 3
    const val SUB_NODE = 4

    // BOINK_ATTR_*
    const val STATIC = 10
    const val HOLE_ATTR = 11
    const val HOLE_PROP = 12
    const val HOLE_BOOL = 13
    const val HOLE_STYLE = 14

    val SLOT_KINDS = setOf(0, 1, 2, 4, 5, 6, 7, 16, 17)

    // The word groups (BOINK_MOBILE_<GROUP>_<NAME>), in header order.
    val TAG = listOf("column", "row", "list", "form", "text", "button", "text-field", "checkbox", "picker", "image", "progress", "stack", "screen", "bar", "tabs", "tab", "dialog", "scroll", "switch", "slider", "gpu-surface", "overlay")
    val ATTR_NAMES = listOf("id", "width", "height", "aria-label", "pose", "data-control", "anchor", "spacing", "padding", "align", "palette", "text-style", "color", "variant", "enabled", "submit", "compose-ripple-color", "value", "placeholder", "title", "checked", "choices", "asset", "ios-symbol", "max", "indeterminate", "size", "hidden", "present", "selected", "src", "role", "secure", "keyboard", "lines", "autofill", "min", "step", "name", "fill", "radius")
    val EVENT = listOf("click", "input", "change", "submit", "close")
    val LENGTH = listOf("wrap", "fill", "fixed:", "min:", "max:")
    val HALIGN = listOf("start", "center", "end")
    val VALIGN = listOf("top", "center", "bottom")
    val ANCHOR_WORDS = listOf("top-start", "top", "top-end", "start", "center", "end", "bottom-start", "bottom", "bottom-end")
    val COLOR = listOf("primary", "on-primary", "surface", "on-surface", "secondary", "error", "outline", "transparent")
    val STYLE_WORDS = listOf("display-large", "headline-medium", "title-large", "body-large", "body-medium", "label-large", "label-small")
    val VARIANT = listOf("filled", "tonal", "outlined", "text", "elevated")
    val BARSIZE = listOf("small", "large")
    val PRESENT = listOf("push", "sheet", "half-sheet", "cover")
    val ROLE = listOf("default", "cancel", "destructive")
    val KEYBOARD = listOf("text", "number", "decimal", "email", "phone", "url")
    val AUTOFILL = listOf("username", "password", "new-password", "one-time-code", "email", "name", "phone")
    val BOOL_WORDS = listOf("true", "false")
    val SEP = listOf("\n", ";")
    const val CORPUS_MAGIC = "BMOB"

    // The default palette (D4): token to light and dark RGB.
    val PALETTE_ORDER = listOf("primary", "on-primary", "surface", "on-surface", "secondary", "error", "outline")
    val PALETTE_DEFAULT: Map<String, Pair<Int, Int>> = linkedMapOf(
        "primary" to (0x6750a4 to 0xd0bcff),
        "on-primary" to (0xffffff to 0x381e72),
        "surface" to (0xfef7ff to 0x141218),
        "on-surface" to (0x1d1b20 to 0xe6e0e9),
        "secondary" to (0x625b71 to 0xccc2dc),
        "error" to (0xb3261e to 0xf2b8b5),
        "outline" to (0x79747e to 0x938f99),
    )
    const val ANIM_DURATION_MS = 400L
    const val ANIM_DELAY_MS = 0L

    val GLOBALS = listOf("id", "width", "height", "aria-label", "pose", "data-control", "anchor")
    val ANIM_ATTRS = listOf("data-boink-t", "data-boink-in", "data-boink-out", "data-boink-animate", "data-boink-play")

    // The local attributes and events of each tag (A1-SPEC.md 2.2).
    val ELEMENTS: Map<String, Pair<List<String>, List<String>>> = linkedMapOf(
        "column" to (listOf("spacing", "padding", "align", "palette", "fill", "radius") to listOf()),
        "row" to (listOf("spacing", "padding", "align", "palette", "fill", "radius") to listOf()),
        "list" to (listOf("spacing", "padding", "palette") to listOf()),
        "form" to (listOf("spacing", "padding", "align", "palette", "fill", "radius") to listOf("submit")),
        "text" to (listOf("text-style", "color") to listOf()),
        "button" to (listOf("variant", "enabled", "submit", "compose-ripple-color", "role") to listOf("click")),
        "text-field" to (listOf("value", "placeholder", "enabled", "secure", "keyboard", "lines", "autofill") to listOf("input")),
        "checkbox" to (listOf("title", "checked", "enabled") to listOf("change")),
        "picker" to (listOf("choices", "value", "enabled") to listOf("change")),
        "image" to (listOf("asset", "ios-symbol", "src", "placeholder") to listOf()),
        "progress" to (listOf("value", "max", "indeterminate") to listOf()),
        "stack" to (listOf<String>() to listOf()),
        "screen" to (listOf("present") to listOf()),
        "bar" to (listOf("size", "hidden") to listOf()),
        "tabs" to (listOf<String>() to listOf()),
        "tab" to (listOf("title", "selected") to listOf()),
        "dialog" to (listOf("title") to listOf("close")),
        "scroll" to (listOf("spacing", "padding", "align", "palette", "fill", "radius") to listOf()),
        "switch" to (listOf("title", "checked", "enabled") to listOf("change")),
        "slider" to (listOf("value", "min", "max", "step", "enabled") to listOf("input")),
        "gpu-surface" to (listOf("name") to listOf()),
        "overlay" to (listOf("padding", "palette") to listOf()),
    )
}

/** A batch, a word or a step that breaks the wire contract: the session halts. */
class WireError(message: String) : Exception(message)

internal fun need(ok: Boolean, why: () -> String) {
    if (!ok) throw WireError(why())
}
