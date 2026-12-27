## The API of a Roc boink plugin: a plugin module exports one `Plugin(opts, st)` record.
## Every hook is pure: input in, `Try` out. A plugin cannot read files, use the network or
## start processes; boink gives it the bytes it needs.
BoinkPlugin :: [].{

	## A message at a place of the input file (1-based line and column).
	Diag : { line : U32, col : U32, title : Str, text : Str }

	## One copied run: output position, input position, length (map v2).
	Run : { out_line : U32, out_col : U32, src_line : U32, src_col : U32, len : U32 }

	## A place in the output that the plugin wrote (a tag, an escape), and the input position
	## it comes from: boink maps a position that no run covers to the last anchor at or
	## before it (map v2).
	Anchor : { out_line : U32, out_col : U32, src_line : U32, src_col : U32 }

	## What `transform` and `load` give. Version 1: boink takes `Boink` output only.
	Output : { kind : [Boink, Roc], text : Str, runs : List(Run), anchors : List(Anchor), deps : List(Str) }

	## What `configure` gives besides the state: the extensions the plugin claims (`.md`)
	## and the modules with no file that it makes. It gets the files beside the app file with
	## these extensions. `folders`: also those in these directories of the app (`content`) and
	## their subdirectories, where the module name is the path in the folder:
	## `content/web/getting-started.md` is `WebGettingStarted`.
	Config : { claims : List(Str), virtual : List(Str), folders ?: List(Str) }

	## Facts boink passes to `configure`: its version and the schema (`html`, `dvui`).
	Env : { boink : Str, schema : Str }

	## A file as boink gives it: its path from the app directory, its bytes, and the bytes of
	## its deps.
	Input : { file : Str, text : Str, deps : List({ path : Str, text : Str }) }

	## The plugin object. `opts` is the plugin's own options type; `st` is its state.
	Plugin(opts, st) : {
		name : Str,
		version : Str,
		configure : opts, Env -> Try((Config, st), Str),
		transform ?: st, Input -> Try(Output, List(Diag)),
		load ?: st, Str -> Try(Output, List(Diag)),
		update ?: st, List(Str) -> List(Str),
	}

	## A plugin with its state, after `configure`: closures over `st`, one type for all plugins.
	Started : {
		name : Str,
		version : Str,
		config : Config,
		transform : Input -> Try(Output, List(Diag)),
		load : Str -> Try(Output, List(Diag)),
		update : List(Str) -> List(Str),
	}

	## A plugin before `configure`, with its options applied. The options are the plugin's
	## own type, so roc checks the options of `Build.roc` against it.
	Use : [
		Roc({ name : Str, start : Env -> Try(Started, Str) }),
		Builtin({ name : Str, options : List(Opt) }),
		Exe({ name : Str, path : Str, sha256 : Str, options : List(Opt) }),
	]

	## An option of a built-in or an `Exe` plugin, sent as text.
	Opt : [Str(Str, Str), Num(Str, I64), Bool(Str, Bool)]

	## The one call a `Build.roc` makes for a Roc plugin.
	use : Plugin(opts, st), opts -> Use
	use = |p, opts| Roc({ name: p.name, start: |env| start(p, opts, env) })
}

start : BoinkPlugin.Plugin(opts, st), opts, BoinkPlugin.Env -> Try(BoinkPlugin.Started, Str)
start = |p, opts, env| {
	(config, st) = (p.configure)(opts, env)?
	none = |file| Err([{ line: 1, col: 1, title: "NO HOOK", text: "The plugin `${p.name}` has no hook for `${file}`." }])
	Ok({
		name: p.name,
		version: p.version,
		config,
		transform: |input|
			match p.?transform {
				Ok(f) => f(st, input)
				Err(_) => none(input.file)
			},
		load: |m|
			match p.?load {
				Ok(f) => f(st, m)
				Err(_) => none(m)
			},
		update: |paths|
			match p.?update {
				Ok(f) => f(st, paths)
				Err(_) => []
			},
	})
}
