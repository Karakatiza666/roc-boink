# The open sockets of examples/sockets/app.roc (`app.sockets()`, a gauge that no spec step
# reads until RT1i). The rest of the old test is examples/sockets/specs/sockets.scm.
# A panel's connection closes with its panel, and a `Task.scope!`'s when the scope returns:
# no socket stays open.
app [main!] {
	pf: platform "https://github.com/Karakatiza666/basic-cli/releases/download/0.32.0-boink.1/CbqrJzn3RpXkHWXfzy7ypHX1B9VMYdBNa38L7SnaxrME.tar.zst",
	playwright: "https://github.com/niclas-ahden/roc-playwright/releases/download/0.15.1/3tP6sNB4zffazkHJkdzQTxcme4m7x2Fk6fzL7zFKj4C6.tar.zst",
}

import pf.Sleep
import Browser

text_js = |id| "document.getElementById('${id}').textContent"

main! = |_args| {
	{ browser, page } = Browser.open!("sockets", "#echo")?

	page.find("#toggle").click!()?
	wait_eq!(page, "${text_js("link")} + '|' + app.sockets()", "online|1", PanelOpen, 40)?
	page.find("#toggle").click!()?
	wait_eq!(page, "${text_js("link")} + '|' + app.sockets()", "offline|0", PanelClosed, 40)?

	page.find("#scoped").click!()?
	wait_eq!(page, text_js("scoped-out"), "one", Scoped, 40)?
	wait_eq!(page, "app.tasks() + '|' + app.sockets()", "0|0", Idle, 40)?
	browser.close!()?
	Ok({})
}

# Poll every 100 ms, `tries` times.
wait_eq! = |page, js, want, label, tries| {
	got = Browser.eval!(page, js)?
	if got == want {
		Ok({})
	} else if tries == 0 {
		Err(Mismatch(label, got))
	} else {
		Sleep.millis!(100)?
		wait_eq!(page, js, want, label, tries - 1)
	}
}
