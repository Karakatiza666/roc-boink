# Component children (JF7, examples/slots_tpl), on the check host. Slots.boink gives Card.boink
# content: in `children`, which Card renders in its `{#if}`, `<p>{n}</p>`, a button that writes
# `n` and an each over `rows`; in `footer`, `<b>{n}</b>`. The second use gives none: its
# footer shows the fallback. Each root of the content starts with the marks of an app's content
# (the label scope `/`, no write base, the app's label table), so its holes and handlers mean
# what they mean in the app (docs/BOINK_WRITES.md "Slot mark"). `app.stats` counts the hole
# calls and the key reads of the last update. The render law holds after every update.
# - `.inc` writes `n`: the two holes that read it (`p.n` and `b.foot`), not Card's.
# - `.row` writes one row's label: that row's hole.
# - `#other` writes `other`: its own hole; no hole in the content or in Card.
# - Closing the first card (Card's handler) calls its `{#if}` hole and its title hole (a prop
#   hole reads all of the use); the content leaves.
# - Opening it again: the same two holes, then the content's mount: `p.n`, the each and its two
#   rows (6 calls), and the two row keys.
# - `.inc` after that: the two holes again (the content's marks hold in the new mount).
app [main!] {
	pf: platform "https://github.com/Karakatiza666/basic-cli/releases/download/0.32.0-boink.1/CbqrJzn3RpXkHWXfzy7ypHX1B9VMYdBNa38L7SnaxrME.tar.zst",
	playwright: "https://github.com/niclas-ahden/roc-playwright/releases/download/0.15.1/3tP6sNB4zffazkHJkdzQTxcme4m7x2Fk6fzL7zFKj4C6.tar.zst",
}

import Browser

main! = |_args| {
	{ browser, page } = Browser.open!("slots_tpl", "#other")?
	expect_eq!(page, "${text_of(".card:nth-of-type(1) .foot")} + '|' + ${text_of(".card:nth-of-type(2) .nofoot")} + '|' + ${all_text(".row")}", "0|none|a,b", Mount)?
	law!(page, LawMount)?

	page.find(".inc").click!()?
	expect_eq!(page, "${text_of(".n")} + '|' + ${text_of(".foot")} + '|' + ${counts}", "1|1|2|0", Inc)?
	law!(page, LawInc)?

	page.find("li:first-child .row").click!()?
	expect_eq!(page, "${all_text(".row")} + '|' + ${counts}", "a!,b|1|0", Row)?
	law!(page, LawRow)?

	page.find("#other").click!()?
	expect_eq!(page, "${text_of("#other")} + '|' + ${counts}", "1|1|0", Other)?
	law!(page, LawOther)?

	page.find(".card:nth-of-type(1) .toggle").click!()?
	expect_eq!(page, "${text_of(".n")} + '|' + ${counts}", "undefined|2|0", Close)?
	law!(page, LawClose)?

	page.find(".card:nth-of-type(1) .toggle").click!()?
	expect_eq!(page, "${text_of(".n")} + '|' + ${all_text(".row")} + '|' + ${counts}", "1|a!,b|6|2", Open)?
	law!(page, LawOpen)?

	page.find(".inc").click!()?
	expect_eq!(page, "${text_of(".n")} + '|' + ${text_of(".foot")} + '|' + ${counts}", "2|2|2|0", IncAgain)?
	law!(page, LawIncAgain)?

	browser.close!()?
	Ok({})
}

text_of = |sel| "(document.querySelector('${sel}') || {}).textContent"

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
