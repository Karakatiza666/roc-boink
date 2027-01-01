import Doc
import Lint
import Lower
import Report
import Tree

## The modules of an app that roc needs to check or to run a `.rocl` file, and what roc's reports about
## them say to the author. The caller reads the files and runs roc, so the program `rocl` and an editor
## with unsaved text can both use it.
Modules :: [].{

	## A module of the app. `roc`: its text for roc.
	Module : { name : Str, roc : Str, source : Report.Source, doc : [NoDoc, Doc(Doc)] }

	## The result of a run of roc. `text`: all that it printed.
	Output(r) : { text : Str, is_crash : Bool, ..r }

	## The name of the module of a file, whose folders have a `/`.
	name_of : Str -> Str
	name_of = |file| (file.split_on("/").last() ?? file).drop_suffix(".rocl")

	rocl : { ref : Str, name : Str, file : Str }, Str -> Module
	rocl = |{ ref, name, file }, text| {
		doc = Doc.read(text)
		output = Lower.module(doc, { module: name, ref })
		{ name, roc: output.text, source: { file, from: Made({ output, names: Doc.sorted_names(doc) }) }, doc: Doc(doc) }
	}

	roc : { name : Str, file : Str }, Str -> Module
	roc = |{ name, file }, text| { name, roc: text, source: { file, from: Roc }, doc: NoDoc }

	## The errors of the format in all `.rocl` files, and the warnings in the first one.
	own_problems : List(Module) -> List(Report.Problem)
	own_problems = |modules| {
		docs = modules.map(
			|m|
				match m.doc {
					Doc(doc) => Ok({ module: m.name, doc })
					NoDoc => Err(NoDoc)
				},
		).keep_oks(|d| d)
		errors = modules.map(
			|m|
				match m.source.from {
					Made({ output, .. }) => Report.of_doc(m.source.file, output.errors, Error)
					Roc => []
				},
		).fold([], List.concat)
		warnings =
			match (docs.first(), modules.first()) {
				(Ok(first), Ok(m)) => Report.of_doc(m.source.file, Lint.warnings(first.doc, docs.drop_first(1)), Warning)
				_ => []
			}
		errors.concat(warnings)
	}

	## The errors of the app's files, else what the errors in the program of `Project.eval_text` mean.
	## `name`: the constant with the level. `eval.roc` is the file name of that program.
	eval_problems : List(Module), Str, Str, Output(r) -> List(Report.Problem)
	eval_problems = |modules, file, name, output| {
		(generated, own) = reports_of(output.text).keep_if(|r| r.is_error).fold(([], []), |(a, b), r| if (r.file == "eval.roc") (a.append(r), b) else (a, b.append(r)))
		item =
			match modules.first().map_ok(|m| m.doc) {
				Ok(Doc(doc)) => place_of(doc, name)
				_ => { line: 1, col: 1 }
			}
		match Report.of_eval(generated, { file, name, item }) {
			Ok(problem) if own.is_empty() => [problem]
			_ => {
				problems = told_problems(modules, file, output).keep_if(|p| p.severity == Error)
				in_files = problems.keep_if(|p| p.file != "eval.roc")
				if (!in_files.is_empty()) in_files else if (!problems.is_empty()) problems else [{ file, line: 1, col: 1, len: 1, severity: Error, title: "NO ROWS", text: printed(output.text) }]
			}
		}
	}

	## The reports of `roc check` at the places of the app's files, and an error when the check has no end or
	## when its errors are not in the reports.
	check_problems : List(Module), Str, Output(r) -> List(Report.Problem)
	check_problems = |modules, file, output| {
		problems = told_problems(modules, file, output)
		has_error = problems.any(|p| p.severity == Error)
		fault = |title, message| problems.append({ file, line: 1, col: 1, len: 1, severity: Error, title, text: message })
		match error_count(output.text) {
			_ if output.is_crash => problems
			Ok(count) if count > 0 and !has_error => fault("ROC", printed(output.text))
			Ok(_) => problems
			# An error with no place, such as a file that is not there.
			Err(NoSummary) if problems.any(|p| p.title == "ROC") => problems
			Err(NoSummary) => fault("ROC STOPPED", "The compiler stopped before the end of its check, so this file can have more errors.\n\n${printed(output.text)}")
		}
	}

	## The number of errors in the last line of `roc check`. With no such line roc did not end its check.
	error_count : Str -> Try(U64, [NoSummary])
	error_count = |text| {
		counts = text.split_on("\n").map(
			|line|
				match line.split_on(" ") {
					["No", "errors", "found", ..] => Ok(0)
					["──", errors, "error", "and", _, "warning", ..] | ["──", errors, "error", "and", _, "warnings", ..] | ["──", errors, "errors", "and", _, "warning", ..] | ["──", errors, "errors", "and", _, "warnings", ..] => U64.from_str(errors)
					_ => Err(BadNumStr)
				},
		)
		counts.keep_oks(|n| n).last().map_err(|_| NoSummary)
	}

	## The reports of roc at the places of the app's files.
	told_problems : List(Module), Str, Output(r) -> List(Report.Problem)
	told_problems = |modules, file, output| {
		sources = modules.fold(Dict.empty(), |d, m| d.insert("${m.name}.roc", m.source))
		reports = reports_of(output.text)
		if output.is_crash {
			[{ file, line: 1, col: 1, len: 1, severity: Error, title: "ROC CRASHED", text: printed(output.text) }]
		} else if reports.is_empty() and output.text.contains("── ✗") {
			[{ file, line: 1, col: 1, len: 1, severity: Error, title: "ROC", text: output.text.trim() }]
		} else {
			Report.problems(reports, sources)
		}
	}

	## Whether the compiler crashed, from its exit code and what it printed.
	is_crash : [Exited(I32), Signaled], Str -> Bool
	is_crash = |status, text|
		match status {
			Exited(code) => code > 2 or text.contains("in the Roc compiler")
			Signaled => True
		}
}

## What roc printed, without the long line of rows that a crash cut.
printed : Str -> Str
printed = |text| {
	is_digit = |b| (b >= '0' and b <= '9') or (b >= 'a' and b <= 'f')
	kept = Str.join_with(text.split_on("\n").keep_if(|line| line.count_utf8_bytes() <= 80 or !line.to_utf8().all(is_digit)), "\n").trim()
	if (kept == "") "The compiler printed nothing." else kept
}

# `roc eval.roc` writes `./Yard.roc` for a file beside it, and `roc check` writes `Yard.roc`.
reports_of = |text| Report.read(text).map(|r| { ..r, file: r.file.drop_prefix("./") })

## The place of the constant `name`, or the start of the file.
place_of : Doc, Str -> { line : U32, col : U32 }
place_of = |doc, name|
	Tree.rows(doc).find_first(|r| r.kind == "definition" and r.name == name).map_ok(|r| { line: r.line.to_u32_wrap(), col: 1 }) ?? { line: 1, col: 1 }

# An error of `roc eval.roc` in the module of a level is at its line of the .rocl file.
expect {
	text = "import scene.Level\nimport scene.Thing\n\nyard : Level({})\nyard = Level.new({})\n\tbench = Thing.new({}).att(1, 0, 0)\n"
	m = Modules.rocl({ ref: "scene.Ref", name: "Yard", file: "a/Yard.rocl" }, text)
	line = m.roc.split_on("\n").find_first_index(|l| l.contains(".att(")) ?? 0
	col = (m.roc.split_on("\n").get(line) ?? "").split_on("att(").first().map_ok(|b| b.count_utf8_bytes() + 1) ?? 0
	at = |file| "── ✗ missing method ── ${file}:${(line + 1).to_str()}:${col.to_str()}\n\nThis att method is being called on a value whose type doesn't have that method.\n\n"
	found = |file| Modules.eval_problems([m], "a/Yard.rocl", "yard.build()", { text: at(file), is_crash: False }).map(|p| (p.file, p.line, p.col, p.title))
	found("./Yard.roc") == [("a/Yard.rocl", 6, 24, "missing method")] and found("Yard.roc") == found("./Yard.roc")
}

expect Modules.error_count("No errors found in 8ms for main.roc\n") == Ok(0) and Modules.error_count("── 12 errors and 1 warning ─── main.roc\n") == Ok(12) and Modules.error_count("── 1 error and 0 warnings ─── main.roc") == Ok(1)
expect ["", "── ✗ unknown flag ───\n", "── 1 err", "Failed to check main.roc: SystemResources\n"].all(|text| Modules.error_count(text) == Err(NoSummary))

# A check with no end is an error, also after good reports.
expect {
	titles = |text, is_crash| Modules.check_problems([], "a/Yard.rocl", { text, is_crash }).map(|p| p.title)
	report = "── ✗ type mismatch ─── main.roc:1:1\n\nBad.\n"
	summary = "── 1 error and 0 warnings ─── main.roc\n"
	titles("", False) == ["ROC STOPPED"]
		and titles(report, False) == ["type mismatch", "ROC STOPPED"]
		and titles("${report}\n${summary}", False) == ["type mismatch"]
		and titles(summary, False) == ["ROC"]
		and titles("── ✗ unknown flag ───\n", False) == ["ROC"]
		and titles("No errors found in 8ms\n", False) == []
		and titles("No errors found in 8ms\n", True) == ["ROC CRASHED"]
}
