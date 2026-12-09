## A plugin with a virtual module (PL1 P15): `Hello` has no file; `load` gives its template.
## Its `update` asks for `Hello` again when a `.up` file changes.
import plugin.BoinkPlugin exposing [Config, Diag, Env, Output, Plugin]

Virt :: [].{

	## `greeting`: the text of the paragraph of `Hello`.
	Options : { greeting : Str }

	plugin : Plugin(Options, Options)
	plugin = {
		name: "virt",
		version: "0.1.0",
		configure: |opts, _env| Ok(({ claims: [], virtual: ["Hello"] }, opts)),
		load: load,
		update: |_opts, paths| if (paths.any(|p| p.ends_with(".up"))) ["Hello"] else [],
	}
}

load : Virt.Options, Str -> Try(Output, List(Diag))
load = |opts, name|
	if name == "Hello" {
		text =
			\\<script lang="roc">
			\\import core.Ctx
			\\
			\\Model : { n : I64 }
			\\</script>
			\\
			\\<script module lang="roc">
			\\init! : Str, Ctx(Model) => Model
			\\init! = |_flags, _ctx| { n: 0 }
			\\</script>
			\\
			\\<main>
			\\	<p id="hello">GREETING</p>
			\\	<p id="count">{n}</p>
			\\</main>
			\\
		Ok({ kind: Boink, text: text.replace_each("GREETING", opts.greeting), runs: [], anchors: [], deps: [] })
	} else {
		Err([{ line: 1, col: 1, title: "NO MODULE", text: "The plugin `virt` has no module `${name}`." }])
	}

expect load({ greeting: "hi" }, "Hello").is_ok()
expect load({ greeting: "hi" }, "Other").is_err()
