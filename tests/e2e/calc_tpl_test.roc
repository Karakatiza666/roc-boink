# The hole calls of each key of the keyboard calculator (examples/calc_tpl,
# docs/BOINK_RUN_WRITES.md 17, step V3c). The root keydown is one `match` on the key;
# boink gives each branch that writes an arm, and the act reports the arms that ran
# (BOINK_RUN_WRITES 15). So a key wakes only the readers of its branch's fields: a digit
# the display text and `class:fresh` (2), an operator the op sign, the 4 `class:active`
# holes and `class:fresh` (6), Shift and ArrowLeft nothing (0). Without the reports each
# key calls the holes of the static set (all 7 fields: 11 to 15). Each key is sent as a
# keydown event alone, so `app.stats.calls` counts that key's update only. The page is
# checked after the keys, and the render law holds.
app [main!] {
	pf: platform "https://github.com/Karakatiza666/basic-cli/releases/download/0.32.0-boink.1/CbqrJzn3RpXkHWXfzy7ypHX1B9VMYdBNa38L7SnaxrME.tar.zst",
	playwright: "https://github.com/niclas-ahden/roc-playwright/releases/download/0.15.1/3tP6sNB4zffazkHJkdzQTxcme4m7x2Fk6fzL7zFKj4C6.tar.zst",
}

import pf.Stdout
import Browser

# Key and hole calls, in the order sent (BOINK_RUN_WRITES 15.4, "calc_tpl keydown", V2).
want = "7 2, + 6, 8 2, = 11, / 6, 0 2, = 2, Backspace 1, Escape 8, 5 2, m 1, Shift 0, ArrowLeft 0, Enter 13"

main! = |_args| {
	{ browser, page } = Browser.open!("calc_tpl", ".calc")?
	state_is!(page, "0||0", Start)?

	k1 = key!(page, "7")?
	k2 = key!(page, "+")?
	k3 = key!(page, "8")?
	k4 = key!(page, "=")?
	state_is!(page, "15||1", Sum)?
	k5 = key!(page, "/")?
	k6 = key!(page, "0")?
	k7 = key!(page, "=")?
	state_is!(page, "0|Division by zero|1", DivisionByZero)?
	k8 = key!(page, "Backspace")?
	k9 = key!(page, "Escape")?
	state_is!(page, "0||1", Cleared)?
	k10 = key!(page, "5")?
	k11 = key!(page, "m")?
	k12 = key!(page, "Shift")?
	k13 = key!(page, "ArrowLeft")?
	k14 = key!(page, "Enter")?
	state_is!(page, "5||2", Result)?
	marked = Browser.eval!(page, "document.querySelectorAll('.calc .status .mem').length")?
	if marked != "1" {
		Err(MemoryMark(marked))
	}?

	calls = "7 ${k1}, + ${k2}, 8 ${k3}, = ${k4}, / ${k5}, 0 ${k6}, = ${k7}, Backspace ${k8}, Escape ${k9}, 5 ${k10}, m ${k11}, Shift ${k12}, ArrowLeft ${k13}, Enter ${k14}"
	Stdout.line!("calc key calls: ${calls}")?
	if calls != want {
		Err(KeyCalls(calls, want))
	}?

	law = Browser.law!(page)?
	if !law.starts_with("ok ") {
		Err(RenderLaw(law))
	}?
	browser.close!()?
	Ok({})
}

## The display, the error text and the history count, as "display|error|count".
state_is! = |page, want_state, label| {
	js = "document.querySelector('.calc .display').textContent + '|' + (document.querySelector('.calc .error')?.textContent ?? '') + '|' + document.querySelectorAll('.calc .history li').length"
	got = Browser.eval!(page, js)?
	if got == want_state Ok({}) else Err(Mismatch(label, got))
}

## Send one keydown event to the calculator's root and return the hole calls of its update.
key! = |page, k| {
	js =
		\\(() => {
		\\    const el = document.querySelector('.calc');
		\\    if (!el) return 'ElementNotFound';
		\\    el.dispatchEvent(new KeyboardEvent('keydown', {key: '${k}', bubbles: true}));
		\\    return String(app.stats.calls);
		\\})()
	got = page.evaluate!(js)?
	if got == "ElementNotFound" {
		Err(NoElement(k))
	} else {
		Ok(got)
	}
}
