# The block host on examples/blocks/app.roc. Each step checks the DOM,
# the cost (holes called, DOM ops) and the render law.
app [main!] {
	pf: platform "https://github.com/Karakatiza666/basic-cli/releases/download/0.32.0-boink.1/CbqrJzn3RpXkHWXfzy7ypHX1B9VMYdBNa38L7SnaxrME.tar.zst",
	playwright: "https://github.com/niclas-ahden/roc-playwright/releases/download/0.15.1/3tP6sNB4zffazkHJkdzQTxcme4m7x2Fk6fzL7zFKj4C6.tar.zst",
}

import pf.Sleep
import playwright.Playwright exposing [assert!]
import Browser

# The first text of each li, in order.
items_js = "[...document.querySelectorAll('li')].map((l) => l.firstChild.data).join(' ')"

main! = |_args| {
	{ browser, page } = Browser.open!("blocks", "#reverse")?
	expect_eq!(page, items_js, "i0:0 i1:0 i2:0 i3:0", Mount)?
	# Mount calls each hole one time: 9 at the root (each style property is a hole), 5 in each of 4 items, 1 in the shown part.
	expect_eq!(page, "app.stats.calls", "30", MountCalls)?

	# A labelled root write (`.writes("/note")`) changes no list: no keys hole, no item. 7 holes,
	# 9 before W6 with the quiet `on_input_at`: the scopes `a` and `b` are not woken now.
	page.find("#note").fill!("hi")?
	expect_eq!(page, "app.stats.calls", "7", NoteCalls)?
	expect_eq!(page, "app.stats.ops", "1", NoteOps)?

	# Keyed reconcile: reversing 4 items moves 3 of them (one LIS item stays) and mounts none.
	page.find("#reverse").click!()?
	expect_eq!(page, items_js, "i3:0 i2:0 i1:0 i0:0", Reverse)?
	expect_eq!(page, "app.stats.ops", "3", ReverseMoves)?
	page.find("#rotate").click!()?
	expect_eq!(page, items_js, "i0:0 i3:0 i2:0 i1:0", Rotate)?
	expect_eq!(page, "app.stats.ops", "1", RotateMoves)?

	# An item write refreshes that item and its ancestors only: 13 holes, not 30 (15 before W6:
	# it writes the scope `items`, which the scopes `a` and `b` miss).
	# Two cells change: the class and the text.
	page.find("li:nth-child(2) .inc").click!()?
	expect_eq!(page, items_js, "i0:0 i3:1 i2:0 i1:0", ItemWrite)?
	expect_eq!(page, "app.stats.calls", "13", ItemWriteCalls)?
	expect_eq!(page, "app.stats.ops", "2", ItemWriteOps)?
	assert!(page.find("li:nth-child(2)").has_class("pos"))?

	# A write in the scope "a" skips the scope "b" and the items (their keys read `items`): 8
	# holes (29 before W6 with `focus_keyed`, which skipped only "b"), a root write calls 30.
	page.find("#a").click!()?
	assert!(page.find("#a").has_text("a=1"))?
	expect_eq!(page, "app.stats.calls", "8", ScopeSkip)?

	# A reply for a removed item is dropped.
	page.find("li:nth-child(1) .slow").click!()?
	page.find("li:nth-child(1) .del").click!()?
	expect_eq!(page, items_js, "i3:1 i2:0 i1:0", Removed)?
	Sleep.millis!(500)?
	expect_eq!(page, "app.dropped()", "1", ReplyDropped)?

	# A reply for a moved item goes to that item at its new position.
	page.find("li:nth-child(2) .slow").click!()?
	page.find("#reverse").click!()?
	Sleep.millis!(500)?
	expect_eq!(page, items_js, "i1:0 i2:100 i3:1", ReplyFollowsMove)?

	# show, switch (one template for each key, a cached one on the way back), style, boolean attribute.
	page.find("#toggle").click!()?
	assert!(page.find_all("#shown").is_empty())?
	expect_eq!(page, "document.getElementById('styled').hidden", "true", BoolOn)?
	page.find("#toggle").click!()?
	assert!(page.find("#shown").has_text("count 3"))?
	page.find("#mode").click!()?
	assert!(page.find("em").has_text("mode b, 3 items"))?
	page.find("#mode").click!()?
	page.find("#mode").click!()?
	assert!(page.find("i").has_text("mode a"))?
	page.find("#paint").click!()?
	expect_eq!(page, "document.getElementById('styled').getAttribute('style')", "color: blue; width: 10px", Style)?

	# An item label (`[].n`) in an item refreshes that item.
	page.find("li:nth-child(1) .ten").click!()?
	expect_eq!(page, items_js, "i1:10 i2:100 i3:1", ItemLabel)?

	# A shape write in an item: the item and its new tag refresh, its 2 kept tags do not: 12 holes (14 before W6: the
	# scopes `a` and `b` are not woken), a full item write calls 14.
	page.find("li:nth-child(1) .tag").click!()?
	expect_eq!(page, "${items_js} + ' ' + [...document.querySelectorAll('li:nth-child(1) b')].map((b) => b.textContent).join(' ')", "i1:11 i2:100 i3:1 t1 u1 v10", ShapeItem)?
	expect_eq!(page, "app.stats.calls", "12", ShapeItemCalls)?

	law = Browser.law!(page)?
	if law != "ok 19" {
		Err(RenderLaw(law))
	}?
	browser.close!()?
	Ok({})
}

expect_eq! = |page, js, want, label| {
	got = Browser.eval!(page, js)?
	if got == want Ok({}) else Err(Mismatch(label, got))
}
