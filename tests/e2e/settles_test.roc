# Await blocks on the web host (examples/settles/app.roc, docs/BOINK_TASK_WRITES.md 4.3, step
# AW2): engine op 17 and `roc_settle`. The check host counts the tasks awaits start, the
# settles that swap a part in and the hole calls of the last settle (`stat_all` 4 to 6).
# - The key of `#main` changes 3 times ("a" at the mount, then "b", then "c"): 3 tasks
#   start, the first two are canceled (with the `io.run!` child of "a", a task of 5 s) and
#   the third settles: 1 settle, 1 compile, and the settle calls only the holes of the
#   settled part (its count hole and the key hole of its nested await: 2).
# - The settled part holds a nested await, which settles in turn.
# - An await under `focus` and one in each item settle; a new key under `focus` settles again.
#   The engine keeps the settled parts by shape (op codes and static texts, AW2c): the part
#   of "fr" compiles once, and keys back to "en" and "fr" compile 0 times.
# - A `show` hides an await while its task runs: the task is canceled, no settle comes.
# - The render law holds after every update: the check host compares a settled block with
#   the render of its table's op 0. A settle that reached a block that went would be a
#   broken promise.
app [main!] {
	pf: platform "https://github.com/Karakatiza666/basic-cli/releases/download/0.32.0-boink.1/CbqrJzn3RpXkHWXfzy7ypHX1B9VMYdBNa38L7SnaxrME.tar.zst",
	playwright: "https://github.com/niclas-ahden/roc-playwright/releases/download/0.15.1/3tP6sNB4zffazkHJkdzQTxcme4m7x2Fk6fzL7zFKj4C6.tar.zst",
}

import pf.Sleep
import Browser

compiles_js = "app.exports.stat_compiles()"

main! = |_args| {
	{ browser, page } = Browser.open!("settles", "#loading")?

	# At the mount: the awaits of `#main` (key "a"), `#lang` and the two items started; the
	# three fast ones settle. "a" and its `io.run!` child still run.
	wait_eq!(page, text_of("lang"), "en [en]", Lang, 40)?
	wait_eq!(page, "document.querySelectorAll('.item').length + '|' + app.tasks()", "2|2", Items, 40)?
	expect_eq!(page, awaits("0"), "4", StartedAtMount)?
	expect_eq!(page, awaits("1"), "3", SettledAtMount)?
	before = U64.from_str(Browser.eval!(page, compiles_js)?) ?? 0

	# Key "b": "a" and its child are canceled, "b" runs; then key "c".
	page.find("#b").click!()?
	wait_eq!(page, "${text_of("loading")} + '|' + app.tasks()", "Loading b|1", KeyB, 40)?
	page.find("#c").click!()?
	expect_eq!(page, text_of("loading"), "Loading c", KeyC)?

	# "c" settles: one settle (none for "a" and "b"), one compile, the holes of the part only.
	wait_eq!(page, text_of("got"), "c:\"after 300\" n=0", SettledC, 40)?
	expect_eq!(page, "${awaits("0")} + '|' + ${awaits("1")} + '|' + ${awaits("2")}", "7|4|2", SettleC)?
	expect_compiles!(page, before, 1, CompilesC)?
	law!(page, LawC)?

	# The nested await settles; then no task runs: the child of "a" (5 s) was canceled.
	wait_eq!(page, text_of("nested"), "nested n", Nested, 40)?
	expect_eq!(page, "${awaits("1")} + '|' + app.tasks()", "5|0", NestedSettled)?
	expect_compiles!(page, before, 2, CompilesNested)?

	# A write after the settle refreshes the settled part.
	page.find("#inc").click!()?
	expect_eq!(page, text_of("got"), "c:\"after 300\" n=1", Count)?

	# A new key under `focus`: pending again, then the part of "fr".
	page.find("#fr").click!()?
	wait_eq!(page, text_of("lang"), "fr [fr]", LangFr, 40)?
	expect_eq!(page, awaits("1"), "6", SettledFr)?
	expect_compiles!(page, before, 3, CompilesFr)?

	# Back to "en", then "fr": the same shapes as before, so no compile (AW2c).
	page.find("#en").click!()?
	wait_eq!(page, text_of("lang"), "en [en]", LangEn, 40)?
	page.find("#fr").click!()?
	wait_eq!(page, text_of("lang"), "fr [fr]", LangFrAgain, 40)?
	expect_eq!(page, awaits("1"), "8", SettledAgain)?
	expect_compiles!(page, before, 3, CompilesAgain)?
	law!(page, LawAgain)?

	# Show an await (a task of 1.5 s), hide it at once: its task is canceled, no settle.
	page.find("#toggle").click!()?
	expect_eq!(page, "app.tasks()", "1", SideStarted)?
	page.find("#toggle").click!()?
	wait_eq!(page, "app.tasks()", "0", SideCanceled, 40)?
	Sleep.millis!(1700)?
	expect_eq!(page, "${awaits("0")} + '|' + ${awaits("1")} + '|' + !document.getElementById('side')", "11|8|true", NoSideSettle)?

	law!(page, Law)?
	browser.close!()?
	Ok({})
}

text_of = |id| "(document.getElementById('${id}') || {}).textContent"

# `stat_all` 4 to 6 (check host): the tasks awaits started, the settles, the hole calls
# of the last settle.
awaits = |k| "app.exports.stat_all(4 + ${k})"

expect_compiles! = |page, before, want, label| {
	now = U64.from_str(Browser.eval!(page, compiles_js)?) ?? 0
	if now - before == want Ok({}) else Err(Compiles(label, now - before))
}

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
