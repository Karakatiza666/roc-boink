## The macOS platform (docs/TEMPLATE_TARGETS.md 3.5, step T12): a native AppKit app.
## The host is the Zig engine adapter (`engine/`, T13: `hostlib/engine` with the
## `.tree` output and the C ABI `boink_engine_*`) and the Swift backend (`host/`, T14:
## an applier of the op list over the AppKit views of roc-native-macos). The views
## come from `packages/macos` (`Mac.roc`, layer 3).
##
## The app is one value, `main : App(Model)` (core `App`). It gives its view as template
## ops (the field `ops`, decision D7): the host compiles them, and the `View` tree is not
## built for it. A `.boink` app gives the module's ops (`main = App.{ init!, view, ops }`
## with `ops = Counter.ops`); an L3 app lowers its view
## (`ops = |ctx_for, _settle!| Template.lower_checked(view, ctx_for)`). An app without
## `ops` stops at the start with a message (`view_for_host`), and `boink build` refuses
## it before roc runs. `view` stays for the static render (`roc_render`), which the replay
## tests compare with. A dev build (`boink dev` writes `dev: {}` into its copy of the app)
## turns on the host's dev mode (`Host.dev!`) and reads `keep`: the model kept over a
## rebuild and new markup swapped in with no build (`engine/dev.zig`). The second
## argument of `ops` is the settle of an await part (step M10, AW6 step 6.5b): it lowers
## the settled part with `Template.settled_await_checked` (the Blitz platform's ops
## flavor) and hands the table to the host (`Host.settle!`).
##
## Effects, stage 1: timers and log (`Host.roc`). Tasks (step M9, decision D6): `Io`
## tasks (`ctx.run!`, `ctx.at(...).run!` with writers) run on the Zig scheduler of the
## engine adapter, as on the Blitz platform. HTTP, files and storage come in M11 to
## M13. Apps import the platform as `pf`.
platform ""
	requires {
		[Model : model] for main : App(model)
	}
	exposes [Worker]
	packages {
		# The core package (layer 2). Apps add this same path, so the app,
		# `packages/macos` and the platform see one nominal `View`, `Ctx` and `Template`.
		core: "../../packages/core/main.roc",
		# The Roc nightly that this platform is built and tested with.
		roc: "nightly-2026-12-28-23ebd0a",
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
		"roc_cancel": Host.cancel!,
		"roc_cancel_key": Host.cancel_key!,
		"roc_dev": Host.dev!,
		"roc_edit": Host.edit!,
		"roc_env": Host.env!,
		"roc_fail": Host.fail!,
		"roc_grants": Host.grants!,
		"roc_log": Host.log!,
		"roc_model": Host.model!,
		"roc_services": Host.services!,
		"roc_settle": Host.settle!,
		"roc_start": Host.start!,
		"roc_timer": Host.timer!,
		"roc_work": Host.work!,
		"roc_work_take": Host.work_take!,
		"roc_write": Host.write!,
	}
	targets: {
		inputs_dir: "targets/",
		# The host (`libhost.a`: the Swift host with the Zig engine adapter, made by
		# `scripts/macos.sh host` on the Mac), then libobjc, the Swift runtime libraries (Core, Dispatch, ObjectiveC; the Foundation overlay is in Foundation.tbd)
		# and the frameworks of AppKit, UserNotifications, Quartz (Quick Look), CoreMedia and AVFoundation (media), as .tbd stubs. In a checkout `scripts/macos.sh host`
		# copies them from the Mac's own SDK. The release bundle has stubs generated from the
		# names libhost.a references (`scripts/release-macos.sh`, `scripts/macos-stub-gen.py`),
		# so a user's link needs no SDK; roc's own libSystem.tbd covers libSystem.
		arm64mac: {
			inputs: ["libhost.a", app, "libobjc.tbd", "libswiftCore.tbd", "libswiftDispatch.tbd", "libswiftObjectiveC.tbd", "AppKit.tbd", "CoreFoundation.tbd", "CoreGraphics.tbd", "CoreText.tbd", "Foundation.tbd", "QuartzCore.tbd", "UserNotifications.tbd", "Quartz.tbd", "CoreMedia.tbd", "AVFoundation.tbd"],
			output: Exe,
		},
		# The Linux test target (decision O1, step M0): the app alone as an archive. `zig
		# build macos-linux-test` links it with the Linux test host (`engine/linux_host.zig`:
		# the same engine adapter with a recording sink instead of the Swift host).
		x64glibc: {
			inputs: [app],
			output: Archive,
		},
	}

import core.App
import core.Grant
import core.Io
import core.View
import core.Ctx
import core.Out
import core.Await
import core.Template exposing [Block]
import core.Worker as CoreWorker
import core.Frame
import Host
import Worker

# The host keeps the model as an opaque `Box(Model)`. It calls holes, handlers,
# branches and replies as boxed functions (core.Template), so it never sees the
# model layout. A boxed function takes one record and consumes it: the host adds
# a reference to the model first when it keeps the model.

# The app's `grants`, if it has them, checked before `init!`: a list that is not valid stops
# the app with the reason. The host gets the names of the grants and the granted origins, a line
# each, to check what the guard does not see (elements, redirects).
check_grants! : {} => {}
check_grants! = |{}|
	match main.?grants {
		Ok(grants) =>
			match Grant.check(grants) {
				Ok({}) => Host.grants!(Str.join_with(grants.map(Grant.name).concat(Grant.origins(grants)), "\n"))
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

# The root block has handle 0, so replies of `init!` go to the root. A dev build first turns
# on the host's dev mode (`Host.dev!`); a production build never names `roc_dev`.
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
	Box.box(app_init!(flags, ctx_for(0)))
}

# Dev mode level 3 (docs/DEV-MODEL-KEEP.md 7.1): the model kept over a rebuild, with the
# app's `keep`. Read only in a dev build (`main.?dev`), so the compiler drops `keep` and the
# model's codec from a build without `dev`.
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

app_init! : Str, Ctx(Model) => Model
app_init! = main.init!

## The view as template ops (D7). The engine adapter compiles them (T13). The host calls
## `roc_view` once at the start, before a window opens: an app without `ops` crashes there,
## and the host prints the text and exits (1 on AppKit; 3 on the Linux test host and in
## step mode, which end the transcript with `fatal:`). An app with `ops` has no trace of the branch.
view_for_host : {} -> Template(Model)
view_for_host = |{}|
	match main.?ops {
		Ok(ops) => ops(ctx_for, |block, part| settle_for!(block, Template.settled_await_checked(part, ctx_for, settle_for!, settle_roots)))
		Err(MissingField) => crash "This app has no template. The macOS platform draws native controls from a template: write the view in a .boink file and build with `boink build`."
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

## The static render of the model: the node tree as markup, for the replay tests (T13)
## and the scripted runs. In law mode (each await part between the bytes 2 and 3): the
## engine puts the render of each settled part in its place (`lawPage`).
render_for_host : Box(Model) -> Str
render_for_host = |b| View.render_in(main.view, Box.unbox(b), [], Bool.True)

# A job of `main.jobs` by name (`core.Worker`, kinds 140 to 142). The host runs it on a job thread
# (hostlib/jobs) with a copy of the message: the name, a 0 byte, the input. The answer is the job's own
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

# The model as text (`Str.inspect`), for `expect model` in test scripts.
inspect_for_host : Box(Model) -> Str
inspect_for_host = |b| Str.inspect(Box.unbox(b))

# The Ctx of a block: the hosted functions. A reply carries the block handle.
# One box for all effects, so the reply code is not repeated for each effect.
ctx_for : Block -> Ctx(Model)
ctx_for = |block| {
	send!: |q|
		match q {
			Reply(e, reply) => {
				r = Box.box(|{ model, env, status, headers, body, time, value }| apply(model, reply({ status, headers, body, time, value }), env))
				match e {
					Timer(k, ms) => Host.timer!(block, k, ms, r)
					# A host operation (docs/gpu/DESIGN.md 5.3): a task of the block calls it and writes the answer.
					Call(kind, num, text, bytes) => Host.start!(block, "", Box.box(|{}| call_task!(block, r, kind, num, text, bytes)))
				}
			}
			# An `Io` task (`Ctx.run!`, `Ctx.latest!`): core builds its `Io` from
			# `await_for` and `access!` (`Io.of_task`). The end write is the identity.
			Task(task!) =>
				Host.start!(
					block,
					"",
					Box.box(
						|{}| {
							reply = task!(await_for(block))
							Host.write!(block, 0, Box.box(|{ model, env }| Box.box(reply(Box.unbox(model), env, 0.U64))))
						},
					),
				)
		},
	say!: |kind, a, b|
		match kind {
			# `ctx.cancel!`: the timer and the task with this key.
			1 => {
				Host.cancel!(a)
				Host.cancel_key!(block, a)
			}
			2 => Host.log!(a)
			# An edit report (W5): the host passes it to the engine during the handler.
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
			# drops it when it is due, with no call and no refresh.
			15 => {
				_ = Host.call!(66, 0, "", [])
				{}
			}
			# A captured pointer lets go (`a` its id) and the pointer lock ends: the host's state
			# (`Host.call!` kinds 90 and 91, answered at once).
			13 => pointer!(90, a)
			14 => pointer!(91, "")
			# `ctx.port_send!`: only the router's port has a host here (RT6, `engine/nav.zig`); its
			# command (`a` the port, `b` the text) moves the history, and the event comes back on
			# the app's `<boink:port name="boink.nav">` after the handler.
			# `boink.tell` is `Frame.tell!` of core.
			6 => if (a == "boink.nav") nav!(92, b) else if (a == "boink.tell") nav!(95, b)
			# `ctx.scroll_to!` (WN): `a` the selector, `b` "k KEY ALIGN" or "i INDEX ALIGN"; the host
			# scrolls the first lazy list or tiles at or in the first match, after the turn.
			3 => nav!(94, "${a}\n${b}")
			# `ctx.focus!` (FM11): `#id` or `[invalid]`; the host moves the first responder after the turn.
			9 => nav!(93, "${b}\n${a}")
			# Modals and the other navigation sends have no macOS meaning.
			_ => {}
		},
	# Mode 0 now, 1 at the end of the scope, 2 a read only; the bits from 8 up name a
	# writer (`Writer`, docs/BOINK_TASK_WRITES.md 3.3), which the host maps to its write
	# set. The env is for the parts (`Ctx.zoom` reads the part with it).
	access!: |mode, r| {
		if U32.bitwise_and(mode, 255) < 2 {
			Host.write!(block, mode, Box.box(|{ model, env }| Box.box(r(Box.unbox(model), env, 0.U64))))
		}
		(Box.unbox(Host.model!(Host.Model.Model(block))), Host.env!(block))
	},
}

# The router, focus and game asks of a handler (`Ctx.say!` kinds 6 and 9): `Host.call!` of kind 92 (a
# command of the port `boink.nav`), 93 (a focus selector) or 95 (a text of `Frame.tell!`), answered at
# once; the host reads the effect after the turn.
nav! : U32, Str => {}
nav! = |kind, text| {
	_answer = Host.call!(kind, 0, text, [])
	{}
}

# The pointer asks of a handler (`Ctx.say!` kinds 13 and 14): `Host.call!` of kind 90 (a captured
# pointer lets go, `text` its id) or 91 (the pointer lock ends); the answer is nothing to read.
pointer! : U32, Str => {}
pointer! = |kind, text| {
	_answer = Host.call!(kind, 0, text, [])
	{}
}

# The task of a `Call` effect (`ctx.digest!`, `ctx.current_url!`, storage and files): `Host.call!`
# of its kind, then the answer in a write of the block (`time` the number, `value` the text). A
# canceled task (status 2) writes nothing.
call_task! : Block, Box(({ model : Box(Model), env : List(U64), status : U16, headers : List({ name : Str, value : Str }), body : List(U8), time : I64, value : Str } -> Box(Model))), U32, U64, Str, List(U8) => {}
call_task! = |block, r, kind, num, text, bytes| {
	a = guarded_call!(kind, num, text, bytes)
	if a.status != 2 {
		Host.write!(block, 0, Box.box(|{ model, env }| Box.unbox(r)({ model, env, status: a.status, headers: [], body: a.body, time: a.num.to_i64_wrap(), value: a.text })))
	}
}

# The `Await` of a direct-style task of `block` (as the Blitz platform's): kind 99 the
# env of the block; kind 100 + k the `Io.call!` kind k, packed for `Io.of_task` (body,
# text, num in 8 bytes, text length in 4 bytes, little endian); the experimental `Await`
# kinds 2 (sleep) and 5 (the time).
await_for : Block -> Await
await_for = |block|
	Await.new(
		|kind, n, a, _b, c|
			if kind == 99 {
				{ status: 200, body: Host.env!(block).fold([], |acc, i| acc.concat(le_bytes(i, 8))) }
			} else if kind >= 100 {
				r = guarded_call!(kind - 100, n, a, c)
				text = r.text.to_utf8()
				{ status: r.status, body: r.body.concat(text).concat(le_bytes(r.num, 8)).concat(le_bytes(text.len(), 4)) }
			} else {
				match kind {
					2 => {
						_ = Host.call!(2, n, "", [])
						{ status: 200, body: [] }
					}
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

# Apply a reply. The model box is consumed, so the write is in place.
apply : Box(Model), Out.Reply(Model), List(U64) -> Box(Model)
apply = |b, f, env| Box.box(f(Box.unbox(b), env, 0))

drop_str_for_host : Str -> {}
drop_str_for_host = |_| {}

drop_keys_for_host : List(Str) -> {}
drop_keys_for_host = |_| {}

drop_model_for_host : Box(Model) -> {}
drop_model_for_host = |_| {}

# The host does not call it. Its type makes the glue emit the layout of `Template.Call`.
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
