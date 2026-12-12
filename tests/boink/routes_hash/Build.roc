app [build] {
	pf: platform "../../../platforms/plugin/main.roc",
	plugin: "../../../packages/plugin/main.roc",
}

import plugin.Build
import plugin.Web

# RT3: hash URLs (RT16): the prefix of every URL of `Route.roc` is `#`.
build : Build
build = Build.{ web: Web.single("app.html").urls(Hash) }
