package dev.boink.host

/** Dead key state of a hardware keyboard; [combine] is KeyCharacterMap.getDeadChar (0 for no pair). */
class DeadKeys(private val combine: (accent: Int, c: Int) -> Int) {
    private var accent = 0
    private var owner: Any? = null

    /** A key for [field]: an accent that [field]'s predecessor left pending is dropped. */
    fun field(field: Any) {
        if (owner != field) accent = 0
        owner = field
    }

    /** [field] lost the focus: its pending accent goes. */
    fun focusLeft(field: Any) {
        if (owner == field) accent = 0
    }

    /** The text a key adds, or null when the key only sets the pending accent. [uc] is KeyEvent.getUnicodeChar. */
    fun key(uc: Int): String? {
        if (uc and COMBINING_ACCENT != 0) {
            // A second dead key after a dead key: the first one stays as its spacing character, as TextKeyListener does.
            val prev = accent
            accent = uc and COMBINING_ACCENT_MASK
            return if (prev == 0) null else String(Character.toChars(prev))
        }
        val a = accent
        accent = 0
        if (uc <= 0) return if (a == 0) null else String(Character.toChars(a))
        if (a == 0) return String(Character.toChars(uc))
        val m = combine(a, uc)
        return if (m != 0) String(Character.toChars(m)) else String(Character.toChars(a)) + String(Character.toChars(uc))
    }

    /** A caret key, a deletion or a focus change drops the pending accent. */
    fun reset() {
        accent = 0
    }

    companion object {
        const val COMBINING_ACCENT = Int.MIN_VALUE
        const val COMBINING_ACCENT_MASK = 0x7fffffff
    }
}
