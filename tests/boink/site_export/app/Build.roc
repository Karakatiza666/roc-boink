app [build] {
	pf: platform "../../../../platforms/plugin/main.roc",
	plugin: "../../../../packages/plugin/main.roc",
}

import plugin.Build
import plugin.Web

build : Build
build = Build.{ web: Web.site("dist").base("/site").export({ origin: "https://example.com" }) }
