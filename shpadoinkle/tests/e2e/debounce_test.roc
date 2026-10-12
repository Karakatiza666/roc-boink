# The debounce example on the block host (a port of
# platform/tests/e2e/debounce_test.roc). Three key presses start the
# "search" timer three times: one search runs, with the last text. Cancel
# drops a waiting timer.
app [main!] {
	pf: platform "https://github.com/niclas-ahden/basic-cli/releases/download/0.29.0/GrSTLEKd6yw8orQ5ByQQVY3Htg59vZYaoHBvQELueiMB.tar.zst",
	playwright: "https://github.com/niclas-ahden/roc-playwright/releases/download/0.11.1/GJz6pEptEAmK2FqGnzJQUhF9cymdiV3vwETDdCDevAZ1.tar.zst",
}

import pf.Sleep
import playwright.Playwright exposing [assert!]
import Browser

main! = |_args| {
	{ browser, page } = Browser.open!("debounce", "#search")?

	page.key_type!("#search", "joy")?
	assert!(page.find("#searches").has_text("searches: 1"))?
	assert!(page.find("#searched").has_text("searched for: joy"))?

	# The timer ran one time.
	Sleep.millis!(300)
	assert!(page.find("#searches").has_text("searches: 1"))?

	# The key is free again: one more key press starts a new timer.
	page.key_type!("#search", "x")?
	assert!(page.find("#searches").has_text("searches: 2"))?
	assert!(page.find("#searched").has_text("searched for: joyx"))?

	# Cancel in the 200 ms window: the timer does not run. The reply goes back to the host as dropped.
	_ = page.evaluate!("(document.getElementById('search').value += 'z', document.getElementById('search').dispatchEvent(new Event('input', { bubbles: true })), document.getElementById('cancel').click(), 'ok')")?
	Sleep.millis!(400)
	assert!(page.find("#searches").has_text("searches: 2"))?

	law = Browser.law!(page)?
	if !law.starts_with("ok ") {
		Err(RenderLaw(law))
	}?
	browser.close!()?
	Ok({})
}
