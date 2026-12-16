# A contact list as a template (examples/contacts_tpl, docs/TEMPLATES_DESIGN.md 5.13, step
# LW7): `{#each contacts.keep_if(|c| matches(query, c)) as c (c.id) window={win}}` over
# 10,000 contacts of 24 px in a 240 px box, a search field that writes `query`, a selection
# (`sel`, an outer field of the rows) and a detail pane that renames the selected contact.
# Only the window and an overscan of 4 rows are mounted. A scroll writes only the window
# path (mode 4): `app.stats.calls`, the hole calls of a one-row scroll, counts the 4 plan
# holes (keys, fill keys, top and bottom spacers) and the 5 holes of the one new row (place,
# id, class, name, note), and no hole of a row that stays (CONTACTS_SCROLL_CALLS, 9; a
# scroll that mounts a filler calls its hole too). The filter runs once in each plan hole,
# so a scroll costs 4 passes over the list. A search writes `query`: the plan
# holes and the status hole run again, and the window counts the kept contacts. The
# focused row's text field keeps its node, its focus and its text while the row is
# scrolled out. The render law holds after every update, so no skipped hole is stale.
app [main!] {
	pf: platform "https://github.com/Karakatiza666/basic-cli/releases/download/0.32.0-boink.1/CbqrJzn3RpXkHWXfzy7ypHX1B9VMYdBNa38L7SnaxrME.tar.zst",
	playwright: "https://github.com/niclas-ahden/roc-playwright/releases/download/0.15.1/3tP6sNB4zffazkHJkdzQTxcme4m7x2Fk6fzL7zFKj4C6.tar.zst",
}

import pf.Env
import pf.Sleep
import Browser

calls = "app.stats.calls"
rows_js = "document.querySelectorAll('#list > .row').length"
names_js = "[...document.querySelectorAll('#list > .row .name')].map((e) => e.textContent).join(',')"
status = "document.getElementById('status').textContent"
height = "document.getElementById('list').scrollHeight"

# Scroll the box to `top` px, then wait for the row `id` to be mounted.
scroll_to! = |page, top, id| {
	_ = Browser.eval!(page, "document.getElementById('list').scrollTop = ${top.to_str()}")?
	wait_eq!(page, "!!document.getElementById('${id}')", "true", ScrollTo(top), 50)
}

main! = |_args| {
	{ browser, page } = Browser.open!("contacts_tpl", "#c1")?
	expect_eq!(page, rows_js, "15", Mounted)?
	expect_eq!(page, height, "240000", ScrollHeight)?
	expect_eq!(page, status, "10000 of 10000 contacts", Status)?
	expect_eq!(page, "document.querySelector('#c1 .name').textContent", "Ada Hopper", FirstName)?

	# One row down at the top, then one row down in the middle of the list: one row in,
	# (in the middle) one row out, no hole of a kept row called. c116 comes in at 2,424 px
	# (rows of index 97 to 115 are mounted: the overscan is 4 above and below).
	want = Env.var_str!("CONTACTS_SCROLL_CALLS") ?? "9"
	scroll_to!(page, 24, "c16")?
	expect_eq!(page, calls, want, TopCalls)?
	scroll_to!(page, 2400, "c115")?
	_ = Browser.eval!(page, "window.n105 = document.getElementById('c105')")?
	scroll_to!(page, 2424, "c116")?
	expect_eq!(page, calls, want, MiddleCalls)?
	expect_eq!(page, "document.getElementById('c96') === null", "true", C96Gone)?
	expect_eq!(page, "document.getElementById('c105') === window.n105", "true", KeptNode)?

	# A search: "Turing" keeps contacts 61 to 70, 161 to 170, ... (1,000 of them). The box
	# keeps its scroll offset (2,424 px: kept place 101), so the window shows kept places 97
	# to 115; the height counts the kept contacts. Every mounted row matches.
	page.find("#search").fill!("Turing")?
	wait_eq!(page, status, "1000 of 10000 contacts", Search, 50)?
	expect_eq!(page, height, "24000", SearchHeight)?
	expect_eq!(page, "[...document.querySelectorAll('#list > .row .name')].every((e) => e.textContent.endsWith(' Turing'))", "true", SearchRows)?
	scroll_to!(page, 0, "c61")?
	expect_eq!(page, names_js, "Ada Turing,Alan Turing,Barbara Turing,Claude Turing,Donald Turing,Edsger Turing,Frances Turing,Grace Turing,John Turing,Margaret Turing,Ada Turing,Alan Turing,Barbara Turing,Claude Turing,Donald Turing", SearchTop)?
	expect_eq!(page, "document.querySelectorAll('#list > .row')[10].id", "c161", SearchKeptPlace)?
	# A one-row scroll in the filtered list: as many calls as without a filter.
	scroll_to!(page, 24, "c166")?
	expect_eq!(page, calls, want, SearchScrollCalls)?
	# A narrower search, then no match, then all contacts again.
	page.find("#search").fill!("Grace.Turing1")?
	wait_eq!(page, status, "11 of 10000 contacts", Narrow, 50)?
	page.find("#search").fill!("nobody")?
	wait_eq!(page, status, "0 of 10000 contacts", NoMatch, 50)?
	expect_eq!(page, "document.querySelector('#list .none').textContent", "No contacts", Empty)?
	expect_eq!(page, rows_js, "0", EmptyRows)?
	page.find("#search").fill!("")?
	wait_eq!(page, status, "10000 of 10000 contacts", All, 50)?

	# A selection, then a rename in the detail pane: the row shows the new name.
	scroll_to!(page, 0, "c1")?
	page.find("#c3").click!()?
	expect_eq!(page, "document.getElementById('detail-name').textContent", "Barbara Hopper", Selected)?
	expect_eq!(page, "document.getElementById('c3').className + '/' + document.getElementById('c2').className", "row selected/row", SelectedClass)?
	page.find("#rename").fill!("Barbara Liskov")?
	expect_eq!(page, "document.querySelector('#c3 .name').textContent", "Barbara Liskov", Renamed)?
	# The selection is an outer field: a click on another row moves the class.
	page.find("#c5").click!()?
	expect_eq!(page, "document.getElementById('c3').className + '/' + document.getElementById('c5').className", "row/row selected", Reselected)?

	# The focused row stays mounted while it is scrolled out, above and below the window.
	page.find("#c7 .note").fill!("hello")?
	_ = Browser.eval!(page, "window.n7 = document.querySelector('#c7 .note')")?
	scroll_to!(page, 2400, "c101")?
	expect_eq!(page, "document.querySelector('#c7 .note') === window.n7 && document.activeElement === window.n7", "true", PinnedAbove)?
	expect_eq!(page, "document.getElementById('c6') === null", "true", C6Gone)?
	scroll_to!(page, 0, "c1")?
	expect_eq!(page, "document.querySelector('#c7 .note') === window.n7 && window.n7.value", "hello", Back)?
	scroll_to!(page, 2400, "c101")?
	page.find("#c102 .note").fill!("far")?
	_ = Browser.eval!(page, "window.n102 = document.querySelector('#c102 .note')")?
	scroll_to!(page, 0, "c1")?
	expect_eq!(page, "document.querySelector('#c102 .note') === window.n102 && document.activeElement === window.n102", "true", PinnedBelow)?

	law = Browser.law!(page)?
	if !law.starts_with("ok ") {
		Err(RenderLaw(law))
	}?
	browser.close!()?
	Ok({})
}

expect_eq! = |page, js, want, label| {
	got = Browser.eval!(page, js)?
	if got == want Ok({}) else Err(Mismatch(label, got))
}

wait_eq! = |page, js, want, label, tries| {
	got = Browser.eval!(page, js)?
	if got == want {
		Ok({})
	} else if tries == 0 {
		Err(Mismatch(label, got))
	} else {
		Sleep.millis!(50)?
		wait_eq!(page, js, want, label, tries - 1)
	}
}
