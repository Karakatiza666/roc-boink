app [build] {
	pf: platform "../../../platforms/plugin/main.roc",
	plugin: "../../../packages/plugin/main.roc",
	rocl: "../../../plugins/rocl/main.roc",
}

import plugin.BoinkPlugin
import plugin.Build
import rocl.Rocl

build : Build
build = Build.{ plugins: [BoinkPlugin.use(Rocl.plugin, {})] }
