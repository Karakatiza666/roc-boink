# `io.exclusive!` on the web host (examples/locks/app.roc, the add-on platforms/web/www/locks.js,
# docs/gpu/DESIGN.md 5.3, kinds 78 and 79), ST10.
# - Two pages of one browser context each run a task that adds 1 to the key "cnt" 20 times (a read,
#   3 ms, a write inside the lock): 40, as no page reads between the other's read and write. A
#   lock that excludes nothing leaves fewer.
# - A page holds the lock "h" while its task node is shown; the other page waits for it
#   (`navigator.locks.query()`: one held, one pending). Hiding the waiting node cancels the wait (no
#   request stays pending), and hiding the holding node gives the lock to the next wait: the
#   hold belongs to the task, which ends when its node goes.
# - The names are under the storage prefix (the path of the wasm URL and ":").
app [main!] {
	pf: platform "https://github.com/Karakatiza666/basic-cli/releases/download/0.32.0-boink.1/CbqrJzn3RpXkHWXfzy7ypHX1B9VMYdBNa38L7SnaxrME.tar.zst",
	playwright: "https://github.com/niclas-ahden/roc-playwright/releases/download/0.15.1/3tP6sNB4zffazkHJkdzQTxcme4m7x2Fk6fzL7zFKj4C6.tar.zst",
}

import Browser

text_of = |id| "(document.getElementById('${id}') || {}).textContent"

full = |key| "(new URL('./app.wasm', location).pathname + ':${key}')"

stored = |key| "localStorage.getItem(${full(key)})"

# The held and pending requests of the origin as "HELD PENDING" (into `window.lq`, read by the next poll).
ask = "(navigator.locks.query().then((q) => (window.lq = q.held.length + ' ' + q.pending.length)), 'asked')"

main! = |_args| {
	{ browser, page } = Browser.open!("locks", "#inc")?
	expect_eq!(page, "typeof WebAssembly.Suspending", "function", Jspi)?

	# The counter: this page and a second page of the context start the task together.
	_ = Browser.eval!(page, "(window.w2 = window.open(location.href), 'opened')")?
	Browser.wait_eq!(page, "!!(w2.document && w2.document.getElementById('inc'))", "true", SecondPage, 60)?
	_ = Browser.eval!(page, "(document.getElementById('inc').click(), w2.document.getElementById('inc').click(), 'started')")?
	Browser.wait_eq!(page, "${text_of("out")} + ' ' + w2.document.getElementById('out').textContent", "inc done inc done", IncsDone, 150)?
	expect_eq!(page, stored("cnt"), "40", Count40)?
	Browser.wait_eq!(page, "(${ask}, window.lq)", "0 0", NothingHeldAfter, 40)?

	# The holder, a waiter, a canceled wait, a wait that gets the lock when the holder's task goes.
	page.find("#hold").click!()?
	Browser.wait_eq!(page, text_of("out"), "holding", Holding, 40)?
	_ = Browser.eval!(page, "(w2.document.getElementById('wait').click(), 'waits')")?
	Browser.wait_eq!(page, "(${ask}, window.lq)", "1 1", HeldAndPending, 40)?
	# The name is under the storage prefix: the held lock is "<path of app.wasm>:h".
	Browser.wait_eq!(page, "(navigator.locks.query().then((q) => (window.ln = q.held.map((l) => l.name).join(','))), window.ln === ${full("h")})", "true", Prefixed, 40)?
	_ = Browser.eval!(page, "(w2.document.getElementById('unwait').click(), 'canceled')")?
	Browser.wait_eq!(page, "(${ask}, window.lq)", "1 0", WaitCanceled, 40)?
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
