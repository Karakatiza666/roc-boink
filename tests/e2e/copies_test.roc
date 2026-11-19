# Writes stay in place: examples/copies.roc has lists of 50,000
# numbers (400 KB). After each handler or reply, `app.stats.write` is the
# bytes Roc allocated in that call. A copied list is 400 KB or more, a write
# in place is a few small values, so the limit is 4 KB.
app [main!] {
	pf: platform "https://github.com/niclas-ahden/basic-cli/releases/download/0.32.0/3MnQnCrtfe6XS5qx58MnAGU6iWk8i1N24MYfoejcWeax.tar.zst",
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

	# An item handler with a Ctx: the item stays in its place in the list while the
	# handler runs (F1, docs/gpu/improve-A-model.md 4.1: so any lawful lens round-trips),
	# so the handler's item is shared, and its write copies the one list it changes
	# (400 KB), not the item list or the model.
	page.find("ul > li:nth-child(2) .ctx").click!()?
	assert!(page.find("ul > li:nth-child(2) span").has_text("b=2"))?
	one_copy!(page, ItemCtx)?

	# A reply in an item. The last update is the reply.
	page.find("ul > li:nth-child(3) .later").click!()?
	assert!(page.find("ul > li:nth-child(3) span").has_text("c=1"))?
	in_place!(page, ItemReply)?

	# A quiet handler (`on_click_at`) writes through its lens.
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

	law = Browser.law!(page)?
	browser.close!()?
	if law == "ok 11" Ok({}) else Err(RenderLaw(law))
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
