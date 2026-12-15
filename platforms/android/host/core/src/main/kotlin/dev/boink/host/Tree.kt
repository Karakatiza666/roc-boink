// Composition keys and hoisted state of the mirror: the Compose views of host/app use these (risk 5).
package dev.boink.host

import androidx.compose.runtime.Composable
import androidx.compose.runtime.key

/** Each child in order, keyed by identity: a recycled handle (new generation) never gets old remembered state. */
@Composable
fun ForEachChild(node: Node, content: @Composable (Node) -> Unit) {
    for (child in node.kids) key(child.id, child.generation) { content(child) }
}

/** The edit state of a text field: kept by the host, so it outlives eviction, reparenting and rotation. */
@Composable
fun rememberEdit(host: Host, node: Node): Edit = host.edit(node)
