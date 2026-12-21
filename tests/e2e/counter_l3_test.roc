# The counter on the block host: two clicks on "+", one on "-". Each click
# writes one text node. The render law holds after each update.
app [main!] {
	pf: platform "https://github.com/niclas-ahden/basic-cli/releases/download/0.33.0/Fq5bDZLSFweKhmVmrg3pQQykCJmvqZsmijkN9fLwARv2.tar.zst",
	playwright: "https://github.com/niclas-ahden/roc-playwright/releases/download/0.15.1/3tP6sNB4zffazkHJkdzQTxcme4m7x2Fk6fzL7zFKj4C6.tar.zst",
}

import playwright.Playwright exposing [assert!]
import Browser

main! = |_args| {
	{ browser, page } = Browser.open!("counter_l3", "#increment")?

	page.find("#increment").click!()?
	page.find("#increment").click!()?
	assert!(page.find("#app div").has_text("+2-"))?

	page.find("#decrement").click!()?
	assert!(page.find("#app div").has_text("+1-"))?
	ops = Browser.eval!(page, "app.stats.ops")?
	if ops != "1" {
		Err(OneTextWritePerClick(ops))
	}?
	law = Browser.law!(page)?
	if law != "ok 4" {
		Err(RenderLaw(law))
	}?

	browser.close!()?
	Ok({})
}

# Parts adapted from Joy (niclas-ahden/joy, Apache-2.0; licenses/joy/), changed.
