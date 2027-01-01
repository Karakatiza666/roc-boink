## The Blitz platform (layer 1, docs/gpu/blitz-design.md): a native app that
## renders its `View` (from `packages/html`, the web's frontend) with Blitz and
## runs `Io` tasks on fibers. The host is in Rust (`host/`) and links the Zig
## engine shared with the web (`hostlib/engine`, adapter in `engine/`). The app
## is one value, `main : App(Model)` (core `App`): `init!` gets the command-line
## arguments (joined by newlines) and a `Ctx`, `view` is built once. The optional
## fields `ops`, `keep` and `dev` are read with `main.?field`; the compiler drops
## the code of a field the app does not give.
## Milestone M2: Blitz renders the view in a winit window (Vello on wgpu).
## Apps import it as `pf`.
platform ""
	requires {
		[Model : model] for main : App(model)
	}
	exposes [Args, Clipboard, Desktop, File, Process, Task, Timer, WebSocket, Window]
	packages {
		# The core package (layer 2). Apps add this same path (or the same URL
		# in a release), so the app, `packages/html` and the platform see one
		# nominal `View`, `Ctx` and `Io`.
		core: "../../packages/core/main.roc",
		# The Roc nightly that this platform is built and tested with.
		roc: "nightly-2026-12-28-23ebd0a",
		# roc-websocket: `WebSocket` implements its feature records (`Ws.Core`
		# and the rest). Apps that name `Ws.*` types add the same URL.
		ws: "https://github.com/Karakatiza666/roc-websocket/releases/download/0.0.9/6x7K92Jb2rHE9oVei1DSqTwfjNm9UBwzF2ewEkpBKH62.tar.zst",
	}
	provides {
		"roc_drop_diff": drop_diff_for_host,
		"roc_drop_hole": drop_hole_for_host,
		"roc_drop_keys": drop_keys_for_host,
		"roc_drop_model": drop_model_for_host,
		"roc_drop_str": drop_str_for_host,
		"roc_fork_join": fork_join_for_host,
		"roc_frame": frame_for_host,
		"roc_frame_spec": frame_spec_for_host,
		"roc_init": init_for_host!,
		"roc_inspect": inspect_for_host,
		"roc_job": job_for_host,
		"roc_keep_load": keep_load_for_host,
		"roc_keep_save": keep_save_for_host,
		"roc_kernel": kernel_for_host,
		"roc_render": render_for_host,
		"roc_service": service_for_host,
		"roc_view": view_for_host,
	}
	hosted {
		"roc_call": Host.call!,
		"roc_cancel_key": Host.cancel_key!,
		"roc_dev": Host.dev!,
		"roc_edit": Host.edit!,
		"roc_env": Host.env!,
		"roc_first": Host.first!,
		"roc_join": Host.join!,
		"roc_model": Host.model!,
		"roc_scope_close": Host.scope_close!,
		"roc_scope_open": Host.scope_open!,
		"roc_services": Host.services!,
		"roc_settle": Host.settle!,
		"roc_spawn": Host.spawn!,
		"roc_start": Host.start!,
		"roc_take": Host.take!,
		"roc_write": Host.write!,
		"roc_ws": Host.ws!,
	}
	targets: {
		inputs_dir: "targets/",
		# The host (`libhost.a`: the Rust host with the Zig engine bundled) and a
		# hermetic C runtime: Zig's PIE start file, glibc 2.31 stub libraries and
		# LLVM's libunwind (made by `scripts/blitz.sh host`, shipped prebuilt by
		# `scripts/package-blitz.sh`). The executable runs on any x86_64 Linux
		# with glibc 2.31 or newer.
		x64glibc: {
			inputs: ["Scrt1.o", "libhost.a", app, "libunwind.a", "libc_nonshared.a", "libm.so.6", "libpthread.so.0", "libdl.so.2", "librt.so.1", "libld.so.2", "libc.so.6"],
			output: Exe,
		},
		# Milestone M7. The same C runtime for AArch64 Linux (Zig's aarch64 glibc 2.31
		# stubs and libunwind; cross-built by `scripts/blitz.sh cross`).
		arm64glibc: {
			inputs: ["Scrt1.o", "libhost.a", app, "libunwind.a", "libc_nonshared.a", "libm.so.6", "libpthread.so.0", "libdl.so.2", "librt.so.1", "libld.so.2", "libc.so.6"],
			output: Exe,
		},
		# Windows (MinGW, UCRT): the host is Rust's x86_64-pc-windows-gnullvm build; the C
		# runtime is Zig's mingw-w64 (crt2.obj, libmingw32, Zig's libc parts, compiler-rt,
		# LLVM's libunwind) and the import libraries of the system DLLs the host calls,
		# all made by Zig (`scripts/blitz.sh cross`, or `host` on Windows).
		x64mingw: {
			inputs: ["crt2.obj", "libhost.a", app, "unwind.lib", "libmingw32.lib", "zigc.lib", "compiler_rt.lib", "kernel32.lib", "user32.lib", "shell32.lib", "gdi32.lib", "advapi32.lib", "opengl32.lib", "bcrypt.lib", "ntdll.lib", "userenv.lib", "ws2_32.lib", "dbghelp.lib", "api-ms-win-core-synch-l1-2-0.lib", "api-ms-win-crt-conio-l1-1-0.lib", "api-ms-win-crt-convert-l1-1-0.lib", "api-ms-win-crt-environment-l1-1-0.lib", "api-ms-win-crt-filesystem-l1-1-0.lib", "api-ms-win-crt-heap-l1-1-0.lib", "api-ms-win-crt-locale-l1-1-0.lib", "api-ms-win-crt-math-l1-1-0.lib", "api-ms-win-crt-multibyte-l1-1-0.lib", "api-ms-win-crt-private-l1-1-0.lib", "api-ms-win-crt-process-l1-1-0.lib", "api-ms-win-crt-runtime-l1-1-0.lib", "api-ms-win-crt-stdio-l1-1-0.lib", "api-ms-win-crt-string-l1-1-0.lib", "api-ms-win-crt-time-l1-1-0.lib", "api-ms-win-crt-utility-l1-1-0.lib"],
			output: Exe,
		},
		# macOS: roc links with its own libSystem stub; the host also needs libobjc and
		# these frameworks, whose .tbd stubs come from the Mac's own SDK (copied by
		# `scripts/blitz.sh host` on macOS; never downloaded, never shipped).
		arm64mac: {
			inputs: ["libhost.a", app, "libobjc.tbd", "libiconv.tbd", "AppKit.tbd", "ApplicationServices.tbd", "Carbon.tbd", "CoreFoundation.tbd", "CoreGraphics.tbd", "CoreText.tbd", "CoreVideo.tbd", "Foundation.tbd", "Metal.tbd", "QuartzCore.tbd", "Security.tbd"],
			output: Exe,
		},
		x64mac: {
			inputs: ["libhost.a", app, "libobjc.tbd", "libiconv.tbd", "AppKit.tbd", "ApplicationServices.tbd", "Carbon.tbd", "CoreFoundation.tbd", "CoreGraphics.tbd", "CoreText.tbd", "CoreVideo.tbd", "Foundation.tbd", "Metal.tbd", "QuartzCore.tbd", "Security.tbd"],
			output: Exe,
		},
	}

import core.App
import core.Grant
import core.Grant
import core.View
import core.Io
import core.Ctx
import core.Out
import core.Await
import core.Template exposing [Block]
import core.Worker as CoreWorker
import core.Frame
import Host
import Args
import Clipboard
import Desktop
import File
import Process
import Task
import Timer
import WebSocket
import Window

# The app's `grants`, if it has them, checked before `init!`: a list that is not valid stops
# the app with the reason.
check_grants! : {} => {}
check_grants! = |{}|
	match main.?grants {
		Ok(grants) =>
			match Grant.check(grants) {
				Ok({}) => {}
				Err(problem) => crash Grant.describe(problem)
			}
		Err(MissingField) => {}
	}

# Every host operation of the app goes through here: with `grants`, the guard refuses what they
# do not allow.
guarded_call! : U32, U64, Str, List(U8) => Io.Answer
guarded_call! = |kind, num, text, bytes|
	match main.?grants {
		Ok(grants) => (Grant.guard(grants, |k, n, t, b| Host.call!(k, n, t, b)))(kind, num, text, bytes)
		Err(MissingField) => Host.call!(kind, num, text, bytes)
	}

# A dev build (`boink dev` writes `dev: {}` into its copy of the app) first turns on the
# host's dev mode level 2 (`Host.dev!`); a production build never names `roc_dev`, so the
# host's level-2 code is not linked.
init_for_host! : Str => Box(Model)
init_for_host! = |flags| {
	check_grants!({})
	match main.?dev {
		Ok(_) => Host.dev!({})
		Err(MissingField) => {}
	}
	# Only an app with services refers to `roc_services`, so only it links the host's service code.
	match main.?services {
		Ok(_) => Host.services!({})
		Err(MissingField) => {}
	}
	Box.box((main.init!)(flags, ctx_for(0)))
}

# A template app gives `ops` (the op list with the read and write sets, generated by
# boink); any other app's `view` is lowered at run time.
view_for_host : {} -> Template(Model)
view_for_host = |{}|
	match main.?ops {
		Ok(ops) => ops(ctx_for, |block, part| settle_for!(block, Template.settled_await_checked(part, ctx_for, settle_for!, settle_roots)))
		Err(MissingField) => Template.lower_await_checked(main.view, ctx_for, settle_for!, settle_roots)
	}

# The end of an await task (docs/BOINK_TASK_WRITES.md 4.3): the table of the settled part goes
# to the host, which swaps it in for the pending part of the await whose block is `block`.
settle_for! : Block, Template(Model) => {}
settle_for! = |block, table| Host.settle!(block, Box.box(table))

# The roots of a settled table (a stack: the part, then op 0): op 0 is a text hole that
# renders the part in law mode, for the render law (the engine's `lawPage`). The render is
# boxed, so the hole's closure captures only the box (BOINK_TASK_WRITES, AW1.4).
settle_roots : View(Model) -> List(View(Model))
settle_roots = |part| {
	show = Box.box(|m, env| View.render_in(part, m, env, Bool.True))
	[part, TextOf(|m, env, _| Box.unbox(show)(m, env))]
}

# The static render in law mode (each await part between the bytes 2 and 3), for the
# render law: the engine puts the render of each settled part in its place.
render_for_host : Box(Model) -> Str
render_for_host = |b| View.render_in(main.view, Box.unbox(b), [], Bool.True)

# A job of `main.jobs` by name (`core.Worker`, kinds 140 to 142). The host runs it on a job thread
# (host/src/jobs.rs) with a copy of the message: the name, a 0 byte, the input. The answer is the job's own
# list, which the host moves to the asking task with no copy, or why it failed: the status is the
# tag, not a byte in front (perf-010 P13). The lookup is `Worker.run_message` with no status byte.
job_for_host : List(U8) -> Try(List(U8), Str)
job_for_host = |msg|
	match main.?jobs {
		Ok(jobs) => {
			var $at = 0
			while $at < msg.len() and msg.get($at) != Ok(0) {
				$at = $at + 1
			}
			name = Str.from_utf8(msg.take_first($at)) ?? ""
			match jobs.find_first(|e| e.name == name) {
				Ok(e) => (e.run)(msg.drop_first($at + 1))
				Err(_) => Err("no job ${name}")
			}
		}
		Err(MissingField) => Err("no jobs in main")
	}

# A service of `main.services` (core `Worker`), on a thread of the host that keeps its `Run`
# (`Worker.serve`). With no `Run` (`Err({})`) the message is the name, a 0 byte and the start
# bytes; with a `Run` it is one step, which consumes the box (the state is updated in place). A
# step gives an answer, or a fork: its chunks for `roc_kernel`, then `roc_fork_join`. With no
# `services` in `main` each entry is one line.
service_for_host : Try(Box(CoreWorker.Next), {}), List(U8) -> CoreWorker.HostTurn
service_for_host = |run, msg|
	match main.?services {
		Ok(services) => CoreWorker.serve(services, run, msg)
		Err(MissingField) => CoreWorker.idle_turn(run, Err({}))
	}

# The results of a fork in chunk order and its shared bytes: the next turn (`Worker.fork_join`).
fork_join_for_host : Box(CoreWorker.Resume), List(List(U8)), List(U8) -> CoreWorker.HostTurn
fork_join_for_host = |join, results, shared|
	match main.?services {
		Ok(_) => CoreWorker.fork_join(join, results, shared)
		Err(MissingField) => CoreWorker.idle_turn(Err({}), Ok(join))
	}

# One kernel call of a fork on a lane (`Worker.kernel_step`): with no `Lane` its setup on the
# constant bytes, with a `Lane` one chunk with the shared bytes.
kernel_for_host : U32, U32, Try(Box(CoreWorker.ChunkRun), {}), List(U8), List(U8) -> (Try(Box(CoreWorker.ChunkRun), {}), List(U8))
kernel_for_host = |service, kernel, lane, bytes, chunk|
	match main.?services {
		Ok(services) => CoreWorker.kernel_step(services, service, kernel, lane, bytes, chunk)
		Err(MissingField) => (lane, [])
	}

# The model as text (`Str.inspect`), for `expect model` in test scripts
# (`--boink-test`, docs/dvui/TESTING.md).
inspect_for_host : Box(Model) -> Str
inspect_for_host = |b| Str.inspect(Box.unbox(b))

# Dev mode level 3 (docs/DEV-MODEL-KEEP.md 7.1): the model kept over a rebuild, with the
# app's `keep`. Read only in a dev build (`main.?dev`): production has no use for it, so
# the compiler drops `keep` and the model's codec from a build without `dev`.
keep_save_for_host : Box(Model) -> Try(Str, Str)
keep_save_for_host = |b|
	match main.?dev {
		Ok(_) =>
			match main.?keep {
				Ok(keep) => (keep.save)(Box.unbox(b))
				Err(MissingField) => Err("no keep")
			}
		Err(MissingField) => Err("no keep")
	}

keep_load_for_host : Str, Box(Model) -> Try(Box(Model), Str)
keep_load_for_host = |text, b|
	match main.?dev {
		Ok(_) =>
			match main.?keep {
				Ok(keep) => (keep.load)(text, Box.unbox(b)).map_ok(|k| Box.box(k))
				Err(MissingField) => Err("no keep")
			}
		Err(MissingField) => Err("no keep")
	}

# The `Io` of a task whose writes and reads go through `block`: the root
# model, with the env of the block at the time of each write and read.
io_for : Block -> Io(Model)
io_for = |block|
	Io.new({
		call!: |k, n, t, b| guarded_call!(k, n, t, b),
		write!: |mode, f| Host.write!(block, mode, Box.box(|{ model, env }| Box.box(f(Box.unbox(model), env)))),
		model!: |{}| (Box.unbox(Host.model!(Host.Model.Model(block))), Host.env!(block)),
		start!: |key, task!| Host.start!(
			block,
			key,
			Box.box(
				|{}| {
					# Without the annotation, Roc after f25da45 takes the host's entries for polymorphic.
					io : Io(Model)
					io = io_for(block)
					task!(io)
				},
			),
		),
	})

# The Ctx of a block. On this platform every reply effect is a task: an HTTP
# reply is a request in a task that writes the reply, a timer is a sleep, a
# debounce is a sleep under its key (so `ctx.cancel!` reaches both). The host
# has one async mechanism. `Io` tasks (`ctx.run!`, task nodes) are `Task`s:
# core builds their `Io` from `await_for` and `access!` (`Io.of_task`).
ctx_for : Block -> Ctx(Model)
ctx_for = |block| {
	send!: |q|
		match q {
			Reply(e, reply) => send_effect!(block, e, reply)
			Task(task!) =>
				Host.start!(
					block,
					"",
					Box.box(
						|{}| {
							# The end write (the identity for an `Io` task).
							reply = task!(await_for(block))
							Host.write!(block, 0, Box.box(|{ model, env }| Box.box(reply(Box.unbox(model), env, 0.U64))))
						},
					),
				)
		},
	say!: |kind, a, b|
		match kind {
			1 => Host.cancel_key!(block, a)
			2 => {
				_ = Host.call!(11, 2, a, [])
				{}
			}
			# `Ctx.scroll_to!` (WN4): the host's own port `boink.scroll` (`lazy.rs`), the selector,
			# a line feed, then `b`; the host scrolls the lazy each after the update.
			3 => {
				_ = Host.call!(58, 6, "boink.scroll", "${a}\n${b}".to_utf8())
				{}
			}
			# `Ctx.focus!` (milestone M5): the host moves the focus after the update.
			9 => {
				_ = Host.call!(49, if (b == "last") 1 else 0, a, [])
				{}
			}
			# An edit report (W5, docs/BOINK_WRITES.md 3.4): the host passes it to the
			# engine at once, while the handler runs, and the refresh after the handler
			# applies it to the stored eaches of the list the handler names with `=`.
			10 => Host.edit!(a, b)
			# `Ctx.root` (F4): kind 65 makes the root block the owner of the next task this
			# handler starts (text "top", `Ctx.top`: it also reads and writes at the root block);
			# a key is canceled in the root's key table (block 0).
			11 => {
				_ = Host.call!(65, 0, a, [])
				{}
			}
			12 => Host.cancel_key!(0, a)
			# `Cmd` (the `do` of `<boink:effect>`): kind 66 makes the next reply quiet; the host
			# drops its write, with no refresh.
			15 => {
				_ = Host.call!(66, 0, "", [])
				{}
			}
			# `port_send!` (RT5): the port `boink.nav` is the router's; the host answers its
			# commands with events (`nav.rs`). Any other port: the host logs the first call (NV1).
			6 => {
				_ = Host.call!(58, kind.to_u64(), a, b.to_utf8())
				{}
			}
			# `Ctx.show_modal!` and `close_modal!` (DF6): the host shows or closes the dialog
			# after the update, as it moves the focus.
			7 | 8 => {
				_ = Host.call!(59, if (kind == 7) 0 else 1, a, [])
				{}
			}
			# `Ctx.release_pointer!` (13, `a` the pointer id) and `unlock_pointer!` (14, `a` ""):
			# the host's own port `boink.pointer` (EV3, `pointer.rs`).
			13 | 14 => {
				_ = Host.call!(58, 6, "boink.pointer", a.to_utf8())
				{}
			}
			_ => {}
		},
	# Mode 0 now, 1 at the end of the scope, 2 a read only; the bits from 8 up
	# name a writer (`Writer`, docs/BOINK_TASK_WRITES.md 3.3), which the host
	# maps to its write set. The env is for the parts (`Ctx.zoom` reads the part with it).
	access!: |mode, r| {
		if U32.bitwise_and(mode, 255) < 2 {
			Host.write!(block, mode, Box.box(|{ model, env }| Box.box(r(Box.unbox(model), env, 0.U64))))
		}
		(Box.unbox(Host.model!(Host.Model.Model(block))), Host.env!(block))
	},
}

send_effect! : Block, Ctx.Effect, (Ctx.Payload -> Out.Reply(Model)) => {}
send_effect! = |block, e, reply| {
	start! = |key, task!| Host.start!(block, key, Box.box(|{}| task!(io_for(block))))
	match e {
		Timer(key, ms) =>
			start!(
				key,
				|io| {
					match io.sleep!(ms) {
						Ok({}) => write_reply!(io, reply, { ..no_payload(200), time: io.now!() })
						Err(Canceled) => {}
					}
				},
			)
		# A host operation (docs/gpu/DESIGN.md 5.3): the host's `Io.call!` answers it.
		Call(kind, num, text, bytes) => start!("", |io| write_reply!(io, reply, call_payload(io.op!(kind, num, text, bytes))))
	}
}

# Write the reply of an effect, as the block platform applies a reply. A
# top-level function, not a closure in `send_effect!`: a local closure that
# captures `reply` and runs inside the task box crashes the compiler
# (nightly-2026-11-18, `roc build`, post-check; docs/gpu/DESIGN.md, phase 5 notes).
write_reply! : Io(Model), (Ctx.Payload -> Out.Reply(Model)), Ctx.Payload => {}
write_reply! = |io, reply, p| io.write_at!(|m, env| reply(p)(m, env, 0.U64))

no_payload : U16 -> Ctx.Payload
no_payload = |status| { status, headers: [], body: [], time: 0, value: "" }

# The reply payload of a `Call`: the answer, its number as `time` and its text as `value`.
call_payload : Io.Answer -> Ctx.Payload
call_payload = |a| { status: a.status, headers: [], body: a.body, time: a.num.to_i64_wrap(), value: a.text }

# The `Await` of a direct-style task of `block`: the experimental `Await`
# kinds (core/Await.roc) over the task kinds; kind 99 the env of the block
# (core no longer asks it: `access!` gives the env);
# kind 100 + k the `Io.call!` kind k, packed for `Io.of_task` (body, text,
# num in 8 bytes, text length in 4 bytes, little endian). It calls the host
# directly, not through `io_for(block)`: that `Io` here crashes the compiler at
# `--opt=speed` (nightly-2026-11-18, post-check monotype; DESIGN.md phase 5 notes).
await_for : Block -> Await
await_for = |block|
	Await.new(
		|kind, n, a, b, c|
			if kind == 99 {
				{ status: 200, body: Host.env!(block).fold([], |acc, i| acc.concat(le_bytes(i, 8))) }
			} else if kind >= 100 {
				r = guarded_call!(kind - 100, n, a, c)
				text = r.text.to_utf8()
				{ status: r.status, body: r.body.concat(text).concat(le_bytes(r.num, 8)).concat(le_bytes(text.len(), 4)) }
			} else {
				match kind {
					1 => {
						r = guarded_call!(1, 0, "${a} ${b}\n", c)
						{ status: if (r.status == 2) 0 else r.status, body: r.body }
					}
					2 => {
						_ = Host.call!(2, n, "", [])
						{ status: 200, body: [] }
					}
					3 => { status: 200, body: Host.call!(16, 0, a, c).body }
					5 => { status: 200, body: Host.call!(5, 0, "", []).num.to_i64_wrap().to_str().to_utf8() }
					_ => { status: 0, body: [] }
				}
			},
	)

# The `n` low bytes of `x`, little endian.
le_bytes : U64, U64 -> List(U8)
le_bytes = |x, n| {
	var $out = []
	var $v = x
	var $i = 0
	while $i < n {
		$out = $out.append(($v % 256).to_u8_wrap())
		$v = $v // 256
		$i = $i + 1
	}
	$out
}

drop_str_for_host : Str -> {}
drop_str_for_host = |_| {}

drop_keys_for_host : List(Str) -> {}
drop_keys_for_host = |_| {}

drop_model_for_host : Box(Model) -> {}
drop_model_for_host = |_| {}

drop_hole_for_host : Box((Template.Call(Model) -> Str)) -> {}
drop_hole_for_host = |_| {}

# The host does not call it. Its type makes the glue emit the layout of `Template.Pair` (a gate call).
drop_diff_for_host : Box((Template.Pair(Model) -> List(Bool))) -> {}
drop_diff_for_host = |_| {}

# The frame loop of `main.game` (core `Frame`): the step changes the model in place (the box goes
# in with no other reference), and the host replays `out.commands`. With no `game` the model
# goes back and the loop is idle.
frame_for_host : Box(Model), Frame.Raw -> { model : Box(Model), out : Frame.Out }
frame_for_host = |boxed, raw|
	match main.?game {
		Ok(game) => {
			r = Frame.run(game, Box.unbox(boxed), raw)
			{ model: Box.box(r.model), out: r.out }
		}
		Err(MissingField) => { model: boxed, out: Frame.idle }
	}

# What the host reads once, to start the loop: whether `main` has a `game`, and its spec.
frame_spec_for_host : {} -> { present : Bool, spec : Frame.Spec }
frame_spec_for_host = |{}|
	match main.?game {
		Ok(game) => { present: Bool.True, spec: Frame.spec_of(game) }
		Err(MissingField) => { present: Bool.False, spec: Frame.no_spec }
	}
