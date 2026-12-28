## The npm packages of an app (`npm` of `Build`), and the program that installs them: npm, pnpm, Yarn or bun.
## The program must be on PATH. boink installs the packages into `.boink/node_modules/` and starts no script of
## them. Needs boink 0.0.10 or later.
##
## ```roc
## npm: Pnpm([
## 	{ name: "uplot", version: "1.6.32" },
## 	{ name: "@fontsource/inter", version: "5.2.8" },
## ])
## ```
Npm := [None, Npm(List(Package)), Pnpm(List(Package)), Yarn(List(Package)), Bun(List(Package))].{

	## `name` is a name on the registry of npm. `version` is one exact version (`"1.6.32"`).
	Package : { name : Str, version : Str }

	## The parts as text, for the plugin platform's `npm` reply: `tool` is `npm`, `pnpm`,
	## `yarn`, `bun`, or `""` when `Build.roc` has no packages field.
	parts : Npm -> { tool : Str, list : List(Package) }
	parts = |n|
		match n {
			None => { tool: "", list: [] }
			Npm(list) => { tool: "npm", list }
			Pnpm(list) => { tool: "pnpm", list }
			Yarn(list) => { tool: "yarn", list }
			Bun(list) => { tool: "bun", list }
		}
}

expect Npm.None.parts() == { tool: "", list: [] }
expect Npm.Pnpm([{ name: "uplot", version: "1.6.32" }]).parts() == { tool: "pnpm", list: [{ name: "uplot", version: "1.6.32" }] }
expect Npm.Npm([]).parts().tool == "npm"
expect Npm.Yarn([]).parts().tool == "yarn"
expect Npm.Bun([]).parts().tool == "bun"
