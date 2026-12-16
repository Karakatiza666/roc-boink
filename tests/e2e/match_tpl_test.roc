# `{#match}` on the check host (examples/match_tpl, JF5, docs/TEMPLATES_DESIGN.md). The
# case `Loaded(title, rows)` holds 1,000 rows. A payload hole has the label of its tag
# argument (`st.Loaded.1`), so a write of one row calls that row's hole and the match key
# only: 2 calls, 0 keys. A label of `st` alone would call every row's keys (4 calls,
# 1,000 keys). A write that changes the case swaps the branch; a read after it in the same
# act gets the payload at the act start. `app.stats` has the hole calls of the last update.
# The render law holds after every step.
app [main!] {
	pf: platform "https://github.com/Karakatiza666/basic-cli/releases/download/0.32.0-boink.1/CbqrJzn3RpXkHWXfzy7ypHX1B9VMYdBNa38L7SnaxrME.tar.zst",
	playwright: "https://github.com/niclas-ahden/roc-playwright/releases/download/0.15.1/3tP6sNB4zffazkHJkdzQTxcme4m7x2Fk6fzL7zFKj4C6.tar.zst",
}

import Browser

main! = |_args| {
	{ browser, page } = Browser.open!("match_tpl", "#load")?
	expect_eq!(page, text("#loading"), "loading", Start)?
	law!(page, LawStart)?

	# A case change: the new branch mounts with its payload.
	click!(page, "#load")?
	expect_eq!(page, "${text("#title")} + '|' + ${rows}", "Tasks|1000", Loaded)?
	law!(page, LawLoaded)?

	# `bind:checked` of an item of the payload list: its own hole and the match key.
	click!(page, "#c5")?
	expect_eq!(page, "document.querySelector('#c5').checked + '|' + ${stats}", "true|2|0", ItemWrite)?
	law!(page, LawItemWrite)?

	# A drop of an item: the keys of the list.
	click!(page, "#d7")?
	expect_eq!(page, "${rows} + '|' + !document.querySelector('#d7') + '|' + ${stats}", "999|true|${drop_calls}", Drop)?
	law!(page, LawDrop)?

	# A write of a payload name in a handler, and `bind:value`.
	click!(page, "#add")?
	expect_eq!(page, rows, "1000", Add)?
	_ = Browser.eval!(page, "(() => { const i = document.querySelector('#title-in'); i.value = 'New'; i.dispatchEvent(new Event('input', { bubbles: true })); return 1 })()")?
	expect_eq!(page, text("#title"), "New", Title)?
	law!(page, LawTitle)?

	# A case change in an act, then a read of `title`: the value at the act start.
	click!(page, "#fail")?
	expect_eq!(page, "${text("#error")} + '|' + ${text("#note")} + '|' + !document.querySelector('#rows')", "gave up|New|true", Failed)?
	law!(page, LawFailed)?
	browser.close!()?
	Ok({})
}

drop_calls = "2|1"

rows = "document.querySelectorAll('#rows li').length"

stats = "app.stats.calls + '|' + app.stats.keys"

text = |sel| "document.querySelector('${sel}').textContent"

click! = |page, sel| {
	_ = Browser.eval!(page, "(() => { document.querySelector('${sel}').click(); return 1 })()")?
	Ok({})
}

law! = |page, label| {
	got = Browser.law!(page)?
	if got.starts_with("ok ") Ok({}) else Err(RenderLaw(label, got))
}

expect_eq! = |page, js, want, label| {
	got = Browser.eval!(page, js)?
	if got == want Ok({}) else Err(Mismatch(label, got))
}
