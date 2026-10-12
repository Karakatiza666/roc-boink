# Experimental direct-style tasks with JSPI on shpadoinkle/examples/await.roc
# (docs 5.3). A task waits in place for a response. Other events run while it
# waits, and its write goes to the model and the block of the time it ends.
app [main!] {
	pf: platform "https://github.com/niclas-ahden/basic-cli/releases/download/0.29.0/GrSTLEKd6yw8orQ5ByQQVY3Htg59vZYaoHBvQELueiMB.tar.zst",
	playwright: "https://github.com/niclas-ahden/roc-playwright/releases/download/0.11.1/GJz6pEptEAmK2FqGnzJQUhF9cymdiV3vwETDdCDevAZ1.tar.zst",
}

import pf.Sleep
import Browser

items_js = "[...document.querySelectorAll('li')].map((l) => l.firstChild.data).join(' ')"

main! = |_args| {
	{ browser, page } = Browser.open!("await", "#slow")?
	expect_eq!(page, "typeof WebAssembly.Suspending", "function", Jspi)?

	# The task waits for /slow (2 s). The handler wrote "loading" at once.
	page.find("#slow").click!()?
	expect_eq!(page, "document.getElementById('status').textContent", "loading", Loading)?
	# A second task (two waits, the second one sends the first result) runs while the first one waits.
	page.find("#chain").click!()?
	expect_eq!(page, "app.tasks()", "2", Waiting)?
	# Other events run while the task waits.
	page.find("#inc").click!()?
	page.find("#inc").click!()?
	page.find("#inc").click!()?
	expect_eq!(page, "document.getElementById('inc').textContent", "count 3", CountWhileWaiting)?
	# The second task ends first: its two requests are fast, /slow takes 2 s.
	wait_eq!(page, "document.getElementById('chained').textContent", "200 [\"A real fetch, answered by the dev server.\"]", ChainWhileSlow, 40)?
	expect_eq!(page, "document.getElementById('status').textContent", "loading", SlowStillWaits)?
	wait_eq!(page, "document.getElementById('status').textContent", "done", Done, 40)?
	expect_eq!(page, "document.getElementById('quote').textContent", "[\"late\"]", Quote)?
	# The write of the task went to the model of that time: the count stays.
	expect_eq!(page, "document.getElementById('inc').textContent", "count 3", CountKept)?

	# A task in an item: the item moves while the task waits.
	page.find("li:nth-child(1) .load").click!()?
	page.find("#reverse").click!()?
	expect_eq!(page, items_js, "i1 i0", Moved)?
	wait_eq!(page, items_js, "i1 i0: [\"late\"]", ItemWrite, 40)?
	expect_eq!(page, "app.tasks()", "0", NoTasks)?

	# A timer wait: two sleeps (400 ms and 100 ms). Events run meanwhile, and the write sees them.
	_ = Browser.eval!(page, "window.napAt = performance.now()")?
	page.find("#nap").click!()?
	expect_eq!(page, "document.getElementById('napped').textContent + '|' + app.tasks()", "|1", Sleeping)?
	page.find("#inc").click!()?
	expect_eq!(page, "document.getElementById('napped').textContent", "", StillSleeping)?
	wait_eq!(page, "document.getElementById('napped').textContent", "woke at count 4", Woke, 40)?
	expect_eq!(page, "performance.now() - napAt >= 500", "true", SleptLongEnough)?
	expect_eq!(page, "app.tasks()", "0", NoTasks2)?

	law = Browser.law!(page)?
	if law != "ok 14" {
		Err(RenderLaw(law))
	}?
	browser.close!()?
	Ok({})
}

expect_eq! = |page, js, want, label| {
	got = Browser.eval!(page, js)?
	if got == want Ok({}) else Err(Mismatch(label, got))
}

# Poll every 100 ms, `tries` times.
wait_eq! = |page, js, want, label, tries| {
	got = Browser.eval!(page, js)?
	if got == want {
		Ok({})
	} else if tries == 0 {
		Err(Mismatch(label, got))
	} else {
		Sleep.millis!(100)
		wait_eq!(page, js, want, label, tries - 1)
	}
}
