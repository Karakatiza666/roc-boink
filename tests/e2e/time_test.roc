# The time example on the block host (a port of reference/joy/tests/e2e/time_test.roc).
# An `every` node ticks with the real clock. Pause hides its `show` branch:
# the block is freed, its timer stops. Unpause mounts a new timer.
app [main!] {
	pf: platform "https://github.com/niclas-ahden/basic-cli/releases/download/0.32.0/3MnQnCrtfe6XS5qx58MnAGU6iWk8i1N24MYfoejcWeax.tar.zst",
	playwright: "https://github.com/niclas-ahden/roc-playwright/releases/download/0.15.1/3tP6sNB4zffazkHJkdzQTxcme4m7x2Fk6fzL7zFKj4C6.tar.zst",
}

import pf.Sleep
import playwright.Playwright exposing [assert!]
import Browser

level = "#level"

main! = |_args| {
	{ browser, page } = Browser.open!("time", level)?

	# The subscription ticks by itself.
	assert!(page.find(level).not_has_text("Your excitement level for Roc: 0"))?

	# A moment keeps the time of the last tick, a real timestamp.
	page.find("#remember").click!()?
	moment = page.find("#moments p").text!()?
	if !moment.starts_with("Level ") or moment.contains("reached at 0") {
		Err(MomentWithoutClock(moment))?
	}

	# Pause frees the block of the subscription, so its interval stops.
	page.find("#pause").click!()?
	paused_at = page.find(level).text!()?
	subs = Browser.eval!(page, "app.subs()")?
	if subs != "0" {
		Err(SubStillRunning(subs))
	}?
	Sleep.millis!(1500)?
	assert!(page.find(level).has_text(paused_at))?

	# Unpause mounts the subscription again: a new interval ticks.
	page.find("#pause").click!()?
	assert!(page.find(level).not_has_text(paused_at))?

	law = Browser.law!(page)?
	if !law.starts_with("ok ") {
		Err(RenderLaw(law))
	}?
	browser.close!()?
	Ok({})
}
