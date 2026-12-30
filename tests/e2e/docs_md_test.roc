# Pages in markdown (examples/docs_md, PL2): the markdown plugin gives boink the template text
# of Intro.md, Guide.md and Counter.md, and each page is a component of Docs.boink.
# - The titles of the buttons come from the front matter of each page (`meta.title`).
# - Intro: a heading with its slug id, emphasis, a code span, a literal brace.
# - Guide: a table with alignment and an escaped pipe, a code block with its language, and
#   two headings with the same text (`code`, `code-1`); `{#guide}` sets an id; two
#   `mermaid` blocks are diagrams, whose colors the page can set with CSS, and the render law
#   holds on the page. The `##` headings
#   have the markup of H2.boink; the rail of DocPage.boink lists them (`Guide.headings`), and
#   a click in it goes to the heading.
# - Counter: a hole in prose reads the bound count; the button writes it, and the parent
#   sees the write; the `{#if}` block line shows its markdown after the third click.
# - The render law holds.
app [main!] {
	pf: platform "https://github.com/niclas-ahden/basic-cli/releases/download/0.33.0/Fq5bDZLSFweKhmVmrg3pQQykCJmvqZsmijkN9fLwARv2.tar.zst",
	playwright: "https://github.com/niclas-ahden/roc-playwright/releases/download/0.15.1/3tP6sNB4zffazkHJkdzQTxcme4m7x2Fk6fzL7zFKj4C6.tar.zst",
}

import Browser

main! = |_args| {
	{ browser, page } = Browser.open!("docs_md", "#to-guide")?

	# The titles of the front matter, and the intro page.
	expect_eq!(page, "${text_of("#to-intro")} + '|' + ${text_of("#to-guide")} + '|' + ${text_of("#to-counter")} + '|' + ${text_of("#title")}", "Introduction|Guide|Counter|Introduction", Titles)?
	expect_eq!(page, "document.querySelector('article h1').id + '|' + ${text_of("article h1")} + '|' + ${text_of("article p em")} + '|' + ${text_of("article p code")}", "markdown-pages|Markdown pages|markdown plugin|.md", Intro)?
	expect_eq!(page, "document.querySelectorAll('article p')[1].textContent", "A literal brace is written \\{ in prose: { like this }.", Brace)?

	# The guide: a table, a code block and the heading ids.
	page.find("#to-guide").click!()?
	expect_eq!(page, text_of("#title"), "Guide", GuideTitle)?
	expect_eq!(page, "[...document.querySelectorAll('article h1, article h2')].map(h => h.id).join(',')", "guide,forms,code,code-1,diagrams", Ids)?
	expect_eq!(page, "[...document.querySelectorAll('article th')].map(c => c.textContent + ':' + c.style.textAlign).join(',')", "Form:left,Gives:center,Note:right", Head)?
	expect_eq!(page, "[...document.querySelectorAll('article tbody tr')].map(r => [...r.children].map(c => c.textContent).join('/')).join(',')", "*a*/emphasis/inline,{e}/a hole/prose,a | b/a pipe/escaped", Rows)?
	expect_eq!(page, "document.querySelector('article pre code').className + '|' + document.querySelector('article pre code').textContent", "language-roc|main = |_| { x: 1 }\n", Code)?

	# The headings: the static element `h2`, and the rail with a click that goes to one.
	expect_eq!(page, "document.querySelector('#code-1').outerHTML", "<h2 id=\"code-1\"><a href=\"#code-1\" aria-label=\"Link to Code\">#</a> Code</h2>", Element)?
	expect_eq!(page, "[...document.querySelectorAll('#rail a')].map(a => a.getAttribute('href') + ':' + a.textContent).join(',')", "#forms:Forms,#code:Code,#code-1:Code,#diagrams:Diagrams", Rail)?
	page.find("#rail a[href='#diagrams']").click!()?
	expect_eq!(page, "location.hash + '|' + (document.querySelector(':target') || {}).id + '|' + (document.querySelector('#diagrams').getBoundingClientRect().top < innerHeight)", "#diagrams|diagrams|true", Target)?

	# Two diagrams: SVG elements with a role and a name, their labels as text, no ids.
	expect_eq!(page, "[...document.querySelectorAll('article figure.mermaid > svg')].map(s => s.namespaceURI.slice(-3) + ':' + s.getAttribute('role') + ':' + s.getAttribute('aria-label')).join(',')", "svg:img:From a page to HTML,svg:img:Sequence diagram", Diagrams)?
	expect_eq!(page, "[...document.querySelector('figure.mermaid svg').querySelectorAll('text')].map(t => t.textContent).sort().join(',') + '|' + document.querySelectorAll('figure.mermaid [id]').length", "Guide.md,Page,Plugin,boink|0", Labels)?
	# The theme: a label has its default color, and the color of `--mermaid-text` when an element
	# around the diagram sets it.
	fill = "getComputedStyle(document.querySelector('figure.mermaid text')).fill"
	expect_eq!(page, fill, "rgb(40, 37, 61)", DefaultColor)?
	expect_eq!(page, "(document.querySelector('article').style.setProperty('--mermaid-text', 'rgb(1, 2, 3)'), ${fill})", "rgb(1, 2, 3)", ThemeColor)?
	expect_eq!(page, "(document.querySelector('article').style.removeProperty('--mermaid-text'), ${fill})", "rgb(40, 37, 61)", UnsetColor)?
	guide_law = Browser.law!(page)?
	if (!(guide_law.starts_with("ok "))) {
		Err(RenderLaw(guide_law))
	}?

	# The counter: a hole in prose, a write of the bound prop, a block line.
	page.find("#to-counter").click!()?
	expect_eq!(page, "${text_of("article p")} + '|' + ${text_of("#total")}", "The count is 0.|Clicks: 0", Count0)?
	page.find("#add").click!()?
	page.find("#add").click!()?
	page.find("#add").click!()?
	expect_eq!(page, "${text_of("article p")} + '|' + ${text_of("#total")} + '|' + ${text_of("article p em")}", "The count is 3.|Clicks: 3|more than two", Count3)?

	law = Browser.law!(page)?
	if (!(law.starts_with("ok "))) {
		Err(RenderLaw(law))
	}?
	browser.close!()?
	Ok({})
}

# The JS for the text of the first element of a selector.
text_of = |sel| "document.querySelector('${sel}').textContent"

expect_eq! = |page, js, want, label| {
	got = Browser.eval!(page, js)?
	if (got == want) Ok({}) else Err(Mismatch(label, got, want))
}
