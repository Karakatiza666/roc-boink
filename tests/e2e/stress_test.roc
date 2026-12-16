# Random clicks and a leak check on examples/stress/app.roc (docs 11.10), after the
# allocation limits of two updates (tests/e2e/alloc_limits.txt).
# The clicks use a fixed seed. After each click the render law must hold and
# the debug check must find no broken promise. Then cycles of add and remove,
# with effects, tasks and subscriptions in the items: the live blocks, the
# subscriptions and the live heap bytes (`heap_live`, check host) must come
# back to the same values after each cycle.
app [main!] {
	pf: platform "https://github.com/Karakatiza666/basic-cli/releases/download/0.32.0-boink.1/CbqrJzn3RpXkHWXfzy7ypHX1B9VMYdBNa38L7SnaxrME.tar.zst",
	playwright: "https://github.com/niclas-ahden/roc-playwright/releases/download/0.15.1/3tP6sNB4zffazkHJkdzQTxcme4m7x2Fk6fzL7zFKj4C6.tar.zst",
}

import pf.Sleep
import Browser

# 400 clicks on random buttons and tags, a port message after some of them.
# Gives "ok" or the first failure.
fuzz_js =
	\\(() => {
	\\  let seed = 7;
	\\  const rnd = (n) => ((seed = (seed * 1103515245 + 12345) & 0x7fffffff), seed % n);
	\\  for (let i = 0; i < 400; i++) {
	\\    const bs = document.querySelectorAll('button, b.tag');
	\\    bs[rnd(bs.length)].click();
	\\    if (rnd(10) === 0) app.sendPort('ping', 'x');
	\\    if (app.law.fails > 0 || app.promises.length > 0) return 'step ' + i + ': ' + (app.promises.join(' | ') || JSON.stringify(app.law.first));
	\\  }
	\\  return 'ok';
	\\})()

# One cycle: add rows, start effects, wait, then remove them while some replies wait.
start_js =
	\\(() => {
	\\  const c = (id) => document.getElementById(id).click();
	\\  c('clear');
	\\  for (let j = 0; j < 4; j++) c('add');
	\\  for (const b of document.querySelectorAll('li .fx, li .nap, li .inc, li .addtag, li .open, li .pick')) b.click();
	\\  app.sendPort('ping', 'y');
	\\  c('mode'); c('toggle'); c('rev'); c('selnext');
	\\  return 0;
	\\})()

end_js =
	\\(() => {
	\\  const c = (id) => document.getElementById(id).click();
	\\  for (const b of document.querySelectorAll('li .slow, li .fx, li .nap')) b.click();
	\\  c('clear'); c('mode'); c('toggle');
	\\  return 0;
	\\})()

stats_js = "[app.liveBlocks(), app.subs(), app.exports.heap_live(), app.tasks()].join(' ')"

main! = |_args| {
	{ browser, page } = Browser.open!("stress", "#add")?
	# The allocation gate (docs/TEMPLATES_DESIGN.md 12.3), from the first state: an add,
	# then "+" in the first row.
	_ = Browser.eval!(page, "document.getElementById('add').click()")?
	Browser.allocs!(page, "stress.add")?
	Browser.labels!(page, "stress")?
	_ = Browser.eval!(page, "document.querySelector('li .inc').click()")?
	Browser.allocs!(page, "stress.inc")?
	expect_eq!(page, fuzz_js, "ok", Fuzz)?
	Sleep.millis!(300)?
	_ = cycle!(page)?
	_ = cycle!(page)?
	base = cycle!(page)?
	for _ in 0..<10.U64 {
		after = cycle!(page)?
		if after != base {
			Err(Leak(base, after))
		}?
	}
	law = Browser.law!(page)?
	if !law.starts_with("ok ") {
		Err(RenderLaw(law))
	}?
	browser.close!()?
	Ok({})
}

cycle! = |page| {
	_ = Browser.eval!(page, start_js)?
	Sleep.millis!(150)?
	_ = Browser.eval!(page, end_js)?
	Sleep.millis!(150)?
	Browser.eval!(page, stats_js)
}

expect_eq! = |page, js, want, label| {
	got = Browser.eval!(page, js)?
	if got == want Ok({}) else Err(Mismatch(label, got))
}
