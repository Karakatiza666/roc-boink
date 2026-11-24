# SVG and MathML parts on examples/svg/ (docs 6.4). A part whose
# top node is in an `svg` or `math` element of its parent template must get
# that namespace, or the browser does not draw it. Children of a
# `foreignObject` are HTML again. Checks: the namespace of each created node,
# a box that is not empty, attribute case, holes and events on SVG elements,
# the render law, and hydration of the SVG page.
app [main!] {
	pf: platform "https://github.com/niclas-ahden/basic-cli/releases/download/0.32.0/3MnQnCrtfe6XS5qx58MnAGU6iWk8i1N24MYfoejcWeax.tar.zst",
	playwright: "https://github.com/niclas-ahden/roc-playwright/releases/download/0.15.1/3tP6sNB4zffazkHJkdzQTxcme4m7x2Fk6fzL7zFKj4C6.tar.zst",
}

import Browser

# Elements in a wrong namespace: SVG in the chart (not in the foreignObject), HTML in the foreignObject, MathML in the math (not in the mtext), HTML in the mtext.
wrong_js : Str
wrong_js = "(() => { const all = (s) => [...document.querySelectorAll(s)]; const bad = (s, ns) => all(s).filter((n) => n.namespaceURI !== ns).length; return [bad('#chart, #chart *:not(foreignObject *)', 'http://www.w3.org/2000/svg'), bad('#chart foreignObject *', 'http://www.w3.org/1999/xhtml'), bad('#eq, #eq *:not(mtext *)', 'http://www.w3.org/1998/Math/MathML'), bad('#eq mtext *', 'http://www.w3.org/1999/xhtml')].join(' ') })()"

# Drawn SVG elements whose box is empty (an element in the HTML namespace is not drawn).
empty_js : Str
empty_js = "[...document.querySelectorAll('#chart circle, #chart rect, #chart ellipse, #chart path, #chart text')].filter((n) => { const b = n.getBoundingClientRect(); return b.width === 0 || b.height === 0 }).map((n) => n.id || n.localName).join(' ')"

# Each circle of the each: radius, class, fill.
dots_js : Str
dots_js = "[...document.querySelectorAll('#chart circle.pt')].map((c) => c.getAttribute('r') + ':' + c.getAttribute('class') + ':' + c.style.fill).join(' ')"

shape_js : Str
shape_js = "(() => { const s = document.getElementById('shape'); return s.localName + ' ' + s.namespaceURI.split('/').pop() + ' ' + Math.round(s.getBoundingClientRect().width) })()"

main! = |_args| {
	# Mount from the templates: every part is cloned.
	{ browser, page } = Browser.open_at!("svg/?nohydrate", "#add")?
	expect_eq!(page, "app.hydration.hydrated", "false", Cloned)?
	check_page!(page)?
	law = Browser.law!(page)?
	if law != "ok 14" {
		Err(RenderLaw(law))
	}?
	browser.close!()?

	# Hydration: adopt the server SVG, then parts mount, change and go.
	{ browser: b2, page: p2 } = Browser.open!("svg", "#add")?
	expect_eq!(p2, "app.hydration.hydrated + ' ' + app.hydration.error", "true null", Hydrated)?
	expect_eq!(p2, "(() => { const now = [...document.querySelectorAll('#app *')]; return now.length === serverNodes.length && now.every((n, i) => n === serverNodes[i]) })()", "true", SameNodes)?
	check_page!(p2)?
	law2 = Browser.law!(p2)?
	if law2 != "ok 14" {
		Err(RenderLaw(law2))
	}?
	b2.close!()?
	Ok({})
}

check_page! = |page| {
	expect_eq!(page, "app.law.fails", "0", MountLaw)?
	expect_eq!(page, wrong_js, "0 0 0 0", Namespaces)?
	expect_eq!(page, empty_js, "", EmptyBoxes)?
	expect_eq!(page, "document.querySelectorAll('#chart circle.pt').length + ' ' + document.querySelectorAll('#chart g.label text').length + ' ' + document.querySelectorAll('#eq mi').length", "3 3 3", Counts)?
	# Tag and attribute case of SVG: linearGradient, pathLength.
	expect_eq!(page, "document.getElementById('fade').localName + ' ' + [...document.getElementById('path').attributes].map((a) => a.name).join(',')", "linearGradient id,pathLength,stroke,fill,d", Case)?
	expect_eq!(page, dots_js, "5:pt:steelblue 5:pt:steelblue 5:pt:steelblue", Dots)?

	# Click handler, class, attribute and style holes of an item on an SVG element.
	page.find("#chart circle.pt:nth-of-type(2)").click!()?
	expect_eq!(page, dots_js, "5:pt:steelblue 7:pt big:red 5:pt:steelblue", DotClick)?

	# A switch of shapes; the rect has a property hole (`width`, read-only as a property of an SVG element).
	expect_eq!(page, shape_js, "circle svg 40", Circle)?
	page.find("#shape").click!()?
	expect_eq!(page, shape_js, "rect svg 40", Rect)?
	page.find("#shape").click!()?
	expect_eq!(page, shape_js, "ellipse svg 60", Ellipse)?
	page.find("#shape").click!()?
	expect_eq!(page, shape_js, "circle svg 40", CircleAgain)?

	# A rect in a label scope with a focus.
	page.find("#keyed").click!()?
	expect_eq!(page, "document.getElementById('keyed').getAttribute('width')", "15", Keyed)?

	# A new item, then the show of the path and of the gradient off and on.
	page.find("#add").click!()?
	expect_eq!(page, "document.querySelectorAll('#chart circle.pt').length + ' ' + document.querySelectorAll('#eq mi').length", "4 4", Added)?
	expect_eq!(page, "document.getElementById('path').getAttribute('d')", "M20 30 L60 50 L100 70 L140 30", PathHole)?
	page.find("#line").click!()?
	page.find("#grad").click!()?
	expect_eq!(page, "String(document.getElementById('path')) + ' ' + String(document.getElementById('fade'))", "null null", Hidden)?
	page.find("#line").click!()?
	page.find("#grad").click!()?
	expect_eq!(page, wrong_js, "0 0 0 0", Namespaces2)?
	expect_eq!(page, empty_js, "", EmptyBoxes2)?
	expect_eq!(page, "document.getElementById('fade').localName + ' ' + [...document.getElementById('path').attributes].map((a) => a.name).join(',')", "linearGradient id,pathLength,stroke,fill,d", Case2)?

	# HTML in a foreignObject: an input event writes the SVG text; a show of a span.
	page.find("#fo-input").fill!("Bob")?
	expect_eq!(page, "document.getElementById('name').textContent + ' ' + document.getElementById('fo-span').textContent", "Bob Bob", Typed)?
	page.find("#fo-input").fill!("")?
	expect_eq!(page, "String(document.getElementById('fo-span'))", "null", SpanHidden)?
	page.find("#fo-input").fill!("Cy")?
	expect_eq!(page, "document.getElementById('fo-span').namespaceURI + ' ' + document.getElementById('fo-span').textContent", "http://www.w3.org/1999/xhtml Cy", SpanShown)?
	expect_eq!(page, wrong_js, "0 0 0 0", Namespaces3)?
	Ok({})
}

expect_eq! = |page, js, want, label| {
	got = Browser.eval!(page, js)?
	if got == want Ok({}) else Err(Mismatch(label, got))
}
