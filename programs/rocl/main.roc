# The program `rocl`, for people and for programs that edit `.rocl` files. `rocl` with no argument
# prints how to use it. The logic is in packages/rocl.
app [main!] {
	pf: platform "https://github.com/niclas-ahden/basic-cli/releases/download/0.33.0/Fq5bDZLSFweKhmVmrg3pQQykCJmvqZsmijkN9fLwARv2.tar.zst",
	rocl: "../../packages/rocl/main.roc",
}

import App
import pf.Cmd
import pf.OsStr
import pf.Path
import pf.Stderr
import pf.Stdin
import pf.Stdout
import rocl.Diff
import rocl.Doc
import rocl.Fmt
import rocl.Report
import rocl.Tree

usage =
	\\usage: rocl COMMAND
	\\
	\\  check FILE..        errors and warnings of the files, of the format and of Roc
	\\  tree FILE           the items with their lines, each below its owner
	\\  diff OLD NEW        what changed, by items: other owners first
	\\  fmt FILE..          write the files in the standard layout
	\\  eval FILE [NAME]    the rows of the level NAME (`built` without it) as bytes of the package `save`
	\\
	\\A FILE `-` is the standard input, for tree, diff and fmt. Options:
	\\
	\\  --json              check, tree, diff: the output as JSON. eval: the errors
	\\  --check             fmt: change nothing, and end with 1 when a file has another layout
	\\  --app FILE          check, eval: the app or package with the header. Without it: app.roc or main.roc beside FILE
	\\  --package N=PATH    check, eval: one more package for the header, such as save=../save/main.roc
	\\  --ref MODULE        check, eval: the module of the names of items. Without it: scene.Ref
	\\  --roc PATH          the Roc compiler. Without it: roc
	\\  --out FILE          eval: write the bytes to this file
	\\  --kinds-as-text     eval: each kind as text, for a program that does not know its type
	\\
	\\Exit code: 0, or 1 when a file has an error, or 2 when rocl cannot do its work. eval: 3 when a
	\\kind has no codec.

Options : { files : List(Str), json : Bool, check : Bool, out : Str, kinds : [Typed, Text, Map(Str), MapText(Str)], app : App.Options }

main! = |raw_args| {
	args = raw_args.map(OsStr.display)
	match read_options(args.drop_first(1), { files: [], json: False, check: False, out: "", kinds: Typed, app: { app: "", ref: "scene.Ref", roc: "roc", packages: [] } }) {
		Err(Unknown(option)) => stop!("unknown option, or an option with no value: ${option}")
		Ok(o) =>
			match (args.first() ?? "", o.files) {
				("check", [_, ..]) => check!(o)
				("tree", [file]) => tree!(o, file)
				("diff", [old, new]) => diff!(o, old, new)
				("fmt", [_, ..]) => fmt!(o)
				("eval", [file]) => eval!(o, file, "built")
				("eval", [file, name]) => eval!(o, file, name)
				_ => {
					Stderr.write!(usage) ?? {}
					Err(Exit(2))
				}
			}
	}
}

read_options : List(Str), Options -> Try(Options, [Unknown(Str)])
read_options = |args, o|
	match args {
		[] => Ok(o)
		["--json", .. as rest] => read_options(rest, { ..o, json: True })
		["--check", .. as rest] => read_options(rest, { ..o, check: True })
		["--kinds-as-text", .. as rest] => read_options(rest, { ..o, kinds: Text })
		["--out", value, .. as rest] => read_options(rest, { ..o, out: value })
		["--app", value, .. as rest] => read_options(rest, { ..o, app: { ..o.app, app: value } })
		["--ref", value, .. as rest] => read_options(rest, { ..o, app: { ..o.app, ref: value } })
		["--roc", value, .. as rest] => read_options(rest, { ..o, app: { ..o.app, roc: value } })
		["--package", value, .. as rest] =>
			match value.split_on("=") {
				[name, .. as path] if !path.is_empty() => read_options(rest, { ..o, app: { ..o.app, packages: o.app.packages.append({ name, at: Str.join_with(path, "=") }) } })
				_ => Err(Unknown("--package ${value}"))
			}
		[other, .. as rest] => if (other.starts_with("-") and other != "-") Err(Unknown(other)) else read_options(rest, { ..o, files: o.files.append(other) })
	}

## Ends the program for a reason that is no error of a file.
stop! = |why| {
	Stderr.line!("rocl: ${why}") ?? {}
	Err(Exit(2))
}

print! = |text| Stdout.write!(text) ?? {}

read! : Str => Try(Str, [NotRead(Str)])
read! = |file| {
	bytes = if (file == "-") Stdin.read_to_end!().map_err(|_| NotRead("cannot read the standard input")) else Path.read_bytes!(App.path(file)).map_err(|_| NotRead("cannot read ${file}"))
	match bytes {
		Ok(list) => Str.from_utf8(list).map_err(|_| NotRead("${file} is not UTF-8 text"))
		Err(e) => Err(e)
	}
}

check! = |o| {
	var $problems = []
	var $notes = []
	for file in o.files {
		match read!(file) {
			Err(NotRead(why)) => return stop!(why)
			Ok(text) => {
				found = App.check!(o.app, file, text)
				# Two files can use the same module.
				$problems = found.problems.fold($problems, |all, p| if (all.contains(p)) all else all.append(p))
				$notes = found.notes.fold($notes, |all, n| if (all.contains(n)) all else all.append(n))
			}
		}
	}
	report!(o, $problems, $notes)
}

report! = |o, problems, notes| {
	errors = problems.count_if(|p| p.severity == Error)
	if o.json {
		print!(Report.json(problems, notes))
	} else {
		print!(Report.text(problems))
		for note in notes {
			print!("note: ${note}\n")
		}
		print!("${errors.to_str()} errors, ${(problems.len() - errors).to_str()} warnings\n")
	}
	if (errors > 0) Err(Exit(1)) else Ok({})
}

tree! = |o, file|
	match read!(file) {
		Err(NotRead(why)) => stop!(why)
		Ok(text) => {
			doc = Doc.read(text)
			warn_of_errors!(file, doc)
			print!(if (o.json) Tree.json(doc) else Tree.text(doc))
			Ok({})
		}
	}

## The owners of a file with errors can be others than its author means.
warn_of_errors! = |file, doc| {
	count = Doc.errors(doc).len()
	if count > 0 {
		Stderr.line!("note: ${file} has ${count.to_str()} errors, so its owners may be wrong: rocl check ${file}") ?? {}
	}
}

diff! = |o, old, new|
	match (read!(old), read!(new)) {
		(Err(NotRead(why)), _) | (_, Err(NotRead(why))) => stop!(why)
		(Ok(old_text), Ok(new_text)) => {
			a = Doc.read(old_text)
			b = Doc.read(new_text)
			warn_of_errors!(old, a)
			warn_of_errors!(new, b)
			changes = Diff.changes(a, b)
			print!(if (o.json) Diff.json(changes) else if (changes.is_empty()) "no item changed\n" else Diff.text(changes))
			Ok({})
		}
	}

fmt! = |o| {
	var $code = 0
	for file in o.files {
		code = fmt_file!(o, file)
		$code = if (code > $code) code else $code
	}
	if ($code == 0) Ok({}) else Err(Exit($code))
}

fmt_file! : Options, Str => I32
fmt_file! = |o, file|
	match read!(file) {
		Err(NotRead(why)) => {
			Stderr.line!("rocl: ${why}") ?? {}
			2
		}
		Ok(text) => {
			doc = Doc.read(text)
			errors = Doc.errors(doc)
			if !errors.is_empty() {
				Stderr.write!(Report.text(Report.of_doc(file, errors, Error))) ?? {}
				1
			} else {
				match with_roc_fmt!(o.app.roc, doc) {
					Err(why) => {
						Stderr.line!("rocl: ${file} is not changed: ${why}") ?? {}
						1
					}
					Ok(formatted) if file == "-" => {
						print!(formatted)
						0
					}
					Ok(formatted) if formatted == text => 0
					Ok(_) if o.check => {
						print!("${file}\n")
						1
					}
					Ok(formatted) =>
						match Path.write_bytes!(App.path(file), formatted.to_utf8()) {
							Ok(_) => 0
							Err(_) => {
								Stderr.line!("rocl: cannot write ${file}") ?? {}
								2
							}
						}
				}
			}
		}
	}

with_roc_fmt! : Str, Doc => Try(Str, Str)
with_roc_fmt! = |roc, doc| {
	source = Fmt.roc_source(doc)
	match Cmd.new(OsStr.from_str(roc)).args(["fmt", "--stdin"]).stdin(Bytes(source.to_utf8())).run!() {
		Ok(output) =>
			match output.status {
				Exited(0) if output.stdout_bytes.is_empty() => Err("roc fmt printed nothing")
				Exited(0) =>
					match Fmt.with_roc(doc, Str.from_utf8_lossy(output.stdout_bytes)) {
						Ok(text) => Ok(text)
						Err(_) => Err("its new layout would mean something else. This is a fault of rocl")
					}
				Exited(code) if code <= 2 => Err("roc fmt cannot read an expression. rocl check shows the error")
				_ => Err("roc fmt crashed")
			}
		Err(_) => Err("cannot run ${roc}. Name the compiler with --roc PATH")
	}
}

eval! = |o, file, name|
	match read!(file) {
		Err(NotRead(why)) => stop!(why)
		Ok(text) =>
			match App.eval!(o.app, file, text, { name, kinds: o.kinds }) {
				Err(Stopped(why)) => stop!(why)
				Err(Faulty(problems)) => {
					# Standard output is for the bytes only.
					Stderr.write!(if (o.json) Report.json(problems, []) else Report.text(problems)) ?? {}
					Err(Exit(if (problems.any(|p| p.title == Report.no_codec)) 3 else 1))
				}
				Ok(bytes) if o.out == "" => {
					Stdout.write_bytes!(bytes) ?? {}
					Ok({})
				}
				Ok(bytes) =>
					match Path.write_bytes!(App.path(o.out), bytes) {
						Ok(_) => Ok({})
						Err(_) => stop!("cannot write ${o.out}")
					}
			}
	}
