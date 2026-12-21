app [build] {
	pf: platform "../../platforms/plugin/main.roc",
	plugin: "../../packages/plugin/main.roc",
	upper: "plugins/upper/main.roc",
}

import plugin.BoinkPlugin
import plugin.Build
import upper.Upper

# The build of this app (PL1): boink builds this file into the plugin runner before it
# compiles the templates. `Upper` claims `.up` files: Page.up becomes the module `Page`.
build : Build
build = Build.{
	plugins: [
		BoinkPlugin.use(Upper.plugin, { prefix: "made by upper", strict: Bool.True }),
	],
}
