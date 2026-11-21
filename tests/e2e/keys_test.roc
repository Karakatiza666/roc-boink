# Keys that take many values (examples/keys.roc, docs/ROC_SHPADOINKLE_WITH_SIGNALS.md 8.1,
# E8): a `View.remount` part and a `View.switch` on a counter. 3000 new keys must not
# grow the live templates or the heap (`live_templates`, `heap_live`, check host): the
# remount keeps one template, and the switch frees branches no block uses. Then each
# of 2000 rows has a switch on its own value, and a shift gives each row the value of
# the next: 2000 lookups that find a cached branch, a few entries looked at for each
# (`stat_probes`), one new compile. The render law holds after every update.
app [main!] {
	pf: platform "https://github.com/niclas-ahden/basic-cli/releases/download/0.32.0/3MnQnCrtfe6XS5qx58MnAGU6iWk8i1N24MYfoejcWeax.tar.zst",
	playwright: "https://github.com/niclas-ahden/roc-playwright/releases/download/0.15.1/3tP6sNB4zffazkHJkdzQTxcme4m7x2Fk6fzL7zFKj4C6.tar.zst",
}

import Browser

click_js = |id, n| "(() => { const b = document.getElementById('${id}'); for (let i = 0; i < ${n.to_str()}; i++) b.click(); return 1 })()"
stats_js = "[app.exports.live_templates(), app.exports.heap_live(), app.exports.stat_probes(), app.exports.stat_compiles()].join(' ')"

stats! = |page| {
	s = Browser.eval!(page, stats_js)?
	n = s.split_on(" ").map(|w| U64.from_str(w) ?? 0)
	Ok({ tmpls: n.get(0) ?? 0, heap: n.get(1) ?? 0, probes: n.get(2) ?? 0, compiles: n.get(3) ?? 0 })
}

main! = |_args| {
	{ browser, page } = Browser.open!("keys", "#bump")?

	# A new key remounts the part: the input loses its text. The switch shows the key.
	page.find("#in").fill!("x")?
	_ = Browser.eval!(page, click_js("bump", 1))?
	expect_eq!(page, "[document.getElementById('in').value, document.getElementById('k').textContent, document.getElementById('s').textContent].join('|')", "|1|1", Remount)?

	# Warm up (the allocator's pages, the unused branches the engine keeps), then 3000 keys.
	_ = Browser.eval!(page, click_js("bump", 300))?
	before = stats!(page)?
	_ = Browser.eval!(page, click_js("bump", 1000))?
	_ = Browser.eval!(page, click_js("bump", 1000))?
	_ = Browser.eval!(page, click_js("bump", 1000))?
	after = stats!(page)?
	expect_eq!(page, "document.getElementById('s').textContent", "3301", Keys)?
	if after.tmpls != before.tmpls {
		Err(LiveTemplates(before.tmpls, after.tmpls))
	}?
	if after.heap > before.heap + 32768 {
		Err(HeapGrew(before.heap, after.heap))
	}?

	# 2000 rows, each with a switch on its value; a shift: 2000 lookups, one compile.
	_ = Browser.eval!(page, click_js("rows", 1))?
	expect_eq!(page, "document.querySelectorAll('#list i').length", "2000", Rows)?
	r0 = stats!(page)?
	_ = Browser.eval!(page, click_js("shift", 1))?
	r1 = stats!(page)?
	expect_eq!(page, "document.querySelector('#list li:last-child i').textContent", "2000", Shifted)?
	if r1.compiles - r0.compiles != 1 {
		Err(ShiftCompiles(r1.compiles - r0.compiles))
	}?
	if r1.probes - r0.probes > 4 * 2000 {
		Err(LookupCost(r1.probes - r0.probes))
	}?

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
