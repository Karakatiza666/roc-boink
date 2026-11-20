# Structured concurrency on the web (examples/structured.roc; docs/gpu/DESIGN.md
# 4.4, phase 18 part 2): `Task.all!`, `race!`, `timeout!`, `spawn!`/`await!`,
# `scope!` over JSPI tasks; cancellation propagates to children (a closed panel,
# a newer `latest!`, a race loser, a timeout, a failed sibling) and their late
# writes never land; a crash cancels the tree (R14) and is reported with its path
# (R12); calls that do not wait do not suspend (R1); `yield!` has a turn budget
# (R13); a canceled task that keeps waiting is abandoned (R15).
app [main!] {
	pf: platform "https://github.com/niclas-ahden/basic-cli/releases/download/0.32.0/3MnQnCrtfe6XS5qx58MnAGU6iWk8i1N24MYfoejcWeax.tar.zst",
	playwright: "https://github.com/niclas-ahden/roc-playwright/releases/download/0.15.1/3tP6sNB4zffazkHJkdzQTxcme4m7x2Fk6fzL7zFKj4C6.tar.zst",
}

import pf.Sleep
import Browser

text_js = |id| "document.getElementById('${id}').textContent"

main! = |_args| {
	{ browser, page } = Browser.open!("structured", "#all")?
	expect_eq!(page, "typeof WebAssembly.Suspending", "function", Jspi)?

	# A supervisor task node runs two ticking children; its narrower scope ended
	# its own child after 250 ms (that child's defer applied then).
	wait_eq!(page, "Number(${text_js("ticks")}.split(' ')[0]) >= 4", "true", Ticking, 40)?
	expect_eq!(page, text_js("stopped"), "c", ScopeEndedChild)?
	ticks_c = Browser.eval!(page, "${text_js("ticks")}.split(' ')[2]")?
	expect_eq!(page, "Number('${ticks_c}') <= 3", "true", ScopeChildStopped)?

	# all!: three requests at once; parts as they arrive, results in order.
	page.find("#all").click!()?
	wait_eq!(page, text_js("total"), "\"after 300\",\"after 100\",\"after 200\" together", AllInOrder, 40)?
	expect_eq!(page, text_js("parts"), "\"after 100\",\"after 200\",\"after 300\"", PartsAsTheyArrive)?

	# all! with a failing child: the error is the result, the sibling is canceled.
	page.find("#all-fails").click!()?
	wait_eq!(page, text_js("failed"), "boom", AllFails, 40)?

	# race!: the faster wins, the slower is canceled.
	page.find("#race").click!()?
	wait_eq!(page, text_js("raced"), "fast", RaceWinner, 40)?

	# timeout!: the slow body times out (and is canceled), the quick one is in time.
	page.find("#timeout").click!()?
	wait_eq!(page, text_js("timed"), "timed out|in time", Timeouts, 40)?

	# spawn!/await!: a grandchild's result comes back up; awaiting twice works.
	page.find("#nested").click!()?
	wait_eq!(page, text_js("nested-out"), "nested 3 3", Nested, 40)?

	# Closing the panel cancels the supervisor and its children: their defers
	# apply and their ticks stop.
	page.find("#toggle").click!()?
	wait_eq!(page, "${text_js("stopped")}.split(',').sort().join(',')", "a,b,c", ChildrenCanceled, 20)?
	ticks = Browser.eval!(page, text_js("ticks"))?

	# latest!: the second click cancels the first task and its child.
	page.find("#keyed").click!()?
	Sleep.millis!(100)?
	page.find("#keyed").click!()?
	wait_eq!(page, text_js("keyed-out"), "child 2", LatestChild, 40)?

	# Nothing canceled ever wrote: the race loser, the timed-out body, the failed
	# sibling, the first keyed child, the panel's tickers.
	Sleep.millis!(900)?
	expect_eq!(page, "${text_js("late")} + '|' + ${text_js("ticks")} + '|' + ${text_js("keyed-out")}", "|${ticks}|child 2", NoLateWrites)?

	# A crash in a child cancels its tree from the root: the parent's defer
	# applies at once (it does not wait out its 2 s sleep); the path is reported.
	page.find("#crash").click!()?
	wait_eq!(page, text_js("crashed"), "parent ended", CrashCancelsTree, 20)?
	expect_eq!(page, "app.taskFailures.join('|')", "task > spawn: child crashed", CrashPath)?

	# R1: fifty children read, print and ask the clock, then write: no lost update.
	page.find("#count").click!()?
	wait_eq!(page, text_js("count-out"), "50", NoLostUpdate, 40)?

	# R13: 2000 yields in far less than 2000 turns.
	page.find("#yield").click!()?
	wait_eq!(page, text_js("yields"), "fast", YieldBudget, 40)?

	# R15: a task that ignores `Canceled` and keeps waiting is abandoned.
	page.find("#stubborn").click!()?
	Sleep.millis!(100)?
	page.find("#stubborn").click!()?
	wait_eq!(page, "app.taskFailures.some((f) => f === 'stubborn: abandoned') + ''", "true", Abandoned, 40)?

	# R9: a task in a removed item reads its row as it was (no crash); the
	# task in the kept item writes it.
	failures = Browser.eval!(page, "app.taskFailures.length")?
	page.find("#rows li:nth-child(1) .watch").click!()?
	page.find("#rows li:nth-child(2) .watch").click!()?
	page.find("#rows li:nth-child(2) .remove").click!()?
	wait_eq!(page, "[...document.querySelectorAll('#rows li')].map((l) => l.firstChild.data).join(' ')", "r1:seen r1", KeptRowWrites, 40)?
	Sleep.millis!(200)?
	expect_eq!(page, "app.taskFailures.length", failures, StaleReadNoCrash)?

	wait_eq!(page, "app.tasks()", "0", NoTasks, 40)?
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
