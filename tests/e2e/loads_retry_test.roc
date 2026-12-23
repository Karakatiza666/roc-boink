# The loads of examples/loads_retry (docs/LOAD_DESIGN.md 3.4) on the check host, with the real
# clock of the browser: the web spec runner's test clock gives `io.now!` the real time, so the
# 100 ms rule needs this test. Each body counts its runs in the local store (`n-down`,
# `n-refused`).
# - An `{#await}` at the root of a component, a server that always fails, and a failed part that
#   takes more than 100 ms to render: 2 requests at most over 3 s (an earlier draft sent 23 in 6 s).
# - A body that refuses its input with no wait: it runs one time.
# - The render law holds at the end.
app [main!] {
	pf: platform "https://github.com/niclas-ahden/basic-cli/releases/download/0.33.0/Fq5bDZLSFweKhmVmrg3pQQykCJmvqZsmijkN9fLwARv2.tar.zst",
	playwright: "https://github.com/niclas-ahden/roc-playwright/releases/download/0.15.1/3tP6sNB4zffazkHJkdzQTxcme4m7x2Fk6fzL7zFKj4C6.tar.zst",
}

import pf.Sleep
import pf.Stdout
import Browser

main! = |_args| {
	{ browser, page } = Browser.open!("loads_retry", "#title")?

	# The failed parts come.
	Browser.wait_eq!(page, "!!document.getElementById('down-failed') + '|' + !!document.getElementById('refuse-failed')", "true|true", Failed, 50)?
	Sleep.millis!(3000)?

	# The loads after 3 s: the failed parts stay, the bodies ran 2 times at most and 1 time.
	expect_eq!(page, "!!document.getElementById('down-failed') + '|' + !!document.getElementById('refuse-failed')", "true|true", Stay)?
	down = Browser.eval!(page, count("down"))?
	if down == "1" or down == "2" {} else return Err(DownLoads(down))
	expect_eq!(page, count("refused"), "1", RefusedLoads)?
	law!(page, Law)?
	browser.close!()?
	Stdout.line!("loads retry: ${down} loads of a failed slow part, 1 of a refused body, render law ok")?
	Ok({})
}

# The store keys have the path of the wasm before them (`storagePrefix` of runtime.js).
count = |name| "localStorage.getItem(Object.keys(localStorage).find(k => k.endsWith(':n-${name}')))"

law! = |page, label| {
	got = Browser.law!(page)?
	if got.starts_with("ok ") Ok({}) else Err(RenderLaw(label, got))
}

expect_eq! = |page, js, want, label| {
	got = Browser.eval!(page, js)?
	if got == want Ok({}) else Err(Mismatch(label, got))
}
