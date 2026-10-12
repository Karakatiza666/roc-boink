# Concurrent direct-style tasks and the waits of Await on
# shpadoinkle/examples/tasks.roc (docs 5.3). Many tasks wait at the same time.
# Each one recursed before its waits and checks its frames after them, so a
# wrong stack copy gives a count below the depth.
app [main!] {
	pf: platform "https://github.com/niclas-ahden/basic-cli/releases/download/0.29.0/GrSTLEKd6yw8orQ5ByQQVY3Htg59vZYaoHBvQELueiMB.tar.zst",
	playwright: "https://github.com/niclas-ahden/roc-playwright/releases/download/0.11.1/GJz6pEptEAmK2FqGnzJQUhF9cymdiV3vwETDdCDevAZ1.tar.zst",
}

import pf.Sleep
import Browser

rows_js = "[...document.querySelectorAll('li')].map((l) => l.firstChild.data).join(' | ')"

text_js = |id| "document.getElementById('${id}').textContent"

# 79 bytes, as in upload_test. The hex is the sha256sum of the same content.
content = "Joy streams these bytes straight from the browser. The wasm never copies them.\n"

main! = |_args| {
	{ browser, page } = Browser.open!("tasks", "#deep-a")?
	expect_eq!(page, "typeof WebAssembly.Suspending", "function", Jspi)?

	# Two tasks wait at the same time: A sleeps (700 ms), B waits for a request (300 ms).
	page.find("#deep-a").click!()?
	page.find("#deep-b").click!()?
	expect_eq!(page, "app.waiting() + ' ' + (app.saved() > 50000)", "2 true", BothWait)?
	# Other events run while they wait.
	page.find("#inc").click!()?
	page.find("#inc").click!()?
	expect_eq!(page, text_js("inc"), "count 2", CountWhileWaiting)?
	# B ends first. Each frame of its 201 levels is intact, and A still waits.
	wait_eq!(page, text_js("b"), "b: 201/201 at 2", B, 40)?
	expect_eq!(page, "${text_js("a")} + ' ' + app.waiting()", "a:  1", AStillWaits)?
	page.find("#inc").click!()?
	wait_eq!(page, text_js("a"), "a: 301/301 at 3", A, 40)?
	expect_eq!(page, "app.waiting() + ' ' + app.saved()", "0 0", NoneWait)?

	# Stress: 40 tasks with other depths and times, with events while they wait.
	page.find("#many").click!()?
	expect_eq!(page, "app.waiting()", "40", ManyWait)?
	page.find("#inc").click!()?
	wait_eq!(page, text_js("many-done"), "many: 40 done, 0 bad", Many, 40)?
	expect_eq!(page, "app.waiting() + ' ' + app.saved() + ' ' + app.tasks()", "0 0 0", ManyNoneWait)?

	# Tasks in rows: the rows move while they wait, and the row of one task goes.
	dropped = Browser.eval!(page, "app.dropped()")?
	page.find("li:nth-child(1) .slow").click!()?
	page.find("li:nth-child(2) .fast").click!()?
	page.find("li:nth-child(3) .slow").click!()?
	page.find("#reverse").click!()?
	page.find("#drop-r2").click!()?
	expect_eq!(page, rows_js, "r3 | r1 | r0", Moved)?
	wait_eq!(page, rows_js, "r3 | r1 300 41/41 | r0 900 41/41", RowWrites, 40)?
	wait_eq!(page, "app.tasks()", "0", RowTasksDone, 20)?
	expect_eq!(page, "app.dropped() - ${dropped}", "1", RowDropped)?

	# Stack overflow in a task, while task A waits: the canary check traps, the
	# host gives the stack back, and A ends with intact frames.
	page.find("#deep-a").click!()?
	page.find("#boom").click!()?
	wait_eq!(page, "app.taskErrors.join()", "RuntimeError: unreachable", Overflow, 40)?
	expect_eq!(page, "app.exports.stack_canary_ok()", "1", Canary)?
	page.find("#inc").click!()?
	expect_eq!(page, text_js("inc"), "count 5", AliveAfterOverflow)?
	wait_eq!(page, text_js("a"), "a: 301/301 at 5", AAfterOverflow, 40)?
	expect_eq!(page, "${text_js("boom-out")} + ' ' + app.tasks() + ' ' + app.waiting()", "boom:  0 0", NoBoomWrite)?

	# The waits of Await.
	page.find("#digest").click!()?
	wait_eq!(page, text_js("digest-out"), "digest: ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad", Digest, 40)?
	page.set_input_files!("#file", Buffers([{ name: "notes.txt", mime_type: "text/plain", buffer: Str.to_utf8(content) }]))?
	page.find("#hash-file").click!()?
	wait_eq!(page, text_js("file-hash"), "file: 8c42a10b9677385bcd3ac511337917a9e2055f38cb54610727c38c5e90879995", DigestFile, 40)?
	page.find("#now").click!()?
	wait_eq!(page, "Math.abs(Date.now() - Number(${text_js("now-out")}.slice(5))) < 10000", "true", Now, 40)?
	page.find("#url").click!()?
	wait_eq!(page, text_js("url-out"), "url: /tasks/", Url, 40)?
	_ = Browser.eval!(page, "app.onPortCall('double', async (v) => { await new Promise((d) => setTimeout(d, 100)); return String(2 * Number(v)); })")?
	page.find("#port").click!()?
	wait_eq!(page, text_js("port-out"), "port: 42 no reply", PortCall, 40)?
	wait_eq!(page, "app.tasks() + ' ' + app.waiting() + ' ' + app.saved()", "0 0 0", AllDone, 20)?

	law = Browser.law!(page)?
	if law != "ok 72" {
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
		Sleep.millis!(100)
		wait_eq!(page, js, want, label, tries - 1)
	}
}
