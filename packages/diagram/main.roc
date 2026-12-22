## Mermaid text to an SVG element tree, as data: `Diagram.draw`. The markdown plugin
## `plugins/markdown-mermaid` writes it into a page at build time, and an app can draw it
## with `Html.el` at run time. The layout is the `mermaid` package of
## lukewilliamboswell/roc-graph-layout (UPL-1.0; its Inter font metrics are OFL-1.1).
## Not in a release bundle: import it by path from a checkout.
package
	[Diagram]
	{
		mermaid: "https://github.com/lukewilliamboswell/roc-graph-layout/releases/download/0.5.0/mermaid-GCxHhEut1ZPWqxyJxjGrfovmDUzMZ9sRdmpVETqFAaoL.tar.zst",
		roc: "nightly-2026-12-16-0107675",
	}
