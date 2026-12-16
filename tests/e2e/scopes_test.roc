# Label scopes and a reply (examples/scopes/app.roc, docs/BOINK_WRITES.md W2). On
# a host with sets (scripts/l3-sets.sh) the reply of `go` writes `x.y`, which only
# the branch shown by `go` reads: its hole must refresh, though that read path came
# after the handler. `inc` writes `n` and calls only its hole. The render law holds
# on every host. Item labels (W6): `#all` writes `rows[].n` of every row from the root,
# each row's "+10" `[].n` of its own row; every row shows its value, and neither reads a
# key, as the label keeps the list (every web host reads the sets since W6).
app [main!] {
	pf: platform "https://github.com/Karakatiza666/basic-cli/releases/download/0.32.0-boink.1/CbqrJzn3RpXkHWXfzy7ypHX1B9VMYdBNa38L7SnaxrME.tar.zst",
	playwright: "https://github.com/niclas-ahden/roc-playwright/releases/download/0.15.1/3tP6sNB4zffazkHJkdzQTxcme4m7x2Fk6fzL7zFKj4C6.tar.zst",
}

import playwright.Playwright exposing [assert!]
import Browser

main! = |_args| {
	{ browser, page } = Browser.open!("scopes", "#go")?
	page.find("#go").click!()?
	assert!(page.find("#y").has_text("1")) ? |e| ReplyShouldRefreshNewBranch(Str.inspect(e))

	page.find("#inc").click!()?
	assert!(page.find("#n").has_text("1")) ? |e| IncShouldWriteN(Str.inspect(e))
	Browser.labels!(page, "scopes")?

	rows = "[...document.querySelectorAll('li')].map((e) => e.firstChild.textContent).join(',')"
	page.find("#all").click!()?
	expect_eq!(page, rows, "1,1,1", AllRows)?
	expect_eq!(page, "document.getElementById('sum').textContent", "3", AllSum)?
	expect_eq!(page, "app.stats.keys", "0", AllKeys)?
	page.find("li:nth-child(2) .ten").click!()?
	expect_eq!(page, rows, "1,11,1", TenRows)?
	expect_eq!(page, "document.getElementById('sum').textContent", "13", TenSum)?
	expect_eq!(page, "app.stats.keys", "0", TenKeys)?
	page.find("#all").click!()?
	expect_eq!(page, rows, "2,12,2", AllRows2)?

	law = Browser.law!(page)?
	if !(law.starts_with("ok ")) {
		Err(RenderLaw(law))
	}?
	browser.close!()?
	Ok({})
}

expect_eq! = |page, js, want, label| {
	got = Browser.eval!(page, js)?
	if got == want Ok({}) else Err(Mismatch(label, got))
}
