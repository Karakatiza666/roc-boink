# The bugs found in the review of the block host (docs 11.10), on
# shpadoinkle/examples/review.roc. Each step failed before its fix.
app [main!] {
	pf: platform "https://github.com/niclas-ahden/basic-cli/releases/download/0.29.0/GrSTLEKd6yw8orQ5ByQQVY3Htg59vZYaoHBvQELueiMB.tar.zst",
	playwright: "https://github.com/niclas-ahden/roc-playwright/releases/download/0.11.1/GJz6pEptEAmK2FqGnzJQUhF9cymdiV3vwETDdCDevAZ1.tar.zst",
}

import pf.Sleep
import Browser

groups_js = "[...document.querySelectorAll('#groups > li')].map((l) => l.className + ':' + l.querySelectorAll('i').length).join(' ')"

names_js = "[...document.querySelectorAll('#names li')].map((l) => l.textContent).join(' ')"

main! = |_args| {
	{ browser, page } = Browser.open!("review", "#groups")?
	expect_eq!(page, groups_js, "off:0 off:0 on:2", Mount)?

	# 1. Select g1. The old group g3 is after g1, and the show in g1 mounts an
	# each_sel first: g3 must still lose its class and its entries.
	page.find("#groups > li:nth-child(1) .pick").click!()?
	expect_eq!(page, groups_js, "on:2 off:0 off:0", NestedSelect)?

	# 2. Typing sorts the list, so the focused input moves. The move fires
	# blur while the runtime applies the ops: the event is dropped, and the
	# input keeps the focus.
	page.find("#names li:nth-child(1) input").fill!("z")?
	expect_eq!(page, names_js, "n2=b:0 n3=c:0 n1=z:0", SortedMove)?
	expect_eq!(page, "document.activeElement.className", "name", FocusKept)?
	page.find("#names li:nth-child(3) input").fill!("a")?
	expect_eq!(page, names_js, "n1=a:0 n2=b:0 n3=c:0", SortedBack)?

	# 3. blur does not bubble: the handler of the box does not run when its input blurs.
	_ = Browser.eval!(page, "(document.getElementById('inner').focus(), document.getElementById('other').focus(), 0)")?
	expect_eq!(page, "document.getElementById('box').textContent", "0", BlurOnlyOnTarget)?

	# 5. A late reply after its block slot was used 4096 times: it is dropped.
	_ = Browser.eval!(page, "(() => { document.querySelector('#left .later').click(); document.getElementById('dropleft').click(); for (let k = 0; k < 2 * 4095; k++) document.getElementById('flip').click(); document.getElementById('addright').click(); return 0 })()")?
	Sleep.millis!(600)
	expect_eq!(page, "document.getElementById('right').textContent + ' ' + app.dropped()", "b:0later 1", LateReplyDropped)?

	# 6. A reply of a handler in a `show` part that hides itself: the scope of the reply is still there.
	page.find("#send").click!()?
	Sleep.millis!(300)
	expect_eq!(page, "document.getElementById('saved').textContent + ' ' + app.dropped()", "1 1", ReplyAfterHide)?

	law = Browser.law!(page)?
	if !law.starts_with("ok ") {
		Err(RenderLaw(law))
	}?

	# 4. A broken focus_keyed promise with a focus_try in the skipped scope:
	# the check mode tells it and does not crash. The law is broken on purpose.
	page.find("#rclear").click!()?
	expect_eq!(page, "app.promises.at(-1)", "broken promise: focus_keyed: a write in scope \"ra\" skipped scope \"rb\", but it changed. The keys must name disjoint lenses: the flag of a show changed from \"true\" to \"false\"", HiddenPart)?
	page.find("#flip").click!()?
	expect_eq!(page, "app.law.checks > 8000", "true", AliveAfter)?
	browser.close!()?
	Ok({})
}

expect_eq! = |page, js, want, label| {
	got = Browser.eval!(page, js)?
	if got == want Ok({}) else Err(Mismatch(label, got))
}
