# `{#await}` in a component (examples/comps_tpl, docs/BOINK_TASK_WRITES.md "AW6.3 result"), on
# the check host. Comps.boink uses the component Look.boink twice: use 1 at the root field `a`
# (`label="one"`), use 2 in each item of `rows` (`label={title}`). The task of each use reads
# the state field `q` and the prop `label`: its default key is both, and it binds them at its
# start. The `{:then}` part has an each over the state list `tags` and a nested await.
# `stat_all` 4 and 5 (check host) count the tasks awaits started and the settles that swapped
# a part in; `app.tasks()` the tasks that run. A `q` that starts with "slow" asks `/held/slow`,
# which the dev server answers only when this test calls `/held-release/slow`: no timer decides
# which step comes first, so a slow machine cannot change the counts.
# - Mount: 4 starts (use 1, the uses of rows 1 and 2, the nested await of use 1's part);
#   row 1 fails at once (`{:catch}`), row 2 is pending. Row 2's task shows row 2 (a start that
#   binds another env would bind row 1).
# - A write of `a.q` restarts use 1 only (its key), then its nested task.
# - A write of `title` restarts the uses in the items only (their prop), not use 1.
# - Row 2 settles: its part shows the items of its own `tags` (env index `d + scope.step`).
# - A drop in the part (mode 8 masked by the use's modes): the tag goes, no start.
# - A write of `a.n` starts nothing (the key is the same).
# - Dropping row 2 cancels its running task (1 cancel), and it settles nothing later.
# - The render law holds after every update.
app [main!] {
	pf: platform "https://github.com/Karakatiza666/basic-cli/releases/download/0.32.0-boink.1/CbqrJzn3RpXkHWXfzy7ypHX1B9VMYdBNa38L7SnaxrME.tar.zst",
	playwright: "https://github.com/niclas-ahden/roc-playwright/releases/download/0.15.1/3tP6sNB4zffazkHJkdzQTxcme4m7x2Fk6fzL7zFKj4C6.tar.zst",
}

import Browser

main! = |_args| {
	{ browser, page } = Browser.open!("comps_tpl", "#rows")?

	# Mount: use 1 settles and starts its nested task, which settles; row 1 (empty `q`) settles
	# its `{:catch}` part; row 2 waits for its release.
	Browser.wait_eq!(page, text_of("#use1 .got2"), "one a/2: \"after 300\"", Mount, 40)?
	expect_eq!(page, "${text_of("#use1 .got")} + '|' + ${text_of("#use1 .tag")} + '|' + ${text_of("#row-1 .err")} + '|' + ${text_of("#row-2 .wait")}", "one a: \"after 300\"|x|Missing(\"T\")|wait slow", MountTexts)?
	Browser.wait_eq!(page, held("count"), "1/1", MountHeld, 40)?
	expect_eq!(page, counts, "4|3|1", MountCounts)?
	law!(page, LawMount)?

	# A write of `a.q`: use 1 starts again (its key), the uses in the items do not.
	page.find("#edit-a").click!()?
	expect_eq!(page, "${counts} + '|' + ${text_of("#use1 .wait")} + '|' + ${text_of("#row-2 .wait")}", "5|3|2|wait ax|wait slow", EditA)?
	law!(page, LawEditA)?
	Browser.wait_eq!(page, text_of("#use1 .got2"), "one ax/2: \"after 300\"", EditASettled, 40)?
	expect_eq!(page, "${counts} + '|' + ${text_of("#use1 .got")}", "6|5|1|one ax: \"after 300\"", EditACounts)?
	law!(page, LawEditASettled)?

	# A write of `title`: the uses in the items start again (their prop), use 1 keeps its parts.
	page.find("#title").click!()?
	Browser.wait_eq!(page, text_of("#row-1 .err"), "Missing(\"T!\")", Title, 40)?
	# The old request of row 2 is aborted (2 seen); the new one waits.
	Browser.wait_eq!(page, held("count"), "1/2", TitleHeld, 40)?
	expect_eq!(page, "${counts} + '|' + ${text_of("#row-2 .wait")} + '|' + ${text_of("#use1 .got2")}", "8|6|1|wait slow|one ax/2: \"after 300\"", TitleCounts)?
	law!(page, LawTitle)?

	# Row 2 settles with the new title; its part shows its own tags and starts its nested task.
	expect_eq!(page, held("release"), "1", Release)?
	Browser.wait_eq!(page, text_of("#row-2 .got"), "T! slow: \"held slow\"", Use2Settled, 40)?
	Browser.wait_eq!(page, held("count"), "1/3", Use2Nested, 40)?
	expect_eq!(page, "${counts} + '|' + ${all_text("#row-2 .tag")}", "9|7|1|y,z", Use2Counts)?
	law!(page, LawUse2)?

	# A drop in the part: its mode (8, a drop self) is masked by the use's modes (1 in an item),
	# so the host refreshes, not one row. Since AW14 the handler writes the relative `tags`,
	# which the engine joins to the use's write base in the settled part (`/rows[].c.tags`), so
	# only that use's holes are called. Since LC1b a settled part under a write base is
	# bounded, so use 1's part holes and keys read its use, not the whole model. Since AW14b
	# step 3 a component's holes read the paths of its state under the base, and its part
	# value holes are in `/@part`: 4 hole calls and 1 keys call (24 and 4 before AW14, 12 and 2
	# before LC1b, 7 and 1 before AW14b step 3). The tag goes; no start.
	page.find("#row-2 em.tag:first-of-type").click!()?
	expect_eq!(page, "${counts} + '|' + ${all_text("#row-2 .tag")} + '|' + app.stats.calls + '|' + app.stats.keys", "9|7|1|z|4|1", DropTag)?
	law!(page, LawDropTag)?

	# A write of `a.n`: the key of use 1 is the same, no start; its part shows the new `n`.
	page.find("#bump-a").click!()?
	expect_eq!(page, "${counts} + '|' + ${text_of("#use1 .n")}", "9|7|1|1", BumpA)?
	law!(page, LawBumpA)?

	# Drop row 2 while its nested task runs: 1 cancel, and no settle later.
	page.find("#drop-2").click!()?
	expect_eq!(page, "${counts} + '|' + ${rows}", "9|7|0|row-1", Dropped)?
	law!(page, LawDropped)?
	# The cancel aborts the request of the nested task, so no answer is left for it: the release
	# answers none, and nothing settles.
	Browser.wait_eq!(page, held("count"), "0/3", DroppedHeld, 40)?
	expect_eq!(page, held("release"), "0", NoStaleRelease)?
	expect_eq!(page, counts, "9|7|0", NoStaleSettle)?
	law!(page, LawNoStale)?
	browser.close!()?
	Ok({})
}

rows = "Array.from(document.querySelectorAll('#rows > li')).map((e) => e.id).join(',')"

text_of = |sel| "(document.querySelector('${sel}') || {}).textContent"

all_text = |sel| "Array.from(document.querySelectorAll('${sel}')).map((e) => e.textContent).join(',')"

# `/held-count/slow` or `/held-release/slow` of the dev server: `<waiting>/<seen>`, or answers
# all that wait and says how many it answered. A synchronous request, so the page is not changed.
held = |verb| "((v) => { const x = new XMLHttpRequest(); x.open('GET', '/held-' + v + '/slow', false); x.send(); return x.responseText; })('${verb}')"

# `stat_all` 4 and 5 (check host): the tasks awaits started, the settles; then the running tasks.
counts = "app.exports.stat_all(4) + '|' + app.exports.stat_all(5) + '|' + app.tasks()"

law! = |page, label| {
	got = Browser.law!(page)?
	if got.starts_with("ok ") Ok({}) else Err(RenderLaw(label, got))
}

expect_eq! = |page, js, want, label| {
	got = Browser.eval!(page, js)?
	if got == want Ok({}) else Err(Mismatch(label, got))
}
