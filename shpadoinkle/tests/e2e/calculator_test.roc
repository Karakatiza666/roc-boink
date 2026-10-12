# The calculator on the block host (apps/calculator_shp/): lifted parts, and
# an effectful handler whose reply is applied to the state at reply time.
app [main!] {
	pf: platform "https://github.com/niclas-ahden/basic-cli/releases/download/0.29.0/GrSTLEKd6yw8orQ5ByQQVY3Htg59vZYaoHBvQELueiMB.tar.zst",
	playwright: "https://github.com/niclas-ahden/roc-playwright/releases/download/0.11.1/GJz6pEptEAmK2FqGnzJQUhF9cymdiV3vwETDdCDevAZ1.tar.zst",
}

import playwright.Playwright exposing [assert!]
import Browser

main! = |_args| {
	{ browser, page } = Browser.open!("calculator_shp", "select")?

	page.find("input:nth-of-type(1)").fill!("7")?
	page.find("input:nth-of-type(2)").fill!("5")?
	assert!(page.find("#app div").contains_text("= 12"))?

	# roc-playwright has no select action, so the change event is sent from JS.
	_ = page.evaluate!("(() => { const s = document.querySelector('select'); s.value = 'Mul'; s.dispatchEvent(new Event('change', { bubbles: true })); return 'ok' })()")?
	assert!(page.find("#app div").contains_text("= 35"))?

	# The reply arrives after a later write to another part. It changes only its own part.
	page.find("button").click!()?
	page.find("input:nth-of-type(1)").fill!("8")?
	assert!(page.find("#app div").contains_text("= 40fetch42"))?

	law = Browser.law!(page)?
	if law != "ok 7" {
		Err(RenderLaw(law))
	}?

	browser.close!()?
	Ok({})
}
