## Checks of the core `Os` calls (open a URL, environment variables, announce) and of
## core `Process` (run, spawn and read a line): the answers of each kind, and the
## wire of the text each one sends. The pure parts are expects in `packages/core/Os.roc`
## (`roc test`). The calls are effects, which an expect cannot run: `main!` runs them on an
## `Io` whose host is a function (`roc --specialize=yes tests/unit/OsTests.roc`), and exits 1 with
## the names of the checks that fail.
app [main!] {
	core: "../../packages/core/main.roc",
	pf: platform "https://github.com/niclas-ahden/basic-cli/releases/download/0.33.0/Fq5bDZLSFweKhmVmrg3pQQykCJmvqZsmijkN9fLwARv2.tar.zst",
}

import pf.Stdout
import core.Io
import core.Os
import core.Process

main! = |_args| {
	results = [
		("open_ok", open_ok!({})),
		("open_statuses", open_statuses!({})),
		("env", env!({})),
		("announce", announce!({})),
		("run_output", run_output!({})),
		("run_errors", run_errors!({})),
		("spawn_read", spawn_read!({})),
	]
	failed = results.keep_if(|(_, passed)| !passed).map(|(name, _)| name)
	if failed.is_empty() {
		Stdout.line!("${results.len().to_str()} checks passed")?
		Ok({})
	} else {
		Stdout.line!("failed: ${Str.join_with(failed, ", ")}")?
		Err(Exit(1))
	}
}

# An `Io` whose host operations are `call`. It has no model and starts no tasks.
host : (U32, U64, Str, List(U8) -> Io.Answer) -> Io({})
host = |call|
	Io.new({
		call!: |kind, num, text, bytes| call(kind, num, text, bytes),
		write!: |_, _| {},
		model!: |{}| ({}, []),
		start!: |_, _| {},
	})

# An answer with no body.
answer : U16, U64, Str -> Io.Answer
answer = |status, num, text| { status, num, text, body: [] }

# ------------------------------------------------------------ open and environment
open_ok! : {} => Bool
open_ok! = |{}| {
	io = host(open_host)
	Os.open!(io, "https://example.com") == Ok({}) and Os.open!(io, "other") == Err(OpenFailed("no"))
}

# Kind 45 with the target as its text; any other target is refused.
open_host : U32, U64, Str, List(U8) -> Io.Answer
open_host = |kind, _, text, _|
	if kind == 45 and text == "https://example.com" {
		answer(200, 0, "")
	} else {
		answer(3, 0, "no")
	}

open_statuses! : {} => Bool
open_statuses! = |{}| {
	Os.open!(host(|_, _, _, _| answer(200, 3, "")), "x") == Err(OpenFailed("exit code 3"))
		and Os.open!(host(|_, _, _, _| answer(2, 0, "")), "x") == Err(Canceled)
		and Os.open!(host(|_, _, _, _| answer(3, 0, "open: not here")), "x") == Err(OpenFailed("open: not here"))
}

env! : {} => Bool
env! = |{}| {
	io = host(env_host)
	Os.env!(io, "HOME") == Ok("/home/u") and Os.env!(io, "UNSET") == Err(NotSet)
}

# Kind 47: the value of the one name that is set.
env_host : U32, U64, Str, List(U8) -> Io.Answer
env_host = |kind, _, text, _|
	if kind == 47 and text == "HOME" {
		answer(200, 0, "/home/u")
	} else {
		answer(3, 0, "")
	}

# Announce never waits and answers nothing: the check is that it runs on a host that
# has no screen reader (its status 3 is ignored).
announce! : {} => Bool
announce! = |{}| {
	io = host(|_, _, _, _| answer(3, 0, "no screen reader"))
	_ = Os.announce!(io, "Saved", Polite)
	_ = Os.announce!(io, "Failed", Assertive)
	Bool.True
}

# ------------------------------------------------------------ processes
run_output! : {} => Bool
run_output! = |{}| {
	match Process.run!(host(run_host), test_cmd) {
		Ok(out) => out.code == 7 and out.stdout == "ab".to_utf8() and out.stderr == "cdef".to_utf8() and Process.text(out) == "ab"
		Err(_) => Bool.False
	}
}

# Kind 50: the output length in the high half of `num`, the exit code in the low half.
run_host : U32, U64, Str, List(U8) -> Io.Answer
run_host = |kind, _, _, _|
	if kind == 50 {
		{ status: 200, num: 2 * 4294967296 + 7, text: "", body: "abcdef".to_utf8() }
	} else {
		answer(3, 0, "")
	}

# A command with no options: `Process.Cmd` has optional fields, so the value needs its type.
test_cmd : Process.Cmd
test_cmd = { program: "p", args: [] }

run_errors! : {} => Bool
run_errors! = |{}| {
	Process.run!(host(|_, _, _, _| answer(4, 0, "nope")), test_cmd) == Err(NotFound("nope"))
		and Process.run!(host(|_, _, _, _| answer(2, 0, "")), test_cmd) == Err(Canceled)
		and Process.run!(host(|_, _, _, _| answer(8, 1000, "")), test_cmd) == Err(TooLarge(1000))
		and Process.run!(host(|_, _, _, _| answer(5, 0, "d")), test_cmd) == Err(Denied("d"))
}

spawn_read! : {} => Bool
spawn_read! = |{}| {
	io = host(spawn_host)
	match Process.spawn!(io, test_cmd) {
		Ok(proc) => proc.read_line!(io) == Ok("hi\n")
		Err(_) => Bool.False
	}
}

# Kind 51 starts the child (id 7); kind 52 reads its next line.
spawn_host : U32, U64, Str, List(U8) -> Io.Answer
spawn_host = |kind, _, _, _|
	if kind == 51 {
		answer(200, 7, "")
	} else if kind == 52 {
		{ status: 200, num: 0, text: "", body: "hi\n".to_utf8() }
	} else {
		answer(3, 0, "")
	}
