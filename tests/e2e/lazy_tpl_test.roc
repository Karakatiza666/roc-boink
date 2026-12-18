# A lazy template list (examples/lazy_tpl, docs/GUIDE.md "Lazy lists"):
# `{#each rows as row, i (row.id) lazy={{ initial: 15 }} onrange={|r| shown = r}}` over 100,000 rows
# of 24 px in a 240 px box. Only the rows in view and an overscan of 4 are mounted, between
# spacers (the host's own elements, not the engine's). A scroll writes the range only:
# `app.stats.calls`, the hole calls of the scroll, counts the two plan holes (keys and header) and
# the holes of the new rows, and no hole of a row that stays. Kept rows keep their nodes. The
# focused row's text field keeps its node, its focus and its text while the row is scrolled out.
# The render law holds after every update, so no skipped hole is stale.
app [main!] {
	pf: platform "https://github.com/Karakatiza666/basic-cli/releases/download/0.32.0-boink.1/CbqrJzn3RpXkHWXfzy7ypHX1B9VMYdBNa38L7SnaxrME.tar.zst",
	playwright: "https://github.com/niclas-ahden/roc-playwright/releases/download/0.15.1/3tP6sNB4zffazkHJkdzQTxcme4m7x2Fk6fzL7zFKj4C6.tar.zst",
}

import pf.Env
import Browser

calls = "app.stats.calls"
rows_js = "document.querySelectorAll('#list > .row').length"
status = "document.getElementById('status').textContent"

# Scroll the box to `top` px, then wait for the row `id` to be mounted.
scroll_to! = |page, top, id| {
	_ = Browser.eval!(page, "document.getElementById('list').scrollTop = ${top.to_str()}")?
	Browser.wait_eq_every!(50, page, "!!document.getElementById('${id}')", "true", ScrollTo(top), 50)
}

main! = |_args| {
	{ browser, page } = Browser.open!("lazy_tpl", "#r0")?
	expect_eq!(page, rows_js, "14", Mounted)?
	expect_eq!(page, "document.querySelectorAll('#list > .boink-spacer').length", "3", Spacers)?
	expect_eq!(page, "document.getElementById('list').scrollHeight", "2400000", ScrollHeight)?
	expect_eq!(page, status, "100000 rows; 0 to 10", Status)?

	# One row down at the top, then one row down in the middle of the list: one row in,
	# (in the middle) one row out, no hole of a kept row called.
	want = Env.var_str!("LAZY_SCROLL_CALLS") ?? "2"
	scroll_to!(page, 24, "r14")?
	expect_eq!(page, calls, want, TopCalls)?
	scroll_to!(page, 240, "r23")?
	_ = Browser.eval!(page, "window.n20 = document.getElementById('r20')")?
	scroll_to!(page, 264, "r24")?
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
	expect_eq!(page, "document.querySelector('#r6 .note') === window.n6", "true", Pinned)?
	scroll_to!(page, 2400, "r100")?
	expect_eq!(page, "document.querySelector('#r6 .note') === window.n6 && document.activeElement === window.n6", "true", PinnedAbove)?
	expect_eq!(page, "document.getElementById('r5') === null", "true", R5Gone)?
	scroll_to!(page, 100, "r5")?
	expect_eq!(page, "document.querySelector('#r6 .note') === window.n6 && window.n6.value", "hello", Back)?
	scroll_to!(page, 2400, "r101")?
	page.find("#r101 .note").fill!("far")?
	_ = Browser.eval!(page, "window.n101 = document.querySelector('#r101 .note')")?
	scroll_to!(page, 0, "r0")?
	expect_eq!(page, "document.querySelector('#r101 .note') === window.n101 && document.activeElement === window.n101", "true", PinnedBelow)?

	# A lazy each in the item of another each (the boxes g1 and g2) and in a component (the boxes
	# ca and cb): few rows of 40 are mounted, and a scroll of one box moves its own range only.
	expect_eq!(page, few("#g1"), "true", NestedG1)?
	expect_eq!(page, few("#g2"), "true", NestedG2)?
	expect_eq!(page, few("#ca"), "true", ComponentA)?
	expect_eq!(page, few("#cb"), "true", ComponentB)?
	expect_eq!(page, "${first("#g1")} + ',' + ${first("#g2")} + ',' + ${first("#ca")} + ',' + ${first("#cb")}", "g1:0,g2:0,a0,b0", NestedFirst)?
	_ = Browser.eval!(page, "document.querySelector('#g2').scrollTop = 960")?
	Browser.wait_eq_every!(50, page, shows("#g2", "g2:39"), "true", NestedScrollG2, 50)?
	_ = Browser.eval!(page, "document.querySelector('#cb .ibox').scrollTop = 960")?
	Browser.wait_eq_every!(50, page, shows("#cb", "b39"), "true", ComponentScrollB, 50)?
	expect_eq!(page, "${first("#g1")} + ',' + ${first("#ca")}", "g1:0,a0", OthersStay)?
	expect_eq!(page, "${few("#g2")} && ${few("#cb")}", "true", StillFew)?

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

# The JS of the boxes of the nested lazy eaches: 2 to 9 rows mounted of 40, the text of the first row,
# and whether a row has a text.
few = |box| "document.querySelectorAll('${box} .irow').length < 10 && document.querySelectorAll('${box} .irow').length >= 2"

first = |box| "document.querySelector('${box} .irow').textContent"

shows = |box, text| "[...document.querySelectorAll('${box} .irow')].some(e => e.textContent === '${text}')"
