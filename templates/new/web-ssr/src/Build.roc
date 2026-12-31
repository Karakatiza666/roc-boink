app [build] {
	pf: platform "{{roc-boink-plugin}}",
	plugin: "{{roc-boink-plugin-api}}",
}

import plugin.Build
import plugin.Server

# `boink dev` builds and runs server.roc, and `boink build` writes it to build/server.
build : Build
build = Build.{
	server: Server.roc("server.roc"),
}
