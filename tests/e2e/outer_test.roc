# A template list whose items read an outer field (examples/outer_shp,
# docs/ROC_SHPADOINKLE_WITH_SIGNALS.md 8.1, E7): its fingerprint hole,
# `Str.inspect` of a list of 10,000 strings, runs only after a write to that
# field. With the read sets (ops flavor), typing in `note` calls the two holes
# that read it, the input's value and the echo (OUTER_NOTE_CALLS=2); without
# them (zig build e2e-shp) the fingerprint runs too (3). A write
# of `marks` refreshes the rows; with the read sets the list's set in its op names
# `marks`, so it needs no fingerprint call (W4, OUTER_MARK_CALLS). The render law holds.
app [main!] {
	pf: platform "https://github.com/niclas-ahden/basic-cli/releases/download/0.32.0/3MnQnCrtfe6XS5qx58MnAGU6iWk8i1N24MYfoejcWeax.tar.zst",
	playwright: "https://github.com/niclas-ahden/roc-playwright/releases/download/0.15.1/3tP6sNB4zffazkHJkdzQTxcme4m7x2Fk6fzL7zFKj4C6.tar.zst",
}

import pf.Env
import playwright.Playwright exposing [assert!]
import Browser

main! = |_args| {
	{ browser, page } = Browser.open!("outer_shp", "#note")?
	mark_is!(page, "", Start)?

	page.find("#note").fill!("a")?
	assert!(page.find("#echo").has_text("a"))?
	want = Env.var_str!("OUTER_NOTE_CALLS") ?? "3"
	calls = Browser.eval!(page, "app.stats.calls")?
	if calls != want {
		Err(NoteCalls(calls, want))
	}?
	Browser.allocs!(page, "outer.note")?
	Browser.labels!(page, "outer")?

	page.find("#mark").click!()?
	mark_is!(page, "*", Marked)?
	mark_calls = Env.var_str!("OUTER_MARK_CALLS") ?? ""
	got_mark = Browser.eval!(page, "app.stats.calls")?
	if mark_calls != "" and got_mark != mark_calls {
		Err(MarkCalls(got_mark, mark_calls))
	}?
	page.find("#unmark").click!()?
	mark_is!(page, "", Unmarked)?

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
