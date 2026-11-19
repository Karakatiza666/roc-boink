# The modal example on the block host (a port of reference/joy/tests/e2e/modal_test.roc).
# show_modal! opens the <dialog> as a real modal, close_modal! closes it.
app [main!] {
	pf: platform "https://github.com/niclas-ahden/basic-cli/releases/download/0.32.0/3MnQnCrtfe6XS5qx58MnAGU6iWk8i1N24MYfoejcWeax.tar.zst",
	playwright: "https://github.com/niclas-ahden/roc-playwright/releases/download/0.15.1/3tP6sNB4zffazkHJkdzQTxcme4m7x2Fk6fzL7zFKj4C6.tar.zst",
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
