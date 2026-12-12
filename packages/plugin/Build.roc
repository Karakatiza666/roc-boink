import BoinkPlugin
import Web

## What an app's `Build.roc` gives boink: the plugins that run on its files, and what a web
## build writes. Both are optional.
##
## ```roc
## build : Build
## build = Build.{ web: Web.site("dist").base("/docs") }
## ```
Build := {
	plugins : List(BoinkPlugin.Use) ?? [],
	web : Web ?? Web.site("dist"),
}
