# Index holes on the check host (examples/index_tpl, IX1, docs/BOINK_WRITES.md 3.3). Each row
# shows its index (`{i}`) in the item (`b`) and in the `{:then}` part of an await (`em`); a
# second await's task reads the index (`at!(i, io)`, `u` when settled), so its default key
# holds `i`. A hole that reads only the index reads `rows#`, and the each has the index mark
# `# /rows#`: when rows shift (a drop self, an edit report, a plain write that reorders) the
# host calls the index holes of the rows that moved, and no other hole of theirs, and a
# moved row's `at!` task starts again (its key changed). Before IX1 a drop self or an edit
# left `{i}` stale, which the check host's debug check reports as a hole that changed.
# `app.stats` has the hole calls of the last update. A restarted task settles 300 ms after the
# click, and its update replaces them, so `click!` clicks and reads the page in one turn of
# its event loop, where no task can settle, and the checks read that snapshot (IX1f: under
# load a read after Playwright's click came after a settle); `stat_all(4)` the tasks awaits
# started. The render law holds after every step. IT3 adds the section `#iter`: `{#each}` over a
# `Dict`, a `Set` and a range (hole calls, row nodes kept, ranks after a remove).
app [main!] {
	pf: platform "https://github.com/Karakatiza666/basic-cli/releases/download/0.32.0-boink.1/CbqrJzn3RpXkHWXfzy7ypHX1B9VMYdBNa38L7SnaxrME.tar.zst",
	playwright: "https://github.com/niclas-ahden/roc-playwright/releases/download/0.15.1/3tP6sNB4zffazkHJkdzQTxcme4m7x2Fk6fzL7zFKj4C6.tar.zst",
}

import Browser

main! = |_args| {
	{ browser, page } = Browser.open!("index_tpl", "#rows")?

	# At the mount: 5 rows, 10 starts (2 awaits each); all settle.
	Browser.wait_eq!(page, texts("u"), "at 0,at 1,at 2,at 3,at 4", Mount, 40)?
	expect_eq!(page, "${rows} + '|' + ${texts("b")} + '|' + ${texts("em")} + '|' + ${starts}", "row-1,row-2,row-3,row-4,row-5|0,1,2,3,4|0,1,2,3,4|10", MountIndex)?
	law!(page, LawMount)?

	# Drop self of row 1 (at 0): the keys hole (the range), then for each of the 4 rows that
	# moved up their 3 holes that read the index: `{i}` in the item, `{i}` in the part and
	# the key of the `at!` await, whose task starts again (4 starts).
	_ = Browser.eval!(page, "(window.rt0 = [${total_calls}, ${total_keys}, ${total_ix}]).join(',')")?
	# RT1a: the reactivity counters of the click (one update) give the same calls and keys,
	# 4 index passes; the hole buckets add up to all the calls since the start.
	click!(page, "#drop-1", "[${stats}, ${drop_counters}, ${drop_buckets}, ${rows} + '|' + ${texts("b")} + '|' + ${texts("em")} + '|' + ${starts} + '|' + ${texts("s")}]")?
	expect_eq!(page, snap(0), "13|1", DropCalls)?
	expect_eq!(page, snap(1), "13|1|4|true", DropCounters)?
	expect_eq!(page, snap(2), "true", DropBuckets)?
	expect_eq!(page, snap(3), "row-2,row-3,row-4,row-5|0,1,2,3|0,1,2,3|14|wait,wait,wait,wait", Dropped)?
	law!(page, LawDropped)?
	# The restarted tasks show the new indexes.
	Browser.wait_eq!(page, texts("u"), "at 0,at 1,at 2,at 3", Restarted, 40)?
	law!(page, LawRestarted)?

	# Drop self of a middle row (row 3, at 1): rows 4 and 5 move up (1 + 2 * 3 calls).
	click!(page, "#drop-3", "[${stats}, ${rows} + '|' + ${texts("b")} + '|' + ${texts("em")} + '|' + ${starts}]")?
	expect_eq!(page, snap(0), "7|1", DropMidCalls)?
	expect_eq!(page, snap(1), "row-2,row-4,row-5|0,1,2|0,1,2|16", DroppedMid)?
	law!(page, LawDroppedMid)?
	Browser.wait_eq!(page, texts("u"), "at 0,at 1,at 2", RestartedMid, 40)?

	# An edit report (`rows = rows.swap(0, 2)`): no keys call; rows 2 and 5 moved: their 3
	# index holes each, and 2 starts. Row 4 stays at 1: its `at!` part stays.
	click!(page, "#swap", "[${stats}, ${rows} + '|' + ${texts("b")} + '|' + ${texts("em")} + '|' + ${starts} + '|' + ${texts("u")}]")?
	expect_eq!(page, snap(0), "6|0", SwapCalls)?
	expect_eq!(page, snap(1), "row-5,row-4,row-2|0,1,2|0,1,2|18|at 1", Swapped)?
	law!(page, LawSwap)?
	Browser.wait_eq!(page, texts("u"), "at 0,at 1,at 2", RestartedSwap, 40)?

	# An edit report that mounts (`rows.prepend`): the keys of the new range and the new row's
	# 5 holes (2 `id`, `{i}`, the 2 await keys), and the 3 rows that moved down: 3 * 3.
	click!(page, "#prepend", "[${stats}, ${rows} + '|' + ${texts("b")} + '|' + ${starts}]")?
	expect_eq!(page, snap(0), "15|1", PrependCalls)?
	expect_eq!(page, snap(1), "row-6,row-5,row-4,row-2|0,1,2,3|23", Prepended)?
	law!(page, LawPrepend)?
	Browser.wait_eq!(page, "${texts("em")} + '|' + ${texts("u")}", "0,1,2,3|at 0,at 1,at 2,at 3", RestartedPrepend, 40)?

	# A plain write that reorders (`flip`, no edit report): the keys hole and the 3 holes of
	# each row in the list's scope (2 `id`, the `look!` key), 1 + 4 * 3; then the full keyed
	# placement marks the 2 rows that moved (the first and the last): 2 * 3. The keys call
	# reads the 4 keys.
	click!(page, "#flip", "[${stats}, ${rows} + '|' + ${texts("b")} + '|' + ${texts("em")} + '|' + ${starts}]")?
	expect_eq!(page, snap(0), "19|4", FlipCalls)?
	expect_eq!(page, snap(1), "row-2,row-5,row-4,row-6|0,1,2,3|0,1,2,3|25", Flipped)?
	law!(page, LawFlip)?
	Browser.wait_eq!(page, texts("u"), "at 0,at 1,at 2,at 3", RestartedFlip, 40)?

	# ED1: two edit reports in one handler (an append, then a prepend). The prepend shifts
	# the appended row, so the list reconciles in full: one keys call for the 6 rows (before
	# ED1 the appended row mounted with the key and holes of the final list at 4, a second
	# `row-6`).
	page.find("#twice").click!()?
	expect_eq!(page, "${rows} + '|' + ${texts("b")}", "row-8,row-2,row-5,row-4,row-6,row-7|0,1,2,3,4,5", Twice)?
	law!(page, LawTwice)?
	Browser.wait_eq!(page, texts("u"), "at 0,at 1,at 2,at 3,at 4,at 5", RestartedTwice, 40)?
	law!(page, LawEnd)?

	# IT3: `{#each}` over a `Dict`, a `Set` and a range (section `#iter`). Its holes read `users`,
	# `tags`, `stars`, `picked` and `clicks` and none of the fields above, so the steps above
	# called none of them. Dict items are read-only: every write is to the container.
	expect_eq!(page, "${users} + '|' + ${tags} + '|' + ${stars_now} + '|' + ${shown_pick}", "u-1:1:ann:31,u-2:2:bo:25,u-3:3:cy:40|a,b|0,1|0", UsersMount)?
	law!(page, LawUsersMount)?

	# E4: a write of a field that no iterated source reads calls its own hole alone: no item
	# hole of the users, no keys call.
	click!(page, "#click", "[${stats}, ${users}, ${clicks_now}]")?
	expect_eq!(page, snap(0), "1|0", ClickCalls)?
	expect_eq!(page, snap(1), "u-1:1:ann:31,u-2:2:bo:25,u-3:3:cy:40", ClickUsers)?
	expect_eq!(page, snap(2), "1", ClickShown)?
	law!(page, LawClick)?

	# E1: `users = users.insert(4, ...)`, a new key. The row mounts at the end, and the rows that
	# were there keep their nodes (`mark_rows` sets a property on each; `kept` counts the rows that
	# still have it). A write that reaches the source calls the 7 holes of each of the 4 rows
	# (the new row's on mount), the keys hole (it reads the 4 keys) and the `{:else}` hole.
	_ = Browser.eval!(page, mark_rows)?
	click!(page, "#u-add", "[${stats}, ${users}, ${kept}, ${rows_len}]")?
	expect_eq!(page, snap(0), "30|4", AddCalls)?
	expect_eq!(page, snap(1), "u-1:1:ann:31,u-2:2:bo:25,u-3:3:cy:40,u-4:4:u4:24", AddUsers)?
	expect_eq!(page, snap(2), "3", AddKept)?
	expect_eq!(page, snap(3), "4", AddCount)?
	law!(page, LawAdd)?

	# E2: `users = users.insert(1, ...)`, an existing key with a new value: the row of key 1 shows
	# the new name and age, no row mounts (every row keeps its node), and the keys hole is called
	# once. The write reaches the source, so the 7 holes of each of the 4 rows run again.
	_ = Browser.eval!(page, mark_rows)?
	click!(page, "#u-upd", "[${stats}, ${users}, ${kept}, ${rows_len}]")?
	expect_eq!(page, snap(1), "u-1:1:ann!:99,u-2:2:bo:25,u-3:3:cy:40,u-4:4:u4:24", UpdUsers)?
	expect_eq!(page, snap(2), "4", UpdKept)?
	expect_eq!(page, snap(3), "4", UpdCount)?
	expect_eq!(page, snap(0), "30|4", UpdCalls)?
	law!(page, LawUpd)?

	# E5: a handler in an item writes a root field (`picked = id`): the root write lands, and the
	# item names are read when the handler runs. Only the holes of `picked` run: the text and
	# the `class:picked` of each row.
	click!(page, "#pick-3", "[${stats}, ${users}, ${shown_pick}, ${picked_rows}]")?
	expect_eq!(page, snap(0), "5|0", PickCalls)?
	expect_eq!(page, snap(2), "3", PickShown)?
	expect_eq!(page, snap(3), "u-3", PickClass)?
	law!(page, LawPick)?

	# E3: `users = users.remove(2)` from the row of key 2. The row goes. `Dict.remove` moves the
	# last pair into the freed place (keys 1, 4, 3), and every `{i + 1}` shows the position in the
	# new order. The 30 calls are the holes of the 4 rows that were there, the keys hole (3 keys)
	# and the `{:else}` hole; the 3 rows that stay keep their nodes.
	_ = Browser.eval!(page, mark_rows)?
	click!(page, "#del-2", "[${stats}, ${users}, ${kept}, ${rows_len}]")?
	expect_eq!(page, snap(0), "30|3", RemoveCalls)?
	expect_eq!(page, snap(1), "u-1:1:ann!:99,u-4:2:u4:24,u-3:3:cy:40", RemoveUsers)?
	expect_eq!(page, snap(2), "3", RemoveKept)?
	expect_eq!(page, snap(3), "3", RemoveCount)?
	law!(page, LawRemove)?

	# E6: a `Set` each and a range each show the right text after an insert: the keys hole and the
	# text hole of each of the 3 items.
	click!(page, "#t-add", "[${stats}, ${tags}]")?
	expect_eq!(page, snap(0), "4|3", TagCalls)?
	expect_eq!(page, snap(1), "a,b,t2", TagAdd)?
	law!(page, LawTagAdd)?
	click!(page, "#star", "[${stats}, ${stars_now}]")?
	expect_eq!(page, snap(0), "4|3", StarCalls)?
	expect_eq!(page, snap(1), "0,1,2", StarAdd)?
	law!(page, LawStarAdd)?

	# Remove every user: the `{:else}` shows, and a new user mounts again.
	click!(page, "#del-1", "[${users}]")?
	click!(page, "#del-3", "[${users}]")?
	click!(page, "#del-4", "[${users}, ${no_users}]")?
	expect_eq!(page, "${snap(0)} + '|' + ${snap(1)}", "|true", NoUsers)?
	law!(page, LawNoUsers)?
	click!(page, "#u-add", "[${users}, ${no_users}]")?
	expect_eq!(page, "${snap(0)} + '|' + ${snap(1)}", "u-5:1:u5:25|false", UsersAgain)?
	law!(page, LawUsersAgain)?
	browser.close!()?
	Ok({})
}

# The users section: the id, the index, the name and the age of each row.
users = "Array.from(document.querySelectorAll('#users > li:not(#no-users)')).map((e) => [e.id, e.querySelector('.ui').textContent, e.querySelector('.un').textContent, e.querySelector('.ua').textContent].join(':')).join(',')"

tags = "Array.from(document.querySelectorAll('#tags > span')).map((e) => e.textContent).join(',')"

stars_now = "Array.from(document.querySelectorAll('#stars > i')).map((e) => e.textContent).join(',')"

shown_pick = "document.querySelector('#picked').textContent"

clicks_now = "document.querySelector('#clicks').textContent"

picked_rows = "Array.from(document.querySelectorAll('#users > li.picked')).map((e) => e.id).join(',')"

no_users = "document.querySelector('#no-users') !== null"

rows_len = "document.querySelectorAll('#users > li').length"

# E1 to E3: `mark_rows` sets a property on each row node; `kept` is the number of rows of the
# page that still have it (a row that mounted does not, and a node that was made again does not).
mark_rows = "(() => { document.querySelectorAll('#users > li').forEach((e) => { e.__mark = true }); return 1 })()"

kept = "Array.from(document.querySelectorAll('#users > li')).filter((e) => e.__mark).length"

# The hole calls and keys of the last update.
stats = "app.stats.calls + '|' + app.stats.keys"

# The reactivity counters since `window.rt0` (calls, keys, index passes), and whether the hole
# buckets add up to all the calls since the start.
drop_counters = "[${total_calls} - window.rt0[0], ${total_keys} - window.rt0[1], ${total_ix} - window.rt0[2]].join('|') + '|' + (${holes}.split('\\n').filter((l) => l).reduce((a, l) => a + Number(l.split('\\t')[1]), 0) === ${total_calls})"

drop_buckets = "${holes}.includes('keys rows\\t') && ${holes}.includes('text rows#\\t')"

# The value of check `k` of the last `click!`.
snap : U64 -> Str
snap = |k| "window.snap[${k.to_str()}]"

rows = "Array.from(document.querySelectorAll('#rows > li')).map((e) => e.id).join(',')"

# The texts of the `tag` elements of the rows, in order.
texts = |tag| "Array.from(document.querySelectorAll('#rows > li ${tag}')).map((e) => e.textContent).join(',')"

# `stat_all(4)` (check host): the tasks awaits started.
starts = "app.exports.stat_all(4)"

# RT1a (check host): reactivity counters since the start (`stat_all(8 + k)`: 0 hole calls,
# 1 keys, 2 index passes), and the hole calls per bucket (`stat_all(16)`: `KIND READS\tN` lines).
total_calls = "app.exports.stat_all(8)"
total_keys = "app.exports.stat_all(9)"
total_ix = "app.exports.stat_all(10)"
holes = "((p) => new TextDecoder().decode(new Uint8Array(app.exports.memory.buffer, p + 4, new DataView(app.exports.memory.buffer).getUint32(p, true))))(app.exports.stat_all(16))"

law! = |page, label| {
	got = Browser.law!(page)?
	if got.starts_with("ok ") Ok({}) else Err(RenderLaw(label, got))
}

expect_eq! = |page, js, want, label| {
	got = Browser.eval!(page, js)?
	if got == want Ok({}) else Err(Mismatch(label, got))
}

# Click `sel`, then evaluate `checks`, a JavaScript array, in the same turn of the page's event
# loop (no task can settle in between), into `window.snap`.
click! = |page, sel, checks| {
	_ = Browser.eval!(page, "(() => { document.querySelector('${sel}').click(); window.snap = ${checks}.map(String); return 1 })()")?
	Ok({})
}
