# The navigation app on the block host (a port of
# reference/joy/tests/e2e/navigation_test.roc), with the real History API:
# replace_url! keeps the history, push_url! adds an entry, Back fires
# popstate for on_url_change, and navigate! loads the page again.
app [main!] {
	pf: platform "https://github.com/niclas-ahden/basic-cli/releases/download/0.32.0/3MnQnCrtfe6XS5qx58MnAGU6iWk8i1N24MYfoejcWeax.tar.zst",
	playwright: "https://github.com/niclas-ahden/roc-playwright/releases/download/0.15.1/3tP6sNB4zffazkHJkdzQTxcme4m7x2Fk6fzL7zFKj4C6.tar.zst",
}

import playwright.Playwright exposing [assert!]
import Browser

query = "#query"

main! = |_args| {
	{ browser, page } = Browser.open!("navigation", "#search")?

	page.find("#search").fill!("first")?
	page.find("#search").fill!("hats on")?
	assert!(page.url_contains("?q=hats%20on"))?

	page.find("#push").click!()?
	assert!(page.url_contains("?demo=push"))?
	assert!(page.find(query).has_text("Current query: hats on"))?

	page.find("#search").fill!("second")?

	_ = page.evaluate!("(history.back(), 'ok')")?
	assert!(page.find(query).has_text("Current query: hats on"))?
	assert!(page.url_contains("?q=hats%20on"))?
	law = Browser.law!(page)?
	if !law.starts_with("ok ") {
		Err(RenderLaw(law))
	}?

	# A full page load: init! reads the query from current_url!, and ?reloaded=1 has none.
	page.find("#reload").click!()?
	assert!(page.url_contains("?reloaded=1"))?
	assert!(page.find(query).has_text("Current query:"))?

	# init! reads the query of the URL it starts with.
	base = Browser.base!({})
	page.navigate!("${base}/navigation/?q=deep%20link")?
	assert!(page.find(query).has_text("Current query: deep link"))?
	law2 = Browser.law!(page)?
	if law2 != "ok 2" {
		Err(RenderLaw(law2))
	}?

	browser.close!()?
	Ok({})
}
