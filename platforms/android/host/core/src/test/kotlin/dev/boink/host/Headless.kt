// A composition with no UI toolkit: the Compose runtime and a frame clock the test drives.
package dev.boink.host

import androidx.compose.runtime.AbstractApplier
import androidx.compose.runtime.BroadcastFrameClock
import androidx.compose.runtime.Composable
import androidx.compose.runtime.Composition
import androidx.compose.runtime.Recomposer
import androidx.compose.runtime.snapshots.Snapshot
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch

class Headless : AutoCloseable {
    private val clock = BroadcastFrameClock()
    private val scope = CoroutineScope(Dispatchers.Unconfined + clock + Job())
    private val recomposer = Recomposer(scope.coroutineContext)
    private var frame = 0L
    private lateinit var composition: Composition

    private object Nothing : AbstractApplier<Unit>(Unit) {
        override fun insertTopDown(index: Int, instance: Unit) {}
        override fun insertBottomUp(index: Int, instance: Unit) {}
        override fun remove(index: Int, count: Int) {}
        override fun move(from: Int, to: Int, count: Int) {}
        override fun onClear() {}
    }

    init {
        scope.launch { recomposer.runRecomposeAndApplyChanges() }
    }

    fun compose(content: @Composable () -> Unit) {
        composition = Composition(Nothing, recomposer)
        composition.setContent(content)
        settle()
    }

    /** Publishes snapshot writes and runs frames until nothing is pending. */
    fun settle() {
        repeat(5) {
            Snapshot.sendApplyNotifications()
            frame += 16_000_000
            clock.sendFrame(frame)
        }
    }

    override fun close() {
        composition.dispose()
        recomposer.cancel()
        scope.cancel()
    }
}
