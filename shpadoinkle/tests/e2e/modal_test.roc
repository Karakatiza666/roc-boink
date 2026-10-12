# The modal example on the block host (a port of platform/tests/e2e/modal_test.roc).
# show_modal! opens the <dialog> as a real modal, close_modal! closes it.
app [main!] {
	pf: platform "https://github.com/niclas-ahden/basic-cli/releases/download/0.29.0/GrSTLEKd6yw8orQ5ByQQVY3Htg59vZYaoHBvQELueiMB.tar.zst",
	playwright: "https://github.com/niclas-ahden/roc-playwright/releases/download/0.11.1/GJz6pEptEAmK2FqGnzJQUhF9cymdiV3vwETDdCDevAZ1.tar.zst",
}

import playwright.Playwright exposing [assert!]
import Browser

main! = |_args| {
	{ browser, page } = Browser.open!("modal", "#open")?
	assert!(page.find("#prompt").is_hidden())?

	page.find("#open").click!()?
	assert!(page.find("#prompt").is_visible())?
	# Only showModal makes it modal. The open attribute alone does not.
	modal = Browser.eval!(page, "document.querySelector('#confirm').matches(':modal')")?
	if modal != "true" {
		Err(NotModal(modal))
	}?

	page.find("#yes").click!()?
	assert!(page.find("#prompt").is_hidden())?
	assert!(page.find("#counts").has_text("opened 1, confirmed 1"))?

	law = Browser.law!(page)?
	if law != "ok 3" {
		Err(RenderLaw(law))
	}?
	browser.close!()?
	Ok({})
}
