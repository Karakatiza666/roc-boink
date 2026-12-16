# A derived value on the check host (examples/derived/app.roc, op 16, docs/BOINK_CONSOLIDATE.md
# 11.2, step K1). `half` is `n // 2`; the derive reads `n`, its two readers (the "half"
# text and the `show` flag) read its place `half`. A write of `n` that keeps `half` runs the
# derive and calls only the `n` hole; a write that changes it wakes its two readers too. A
# write of `title` does not run the derive and calls only the title hole. The debug check
# finds no broken promise and the render law holds: a derive whose read set misses `n` makes
# the check host say "derived" (the K1 mutant), so this test fails on it.
app [main!] {
	pf: platform "https://github.com/Karakatiza666/basic-cli/releases/download/0.32.0-boink.1/CbqrJzn3RpXkHWXfzy7ypHX1B9VMYdBNa38L7SnaxrME.tar.zst",
	playwright: "https://github.com/niclas-ahden/roc-playwright/releases/download/0.15.1/3tP6sNB4zffazkHJkdzQTxcme4m7x2Fk6fzL7zFKj4C6.tar.zst",
}

import Browser

main! = |_args| {
	{ browser, page } = Browser.open!("derived", "#inc")?
	expect_eq!(page, text("half"), "half 0", Mount)?
	expect_eq!(page, "document.getElementById('big') === null", "true", MountHidden)?

	# n 0 -> 1: half stays 0. The derive gives [], so no reader is called: only the `n` hole.
	page.find("#inc").click!()?
	expect_eq!(page, text("n"), "1", Inc1)?
	expect_eq!(page, "app.stats.calls", "1", Inc1Calls)?

	# n 1 -> 2: half 0 -> 1. The `n` hole and the two readers.
	page.find("#inc").click!()?
	expect_eq!(page, text("half"), "half 1", Inc2)?
	expect_eq!(page, "app.stats.calls", "3", Inc2Calls)?

	# n 2 -> 3 -> 4: half 1 -> 1 -> 2, and the show mounts its part.
	page.find("#inc").click!()?
	expect_eq!(page, "app.stats.calls", "1", Inc3Calls)?
	page.find("#inc").click!()?
	expect_eq!(page, text("half"), "half 2", Inc4)?
	expect_eq!(page, text("big"), "big", Inc4Big)?

	# A write of title: the derive does not run (its read set is `n`); only the title hole.
	page.find("#title").click!()?
	expect_eq!(page, text("t"), "t!", Title)?
	expect_eq!(page, "app.stats.calls", "1", TitleCalls)?

	law = Browser.law!(page)?
	if law != "ok 6" {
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
