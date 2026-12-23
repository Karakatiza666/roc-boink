app [build] {
	pf: platform "../../platforms/plugin/main.roc",
	plugin: "../../packages/plugin/main.roc",
}

import plugin.Build
import plugin.Web

# The site of the loads_boot example under the base `/loads_boot`: the dev server serves each
# example under its own prefix, so every URL of `Route.roc` starts with it.
build : Build
build = Build.{ web: Web.site("dist").base("/loads_boot") }
