## A plugin that makes files and Roc modules. A `.nums` file with lines `name = value` is a Roc
## module. Each directory of `art/` with `.raw` files gives the asset `packs/<name>.pack`, their
## bytes one after the other, and a module with its path and size: `art/yard` gives `ArtYard`. The
## module `ArtIndex` has the names of all of them.
import plugin.BoinkPlugin exposing [Batch, Config, Diag, Emitted, Env, Input, Op, Output, Plugin, Run, Tool]

Art :: [].{

	## `tool`: a program that changes the bytes of each file. `pack`: the args of `boink-pack`, which
	## does it in place of a program. `prefix`: before the name of a module. `kind`: each pack ends with `dev` in a build of
	## `boink dev`, else with `release`. `configure` gives it.
	Options : { prefix : Str, tool ?: Tool, pack ?: List(Str), kind ?: Str }

	plugin : Plugin(Options, Options)
	plugin = {
		name: "art",
		version: "1",
		configure: configure,
		transform: |_opts, input| nums(input),
		needs: |opts, batch| Ok(needs(opts, batch)),
		emit: emit,
		join: |opts, facts| Ok({ files: [], modules: [{ name: "${opts.prefix}Index", text: "${opts.prefix}Index :: [].{ names = \"${Str.join_with(facts.map(|f| f.facts), " ")}\" }\n" }] }),
	}
}

configure : Art.Options, Env -> Try((Config, Art.Options), Str)
configure = |opts, env|
	if env.?host ?? "" == "" {
		Err("boink gave no `host`.")
	} else {
		tools = match opts.?tool {
			Ok(tool) => [tool]
			Err(_) => []
		}
		Ok(({ claims: [".nums"], virtual: [], sources: { folders: ["art"], extensions: [".raw"], split: Folders }, tools }, { ..opts, kind: match (opts.?kind, env.?dev) {
			(Ok(_), Ok(dev)) => if (dev) "dev" else "release"
			_ => ""
		} }))
	}

nums : Input -> Try(Output, List(Diag))
nums = |input| {
	lines = input.text.split_on("\n")
	mod = input.file.drop_suffix(".nums")
	runs : List(Run)
	runs = lines.map_with_index(|l, k| { out_line: k.to_u32_wrap() + 2, out_col: 2, src_line: k.to_u32_wrap() + 1, src_col: 1, len: l.count_utf8_bytes().to_u32_wrap() })
	Ok({
		kind: Roc,
		text: "${mod} :: [].{\n${Str.join_with(lines.map(|l| "\t${l}"), "\n")}\n}\n",
		runs: runs.keep_if(|r| r.len > 0),
		anchors: [],
		deps: [],
		diags: if (lines.len() < 3) [{ line: 1, col: 1, title: "FEW NUMBERS", text: "The file has one number.", severity: Warning }] else [],
	})
}

needs : Art.Options, Batch -> List(Op)
needs = |opts, batch|
	match (opts.?tool, opts.?pack) {
		(Ok(tool), _) => batch.files.map(|f| { tool: tool.name, args: [], input: f.bytes })
		(_, Ok(args)) => batch.files.map(|f| { tool: "boink-pack", args, input: f.bytes })
		_ => []
	}

emit : Art.Options, Batch, List(List(U8)) -> Try(Emitted, List(Diag))
emit = |opts, batch, results| {
	parts = if (results.is_empty()) batch.files.map(|f| f.bytes) else results
	bytes = parts.fold([], |acc, b| acc.concat(b)).concat((opts.?kind ?? "").to_utf8())
	name = batch.name.split_on("/").last() ?? ""
	mod = "${opts.prefix}${name.with_ascii_uppercased()}"
	path = "packs/${name}.pack"
	empty : List(Diag)
	empty = batch.files.keep_if(|f| f.bytes.is_empty()).map(|f| { line: 1, col: 1, title: "EMPTY ART", text: "`${f.path}` is empty.", severity: Warning, file: f.path })
	if name == "bad" or batch.files.any(|f| f.bytes == "refused".to_utf8()) {
		Err([{ line: 1, col: 1, title: "BAD ART", text: "The directory `${name}` is not good.", file: (batch.files.first() ?? { path: "", bytes: [] }).path }])
	} else {
		Ok({
			files: [{ path: if (name == "up") "../up.pack" else path, bytes }],
			modules: [{ name: mod, text: "${mod} :: [].{\n\tpath = \"${path}\"\n\tsize = ${bytes.len().to_str()}\n}\n" }],
			facts: name,
			diags: empty,
		})
	}
}

expect
	match emit({ prefix: "Art" }, { name: "art/yard", files: [{ path: "art/yard/a.raw", bytes: [1, 2] }, { path: "art/yard/b.raw", bytes: [3] }] }, []) {
		Ok(out) => out.files == [{ path: "packs/yard.pack", bytes: [1, 2, 3] }] and out.modules == [{ name: "ArtYARD", text: "ArtYARD :: [].{\n\tpath = \"packs/yard.pack\"\n\tsize = 3\n}\n" }]
		Err(_) => Bool.False
	}
