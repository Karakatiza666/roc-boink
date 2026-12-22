// The phone effects of `Mobile` and the `app-state` subscriptions of the Kotlin host.
package dev.boink.host

import org.junit.Assert.assertEquals
import org.junit.Test

class PhoneTest {
    private fun sub(ops: Ops, block: Long, index: Int, arg: String) = ops.rec(Wire.SUB, 1, 0, index, s1 = "media", s2 = arg, block = block)

    private class Rig {
        val engine = ScriptEngine()
        val opened = ArrayList<String>()
        val phone = ArrayList<PhoneCommand>()
        val log = ArrayList<String>()
        val fired = ArrayList<String>()
        val host = Host(object : Engine by engine {
            override fun fire(block: Long, sub: Int, data: ByteArray): Int {
                fired.add("$block $sub ${data.decodeToString()}")
                return engine.fire(block, sub, data)
            }
        }, { 0L }, parser = FakeParser)

        init {
            host.onOpen = { opened.add(it) }
            host.onPhone = { phone.add(it) }
            host.onLog = { _, text -> log.add(text) }
        }
    }

    private fun ask(url: String) = byteArrayOf(4) + url.toByteArray()

    @Test fun aBoinkUrlIsAPhoneCommandAndAnyOtherIsOpened() {
        val r = Rig()
        r.host.start()
        for (u in listOf("boink:share:a:b\nc", "boink:copy:secret", "boink:haptic:tap", "boink:haptic:error", "https://example.com", "boink:haptic:buzz", "boink:quit:x")) r.engine.asks.add(ask(u))
        r.host.call("probe") { 1 }
        assertEquals(listOf("https://example.com"), r.opened)
        assertEquals(
            listOf(PhoneCommand.Share("a:b\nc"), PhoneCommand.Copy("secret"), PhoneCommand.Haptic(PhoneCommand.Kind.TAP), PhoneCommand.Haptic(PhoneCommand.Kind.ERROR)),
            r.phone,
        )
        // The log has no text of the app.
        assertEquals(
            listOf("phone: share, 5 chars", "phone: copy, 6 chars", "phone: haptic tap", "phone: haptic error", "boink: not a phone command: boink:haptic:buzz", "boink: not a phone command: boink:quit:x"),
            r.log,
        )
    }

    @Test fun anAppStateSubscriptionIsToldAtMountAndAtEachChange() {
        val r = Rig()
        val mount = Fixture.mount()
        sub(mount, 0L, 0, "app-state\nactive\nbackground")
        sub(mount, 0L, 1, "prefers-color-scheme\ndark\nlight")
        r.engine.batches.add(mount)
        r.host.start()
        r.host.call("probe") { 1 }
        assertEquals(listOf("0 0 active"), r.fired)
        r.host.stop()
        r.host.stop()
        assertEquals(listOf("0 0 active", "0 0 background"), r.fired)
        r.host.resume()
        assertEquals(listOf("0 0 active", "0 0 background", "0 0 active"), r.fired)
        // Gone, then mounted again while in the background: it is told the state of now.
        r.engine.batches.add(Ops().rec(Wire.UNSUB, c = 0, block = 0L))
        r.host.call("unmount") { it.timer(0, 0) }
        r.host.stop()
        assertEquals(3, r.fired.size)
    }
}
