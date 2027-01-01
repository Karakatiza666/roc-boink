import Io

## Child processes (DESIGN.md "Batch 3C"; kinds 50 to 56, the same on every host that has
## them). `run!` runs a program to its end and gives its output; `spawn!` starts one
## whose output the task reads line by line while it runs. Both are owned like
## everything else a task does: canceling the task kills the child (SIGTERM to its process group, SIGKILL
## after 2 s), and a spawned child is killed when the scope that spawned it
## ends. The child gets only standard input, output and error (no other file
## descriptor of the app) and the app's environment.
##
## `program` is a path, or a name looked up in `PATH`.
Process :: [].{

	## `stdin`: bytes for the child's standard input (none: closed at once).
	## `cwd`: its working directory. `max_output`: stdout and stderr together,
	## at most (default 16 MiB): more kills the child and gives `TooLarge`.
	Cmd : { program : Str, args : List(Str), stdin ?: List(U8), cwd ?: Str, max_output ?: U64 }

	## `code`: the exit code, or 128 + the signal that ended the child.
	Output : { code : I32, stdout : List(U8), stderr : List(U8) }

	Err : [NotFound(Str), Denied(Str), ProcessIo(Str), TooLarge(U64), Canceled]

	## Run `cmd` to its end. A non-zero exit code is an `Output` too.
	run! : Io(s), Process.Cmd => Try(Process.Output, Process.Err)
	run! = |io, cmd| {
		r = io.op!(50, cmd.?max_output ?? 0, cmd_text(cmd), cmd.?stdin ?? [])
		if r.status == 200 {
			out_len = r.num // 4_294_967_296
			Ok({
				code: r.num.to_u32_wrap().to_i32_wrap(),
				stdout: r.body.take_first(out_len),
				stderr: r.body.drop_first(out_len),
			})
		} else {
			Err(err_of(r))
		}
	}

	## The standard output as text (invalid UTF-8 replaced), without the last line end.
	text : Process.Output -> Str
	text = |out| {
		t = Str.from_utf8_lossy(out.stdout)
		t.drop_suffix("\n")
	}

	## A running child (`spawn!`). It belongs to the scope that spawned it.
	Proc :: { id : U64 }.{

		## The next line of its standard output (without the line end; invalid
		## UTF-8 replaced). `Eof` when it closed its output. A canceled read
		## loses nothing.
		read_line! : Process.Proc, Io(s) => Try(Str, [Eof, Canceled])
		read_line! = |proc, io| {
			r = io.op!(52, proc.id, "", [])
			match r.status {
				200 => Ok(Str.from_utf8_lossy(r.body))
				2 => Err(Canceled)
				_ => Err(Eof)
			}
		}

		## Queue bytes for its standard input (never waits). `Closed` after
		## `close_stdin!` or when the child is gone.
		write! : Process.Proc, Io(s), List(U8) => Try({}, [Closed])
		write! = |proc, io, bytes| if (io.op!(53, proc.id, "", bytes).status == 200) Ok({}) else Err(Closed)

		## Close its standard input once the queued bytes are out (the end of its input).
		close_stdin! : Process.Proc, Io(s) => {}
		close_stdin! = |proc, io| {
			_ = io.op!(54, proc.id, "", [])
			{}
		}

		## Wait for it to exit: its exit code (128 + a signal).
		wait! : Process.Proc, Io(s) => Try(I32, [Canceled, Gone])
		wait! = |proc, io| {
			r = io.op!(55, proc.id, "", [])
			match r.status {
				200 => Ok(r.num.to_u32_wrap().to_i32_wrap())
				2 => Err(Canceled)
				_ => Err(Gone)
			}
		}

		## Ask it to stop (SIGTERM to its process group). The scope's end kills it anyway.
		kill! : Process.Proc, Io(s) => {}
		kill! = |proc, io| {
			_ = io.op!(56, proc.id, "", [])
			{}
		}
	}

	## Start `cmd` (its `stdin` and `max_output` are not used: write with
	## `write!`; the output is read line by line, and a child that writes much
	## faster than the task reads is paused, not buffered without end). Its
	## standard error goes to the app's.
	spawn! : Io(s), Process.Cmd => Try(Process.Proc, Process.Err)
	spawn! = |io, cmd| {
		r = io.op!(51, 0, cmd_text(cmd), [])
		if (r.status == 200) Ok({ id: r.num }) else Err(err_of(r))
	}
}

# The mark that `boink build` finds in a program that runs processes (zig/boink/src/grants.zig):
# at least 24 bytes, so that it is not a small string.
mark : Str
mark = "boink:core.Process.run!.mark"

# The mark goes in front and comes off again: the text is built at run time, so the compiler
# keeps the mark in every program that starts a process, and the host never sees it.
cmd_text : Process.Cmd -> Str
cmd_text = |cmd| Str.join_with([mark, cmd.?cwd ?? "", cmd.program].concat(cmd.args), "\u(0)").drop_prefix("${mark}\u(0)")

err_of : Io.Answer -> Process.Err
err_of = |r|
	match r.status {
		2 => Canceled
		4 => NotFound(r.text)
		5 => Denied(r.text)
		8 => TooLarge(r.num)
		_ => ProcessIo(r.text)
	}

expect cmd_text({ program: "git", args: ["log", "-1"] }) == "\u(0)git\u(0)log\u(0)-1"
expect err_of({ status: 4, num: 0, text: "nope", body: [] }) == NotFound("nope")
