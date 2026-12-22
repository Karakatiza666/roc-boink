## The markdown plugin of boink with Mermaid diagrams: a fenced code block with the language
## `mermaid` is a diagram (inline SVG), drawn when the app builds. An app names it in its
## `Build.roc` in place of plugins/markdown; only such an app compiles the Mermaid code.
package
	[MarkdownMermaid]
	{
		diagram: "../../packages/diagram/main.roc",
		md: "../markdown/main.roc",
		plugin: "../../packages/plugin/main.roc",
	}
