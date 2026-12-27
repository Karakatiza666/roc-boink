app [build] {
	md: "../../plugins/markdown-mermaid/main.roc",
	pf: platform "../../platforms/plugin/main.roc",
	plugin: "../../packages/plugin/main.roc",
}

import plugin.BoinkPlugin
import plugin.Build
import md.MarkdownMermaid
import "H2.boink" as h2 : Str

# The build of this app: the markdown plugin claims `.md` files, with boink's holes on and
# `mermaid` code blocks as diagrams. Each `##` heading has the markup of H2.boink.
build : Build
build = Build.{
	plugins: [
		BoinkPlugin.use(MarkdownMermaid.plugin, { holes: Bool.True, elements: { h2: Static("H2", h2) } }),
	],
}
