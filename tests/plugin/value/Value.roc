## A plugin whose module has a value (`Data`). `Depth.val` with a line of text is the module `Depth` with that text as
## `built`, and the file `Depth.rows` for the running app. A text that starts with `bad` is a fault of the value.
import plugin.BoinkPlugin exposing [Config, Diag, Env, Input, Output, Plugin]

Value :: [].{

	plugin : Plugin({}, {})
	plugin = {
		name: "value",
		version: "1",
		configure: configure,
		transform: |_, input| Ok(module_of(input)),
	}
}

configure : {}, Env -> Try((Config, {}), Str)
configure = |_, _| Ok(({ claims: [".val"], virtual: [] }, {}))

module_of : Input -> Output
module_of = |input| {
	name = input.file.drop_suffix(".val")
	{
		kind: Roc,
		text: \\${name} :: [].{
			\\	built : Str
			\\	built = checked("${input.text.trim()}")
			\\}
			\\
			\\checked : Str -> Str
			\\checked = |text| if (text.starts_with("bad")) crash "the text (line 1) is bad" else text
			\\
		,
		runs: [],
		anchors: [],
		deps: [],
		diags: [],
		data: { name: "built", file: "${name}.rows", program: program(name), key: "1" },
	}
}

# It prints the text in hexadecimal digits.
program : Str -> Str
program = |name|
	\\app [main!] {
	\\}
	\\
	\\import ${name}
	\\
	\\digit = |n| "0123456789abcdef".to_utf8().get(n.to_u64()) ?? '0'
	\\
	\\main! = |_| {
	\\	hex = ${name}.built.to_utf8().fold([], |out, b| out.append(digit(b // 16)).append(digit(b % 16)))
	\\	echo!("\${Str.from_utf8_lossy(hex)}.")
	\\	Ok({})
	\\}
	\\
