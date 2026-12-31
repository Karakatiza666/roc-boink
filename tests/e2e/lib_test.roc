# Imports by path (examples/lib), on the check host: two components named Badge from two
# directories of lib/, one of them under another name, and a Roc module of lib/functions/.
# The render law holds after the update.
app [main!] {
	pf: platform "https://github.com/niclas-ahden/basic-cli/releases/download/0.33.0/Fq5bDZLSFweKhmVmrg3pQQykCJmvqZsmijkN9fLwARv2.tar.zst",
	playwright: "https://github.com/niclas-ahden/roc-playwright/releases/download/0.15.1/3tP6sNB4zffazkHJkdzQTxcme4m7x2Fk6fzL7zFKj4C6.tar.zst",
}

import Browser

main! = |_args| {
	{ browser, page } = Browser.open!("lib", "#shop")?
	expect_eq!(page, parts, "2.50|tea|Sale: two for one", Mount)?
	law!(page, LawMount)?
	page.find("#add").click!()?
	expect_eq!(page, parts, "5.00|tea|Sale: two for one", Added)?
	law!(page, LawAdded)?
	browser.close!()?
	Ok({})
}

parts = "['#total', '.badge', '.sale'].map((s) => document.querySelector(s).textContent).join('|')"

law! = |page, label| {
	got = Browser.law!(page)?
	if got.starts_with("ok ") Ok({}) else Err(RenderLaw(label, got))
}

expect_eq! = |page, js, want, label| {
	got = Browser.eval!(page, js)?
	if got == want Ok({}) else Err(Mismatch(label, got))
}
