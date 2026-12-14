app [build] {
	pf: platform "../../platforms/plugin/main.roc",
	plugin: "../../packages/plugin/main.roc",
}

import plugin.Build
import plugin.Web

# The site of the routed example under the base `/routes_tpl`: the dev server serves each
# example under its own prefix, so every URL of `Route.roc` starts with it.
build : Build
build = Build.{ web: Web.site("dist").base("/routes_tpl") }
