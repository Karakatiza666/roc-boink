app [build] {
	pf: platform "../../../platforms/plugin/main.roc",
	plugin: "../../../packages/plugin/main.roc",
}

import plugin.Build
import plugin.MacBundle

# macOS asks the user for the microphone with this text (`boink bundle`).
build : Build
build = Build.{ macos: MacBundle.none.microphone_usage("Visualizer draws the level of your microphone.") }
