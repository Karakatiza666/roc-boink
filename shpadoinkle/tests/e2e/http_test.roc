# The fetch app on the block host (a port of platform/tests/e2e/http_test.roc),
# with the browser's own fetch against shpadoinkle/www/serve.mjs: a GET with a
# JSON body, a 404, a POST with a body and a header, a request that does not
# complete, and a timeout.
app [main!] {
	pf: platform "https://github.com/niclas-ahden/basic-cli/releases/download/0.29.0/GrSTLEKd6yw8orQ5ByQQVY3Htg59vZYaoHBvQELueiMB.tar.zst",
	playwright: "https://github.com/niclas-ahden/roc-playwright/releases/download/0.11.1/GJz6pEptEAmK2FqGnzJQUhF9cymdiV3vwETDdCDevAZ1.tar.zst",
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
