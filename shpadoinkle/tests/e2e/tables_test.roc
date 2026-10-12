# Markup the HTML parser changes, on shpadoinkle/examples/tables.roc (docs
# 11.9): rows directly in a table get one tbody, also rows that an each adds,
# moves and removes; rows after a thead; options of a select; a div in a p.
# The render law must hold after each update. A div in a p is not valid HTML:
# the live DOM is the view, and the check names the nesting in one line.
app [main!] {
	pf: platform "https://github.com/niclas-ahden/basic-cli/releases/download/0.29.0/GrSTLEKd6yw8orQ5ByQQVY3Htg59vZYaoHBvQELueiMB.tar.zst",
	playwright: "https://github.com/niclas-ahden/roc-playwright/releases/download/0.11.1/GJz6pEptEAmK2FqGnzJQUhF9cymdiV3vwETDdCDevAZ1.tar.zst",
}

import Browser

# The first cell of each row of a table body, and the class of each row.
rows_js = |sel| "[...document.querySelectorAll('${sel} > tbody > tr')].map((r) => r.cells[0].textContent + ':' + r.className).join(' ')"

main! = |_args| {
	{ browser, page } = Browser.open!("tables", "#add")?
	expect_eq!(page, "app.law.fails", "0", MountLaw)?
	expect_eq!(page, "document.querySelectorAll('#t > tbody').length + ' ' + document.querySelectorAll('#t > tr').length", "1 0", OneBody)?
	expect_eq!(page, rows_js("#t"), "id: r0:zero r1:zero r2:zero", Rows)?
	expect_eq!(page, "document.querySelector('#t th:nth-child(2)').textContent", "n of 3", HeadHole)?
	expect_eq!(page, "document.querySelector('#t2').firstElementChild.localName + ' ' + document.querySelectorAll('#t2 > tbody').length", "thead 1", Thead)?
	expect_eq!(page, rows_js("#t2"), "r0:zero r1:zero r2:zero", Rows2)?
	expect_eq!(page, "[...document.getElementById('sel').options].map((o) => o.value).join(' ')", "r0 r1 r2", Options)?

	# Item write, add, move and remove of rows in the implied tbody.
	page.find("#t tr:nth-child(3) .inc").click!()?
	expect_eq!(page, rows_js("#t"), "id: r0:zero r1:pos r2:zero", ItemWrite)?
	page.find("#add").click!()?
	expect_eq!(page, rows_js("#t"), "id: r0:zero r1:pos r2:zero r3:zero", Added)?
	page.find("#reverse").click!()?
	expect_eq!(page, rows_js("#t"), "id: r3:zero r2:zero r1:pos r0:zero", Reversed)?
	expect_eq!(page, rows_js("#t2"), "r3:zero r2:zero r1:pos r0:zero", Reversed2)?
	page.find("#drop").click!()?
	expect_eq!(page, rows_js("#t"), "id: r2:zero r1:pos r0:zero", Dropped)?
	expect_eq!(page, "[...document.getElementById('sel').options].map((o) => o.value).join(' ')", "r2 r1 r0", Options2)?
	expect_eq!(page, "document.querySelector('#t th:nth-child(2)').textContent", "n of 3", HeadHole2)?
	law = Browser.law!(page)?
	if law != "ok 5" {
		Err(RenderLaw(law))
	}?

	# A div in a p: the live DOM keeps the view, the render law holds, and the check names the nesting.
	page.find("#nest").click!()?
	expect_eq!(page, "[...document.getElementById('nested').childNodes].map((n) => n.nodeName).join(' ')", "#text DIV #text", Nested)?
	expect_eq!(page, "app.law.fails + ' ' + app.law.checks", "0 6", NestedLaw)?
	expect_eq!(page, "app.promises.join(' | ')", "broken promise: html nesting: at div > div > p, the view has <div>, the HTML parser gives nothing. A server render of this view does not hydrate as it is: use valid HTML nesting", NestedLine)?
	# One line for each place, not one for each update.
	page.find("#add").click!()?
	expect_eq!(page, "app.promises.length + ' ' + app.law.fails", "1 0", OneLine)?
	browser.close!()?
	Ok({})
}

expect_eq! = |page, js, want, label| {
	got = Browser.eval!(page, js)?
	if got == want Ok({}) else Err(Mismatch(label, got))
}
