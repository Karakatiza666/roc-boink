# The reads of examples/tasks/app.roc that no spec step has yet (until RT1i): the host's waiting
# tasks and saved stack bytes (`app.waiting()`, `app.saved()`), the late replies it dropped
# (`app.dropped()`), the stack canary (`stack_canary_ok`) and `now!` against the real time.
# The rest of the old test (the frames of each task, the rows, the overflow, the waits of
# Await) is examples/tasks/specs/tasks.scm; the DOM waits here only order the reads.
app [main!] {
	pf: platform "https://github.com/Karakatiza666/basic-cli/releases/download/0.32.0-boink.1/CbqrJzn3RpXkHWXfzy7ypHX1B9VMYdBNa38L7SnaxrME.tar.zst",
	playwright: "https://github.com/niclas-ahden/roc-playwright/releases/download/0.15.1/3tP6sNB4zffazkHJkdzQTxcme4m7x2Fk6fzL7zFKj4C6.tar.zst",
}

import pf.Sleep
import Browser

text_js = |id| "document.getElementById('${id}').textContent"

# JS (an expression, "watching") that sets `window.aAtB` once, when B's text first reads its
# result: A's text and the number of waiting tasks, as AStillWaits wants them.
watch_b = "(window.aAtB = '', new MutationObserver(() => { if (window.aAtB === '' && ${text_js("b")} === 'b: 201/201 at 0') window.aAtB = ${text_js("a")} + ' ' + app.waiting() }).observe(document.body, { childList: true, characterData: true, subtree: true }), 'watching')"

main! = |_args| {
	{ browser, page } = Browser.open!("tasks", "#deep-a")?
	expect_eq!(page, "typeof WebAssembly.Suspending", "function", Jspi)?

	# Two tasks wait at the same time: A sleeps (700 ms), B waits for a request (300 ms).
	# B ends 400 ms before A, which a poll under load can miss (a: 301/301 read after both
	# ended), so a mutation observer notes A and the waiting tasks at the moment B's text
	# changes to its result, and AStillWaits reads that note.
	expect_eq!(page, watch_b, "watching", Watch)?
	page.find("#deep-a").click!()?
	page.find("#deep-b").click!()?
	expect_eq!(page, "app.waiting() + ' ' + (app.saved() > 50000)", "2 true", BothWait)?
	wait_eq!(page, text_js("b"), "b: 201/201 at 0", B, 40)?
	expect_eq!(page, "window.aAtB", "a:  1", AStillWaits)?
	wait_eq!(page, text_js("a"), "a: 301/301 at 0", A, 40)?
	expect_eq!(page, "app.waiting() + ' ' + app.saved()", "0 0", NoneWait)?

	# 40 tasks wait at once; none waits once they ended.
	page.find("#many").click!()?
	expect_eq!(page, "app.waiting()", "40", ManyWait)?
	wait_eq!(page, text_js("many-done"), "many: 40 done, 0 bad", Many, 40)?
	expect_eq!(page, "app.waiting() + ' ' + app.saved() + ' ' + app.tasks()", "0 0 0", ManyNoneWait)?

	# The row of a waiting task goes: its late reply is dropped.
	dropped = Browser.eval!(page, "app.dropped()")?
	page.find("li:nth-child(3) .slow").click!()?
	page.find("#drop-r2").click!()?
	wait_eq!(page, "app.tasks()", "0", RowTaskDone, 20)?
	expect_eq!(page, "app.dropped() - ${dropped}", "1", RowDropped)?

	# A stack overflow in a task: the canary check traps and the host gives the stack back.
	page.find("#boom").click!()?
	wait_eq!(page, "app.taskErrors.join()", "RuntimeError: unreachable", Overflow, 40)?
	expect_eq!(page, "app.exports.stack_canary_ok()", "1", Canary)?

	# `now!` is the real time.
	page.find("#now").click!()?
	wait_eq!(page, "Math.abs(Date.now() - Number(${text_js("now-out")}.slice(5))) < 10000", "true", Now, 40)?
	wait_eq!(page, "app.tasks() + ' ' + app.waiting() + ' ' + app.saved()", "0 0 0", AllDone, 20)?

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
