# Subscription lifetimes on shpadoinkle/examples/subs.roc. A subscription runs
# while its block is mounted: it stops when a `show` hides its branch, when a
# `switch` changes the branch, and when its `each` item is removed.
app [main!] {
	pf: platform "https://github.com/niclas-ahden/basic-cli/releases/download/0.29.0/GrSTLEKd6yw8orQ5ByQQVY3Htg59vZYaoHBvQELueiMB.tar.zst",
	playwright: "https://github.com/niclas-ahden/roc-playwright/releases/download/0.11.1/GJz6pEptEAmK2FqGnzJQUhF9cymdiV3vwETDdCDevAZ1.tar.zst",
}

import pf.Sleep
import playwright.Playwright exposing [assert!]
import Browser

items_js = "[...document.querySelectorAll('li')].map((l) => l.firstChild.data).join(' ')"

main! = |_args| {
	{ browser, page } = Browser.open!("subs", "#toggle")?
	# One subscription in each item, one in the show branch, one in switch branch "a".
	expect_eq!(page, "app.subs()", "4", Mount)?

	# Each item ticks on its own item, also after the items move.
	assert!(page.find("#shown-ticks").not_has_text("0"))?
	page.find("#reverse").click!()?
	before = Browser.eval!(page, items_js)?
	Sleep.millis!(300)
	after = Browser.eval!(page, items_js)?
	if before == after or !after.starts_with("b:") {
		Err(ItemsDoNotTick(before, after))
	}?

	# show hides the branch: its subscription stops firing.
	page.find("#toggle").click!()?
	expect_eq!(page, "app.subs()", "3", HiddenShow)?
	hidden_at = Browser.eval!(page, "document.getElementById('shown-ticks').textContent")?
	Sleep.millis!(400)
	expect_eq!(page, "document.getElementById('shown-ticks').textContent", hidden_at, HiddenShowTicks)?

	# switch to branch "b": the subscription of branch "a" stops.
	page.find("#mode").click!()?
	expect_eq!(page, "app.subs()", "2", SwitchBranch)?
	branch_at = Browser.eval!(page, "document.getElementById('branch-ticks').textContent")?
	Sleep.millis!(400)
	expect_eq!(page, "document.getElementById('branch-ticks').textContent", branch_at, SwitchTicks)?

	# Remove an item: its subscription stops.
	page.find("li:nth-child(1) .del").click!()?
	expect_eq!(page, "app.subs()", "1", ItemRemoved)?

	# show again: a new subscription, the count goes on.
	page.find("#toggle").click!()?
	expect_eq!(page, "app.subs()", "2", ShownAgain)?
	assert!(page.find("#shown-ticks").not_has_text(hidden_at))?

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
