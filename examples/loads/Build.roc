app [build] {
	pf: platform "../../platforms/plugin/main.roc",
	plugin: "../../packages/plugin/main.roc",
}

import plugin.Build
import plugin.Web

# The dev server serves each example under its own prefix.
build : Build
build = Build.{ web: Web.site("dist").base("/loads") }
