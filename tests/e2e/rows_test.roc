# `{#await}` in an `{#each}` item whose task reads the item (examples/rows,
# docs/BOINK_TASK_WRITES.md "AW6.2 result" and "AW9.2 result"), on the check host. Each row's
# task binds the row at its start (the host's call gives the model and the item's env), and
# its default key is the item path the task reads (`row.q`). The `{:then}` part of each row
# has a nested await whose task reads the row too (`"${row.q}/2"`): the platform lowers the
# part, and the nested start binds the row from the call of the part's block. `stat_all` 4
# to 6 (check host) count the tasks awaits started, the settles that swapped a part in, and
# the hole calls of the last settle; `app.tasks()` the tasks that run. Rows 2 and 4 are
# "slow" (2 s), and so are their nested tasks ("slow/2").
# - At the mount: 4 starts; rows 1 and 3 settle and start their nested tasks (2 more),
#   which settle. Rows 2 and 4 are pending.
# - Drop row 2 while its task runs: its pending block goes, so its task is canceled.
# - Row 4 settles and starts its nested task; drop row 4 while that one runs: the nested
#   task is canceled too. Neither settles later (the check host reports a settle of a
#   block that is gone).
# - Swap the rows: the items move, their keys stay, no task starts again.
# - A write of a row field the task does not read (`n`): no new task. No part hole reads
#   `n`, so none is called (AW12: a part hole is in the scope of what it reads); a write
#   of `t`, which only a part hole reads, calls that hole.
# - A write of a row field the tasks read (`q` of row 3): only that row starts again, its
#   own task, then the nested task of its new part.
# - Each row and each nested await shows the result of its own row (a task bound with
#   another env shows another).
# - Bind at start (Q2): a write between an await's start and its task's first step does not
#   reach the task (the probe await of `#late`, whose `key=` reads no field).
# - EL1: a task that an item of a computed list starts refreshes the other items too.
# - The render law holds after every update.
app [main!] {
	pf: platform "https://github.com/niclas-ahden/basic-cli/releases/download/0.33.0/Fq5bDZLSFweKhmVmrg3pQQykCJmvqZsmijkN9fLwARv2.tar.zst",
	playwright: "https://github.com/niclas-ahden/roc-playwright/releases/download/0.15.1/3tP6sNB4zffazkHJkdzQTxcme4m7x2Fk6fzL7zFKj4C6.tar.zst",
}

import pf.Sleep
import Browser

main! = |_args| {
	{ browser, page } = Browser.open!("rows", "#rows")?

	# At the mount: 4 starts; rows 1 and 3 settle and start their nested tasks, which settle.
	Browser.wait_eq!(page, "${text_of("got2-1")} + '|' + ${text_of("got2-3")}", "a/2: \"after 300\"|c/2: \"after 300\"", Mount, 40)?
	expect_eq!(page, "${text_of("got-1")} + '|' + ${text_of("got-3")}", "a: \"after 300\"|c: \"after 300\"", MountOuter)?
	expect_eq!(page, "${awaits("0")} + '|' + ${awaits("1")} + '|' + app.tasks() + '|' + ${text_of("wait-2")} + '|' + ${text_of("wait-4")}", "6|4|2|wait 2|wait 4", MountCounts)?
	law!(page, LawMount)?

	# Drop row 2 while its task runs: the task is canceled.
	page.find("#drop-2").click!()?
	expect_eq!(page, "${rows} + '|' + app.tasks()", "row-1,row-3,row-4|1", Dropped)?
	# A drop self (W4): one keys call, one hole call.
	expect_eq!(page, "app.stats.calls + '|' + app.stats.keys", "1|1", DropCalls)?
	law!(page, LawDropped)?

	# Row 4 settles: its part starts the nested task, bound to row 4 ("slow/2", 2 s).
	Browser.wait_eq!(page, text_of("got-4"), "slow: \"after 2000\"", Settled4, 40)?
	expect_eq!(page, "${awaits("0")} + '|' + ${awaits("1")} + '|' + app.tasks() + '|' + ${text_of("wait2-4")}", "7|5|1|wait 4/2", NestedStart)?
	law!(page, LawNested)?

	# Drop row 4 while its nested task runs: the nested task is canceled.
	page.find("#drop-4").click!()?
	expect_eq!(page, "${rows} + '|' + app.tasks()", "row-1,row-3|0", DroppedNested)?
	law!(page, LawDroppedNested)?
	Sleep.millis!(2500)?
	expect_eq!(page, "${awaits("0")} + '|' + ${awaits("1")} + '|' + app.tasks()", "7|5|0", NoStaleSettle)?
	law!(page, LawNoStale)?

	# Swap: the rows move, their keys stay: no start, the settled parts stay.
	page.find("#swap").click!()?
	expect_eq!(page, "${rows} + '|' + ${awaits("0")} + '|' + ${text_of("got-1")} + '|' + ${text_of("got2-3")}", "row-3,row-1|7|a: \"after 300\"|c/2: \"after 300\"", Swapped)?
	# The swap is an edit (W5): the host moves the two rows, with no hole call and no keys call.
	expect_eq!(page, "app.stats.calls + '|' + app.stats.keys", "0|0", SwapCalls)?
	law!(page, LawSwap)?

	# A field the task does not read: no start.
	page.find("#bump-1").click!()?
	expect_eq!(page, "${awaits("0")} + '|' + ${text_of("bump-1")}", "7|bump 1", Bump)?
	# AW12: no hole of row 1's parts reads `n`, so none is called. AW13: an item hole reads
	# its bound paths alone, so the 1 call is the label `bump {row.n}` (`rows.n`). Its 5 `id`
	# holes (`rows.id`) and the key hole (`rows.q`) are not called. Before AW13 they read the
	# list too (`rows rows.id`; the write mask of `rows[].n` has the list bit, AW9.4): 7 calls.
	# Before AW12 the part holes were in the list's scope (`/rows`) too: 13 calls.
	expect_eq!(page, "app.stats.calls + '|' + app.stats.keys", "1|0", BumpCalls)?
	law!(page, LawBump)?

	# A field that only a part hole reads (`t`): that hole is called (`/rows.t`) and shows
	# the new value; the other part holes are not. 1 call: `{row.t}` (before AW13, 8: the 7
	# above and `{row.t}`).
	page.find("#tick-1").click!()?
	expect_eq!(page, "${awaits("0")} + '|' + ${text_of("t-1")} + '|' + ${text_of("t-3")}", "7|1|0", Tick)?
	expect_eq!(page, "app.stats.calls + '|' + app.stats.keys", "1|0", TickCalls)?
	law!(page, LawTick)?

	# A field the tasks read, in row 3 only: row 3 starts again, row 1 keeps its parts.
	page.find("#edit-3").click!()?
	expect_eq!(page, "${awaits("0")} + '|' + ${text_of("wait-3")} + '|' + ${text_of("got-1")} + '|' + ${text_of("got2-1")} + '|' + app.tasks()", "8|wait 3|a: \"after 300\"|a/2: \"after 300\"|1", Edit)?
	law!(page, LawEdit)?
	# Then its new part starts the nested task, bound to the new `q`.
	Browser.wait_eq!(page, text_of("got2-3"), "cx/2: \"after 300\"", Resettled, 40)?
	expect_eq!(page, "${text_of("got-3")} + '|' + ${awaits("0")} + '|' + ${awaits("1")} + '|' + app.tasks() + '|' + ${rows}", "cx: \"after 300\"|9|7|0|row-3,row-1", EditCounts)?
	law!(page, LawResettled)?

	# PF4: reporting maps and a filter (docs/TEMPLATES_DESIGN.md 4.5). Rows 3 and 1 (n 0 and 1).
	# E2: `rows = rows.map(|r| { ..r, n: r.n + 1 })` changes `n` in every row. The report is
	# `patch` with the mask of `n`: only the `bump` holes of the two rows run (2 calls, no keys
	# call), and no await starts again (the awaits read `q`).
	page.find("#mapn").click!()?
	expect_eq!(page, "${text_of("bump-1")} + '|' + ${text_of("bump-3")} + '|' + ${awaits("0")}", "bump 2|bump 1|9", MapN)?
	expect_eq!(page, "app.stats.calls + '|' + app.stats.keys", "2|0", MapNCalls)?
	law!(page, LawMapN)?
	# E3: `q` is in the compare (the await keys read it): every row's await starts again, the
	# rows show their waits and then the new results. 2 starts, no keys call.
	page.find("#mapq").click!()?
	expect_eq!(page, "${awaits("0")} + '|' + ${text_of("wait-1")} + '|' + ${text_of("wait-3")} + '|' + app.stats.keys", "11|wait 1|wait 3|0", MapQ)?
	law!(page, LawMapQ)?
	Browser.wait_eq!(page, "${text_of("got2-1")} + '|' + ${text_of("got2-3")}", "ax/2: \"after 300\"|cxx/2: \"after 300\"", MapQSettled, 40)?
	# E5: `rows.keep_if(|r| r.n < 2)` removes row 1 (n 2) and keeps row 3 (n 1): the kept row keeps
	# its node (a marker survives) and its parts, and no keys call runs.
	_ = Browser.eval!(page, "window.row3 = document.getElementById('row-3')")?
	page.find("#keepn").click!()?
	expect_eq!(page, "${rows} + '|' + (document.getElementById('row-3') === window.row3) + '|' + app.stats.keys + '|' + app.tasks()", "row-3|true|0|0", Keep)?
	law!(page, LawKeep)?
	# E4: a change of the key field (`id`): the keys call runs (a full refresh of the list) and
	# the page follows the new keys.
	page.find("#mapid").click!()?
	expect_eq!(page, "${rows} + '|' + app.stats.keys", "row-13|1", MapId)?
	law!(page, LawMapId)?

	# Bind at start (Q2): the click shows the probe await, whose start binds `tag` (""), and in
	# the same handler starts a task that writes `tag` before the await's task takes its first
	# step. The await shows the value of its start; a task that read the model at its first
	# step would show "late".
	page.find("#late").click!()?
	Browser.wait_eq!(page, text_of("tag-got"), "tag []", Probe, 40)?
	expect_eq!(page, text_of("tag-now"), "late", ProbeWrite)?
	law!(page, LawProbe)?

	# The task of an item of a computed list: the item that was picked before refreshes too.
	page.find("#tabs button:nth-child(1)").click!()?
	Browser.wait_eq!(page, text_of("tabs"), "0*12", Pick, 40)?
	page.find("#tabs button:nth-child(2)").click!()?
	Browser.wait_eq!(page, text_of("tabs"), "01*2", PickOther, 40)?
	law!(page, LawPick)?
	browser.close!()?
	Ok({})
}

rows = "Array.from(document.querySelectorAll('#rows > li')).map((e) => e.id).join(',')"

text_of = |id| "(document.getElementById('${id}') || {}).textContent"

# `stat_all` 4 to 6 (check host): the tasks awaits started, the settles, the hole calls
# of the last settle.
awaits = |k| "app.exports.stat_all(4 + ${k})"

law! = |page, label| {
	got = Browser.law!(page)?
	if (got.starts_with("ok ")) Ok({}) else Err(RenderLaw(label, got))
}

expect_eq! = |page, js, want, label| {
	got = Browser.eval!(page, js)?
	if (got == want) Ok({}) else Err(Mismatch(label, got))
}
