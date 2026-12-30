import Doc
import Lower
import Words

## The output of `roc check` on the modules of `.rocl` files, at the places of those files.
Report :: [].{

	## An error or a warning in a file, for a list, for JSON or for an editor. `line` and `col` count
	## from 1, `col` and `len` in bytes.
	Problem : { file : Str, line : U32, col : U32, len : U32, severity : [Error, Warning], title : Str, text : Str }

	## A file that `roc check` read. `file` is its name for the author. `Made`: its module is the
	## output of `Lower.module`, and `names` are the names of its items.
	Source : { file : Str, from : [Roc, Made({ output : Lower.Output, names : List(Str) })] }

	## A report as roc prints it. `file` is the path that roc shows.
	Told : { is_error : Bool, title : Str, file : Str, line : U32, col : U32, body : List(Str) }

	## The reports in the text that `roc check` prints.
	read : Str -> List(Told)
	read = |output| {
		var $reports = []
		var $is_inside = False
		for line in output.split_on("\n") {
			if line.starts_with("── ") {
				match header(line) {
					Ok(head) => {
						$reports = $reports.append(head)
						$is_inside = True
					}
					# The summary, or a report with no place.
					Err(_) => {
						$is_inside = False
					}
				}
			} else if $is_inside {
				$reports = $reports.update($reports.len() - 1, |r| { ..r, body: r.body.append(line.trim_end()) }) ?? []
			}
		}
		$reports
	}

	## The problems of the app's own files. `sources` has them by the paths that roc shows, as `Yard.roc`.
	##
	## A report on code that the author did not write is changed or left out:
	##
	## | Report | Problem |
	## |---|---|
	## | A constant crashed, and the message has `line N` | at line N, with the message only |
	## | Another constant crashed with the same message | none |
	## | The type of a call that `Lower` wrote is not known | none, when there is another error |
	## | An item has no `to_thing_part`, `named` or `own` | what this means for the item |
	## | A name is not in scope, and an item has it | also that a `&` is missing |
	## | A warning about a module that `Lower` wrote | none, when its place is not in the file |
	problems : List(Told), Dict(Str, Source) -> List(Problem)
	problems = |reports, sources| {
		found = reports.map(|r| placed(r, sources)).keep_oks(|p| p)
		crashes = found.keep_if(|p| p.is_at_named_line).map(|p| p.problem.text)
		once = found.keep_if(|p| p.is_at_named_line or !crashes.contains(p.message))
		has_cause = once.any(|p| p.problem.severity == Error and !p.is_unresolved)
		causes = once.keep_if(|p| !(p.is_unresolved and has_cause)).map(|p| p.problem)
		causes.fold([], |all, p| if (all.contains(p)) all else all.append(p))
	}

	## What the errors in the program of `Project.eval_text` mean for the level, or no problem when they
	## come from another error. `item`: the place of the level in its file.
	of_eval : List(Told), { file : Str, name : Str, item : { line : U32, col : U32 } } -> Try(Problem, [OtherReport])
	of_eval = |reports, level| {
		flat = Str.join_with(reports.map(|r| Str.join_with(r.body.map(Str.trim), " ")), " ")
		problem = |title, message| Ok({ file: level.file, line: level.item.line, col: level.item.col, len: 1, severity: Error, title, text: message })
		if flat.contains(".${level.name} does not exist") {
			problem("NO LEVEL", "The file has no public constant `${level.name}`.")
		} else if flat.contains("This rows method is being called on a value whose type doesn't have that method.") {
			problem("NO ROWS", "`${level.name}` has no rows. Give a constant of the type `Level.Built(..)`, such as `built = yard.build()`.")
		} else if flat.contains("requires the encoder_for method here, but the type being used doesn't have that method") or flat.contains("requires the parser_for method here, but the type being used doesn't have that method") {
			type = ((flat.split_on("which does not have a method named ").get(1) ?? "").split_on(" is: ").get(1) ?? "").split_on("Hint:").first() ?? ""
			problem(no_codec, "The type `${type.trim()}`, of the kinds, cannot be written as bytes. End its declaration with `.{ encoder_for : _ parser_for : _ }`, each on a line of its own, or use --kinds-as-text.")
		} else {
			Err(OtherReport)
		}
	}

	## The title of a kind with no codec. A program can go on without the rows then.
	no_codec : Str
	no_codec = "NO CODEC"

	## The errors of the reader as problems of the file.
	of_doc : Str, List(Doc.Error), [Error, Warning] -> List(Problem)
	of_doc = |file, errors, severity| errors.map(|e| { file, line: e.line, col: e.col, len: e.len, severity, title: e.title, text: e.text })

	## `Yard.rocl:12:3: error: TITLE`, then the text of the problem, indented.
	text : List(Problem) -> Str
	text = |list|
		Str.join_with(
			list.map(
				|p| {
					lines = p.text.split_on("\n").map(|l| if (l == "") "\n" else "\t${l}\n")
					"${p.file}:${p.line.to_str()}:${p.col.to_str()}: ${severity_name(p.severity)}: ${p.title}\n${Str.join_with(lines, "")}"
				},
			),
			"",
		)

	## `{ "errors": 1, "warnings": 0, "notes": [..], "problems": [{ "file": .., "line": .., .. }] }`.
	## `notes` say what was not checked.
	json : List(Problem), List(Str) -> Str
	json = |list, notes| {
		count = |severity| list.count_if(|p| p.severity == severity)
		problem = |p| "\n\t{\"file\": ${Words.json(p.file)}, \"line\": ${p.line.to_str()}, \"col\": ${p.col.to_str()}, \"len\": ${p.len.to_str()}, \"severity\": \"${severity_name(p.severity)}\", \"title\": ${Words.json(p.title)}, \"text\": ${Words.json(p.text)}}"
		end = if (list.is_empty()) "" else "\n"
		"{\"errors\": ${count(Error).to_str()}, \"warnings\": ${count(Warning).to_str()}, \"notes\": [${Str.join_with(notes.map(Words.json), ", ")}], \"problems\": [${Str.join_with(list.map(problem), ",")}${end}]}\n"
	}

	severity_name : [Error, Warning] -> Str
	severity_name = |s|
		match s {
			Error => "error"
			Warning => "warning"
		}
}

## `── ✗ title ─── Yard.roc:12:3`. A `●` in place of the `✗` is a warning.
header : Str -> Try(Report.Told, [NoReport])
header = |line| {
	words = line.trim_end().split_on(" ").keep_if(|w| w != "")
	parts = (words.last() ?? "").split_on(":")
	title = Str.join_with(words.drop_first(2).drop_last(1).keep_if(|w| w.replace_each("─", "") != ""), " ")
	match parts {
		[.. as path, line_text, col_text] =>
			match (U32.from_str(line_text), U32.from_str(col_text)) {
				(Ok(number), Ok(col)) => Ok({ is_error: words.get(1) != Ok("●"), title, file: Str.join_with(path, ":"), line: number, col, body: [] })
				_ => Err(NoReport)
			}
		_ => Err(NoReport)
	}
}

## `message`: the text of a constant that crashed, or `""`.
Placed : { problem : Report.Problem, is_at_named_line : Bool, is_unresolved : Bool, message : Str }

placed : Report.Told, Dict(Str, Report.Source) -> Try(Placed, [NotOurs])
placed = |r, sources| {
	severity = if (r.is_error) Error else Warning
	body = trimmed(r.body)
	message = crash_message(body)
	match sources.get(r.file) {
		Err(_) =>
			if r.is_error {
				Ok({ problem: { file: r.file, line: r.line, col: r.col, len: 1, severity, title: r.title, text: joined(body) }, is_at_named_line: False, is_unresolved: False, message })
			} else {
				Err(NotOurs)
			}
		Ok({ file, from: Roc }) => Ok({ problem: { file, line: r.line, col: r.col, len: carets(body), severity, title: r.title, text: joined(body) }, is_at_named_line: False, is_unresolved: False, message })
		Ok({ file, from: Made({ output, names }) }) => {
			run = output.runs.find_first(|x| x.out_line == r.line and x.out_col <= r.col and r.col < x.out_col + x.len)
			place = Lower.source(output, { line: r.line, col: r.col }) ?? { line: 1, col: 1 }
			named = named_line(message)
			hint = item_hint(body)
			problem = { file, line: place.line, col: place.col, len: 1, severity, title: r.title, text: joined(without_excerpt(body, output.text, r.line).concat(reference_hint(body, names))) }
			match (named, run) {
				(Ok(line), _) => {
					item = output.anchors.find_first(|a| a.src_line == line).map_ok(|a| a.src_col) ?? 1
					Ok({ problem: { ..problem, line, col: item, text: message }, is_at_named_line: True, is_unresolved: False, message })
				}
				(_, Ok(x)) => {
					left = x.len - (r.col - x.out_col)
					Ok({ problem: { ..problem, len: if (carets(body) < left) carets(body) else left }, is_at_named_line: False, is_unresolved: False, message })
				}
				_ if !r.is_error => Err(NotOurs)
				_ => Ok({ problem: { ..problem, text: hint ?? problem.text }, is_at_named_line: False, is_unresolved: joined(body).replace_each("\n", " ").contains(" never resolved to a concrete type"), message })
			}
		}
	}
}

joined : List(Str) -> Str
joined = |lines| Str.join_with(lines, "\n")

## Without the blank lines at both ends, and with one where there are more.
trimmed : List(Str) -> List(Str)
trimmed = |lines| {
	single = lines.fold([], |out, l| if (l == "" and (out.is_empty() or out.last() == Ok(""))) out else out.append(l))
	if (single.last() == Ok("")) single.drop_last(1) else single
}

## The text behind `with this message:`, or `""`. roc breaks that line anywhere when it is longer
## than 80 columns.
crash_message : List(Str) -> Str
crash_message = |body|
	match body.find_first_index(|l| l.starts_with("The crash happened ")) {
		Ok(start) => {
			told = body.drop_first(start)
			end = told.find_first_index(|l| l.ends_with("message:")) ?? told.len()
			joined(trimmed(told.drop_first(end + 1)).map(Str.trim))
		}
		Err(_) => ""
	}

## The line `line N` that a message names.
named_line : Str -> Try(U32, [NoLine])
named_line = |message| {
	after = message.replace_each("(line ", " line ").replace_each("\n", " ")
	parts = " ${after}".split_on(" line ").drop_first(1)
	numbers = parts.map(|p| U32.from_str(Str.from_utf8_lossy(p.to_utf8().keep_until(|b| b < '0' or b > '9')))).keep_oks(|n| n)
	numbers.first().map_err(|_| NoLine)
}

is_caret_line : Str -> Bool
is_caret_line = |line| line.trim() != "" and line.trim().replace_each("^", "") == ""

carets : List(Str) -> U32
carets = |body| body.find_first(is_caret_line).map_ok(|l| l.trim().count_utf8_bytes().to_u32_wrap()) ?? 1

## The body without the line of the module that it quotes, because the author does not know it.
without_excerpt : List(Str), Str, U32 -> List(Str)
without_excerpt = |body, module, number| {
	quoted = (module.split_on("\n").get((number - 1).to_u64()) ?? "").trim()
	match body.find_first_index(|l| l.trim() == quoted) {
		Ok(i) if quoted != "" => trimmed(body.take_first(i).concat(body.drop_first(i + 1).drop_first(if (body.get(i + 1).map_ok(is_caret_line) ?? False) 1 else 0)))
		_ => body
	}
}

## What a missing method of the format means: `to_thing_part`, `named` or `own`.
item_hint : List(Str) -> Try(Str, [OtherReport])
item_hint = |body| {
	flat = Str.join_with(body.map(Str.trim), " ")
	after = flat.split_on("which does not have a method named ").get(1) ?? ""
	method = after.split_on(",").first() ?? ""
	type = (after.split_on(": ").get(1) ?? "").trim().to_utf8().keep_until(|b| !is_name_byte(b))
	name = Str.from_utf8_lossy(type)
	owner = method.drop_prefix("to_").drop_suffix("_part").to_utf8()
	is_type =
		match type {
			[b, ..] => b >= 'A' and b <= 'Z'
			[] => False
		}
	if !is_type {
		Err(OtherReport)
	} else if method == "named" {
		Ok("A `${name}` cannot have a name.")
	} else if method == "own" {
		Ok("A `${name}` cannot own items. The indentation says which item owns which.")
	} else if method.starts_with("to_") and method.ends_with("_part") {
		big = owner.map_with_index(|b, i| if (i == 0 and b >= 'a' and b <= 'z') b - 32 else b)
		Ok("A `${name}` cannot be owned by a `${Str.from_utf8_lossy(big)}`. The indentation says which item owns which.")
	} else {
		Err(OtherReport)
	}
}

## An item is no variable of Roc, so its bare name is not in scope.
reference_hint : List(Str), List(Str) -> List(Str)
reference_hint = |body, names|
	match names.find_first(|n| body.contains("Nothing is named ${n} in this scope.")) {
		Ok(name) => ["", "`${name}` is an item of this file. Write `&${name}`."]
		Err(_) => []
	}

is_name_byte : U8 -> Bool
is_name_byte = |b| (b >= 'a' and b <= 'z') or (b >= 'A' and b <= 'Z') or (b >= '0' and b <= '9') or b == '_' or b == '.'

expect named_line("the thing (line 20): bad") == Ok(20) and named_line("line 13: bad") == Ok(13) and named_line("the outline 7 of line x is at line 5") == Ok(5) and named_line("the spline 7") == Err(NoLine)
expect item_hint(["The value's type, which does not have a method named to_thing_part, is:", "", "    Level(_k)"]) == Ok("A `Level` cannot be owned by a `Thing`. The indentation says which item owns which.")
expect item_hint(["The value's type, which does not have a method named paint, is:", "", "    Look"]) == Err(OtherReport)

expect {
	told = |body| [{ is_error: True, title: "missing method", file: "eval.roc", line: 33, col: 10, body }]
	level = { file: "Yard.rocl", name: "built", item: { line: 40, col: 1 } }
	title = |body| Report.of_eval(told(body), level).map_ok(|p| p.title)
	no_codec = ["A where clause requires the encoder_for method here, but the type being used", "doesn't have that method.", "", "    bytes = 1", "", "The value's type, which does not have a method named encoder_for, is:", "", "    Yard.Kind", "", "Hint: For this"]
	title(["Yard.built does not exist."]) == Ok("NO LEVEL") and title(no_codec) == Ok(Report.no_codec) and title(["Else."]) == Err(OtherReport) and Report.of_eval(told(no_codec), level).map_ok(|p| p.text.starts_with("The type `Yard.Kind`, of")) == Ok(True)
}
