# The child form of a derived value on the check host (examples/computed/app.roc, `Html.computed`,
# docs/BOINK_CONSOLIDATE.md 11.8, step K2). `half` is `n // 2`; its child (the "half" text
# and a `show`) reads only the value. A write of `n` that keeps `half` calls only the `n`
# hole; a change calls the two holes of the child in the same nodes (a mark on the `p`
# stays). The parity child has the value in a static text, so each new value mounts it
# again (the mark goes). A write of `title` runs no derive. Each mutant fails here: a child
# not woken by a new value keeps "half 0"; a remount skipped on a new shape keeps "even".
app [main!] {
	pf: platform "https://github.com/Karakatiza666/basic-cli/releases/download/0.32.0-boink.1/CbqrJzn3RpXkHWXfzy7ypHX1B9VMYdBNa38L7SnaxrME.tar.zst",
	playwright: "https://github.com/niclas-ahden/roc-playwright/releases/download/0.15.1/3tP6sNB4zffazkHJkdzQTxcme4m7x2Fk6fzL7zFKj4C6.tar.zst",
}

import Browser

main! = |_args| {
	{ browser, page } = Browser.open!("computed", "#inc")?
	expect_eq!(page, text("half"), "half 0", Mount)?
	expect_eq!(page, text("parity"), "even", MountParity)?
	expect_eq!(page, "document.getElementById('big') === null", "true", MountHidden)?
	mark!(page)?

	# n 0 -> 1: half stays 0: only the `n` hole. The parity is a new shape: a new `p`.
	page.find("#inc").click!()?
	expect_eq!(page, text("n"), "1", Inc1)?
	expect_eq!(page, text("parity"), "odd", Inc1Parity)?
	expect_eq!(page, "app.stats.calls", "1", Inc1Calls)?
	expect_eq!(page, "document.getElementById('parity').k2 === undefined", "true", Inc1Remount)?
	mark!(page)?

	# n 1 -> 2: half 0 -> 1, the same shape: the `n` hole and the two holes of the child, in the same nodes.
	page.find("#inc").click!()?
	expect_eq!(page, text("half"), "half 1", Inc2)?
	expect_eq!(page, text("parity"), "even", Inc2Parity)?
	expect_eq!(page, "app.stats.calls", "3", Inc2Calls)?
	expect_eq!(page, "document.getElementById('half').k2", "1", Inc2Kept)?

	# n 2 -> 3 -> 4: half 1 -> 1 -> 2, and the show mounts its part.
	page.find("#inc").click!()?
	expect_eq!(page, "app.stats.calls", "1", Inc3Calls)?
	page.find("#inc").click!()?
	expect_eq!(page, text("half"), "half 2", Inc4)?
	expect_eq!(page, text("big"), "big", Inc4Big)?
	expect_eq!(page, "document.getElementById('half').k2", "1", Inc4Kept)?

	# A write of title: no derive runs (they read `n`); only the title hole.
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

# Mark the `p` nodes of the two children: a node the host keeps keeps its mark.
mark! = |page| {
	_ = Browser.eval!(page, "(document.getElementById('half').k2 = 1, document.getElementById('parity').k2 = 1)")?
	Ok({})
}

expect_eq! = |page, js, want, label| {
	got = Browser.eval!(page, js)?
	if got == want Ok({}) else Err(Mismatch(label, got))
}
