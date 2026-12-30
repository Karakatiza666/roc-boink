# A template list whose items read an outer field (examples/outer,
# docs/BOINK_SIGNALS.md 8.1, E7). The list has no fingerprint since C2
# (docs/BOINK_CONSOLIDATE.md): its watched hole is "" and the host does not call it.
# A template app is built the ops way (W7): typing in `note` calls the two
# holes that read it, the input's value and the echo (OUTER_NOTE_CALLS, 2). A write
# of `marks` refreshes the rows: the list's set in its op names `marks` (W4,
# OUTER_MARK_CALLS, 100). A task of an item of a computed list refreshes the other items (EL1).
# The render law holds.
app [main!] {
	pf: platform "https://github.com/niclas-ahden/basic-cli/releases/download/0.33.0/Fq5bDZLSFweKhmVmrg3pQQykCJmvqZsmijkN9fLwARv2.tar.zst",
	playwright: "https://github.com/niclas-ahden/roc-playwright/releases/download/0.15.1/3tP6sNB4zffazkHJkdzQTxcme4m7x2Fk6fzL7zFKj4C6.tar.zst",
}

import pf.Env
import playwright.Playwright exposing [assert!]
import Browser

main! = |_args| {
	{ browser, page } = Browser.open!("outer", "#note")?
	mark_is!(page, "", Start)?

	page.find("#note").fill!("a")?
	assert!(page.find("#echo").has_text("a"))?
	want = Env.var_str!("OUTER_NOTE_CALLS") ?? "2"
	calls = Browser.eval!(page, "app.stats.calls")?
	if calls != want {
		Err(NoteCalls(calls, want))
	}?
	Browser.allocs!(page, "outer.note")?
	Browser.labels!(page, "outer")?

	page.find("#mark").click!()?
	mark_is!(page, "*", Marked)?
	mark_calls = Env.var_str!("OUTER_MARK_CALLS") ?? "100"
	got_mark = Browser.eval!(page, "app.stats.calls")?
	if mark_calls != "" and got_mark != mark_calls {
		Err(MarkCalls(got_mark, mark_calls))
	}?
	page.find("#unmark").click!()?
	mark_is!(page, "", Unmarked)?

	# A task of an item of a computed list: the item that was picked before refreshes too.
	page.find("#tabs button:nth-child(1)").click!()?
	assert!(page.find("#tabs").has_text("0*12"))?
	page.find("#tabs button:nth-child(2)").click!()?
	assert!(page.find("#tabs").has_text("01*2"))?

	law = Browser.law!(page)?
	if !(law.starts_with("ok ")) {
		Err(RenderLaw(law))
	}?
	browser.close!()?
	Ok({})
}

# The mark of row 7 (the eighth row), exactly.
mark_is! = |page, want, label| {
	got = Browser.eval!(page, "document.querySelector('#rows li:nth-child(8) b').textContent")?
	if got == want Ok({}) else Err(Mismatch(label, got))
}
