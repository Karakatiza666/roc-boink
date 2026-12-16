# Writes stay in place: examples/copies/app.roc has lists of 50,000
# numbers (400 KB). After each handler or reply, `app.stats.write` is the
# bytes Roc allocated in that call. A copied list is 400 KB or more, a write
# in place is a few small values, so the limit is 4 KB.
app [main!] {
	pf: platform "https://github.com/Karakatiza666/basic-cli/releases/download/0.32.0-boink.1/CbqrJzn3RpXkHWXfzy7ypHX1B9VMYdBNa38L7SnaxrME.tar.zst",
	playwright: "https://github.com/niclas-ahden/roc-playwright/releases/download/0.15.1/3tP6sNB4zffazkHJkdzQTxcme4m7x2Fk6fzL7zFKj4C6.tar.zst",
}

import playwright.Playwright exposing [assert!]
import Browser

main! = |_args| {
	{ browser, page } = Browser.open!("copies", "#root")?

	# A root handler and a handler in a focus.
	page.find("#root").click!()?
	assert!(page.find("#big").has_text("1"))?
	in_place!(page, Root)?
	page.find("#focus").click!()?
	assert!(page.find("#big").has_text("2"))?
	in_place!(page, Focus)?

	# An item handler: the `each` zoom writes the item with `List.update`.
	page.find("ul > li:nth-child(2) .inc").click!()?
	assert!(page.find("ul > li:nth-child(2) span").has_text("b=1"))?
	in_place!(page, Item)?

	# An item handler with a Ctx in an `each`: it reads its item in place, so the item is
	# shared with the list while it runs, and its write copies the one list of the item it
	# changes (400 KB), not the item list or the model (RL2: a list the lens computes
	# round-trips then too).
	page.find("ul > li:nth-child(2) .ctx").click!()?
	assert!(page.find("ul > li:nth-child(2) span").has_text("b=2"))?
	one_copy!(page, ItemCtx)?

	# A reply in an item. The last update is the reply.
	page.find("ul > li:nth-child(3) .later").click!()?
	assert!(page.find("ul > li:nth-child(3) span").has_text("c=1"))?
	in_place!(page, ItemReply)?

	# A labelled root handler (`.writes("big")`) writes through its lens.
	page.find("#at").click!()?
	assert!(page.find("#big").has_text("3"))?
	in_place!(page, At)?

	# An item of an `each_sel`: the item is an `Html.Sel`, `map` writes it.
	page.find("ol > li:nth-child(2) .inc").click!()?
	assert!(page.find("ol > li:nth-child(2) span").has_text("q=1"))?
	in_place!(page, SelItem)?
	page.find("ol > li:nth-child(2) .ctx").click!()?
	assert!(page.find("ol > li:nth-child(2) span").has_text("q=2"))?
	one_copy!(page, SelItemCtx)?
	page.find("ol > li:nth-child(2) .sel").click!()?
	assert!(page.find("ol > li:nth-child(2)").has_class("on"))?
	in_place!(page, Select)?

	# An `each_computed` writes as an `each` does: a Ctx item handler copies the one list of
	# the item it changes, and a plain item handler is in place.
	page.find("menu > li:nth-child(2) .ctx").click!()?
	assert!(page.find("menu > li:nth-child(2) span").has_text("y=1"))?
	one_copy!(page, ComputedItemCtx)?
	page.find("menu > li:nth-child(2) .inc").click!()?
	assert!(page.find("menu > li:nth-child(2) span").has_text("y=2"))?
	in_place!(page, ComputedItem)?

	law = Browser.law!(page)?
	browser.close!()?
	if law != "ok 13" Err(RenderLaw(law)) else template!({})
}

# The template twin (examples/copies_tpl, RL2b): a Ctx item handler that appends to the item's
# list writes it in place, in a plain `{#each}` and in one over a filtered list. The first
# append grows the list (a new buffer), so the second is the one checked. Then a `map` statement
# over 100,000 cells (PF4, E6).
template! = |{}| {
	{ browser, page } = Browser.open!("copies_tpl", "ol")?
	page.find("ul > li:nth-child(2) .ctx").click!()?
	page.find("ul > li:nth-child(2) .ctx").click!()?
	assert!(page.find("ul > li:nth-child(2) span").has_text("b=50002"))?
	in_place!(page, TplItemCtx)?
	page.find("ol > li:nth-child(2) .ctx").click!()?
	page.find("ol > li:nth-child(2) .ctx").click!()?
	assert!(page.find("ol > li:nth-child(2) span").has_text("c=50002"))?
	in_place!(page, TplFilteredItemCtx)?
	# PF4 (E6): a `map` statement over 100,000 cells (800 KB or more) writes the list in place:
	# the report and the walk allocate a few small values. The first call writes the list the
	# model got from `init!`, the second one the list the first call wrote.
	page.find(".map").click!()?
	assert!(page.find(".cell").has_text("1"))?
	in_place!(page, TplMap)?
	page.find(".map").click!()?
	assert!(page.find(".cell").has_text("2"))?
	in_place!(page, TplMapAgain)?
	law = Browser.law!(page)?
	browser.close!()?
	if law.starts_with("ok ") Ok({}) else Err(RenderLaw(law))
}

in_place! = |page, label| {
	bytes = Browser.eval!(page, "app.stats.write")?
	n = U64.from_str(bytes) ?? 0
	if n < 4096 Ok({}) else Err(Copied(label, bytes))
}

# One list of the item copied, nothing more (a list is 400 KB).
one_copy! = |page, label| {
	bytes = Browser.eval!(page, "app.stats.write")?
	n = U64.from_str(bytes) ?? 0
	if n >= 400_000 and n < 600_000 Ok({}) else Err(NotOneCopy(label, bytes))
}
