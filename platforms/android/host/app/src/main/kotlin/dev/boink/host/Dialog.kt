// GP4: the element `dialog` on Android: Material's AlertDialog. The rules (which dialog shows, where a Back goes, which events it
// drops) are in Nav.kt (`Screens.dialog`, A1 to A3); the iOS twin is Render/Dialog.swift.
package dev.boink.host

import androidx.compose.foundation.layout.Row
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable

/**
 * `<dialog>`: an AlertDialog while it is the dialog that shows (A1): its `title`, the text of its `text` children and its `button`
 * children. Back and a tap outside are its `close` (A2); a button sends its `click`. The `cancel` buttons go in the place of the
 * dismiss button; a `destructive` one has the error color. With no button the host gives one OK, which sends `close`.
 */
@Composable
internal fun DialogView(host: Host, n: Node) {
    if (host.screens.dialog()?.key != n.key) return
    val buttons = n.kids.filter { it.tag == "button" }
    val cancel = buttons.filter { it.attr(ROLE) == "cancel" }
    val actions = buttons.filter { it.attr(ROLE) != "cancel" }
    val message = n.kids.filter { it.tag == "text" }.joinToString("\n") { textOf(it) }
    val title = n.attr("title")
    AlertDialog(
        onDismissRequest = { host.dialogBack() },
        confirmButton = {
            if (buttons.isEmpty()) TextButton({ host.dialogBack() }) { Text("OK") } else Row { for (b in actions) Action(host, b) }
        },
        dismissButton = if (cancel.isEmpty()) null else ({ Row { for (b in cancel) Action(host, b) } }),
        title = if (title.isNullOrEmpty()) null else ({ Text(title) }),
        text = if (message.isEmpty()) null else ({ Text(message) }),
    )
}

/** One action of a dialog: a text button; its press is the press of the `button` node (its `click`). */
@Composable
private fun Action(host: Host, b: Node) {
    val colors = if (b.attr(ROLE) == "destructive") ButtonDefaults.textButtonColors(contentColor = MaterialTheme.colorScheme.error) else ButtonDefaults.textButtonColors()
    TextButton({ press(host, b) }, enabled = b.prop("enabled") != false, colors = colors) { Text(textOf(b)) }
}

private const val ROLE = "role"
