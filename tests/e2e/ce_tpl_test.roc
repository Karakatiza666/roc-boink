# Custom element events on the check host (examples/ce_tpl, CE1, docs/TEMPLATES_DESIGN.md).
# The runtime listens on the root in the capture phase for any event type, so a handler for a
# custom element's own event (`onsl-change`) runs as a DOM handler does: a bubbling event
# reaches the element, then the wrapper `div`; a non-bubbling one reaches only the element;
# `|stop` ends the path; an event from a shadow root reaches its host when it is composed.
# The handler's `e` is the target's `value` property, else "" (not `detail`). The log is
# cumulative. The render law holds after every step.
app [main!] {
	pf: platform "https://github.com/Karakatiza666/basic-cli/releases/download/0.32.0-boink.1/CbqrJzn3RpXkHWXfzy7ypHX1B9VMYdBNa38L7SnaxrME.tar.zst",
	playwright: "https://github.com/niclas-ahden/roc-playwright/releases/download/0.15.1/3tP6sNB4zffazkHJkdzQTxcme4m7x2Fk6fzL7zFKj4C6.tar.zst",
}

import pf.Sleep
import Browser

main! = |_args| {
	{ browser, page } = Browser.open!("ce_tpl", "#title")?
	_ = Browser.eval!(page, "customElements.define('x-shadow', class extends HTMLElement { constructor() { super(); this.attachShadow({ mode: 'open' }).innerHTML = '<span id=\"in\">in</span>' } }) ?? 1")?

	# A bubbling event on `#a`: its handler, then the wrapper's; `e` is `a.value`.
	send!(page, "const a = document.querySelector('#a'); a.value = 'v1'; a.dispatchEvent(new CustomEvent('sl-change', { bubbles: true }))")?
	wait_eq!(page, log, "a:v1;wrap:v1;", Bubbles, 20)?
	law!(page, LawBubbles)?
	# Not bubbling: only the element's own handler.
	send!(page, "document.querySelector('#a').dispatchEvent(new CustomEvent('sl-change', { bubbles: false }))")?
	wait_eq!(page, log, "a:v1;wrap:v1;a:v1;", NoBubbles, 20)?
	# `#b` has no handler: the wrapper's runs (a hyphen in the event name); not bubbling: none.
	# `detail` is not the data: `b` has no `value`, so `e` is "".
	send!(page, "const b = document.querySelector('#b'); b.dispatchEvent(new CustomEvent('sl-change', { bubbles: false })); b.dispatchEvent(new CustomEvent('sl-change', { bubbles: true, detail: 'hello' }))")?
	wait_eq!(page, log, "a:v1;wrap:v1;a:v1;wrap:;", Wrapper, 20)?
	law!(page, LawWrapper)?
	# An event name with no hyphen on a custom element.
	send!(page, "document.querySelector('#a').dispatchEvent(new CustomEvent('done', { detail: { x: 1 } }))")?
	wait_eq!(page, log, "a:v1;wrap:v1;a:v1;wrap:;done:v1;", NoHyphen, 20)?
	# `|stop`: the wrapper's handler does not run.
	send!(page, "document.querySelector('#c').dispatchEvent(new CustomEvent('sl-change', { bubbles: true }))")?
	wait_eq!(page, log, "a:v1;wrap:v1;a:v1;wrap:;done:v1;c:;", Stop, 20)?
	law!(page, LawStop)?
	# From a shadow root: composed reaches the host (bubbling or not); not composed does not.
	send!(page, "const i = document.querySelector('#s').shadowRoot.querySelector('#in'); i.dispatchEvent(new CustomEvent('sl-change', { bubbles: true, composed: true })); i.dispatchEvent(new CustomEvent('sl-change', { bubbles: false, composed: true })); i.dispatchEvent(new CustomEvent('sl-change', { bubbles: true, composed: false }))")?
	wait_eq!(page, log, "a:v1;wrap:v1;a:v1;wrap:;done:v1;c:;s:;s:;", Shadow, 20)?
	law!(page, LawEnd)?
	browser.close!()?
	Ok({})
}

log = "document.querySelector('#log').textContent"

send! = |page, js| {
	_ = Browser.eval!(page, "(() => { ${js}; return 1 })()")?
	Ok({})
}

law! = |page, label| {
	got = Browser.law!(page)?
	if got.starts_with("ok ") Ok({}) else Err(RenderLaw(label, got))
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
