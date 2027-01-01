# Print the canonical step lines of `.scm` specs (docs/BOINK_SPECS.md 4).
#
#   emit [--host native|web|blitz|dvui|dvui-walk|macos|android] [--driver [--app PATH]] [--out DIR] FILE.scm...
#
# Without --host: every step, `only` blocks as `only HOST...` prefixes.
# With --host: the lines that runner reads (core steps and its own `only`
# steps, no prefixes); a core step the runner cannot run is an error.
# Without --out the lines go to stdout, each spec starting with its
# `test "NAME"` line; with --out each FILE.scm is written to DIR/FILE.txt.
# An error prints `FILE:LINE:COLUMN: message` on stderr; the exit status is 1
# when a spec failed, 2 on a bad command line.
#
# --driver (with --host and --out; docs/BOINK_SPECS.md 6.2): the input of the
# Blitz or DVUI driver (`Emit.driver`): DIR/FILE.txt holds the step lines
# with only the runner's app, each step with its place (` # L:C`). A spec the
# runner runs nothing of (it does not parse, a step is refused, no app of the
# runner's vocabulary) gets DIR/FILE.refused instead: the runner's verdict
# lines. Either way the spec counts as written (exit 0). With --app, a spec
# with no app of the runner's vocabulary runs PATH (`Emit.driver_for`).
app [main!] {
	pf: platform "https://github.com/niclas-ahden/basic-cli/releases/download/0.33.0/Fq5bDZLSFweKhmVmrg3pQQykCJmvqZsmijkN9fLwARv2.tar.zst",
	spec: "../../packages/spec/main.roc",
}

import pf.Stdout
import pf.Stderr
import pf.Path
import pf.OsStr
import pf.IOErr
import spec.Scm
import spec.Step
import spec.Emit

usage : Str
usage = "usage: emit [--host native|web|blitz|dvui|dvui-walk|macos|android] [--driver [--app PATH]] [--out DIR] FILE.scm..."

main! = |raw_args| {
	var $host = Err(All)
	var $out = Err(Stdout)
	var $files = []
	var $driver = Bool.False
	var $app = Err(NoApp)
	var $rest = raw_args.map(|a| OsStr.to_str_try(a) ?? "")
	# Each pass takes one or two arguments, so the list bounds the loop.
	while !$rest.is_empty() {
		match $rest {
			["--host", h, .. as more] => {
				match Step.host_of(h) {
					Ok(host) => {
						$host = Ok(host)
					}
					Err(_) => return bad_usage!("unknown host ${h}")
				}
				$rest = more
			}
			["--driver", .. as more] => {
				$driver = Bool.True
				$rest = more
			}
			["--app", path, .. as more] => {
				$app = Ok(path)
				$rest = more
			}
			["--out", dir, .. as more] => {
				$out = Ok(dir)
				$rest = more
			}
			[flag, ..] if flag.starts_with("--") => return bad_usage!("bad option ${flag}")
			[file, .. as more] => {
				$files = $files.append(file)
				$rest = more
			}
			[] => {}
		}
	}
	if $files.is_empty() {
		return bad_usage!("no spec file")
	}
	if $driver {
		match ($host, $out) {
			(Ok(h), Ok(dir)) => {
				match Path.create_all!(Path.unix(dir)) {
					Ok({}) => {}
					Err(PathErr(e, _)) => return Err(Exit(fail!("${dir}: ${IOErr.to_str(e)}")))
				}
				var $bad = Bool.False
				for file in $files {
					match driver!(file, h, $app, dir) {
						Ok({}) => {}
						Err(message) => {
							_ = fail!(message)
							$bad = Bool.True
						}
					}
				}
				return if ($bad) Err(Exit(1)) else Ok({})
			}
			_ => return bad_usage!("--driver needs --host and --out")
		}
	}
	match $out {
		Ok(dir) =>
			match Path.create_all!(Path.unix(dir)) {
				Ok({}) => {}
				Err(PathErr(e, _)) => return Err(Exit(fail!("${dir}: ${IOErr.to_str(e)}")))
			}
		Err(Stdout) => {}
	}
	var $failed = Bool.False
	for file in $files {
		match lines_of!(file, $host) {
			Ok(lines) =>
				match $out {
					Ok(dir) => {
						base = (file.split_on("/").last() ?? file).drop_suffix(".scm")
						target = "${dir}/${base}.txt"
						match Path.write_bytes!(Path.unix(target), lines.to_utf8()) {
							Ok({}) => {}
							Err(PathErr(e, _)) => {
								_ = fail!("${target}: ${IOErr.to_str(e)}")
								$failed = Bool.True
							}
						}
					}
					Err(Stdout) => Stdout.write!(lines) ?? {}
				}
			Err(message) => {
				_ = fail!(message)
				$failed = Bool.True
			}
		}
	}
	if ($failed) Err(Exit(1)) else Ok({})
}

## The lines of one spec file, or `FILE:LINE:COLUMN: message`.
lines_of! : Str, Try(Step.Host, [All]) => Try(Str, Str)
lines_of! = |file, host| {
	bytes = match Path.read_bytes!(Path.unix(file)) {
		Ok(b) => b
		Err(PathErr(e, _)) => return Err("${file}: ${IOErr.to_str(e)}")
	}
	text = Str.from_utf8(bytes) ? |_| "${file}: not UTF-8"
	located = |p| "${file}:${Scm.describe(p)}"
	parsed = Step.parse(text) ? located
	match host {
		Err(All) => Ok(Emit.lines(parsed))
		Ok(h) => Emit.for_host(parsed, h).map_err(located)
	}
}

## Write the driver input of one spec: DIR/NAME.txt, or DIR/NAME.refused.
driver! : Str, Step.Host, Try(Str, [NoApp]), Str => Try({}, Str)
driver! = |file, host, default_app, dir| {
	bytes = match Path.read_bytes!(Path.unix(file)) {
		Ok(b) => b
		Err(PathErr(e, _)) => return Err("${file}: ${IOErr.to_str(e)}")
	}
	text = Str.from_utf8(bytes) ? |_| "${file}: not UTF-8"
	base = "${dir}/${(file.split_on("/").last() ?? file).drop_suffix(".scm")}"
	(target, content) = match Emit.driver_for(text, host, default_app) {
		Lines(l) => ("${base}.txt", l)
		Verdict(v) => ("${base}.refused", v)
	}
	match Path.write_bytes!(Path.unix(target), content.to_utf8()) {
		Ok({}) => Ok({})
		Err(PathErr(e, _)) => Err("${target}: ${IOErr.to_str(e)}")
	}
}

fail! : Str => I32
fail! = |message| {
	Stderr.line!(message) ?? {}
	1
}

bad_usage! : Str => Try({}, [Exit(I32)])
bad_usage! = |message| {
	Stderr.line!("emit: ${message}\n${usage}") ?? {}
	Err(Exit(2))
}
