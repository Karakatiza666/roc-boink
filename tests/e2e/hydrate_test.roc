# Hydration on examples/hydrate/: the page holds the static render
# of the view, made at build time (scripts/prerender.mjs). The runtime must
# adopt those nodes, not clone new ones. Then events work and the render law holds.
app [main!] {
	pf: platform "https://github.com/niclas-ahden/basic-cli/releases/download/0.32.0/3MnQnCrtfe6XS5qx58MnAGU6iWk8i1N24MYfoejcWeax.tar.zst",
	playwright: "https://github.com/niclas-ahden/roc-playwright/releases/download/0.15.1/3tP6sNB4zffazkHJkdzQTxcme4m7x2Fk6fzL7zFKj4C6.tar.zst",
}

import Browser

# The elements of the root now, compared one by one with the server elements.
same_js = "(() => { const now = [...document.querySelectorAll('#app *')]; return now.length === serverNodes.length && now.every((n, i) => n === serverNodes[i]) })()"

# The first three nodes of each li: id hole, static ": ", count hole. Each one is its own text node.
items_js = "[...document.querySelectorAll('li:not(#none)')].map((l) => [...l.childNodes].slice(0, 3).map((n) => n.data).join('')).join(' ')"

main! = |_args| {
	{ browser, page } = Browser.open!("hydrate", "#add")?
	expect_eq!(page, "app.hydration.hydrated", "true", Hydrated)?
	expect_eq!(page, "serverNodes.length", "32", ServerNodes)?
	expect_eq!(page, same_js, "true", SameNodes)?
	# The parser joined "Hello, ", the hole and "!" into one text node. The runtime split it and kept the first part.
	expect_eq!(page, "serverText === document.getElementById('hello').firstChild", "true", SameText)?
	expect_eq!(page, "[...document.getElementById('hello').childNodes].map((n) => n.nodeType + ':' + n.data).join('|')", "3:Hello, |3:Ada|3:!", HelloSplit)?
	# An empty hole has a text node too, as after a mount.
	expect_eq!(page, "[...document.getElementById('pair').childNodes].map((n) => n.data).join('|')", "Ada||a|<&>", PairSplit)?
	expect_eq!(page, items_js, "i0: 0 i1: 0 i2: 0", Items)?
	# The style element's raw text: served as it is, so its rule applies (an escaped `&gt;`
	# would be an invalid selector), and no broken promise about the nesting.
	expect_eq!(page, "document.querySelector('#top > style').textContent", "#top > #ticks { color: rgb(1, 2, 3) } /* a < b && c */", StyleText)?
	expect_eq!(page, "getComputedStyle(document.getElementById('ticks')).color", "rgb(1, 2, 3)", StyleApplied)?

	# Events on adopted nodes, and blocks that mount, move and go after the adoption.
	page.find("li:nth-child(2) .inc").click!()?
	expect_eq!(page, items_js, "i0: 0 i1: 1 i2: 0", ItemWrite)?
	expect_eq!(page, "document.querySelector('li:nth-child(2)').className", "pos", ItemClass)?
	page.find("#name").fill!("Bob")?
	expect_eq!(page, "document.getElementById('hello').textContent", "Hello, Bob!", Typed)?
	page.find("#add").click!()?
	expect_eq!(page, items_js, "i0: 0 i1: 1 i2: 0 i3: 0", Added)?
	expect_eq!(page, "[...document.querySelectorAll('#tab > tbody > tr')].map((r) => r.textContent).join(' ')", "i0 i1 i2 i3", TableRows)?
	page.find("#toggle").click!()?
	expect_eq!(page, "document.getElementById('off')?.textContent", "off", Toggled)?
	page.find("#mode").click!()?
	expect_eq!(page, "document.getElementById('branch').textContent", "mode b, 4 items", Mode)?
	page.find("#a").click!()?
	expect_eq!(page, "document.getElementById('a').textContent", "a=1", Keyed)?
	# A new block goes before the anchor that hydration added, also after the items move.
	page.find("#reverse").click!()?
	page.find("#toggle").click!()?
	page.find("#toggle").click!()?
	expect_eq!(page, "document.querySelector('ul').firstElementChild.id", "none", ShowBeforeItems)?
	# The adopted elements that are still in the view are the same nodes.
	expect_eq!(page, "['hello', 'pair', 'name', 'add', 'a'].every((id) => serverNodes.includes(document.getElementById(id)))", "true", StillSame)?
	law = Browser.law!(page)?
	if law != "ok 10" {
		Err(RenderLaw(law))
	}?
	browser.close!()?

	# Server HTML that does not match the view: the runtime mounts from the templates.
	{ browser: b2, page: p2 } = Browser.open_at!("hydrate/?mangle", "#add")?
	expect_eq!(p2, "app.hydration.hydrated", "false", MangledHydrated)?
	expect_eq!(p2, "app.hydration.error", "no <p> at template path 0.1", MangledError)?
	expect_eq!(p2, "document.getElementById('pair').textContent", "Adaa<&>", MangledMount)?
	p2.find("li:nth-child(1) .inc").click!()?
	expect_eq!(p2, items_js, "i0: 1 i1: 0 i2: 0", MangledWrite)?
	law2 = Browser.law!(p2)?
	if law2 != "ok 2" {
		Err(RenderLaw(law2))
	}?
	b2.close!()?
	Ok({})
}

expect_eq! = |page, js, want, label| {
	got = Browser.eval!(page, js)?
	if got == want Ok({}) else Err(Mismatch(label, got))
}
