# Content in component parents (JF7 C3, examples/slots_nested_tpl), on the check host. P gives
# Mid content (`{k} {label}`, a button that writes `k`, a use of Tag) and forwards the app's
# (`{name}`). Mid gives Card content (`{mv}`) and forwards P's. Card renders its children in an
# `{#if}` branch, which the host compiles at run time. Each root of P's content starts with
# P's slot mark: the engine restores the label scope and write base of P's use of Mid (the
# frame of its base `md` with the id P), so `{k}` reads `p.k` (or `rows[].p.k`), not
# `p.md.c.k` (docs/BOINK_WRITES.md "Slot mark").
# The counts (hole calls | key reads) are those of the same app with each content written
# next to its use (.tmp/design/jf7-stack.md 8.6): a write in P calls 5 holes, `.name` 12, a
# Tag 4. Tag's prop hole reads all of P's use, so each write in P calls it too. The two `h2`
# steps differ from that app by design (2 and 8): the content leaves and mounts with the
# branch. The render law and the read-set promise hold after every step.
app [main!] {
	pf: platform "https://github.com/Karakatiza666/basic-cli/releases/download/0.32.0-boink.1/CbqrJzn3RpXkHWXfzy7ypHX1B9VMYdBNa38L7SnaxrME.tar.zst",
	playwright: "https://github.com/niclas-ahden/roc-playwright/releases/download/0.15.1/3tP6sNB4zffazkHJkdzQTxcme4m7x2Fk6fzL7zFKj4C6.tar.zst",
}

import Browser

main! = |_args| {
	{ browser, page } = Browser.open!("slots_nested_tpl", ".z")?
	expect_eq!(page, all_text(".kk"), "0 N,10 N,20 N", Mount)?
	law!(page, LawMount)?
	page.find(".ki >> nth=0").click!()?
	expect_eq!(page, counts, "5|0", KiRoot)?
	law!(page, KiRoot)?
	page.find(".pk").click!()?
	expect_eq!(page, counts, "5|0", Pk)?
	law!(page, Pk)?
	page.find(".name").click!()?
	expect_eq!(page, counts, "12|0", Name)?
	law!(page, Name)?
	page.find(".z").click!()?
	expect_eq!(page, counts, "1|0", Z)?
	law!(page, Z)?
	page.find(".ki >> nth=1").click!()?
	expect_eq!(page, counts, "5|0", KiItem)?
	law!(page, KiItem)?
	page.find(".rk >> nth=0").click!()?
	expect_eq!(page, counts, "5|0", Rk)?
	law!(page, Rk)?
	page.find(".mi >> nth=0").click!()?
	expect_eq!(page, counts, "4|0", MiRoot)?
	law!(page, MiRoot)?
	page.find(".mi >> nth=1").click!()?
	expect_eq!(page, counts, "4|0", MiItem)?
	law!(page, MiItem)?
	page.find("h2 >> nth=0").click!()?
	expect_eq!(page, counts, "2|0", Close)?
	law!(page, Close)?
	page.find(".ki >> nth=0").click!()?
	expect_eq!(page, counts, "5|0", KiAfterClose)?
	law!(page, KiAfterClose)?
	page.find("h2 >> nth=0").click!()?
	expect_eq!(page, counts, "8|0", Open)?
	law!(page, Open)?
	page.find(".ki >> nth=0").click!()?
	expect_eq!(page, counts, "5|0", KiAfterOpen)?
	law!(page, KiAfterOpen)?
	page.find(".ki >> nth=1").click!()?
	expect_eq!(page, counts, "5|0", KiItemAfterOpen)?
	law!(page, KiItemAfterOpen)?
	page.find(".name").click!()?
	expect_eq!(page, counts, "12|0", NameAgain)?
	law!(page, NameAgain)?
	page.find(".tag >> nth=0").click!()?
	expect_eq!(page, counts, "4|0", TagRoot)?
	law!(page, TagRoot)?
	page.find(".ki >> nth=0").click!()?
	expect_eq!(page, counts, "5|0", KiTag)?
	law!(page, KiTag)?
	page.find(".tag >> nth=1").click!()?
	expect_eq!(page, counts, "4|0", TagItem)?
	law!(page, TagItem)?
	page.find(".name").click!()?
	expect_eq!(page, counts, "12|0", NameTag)?
	law!(page, NameTag)?
	expect_eq!(page, all_text(".kk"), "103 M,113 M,20 M", End)?
	browser.close!()?
	Ok({})
}

all_text = |sel| "Array.from(document.querySelectorAll('${sel}')).map((e) => e.textContent).join(',')"

# The hole calls and the key reads of the last update.
counts = "app.stats.calls + '|' + app.stats.keys"

law! = |page, label| {
	got = Browser.law!(page)?
	if got.starts_with("ok ") Ok({}) else Err(RenderLaw(label, got))
}

expect_eq! = |page, js, want, label| {
	got = Browser.eval!(page, js)?
	if got == want Ok({}) else Err(Mismatch(label, got))
}
