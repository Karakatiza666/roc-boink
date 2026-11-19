# The ports example on the block host (a port of reference/joy/tests/e2e/ports_test.roc).
# The test acts as the embedding page with the `app` handle of index.html:
# app.sendPort fires the port subscription, app.onPort gets what port_send! sends.
# At level 3 the subscription is hidden, so a later send does nothing, and its
# source stops: `app.subs()` counts the running sources (the host drops a late
# fire for a freed block, so only the count shows a leaked source).
app [main!] {
	pf: platform "https://github.com/niclas-ahden/basic-cli/releases/download/0.32.0/3MnQnCrtfe6XS5qx58MnAGU6iWk8i1N24MYfoejcWeax.tar.zst",
	playwright: "https://github.com/niclas-ahden/roc-playwright/releases/download/0.15.1/3tP6sNB4zffazkHJkdzQTxcme4m7x2Fk6fzL7zFKj4C6.tar.zst",
}

import playwright.Playwright exposing [assert!]
import Browser

level = "#level"

main! = |_args| {
	{ browser, page } = Browser.open!("ports", "#app pre")?

	_ = page.evaluate!("(window.__levels = [], app.onPort('level', (v) => window.__levels.push(v)), 'ok')")?
	subs_before = Browser.eval!(page, "app.subs()")?
	if subs_before != "1" {
		Err(SubNotRunning(subs_before))
	}?

	_ = page.evaluate!("(app.sendPort('excitement', ''), 'ok')")?
	assert!(page.find(level).has_text("Your excitement level for Roc: 1"))?

	_ = page.evaluate!("(app.sendPort('excitement', ''), 'ok')")?
	_ = page.evaluate!("(app.sendPort('excitement', ''), 'ok')")?
	assert!(page.find(level).has_text("Your excitement level for Roc: 3"))?
	assert!(page.find("#capped").has_text("Whoah, let's calm down! I've stopped the ticker."))?
	subs_after = Browser.eval!(page, "app.subs()")?
	if subs_after != "0" {
		Err(SubStillRunning(subs_after))
	}?

	_ = page.evaluate!("(app.sendPort('excitement', ''), 'ok')")?
	assert!(page.find(level).has_text("Your excitement level for Roc: 3"))?

	levels = Browser.eval!(page, "window.__levels.join(',')")?
	law = Browser.law!(page)?
	browser.close!()?
	if law != "ok 4" {
		Err(RenderLaw(law))
	}?
	if levels == "1,2,3" Ok({}) else Err(OutgoingPortWrong(levels))
}
