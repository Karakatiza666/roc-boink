// DeepLink.route against the vectors that the Blitz and macOS hosts run (tests/deeplink/cases.tsv).
package dev.boink.host

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

class DeepLinkTest {
    @Test
    fun theSharedVectorsMapAsTheOtherHostsDo() {
        var n = 0
        // The last tab ends the input; `\n` in an input is a newline; `-` is a dropped URL.
        for (line in File(REPO, "tests/deeplink/cases.tsv").readText().split('\n').filter { it.isNotEmpty() && !it.startsWith("#") }) {
            val tab = line.lastIndexOf('\t')
            val input = line.substring(0, tab).replace("\\n", "\n")
            val want = line.substring(tab + 1).takeIf { it != "-" }
            assertEquals("route($input)", want, DeepLink.route(input))
            n++
        }
        assertTrue("$n vectors", n >= 25)
        assertEquals(null, DeepLink.route("notes://x/" + "a".repeat(DeepLink.MAX_BYTES)))
    }
}
