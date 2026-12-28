import BoinkPlugin
import Npm
import Web

## What an app's `Build.roc` gives boink. Each field is optional.
##
## `plugins`: the plugins that run on the files of the app.
##
## `npm`: the npm packages of the app and the program that installs them (`Npm`). It needs boink 0.0.10 or
## later: an older boink installs nothing and does not say it.
##
## `web`: what a web build writes (`Web`).
##
## ```roc
## build : Build
## build = Build.{
## 	npm: Pnpm([{ name: "uplot", version: "1.6.32" }]),
## 	web: Web.site("dist").base("/docs"),
## }
## ```
Build := {
	plugins : List(BoinkPlugin.Use) ?? [],
	npm : Npm ?? None,
	web : Web ?? Web.site("dist"),
}
