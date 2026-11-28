# `{#await}` in an `{#each}` item whose task reads the item (examples/rows_tpl,
# docs/BOINK_TASK_WRITES.md "AW6.2 result"), on the check host. Each row's task binds the
# row at its start (the host's call gives the model and the item's env), and its default
# key is the item path the task reads (`row.q`). `stat_all` 4 to 6 (check host) count the
# tasks awaits started, the settles that swapped a part in, and the hole calls of the last
# settle; `app.tasks()` the tasks that run.
# - At the mount: 3 starts. Rows 1 and 3 settle; row 2 ("slow", 2 s) is pending.
# - Drop row 2: its pending block goes, so its task is canceled (1 cancel), and it never
#   settles (the check host reports a settle of a block that is gone).
# - Swap the rows: the items move, their keys stay, no task starts again.
# - A write of a row field the task does not read (`n`): no new task.
# - A write of a row field the task reads (`q` of row 3): only that row starts again.
# - Each row shows the result of its own row (a task bound with another env shows another).
# - The render law holds after every update.
app [main!] {
	pf: platform "https://github.com/niclas-ahden/basic-cli/releases/download/0.32.0/3MnQnCrtfe6XS5qx58MnAGU6iWk8i1N24MYfoejcWeax.tar.zst",
	playwright: "https://github.com/niclas-ahden/roc-playwright/releases/download/0.15.1/3tP6sNB4zffazkHJkdzQTxcme4m7x2Fk6fzL7zFKj4C6.tar.zst",
}

import pf.Sleep
import Browser

main! = |_args| {
	{ browser, page } = Browser.open!("rows_tpl", "#rows")?

	# At the mount: 3 starts; rows 1 and 3 settle, row 2 runs.
	wait_eq!(page, "${text_of("got-1")} + '|' + ${text_of("got-3")}", "a: \"after 300\"|c: \"after 300\"", Mount, 40)?
	expect_eq!(page, "${awaits("0")} + '|' + ${awaits("1")} + '|' + app.tasks() + '|' + ${text_of("wait-2")}", "3|2|1|wait slow", MountCounts)?
	law!(page, LawMount)?

	# Drop row 2 while its task runs: the task is canceled, and nothing settles later.
	page.find("#drop-2").click!()?
	expect_eq!(page, "${rows} + '|' + app.tasks()", "row-1,row-3|0", Dropped)?
	# A drop self (W4): one keys call, one hole call.
	expect_eq!(page, "app.stats.calls + '|' + app.stats.keys", "1|1", DropCalls)?
	law!(page, LawDropped)?
	Sleep.millis!(2500)?
	expect_eq!(page, "${awaits("0")} + '|' + ${awaits("1")} + '|' + app.tasks()", "3|2|0", NoStaleSettle)?
	law!(page, LawNoStale)?

	# Swap: the rows move, their keys stay: no start, the settled parts stay.
	page.find("#swap").click!()?
	expect_eq!(page, "${rows} + '|' + ${awaits("0")} + '|' + ${text_of("got-1")} + '|' + ${text_of("got-3")}", "row-3,row-1|3|a: \"after 300\"|c: \"after 300\"", Swapped)?
	# The swap is an edit (W5): the host moves the two rows, with no hole call and no keys call.
	expect_eq!(page, "app.stats.calls + '|' + app.stats.keys", "0|0", SwapCalls)?
	law!(page, LawSwap)?

	# A field the task does not read: no start.
	page.find("#bump-1").click!()?
	expect_eq!(page, "${awaits("0")} + '|' + ${text_of("bump-1")}", "3|bump 1", Bump)?
	law!(page, LawBump)?

	# A field the task reads, in row 3 only: row 3 starts again, row 1 keeps its part.
	page.find("#edit-3").click!()?
	expect_eq!(page, "${awaits("0")} + '|' + ${text_of("wait-3")} + '|' + ${text_of("got-1")} + '|' + app.tasks()", "4|wait cx|a: \"after 300\"|1", Edit)?
	law!(page, LawEdit)?
	wait_eq!(page, text_of("got-3"), "cx: \"after 300\"", Resettled, 40)?
	expect_eq!(page, "${awaits("0")} + '|' + ${awaits("1")} + '|' + app.tasks() + '|' + ${rows}", "4|3|0|row-3,row-1", EditCounts)?
	law!(page, LawResettled)?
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
