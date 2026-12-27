# Custom element events on the check host (examples/ce, CE1, docs/TEMPLATES_DESIGN.md).
# The runtime listens on the root in the capture phase for any event type, so a handler for a
# custom element's own event (`onsl-change`) runs as a DOM handler does: a bubbling event
# reaches the element, then the wrapper `div`; a non-bubbling one reaches only the element;
# `|stop` ends the path; an event from a shadow root reaches its host when it is composed.
# The handler's `e` is the target's `value` property, else "" (not `detail`). The log is
# cumulative. The render law holds after every step.
#
# Then the values, binds and typed events (CE2) on the elements of examples/ce/www/index.html,
# with the elements defined before the app and after it (`?late`), and over server HTML
# (`?hydrate`): the four give the same state.
app [main!] {
	pf: platform "https://github.com/niclas-ahden/basic-cli/releases/download/0.33.0/Fq5bDZLSFweKhmVmrg3pQQykCJmvqZsmijkN9fLwARv2.tar.zst",
	playwright: "https://github.com/niclas-ahden/roc-playwright/releases/download/0.15.1/3tP6sNB4zffazkHJkdzQTxcme4m7x2Fk6fzL7zFKj4C6.tar.zst",
}

import Browser

main! = |_args| {
	{ browser, page } = Browser.open!("ce", "#title")?
	_ = Browser.eval!(page, "customElements.define('x-shadow', class extends HTMLElement { constructor() { super(); this.attachShadow({ mode: 'open' }).innerHTML = '<span id=\"in\">in</span>' } }) ?? 1")?

	# A bubbling event on `#a`: its handler, then the wrapper's; `e` is `a.value`.
	send!(page, "const a = document.querySelector('#a'); a.value = 'v1'; a.dispatchEvent(new CustomEvent('sl-change', { bubbles: true }))")?
	Browser.wait_eq!(page, log, "a:v1;wrap:v1;", Bubbles, 20)?
	law!(page, LawBubbles)?
	# Not bubbling: only the element's own handler.
	send!(page, "document.querySelector('#a').dispatchEvent(new CustomEvent('sl-change', { bubbles: false }))")?
	Browser.wait_eq!(page, log, "a:v1;wrap:v1;a:v1;", NoBubbles, 20)?
	# `#b` has no handler: the wrapper's runs (a hyphen in the event name); not bubbling: none.
	# `detail` is not the data: `b` has no `value`, so `e` is "".
	send!(page, "const b = document.querySelector('#b'); b.dispatchEvent(new CustomEvent('sl-change', { bubbles: false })); b.dispatchEvent(new CustomEvent('sl-change', { bubbles: true, detail: 'hello' }))")?
	Browser.wait_eq!(page, log, "a:v1;wrap:v1;a:v1;wrap:;", Wrapper, 20)?
	law!(page, LawWrapper)?
	# An event name with no hyphen on a custom element.
	send!(page, "document.querySelector('#a').dispatchEvent(new CustomEvent('done', { detail: { x: 1 } }))")?
	Browser.wait_eq!(page, log, "a:v1;wrap:v1;a:v1;wrap:;done:v1;", NoHyphen, 20)?
	# `|stop`: the wrapper's handler does not run.
	send!(page, "document.querySelector('#c').dispatchEvent(new CustomEvent('sl-change', { bubbles: true }))")?
	Browser.wait_eq!(page, log, "a:v1;wrap:v1;a:v1;wrap:;done:v1;c:;", Stop, 20)?
	law!(page, LawStop)?
	# From a shadow root: composed reaches the host (bubbling or not); not composed does not.
	send!(page, "const i = document.querySelector('#s').shadowRoot.querySelector('#in'); i.dispatchEvent(new CustomEvent('sl-change', { bubbles: true, composed: true })); i.dispatchEvent(new CustomEvent('sl-change', { bubbles: false, composed: true })); i.dispatchEvent(new CustomEvent('sl-change', { bubbles: true, composed: false }))")?
	Browser.wait_eq!(page, log, "a:v1;wrap:v1;a:v1;wrap:;done:v1;c:;s:;s:;", Shadow, 20)?
	law!(page, LawEnd)?
	browser.close!()?

	values!("", Bool.False)?
	values!("?late", Bool.True)?
	values!("?hydrate", Bool.False)?
	values!("?hydrate&late", Bool.True)
}

# The page `ce/${query}`: `late` defines the elements after the app has changed the model.
values! = |query, late| {
	{ browser, page } = Browser.open_at!("ce/${query}", "#title")?
	Browser.wait_eq!(page, "!!window.app", "true", Mounted(query), 50)?
	step! = |label, js, want| {
		send!(page, js)?
		Browser.wait_eq!(page, state, want, Values(query, label), 20)?
		law!(page, LawValues(query, label))
	}
	shows! = |label, js, want| Browser.wait_eq!(page, js, want, Shows(query, label), 20)

	# Hydration takes the server's nodes: no repair.
	shows!("no repair", "app.hydration?.error ?? 'none'", "none")?
	if late {
		# Before the definition: text, numbers and Bool are attributes, a list is none.
		shows!("early attributes", "['value', 'help-text', 'items', 'size'].map((k) => el('text').getAttribute(k)).join('|')", "ada|Hi ada||1")?
		shows!("early Bool", "el('bound').getAttribute('checked') + el('field').querySelector('x-switch').hasAttribute('checked')", "false")?
		step!("before the definition", "el('rename').click()", "bob|on|3|two||open|one,two,three|f|off")?
		send!(page, "define()")?
		step!("back", "el('upper').type('ada'); el('text').type('ada')", "ada|on|3|two||open|one,two,three|f|off")?
	} else if query == "" {
		shows!("no attribute for a property", "['value', 'help-text', 'items'].map((k) => el('fixed').hasAttribute(k)).join()", "false,false,false")?
	}

	# Values: by name without `-` and case, a list, a mixed text. The start of an element
	# (`x-input` with an empty value, `selected-items-changed` with no item) writes nothing.
	shows!("texts", "[el('text').value, el('text').helpText, el('text').href, el('fixed').value, el('shown').value].join('|')", "ada|Hi ada|/x|ada.|ada")?
	shows!("static text", "el('text').getAttribute('label')", "Name")?
	shows!("lists", "JSON.stringify([el('text').items, el('grid').selectedItems])", "[[{\"id\":1,\"name\":\"one\"},{\"id\":2,\"name\":\"two\"},{\"id\":3,\"name\":\"three\"}],[{\"id\":2,\"name\":\"two\"}]]")?
	shows!("Bool and number", "el('bound').checked === true && el('bound').level === 3 && el('panel').open === true", "true")?
	# No property of its own that takes a value: an attribute. `innerHTML` is HTMLElement's.
	shows!("safe names", "['describe', 'size', 'inner-h-t-m-l'].map((k) => el('text').getAttribute(k)).join() + typeof el('text').describe + el('text').innerHTML", "ada,1,adafunction")?
	shows!("a property of HTMLElement", "sets.filter((s) => s.startsWith('innerText')).length", "0")?

	# Binds, also through `x-input`; the element's listener runs first.
	step!("type", "sets.length = 0; el('text').type('carl')", "carl|on|3|two||open|one,two,three|f|off")?
	shows!("the text that the user types is not set again", "sets.filter((s) => s.startsWith('text')).length", "0")?
	# A handler that changes the value: the element shows the model.
	step!("upper case", "el('upper').type('dora')", "DORA|on|3|two||open|one,two,three|f|off")?
	shows!("the model", "el('upper').value + el('text').value", "DORADORA")?
	# The model stays: the element shows it, and not what the user typed.
	# What it sends then runs no handler.
	send!(page, "window.before = el('log').textContent; el('fixed').type('zzz')")?
	shows!("the model that stays", "el('fixed').value", "DORA.")?
	shows!("one run", "el('log').textContent.slice(before.length)", "fixed;")?
	# The handler's text is the value after the element's own listener (`keyup` adds `!`).
	step!("listener first", "el('fixed').dispatchEvent(new KeyboardEvent('keyup', { key: 'a', bubbles: true }))", "DORA|on|3|two|DORA.!|open|one,two,three|f|off")?
	step!("slot of a component", "el('inner').type('x')", "DORA|on|3|two|x|open|one,two,three|f|off")?
	step!("no event of a bind", "el('bound').level = 5; el('bound').dispatchEvent(new KeyboardEvent('keyup', { key: 'a', bubbles: true })); el('bound').level = 3", "DORA|on|3|two|x|open|one,two,three|f|off")?
	step!("switch", "el('bound').click()", "DORA|off|3|two|x|open|one,two,three|f|off")?
	# One event tells of both properties, and each handler gets the value of the element at the event.
	step!("two binds of one event", "el('bound').level = 4; el('bound').click()", "DORA|on|4|two|x|open|one,two,three|f|off")?
	step!("a bind and a handler of one event", "el('mixed').level = 6; el('mixed').click()", "DORA|off|6|two|x|open|one,two,three|f|off")?
	step!("typed events", "el('event').level = 9; el('event').click()", "DORA|on|9|two|x|open|one,two,three|f|off")?
	shows!("both switches", "[el('bound').checked, el('bound').level, el('event').checked].join()", "true,9,true")?
	# A value of another type runs no handler, and the console says which.
	step!("wrong type", "logged.length = 0; el('event').level = 'high'; el('event').click()", "DORA|off|9|two|x|open|one,two,three|f|off")?
	shows!("wrong type in the console", "logged.join().replace(/^Ce.boink:\\d+: /, '')", "<x-switch onx-change|level|stop>: Expected a number, but found a string")?

	# `<name>-changed`, a path in the detail that has an element next to it, more fields than the type.
	step!("select", "el('grid').pick(0, 2)", "DORA|off|9|one,three|one|open|one,two,three|f|off")?
	shows!("selected items", "JSON.stringify(el('grid').selectedItems)", "[{\"id\":1,\"name\":\"one\"},{\"id\":3,\"name\":\"three\"}]")?
	step!("no value", "logged.length = 0; el('grid').dispatchEvent(new CustomEvent('active-item-changed', { detail: { value: document } }))", "DORA|off|9|one,three|one|open|one,two,three|f|off")?
	step!("hide", "el('panel').hide()", "DORA|off|9|one,three|one|closed|one,two,three|f|off")?
	step!("open", "el('open').click()", "DORA|off|9|one,three|one|open|one,two,three|f|off")?
	shows!("open again", "el('panel').open", "true")?
	# What the element did to itself stays, before and after the view's children.
	shows!("own changes", "[el('panel').className, el('panel').getAttribute('role'), el('panel').textContent, !!el('panel').querySelector('hr'), !!el('grid').querySelector('x-cell')].join('|')", "mine|group|Headown textText DORAonetwothree|true|true")?

	# A keyed item keeps its element. An equal list is not set again.
	step!("move", "window.first = document.querySelector('.row'); el('reverse').click()", "DORA|off|9|one,three|one|open|three,two,one|f|off")?
	shows!("moved", "document.querySelectorAll('.row')[2] === first && first.value", "one")?
	step!("equal", "sets.length = 0; el('copy').click()", "DORA|off|9|one,three|one|open|three,two,one|f|off")?
	shows!("no set", "sets.length", "0")?
	step!("item", "first.type('ONE')", "DORA|off|9|one,three|one|open|three,two,ONE|f|off")?
	step!("if off", "el('show').click()", "DORA|off|9|one,three|one|open|three,two,ONE|f|off")?
	shows!("gone", "el('shown')", "null")?
	step!("if on", "el('show').click()", "DORA|off|9|one,three|one|open|three,two,ONE|f|off")?
	shows!("shown again", "el('shown').value + el('shown').items.length", "DORA3")?

	# A component.
	step!("component bind", "el('field').querySelector('x-text').type('g')", "DORA|off|9|one,three|one|open|three,two,ONE|g|off")?
	step!("component event", "el('field').querySelector('x-switch').click()", "DORA|off|9|one,three|one|open|three,two,ONE|g|on")?
	shows!("component props", "el('field').querySelector('x-text').helpText + el('field').querySelector('x-text').items.length", "DORA: g3")?

	# A number in a field for text: a text that is no number changes nothing.
	step!("number", "sets.length = 0; el('number').type('12')", "DORA|off|12|one,three|one|open|three,two,ONE|g|on")?
	shows!("number not set again", "sets.length", "0")?
	step!("no number", "el('number').type('x')", "DORA|off|12|one,three|one|open|three,two,ONE|g|on")?

	# A composition: the model waits, and shows at its end.
	send!(page, "const t = el('text'); t.dispatchEvent(new CompositionEvent('compositionstart', { bubbles: true })); el('rename').click()")?
	shows!("composing", "el('text').value + el('upper').value", "DORAbob")?
	send!(page, "el('text').dispatchEvent(new CompositionEvent('compositionend', { bubbles: true }))")?
	shows!("composed", "el('text').value === (el('state').textContent.split('|')[0])", "true")?

	# A script link and a number that JSON cannot hold.
	send!(page, "logged.length = 0; el('script').click(); el('nan').click()")?
	shows!("script link", "String(el('text').href).includes('javascript')", "false")?
	shows!("no JSON value", "logged.join() + el('text').getAttribute('size')", "boink: <x-text> size: no JSON value1")?
	law!(page, LawValuesEnd(query))?
	browser.close!()?
	Ok({})
}

state = "el('state').textContent"

log = "document.querySelector('#log').textContent"

send! = |page, js| {
	_ = Browser.eval!(page, "(() => { ${js}; return 1 })()")?
	Ok({})
}

law! = |page, label| {
	got = Browser.law!(page)?
	if (got.starts_with("ok ")) Ok({}) else Err(RenderLaw(label, got))
}
