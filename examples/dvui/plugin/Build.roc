app [build] {
	pf: platform "../../../platforms/plugin/main.roc",
	plugin: "../../../packages/plugin/main.roc",
	upper: "../../plugin/plugins/upper/main.roc",
}

import plugin.BoinkPlugin
import plugin.Build
import upper.Upper

# The plugin of examples/plugin on the DVUI platform: `Upper` claims `.up` files, so Page.up
# becomes the module `Page`.
build : Build
build = Build.{
	plugins: [
		BoinkPlugin.use(Upper.plugin, { prefix: "made by upper", strict: Bool.True }),
	],
}
