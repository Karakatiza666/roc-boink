app [build] {
	md: "../../../../plugins/markdown/main.roc",
	pf: platform "../../../../platforms/plugin/main.roc",
	plugin: "../../../../packages/plugin/main.roc",
}

import plugin.BoinkPlugin
import plugin.Build
import plugin.Web
import md.Markdown

build : Build
build = Build.{
	web: Web.site("dist").base("/site").export({}),
	plugins: [BoinkPlugin.use(Markdown.plugin, { holes: Bool.True })],
}
