# Storage on the web host (examples/storage/app.roc, docs/gpu/DESIGN.md 5.3, kinds 70 to 77
# and 82 to 84).
# - `View.persist` keys: the raw `localStorage` values (MessagePack as base64 text, JSON as
#   text), a reload restores them, another tab's writes and removals reach the model through
#   the `storage` subscription (a page opened by `window.open` writes through its own
#   `localStorage`, so this page gets the event), a key of another name does not, a write over
#   the quota gives `Quota` in the model.
# - `stored_keys!` lists the app's keys, `clear_stored!` removes only them (a key of another
#   prefix stays), `durable_storage!` answers; a task stores, reads and asks (kinds 74, 75, 77).
# - Two tasks start at the mount, each a get then a set of "n". A storage call does not
#   wait (`NO_WAIT` in host.zig), so no task runs between them: 1 and 2, and "n" is 2.
#   With JSPI a storage call through `js_wait` suspends the task, and the other task's
#   get comes between: both give 1.
# - A task canceled while it waits, which then writes its key and ends `Ok`, writes nothing
#   (status 2, runtime.js `ioCall`) and settles nothing (`roc_settle` drops it, TC3); a task
#   that is not canceled writes its key. A canceled task node's end writes nothing
#   (`finish_task` drops it, TC3).
# - The keys are under the default prefix: the path of the wasm URL and ":".
app [main!] {
	pf: platform "https://github.com/Karakatiza666/basic-cli/releases/download/0.32.0-boink.1/CbqrJzn3RpXkHWXfzy7ypHX1B9VMYdBNa38L7SnaxrME.tar.zst",
	playwright: "https://github.com/niclas-ahden/roc-playwright/releases/download/0.15.1/3tP6sNB4zffazkHJkdzQTxcme4m7x2Fk6fzL7zFKj4C6.tar.zst",
}

import Browser

text_of = |id| "(document.getElementById('${id}') || {}).textContent"

full = |key| "(new URL('./app.wasm', location).pathname + ':${key}')"

stored = |key| "localStorage.getItem(${full(key)})"

# Another tab writes (`w` is a page this one opened): the event reaches this page only.
other_sets = |key, value| "(w.localStorage.setItem(${full(key)}, '${value}'), 'set')"

main! = |_args| {
	{ browser, page } = Browser.open!("storage", "#show")?
	expect_eq!(page, "typeof WebAssembly.Suspending", "function", Jspi)?

	# Both mount tasks ran their get and set without the other between.
	Browser.wait_eq!(page, "${text_of("a")} + ' ' + ${text_of("b")}", "1 2", Bumps, 40)?
	expect_eq!(page, stored("n"), "2", N)?

	# The task `#tb` stores 41 as MessagePack (0x29: "KQ=="), reads it back and asks for durable
	# storage (a headless browser refuses; kind 77 waits).
	Browser.wait_eq!(page, "${text_of("tb")}.replace(/ (durable|refused)$/, '')", "42", Tb, 40)?
	expect_eq!(page, stored("tb"), "KQ==", TbRaw)?

	# `#kept` (from the mount) writes its key.
	Browser.wait_eq!(page, text_of("kept"), "kept", Kept, 40)?
	expect_eq!(page, "Object.keys(localStorage).sort().join(' ')", "/storage/app.wasm:kept /storage/app.wasm:n /storage/app.wasm:tb", Prefix)?
	# `#late` starts, and is hidden while it waits: canceled. It ignores the `Canceled`
	# answer and ends `Ok` (TC3): it writes nothing and settles nothing, so the check host
	# reports no settle that reached a block that went (the law's promises). The settles
	# (`stat_all(5)`, check host) are those of `#a`, `#b` and `#kept`. The hide also cancels
	# the `#ticker` task node, whose end writes nothing: the hide is one update
	# (`stat_all(13)`, the check host's updates; two when the canceled task's end write applied).
	page.find("#show").click!()?
	Browser.wait_eq!(page, "!!document.getElementById('late-wait') && !!document.getElementById('ticker')", "true", LateWaits, 40)?
	_ = Browser.eval!(page, "window.updates0 = app.exports.stat_all(13)")?
	page.find("#hide").click!()?
	Browser.wait_eq!(page, "app.tasks()", "0", TasksEnded, 40)?
	expect_eq!(page, "app.exports.stat_all(13) - window.updates0", "1", HideOneUpdate)?
	expect_eq!(page, "${stored("kept")} + ' ' + ${stored("late")}", "written null", CanceledWritesNothing)?
	expect_eq!(page, "app.exports.stat_all(5)", "4", CanceledSettlesNothing)?
	# No update comes after the canceled tasks end: the check host reads the engine's
	# promises at a task end with no ops too (runtime.js `flush`, TC3b), so the law sees
	# a promise their ends broke (a settle that reached the block that went).
	law!(page, Law)?

	# A change of a `View.persist` model value is stored: MessagePack 1 is "AQ==", JSON text has
	# its quotes. A reload reads both at the mount.
	page.find("#hit").click!()?
	page.find("#dark").click!()?
	expect_eq!(page, "${stored("hits")} + ' ' + ${stored("theme")}", "AQ== \"dark\"", Persisted)?
	page.navigate!("${Browser.base!({})}/storage/")?
	Browser.wait_eq!(page, "${text_of("hits")} + ' ' + ${text_of("theme")}", "hits: 1 theme: dark", Restored, 40)?

	# Another tab writes `hits` (7: "Bw=="): the model follows. It removes `theme`: the model keeps
	# its value and says so. A key of another name changes nothing: `hits` is written after it, so
	# when the page shows 8 the event of the other key is done, and the note is still empty.
	_ = Browser.eval!(page, "(window.w = window.open('about:blank'), 'opened')")?
	_ = Browser.eval!(page, other_sets("hits", "Bw=="))?
	Browser.wait_eq!(page, text_of("hits"), "hits: 7", OtherTab, 40)?
	_ = Browser.eval!(page, "(w.localStorage.removeItem(${full("theme")}), 'removed')")?
	Browser.wait_eq!(page, "${text_of("note")} + ' ' + ${text_of("theme")}", "note: removed theme: dark", Removed, 40)?
	page.find("#ok").click!()?
	_ = Browser.eval!(page, other_sets("other", "x"))?
	_ = Browser.eval!(page, other_sets("hits", "CA=="))?
	Browser.wait_eq!(page, text_of("hits"), "hits: 8", OtherKey, 40)?
	expect_eq!(page, text_of("note"), "note: ", OtherKeyNoProblem)?

	# A write over the quota gives `Quota` in the model, and nothing is stored (`hits` is removed first, so
	# its write needs room).
	_ = Browser.eval!(page, "localStorage.removeItem(${full("hits")})")?
	_ = Browser.eval!(page, "(() => { let n = 0; for (const size of [1 << 20, 1 << 12, 1]) { try { for (;;) localStorage.setItem('fill' + n++, 'x'.repeat(size)) } catch (e) {} } return n })()")?
	page.find("#hit").click!()?
	Browser.wait_eq!(page, text_of("note"), "note: quota", Quota, 40)?
	expect_eq!(page, stored("hits"), "null", QuotaKeeps)?
	_ = Browser.eval!(page, "Object.keys(localStorage).filter((k) => k.startsWith('fill')).forEach((k) => localStorage.removeItem(k))")?

	# The app's keys, then `clear_stored!` removes them and no other.
	_ = Browser.eval!(page, "localStorage.setItem('other:keep', '1')")?
	page.find("#list").click!()?
	Browser.wait_eq!(page, text_of("out"), "keys: kept,n,other,tb", Keys, 40)?
	page.find("#clear").click!()?
	Browser.wait_eq!(page, text_of("out"), "cleared", Cleared, 40)?
	expect_eq!(page, "Object.keys(localStorage).join(' ')", "other:keep", ClearKeepsOthers)?
	page.find("#durable").click!()?
	Browser.wait_eq!(page, text_of("out"), "durable answered", Durable, 40)?
	law!(page, PersistLaw)?

	# `io.exclusive!` (ST10, locks.js). Two pages of one context each run a task that adds 1 to the
	# key "cnt" 20 times (a read, 3 ms, a write inside the lock): 40, as no page reads between
	# the other's read and write (without the lock the count is lower).
	_ = Browser.eval!(page, "(window.w2 = window.open(location.href), 'opened')")?
	Browser.wait_eq!(page, "!!(w2.document && w2.document.getElementById('inc'))", "true", SecondPage, 60)?
	_ = Browser.eval!(page, "(document.getElementById('inc').click(), w2.document.getElementById('inc').click(), 'started')")?
	Browser.wait_eq!(page, "${text_of("out")} + ' ' + w2.document.getElementById('out').textContent", "inc done inc done", IncsDone, 150)?
	expect_eq!(page, stored("cnt"), "40", Count40)?

	# A page holds the lock "h" while its task node is shown; the other page waits for it. Hiding the
	# waiting node cancels the wait (no request stays pending), and hiding the holding node gives
	# the lock to the next wait: the hold belongs to the task.
	page.find("#hold").click!()?
	Browser.wait_eq!(page, text_of("out"), "holding", Holding, 40)?
	_ = Browser.eval!(page, "(w2.document.getElementById('wait').click(), 'waits')")?
	_ = Browser.eval!(page, "(navigator.locks.query().then((q) => (window.lq = q.held.length + ' ' + q.pending.length)), 'asked')")?
	Browser.wait_eq!(page, "window.lq", "1 1", HeldAndPending, 40)?
	_ = Browser.eval!(page, "(w2.document.getElementById('unwait').click(), 'canceled')")?
	Browser.wait_eq!(page, "(navigator.locks.query().then((q) => (window.lq = q.held.length + ' ' + q.pending.length)), window.lq)", "1 0", WaitCanceled, 40)?
	_ = Browser.eval!(page, "(w2.document.getElementById('wait').click(), 'waits again')")?
	page.find("#release").click!()?
	Browser.wait_eq!(page, "w2.document.getElementById('out').textContent", "got", HoldGoesOn, 40)?

	browser.close!()?
	Ok({})
}

expect_eq! = |page, js, want, label| {
	got = Browser.eval!(page, js)?
	if got == want Ok({}) else Err(Mismatch(label, got))
}

law! = |page, label| {
	got = Browser.law!(page)?
	if got.starts_with("ok ") Ok({}) else Err(RenderLaw(label, got))
}
