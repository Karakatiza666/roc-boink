app [build] {
	md: "../../plugins/markdown/main.roc",
	pf: platform "../../platforms/plugin/main.roc",
	plugin: "../../packages/plugin/main.roc",
}

import plugin.BoinkPlugin
import plugin.Build
import md.Markdown

# The build of this app: the markdown plugin claims `.md` files, with boink's holes on.
build : Build
build = Build.{
	plugins: [
		BoinkPlugin.use(Markdown.plugin, { holes: Bool.True }),
	],
}
