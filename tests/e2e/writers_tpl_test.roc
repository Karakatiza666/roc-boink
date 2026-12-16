# The writers of a task in a template (examples/writers_tpl, docs/BOINK_TASK_WRITES.md 3.2,
# step X2): the same steps and counts as tests/e2e/writers_test.roc, with the writers made by
# boink from `ctx.at(hits, busy, error, start: (busy, error), model, step)`.
# Each `next` lets the task make one write; `app.stats.calls` is the hole calls of the last
# update, the task's write: a `busy` write calls only the busy hole (not the hits hole), a
# group write of `busy+error` calls both in one refresh, a child's `hits` write calls the
# hits hole, the root writer `/` calls all seven holes. The click that starts the task writes
# nothing (its own set is empty), and the defer of `busy` writes `busy` when the task ends.
# The render law holds after every update, so no skipped hole is stale.
app [main!] {
	pf: platform "https://github.com/Karakatiza666/basic-cli/releases/download/0.32.0-boink.1/CbqrJzn3RpXkHWXfzy7ypHX1B9VMYdBNa38L7SnaxrME.tar.zst",
	playwright: "https://github.com/niclas-ahden/roc-playwright/releases/download/0.15.1/3tP6sNB4zffazkHJkdzQTxcme4m7x2Fk6fzL7zFKj4C6.tar.zst",
}

import pf.Sleep
import Browser

calls = "app.stats.calls"

main! = |_args| {
	{ browser, page } = Browser.open!("writers_tpl", "#go")?
	page.find("#go").click!()?
	expect_eq!(page, calls, "0", Start)?

	page.find("#next").click!()?
	wait_eq!(page, text("busy"), "yes", Busy, 40)?
	expect_eq!(page, calls, "1", BusyCalls)?
	expect_eq!(page, text("hits"), "", HitsUntouched)?

	page.find("#next").click!()?
	wait_eq!(page, "${text("busy")} + '|' + ${text("error")}", "start|none", Group, 40)?
	expect_eq!(page, calls, "2", GroupCalls)?

	page.find("#next").click!()?
	wait_eq!(page, text("hits"), "3 hits", Child, 40)?
	expect_eq!(page, calls, "1", ChildCalls)?

	page.find("#next").click!()?
	wait_eq!(page, text("other"), "root", Root, 40)?
	# All seven holes: the five of writers_test, `loaded` and the `{#if load > 0}`.
	expect_eq!(page, calls, "7", RootCalls)?

	page.find("#next").click!()?
	wait_eq!(page, text("busy"), "done", Defer, 40)?

	# A keyed `<boink:effect>` with one writer: its task's write calls the `loaded` hole only.
	page.find("#load").click!()?
	wait_eq!(page, text("loaded"), "loaded 1", Load, 40)?
	expect_eq!(page, calls, "1", LoadCalls)?
	page.find("#load").click!()?
	wait_eq!(page, text("loaded"), "loaded 2", Reload, 40)?
	expect_eq!(page, calls, "1", ReloadCalls)?

	law = Browser.law!(page)?
	if !law.starts_with("ok ") {
		Err(RenderLaw(law))
	}?
	browser.close!()?
	Ok({})
}

text = |id| "document.getElementById('${id}').textContent"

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
