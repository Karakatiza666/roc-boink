## The markdown plugin of boink with Mermaid diagrams: a fenced code block with the language
## `mermaid` is a diagram (inline SVG), drawn when the app builds. An app names it in its
## `Build.roc` in place of plugins/markdown; only such an app compiles the Mermaid code.
package
	[MarkdownMermaid]
	{
		diagram: "https://github.com/Karakatiza666/mermaid-diagram/releases/download/0.1.0/4RQWjKSuKd72zm5oDcRgzjdtP1n1aZjM5f6ggGHtQVj9.tar.zst",
		md: "../markdown/main.roc",
		plugin: "../../packages/plugin/main.roc",
	}
