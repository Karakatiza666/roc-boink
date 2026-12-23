# The root layout of examples/loads_boot awaits a load at the first paint, on a real server
# (platforms/web/www/serve.mjs): the value shows with no click, and the page sends one request.
app [main!] {
	pf: platform "https://github.com/niclas-ahden/basic-cli/releases/download/0.33.0/Fq5bDZLSFweKhmVmrg3pQQykCJmvqZsmijkN9fLwARv2.tar.zst",
	playwright: "https://github.com/niclas-ahden/roc-playwright/releases/download/0.15.1/3tP6sNB4zffazkHJkdzQTxcme4m7x2Fk6fzL7zFKj4C6.tar.zst",
}

import pf.Sleep
import pf.Stdout
import Browser

main! = |_args| {
	{ browser, page } = Browser.open!("loads_boot", "#title")?
	Browser.wait_eq!(page, "document.getElementById('team')?.textContent", "red", Value, 50)?
	# A second request would come with the mount of the settled part.
	Sleep.millis!(500)?
	requests = Browser.eval!(page, "performance.getEntriesByType('resource').filter((e) => e.name.endsWith('/loads_boot/team')).length")?
	if requests != "1" return Err(Requests(requests))
	got = Browser.law!(page)?
	if !got.starts_with("ok ") return Err(RenderLaw(got))
	browser.close!()?
	Stdout.line!("loads boot: the value shows with one request, render law ok")?
	Ok({})
}
