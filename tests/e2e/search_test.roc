# Io task handlers on the web (examples/search.roc; docs/gpu/DESIGN.md, phase 18):
# `on_input_latest`, `on_submit_run`, `on_click_run`, `on_click_latest` and a task
# node, over JSPI. A handler's pending write shows before its task ends; the task's
# writes apply; a newer search cancels an older one, so the older (slower)
# response never lands; closing a panel cancels its tasks (the fetch is aborted,
# the defer still applies); a task error is reported.
app [main!] {
	pf: platform "https://github.com/niclas-ahden/basic-cli/releases/download/0.32.0/3MnQnCrtfe6XS5qx58MnAGU6iWk8i1N24MYfoejcWeax.tar.zst",
	playwright: "https://github.com/niclas-ahden/roc-playwright/releases/download/0.15.1/3tP6sNB4zffazkHJkdzQTxcme4m7x2Fk6fzL7zFKj4C6.tar.zst",
}

import pf.Sleep
import Browser

text_js = |id| "document.getElementById('${id}').textContent"

rows_js = "[...document.querySelectorAll('#rows li')].map((l) => l.firstChild.data).join(' ')"

main! = |_args| {
	{ browser, page } = Browser.open!("search", "#query")?
	expect_eq!(page, "typeof WebAssembly.Suspending", "function", Jspi)?

	# A task node: the clock ticks every 100 ms while the panel is open.
	wait_eq!(page, "Number(${text_js("ticks")}) >= 2", "true", Ticking, 40)?

	# Search as you type. "a" takes 600 ms on the server, "ap" 60 ms. The pending
	# write shows at once; "ap" answers first, and the "a" task was canceled in its
	# request, so its late answer never overwrites the newer hits.
	page.find("#query").fill!("a")?
	expect_eq!(page, text_js("hits"), "searching...", PendingSearch)?
	page.find("#query").fill!("ap")?
	wait_eq!(page, text_js("hits"), "apple\napricot\ngrape\npapaya", NewerHits, 40)?
	Sleep.millis!(900)?
	expect_eq!(page, "${text_js("hits")} + '|' + ${text_js("searches")}", "apple\napricot\ngrape\npapaya|1", OlderNeverLands)?
	# An HTTP error status is written into the model by the task.
	page.find("#query").fill!("boom")?
	wait_eq!(page, text_js("hits"), "error: 500", SearchError, 40)?

	# A form: the submit writes "sending" at once, the reply writes the result.
	page.find("#name").fill!("ann")?
	page.find("#send").click!()?
	expect_eq!(page, text_js("signup-status"), "sending ann", PendingSubmit)?
	wait_eq!(page, text_js("signup-status"), "welcome ann", Submitted, 40)?
	page.find("#name").fill!("taken")?
	page.find("#send").click!()?
	wait_eq!(page, text_js("signup-status"), "refused: 409", Refused, 40)?

	# Closing the panel cancels its task node and the slow load started in it
	# (owned by the panel's block). The load's request (1.5 s) is aborted, so both
	# tasks end at once; its defer clears `busy`; its write never lands.
	page.find("#load").click!()?
	expect_eq!(page, "${text_js("busy")} + '|' + app.tasks()", "busy|2", Loading)?
	page.find("#toggle").click!()?
	wait_eq!(page, "${text_js("busy")} + '|' + app.tasks()", "idle|0", CanceledOnClose, 10)?
	ticks = Browser.eval!(page, text_js("ticks"))?
	Sleep.millis!(1700)?
	expect_eq!(page, "${text_js("ticks")} + '|' + ${text_js("loaded")}", "${ticks}|", NoWritesAfterCancel)?
	# Opening it again mounts a new task node: the clock runs again.
	page.find("#toggle").click!()?
	wait_eq!(page, "Number(${text_js("ticks")}) > ${ticks}", "true", TickingAgain, 40)?
	page.find("#toggle").click!()?

	# A task that ends with an error (a 404 is `Status(404)`) is reported.
	page.find("#broken").click!()?
	wait_eq!(page, "app.taskErrors.join('|')", "Status(404)", TaskError, 40)?

	# Tasks in `each` items write their own item; removing an item cancels its task.
	page.find("#rows li:nth-child(2) .check").click!()?
	page.find("#rows li:nth-child(3) .check").click!()?
	expect_eq!(page, rows_js, "a:idle b:checking c:checking", RowsPending)?
	page.find("#rows li:nth-child(2) .remove").click!()?
	wait_eq!(page, rows_js, "a:idle c:ok", RowWrite, 40)?

	# `on_click_latest`: each click restarts the task, so only the last one writes.
	page.find("#count").click!()?
	page.find("#count").click!()?
	page.find("#count").click!()?
	expect_eq!(page, text_js("latest"), "waiting", Restarted)?
	wait_eq!(page, text_js("latest"), "click 3", LastWins, 40)?

	wait_eq!(page, "app.tasks()", "0", NoTasks, 40)?
	expect_eq!(page, "app.taskErrors.length", "1", OneError)?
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
