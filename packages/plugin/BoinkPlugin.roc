## The API of a Roc boink plugin: a plugin module exports one `Plugin(opts, st)` record.
## Every hook is pure: input in, `Try` out. A plugin cannot read files, use the network or
## start processes; boink gives it the bytes it needs.
##
## | Hook | Input | Makes |
## |---|---|---|
## | `transform` | the text of one claimed file | the module of that file |
## | `load` | the name of a virtual module | that module |
## | `emit` | the bytes of a batch of source files | files and Roc modules |
BoinkPlugin :: [].{

	## A message at a place of a file (1-based line and column). `file` is a path from the app
	## directory. With none or `""`, it is the claimed file. A `Warning` does not stop the build.
	## A message with no `severity` is an `Error`, which stops it also in the `diags` of an output.
	Diag : { line : U32, col : U32, title : Str, text : Str, severity ?: [Error, Warning], file ?: Str }

	## One copied run: output position, input position, length (map v2).
	Run : { out_line : U32, out_col : U32, src_line : U32, src_col : U32, len : U32 }

	## A place in the output that the plugin wrote (a tag, an escape), and the input position
	## it comes from: boink maps a position that no run covers to the last anchor at or
	## before it (map v2).
	Anchor : { out_line : U32, out_col : U32, src_line : U32, src_col : U32 }

	## What `transform` and `load` give: the text of a template (`Boink`) or of a Roc module
	## (`Roc`). The app directory cannot have a `.roc` file with the name of a `Roc` module.
	## `diags`: the warnings of a file that is good.
	Output : { kind : [Boink, Roc], text : Str, runs : List(Run), anchors : List(Anchor), deps : List(Str), diags ?: List(Diag), data ?: Data }

	## A value of a `Roc` module that a running app can take as a file, such as the rows of a level or of a table.
	## When a change in `boink dev` is only in this value, boink runs `program` in place of a build.
	##
	## `name`: the value (`built`). The app names it at one place (`Yard.built`), and has the text
	## `"Yard.rows"` of `file` in its code. `file`: the path of the bytes, from the asset
	## directory. It is empty after each build. `program`: an app with an empty header (`app [main!] {`,
	## a new line, `}`) that prints the bytes in hexadecimal digits, and `.` at the end. boink writes the packages
	## of the app into the header. `key`: the part of the module that reaches the app beside the value,
	## such as its types. Another `key` needs a build.
	##
	## `quick`: a second file, for a change of numbers that the plugin can give with no run of `program`.
	## The app takes `text` after the bytes of `file`. The `key` of `quick` is all of the source but these numbers.
	## With another one, `program` runs, and the second file is empty.
	##
	## `items`: the module in pieces, for a value that is a list of independent items. boink keeps the bytes of each
	## item, and compiles only the changed ones. With any problem it runs `program`. The app must also take the file
	## that `items` gives (`Items`).
	##
	## `names`: the part of the module that only `Yard.names` shows, the names of the items. When it changes, a build runs
	## only if a module of the app reads `Yard.names`.
	Data : { name : Str, file : Str, program : Str, key : Str, quick ?: { file : Str, text : Str, key : Str }, items ?: Items, names ?: Str }

	## A module as pieces. All pieces in order, with a line end after each, are the module.
	##
	## | `kind` | The piece |
	## |---|---|
	## | `Always` | stands in each module |
	## | `Part` | a definition. `needs` of an item says whether the item reads it |
	## | `Item` | one item. A module can have some of them |
	##
	## `needs`: the numbers of the parts that decide the bytes of the item. The bytes depend on nothing else but the
	## `Always` pieces, the modules that the module imports and the packages. An item counts its lines from the variable
	## `line_name`, which boink sets before it, so the text and the bytes stay when the item only moves. `line`, `end`: its lines
	## in the file, up to before `end`.
	##
	## `program` is as in `Data`. It prints the bytes of each item on a line, in hexadecimal digits, and `.` at the end. boink writes
	## the lines of the items over `spans_word`: `{ line: 8, end: 9 }, { line: 12, end: 20 }`.
	##
	## The app gets a file with all items: `BITM1`, their number, and for each its line, the
	## number of its bytes and its bytes. The numbers have 4 bytes, the lowest first.
	Items : { program : Str, spans_word : Str, line_name : Str, pieces : List({ kind : [Always, Part, Item], text : Str, needs : List(U64), line : U64, end : U64 }) }

	## What `configure` gives besides the state: the extensions the plugin claims (`.md`)
	## and the modules with no file that it makes. It gets the files beside the app file with
	## these extensions. `folders`: also those in these directories of the app (`content`) and
	## their subdirectories, where the module name is the path in the folder:
	## `content/web/getting-started.md` is `WebGettingStarted`. `sources`: the files that `emit`
	## gets. `tools`: the programs that `needs` can name.
	Config : { claims : List(Str), virtual : List(Str), folders ?: List(Str), sources ?: Sources, tools ?: List(Tool) }

	## The files with these extensions (`.glb`) in these directories of the app and their
	## subdirectories. They make no module of their own. `split` says what one call of `emit`
	## gets, and only the batches with a change run again:
	##
	## | `split` | A batch | Its name |
	## |---|---|---|
	## | `Whole` | all files, also when there are none | `""` |
	## | `Folders` | each directory directly in a folder with all below it, and the files directly in the folder | the path of the directory (`art/yard`) |
	## | `Files` | each file | its path |
	Sources : { folders : List(Str), extensions : List(Str), split : [Whole, Folders, Files] }

	## A program that boink runs for the plugin, such as an encoder. `path` is from the app
	## directory. boink runs it only when its file has this `sha256` and `Build.roc` has the hash
	## in its text, so the plugin takes both from its options, and the app decides.
	Tool : { name : Str, path : Str, sha256 : Str }

	## Facts boink passes to `configure`: its version, the schema (`html`, `dvui`) and the
	## system that it runs on, to choose a `Tool`: `x64musl`, `arm64musl`, `x64mac`, `arm64mac`
	## or `x64win`. `dev`: a build of `boink dev`, where a file that changes alone loads faster. boink always gives `host` and
	## `dev`.
	Env : { boink : Str, schema : Str, host ?: Str, dev ?: Bool }

	## A file as boink gives it: its path from the app directory, its bytes, and the bytes of
	## its deps.
	Input : { file : Str, text : Str, deps : List({ path : Str, text : Str }) }

	## A file as bytes. A path that a plugin gets is from the app directory. A path that it gives
	## is the path at run time, from the asset directory: `packs/yard.pack`.
	File : { path : Str, bytes : List(U8) }

	## The source files of one call, sorted by path (`Sources`).
	Batch : { name : Str, files : List(File) }

	## One run of a tool: `PROGRAM ARGS.. IN OUT`. `IN` is a file with `input`, and the program
	## writes `OUT`. boink keeps the result until the program, `args` or `input` change.
	##
	## The tool `boink-pack` is there with no entry in `tools`: the encoders for asset packs. The
	## first of `args` is the kind. The table of hostlib/pack/tool.zig has the kinds and the form
	## of their input. In `boink dev` they take less time, and their output is larger.
	##
	## The tool `boink-sound` is there too: the Opus encoder for sounds. `args` is the quality:
	## `low`, `normal`, `high` or `exact`. boink downloads the program at its first run.
	Op : { tool : Str, args : List(Str), input : List(U8) }

	## What `emit` and `join` give. `files`: the assets of the app. `modules`: Roc modules, by name
	## (`Props`). `facts`: what `join` gets of this batch. `diags`: warnings. `values`: at
	## most one for each of `modules`.
	Emitted : { files : List(File), modules : List({ name : Str, text : Str }), facts ?: Str, diags ?: List(Diag), values ?: List(Value) }

	## A value of a module of `emit`, such as the numbers of a picture. When a change in `boink dev` is only
	## in this value, the running app gets `bytes`, and no build runs. It is as `Data`, but the plugin has
	## the bytes itself.
	##
	## `module`: its name (`Scenery`). `name`: the value in it (`rows`). The app names it at one place (`Scenery.rows`), and has the
	## text `"Scenery.rows"` of `file` in its code. `file`: the path of the bytes, a name with no `/`. It is empty after each
	## build. `key`: all of the module that the app can see but this value, such as its types and
	## the names of the pictures. Another `key` needs a build.
	##
	## `taken`: a text of the app that says the same as `"Scenery.rows"`, such as `scenery: Scenery.game` for `Kit`, which
	## takes the file itself.
	##
	## `schema`: a hash of the form of `bytes`. The module has the same number, so an app with another
	## form does not read the file. boink writes it before the bytes, in 8 bytes, the lowest first
	## (`DevMode.watch_value!`, `DevMode.value`).
	Value : { module : Str, name : Str, file : Str, schema : U64, bytes : List(U8), key : Str, taken ?: Str }

	## The plugin object.
	##
	## For each batch of the sources: `needs` names the runs of tools, then `emit` gets the same
	## batch and the output of each run, in order. Last, `join` gets the facts of all batches,
	## sorted by name: for a module or an index of all of them. `needs` and `join` are optional.
	##
	## `opts` is the plugin's own options type; `st` is its state.
	Plugin(opts, st) : {
		name : Str,
		version : Str,
		configure : opts, Env -> Try((Config, st), Str),
		transform ?: st, Input -> Try(Output, List(Diag)),
		load ?: st, Str -> Try(Output, List(Diag)),
		update ?: st, List(Str) -> List(Str),
		needs ?: st, Batch -> Try(List(Op), List(Diag)),
		emit ?: st, Batch, List(List(U8)) -> Try(Emitted, List(Diag)),
		join ?: st, List({ name : Str, facts : Str }) -> Try(Emitted, List(Diag)),
	}

	## A plugin with its state, after `configure`: closures over `st`, one type for all plugins.
	## `hooks` says which of the optional hooks of `emit` the plugin has.
	Started : {
		name : Str,
		version : Str,
		config : Config,
		transform : Input -> Try(Output, List(Diag)),
		load : Str -> Try(Output, List(Diag)),
		update : List(Str) -> List(Str),
		needs : Batch -> Try(List(Op), List(Diag)),
		emit : Batch, List(List(U8)) -> Try(Emitted, List(Diag)),
		join : List({ name : Str, facts : Str }) -> Try(Emitted, List(Diag)),
		hooks : { needs : Bool, emit : Bool, join : Bool },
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
	no_hook : Str -> List(BoinkPlugin.Diag)
	no_hook = |file| [{ line: 1, col: 1, title: "NO HOOK", text: "The plugin `${p.name}` has no hook for `${file}`." }]
	Ok({
		name: p.name,
		version: p.version,
		config,
		transform: |input|
			match p.?transform {
				Ok(f) => f(st, input)
				Err(_) => Err(no_hook(input.file))
			},
		load: |m|
			match p.?load {
				Ok(f) => f(st, m)
				Err(_) => Err(no_hook(m))
			},
		update: |paths|
			match p.?update {
				Ok(f) => f(st, paths)
				Err(_) => []
			},
		needs: |batch|
			match p.?needs {
				Ok(f) => f(st, batch)
				Err(_) => Ok([])
			},
		emit: |batch, results|
			match p.?emit {
				Ok(f) => f(st, batch, results)
				Err(_) => Err(no_hook(batch.name))
			},
		join: |facts|
			match p.?join {
				Ok(f) => f(st, facts)
				Err(_) => Err(no_hook("join"))
			},
		hooks: { needs: p.?needs.is_ok(), emit: p.?emit.is_ok(), join: p.?join.is_ok() },
	})
}
