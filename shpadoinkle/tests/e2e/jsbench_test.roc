# The js-framework-benchmark app on the block host (shpadoinkle/examples/jsbench.roc):
# the DOM facts that platform/tests/check_jsbench.mjs checks for the Joy app,
# with the render law after each update. scripts/bench.mjs times the same
# operations with the law check off.
app [main!] {
	pf: platform "https://github.com/niclas-ahden/basic-cli/releases/download/0.29.0/GrSTLEKd6yw8orQ5ByQQVY3Htg59vZYaoHBvQELueiMB.tar.zst",
	playwright: "https://github.com/niclas-ahden/roc-playwright/releases/download/0.11.1/GJz6pEptEAmK2FqGnzJQUhF9cymdiV3vwETDdCDevAZ1.tar.zst",
}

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
	expect_eq!(page, "app.stats.calls", "7", SelectCalls)?
	expect_eq!(page, "app.stats.ops", "2", SelectOps)?

	# Update every 10th row: rows 1 and 11 change, row 2 does not.
	page.find("#update").click!()?
	expect_eq!(page, "${label_of(1)}.endsWith(' !!!') && ${label_of(11)}.endsWith(' !!!') && !${label_of(2)}.endsWith(' !!!')", "true", Update)?

	# Swap rows 2 and 999.
	page.find("#swaprows").click!()?
	expect_eq!(page, "${id_of(2)} + ',' + ${id_of(999)}", "999,2", Swap)?
	# A shape write (`on_click_shape`): the keys hole and the selected key hole, no row hole. Two moves.
	expect_eq!(page, "app.stats.calls", "2", SwapCalls)?
	expect_eq!(page, "app.stats.ops", "2", SwapOps)?

	# Remove row 4 (id 4). The remove link has no size without the benchmark CSS, so JS clicks it.
	_ = Browser.eval!(page, "document.querySelector('tbody > tr:nth-of-type(4) a.remove').click()")?
	expect_eq!(page, rows, "999", Remove)?
	expect_eq!(page, id_of(4), "5", RemoveGap)?

	# Replace: new ids, no selection.
	page.find("#run").click!()?
	expect_eq!(page, "${id_of(1)} + ',' + document.querySelectorAll('tr.danger').length", "1001,0", Replace)?

	page.find("#add").click!()?
	expect_eq!(page, rows, "2000", Append)?
	expect_eq!(page, id_of(2000), "3000", AppendIds)?
	# A shape write: the 3 holes of each new row, not of the 1,000 kept rows.
	expect_eq!(page, "app.stats.calls", "3002", AppendCalls)?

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
