# Label scopes and a reply (examples/scopes.roc, docs/SHPADOINKLE_WRITES.md W2). On
# a host with sets (scripts/l3-sets.sh) the reply of `go` writes `x.y`, which only
# the branch shown by `go` reads: its hole must refresh, though that read path came
# after the handler. `inc` writes `n` and calls only its hole. The render law holds
# on every host.
app [main!] {
	pf: platform "https://github.com/niclas-ahden/basic-cli/releases/download/0.32.0/3MnQnCrtfe6XS5qx58MnAGU6iWk8i1N24MYfoejcWeax.tar.zst",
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

	law = Browser.law!(page)?
	if !(law.starts_with("ok ")) {
		Err(RenderLaw(law))
	}?
	browser.close!()?
	Ok({})
}
