# `{#await}` in a template (examples/search_tpl, docs/BOINK_TASK_WRITES.md 4.1, step AW3),
# on the check host. The default key of the search is the model names its task reads
# (`query`, `retry`), so a new query or a retry starts a new task and cancels the old one.
# `stat_all` 4 to 6 (check host) count the tasks awaits started, the settles that swapped a
# part in, and the hole calls of the last settle; `app.stats.calls` is the hole calls of the
# last update.
# - At the mount: the search ("a") and the short form's await start; both settle.
# - Query "slow" (a task of 2 s), then "b" before it ends: the slow task is canceled, "b"
#   settles; the settle calls only the two holes of the `{:then}` part.
# - Query "fail": the `{:catch}` part shows the error; "Retry" writes `retry`, a new key, so
#   the search runs again and its `{:then}` part shows.
# - A write of `count` after a settle refreshes the settled part, and calls only the holes
#   that read `count` (AW5: labels in the part's view).
# - The short form's part shows its list with a read-only `{#each}` over the part value
#   (AW6.4): a write after the settle calls no keys hole and no item hole.
# - A write of `count` while the slow task waits: the law holds (the model has a refcounted
#   part, `note`; TC1).
# - A long query (a refcounted string, which the slow task binds at its start, D3) and a write
#   of `count` while that task waits: the law holds (the task holds its binding by design;
#   TC2).
# - The render law holds after every update.
app [main!] {
	pf: platform "https://github.com/Karakatiza666/basic-cli/releases/download/0.32.0-boink.1/CbqrJzn3RpXkHWXfzy7ypHX1B9VMYdBNa38L7SnaxrME.tar.zst",
	playwright: "https://github.com/niclas-ahden/roc-playwright/releases/download/0.15.1/3tP6sNB4zffazkHJkdzQTxcme4m7x2Fk6fzL7zFKj4C6.tar.zst",
}

import pf.Sleep
import Browser

calls = "app.stats.calls"

main! = |_args| {
	{ browser, page } = Browser.open!("search_tpl", "#q")?

	# At the mount: two starts, two settles.
	wait_eq!(page, "${text_of("hits")} + '|' + ${text_of("short-got")}", "a: \"after 300\" n=0|got\"after 100\"", Mount, 40)?
	expect_eq!(page, "${awaits("0")} + '|' + ${awaits("1")} + '|' + app.tasks()", "2|2|0", MountCounts)?
	law!(page, LawMount)?

	# A new key: pending again; then another key while the task runs: it is canceled.
	page.find("#q").fill!("slow")?
	wait_eq!(page, "${text_of("loading")} + '|' + app.tasks()", "Searching slow|1", Slow, 40)?
	law!(page, LawSlow)?
	page.find("#q").fill!("b")?
	expect_eq!(page, text_of("loading"), "Searching b", KeyB)?
	wait_eq!(page, text_of("hits"), "b: \"after 300\" n=0", SettledB, 40)?
	# 4 starts (a, short, slow, b), 3 settles (no settle of "slow"), the two holes of the part.
	expect_eq!(page, "${awaits("0")} + '|' + ${awaits("1")} + '|' + ${awaits("2")} + '|' + app.tasks()", "4|3|2|0", SettleB)?
	law!(page, LawB)?

	# A write after the settle refreshes the settled part.
	page.find("#inc").click!()?
	expect_eq!(page, "${text_of("hits")} + '|' + ${text_of("count")}", "b: \"after 300\" n=1|count 1", Count)?
	# 2 hole calls: `count`, and the `count` hole of the settled part. boink writes the
	# labels into a part's view (AW5): the part root has the scope `/@part`, and each text
	# hole its own scope, so `{hits}` and the short form's `{text}` read nothing a write of
	# `count` changes. The key holes read `query` and `retry`, or nothing: not called.
	# The short form's `{#each}` over its part value (AW6.4): its keys and its items read
	# nothing a write changes, so no keys call and no item hole call.
	expect_eq!(page, "${calls} + '|' + app.stats.keys", "2|0", CountCalls)?
	law!(page, LawCount)?

	# The catch part: a 404.
	page.find("#q").fill!("fail")?
	wait_eq!(page, text_of("why"), "The server answered 404", Catch, 40)?
	expect_eq!(page, "${awaits("0")} + '|' + ${awaits("1")} + '|' + ${awaits("2")}", "5|4|1", CatchCounts)?
	law!(page, LawCatch)?

	# Retry: `retry` is in the key, so the search runs again and settles its `{:then}` part.
	page.find("#retry").click!()?
	# 2 hole calls: the Retry handler in the part writes `retry` (its label in the part's
	# view, AW5): the key hole and the hole of the new pending part. The new key drops the
	# `{:catch}` part before its holes are called.
	expect_eq!(page, "${text_of("loading")} + '|' + ${calls}", "Searching fail|2", RetryPending)?
	wait_eq!(page, text_of("hits"), "fail: \"after 300\" n=1", Retried, 40)?
	expect_eq!(page, "${awaits("0")} + '|' + ${awaits("1")} + '|' + ${awaits("2")} + '|' + !document.getElementById('error')", "6|5|2|true", RetryCounts)?
	law!(page, LawRetry)?

	# The short form's await has a constant key: no new start in all of this.
	expect_eq!(page, text_of("short-got"), "got\"after 100\"", Short)?

	# A write while a task waits (TC1): the model has a refcounted part (`note`), and the
	# pending task holds no part of the model, so the law holds after the write.
	page.find("#q").fill!("slow")?
	wait_eq!(page, "${text_of("loading")} + '|' + app.tasks()", "Searching slow|1", SlowAgain, 40)?
	page.find("#inc").click!()?
	expect_eq!(page, "${text_of("loading")} + '|' + ${text_of("count")}", "Searching slow|count 2", WritePending)?
	law!(page, LawWritePending)?

	# A write while a task that binds a refcounted string waits (TC2): the query is too long
	# to be a small string, and the task holds it from its start by design (D3). The check
	# host passes over the parts an await's task bound; the law holds after the write.
	long = "slow, a query too long to be a small string"
	page.find("#q").fill!(long)?
	wait_eq!(page, "${text_of("loading")} + '|' + app.tasks()", "Searching ${long}|1", SlowLong, 40)?
	page.find("#inc").click!()?
	expect_eq!(page, "${text_of("loading")} + '|' + ${text_of("count")}", "Searching ${long}|count 3", WriteBound)?
	law!(page, LawWriteBound)?
	browser.close!()?
	Ok({})
}

text_of = |id| "(document.getElementById('${id}') || {}).textContent"

# `stat_all` 4 to 6 (check host): the tasks awaits started, the settles, the hole calls
# of the last settle.
awaits = |k| "app.exports.stat_all(4 + ${k})"

law! = |page, label| {
	got = Browser.law!(page)?
	if got.starts_with("ok ") Ok({}) else Err(RenderLaw(label, got))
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
