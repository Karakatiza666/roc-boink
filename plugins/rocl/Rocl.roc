import plugin.BoinkPlugin exposing [Config, Diag, Env, Input, Output, Plugin]
import rocl.Doc
import rocl.Lower

Rocl :: [].{

	## `ref`: the module with the type `Ref` for the names of items, `scene.Ref` when there is none.
	## Its package is one of the app header.
	Options : { ref ?: Str }

	State : { ref : Str }

	plugin : Plugin(Options, State)
	plugin = { name: "rocl", version: "0.1.0", configure, transform }
}

configure : Rocl.Options, Env -> Try((Config, Rocl.State), Str)
configure = |options, _| {
	ref = options.?ref ?? "scene.Ref"
	if ref.split_on(".").all(is_name) {
		config : Config
		config = { claims: [".rocl"], virtual: [] }
		Ok((config, { ref: ref }))
	} else {
		Err("`ref` is `${ref}`. It is a module, such as `scene.Ref`.")
	}
}

transform : Rocl.State, Input -> Try(Output, List(Diag))
transform = |st, input| {
	file = input.file.split_on("/").last() ?? input.file
	module = file.drop_suffix(".rocl")
	if is_module(module) {
		made = Lower.module(Doc.read(input.text), { module, ref: st.ref })
		if made.errors.is_empty() {
			Ok({ kind: Roc, text: made.text, runs: made.runs, anchors: made.anchors, deps: [] })
		} else {
			Err(made.errors.map(|e| { line: e.line, col: e.col, title: e.title, text: e.text }))
		}
	} else {
		Err([{ line: 1, col: 1, title: "FILE NAME", text: "`${file}` is a Roc module, so its name is a capital letter, then letters and digits: `Yard.rocl`." }])
	}
}

is_module : Str -> Bool
is_module = |name|
	match name.to_utf8() {
		[first, ..] => first >= 'A' and first <= 'Z' and is_name(name)
		[] => False
	}

is_name : Str -> Bool
is_name = |name| name != "" and name.to_utf8().all(|c| (c >= 'a' and c <= 'z') or (c >= 'A' and c <= 'Z') or (c >= '0' and c <= '9') or c == '_')

expect is_module("Yard2") and !is_module("yard") and !is_module("Yard-2") and !is_module("")

test_input : Str, Str -> Try(Output, List(Diag))
test_input = |file, text| transform({ ref: "scene.Ref" }, { file, text, deps: [] })

expect match test_input("Yard.rocl", "a = 1\n") {
	Ok({ kind: Roc, text, deps: [], .. }) => text.contains("Yard :: [].{")
	_ => False
}

expect match test_input("Yard.rocl", "\ta = f(1)\n") {
	Err([{ line: 1, .. }, ..]) => True
	_ => False
}

expect match test_input("yard.rocl", "a = 1\n") {
	Err([{ title: "FILE NAME", .. }]) => True
	_ => False
}

expect configure({ ref: "scene.Ref x" }, { boink: "", schema: "html" }).is_err()
expect configure({}, { boink: "", schema: "html" }).is_ok()
