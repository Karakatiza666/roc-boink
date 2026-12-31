import Lex
import Words

## The Roc files that check or evaluate a `.rocl` file without its app: the module of the file, the
## modules of the app that it imports, and a header with the packages of the app. All functions are
## pure, so a program or an editor reads and writes the files itself.
Project :: [].{

	## A line of the header of an app, such as `scene: "../scene/main.roc"`.
	Dependency : { name : Str, at : Str }

	## The packages in the header of an app or a package, with the pin `roc:` and without the platform.
	dependencies : Str -> Try(List(Dependency), [NoHeader])
	dependencies = |text| {
		src = text.to_utf8()
		tokens = Words.tokens(src, 0, src.len()).keep_if(|t| t.kind != Comment)
		word = |t| Str.from_utf8_lossy(Lex.bytes(src, t))
		is_header =
			match tokens.first().map_ok(word) {
				Ok("app") | Ok("package") => True
				_ => False
			}
		is_brace = |t| t.depth == 0 and word(t) == "{"
		match tokens.find_first_index(is_brace) {
			Ok(open) if is_header => {
				inside = tokens.drop_first(open + 1).keep_until(|t| t.depth == 0).map(word)
				Ok(entries(inside, []))
			}
			_ => Err(NoHeader)
		}
	}

	## The same dependency for a header in another folder. `dir`: the absolute folder of the first one.
	absolute : Dependency, Str -> Dependency
	absolute = |d, dir| {
		# `:/` is in a URL and in a path of Windows with its drive.
		is_fixed = d.name == "roc" or d.at.starts_with("/") or d.at.contains(":/")
		if (is_fixed) d else { ..d, at: "${with_slashes(dir)}/${d.at}" }
	}

	## The modules of the app that a Roc module imports. An import of a package has a `.` in its name.
	local_imports : Str -> List(Str)
	local_imports = |roc|
		roc.split_on("\n").map(
			|line| {
				name = line.drop_prefix("import ").trim_start().to_utf8().keep_until(|b| b == ' ' or b == '\t' or b == '\r')
				is_upper =
					match name.first() {
						Ok(b) => b >= 'A' and b <= 'Z'
						Err(_) => False
					}
				if (line.starts_with("import ") and is_upper and !name.contains('.')) Ok(Str.from_utf8_lossy(name)) else Err(NoImport)
			},
		).keep_oks(|n| n)

	## The header of a package with these modules, for `roc check`.
	package_text : List(Str), List(Dependency) -> Str
	package_text = |modules, list| "package [${Str.join_with(modules, ", ")}] {\n${lines_of(list)}}\n"

	## A program with no window that prints the rows of a level as bytes in hexadecimal digits. The
	## bytes are a file of the package `save` with one section, `rows`.
	##
	## With `Typed` the kind of the game must have a codec, and only a program that knows its type can
	## read it. With `Text` each kind is the text of its value, so any program can read the rows as
	## `List(Level.Row(Str))`. `MapText` does the same for a map of `areas`, as `Areas.Rows(Str)`: a field that `map_text`
	## does not write makes all rows unreadable.
	eval_text : { module : Str, name : Str, kinds : [Typed, Text, Map(Str), MapText(Str)] }, List(Dependency) -> Str
	eval_text = |level, list| {
		rows =
			match level.kinds {
				Typed => "${level.module}.${level.name}.rows()"
				Text => "${level.module}.${level.name}.rows().map(kind_text)"
				MapText(authored) => "if (${level.module}.${level.name}.side() > 0) map_text(${level.module}.${authored}.rows()) else map_text(${level.module}.${authored}.rows())"
				# The build of the map finds its faults.
				Map(authored) => "if (${level.module}.${level.name}.side() > 0) ${level.module}.${authored}.rows() else ${level.module}.${authored}.rows()"
			}
		\\app [main!] {
		\\${lines_of(list)}}
		\\
		\\import save.Save
		\\import ${level.module}
		\\
		\\kind_text = |row| {
		\\	kind =
		\\		match row.kind {
		\\			Plain => Plain
		\\			Kind(k) => Kind(Str.inspect(k))
		\\		}
		\\	{ number: row.number, at: row.at, name: row.name, line: row.line, owner: row.owner, kind, body: row.body, look: row.look }
		\\}
		\\
		\\map_text = |m| {
		\\	area = |a| { name: a.name, line: a.line, owner: a.owner, form: a.form, kind: Str.inspect(a.kind), round: a.round, soft: a.soft, does: a.does }
		\\	{ side: m.side, below: Str.inspect(m.below), areas: m.areas.map(area) }
		\\}
		\\
		\\rows = |w, b, f| {
		\\	(a, c) = f(w.rows, b)
		\\	({ rows: a }, c)
		\\}
		\\
		\\digits = "0123456789abcdef".to_utf8()
		\\
		\\digit = |n| digits.get(n.to_u64()) ?? '0'
		\\
		\\main! = |_| {
		\\	bytes = Save.write([Save.value("rows", rows)], { rows: ${rows} })
		\\	hex = bytes.fold(List.with_capacity(2 * bytes.len()), |out, b| out.append(digit(b // 16)).append(digit(b % 16)))
		\\	echo!("\${Str.from_utf8_lossy(hex)}.")
		\\	Ok({})
		\\}
		\\
	}

	## A program that prints some items of a level: a line for each, with the bytes of a file of the package
	## `save` with the rows of the item (`Level.Part`) as in `eval_text`, and a `.` at the end. `spans_word` stands
	## where the program needs the lines of the items, such as `{ line: 8, end: 9 }, { line: 12, end: 20 }`.
	items_text : { module : Str, level : Str, spans_word : Str }, List(Dependency) -> Str
	items_text = |{ module, level, spans_word }, list|
		\\app [main!] {
		\\${lines_of(list)}}
		\\
		\\import save.Save
		\\import ${module}
		\\
		\\rows = |w, b, f| {
		\\	(a, c) = f(w.rows, b)
		\\	({ rows: a }, c)
		\\}
		\\
		\\digits = "0123456789abcdef".to_utf8()
		\\
		\\digit = |n| digits.get(n.to_u64()) ?? '0'
		\\
		\\hex = |bytes| bytes.fold(List.with_capacity(2 * bytes.len()), |out, b| out.append(digit(b // 16)).append(digit(b % 16)))
		\\
		\\main! = |_| {
		\\	parts = ${module}.${level}.build().parts([${spans_word}])
		\\	lines = parts.map(|part| Str.from_utf8_lossy(hex(Save.write([Save.value("rows", rows)], { rows: part.rows }))))
		\\	echo!("\${Str.join_with(lines, "\\n")}.")
		\\	Ok({})
		\\}
		\\

	## The bytes of hexadecimal digits before a `.`, which the output of a program that died does not have.
	## White space does not count.
	from_hex : Str -> Try(List(U8), [NotHex])
	from_hex = |text| {
		digits = text.trim().drop_suffix(".").to_utf8().keep_if(|b| b != '\n' and b != '\r' and b != ' ')
		var $out = List.with_capacity(digits.len() // 2)
		var $high = Err(NotHex)
		var $is_hex = digits.len() % 2 == 0 and text.trim().ends_with(".")
		for b in digits {
			value =
				if b >= '0' and b <= '9' {
					b - '0'
				} else if b >= 'a' and b <= 'f' {
					b - 'a' + 10
				} else {
					$is_hex = False
					0
				}
			match $high {
				Ok(high) => {
					$out = $out.append(high * 16 + value)
					$high = Err(NotHex)
				}
				Err(_) => {
					$high = Ok(value)
				}
			}
		}
		if ($is_hex) Ok($out) else Err(NotHex)
	}
}

## `name : "text"` or `name : platform "text"`, with commas between them.
entries : List(Str), List(Project.Dependency) -> List(Project.Dependency)
entries = |words, found|
	match words {
		[_, ":", "platform", _, .. as rest] => entries(rest, found)
		[name, ":", text, .. as rest] => entries(rest, found.append({ name, at: text.drop_prefix("\"").drop_suffix("\"") }))
		[_, .. as rest] => entries(rest, found)
		[] => found
	}

lines_of : List(Project.Dependency) -> Str
lines_of = |list| Str.join_with(list.map(|d| "\t${d.name}: \"${d.at}\",\n"), "")

with_slashes : Str -> Str
with_slashes = |path| path.replace_each("\\", "/")

expect {
	header = "# an app\napp [Model, main] { # why\n\tpf: platform \"../web/main.roc\",\n\tscene: \"../scene/main.roc\",\n\tx: \"https://a.b/c.tar.zst\",\n\troc: \"nightly-1\",\n}\n\nimport scene.Level\n"
	Project.dependencies(header).map_ok(|l| l.map(|d| Project.absolute(d, "/home/a"))) == Ok([
		{ name: "scene", at: "/home/a/../scene/main.roc" },
		{ name: "x", at: "https://a.b/c.tar.zst" },
		{ name: "roc", at: "nightly-1" },
	])
}
expect Project.dependencies("Yard :: [].{\n}\n") == Err(NoHeader) and Project.dependencies("") == Err(NoHeader)
expect Project.absolute({ name: "a", at: "b/main.roc" }, "C:\\game").at == "C:/game/b/main.roc"
expect Project.local_imports("import a.B\nimport Props\nimport Rules as R\nimport Keys exposing [x]\n\timport No\nimportant = 1\n") == ["Props", "Rules", "Keys"]
expect Project.from_hex("00ff\n1a.\n") == Ok([0, 255, 26]) and Project.from_hex("0.") == Err(NotHex) and Project.from_hex("0g.") == Err(NotHex)
