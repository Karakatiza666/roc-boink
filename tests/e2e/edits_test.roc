# Edit reports (examples/edits.roc, docs/SHPADOINKLE_WRITES.md 3.4 and W5): each
# `on_edit` button changes the rows by one edit, and the DOM, the render law and, on the
# check host, the promise check hold after it. The inner list of each row (its tags)
# stays as it was: a report of the rows is not one of the tags. Every web host reads the
# sets (W6), so the keys a refresh read (`app.stats.keys`) are those of the new rows only:
# none for a removal, swap, move, update, clear or a run with no report; a report that
# does not fit (an index past the end) refreshes the list in full.
app [main!] {
	pf: platform "https://github.com/niclas-ahden/basic-cli/releases/download/0.32.0/3MnQnCrtfe6XS5qx58MnAGU6iWk8i1N24MYfoejcWeax.tar.zst",
	playwright: "https://github.com/niclas-ahden/roc-playwright/releases/download/0.15.1/3tP6sNB4zffazkHJkdzQTxcme4m7x2Fk6fzL7zFKj4C6.tar.zst",
}

import Browser

labels = "[...document.querySelectorAll('li > i')].map((e) => e.textContent).join(',')"

# Each row shows its own three tags: an edit of the rows did not reach the inner lists.
tags_ok = "[...document.querySelectorAll('li')].every((li) => { const n = li.querySelector('i').textContent.replace(/^r|!$/g, ''); return [...li.querySelectorAll('b')].map((b) => b.textContent).join(',') === 'a' + n + ',b' + n + ',c' + n; })"

main! = |_args| {
	{ browser, page } = Browser.open!("edits", "#clicks")?
	# Click `id`; then the rows' labels must be `want` and the keys read `keys`.
	step! = |id, want, keys| {
		page.find("#${id}").click!()?
		expect_eq!(page, labels, want, Rows(id))?
		expect_eq!(page, tags_ok, "true", Tags(id))?
		expect_eq!(page, "app.stats.keys", keys, Keys(id))?
		law!(page, id)
	}

	# The keys a step reads: those of the new rows (a range call) and of the tags of each
	# new row (3), or of each row that refreshed in full (3 each).
	step!("append", "r1,r2,r3,r4,r5,r6,r7", "8")?
	step!("prepend", "r8,r1,r2,r3,r4,r5,r6,r7", "4")?
	step!("insert", "r8,r9,r10,r1,r2,r3,r4,r5,r6,r7", "8")?
	step!("remove", "r9,r1,r2,r3,r4,r5,r6,r7", "0")?
	step!("swap", "r7,r1,r2,r3,r4,r5,r6,r9", "0")?
	expect_eq!(page, "app.stats.ops", "2", SwapOps)?
	step!("move", "r1,r2,r7,r3,r4,r5,r6,r9", "0")?
	# The two rows named refresh: their labels, and their tags (6 keys: the report is of
	# the rows, not of the tags, whose keys read the rows too).
	step!("update", "r1,r2!,r7!,r3,r4,r5,r6,r9", "6")?
	# 2 label holes, 2 tag keys holes, 6 tag holes, and the click count hole, which reads
	# all (it has no label scope).
	expect_eq!(page, "app.stats.calls", "11", UpdateCalls)?
	# No report: the rows did not change, only the click count.
	step!("noop", "r1,r2!,r7!,r3,r4,r5,r6,r9", "0")?
	expect_eq!(page, "document.getElementById('clicks').textContent", "1", Clicks)?
	# Past the end: a full refresh reads the 9 keys, and 27 of the tags.
	step!("past", "r1,r2!,r7!,r3,r4,r5,r6,r9,r11", "36")?
	# The append fits (1 key and 3 tags), the removal does not: then a full refresh (10 keys,
	# and 27 of the tags: the row just mounted is not refreshed again).
	step!("twostep", "r1,r2!,r7!,r3,r4,r5,r6,r9,r11,r12", "41")?
	step!("clear", "", "0")?
	# A plain write (no labels: all): the 3 keys of the rows, 9 of their tags and the 3 of the
	# `each_eq` list below.
	step!("reset", "r1,r2,r3", "15")?
	step!("append", "r1,r2,r3,r13,r14", "8")?

	# An `each_eq` on a host without the gate engine is a stored each (W6): the report of
	# the append reads the one new key, not the four. 21: that key, and the 5 rows and their
	# 15 tags, whose list has no label scope (its keys read all).
	page.find("#eqappend").click!()?
	expect_eq!(page, "[...document.querySelectorAll('ol b')].map((b) => b.textContent).join(',')", "1,2,3,4", EqRows)?
	expect_eq!(page, "app.stats.keys", "21", EqKeys)?
	law!(page, "eqappend")?

	browser.close!()?
	Ok({})
}

expect_eq! = |page, js, want, label| {
	got = Browser.eval!(page, js)?
	if got == want Ok({}) else Err(Mismatch(label, got))
}

law! = |page, label| {
	law = Browser.law!(page)?
	if law.starts_with("ok ") Ok({}) else Err(RenderLaw(label, law))
}
