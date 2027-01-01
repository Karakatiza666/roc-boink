## The server program of an app (`server` of `Build`): a Roc app file of the app directory, on any
## platform. boink builds it and runs it beside the web app. An app's `Build.roc` gives it as
## `Server.roc("server.roc")`; an app with no server gives nothing. It needs boink 0.0.10 or later:
## an older boink starts no server and does not say it.
##
## ```roc
## server: Server.roc("server.roc").answers(Paths(["/api"])).env([("GREETS_DB", ":memory:")])
## ```
Server :: [None, Roc({ file : Str, answers : [All, Paths(List(Str))], env : List((Str, Str)), output : Str })].{

	## No server.
	none : Server
	none = None

	## The server program `file`, a path in the app directory.
	roc : Str -> Server
	roc = |file| Roc({ file, answers: All, env: [], output: "build/server" })

	## The paths that the server answers: `All` (the default) is every path but those of boink,
	## `Paths` is only these prefixes.
	answers : Server, [All, Paths(List(Str))] -> Server
	answers = |s, a|
		match s {
			None => None
			Roc(r) => Roc({ ..r, answers: a })
		}

	## More environment variables of the server in `boink dev` and `boink test`.
	env : Server, List((Str, Str)) -> Server
	env = |s, pairs|
		match s {
			None => None
			Roc(r) => Roc({ ..r, env: pairs })
		}

	## Where `boink build` writes the server program. The default is `"build/server"`.
	output : Server, Str -> Server
	output = |s, path|
		match s {
			None => None
			Roc(r) => Roc({ ..r, output: path })
		}

	## The parts as text, for the plugin platform's `server` reply. `file` is `""` when there is no
	## server; `all` is `answers(All)`, and `paths` is empty then.
	parts : Server -> { file : Str, all : Bool, paths : List(Str), env : List({ name : Str, value : Str }), output : Str }
	parts = |s|
		match s {
			None => { file: "", all: Bool.True, paths: [], env: [], output: "" }
			Roc(r) => {
				(all, paths) =
					match r.answers {
						All => (Bool.True, [])
						Paths(p) => (Bool.False, p)
					}
				{ file: r.file, all, paths, env: r.env.map(|(name, value)| { name, value }), output: r.output }
			}
		}
}

expect Server.none.parts().file == ""
expect Server.none.output("x").answers(Paths(["/a"])).env([("A", "1")]).parts() == Server.none.parts()
expect Server.roc("server.roc").parts() == { file: "server.roc", all: Bool.True, paths: [], env: [], output: "build/server" }
expect Server.roc("s.roc").answers(Paths(["/api", "/auth"])).parts().paths == ["/api", "/auth"]
expect Server.roc("s.roc").answers(Paths(["/api"])).answers(All).parts().all
expect Server.roc("s.roc").env([("A", "1")]).output("out/s").parts() == { file: "s.roc", all: Bool.True, paths: [], env: [{ name: "A", value: "1" }], output: "out/s" }
