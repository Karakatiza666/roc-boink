# Components and a plain view at their place (examples/parts_tpl,
# docs/BOINK_WRITES.md W3). The counter at `total` shows the prop `label={title}`
# and each item's counter `label={item.name}`: writing those fields must refresh the
# counters, through the label scope of their place, which names what their props
# read. A write of `other` reaches none of them: it calls only the button's hole
# (PARTS_OTHER_CALLS, 1; the view flavor without sets called every hole, 6). A handler in
# the counter's `{#if}` branch writes its use's state (AW14: the write base crosses the
# branch's own compile). The render law and the promise check hold after each step.
app [main!] {
	pf: platform "https://github.com/Karakatiza666/basic-cli/releases/download/0.32.0-boink.1/CbqrJzn3RpXkHWXfzy7ypHX1B9VMYdBNa38L7SnaxrME.tar.zst",
	playwright: "https://github.com/niclas-ahden/roc-playwright/releases/download/0.15.1/3tP6sNB4zffazkHJkdzQTxcme4m7x2Fk6fzL7zFKj4C6.tar.zst",
}

import pf.Env
import playwright.Playwright exposing [assert!]
import Browser

main! = |_args| {
	{ browser, page } = Browser.open!("parts_tpl", "#title")?

	# A prop that reads a field outside the component's place.
	page.find("#title").fill!("Sum")?
	assert!(page.find("main > .counter b").has_text("Sum: 0")) ? |e| TitleShouldReachTheCounter(Str.inspect(e))
	page.find("main > .counter .inc").click!()?
	assert!(page.find("main > .counter b").has_text("Sum: 5")) ? |e| CounterShouldWriteItsPlace(Str.inspect(e))

	# A prop hole in the counter's `{#if}` branch (AW14b): the branch is bounded under the
	# write base, and the `{#if}` reads `count`; a narrowed scope around it would keep the
	# prop hole from a write of `title` (the nesting rule gives it none).
	page.find("#title").fill!("Sum!")?
	assert!(page.find("main > .counter .lb").has_text("Sum!")) ? |e| TitleShouldReachTheBranch(Str.inspect(e))
	assert!(page.find("main > .counter b").has_text("Sum!: 5")) ? |e| TitleShouldReachTheCounterAgain(Str.inspect(e))
	law_title = Browser.law!(page)?
	if !(law_title.starts_with("ok ")) {
		Err(RenderLawTitle(law_title))
	}?

	# An item's counter: its prop reads the item's name, its state the item's tally.
	page.find("li:nth-child(2) .name").fill!("pear")?
	assert!(page.find("li:nth-child(2) .counter b").has_text("pear: 0")) ? |e| NameShouldReachTheItemCounter(Str.inspect(e))
	page.find("li:nth-child(2) .counter .inc").click!()?
	assert!(page.find("li:nth-child(2) .counter b").has_text("pear: 2")) ? |e| ItemCounterShouldWriteItsTally(Str.inspect(e))
	# AW14b: the `+` of an item's counter writes `count` under its use's base; the counter's
	# holes read the paths of its state there (`items[].tally.count`): the count, the `{#if}`
	# key, the label (a prop: the use's scope) and the label in the branch it mounts. The step
	# hole does not run, nor a hole of another use (PARTS_INC_CALLS, 4).
	want_inc = Env.var_str!("PARTS_INC_CALLS") ?? "4"
	calls_inc = Browser.eval!(page, "app.stats.calls")?
	if calls_inc != want_inc {
		Err(IncCalls(calls_inc, want_inc))
	}?

	# A handler in the counter's `{#if}` branch (AW14): its relative write joins the use's
	# write base in the branch too, so the hole of the count is called (it went stale when
	# the branch resolved `count` as a root path).
	page.find("li:nth-child(2) .counter .reset").click!()?
	assert!(page.find("li:nth-child(2) .counter b").has_text("pear: 0")) ? |e| BranchHandlerShouldWriteItsTally(Str.inspect(e))
	page.find("main > .counter .reset").click!()?
	assert!(page.find("main > .counter b").has_text("Sum!: 0")) ? |e| BranchHandlerShouldWriteItsPlace(Str.inspect(e))
	law_branch = Browser.law!(page)?
	if !(law_branch.starts_with("ok ")) {
		Err(RenderLawBranch(law_branch))
	}?

	# The plain view at `plain`.
	page.find(".plain").click!()?
	assert!(page.find(".plain").has_text("1")) ? |e| PlainViewShouldWriteItsPlace(Str.inspect(e))

	# A write outside every place.
	page.find("#other").click!()?
	assert!(page.find("#other").has_text("1")) ? |e| OtherShouldCount(Str.inspect(e))
	want = Env.var_str!("PARTS_OTHER_CALLS") ?? "1"
	calls = Browser.eval!(page, "app.stats.calls")?
	if calls != want {
		Err(OtherCalls(calls, want))
	}?
	Browser.labels!(page, "parts")?

	law = Browser.law!(page)?
	if !(law.starts_with("ok ")) {
		Err(RenderLaw(law))
	}?
	browser.close!()?
	Ok({})
}
