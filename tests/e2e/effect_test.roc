# A keyed task node (examples/effect/app.roc, docs/BOINK_CONSOLIDATE.md 4.2, steps X0 and X1).
# The key changes 3 times (the `show` mounts the node with key "a", then "b", then "c"):
# 3 tasks start, each with the key of its mount; the first two are canceled (their defers
# apply, their task ends) and the third runs. The host compiles the node's branch one time
# for all keys (`stat_compiles`, check host): a `switch` per key (the old `task_of`)
# compiled it 3 times. The render law holds after every update.
app [main!] {
	pf: platform "https://github.com/Karakatiza666/basic-cli/releases/download/0.32.0-boink.1/CbqrJzn3RpXkHWXfzy7ypHX1B9VMYdBNa38L7SnaxrME.tar.zst",
	playwright: "https://github.com/niclas-ahden/roc-playwright/releases/download/0.15.1/3tP6sNB4zffazkHJkdzQTxcme4m7x2Fk6fzL7zFKj4C6.tar.zst",
}

import pf.Sleep
import Browser

compiles_js = "app.exports.stat_compiles()"

main! = |_args| {
	{ browser, page } = Browser.open!("effect", "#on")?
	before = U64.from_str(Browser.eval!(page, compiles_js)?) ?? 0

	page.find("#on").click!()?
	wait_eq!(page, text("started"), "1", StartA, 40)?
	page.find("#b").click!()?
	wait_eq!(page, text("started"), "2", StartB, 40)?
	page.find("#c").click!()?
	wait_eq!(page, text("started"), "3", StartC, 40)?

	# Each task saw the key of its mount; the two old ones were canceled; one runs.
	wait_eq!(page, "${text("ended")} + '|' + app.tasks()", "2|1", Cancels, 40)?
	expect_eq!(page, text("seen"), "c", Seen)?
	after = U64.from_str(Browser.eval!(page, compiles_js)?) ?? 0
	if after - before != 1 {
		Err(Compiles(after - before))
	}?

	law = Browser.law!(page)?
	if !law.starts_with("ok ") {
		Err(RenderLaw(law))
	}?
	browser.close!()?
	Ok({})
}

text = |id| "document.getElementById('${id}').textContent"

expect_eq! = |page, js, want, label| {
	got = Browser.eval!(page, js)?
	if got == want Ok({}) else Err(Mismatch(label, got))
}

# Poll every 100 ms, `tries` times.
wait_eq! = |page, js, want, label, tries| {
	got = Browser.eval!(page, js)?
	if got == want {
		Ok({})
	} else if tries == 0 {
		Err(Mismatch(label, got))
	} else {
		Sleep.millis!(100)?
		wait_eq!(page, js, want, label, tries - 1)
	}
}
