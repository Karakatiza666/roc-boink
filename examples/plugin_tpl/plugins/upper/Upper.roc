## An example plugin: a `.up` file is boink markup. The plugin writes one comment line
## above it, `<!-- PREFIX -->` with the prefix in upper case, and copies each line of the
## file one line down, so its map has one run per line.
import plugin.BoinkPlugin exposing [Config, Diag, Env, Input, Output, Plugin, Run]

Upper :: [].{

	## `prefix`: the text of the comment line. `strict`: an empty file is an error.
	Options : { prefix : Str, strict : Bool }

	plugin : Plugin(Options, Options)
	plugin = {
		name: "upper",
		version: "0.1.0",
		configure: configure,
		transform: transform,
	}
}

configure : Upper.Options, Env -> Try((Config, Upper.Options), Str)
configure = |opts, _env|
	if opts.prefix == "" {
		Err("`prefix` is empty. Give the text of the comment line, as `prefix: \"made by upper\"`.")
	} else {
		Ok(({ claims: [".up"], virtual: [] }, opts))
	}

transform : Upper.Options, Input -> Try(Output, List(Diag))
transform = |opts, input|
	if opts.strict and input.text.trim() == "" {
		Err([{ line: 1, col: 1, title: "EMPTY FILE", text: "`${input.file}` is empty. The `upper` plugin has `strict: Bool.True`, so a `.up` file has markup." }])
	} else {
		lines = input.text.split_on("\n")
		runs : List(Run)
		runs = lines.map_with_index(|l, k| { out_line: k.to_u32_wrap() + 2, out_col: 1, src_line: k.to_u32_wrap() + 1, src_col: 1, len: l.count_utf8_bytes().to_u32_wrap() })
		Ok({ kind: Boink, text: "<!-- ${opts.prefix.with_ascii_uppercased()} -->\n${input.text}", runs: runs.keep_if(|r| r.len > 0), anchors: [], deps: [] })
	}

expect transform({ prefix: "x", strict: Bool.True }, { file: "A.up", text: " \n", deps: [] }).is_err()
expect
	match transform({ prefix: "made by", strict: Bool.False }, { file: "A.up", text: "<p>a</p>\n\n<b>c</b>", deps: [] }) {
		Ok(out) => out.text == "<!-- MADE BY -->\n<p>a</p>\n\n<b>c</b>" and out.runs == [{ out_line: 2, out_col: 1, src_line: 1, src_col: 1, len: 8 }, { out_line: 4, out_col: 1, src_line: 3, src_col: 1, len: 8 }]
		Err(_) => Bool.False
	}
