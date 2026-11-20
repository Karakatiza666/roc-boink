# WebSockets on the web (examples/sockets.roc; docs/gpu/DESIGN.md 4.5, phase 18
# part 2): connect, send and receive text and binary, the buffered amount,
# `receive_within!` timing out, what the browser cannot do (ping, a close code
# other than 1000 or 3000 to 4999), a server close, the message limit, a failed
# connect, `Io.restrict` without `net`; a connection owned by a task node that
# closes (1000, "scope ended") when its panel closes, a handler that sends on a
# stored connection, and a `Task.scope!` that closes its connection when it returns.
app [main!] {
	pf: platform "https://github.com/niclas-ahden/basic-cli/releases/download/0.32.0/3MnQnCrtfe6XS5qx58MnAGU6iWk8i1N24MYfoejcWeax.tar.zst",
	playwright: "https://github.com/niclas-ahden/roc-playwright/releases/download/0.15.1/3tP6sNB4zffazkHJkdzQTxcme4m7x2Fk6fzL7zFKj4C6.tar.zst",
}

import pf.Sleep
import Browser

text_js = |id| "document.getElementById('${id}').textContent"

# The dev server's WebSocket log lines that mention `who`, as of the previous
# poll (each poll fetches the log again; `eval` does not wait for a promise).
log_js = |who| "(fetch('/ws/log').then((r) => r.json()).then((l) => (window.wsLog = l)), (window.wsLog ?? []).filter((s) => s.includes('who=${who}')).join('|'))"

main! = |_args| {
	{ browser, page } = Browser.open!("sockets", "#echo")?

	page.find("#echo").click!()?
	steps = [
		"open",
		"text hi",
		"binary [1, 2, 3]",
		"buffered 0",
		"timed out",
		"network not in a browser: ping",
		"invalid close",
		"closed 4001 bye clean Peer",
		"closed 4001 bye clean Peer",
		"closed 1009 message too big unclean Us",
		"network connect failed",
		"denied",
		"done",
	]
	wait_eq!(page, text_js("steps"), Str.join_with(steps, "|"), EchoSteps, 50)?
	wait_eq!(page, log_js("echo"), "open /ws/echo?who=echo|server close /ws/echo?who=echo 4001 bye|client close /ws/echo?who=echo 4001 bye", EchoLog, 20)?
	expect_eq!(page, log_js("denied"), "", DeniedNeverOpened)?

	# A connection for the life of a panel; a handler sends on it.
	page.find("#toggle").click!()?
	wait_eq!(page, "${text_js("panel-status")} + '|' + ${text_js("link")}", "open|online", PanelOpen, 40)?
	page.find("#send").click!()?
	wait_eq!(page, text_js("echoes"), "ping 0", HandlerSend, 40)?
	page.find("#send").click!()?
	wait_eq!(page, text_js("echoes"), "ping 0,ping 1", HandlerSendAgain, 40)?
	# Closing the panel cancels the task in its receive; the connection closes
	# with it (1000, "scope ended"), and the defer marks the link offline.
	page.find("#toggle").click!()?
	wait_eq!(page, "${text_js("link")} + '|' + app.sockets() + '|' + app.tasks()", "offline|0|0", PanelClosed, 40)?
	wait_eq!(page, log_js("panel"), "open /ws/echo?who=panel|client close /ws/echo?who=panel 1000 scope ended", ScopeEndClose, 40)?

	# One `Task.scope!` per connection: it closes when the scope returns.
	page.find("#scoped").click!()?
	wait_eq!(page, text_js("scoped-out"), "one", Scoped, 40)?
	wait_eq!(page, log_js("scoped"), "open /ws/echo?who=scoped|client close /ws/echo?who=scoped 1000 scope ended", ScopedClose, 40)?

	wait_eq!(page, "app.tasks() + '|' + app.sockets() + '|' + app.taskErrors.length", "0|0|0", Idle, 40)?
	law = Browser.law!(page)?
	if !law.starts_with("ok ") {
		Err(RenderLaw(law))
	}?
	browser.close!()?
	Ok({})
}

expect_eq! = |page, js, want, label| {
	got = Browser.eval!(page, js)?
	if got == want Ok({}) else Err(Mismatch(label, got))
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
