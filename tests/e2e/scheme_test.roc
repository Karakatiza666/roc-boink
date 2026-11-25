# The colour scheme example (docs/COLOR_SCHEME_DESIGN.md, step M1): `Html.on_scheme` and
# `Html.on_reduced_motion` give one turn when they mount, with the browser's preference.
# roc-playwright has no `emulateMedia`, so this is the default case only (light, no
# reduced motion); tests/e2e/parity.mjs (scripts/parity-web.sh) checks the changes.
app [main!] {
	pf: platform "https://github.com/niclas-ahden/basic-cli/releases/download/0.32.0/3MnQnCrtfe6XS5qx58MnAGU6iWk8i1N24MYfoejcWeax.tar.zst",
	playwright: "https://github.com/niclas-ahden/roc-playwright/releases/download/0.15.1/3tP6sNB4zffazkHJkdzQTxcme4m7x2Fk6fzL7zFKj4C6.tar.zst",
}

import playwright.Playwright exposing [assert!]
import Browser

main! = |_args| {
	{ browser, page } = Browser.open!("scheme", "#scheme")?

	# The mount turns: one per subscription.
	assert!(page.find("#log").has_text("scheme light, motion no-preference"))?
	assert!(page.find("#scheme").has_text("light"))?
	assert!(page.find("#motion").has_text("no-preference"))?
	subs = Browser.eval!(page, "app.subs()")?
	if subs != "2" {
		Err(SubsNotRunning(subs))
	}?

	law = Browser.law!(page)?
	if !law.starts_with("ok ") {
		Err(RenderLaw(law))
	}?
	browser.close!()?
	Ok({})
}
