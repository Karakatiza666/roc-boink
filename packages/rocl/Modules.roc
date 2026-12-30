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
		(generated, own) = Report.read(output.text).keep_if(|r| r.is_error).fold(([], []), |(a, b), r| if (r.file == "eval.roc") (a.append(r), b) else (a, b.append(r)))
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
				if (!in_files.is_empty()) in_files else if (!problems.is_empty()) problems else [{ file, line: 1, col: 1, len: 1, severity: Error, title: "NO ROWS", text: output.text.trim() }]
			}
		}
	}

	## The reports of roc at the places of the app's files.
	told_problems : List(Module), Str, Output(r) -> List(Report.Problem)
	told_problems = |modules, file, output| {
		sources = modules.fold(Dict.empty(), |d, m| d.insert("${m.name}.roc", m.source))
		reports = Report.read(output.text)
		if output.is_crash {
			[{ file, line: 1, col: 1, len: 1, severity: Error, title: "ROC CRASHED", text: output.text.trim() }]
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

## The place of the constant `name`, or the start of the file.
place_of : Doc, Str -> { line : U32, col : U32 }
place_of = |doc, name|
	Tree.rows(doc).find_first(|r| r.kind == "definition" and r.name == name).map_ok(|r| { line: r.line.to_u32_wrap(), col: 1 }) ?? { line: 1, col: 1 }
