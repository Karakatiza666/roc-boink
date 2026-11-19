# Equality gates on the block host (examples/gates.roc, built with the gates
# flavor of the platform, platforms/shpadoinkle/gates.roc). Each step checks the
# DOM, the holes called (`app.stats.calls`) and the render law.
app [main!] {
	pf: platform "https://github.com/niclas-ahden/basic-cli/releases/download/0.32.0/3MnQnCrtfe6XS5qx58MnAGU6iWk8i1N24MYfoejcWeax.tar.zst",
	playwright: "https://github.com/niclas-ahden/roc-playwright/releases/download/0.15.1/3tP6sNB4zffazkHJkdzQTxcme4m7x2Fk6fzL7zFKj4C6.tar.zst",
}

import playwright.Playwright exposing [assert!]
import Browser

cells_js = "[...document.querySelectorAll('i.cell')].map((c) => c.textContent).join(' ')"

ids_js = "[...document.querySelectorAll('li > b')].map((c) => c.textContent).join(' ')"

main! = |_args| {
	{ browser, page } = Browser.open!("gates", "#other")?
	expect_eq!(page, cells_js, "a b c", Mount)?

	# A write outside the gated part and list: the part is equal (no refresh) and the
	# list is equal (no keys call, no item): only the root hole.
	page.find("#other").click!()?
	assert!(page.find("#count").has_text("other 1"))?
	expect_eq!(page, "app.stats.calls", "1", OtherCalls)?

	# A write of the gated part: the root hole and the part's hole.
	page.find("#bump").click!()?
	assert!(page.find("#panel").has_text("p 1"))?
	expect_eq!(page, "app.stats.calls", "2", BumpCalls)?

	# A row edit: the rows' keys, then only the changed row r1 (its id hole and its
	# nested gated list: keys and the new cell), and the root hole.
	page.find("#edit").click!()?
	expect_eq!(page, cells_js, "a b z c", EditCells)?
	expect_eq!(page, "app.stats.calls", "5", EditCalls)?

	# A reverse with an edit of r0, which moves: r0's nested list is not gated (its
	# env changed), the other moved row is equal and skipped.
	page.find("#flip").click!()?
	expect_eq!(page, ids_js, "r2 r1 r0", FlipIds)?
	expect_eq!(page, cells_js, "c b z a y", FlipCells)?
	expect_eq!(page, "app.stats.calls", "6", FlipCalls)?

	law = Browser.law!(page)?
	browser.close!()?
	if (law == "ok 5") Ok({}) else Err(RenderLaw(law))
}

expect_eq! = |page, js, want, label| {
	got = Browser.eval!(page, js)?
	if (got == want) Ok({}) else Err(Mismatch(label, got))
}
