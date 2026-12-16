# The js-framework-benchmark app on the block host (examples/jsbench/app.roc):
# the DOM facts that Joy's tests/check_jsbench.mjs (niclas-ahden/joy) checks for its app,
# with the render law after each update. scripts/bench.mjs times the same
# operations with the law check off.
app [main!] {
	pf: platform "https://github.com/Karakatiza666/basic-cli/releases/download/0.32.0-boink.1/CbqrJzn3RpXkHWXfzy7ypHX1B9VMYdBNa38L7SnaxrME.tar.zst",
	playwright: "https://github.com/niclas-ahden/roc-playwright/releases/download/0.15.1/3tP6sNB4zffazkHJkdzQTxcme4m7x2Fk6fzL7zFKj4C6.tar.zst",
}

import pf.Env
import playwright.Playwright exposing [assert!]
import Browser

rows = "document.querySelectorAll('tbody > tr').length"

# Id and label of row `n` (1-based).
id_of : U64 -> Str
id_of = |n| "document.querySelector('tbody > tr:nth-of-type(${n.to_str()}) td').textContent"

label_of : U64 -> Str
label_of = |n| "document.querySelector('tbody > tr:nth-of-type(${n.to_str()}) a.lbl').textContent"

main! = |_args| {
	{ browser, page } = Browser.open!("jsbench", "#run")?

	page.find("#run").click!()?
	expect_eq!(page, rows, "1000", Create)?
	expect_eq!(page, id_of(1), "1", FirstId)?

	# Select: one row has the danger class, a second select moves it.
	page.find("tbody > tr:nth-of-type(2) a.lbl").click!()?
	expect_eq!(page, "document.querySelector('tbody > tr:nth-of-type(2)').className", "danger", Selected)?
	page.find("tbody > tr:nth-of-type(4) a.lbl").click!()?
	expect_eq!(page, "[...document.querySelectorAll('tr.danger')].map((r) => r.firstChild.textContent).join(',')", "4", SelectMoves)?
	# Only the old and the new row refresh: the selected key hole and 3 holes in each row. Two class writes.
	# With the read sets of the template (scripts/boink-e2e.sh ops): only the class hole of each row, 3 calls.
	select_calls = Env.var_str!("JSBENCH_SELECT_CALLS") ?? "7"
	expect_eq!(page, "app.stats.calls", select_calls, SelectCalls)?
	expect_eq!(page, "app.stats.ops", "2", SelectOps)?
	Browser.allocs!(page, "jsbench.select")?
	Browser.labels!(page, "jsbench")?

	# Update every 10th row: rows 1 and 11 change, row 2 does not.
	page.find("#update").click!()?
	expect_eq!(page, "${label_of(1)}.endsWith(' !!!') && ${label_of(11)}.endsWith(' !!!') && !${label_of(2)}.endsWith(' !!!')", "true", Update)?
	# An edit report (`on_edit`, docs/BOINK_WRITES.md W5): no keys call, the 3 holes of
	# the 100 rows named and the selected key hole. The template has no such statement, and
	# its view flavor no labels: the list refreshes in full (1000 keys, 3002 calls,
	# scripts/boink-e2e.sh).
	update_keys = Env.var_str!("JSBENCH_UPDATE_KEYS") ?? "0"
	expect_eq!(page, "app.stats.keys", update_keys, UpdateKeys)?
	update_calls = Env.var_str!("JSBENCH_UPDATE_CALLS") ?? "301"
	expect_eq!(page, "app.stats.calls", update_calls, UpdateCalls)?

	# Swap rows 2 and 999.
	page.find("#swaprows").click!()?
	expect_eq!(page, "${id_of(2)} + ',' + ${id_of(999)}", "999,2", Swap)?
	# The swap report moves the two rows: no keys call, 1 call (the selected key hole). Two
	# moves. Without a report (the template's view flavor) a shape write: the keys hole and
	# the selected key hole, no row hole (2 calls).
	swap_calls = Env.var_str!("JSBENCH_SWAP_CALLS") ?? "1"
	expect_eq!(page, "app.stats.calls", swap_calls, SwapCalls)?
	expect_eq!(page, "app.stats.ops", "2", SwapOps)?
	Browser.allocs!(page, "jsbench.swap")?

	# Remove row 4 (id 4). The remove link has no size without the benchmark CSS, so JS clicks it.
	_ = Browser.eval!(page, "document.querySelector('tbody > tr:nth-of-type(4) a.remove').click()")?
	expect_eq!(page, rows, "999", Remove)?
	expect_eq!(page, id_of(4), "5", RemoveGap)?
	# A drop self (docs/BOINK_WRITES.md W4): one key read, at the row's index, not the
	# keys of the 999 rows; one DOM op. The calls: that read and the selected key hole.
	expect_eq!(page, "app.stats.keys", "1", RemoveKeys)?
	expect_eq!(page, "app.stats.ops", "1", RemoveOps)?
	remove_calls = Env.var_str!("JSBENCH_REMOVE_CALLS") ?? "2"
	expect_eq!(page, "app.stats.calls", remove_calls, RemoveCalls)?

	# Replace: new ids, no selection.
	page.find("#run").click!()?
	expect_eq!(page, "${id_of(1)} + ',' + document.querySelectorAll('tr.danger').length", "1001,0", Replace)?

	page.find("#add").click!()?
	expect_eq!(page, rows, "2000", Append)?
	expect_eq!(page, id_of(2000), "3000", AppendIds)?
	# The 3 holes of each new row, not of the 1,000 kept rows. The append report reads the
	# keys of the 1,000 new rows only (2000 as a shape write with no report).
	append_calls = Env.var_str!("JSBENCH_APPEND_CALLS") ?? "3002"
	expect_eq!(page, "app.stats.calls", append_calls, AppendCalls)?
	append_keys = Env.var_str!("JSBENCH_APPEND_KEYS") ?? "1000"
	expect_eq!(page, "app.stats.keys", append_keys, AppendKeys)?
	Browser.allocs!(page, "jsbench.append")?

	page.find("#clear").click!()?
	expect_eq!(page, rows, "0", Clear)?

	page.find("#runlots").click!()?
	expect_eq!(page, rows, "10000", CreateLots)?

	law = Browser.law!(page)?
	browser.close!()?
	if law == "ok 11" Ok({}) else Err(RenderLaw(law))
}

expect_eq! = |page, js, want, label| {
	got = Browser.eval!(page, js)?
	if got == want Ok({}) else Err(Mismatch(label, got))
}

# Parts adapted from Joy (niclas-ahden/joy, Apache-2.0; licenses/joy/), changed.
