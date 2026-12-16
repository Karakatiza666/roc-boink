# A windowed template list (examples/window_tpl, docs/TEMPLATES_DESIGN.md 5.13, step LW3):
# `{#each rows as row, i (row.id) window={win}}` over 100,000 rows of 24 px in a 240 px box.
# Only the window and an overscan of 4 rows are mounted, between spacers. A scroll writes
# only the window path (mode 4): `app.stats.calls`, the hole calls of the scroll, counts the
# two keys holes, the two spacer holes, the status hole (it reads `win.focus`) and the holes
# of the one new row, and no hole of a row that stays (WINDOW_SCROLL_CALLS, 11). Kept rows
# keep their nodes. The focused row's text field keeps its node, its focus and its text
# while the row is scrolled out. The render law holds after every update, so no skipped
# hole is stale.
app [main!] {
	pf: platform "https://github.com/Karakatiza666/basic-cli/releases/download/0.32.0-boink.1/CbqrJzn3RpXkHWXfzy7ypHX1B9VMYdBNa38L7SnaxrME.tar.zst",
	playwright: "https://github.com/niclas-ahden/roc-playwright/releases/download/0.15.1/3tP6sNB4zffazkHJkdzQTxcme4m7x2Fk6fzL7zFKj4C6.tar.zst",
}

import pf.Env
import pf.Sleep
import Browser

calls = "app.stats.calls"
rows_js = "document.querySelectorAll('#list > .row').length"
status = "document.getElementById('status').textContent"

# Scroll the box to `top` px, then wait for the row `id` to be mounted.
scroll_to! = |page, top, id| {
	_ = Browser.eval!(page, "document.getElementById('list').scrollTop = ${top.to_str()}")?
	wait_eq!(page, "!!document.getElementById('${id}')", "true", ScrollTo(top), 50)
}

main! = |_args| {
	{ browser, page } = Browser.open!("window_tpl", "#r0")?
	expect_eq!(page, rows_js, "15", Mounted)?
	expect_eq!(page, "document.querySelectorAll('#list > .boink-spacer').length", "3", Spacers)?
	expect_eq!(page, "document.getElementById('list').scrollHeight", "2400000", ScrollHeight)?
	expect_eq!(page, status, "100000 rows; focus ", Status)?

	# One row down at the top, then one row down in the middle of the list: one row in,
	# (in the middle) one row out, no hole of a kept row called.
	want = Env.var_str!("WINDOW_SCROLL_CALLS") ?? "11"
	scroll_to!(page, 24, "r15")?
	expect_eq!(page, calls, want, TopCalls)?
	scroll_to!(page, 240, "r24")?
	_ = Browser.eval!(page, "window.n20 = document.getElementById('r20')")?
	scroll_to!(page, 264, "r25")?
	expect_eq!(page, calls, want, MiddleCalls)?
	expect_eq!(page, "document.getElementById('r6') === null", "true", R6Gone)?
	expect_eq!(page, "document.getElementById('r20') === window.n20", "true", KeptNode)?
	expect_eq!(page, "document.querySelector('#r20 .inc').textContent", "20: r20 0", Index)?

	# An item write: the row at index 20 of the list.
	page.find("#r20 .inc").click!()?
	expect_eq!(page, "document.querySelector('#r20 .inc').textContent", "20: r20 1", ItemWrite)?

	# The focused row stays mounted while it is scrolled out, above and below the window.
	scroll_to!(page, 0, "r0")?
	page.find("#r6 .note").fill!("hello")?
	_ = Browser.eval!(page, "window.n6 = document.querySelector('#r6 .note')")?
	expect_eq!(page, status, "100000 rows; focus 6", Pinned)?
	scroll_to!(page, 2400, "r100")?
	expect_eq!(page, "document.querySelector('#r6 .note') === window.n6 && document.activeElement === window.n6", "true", PinnedAbove)?
	expect_eq!(page, "document.getElementById('r5') === null", "true", R5Gone)?
	scroll_to!(page, 100, "r5")?
	expect_eq!(page, "document.querySelector('#r6 .note') === window.n6 && window.n6.value", "hello", Back)?
	scroll_to!(page, 2400, "r100")?
	page.find("#r101 .note").fill!("far")?
	_ = Browser.eval!(page, "window.n101 = document.querySelector('#r101 .note')")?
	scroll_to!(page, 0, "r0")?
	expect_eq!(page, "document.querySelector('#r101 .note') === window.n101 && document.activeElement === window.n101", "true", PinnedBelow)?
	expect_eq!(page, status, "100000 rows; focus 101", PinnedBelowStatus)?

	law = Browser.law!(page)?
	if !law.starts_with("ok ") {
		Err(RenderLaw(law))
	}?
	browser.close!()?
	Ok({})
}

expect_eq! = |page, js, want, label| {
	got = Browser.eval!(page, js)?
	if got == want Ok({}) else Err(Mismatch(label, got))
}

wait_eq! = |page, js, want, label, tries| {
	got = Browser.eval!(page, js)?
	if got == want {
		Ok({})
	} else if tries == 0 {
		Err(Mismatch(label, got))
	} else {
		Sleep.millis!(50)?
		wait_eq!(page, js, want, label, tries - 1)
	}
}
