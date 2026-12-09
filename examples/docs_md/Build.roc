app [plugins] {
	md: "../../plugins/markdown/main.roc",
	pf: platform "../../platforms/plugin/main.roc",
	plugin: "../../packages/plugin/main.roc",
}

import plugin.BoinkPlugin exposing [Use]
import md.Markdown

# The plugins of this app: the markdown plugin claims `.md` files, with boink's holes on.
plugins : List(Use)
plugins = [
	BoinkPlugin.use(Markdown.plugin, { holes: Bool.True }),
]
