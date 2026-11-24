# Shared state with composables (examples/shared/). The rows of an
# `each_with` read the shared state: a row write refreshes only its row, a
# write of the shared state (from a row, a root handler or the profile's
# `focus` of a part with the shared state) refreshes all rows. The render law and the promise
# checks hold after each update.
app [main!] {
	pf: platform "https://github.com/niclas-ahden/basic-cli/releases/download/0.32.0/3MnQnCrtfe6XS5qx58MnAGU6iWk8i1N24MYfoejcWeax.tar.zst",
	playwright: "https://github.com/niclas-ahden/roc-playwright/releases/download/0.15.1/3tP6sNB4zffazkHJkdzQTxcme4m7x2Fk6fzL7zFKj4C6.tar.zst",
}

import pf.Env
import playwright.Playwright exposing [assert!]
import Browser

main! = |_args| {
	{ browser, page } = Browser.open!("shared", "#products")?
	assert!(page.find("#products li:nth-child(1) .price").has_text("$4.00"))?
	assert!(page.find("header .cart").has_text("cart: 0"))?

	# "+" in the first row writes only that row: one text write.
	page.find("#products li:nth-child(1) .more").click!()?
	page.find("#products li:nth-child(1) .more").click!()?
	assert!(page.find("#products li:nth-child(1) .qty").has_text("2"))?
	ops = Browser.eval!(page, "app.stats.ops")?
	if ops != "1" {
		Err(OneRowWrite(ops))
	}?

	# "buy" writes the shared cart from a row: the header and every row show it.
	page.find("#products li:nth-child(1) .buy").click!()?
	assert!(page.find("header .cart").has_text("cart: 2"))?
	assert!(page.find("#products li:nth-child(3) .cart").has_text("cart: 2"))?
	assert!(page.find("#products li:nth-child(1) .qty").has_text("0"))?
	# The list is in a pair scope: "buy" writes the shared state, so every row refreshes
	# without a fingerprint call (W4; 24 with the fingerprint; 20 before the rows' "auto" flag).
	calls_are!(page, Env.var_str!("SHARED_BUY_CALLS") ?? "23")?

	# A reply in `scope("@local", ...)` writes only its row (W6): the calls of "+" in the
	# same row, no other row and no fingerprint.
	page.find("#products li:nth-child(2) .more").click!()?
	assert!(page.find("#products li:nth-child(2) .qty").has_text("1"))?
	plus = Browser.eval!(page, "app.stats.calls")?
	page.find("#products li:nth-child(2) .later").click!()?
	assert!(page.find("#products li:nth-child(2) .qty").has_text("2"))?
	later = Browser.eval!(page, "app.stats.calls")?
	if later != plus {
		Err(LaterCalls(later, plus))
	}?

	# A task node in `scope("@local", ...)`: the task the node starts writes only its row
	# (W7), with the calls of "+". Before, a task started by a subscription wrote all.
	page.find("#products li:nth-child(2) .auto").click!()?
	assert!(page.find("#products li:nth-child(2) .qty").has_text("3"))?
	task = Browser.eval!(page, "app.stats.calls")?
	want_task = Env.var_str!("SHARED_TASK_CALLS") ?? plus
	if task != want_task {
		Err(TaskCalls(task, want_task))
	}?

	# A root write of the shared currency: all rows refresh.
	page.find("#eur").click!()?
	assert!(page.find("#products li:nth-child(2) .price").has_text("€2.25"))?
	assert!(page.find("#products li:nth-child(3) .price").has_text("€5.40"))?

	# The login toggle in the profile (a `focus` of a part with the shared state): the badges and
	# the member prices in all rows change.
	page.find("#profile .auth-toggle").click!()?
	assert!(page.find("header .badge").has_text("ann"))?
	assert!(page.find("#products li:nth-child(1) .price").has_text("€3.24"))?
	page.find("#note").fill!("hello")?
	assert!(page.find("#profile .note").has_text("hello"))?

	Browser.labels!(page, "shared")?
	law = Browser.law!(page)?
	if !(law.starts_with("ok ")) {
		Err(RenderLaw(law))
	}?
	browser.close!()?
	Ok({})
}

# `want` "": no check (the hosts without sets).
calls_are! = |page, want| {
	if want == "" {
		return Ok({})
	}
	calls = Browser.eval!(page, "app.stats.calls")?
	if calls == want Ok({}) else Err(BuyCalls(calls, want))
}
