# Index holes on the check host (examples/index_tpl, IX1, docs/BOINK_WRITES.md 3.3). Each row
# shows its index (`{i}`) in the item (`b`) and in the `{:then}` part of an await (`em`); a
# second await's task reads the index (`at!(i, io)`, `u` when settled), so its default key
# holds `i`. A hole that reads only the index reads `rows#`, and the each has the index mark
# `# /rows#`: when rows shift (a drop self, an edit report, a plain write that reorders) the
# host calls the index holes of the rows that moved, and no other hole of theirs, and a
# moved row's `at!` task starts again (its key changed). Before IX1 a drop self or an edit
# left `{i}` stale, which the check host's debug check reports as a hole that changed.
# `app.stats` has the hole calls of the last update (a click, read before the restarted
# tasks settle: they sleep 300 ms); `stat_all(4)` the tasks awaits started. The render law
# holds after every step.
app [main!] {
	pf: platform "https://github.com/niclas-ahden/basic-cli/releases/download/0.32.0/3MnQnCrtfe6XS5qx58MnAGU6iWk8i1N24MYfoejcWeax.tar.zst",
	playwright: "https://github.com/niclas-ahden/roc-playwright/releases/download/0.15.1/3tP6sNB4zffazkHJkdzQTxcme4m7x2Fk6fzL7zFKj4C6.tar.zst",
}

import pf.Sleep
import Browser

main! = |_args| {
	{ browser, page } = Browser.open!("index_tpl", "#rows")?

	# At the mount: 5 rows, 10 starts (2 awaits each); all settle.
	wait_eq!(page, texts("u"), "at 0,at 1,at 2,at 3,at 4", Mount, 40)?
	expect_eq!(page, "${rows} + '|' + ${texts("b")} + '|' + ${texts("em")} + '|' + ${starts}", "row-1,row-2,row-3,row-4,row-5|0,1,2,3,4|0,1,2,3,4|10", MountIndex)?
	law!(page, LawMount)?

	# Drop self of row 1 (at 0): the keys hole (the range), then for each of the 4 rows that
	# moved up their 3 holes that read the index: `{i}` in the item, `{i}` in the part and
	# the key of the `at!` await, whose task starts again (4 starts).
	_ = Browser.eval!(page, "(window.rt0 = [${total_calls}, ${total_keys}, ${total_ix}]).join(',')")?
	page.find("#drop-1").click!()?
	expect_eq!(page, "app.stats.calls + '|' + app.stats.keys", "13|1", DropCalls)?
	# RT1a: the reactivity counters of the click (one update) give the same calls and keys,
	# 4 index passes; the hole buckets add up to all the calls since the start.
	expect_eq!(page, "[${total_calls} - window.rt0[0], ${total_keys} - window.rt0[1], ${total_ix} - window.rt0[2]].join('|') + '|' + (${holes}.split('\\n').filter((l) => l).reduce((a, l) => a + Number(l.split('\\t')[1]), 0) === ${total_calls})", "13|1|4|true", DropCounters)?
	expect_eq!(page, "${holes}.includes('keys rows\\t') && ${holes}.includes('text rows#\\t')", "true", DropBuckets)?
	expect_eq!(page, "${rows} + '|' + ${texts("b")} + '|' + ${texts("em")} + '|' + ${starts} + '|' + ${texts("s")}", "row-2,row-3,row-4,row-5|0,1,2,3|0,1,2,3|14|wait,wait,wait,wait", Dropped)?
	law!(page, LawDropped)?
	# The restarted tasks show the new indexes.
	wait_eq!(page, texts("u"), "at 0,at 1,at 2,at 3", Restarted, 40)?
	law!(page, LawRestarted)?

	# Drop self of a middle row (row 3, at 1): rows 4 and 5 move up (1 + 2 * 3 calls).
	page.find("#drop-3").click!()?
	expect_eq!(page, "app.stats.calls + '|' + app.stats.keys", "7|1", DropMidCalls)?
	expect_eq!(page, "${rows} + '|' + ${texts("b")} + '|' + ${texts("em")} + '|' + ${starts}", "row-2,row-4,row-5|0,1,2|0,1,2|16", DroppedMid)?
	law!(page, LawDroppedMid)?
	wait_eq!(page, texts("u"), "at 0,at 1,at 2", RestartedMid, 40)?

	# An edit report (`rows = rows.swap(0, 2)`): no keys call; rows 2 and 5 moved: their 3
	# index holes each, and 2 starts. Row 4 stays at 1: its `at!` part stays.
	page.find("#swap").click!()?
	expect_eq!(page, "app.stats.calls + '|' + app.stats.keys", "6|0", SwapCalls)?
	expect_eq!(page, "${rows} + '|' + ${texts("b")} + '|' + ${texts("em")} + '|' + ${starts} + '|' + ${texts("u")}", "row-5,row-4,row-2|0,1,2|0,1,2|18|at 1", Swapped)?
	law!(page, LawSwap)?
	wait_eq!(page, texts("u"), "at 0,at 1,at 2", RestartedSwap, 40)?

	# An edit report that mounts (`rows.prepend`): the keys of the new range and the new row's
	# 5 holes (2 `id`, `{i}`, the 2 await keys), and the 3 rows that moved down: 3 * 3.
	page.find("#prepend").click!()?
	expect_eq!(page, "app.stats.calls + '|' + app.stats.keys", "15|1", PrependCalls)?
	expect_eq!(page, "${rows} + '|' + ${texts("b")} + '|' + ${starts}", "row-6,row-5,row-4,row-2|0,1,2,3|23", Prepended)?
	law!(page, LawPrepend)?
	wait_eq!(page, "${texts("em")} + '|' + ${texts("u")}", "0,1,2,3|at 0,at 1,at 2,at 3", RestartedPrepend, 40)?

	# A plain write that reorders (`flip`, no edit report): the keys hole and the 3 holes of
	# each row in the list's scope (2 `id`, the `look!` key), 1 + 4 * 3; then the full keyed
	# placement marks the 2 rows that moved (the first and the last): 2 * 3. The keys call
	# reads the 4 keys.
	page.find("#flip").click!()?
	expect_eq!(page, "app.stats.calls + '|' + app.stats.keys", "19|4", FlipCalls)?
	expect_eq!(page, "${rows} + '|' + ${texts("b")} + '|' + ${texts("em")} + '|' + ${starts}", "row-2,row-5,row-4,row-6|0,1,2,3|0,1,2,3|25", Flipped)?
	law!(page, LawFlip)?
	wait_eq!(page, texts("u"), "at 0,at 1,at 2,at 3", RestartedFlip, 40)?

	# ED1: two edit reports in one handler (an append, then a prepend). The prepend shifts
	# the appended row, so the list reconciles in full: one keys call for the 6 rows (before
	# ED1 the appended row mounted with the key and holes of the final list at 4, a second
	# `row-6`).
	page.find("#twice").click!()?
	expect_eq!(page, "${rows} + '|' + ${texts("b")}", "row-8,row-2,row-5,row-4,row-6,row-7|0,1,2,3,4,5", Twice)?
	law!(page, LawTwice)?
	wait_eq!(page, texts("u"), "at 0,at 1,at 2,at 3,at 4,at 5", RestartedTwice, 40)?
	law!(page, LawEnd)?
	browser.close!()?
	Ok({})
}

rows = "Array.from(document.querySelectorAll('#rows > li')).map((e) => e.id).join(',')"

# The texts of the `tag` elements of the rows, in order.
texts = |tag| "Array.from(document.querySelectorAll('#rows > li ${tag}')).map((e) => e.textContent).join(',')"

# `stat_all(4)` (check host): the tasks awaits started.
starts = "app.exports.stat_all(4)"

# RT1a (check host): reactivity counters since the start (`stat_all(8 + k)`: 0 hole calls,
# 1 keys, 2 index passes), and the hole calls per bucket (`stat_all(16)`: `KIND READS\tN` lines).
total_calls = "app.exports.stat_all(8)"
total_keys = "app.exports.stat_all(9)"
total_ix = "app.exports.stat_all(10)"
holes = "((p) => new TextDecoder().decode(new Uint8Array(app.exports.memory.buffer, p + 4, new DataView(app.exports.memory.buffer).getUint32(p, true))))(app.exports.stat_all(16))"

law! = |page, label| {
	got = Browser.law!(page)?
	if got.starts_with("ok ") Ok({}) else Err(RenderLaw(label, got))
}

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
