# Writes stay in place: shpadoinkle/examples/copies.roc has lists of 50,000
# numbers (400 KB). After each handler or reply, `app.stats.write` is the
# bytes Roc allocated in that call. A copied list is 400 KB or more, a write
# in place is a few small values, so the limit is 4 KB.
app [main!] {
	pf: platform "https://github.com/niclas-ahden/basic-cli/releases/download/0.29.0/GrSTLEKd6yw8orQ5ByQQVY3Htg59vZYaoHBvQELueiMB.tar.zst",
	playwright: "https://github.com/niclas-ahden/roc-playwright/releases/download/0.11.1/GJz6pEptEAmK2FqGnzJQUhF9cymdiV3vwETDdCDevAZ1.tar.zst",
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

	# An item handler with a Ctx: the item leaves the list while the handler runs.
	page.find("ul > li:nth-child(2) .ctx").click!()?
	assert!(page.find("ul > li:nth-child(2) span").has_text("b=2"))?
	in_place!(page, ItemCtx)?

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
	in_place!(page, SelItemCtx)?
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
