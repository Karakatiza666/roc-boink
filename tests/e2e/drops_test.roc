# Drop self (examples/drops/app.roc, docs/BOINK_WRITES.md 3.3 and W4): a `remove_if`
# in an `each` makes the host read one key, at the writer's index, not the keys of the
# whole list (`app.stats.keys` 1). Its test false (a locked row, the tag "keep"): no
# DOM op, the row stays. Its test true: one removal, and the rows after it read their new
# index (a click on them writes the right row). The render law, and on the check host
# the promise check, hold after each step.
app [main!] {
	pf: platform "https://github.com/Karakatiza666/basic-cli/releases/download/0.32.0-boink.1/CbqrJzn3RpXkHWXfzy7ypHX1B9VMYdBNa38L7SnaxrME.tar.zst",
	playwright: "https://github.com/niclas-ahden/roc-playwright/releases/download/0.15.1/3tP6sNB4zffazkHJkdzQTxcme4m7x2Fk6fzL7zFKj4C6.tar.zst",
}

import Browser

row_ids = "[...document.querySelectorAll('li > i')].map((e) => e.textContent).join(',')"

tags_of : U64 -> Str
tags_of = |n| "[...document.querySelectorAll('li:nth-of-type(${n.to_str()}) b')].map((e) => e.textContent).join(',')"

main! = |_args| {
	{ browser, page } = Browser.open!("drops", "#count")?

	# Row 2 is locked: its remove test is false. One key read, nothing freed.
	page.find("li:nth-of-type(2) .del").click!()?
	expect_eq!(page, row_ids, "1,2,3,4", LockedRowStays)?
	expect_eq!(page, "app.stats.keys", "1", LockedKeys)?
	expect_eq!(page, "app.stats.ops", "0", LockedOps)?
	law!(page, Locked)?

	# Row 1 goes: one key read; two ops, the removal and the count.
	page.find("li:nth-of-type(1) .del").click!()?
	expect_eq!(page, row_ids, "2,3,4", RowGoes)?
	expect_eq!(page, "document.getElementById('count').textContent", "3", Count)?
	expect_eq!(page, "app.stats.keys", "1", RemoveKeys)?
	expect_eq!(page, "app.stats.ops", "2", RemoveOps)?
	law!(page, Removed)?

	# Row 2 is now first: its index moved from 1 to 0. Unlock it and remove it.
	page.find("li:nth-of-type(1) .lock").click!()?
	expect_eq!(page, "[...document.querySelectorAll('.lock')].map((e) => e.textContent).join(',')", "open,open,open", IndexShifted)?
	page.find("li:nth-of-type(1) .del").click!()?
	expect_eq!(page, row_ids, "3,4", ShiftedRowGoes)?
	law!(page, Shifted)?

	# An inner list: the range comes after the env entry of the row.
	page.find("li:nth-of-type(1) b:nth-of-type(2)").click!()?
	expect_eq!(page, tags_of(1), "a3,keep,b3", KeepStays)?
	expect_eq!(page, "app.stats.ops", "0", KeepOps)?
	page.find("li:nth-of-type(1) b:nth-of-type(1)").click!()?
	expect_eq!(page, tags_of(1), "keep,b3", TagGoes)?
	expect_eq!(page, "app.stats.ops", "1", TagOps)?
	page.find("li:nth-of-type(1) b:nth-of-type(2)").click!()?
	expect_eq!(page, tags_of(1), "keep", ShiftedTagGoes)?
	expect_eq!(page, tags_of(2), "a4,keep,b4", OtherRowKeepsTags)?
	law!(page, Tags)?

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
