# The debug check of the check host on shpadoinkle/examples/promises.roc. Each
# button breaks one promise the types do not enforce (docs 6.7). The host must
# name it in one `app.promises` line. Correct apps report none: Browser.law!
# fails on any line.
app [main!] {
	pf: platform "https://github.com/niclas-ahden/basic-cli/releases/download/0.29.0/GrSTLEKd6yw8orQ5ByQQVY3Htg59vZYaoHBvQELueiMB.tar.zst",
	playwright: "https://github.com/niclas-ahden/roc-playwright/releases/download/0.11.1/GJz6pEptEAmK2FqGnzJQUhF9cymdiV3vwETDdCDevAZ1.tar.zst",
}

import Browser

main! = |_args| {
	{ browser, page } = Browser.open!("promises", "#dup")?
	expect_eq!(page, "app.promises.length", "0", Mount)?

	# Duplicate keys of an each.
	page.find("#dup").click!()?
	expect_eq!(page, "app.promises.length", "1", DupCount)?
	expect_eq!(page, "app.promises.at(-1)", "broken promise: each keys: key \"k0\" is at items 0 and 2. The keys of an each must be unique among its items", Dup)?
	page.find("#reset").click!()?
	expect_eq!(page, "app.promises.length", "1", ResetClean)?

	# A quiet handler (on_click_at) that writes the list an each shows.
	page.find("#quiet").click!()?
	expect_eq!(page, "app.promises.length", "2", QuietCount)?
	expect_eq!(page, "app.promises.at(-1)", "broken promise: quiet handler: the \"click\" handler (on_at, on_input_at, on_click_at or on_select) wrote a list that an each shows: the item count of an each changed from \"2\" to \"3\"", Quiet)?
	page.find("#reset").click!()?
	expect_eq!(page, "app.promises.length", "2", ResetClean2)?

	# Two focus_keyed scopes with overlapping lenses: the write in "x" skips "y".
	page.find("#x").click!()?
	expect_eq!(page, "app.promises.length", "3", KeyedCount)?
	expect_eq!(page, "app.promises.at(-1)", "broken promise: focus_keyed: a write in scope \"x\" skipped scope \"y\", but it changed. The keys must name disjoint lenses: a hole changed from \"y=0\" to \"y=1\"", Keyed)?
	# The skipped scope is stale, so the render law is broken too.
	expect_eq!(page, "app.law.fails > 0", "true", KeyedLaw)?

	# A write to the model with no reply that holds it: no line.
	page.find("#log").click!()?
	expect_eq!(page, "app.promises.length", "3", LogClean)?
	# Two parts of the model that share a string: no line.
	page.find("#share").click!()?
	expect_eq!(page, "app.promises.length", "3", ShareClean)?
	# A reply that captures the model of the click.
	page.find("#capture").click!()?
	expect_eq!(page, "app.promises.length", "4", CaptureCount)?
	expect_eq!(page, "app.promises.at(-1).replace(/refcount \\d+, \\d+ in/, 'refcount N, N - 1 in')", "broken promise: model capture: a reply (time) of the \"click\" handler holds a part of the model (refcount N, N - 1 in the model), so the next write to it copies it. A handler must not capture the model in a reply or a task: the reply gets the model when it runs", Capture)?
	# One line for each reply, also when it waits during more updates.
	page.find("#log").click!()?
	expect_eq!(page, "app.promises.length", "4", CaptureOnce)?
	browser.close!()?
	Ok({})
}

expect_eq! = |page, js, want, label| {
	got = Browser.eval!(page, js)?
	if got == want Ok({}) else Err(Mismatch(label, got))
}
