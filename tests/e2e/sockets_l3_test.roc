# The open sockets of examples/sockets_l3/app.roc (`app.sockets()`, a gauge that no spec step
# reads until RT1i). The rest of the old test is examples/sockets_l3/specs/sockets.scm.
# A panel's connection closes with its panel, and a `Task.scope!`'s when the scope returns:
# no socket stays open.
app [main!] {
	pf: platform "https://github.com/niclas-ahden/basic-cli/releases/download/0.33.0/Fq5bDZLSFweKhmVmrg3pQQykCJmvqZsmijkN9fLwARv2.tar.zst",
	playwright: "https://github.com/niclas-ahden/roc-playwright/releases/download/0.15.1/3tP6sNB4zffazkHJkdzQTxcme4m7x2Fk6fzL7zFKj4C6.tar.zst",
}

import Browser

text_js = |id| "document.getElementById('${id}').textContent"

main! = |_args| {
	{ browser, page } = Browser.open!("sockets_l3", "#echo")?

	page.find("#toggle").click!()?
	Browser.wait_eq!(page, "${text_js("link")} + '|' + app.sockets()", "online|1", PanelOpen, 40)?
	page.find("#toggle").click!()?
	Browser.wait_eq!(page, "${text_js("link")} + '|' + app.sockets()", "offline|0", PanelClosed, 40)?

	page.find("#scoped").click!()?
	Browser.wait_eq!(page, text_js("scoped-out"), "one", Scoped, 40)?
	Browser.wait_eq!(page, "app.tasks() + '|' + app.sockets()", "0|0", Idle, 40)?
	browser.close!()?
	Ok({})
}
