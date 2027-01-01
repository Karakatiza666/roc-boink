import plugin.BoinkPlugin exposing [Batch, Config, Diag, Emitted, Env, Plugin]

## The sections `[picture.NAME]` of `scenery/*.toml`, with the numbers `near` and `blue`, are the module `Scenery`: a name
## for each picture, and `rows` with their numbers.
Moods :: [].{
	plugin : Plugin({}, {})
	plugin = { name: "moods", version: "1", configure, emit }
}

fields : List({ name : Str, high : F32, unit : Str })
fields = [{ name: "near", high: 100000, unit: "metres" }, { name: "blue", high: 1, unit: "a share" }]

configure : {}, Env -> Try((Config, {}), Str)
configure = |_, _| Ok(({ claims: [], virtual: [], sources: { folders: ["scenery"], extensions: [".toml"], split: Whole } }, {}))

Picture : { name : Str, values : List((Str, Str)) }

emit : {}, Batch, List(List(U8)) -> Try(Emitted, List(Diag))
emit = |_, batch, _| {
	var $pictures = []
	var $wrong = []
	for file in batch.files {
		var $line = 0.U32
		for text in Str.from_utf8_lossy(file.bytes).split_on("\n") {
			$line = $line + 1
			line = $line
			match (text.trim(), text.split_on(" = ")) {
				("", _) => {}
				(head, [_]) if head.starts_with("[picture.") => {
					$pictures = $pictures.append({ name: head.drop_prefix("[picture.").drop_suffix("]"), values: [] })
				}
				(_, [name, value]) =>
					match checked(name, value) {
						Ok({}) => {
							$pictures = with_value($pictures, name, value)
						}
						Err(message) => {
							$wrong = $wrong.append(wrong(file.path, line, message))
						}
					}
				_ => {
					$wrong = $wrong.append(wrong(file.path, line, "A line is `[picture.name]` or `name = value`."))
				}
			}
		}
	}
	if $wrong.is_empty() {
		made = module_of($pictures)
		Ok({ files: [], modules: [made.module], values: [made.value] })
	} else {
		Err($wrong)
	}
}

wrong : Str, U32, Str -> Diag
wrong = |file, line, text| { line, col: 1, title: "WRONG PICTURE", text, file }

checked : Str, Str -> Try({}, Str)
checked = |name, value|
	match (fields.find_first(|f| f.name == name), F32.from_str(value)) {
		(Err(_), _) => Err("`${name}` is no setting. The settings are: ${Str.join_with(fields.map(|f| f.name), ", ")}.")
		(Ok(f), Ok(n)) if n >= 0 and n <= f.high => Ok({})
		(Ok(f), _) => Err("`${name}` is ${value}. It is from 0 to ${f.high.to_str()}, ${f.unit}.")
	}

with_value : List(Picture), Str, Str -> List(Picture)
with_value = |pictures, name, value|
	match pictures {
		[.. as others, last] => others.append({ ..last, values: last.values.append((name, value)) })
		[] => []
	}

module_of : List(Picture) -> { module : { name : Str, text : Str }, value : BoinkPlugin.Value }
module_of = |pictures| {
	number = |p, field| p.values.find_last(|(name, _)| name == field.name).map_ok(|(_, value)| value) ?? "0"
	rows = Str.join_with(pictures.map(|p| Str.join_with(fields.map(|f| number(p, f)), " ")), ";")
	names = Str.join_with(pictures.map_with_index(|p, i| "\t${p.name} : U64\n\t${p.name} = ${i.to_str()}\n"), "")
	schema = Str.join_with(fields.map(|f| f.name), " ").to_utf8().fold(5381, |sum, c| (sum * 33 + c.to_u64()) % 4294967291)
	text = |value| "Scenery :: [].{\n\tschema : U64\n\tschema = ${schema.to_str()}\n\trows : Str\n\trows = \"${value}\"\n${names}}\n"
	{ module: { name: "Scenery", text: text(rows) }, value: { module: "Scenery", name: "rows", file: "Scenery.rows", schema, bytes: rows.to_utf8(), key: text("") } }
}

test_emit : Str -> Try(Emitted, List(Diag))
test_emit = |text| emit({}, { name: "", files: [{ path: "scenery/moods.toml", bytes: text.to_utf8() }] }, [])

expect {
	value : Str -> Try((Str, List(U8)), [NoValue])
	value = |text|
		match test_emit(text) {
			Ok({ values: Ok([v]), .. }) => Ok((v.key, v.bytes))
			_ => Err(NoValue)
		}
	key = |text| value(text).map_ok(|(k, _)| k)
	base = "[picture.day]\nnear = 260\nblue = 0.5\n"
	value(base).map_ok(|(_, bytes)| bytes) == Ok("260 0.5".to_utf8())
		and key("[picture.day]\nnear = 9\n") == key(base)
		and key("[picture.dusk]\nnear = 260\n") != key(base)
}

expect match test_emit("[picture.day]\n\nblue = 7\n") {
	Err([{ line: 3, text, .. }]) => text == "`blue` is 7. It is from 0 to 1, a share."
	_ => False
}
