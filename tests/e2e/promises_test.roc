# The debug check of the check host on examples/promises.roc. Each
# button breaks one promise the types do not enforce (docs 6.7). The host must
# name it in one `app.promises` line. Correct apps report none: Browser.law!
# fails on any line.
app [main!] {
	pf: platform "https://github.com/niclas-ahden/basic-cli/releases/download/0.32.0/3MnQnCrtfe6XS5qx58MnAGU6iWk8i1N24MYfoejcWeax.tar.zst",
	playwright: "https://github.com/niclas-ahden/roc-playwright/releases/download/0.15.1/3tP6sNB4zffazkHJkdzQTxcme4m7x2Fk6fzL7zFKj4C6.tar.zst",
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
	expect_eq!(page, "app.promises.at(-1)", "broken promise: quiet handler: the \"click\" handler (.quiet(), on_at, on_input_at, on_click_at or on_select) wrote a list that an each shows: the item count of an each changed from \"2\" to \"3\"", Quiet)?
	page.find("#reset").click!()?
	expect_eq!(page, "app.promises.length", "2", ResetClean2)?

	# A shape handler (on_click_shape) that changes an item that stays in the list.
	page.find("#shape").click!()?
	expect_eq!(page, "app.promises.length", "3", ShapeCount)?
	expect_eq!(page, "app.promises.at(-1)", "broken promise: shape handler: the \"click\" handler (.keeps_items(), on_shape or on_click_shape) changed the item \"k1\" that stays in an each: a hole changed from \"k1\" to \"k1 changed\"", Shape)?
	page.find("#reset").click!()?
	expect_eq!(page, "app.promises.length", "3", ResetClean3)?

	# Two focus_keyed scopes with overlapping lenses: the write in "x" skips "y".
	page.find("#x").click!()?
	expect_eq!(page, "app.promises.length", "4", KeyedCount)?
	expect_eq!(page, "app.promises.at(-1)", "broken promise: focus_keyed: a write in scope \"x\" skipped scope \"y\", but it changed. The keys must name disjoint lenses: a hole changed from \"y=0\" to \"y=1\"", Keyed)?
	# The skipped scope is stale, so the render law is broken too.
	expect_eq!(page, "app.law.fails > 0", "true", KeyedLaw)?

	# A write to the model with no reply that holds it: no line.
	page.find("#log").click!()?
	expect_eq!(page, "app.promises.length", "4", LogClean)?
	# Two parts of the model that share a string: no line.
	page.find("#share").click!()?
	expect_eq!(page, "app.promises.length", "4", ShareClean)?
	# Replies that wait while the model changes, but hold no part of it: no line.
	# A new string built from an item.
	page.find("#copy").click!()?
	expect_eq!(page, "app.promises.length", "4", CopyClean)?
	# A top-level constant: static data, no refcount (docs 8).
	page.find("#constant").click!()?
	expect_eq!(page, "app.promises.length", "4", ConstantClean)?
	page.find("#log").click!()?
	expect_eq!(page, "app.promises.length", "4", WaitingClean)?

	# Replies and a task that hold a deep part of the model. The path gives the
	# byte offsets of the pointers from the model box (Model fields in Roc layout
	# order; a Row is 24 bytes).
	# One item (row 0). Its name is also the name of row 1, so 2 references are in the model.
	page.find("#item").click!()?
	expect_eq!(page, "app.promises.length", "5", ItemCount)?
	expect_eq!(page, "app.promises.at(-1)", capture_line("a reply (time)", "at depth 2 (path +80 > +0; refcount 3, 2 in the model)"), Item)?
	# A list in a nested record of an item: groups[0].inner.names.
	page.find("#nested").click!()?
	expect_eq!(page, "app.promises.length", "6", NestedCount)?
	expect_eq!(page, "app.promises.at(-1)", capture_line("a reply (time)", "at depth 2 (path +20 > +0; refcount 2, 1 in the model)"), Nested)?
	# The string of an item: rows[2].name.
	page.find("#string").click!()?
	expect_eq!(page, "app.promises.length", "7", StringCount)?
	expect_eq!(page, "app.promises.at(-1)", capture_line("a reply (time)", "at depth 2 (path +80 > +48; refcount 2, 1 in the model)"), String)?
	# A task that holds the tags of an item: rows[1].tags.
	page.find("#task").click!()?
	expect_eq!(page, "app.promises.length", "8", TaskCount)?
	expect_eq!(page, "app.promises.at(-1)", capture_line("a reply (task)", "at depth 2 (path +80 > +36; refcount 2, 1 in the model)"), Task)?
	# One line for each reply, also when it waits during more updates.
	page.find("#log").click!()?
	expect_eq!(page, "app.promises.length", "8", DeepOnce)?

	# A reply that captures the model of the click.
	page.find("#capture").click!()?
	expect_eq!(page, "app.promises.length", "9", CaptureCount)?
	expect_eq!(page, "app.promises.at(-1).replace(/path \\+\\d+; refcount \\d+, \\d+ in/, 'path +N; refcount N, N - 1 in')", capture_line("a reply (time)", "at depth 1 (path +N; refcount N, N - 1 in the model)"), Capture)?
	page.find("#log").click!()?
	expect_eq!(page, "app.promises.length", "9", CaptureOnce)?
	browser.close!()?
	Ok({})
}

capture_line = |holder, at|
	"broken promise: model capture: ${holder} of the \"click\" handler holds a part of the model ${at}, so the next write to it copies it. A handler must not capture the model in a reply or a task: the reply gets the model when it runs"

expect_eq! = |page, js, want, label| {
	got = Browser.eval!(page, js)?
	if got == want Ok({}) else Err(Mismatch(label, got))
}
