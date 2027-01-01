app [build] {
	moods: "plugin/main.roc",
	pf: platform "../../../platforms/plugin/main.roc",
	plugin: "../../../packages/plugin/main.roc",
}

import moods.Moods
import plugin.BoinkPlugin
import plugin.Build

build : Build
build = Build.{ plugins: [BoinkPlugin.use(Moods.plugin, {})] }
