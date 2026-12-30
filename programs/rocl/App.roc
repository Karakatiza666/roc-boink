import pf.Cmd
import pf.OsStr
import pf.Path
import rocl.Doc
import rocl.Lint
import rocl.Lower
import rocl.Project
import rocl.Report
import rocl.Tree

## `roc check` and the evaluation of a `.rocl` file in the app that it belongs to.
##
## The Roc files go to `.boink/rocl/` of the app: the file and the modules of the app that it
## imports, with a header that names the packages of the app and not its platform. So the check needs no
## window, no host and no `boink`.
App :: [].{

	## `app`: the file with the header, `""` for the one beside the `.rocl` file.
	Options : { app : Str, ref : Str, roc : Str, packages : List(Project.Dependency) }

	path : Str -> Path
	path = |text| Path.from_os_str(OsStr.from_str(text))

	## The problems of a file, and what was not checked.
	check! : Options, Str, Str => { problems : List(Report.Problem), notes : List(Str) }
	check! = |o, file, text| {
		dir = folder!(file)
		modules = collect!(o, dir, file, text)
		problems = own_problems(modules)
		if problems.any(|p| p.severity == Error) {
			{ problems, notes: ["${file}: roc did not check this file, because the format has errors"] }
		} else {
			match dependencies!(o, dir) {
				Err(NoApp(why)) => { problems, notes: ["${file}: only the format was checked: ${why}"] }
				Ok(list) => {
					names = modules.map(|m| m.name)
					match write!(work(dir), modules.map(|m| { file: "${m.name}.roc", text: m.roc }).append({ file: "main.roc", text: Project.package_text(names, list) })) {
						Err(NotWritten(why)) => { problems, notes: ["${file}: only the format was checked: ${why}"] }
						Ok({}) =>
							match run_roc!(o.roc, work(dir), ["--no-color", "check", "main.roc"]) {
								Err(NoRoc(why)) => { problems, notes: ["${file}: only the format was checked: ${why}"] }
								Ok(output) => { problems: problems.concat(told_problems(modules, file, output)), notes: [] }
							}
					}
				}
			}
		}
	}

	## The rows of the level `name` of a file, as bytes of the package `save`.
	eval! : Options, Str, Str, { name : Str, kinds : [Typed, Text] } => Try(List(U8), [Stopped(Str), Faulty(List(Report.Problem))])
	eval! = |o, file, text, level| {
		dir = folder!(file)
		modules = collect!(o, dir, file, text)
		problems = own_problems(modules).keep_if(|p| p.severity == Error)
		if !problems.is_empty() {
			Err(Faulty(problems))
		} else {
			match dependencies!(o, dir) {
				Err(NoApp(why)) => Err(Stopped(why))
				Ok(list) if !list.any(|d| d.name == "save") => Err(Stopped("eval needs the package `save` of rocconstein, and the header of the app does not have it. Add it there, or give --package save=PATH"))
				Ok(list) => {
					module = module_name(file)
					program = Project.eval_text({ module, name: level.name, kinds: level.kinds }, list)
					match write!(work(dir), modules.map(|m| { file: "${m.name}.roc", text: m.roc }).append({ file: "eval.roc", text: program })) {
						Err(NotWritten(why)) => Err(Stopped(why))
						Ok({}) =>
							match run_roc!(o.roc, work(dir), ["--no-color", "eval.roc"]) {
								Err(NoRoc(why)) => Err(Stopped(why))
								Ok(output) =>
									match Project.from_hex(output.stdout) {
										Ok(bytes) if !bytes.is_empty() => Ok(bytes)
										_ => Err(Faulty(eval_problems(modules, file, level.name, output)))
									}
							}
					}
				}
			}
		}
	}
}

## A module of the app. `roc`: its text for roc.
Module : { name : Str, roc : Str, source : Report.Source, doc : [NoDoc, Doc(Doc)] }

slashed : Str -> Str
slashed = |text| text.replace_each("\\", "/")

last_part : Str -> Str
last_part = |file| slashed(file).split_on("/").last() ?? file

module_name : Str -> Str
module_name = |file| last_part(file).drop_suffix(".rocl")

work : Str -> Str
work = |dir| "${dir}/.boink/rocl"

## The absolute folder of a file.
folder! : Str => Str
folder! = |file| {
	whole = slashed(Path.absolute!(App.path(file)).map_ok(Path.display) ?? file)
	Str.join_with(whole.split_on("/").drop_last(1), "/")
}

read_text! : Str => Try(Str, [NotRead])
read_text! = |file| Path.read_bytes!(App.path(file)).map_ok(Str.from_utf8_lossy).map_err(|_| NotRead)

## The file and all modules of its app that it imports, directly or not. A module that is in none of
## the folders is left out, and roc reports the import.
collect! : App.Options, Str, Str, Str => List(Module)
collect! = |o, dir, file, text| {
	# The names that the author sees: beside `levels/Yard.rocl` as `levels/Rules.roc`.
	shown_dir = slashed(file).drop_suffix(last_part(file))
	var $modules = [rocl_module(o.ref, module_name(file), file, text)]
	var $next = 0
	while $next < $modules.len() {
		roc = $modules.get($next).map_ok(|m| m.roc) ?? ""
		for name in Project.local_imports(roc) {
			known = $modules.map(|m| m.name)
			if !known.contains(name) {
				match find_module!(o.ref, dir, shown_dir, name) {
					Ok(module) => {
						$modules = $modules.append(module)
					}
					Err(NotRead) => {}
				}
			}
		}
		$next = $next + 1
	}
	$modules
}

## `NAME.rocl` or `NAME.roc` beside the file, else the module that a plugin made in the last `boink check`.
find_module! : Str, Str, Str, Str => Try(Module, [NotRead])
find_module! = |ref, dir, shown_dir, name|
	match read_text!("${dir}/${name}.rocl") {
		Ok(text) => Ok(rocl_module(ref, name, "${shown_dir}${name}.rocl", text))
		Err(_) =>
			match read_text!("${dir}/${name}.roc") {
				Ok(text) => Ok({ name, roc: text, source: { file: "${shown_dir}${name}.roc", from: Roc }, doc: NoDoc })
				Err(_) => read_text!("${dir}/.boink/app/${name}.roc").map_ok(|text| { name, roc: text, source: { file: "${shown_dir}.boink/app/${name}.roc", from: Roc }, doc: NoDoc })
			}
	}

rocl_module : Str, Str, Str, Str -> Module
rocl_module = |ref, name, file, text| {
	doc = Doc.read(text)
	output = Lower.module(doc, { module: name, ref })
	{ name, roc: output.text, source: { file, from: Made({ output, names: Doc.sorted_names(doc) }) }, doc: Doc(doc) }
}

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

## The packages of the header, with the paths from the folder of the work files.
dependencies! : App.Options, Str => Try(List(Project.Dependency), [NoApp(Str)])
dependencies! = |o, dir| {
	found = if (o.app == "") header_beside!(dir) else header_of!(o.app)
	match found {
		Ok(list) => {
			cwd = folder!("x")
			more = o.packages.map(|d| Project.absolute(d, cwd))
			names = more.map(|d| d.name)
			Ok(list.keep_if(|d| !names.contains(d.name)).concat(more))
		}
		Err(_) if o.app != "" => Err(NoApp("${o.app} has no header of an app or a package"))
		Err(_) => Err(NoApp("no app.roc or main.roc with a header is beside it. Name the file with --app FILE"))
	}
}

header_beside! : Str => Try(List(Project.Dependency), [NoHeader])
header_beside! = |dir|
	match header_of!("${dir}/app.roc") {
		Ok(list) => Ok(list)
		Err(_) => header_of!("${dir}/main.roc")
	}

header_of! : Str => Try(List(Project.Dependency), [NoHeader])
header_of! = |file| {
	dir = folder!(file)
	match read_text!(file).map_ok(Project.dependencies) {
		Ok(Ok(list)) => Ok(list.map(|d| Project.absolute(d, dir)))
		_ => Err(NoHeader)
	}
}

## Writes the files that differ from what is there.
write! : Str, List({ file : Str, text : Str }) => Try({}, [NotWritten(Str)])
write! = |dir, files| {
	Path.create_all!(App.path(dir)) ?? {}
	var $result = Ok({})
	for f in files {
		at = "${dir}/${f.file}"
		if read_text!(at) != Ok(f.text) {
			match Path.write_bytes!(App.path(at), f.text.to_utf8()) {
				Ok(_) => {}
				Err(_) => {
					$result = Err(NotWritten("cannot write ${at}"))
				}
			}
		}
	}
	$result
}

Output : { stdout : Str, text : Str, is_crash : Bool }

## Runs roc. When the compiler crashes it runs once more with no cache, because a constant that crashed
## before can crash the compiler (roc-lang/roc #15281).
run_roc! : Str, Str, List(Str) => Try(Output, [NoRoc(Str)])
run_roc! = |roc, dir, args|
	match run_once!(roc, dir, args) {
		Ok(output) if output.is_crash => run_once!(roc, dir, args.take_first(1).append("--no-cache").concat(args.drop_first(1)))
		other => other
	}

## Runs roc in the folder `dir`, so its reports name the files there with no folder.
run_once! : Str, Str, List(Str) => Try(Output, [NoRoc(Str)])
run_once! = |roc, dir, args| {
	program = if (slashed(roc).contains("/")) "${folder!(roc)}/${last_part(roc)}" else roc
	match Cmd.new(OsStr.from_str(program)).args(args.map(OsStr.from_str)).cwd(App.path(dir)).run!() {
		Ok(output) => {
			stdout = Str.from_utf8_lossy(output.stdout_bytes)
			text = "${stdout}\n${Str.from_utf8_lossy(output.stderr_bytes)}"
			is_crash =
				match output.status {
					Exited(code) => code > 2 or text.contains("in the Roc compiler")
					Signaled(_) => True
				}
			Ok({ stdout, text, is_crash })
		}
		Err(_) => Err(NoRoc("cannot run ${roc}. Name the compiler with --roc PATH"))
	}
}

## The errors of the app's files, else what the errors in the generated program mean.
eval_problems : List(Module), Str, Str, Output -> List(Report.Problem)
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

told_problems : List(Module), Str, Output -> List(Report.Problem)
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

## The place of the constant `name`, or the start of the file.
place_of : Doc, Str -> { line : U32, col : U32 }
place_of = |doc, name|
	Tree.rows(doc).find_first(|r| r.kind == "definition" and r.name == name).map_ok(|r| { line: r.line.to_u32_wrap(), col: 1 }) ?? { line: 1, col: 1 }
