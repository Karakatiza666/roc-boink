app [plugins] {
	pf: platform "../../platforms/plugin/main.roc",
	plugin: "../../packages/plugin/main.roc",
	upper: "plugins/upper/main.roc",
}

import plugin.BoinkPlugin exposing [Use]
import upper.Upper

# The plugins of this app (PL1): boink builds this file into the plugin runner before it
# compiles the templates. `Upper` claims `.up` files: Page.up becomes the module `Page`.
plugins : List(Use)
plugins = [
	BoinkPlugin.use(Upper.plugin, { prefix: "made by upper", strict: Bool.True }),
]
