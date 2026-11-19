# The fetch app on the block host (a port of reference/joy/tests/e2e/http_test.roc),
# with the browser's own fetch against platforms/shpadoinkle/www/serve.mjs: a GET with a
# JSON body, a 404, a POST with a body and a header, a request that does not
# complete, and a timeout.
app [main!] {
	pf: platform "https://github.com/niclas-ahden/basic-cli/releases/download/0.32.0/3MnQnCrtfe6XS5qx58MnAGU6iWk8i1N24MYfoejcWeax.tar.zst",
	playwright: "https://github.com/niclas-ahden/roc-playwright/releases/download/0.15.1/3tP6sNB4zffazkHJkdzQTxcme4m7x2Fk6fzL7zFKj4C6.tar.zst",
}

import playwright.Playwright exposing [assert!]
import Browser

state = "#state"

main! = |_args| {
	{ browser, page } = Browser.open!("fetch", "#load")?
	assert!(page.find(state).has_text("nothing yet"))?

	page.find("#load").click!()?
	assert!(page.find(state).has_text("loaded: A real fetch, answered by the dev server."))?

	page.find("#load-missing").click!()?
	assert!(page.find(state).has_text("error: Request failed with status 404"))?

	# The server sends the body back, and the x-test header as x-echo.
	page.find("#post").click!()?
	assert!(page.find(state).has_text("echo 200: hello (yes)"))?

	page.find("#unreachable").click!()?
	assert!(page.find(state).has_text("error: The request never completed"))?

	page.find("#slow").click!()?
	assert!(page.find(state).has_text("error: The request timed out"))?

	law = Browser.law!(page)?
	if law != "ok 11" {
		Err(RenderLaw(law))
	}?
	browser.close!()?
	Ok({})
}
