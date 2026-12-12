app [build] {
	pf: platform "../../../platforms/plugin/main.roc",
	plugin: "../../../packages/plugin/main.roc",
}

import plugin.Build
import plugin.Web

# RT3: the base path of the site (RT16a) is the prefix of every URL of `Route.roc`.
build : Build
build = Build.{ web: Web.site("dist").base("/docs") }
