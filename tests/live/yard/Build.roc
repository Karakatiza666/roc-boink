app [build] {
	pf: platform "../../../platforms/plugin/main.roc",
	plugin: "../../../packages/plugin/main.roc",
	rocl: "../../../plugins/rocl/main.roc",
	scenes: "../../../.tmp/rocconstein/plugins/scenery/main.roc",
}

import plugin.BoinkPlugin
import plugin.Build
import rocl.Rocl
import scenes.Scenes

build : Build
build = Build.{ plugins: [BoinkPlugin.use(Rocl.plugin, {}), BoinkPlugin.use(Scenes.plugin, {})] }
