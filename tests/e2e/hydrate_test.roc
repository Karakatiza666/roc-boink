# Hydration on examples/hydrate/: the checks no spec step reads (single text nodes, a
# style element's text and the repair line of a mangled page). The rest is in examples/hydrate/specs
# (hydrate.scm, hydrate_blocks.scm, hydrate_mangle.scm). The runtime splits the text the parser joined
# and keeps the server's first text node; each hole has its own text node, an empty one
# too; and a page whose server HTML lacks a node gets it created in its place (RD1b, M4).
app [main!] {
	pf: platform "https://github.com/niclas-ahden/basic-cli/releases/download/0.32.0/3MnQnCrtfe6XS5qx58MnAGU6iWk8i1N24MYfoejcWeax.tar.zst",
	playwright: "https://github.com/niclas-ahden/roc-playwright/releases/download/0.15.1/3tP6sNB4zffazkHJkdzQTxcme4m7x2Fk6fzL7zFKj4C6.tar.zst",
}

import Browser

# The first three nodes of each li: id hole, static ": ", count hole. Each one is its own text node.
items_js = "[...document.querySelectorAll('li:not(#none)')].map((l) => [...l.childNodes].slice(0, 3).map((n) => n.data).join('')).join(' ')"

main! = |_args| {
	{ browser, page } = Browser.open!("hydrate", "#add")?
	# The parser joined "Hello, ", the hole and "!" into one text node. The runtime split it and kept the first part.
	expect_eq!(page, "serverText === document.getElementById('hello').firstChild", "true", SameText)?
	expect_eq!(page, "[...document.getElementById('hello').childNodes].map((n) => n.nodeType + ':' + n.data).join('|')", "3:Hello, |3:Ada|3:!", HelloSplit)?
	# An empty hole has a text node too, as after a mount.
	expect_eq!(page, "[...document.getElementById('pair').childNodes].map((n) => n.data).join('|')", "Ada||a|<&>", PairSplit)?
	expect_eq!(page, items_js, "i0: 0 i1: 0 i2: 0", Items)?
	# The style element's raw text: served as it is (an escaped `&gt;` would be an invalid
	# selector), and no broken promise about the nesting.
	expect_eq!(page, "document.querySelector('#top > style').textContent", "#top > #ticks { color: rgb(1, 2, 3) } /* a < b && c */", StyleText)?
	page.find("li:nth-child(2) .inc").click!()?
	expect_eq!(page, items_js, "i0: 0 i1: 1 i2: 0", ItemWrite)?
	# The refused javascript: URLs, of the link and of the animation: a line of the check host each, no broken promise.
	expect_eq!(page, "lines.filter((l) => l.startsWith('boink: refused')).join('|')", "boink: refused a javascript: URL in href (docs/RECIPES.md, \"XSS\"): javascript:void(document.title = 'ran')|boink: refused a javascript: URL in to (docs/RECIPES.md, \"XSS\"): javascript:void(document.title = 'ran')", RefusedLine)?
	# The same URL in `navigate!`: refused, and one more line. The browser itself refuses it in
	# pushState and replaceState (`push_url!`, `replace_url!`).
	page.find("#go").click!()?
	expect_eq!(page, "lines.filter((l) => l.startsWith('boink: refused')).at(-1)", "boink: refused a javascript: URL in navigate! (docs/RECIPES.md, \"XSS\"): javascript:void(document.title = 'ran')", RefusedNavigate)?
	expect_eq!(page, "['pushState', 'replaceState'].map((f) => ['javascript:1', ' java\\tscript:1'].map((u) => { try { history[f](null, '', u); return 'moved'; } catch (e) { return e.name; } })).flat().join(' ')", "SecurityError SecurityError SecurityError SecurityError", PushState)?
	expect_eq!(page, "app.promises.length", "0", NoPromise)?
	browser.close!()?

	# Server HTML with the URL: the adopted link loses it.
	{ browser: b3, page: p3 } = Browser.open_at!("hydrate/?stale", "body[data-mounted]")?
	expect_eq!(p3, "app.hydration.hydrated + ' ' + document.getElementById('link').hasAttribute('href')", "true false", StaleLink)?
	# So does the animation, and the link has its own URL again.
	expect_eq!(p3, "(() => { const a = document.getElementById('svg-link'); return a.lastElementChild.hasAttribute('to') + ' ' + a.href.animVal; })()", "false #good", StaleAnimation)?
	b3.close!()?

	# Server HTML that lacks a node of the view (#pair): hydration creates it in its place and
	# adopts the rest (RD1b, M4); the check host tells the repair (M7).
	{ browser: b2, page: p2 } = Browser.open_at!("hydrate/?mangle", "#add")?
	expect_eq!(p2, "app.hydration.hydrated + ' ' + app.hydration.error", "true null", MangledHydrated)?
	expect_eq!(p2, "lines.filter((l) => l.startsWith('boink: hydration')).join('|')", "boink: hydration repaired created p at #app>0>1", MangledLine)?
	b2.close!()?
	Ok({})
}

expect_eq! = |page, js, want, label| {
	got = Browser.eval!(page, js)?
	if got == want Ok({}) else Err(Mismatch(label, got))
}
