# Parts adapted from Joy (niclas-ahden/joy, Apache-2.0; licenses/joy/), changed.
platform ""
	requires {
		[Model : model] for main : App(model)
	}
	exposes [Task, WebSocket]
	packages {
		# The core package (layer 2). Apps add this same path (or the same URL
		# in a release) and `import core.View`, so the app and the platform see
		# one nominal `View` type.
		core: "../../packages/core/main.roc",
		# The static render for the render law check. A release build replaces
		# it with ./law/release/main.roc (scripts/roc-build-app.sh).
		law: "./law/check/main.roc",
		# The Roc nightly that this release is built and tested with.
		roc: "nightly-2026-12-28-23ebd0a",
		# roc-websocket: `WebSocket` implements its feature records (`Ws.Core`
		# and the rest). Apps that name `Ws.*` types add the same URL.
		ws: "https://github.com/Karakatiza666/roc-websocket/releases/download/0.0.9/6x7K92Jb2rHE9oVei1DSqTwfjNm9UBwzF2ewEkpBKH62.tar.zst",
	}
	provides {
		"roc_drop_hole": drop_hole_for_host,
		"roc_drop_keys": drop_keys_for_host,
		"roc_drop_model": drop_model_for_host,
		"roc_drop_str": drop_str_for_host,
		"roc_fork_join": fork_join_for_host,
		"roc_frame": frame_for_host,
		"roc_frame_spec": frame_spec_for_host,
		"roc_init": init_for_host!,
		"roc_job": job_for_host,
		"roc_keep_load": keep_load_for_host,
		"roc_keep_save": keep_save_for_host,
		"roc_keep_text": keep_text_for_host,
		"roc_kernel": kernel_for_host,
		"roc_render": render_for_host,
		"roc_render_page": page_for_host,
		"roc_service": service_for_host,
		"roc_view": view_for_host,
	}
	hosted {
		"roc_access": Host.access!,
		"roc_call": Host.call!,
		"roc_cancel": Host.cancel!,
		"roc_close_modal": Host.close_modal!,
		"roc_edit": Host.edit!,
		"roc_game": Host.game!,
		"roc_log": Host.log!,
		"roc_port": Host.port!,
		"roc_settle": Host.settle!,
		"roc_show_modal": Host.show_modal!,
		"roc_spawn": Host.spawn!,
		"roc_take": Host.take!,
		"roc_task": Host.task!,
		"roc_timer": Host.timer!,
		"roc_wait": Host.wait!,
	}
	targets: {
		inputs_dir: "targets/",
		wasm32: {
			inputs: ["host.wasm", app],
			output: Shared,
			exports: ["debug_on", "debug_report", "heap_live", "live_templates", "stat_compiles", "stat_probes", "stat_allocs", "stat_alloc_bytes", "stat_all", "stat_list", "stat_keys", "keep_save", "keep_put", "keep_status", "keep_text", "render_page", "anchor_places", "start", "dispatch", "run_job", "service", "fork_run", "lane_run", "render_static", "fire", "reply_time", "reply_call", "run_task", "finish_task", "task_abort", "task_waiting", "task_saved", "task_ctl", "drop_reply", "effects_ptr", "effects_len", "effects_clear", "cmd_ptr", "cmd_len", "log_ptr", "log_len", "log_clear", "js_alloc", "stack_canary_ok", "heap_used", "dealloc_miss", "stat_calls", "stat_ops", "stat_dropped", "stat_write", "live_blocks", "boink_left", "frame", "anchor_kinds", "lazy_range", "lazy_pin", "lazy_find"],
		},
	}

import core.View
import law.Law
import core.Ctx
import core.Out
import core.Await
import core.Template exposing [Block]
import core.App
import core.Grant
import core.Io
import core.Worker
import core.Frame
import Host
import Task
import WebSocket

# The host keeps the model as an opaque `Box(Model)`. It calls holes,
# handlers, branches and replies as boxed functions (core.Template), so it
# never sees the model layout. A boxed function takes one record and consumes
# it: the host adds a reference to the model first when it keeps the model.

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

# The root block has handle 0, so replies of `init!` go to the root.
init_for_host! : Str => Box(Model)
init_for_host! = |flags| {
	check_grants!({})
	model = Box.box(app_init!(flags, ctx_for(0)))
	# An app with a `game`: the host starts its frame loop (`frame` in host.zig). The compiler
	# drops this call for an app with no `game`, so the host's loop code is not in its wasm.
	match main.?game {
		Ok(_) => Host.game!(game_mark)
		Err(MissingField) => {}
	}
	model
}

# The text by which `boink build` knows that a wasm has a game (zig/boink/src/site.zig).
game_mark : Str
game_mark = "boink:core.Frame.loop"

app_init! : Str, Ctx(Model) => Model
app_init! = main.init!

# The Ctx of a block: the hosted functions. A reply carries the block handle.
# The host calls the boxed reply with the model, the env of the block at reply
# time and the payload. One box for all effects, so the reply code is not
# repeated for each effect (docs 7.2).
ctx_for : Block -> Ctx(Model)
ctx_for = |block| {
	send!: |q|
		match q {
			Reply(e, reply) => {
				r = Box.box(|{ model, env, status, headers, body, time, value }| apply(model, reply({ status, headers, body, time, value }), env))
				match e {
					Timer(k, ms) => Host.timer!(block, k, ms, r)
					Call(k, n, t, b) =>
						match refusal!(k, n, t) {
							Ok({}) => Host.call!(block, k, n, t, b, r)
							# The reply gets the refusal in place of the host's answer, after the turn.
							Err(answer) => Host.timer!(block, "", 0, Box.box(|got| apply(got.model, reply({ status: answer.status, headers: [], body: answer.body, time: 0, value: answer.text }), got.env)))
						}
				}
			}
			# Experimental: the task runs in a JSPI call and gives the reply.
			Task(task!) => Host.task!(block, Box.box(|_| Box.box(after_task(task!(await_for({}))))))
		},
	say!: |kind, a, b|
		match kind {
			1 => Host.cancel!(a)
			2 => Host.log!(a)
			# `Ctx.scroll_to!` (WN3): a port of the runtime, the selector, a line feed, then `b`.
			3 => Host.port!("boink.scroll", "${a}\n${b}")
			6 => Host.port!(a, b)
			7 => Host.show_modal!(a)
			8 => Host.close_modal!(a)
			# An edit report (W5): the host applies it to the lists the handler names with `=`.
			10 => Host.edit!(a, b)
			# `Ctx.root` (F4): kind 65 makes the root block the owner of the next task this
			# handler starts (`a` "top", `Ctx.top`: it also reads and writes there); kind 12
			# outside a task cancels key `a` in the root's key table. One call site: every app
			# with a handler links this match. `Cmd` (the `do` of `<boink:effect>`, 15): kind 66
			# makes the next reply quiet, so the host drops it when it is due, with no call and
			# no refresh.
			11 | 12 | 15 => {
				_ = Host.wait!(if (kind == 11) 165 else if (kind == 15) 166 else 112, 0, a, "", [])
				{}
			}
			# `Ctx.release_pointer!` (13, `a` the pointer id) and `unlock_pointer!` (14, `a` ""):
			# a port of the host itself (EV2, EV3).
			13 | 14 => Host.port!("boink.pointer", a)
			# `Ctx.focus!`: a port of runtime.js itself, `b` "first" or "last".
			_ => Host.port!("boink.focus", "${b} ${a}")
		},
	# `Io` tasks (`ctx.run!`, `ctx.latest!`, task nodes): the host applies a
	# write of the running task now (phase 18, docs/gpu/DESIGN.md).
	access!: io_access!,
}

# `Ctx.access!` of an `Io` task: the host knows the running task and its block,
# and gives the model and the env of the block. A top-level function, not a
# closure, and the boxed write is `after_task`'s, so an app with no task pays no
# new closure body (DESIGN.md, implementation notes).
io_access! : U32, Out.Reply(Model) => (Model, List(U64))
io_access! = |mode, r| {
	got = Host.access!(Host.Mode.Mode(mode), Box.box(after_task(r)))
	(Box.unbox(got.model), got.env)
}

# The direct-style capability of a task (Await.roc).
await_for : {} -> Await
await_for = |{}| Await.new(|k, n, a, b, c| guarded_wait!(k, n, a, b, c))

# `Ok` when the app's `grants` allow the operation `kind`, else the guard's answer.
refusal! : U32, U64, Str => Try({}, Io.Answer)
refusal! = |kind, num, text|
	match main.?grants {
		Ok(grants) => {
			# The guard asked over a host that does nothing: only a refusal has status 3.
			allow! = |_, _, _, _| { status: 200, num: 0, text: "", body: [] }
			answer = (Grant.guard(grants, allow!))(kind, num, text, [])
			if (answer.status == 3) Err(answer) else Ok({})
		}
		Err(MissingField) => Ok({})
	}

# `Host.wait!` behind the grants. Kind 100 + k is the `Io.call!` kind k; 1 is HTTP (`a` the
# method, `b` the URL) and 4 the digest of a picked file; the other kinds are free.
guarded_wait! : U32, U64, Str, Str, List(U8) => { status : U16, body : List(U8) }
guarded_wait! = |kind, n, a, b, c| {
	refused = if kind >= 100 {
		refusal!(kind - 100, n, a)
	} else if kind == 1 {
		refusal!(1, 0, "${a} ${b}")
	} else if kind == 4 {
		refusal!(81, n, a)
	} else {
		Ok({})
	}
	match refused {
		Ok({}) => Host.wait!(kind, n, a, b, c)
		Err(answer) =>
			if kind >= 100 {
				Await.packed(answer.status, answer.body, answer.text, answer.num)
			} else {
				# HTTP status 0 is a network error, and a digest with no bytes is a failure.
				{ status: 0, body: [] }
			}
	}
}

after_task : Out.Reply(Model) -> ({ model : Box(Model), env : List(U64) } -> Box(Model))
after_task = |reply| |r| apply(r.model, reply, r.env)

## The view as template ops. The host compiles them (platforms/web/host/compile.zig).
## A template app gives `ops` (boink's op list); a plain app's `view` is lowered here.
view_for_host : {} -> Template(Model)
view_for_host = |{}|
	match main.?ops {
		Ok(ops) => ops(ctx_for, |block, part| settle_for!(block, Template.settled_await(part, ctx_for, settle_for!, Law.settle_roots)))
		Err(MissingField) => Template.lower_await(main.view, ctx_for, settle_for!, Law.settle_roots)
	}

# The end of an await task (BOINK_TASK_WRITES 4.3): the table of the settled part goes to
# the host, which swaps it in for the pending part of the await whose block is `block`.
settle_for! : Block, Template(Model) => {}
settle_for! = |block, table| Host.settle!(block, Box.box(table))

## The static render of the model, for the render law check. "" in a release build.
render_for_host : Box(Model) -> Str
render_for_host = |b| Law.render(main.view, Box.unbox(b))

## The page render of the model (`Html.render`, with the region markers of hydration), for
## scripts/prerender.mjs. "" in a release build; only the check host exports it (`render_page`).
page_for_host : Box(Model) -> Str
page_for_host = |b| Law.page(main.view, Box.unbox(b))

# Dev mode level 3 (docs/DEV-MODEL-KEEP.md 7.1): the model kept over a rebuild, through the
# app's `keep` when `main` has it, else "no keep" both ways. The check and dev flavors
# provide them, as the check host calls them; the release flavors (zig/boink/src/flavor.zig)
# leave them out, so a release wasm never reads `keep` and is the same without it.
keep_save_for_host : Box(Model) -> Try(Str, Str)
keep_save_for_host = |b|
	match main.?keep {
		Ok(keep) => (keep.save)(Box.unbox(b))
		Err(MissingField) => Err("no keep")
	}

keep_load_for_host : Str, Box(Model) -> Try(Box(Model), Str)
keep_load_for_host = |text, b|
	match main.?keep {
		Ok(keep) => (keep.load)(text, Box.unbox(b)).map_ok(|m| Box.box(m))
		Err(MissingField) => Err("no keep")
	}

# The model as text, for `boink ask APP state`.
keep_text_for_host : Box(Model) -> Str
keep_text_for_host = |b| Str.inspect(Box.unbox(b))

# A job of `main.jobs` by name (`core.Worker`, kinds 140 to 142), in a lane's kept instance
# (www/jobs.js), which never ran `roc_init`. The message is the name, a 0 byte and the input; the
# answer is the job's own list, or why it failed: the status is the tag, not a byte in front, so
# the host copies the output once, out of the instance (perf-010 P13).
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

# A service of `main.services` (core `Worker`), in an instance of a web worker that keeps its `Run`
# (`Worker.serve`). With no `Run` (`Err({})`) the message is the name, a 0 byte and the start
# bytes; with a `Run` it is one step, which consumes the box (the state is updated in place). A
# step gives an answer, or a fork: its chunks for `roc_kernel`, then `roc_fork_join`. With no
# `services` in `main` each entry is one line.
service_for_host : Try(Box(Worker.Next), {}), List(U8) -> Worker.HostTurn
service_for_host = |run, msg|
	match main.?services {
		Ok(services) => Worker.serve(services, run, msg)
		Err(MissingField) => Worker.idle_turn(run, Err({}))
	}

# The results of a fork in chunk order and its shared bytes: the next turn (`Worker.fork_join`).
fork_join_for_host : Box(Worker.Resume), List(List(U8)), List(U8) -> Worker.HostTurn
fork_join_for_host = |join, results, shared|
	match main.?services {
		Ok(_) => Worker.fork_join(join, results, shared)
		Err(MissingField) => Worker.idle_turn(Err({}), Ok(join))
	}

# One kernel call of a fork on a lane (`Worker.kernel_step`): with no `Lane` its setup on the
# constant bytes, with a `Lane` one chunk with the shared bytes.
kernel_for_host : U32, U32, Try(Box(Worker.ChunkRun), {}), List(U8), List(U8) -> (Try(Box(Worker.ChunkRun), {}), List(U8))
kernel_for_host = |service, kernel, lane, bytes, chunk|
	match main.?services {
		Ok(services) => Worker.kernel_step(services, service, kernel, lane, bytes, chunk)
		Err(MissingField) => (lane, [])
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
