# SVG and MathML parts on examples/svg_l3/ (docs 6.4): the checks no spec step reads, the
# namespaceURI of every element and the tag and attribute case (localName, attribute
# names), on a mount from the templates (?nohydrate) and on the hydrated page. What the
# browser draws, the holes, the events and the law are in examples/svg_l3/specs (svg.scm,
# svg_nohydrate.scm). A part whose top node is in an `svg` or `math` element of its parent
# template must get that namespace; children of a `foreignObject` (and of an `mtext`) are
# HTML again.
app [main!] {
	pf: platform "https://github.com/niclas-ahden/basic-cli/releases/download/0.33.0/Fq5bDZLSFweKhmVmrg3pQQykCJmvqZsmijkN9fLwARv2.tar.zst",
	playwright: "https://github.com/niclas-ahden/roc-playwright/releases/download/0.15.1/3tP6sNB4zffazkHJkdzQTxcme4m7x2Fk6fzL7zFKj4C6.tar.zst",
}

import Browser

# Elements in a wrong namespace: SVG in the chart (not in the foreignObject), HTML in the foreignObject, MathML in the math (not in the mtext), HTML in the mtext.
wrong_js : Str
wrong_js = "(() => { const all = (s) => [...document.querySelectorAll(s)]; const bad = (s, ns) => all(s).filter((n) => n.namespaceURI !== ns).length; return [bad('#chart, #chart *:not(foreignObject *)', 'http://www.w3.org/2000/svg'), bad('#chart foreignObject *', 'http://www.w3.org/1999/xhtml'), bad('#eq, #eq *:not(mtext *)', 'http://www.w3.org/1998/Math/MathML'), bad('#eq mtext *', 'http://www.w3.org/1999/xhtml')].join(' ') })()"

# Tag and attribute case of SVG: linearGradient, pathLength.
case_js : Str
case_js = "document.getElementById('fade').localName + ' ' + [...document.getElementById('path').attributes].map((a) => a.name).join(',')"

main! = |_args| {
	# Mount from the templates: every part is cloned.
	{ browser, page } = Browser.open_at!("svg_l3/?nohydrate", "#add")?
	check_page!(page)?
	browser.close!()?

	# Hydration: adopt the server SVG, then parts mount, change and go.
	{ browser: b2, page: p2 } = Browser.open!("svg_l3", "#add")?
	check_page!(p2)?
	b2.close!()?
	Ok({})
}

check_page! = |page| {
	expect_eq!(page, wrong_js, "0 0 0 0", Namespaces)?
	expect_eq!(page, case_js, "linearGradient id,pathLength,stroke,fill,d", Case)?

	# New parts: an item, then the show of the path and of the gradient off and on.
	page.find("#add").click!()?
	page.find("#line").click!()?
	page.find("#grad").click!()?
	page.find("#line").click!()?
	page.find("#grad").click!()?
	expect_eq!(page, wrong_js, "0 0 0 0", Namespaces2)?
	expect_eq!(page, case_js, "linearGradient id,pathLength,stroke,fill,d", Case2)?

	# HTML in a foreignObject: a show of a span.
	page.find("#fo-input").fill!("")?
	page.find("#fo-input").fill!("Cy")?
	expect_eq!(page, "document.getElementById('fo-span').namespaceURI", "http://www.w3.org/1999/xhtml", SpanShown)?
	expect_eq!(page, wrong_js, "0 0 0 0", Namespaces3)?
	Ok({})
}

expect_eq! = |page, js, want, label| {
	got = Browser.eval!(page, js)?
	if got == want Ok({}) else Err(Mismatch(label, got))
}
