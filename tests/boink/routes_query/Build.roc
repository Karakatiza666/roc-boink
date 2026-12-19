app [build] {
	pf: platform "../../../platforms/plugin/main.roc",
	plugin: "../../../packages/plugin/main.roc",
}

import plugin.Build
import plugin.Web

# The site of the case under its prefix on the dev server.
build : Build
build = Build.{ web: Web.site("dist").base("/route_query") }
