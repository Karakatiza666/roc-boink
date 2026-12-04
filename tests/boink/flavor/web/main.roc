platform ""
	requires {
		[Model : model] for init! : Str, Ctx(model) => model,
		view : View(Model)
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
		# roc-websocket: `WebSocket` implements its feature records (`Ws.Core`
		# and the rest). Apps that name `Ws.*` types add the same URL.
		ws: "https://github.com/Karakatiza666/roc-websocket/releases/download/0.0.7/EBNZjRmQ5PZiJAE5UMUFePtQFdb1FnsQX1qagVuiCwM9.tar.zst",
		# The Roc nightly that this release is built and tested with.
		roc: "nightly-2026-11-15-f25da45",
	}
	provides {
		"roc_drop_hole": drop_hole_for_host,
		"roc_drop_keys": drop_keys_for_host,
		"roc_drop_model": drop_model_for_host,
		"roc_drop_str": drop_str_for_host,
		"roc_init": init_for_host!,
		"roc_keep_load": keep_load_for_host,
		"roc_keep_save": keep_save_for_host,
		"roc_render": render_for_host,
		"roc_render_page": page_for_host,
		"roc_view": view_for_host,
	}
	hosted {
		"roc_access": Host.access!,
		"roc_cancel": Host.cancel!,
		"roc_close_modal": Host.close_modal!,
		"roc_digest": Host.digest!,
		"roc_digest_file": Host.digest_file!,
		"roc_edit": Host.edit!,
		"roc_http": Host.http!,
		"roc_http_file": Host.http_file!,
		"roc_log": Host.log!,
		"roc_navigate": Host.navigate!,
		"roc_port": Host.port!,
		"roc_push_url": Host.push_url!,
		"roc_replace_url": Host.replace_url!,
		"roc_show_modal": Host.show_modal!,
		"roc_spawn": Host.spawn!,
		"roc_take": Host.take!,
		"roc_task": Host.task!,
		"roc_timer": Host.timer!,
		"roc_url": Host.url!,
		"roc_wait": Host.wait!,
	}
	targets: {
		inputs_dir: "targets/",
		wasm32: {
			inputs: ["host.wasm", app],
			output: Shared,
			exports: ["debug_on", "debug_report", "heap_live", "live_templates", "stat_compiles", "stat_probes", "stat_allocs", "stat_alloc_bytes", "stat_all", "stat_keys", "keep_save", "keep_put", "keep_status", "render_page", "start", "dispatch", "render_static", "fire", "reply_http", "reply_time", "reply_bytes", "reply_str", "run_task", "finish_task", "task_abort", "task_waiting", "task_saved", "task_ctl", "drop_reply", "effects_ptr", "effects_len", "effects_clear", "cmd_ptr", "cmd_len", "log_ptr", "log_len", "log_clear", "js_alloc", "stack_canary_ok", "heap_used", "dealloc_miss", "stat_calls", "stat_ops", "stat_dropped", "stat_write", "live_blocks", "anchor_kinds"],
		},
	}

import core.View
import law.Law
import core.Ctx
import core.Out
import core.Await
import core.Template
import Host
import Task
import WebSocket

# The host keeps the model as an opaque `Box(Model)`. It calls holes,
# handlers, branches and replies as boxed functions (core.Template), so it
# never sees the model layout. A boxed function takes one record and consumes
# it: the host adds a reference to the model first when it keeps the model.

# The root block has handle 0, so replies of `init!` go to the root.
init_for_host! : Str => Box(Model)
init_for_host! = |flags| Box.box(init!(flags, ctx_for(0)))

# The Ctx of a block: the hosted functions. A reply carries the block handle.
# The host calls the boxed reply with the model, the env of the block at reply
# time and the payload. One box for all effects, so the reply code is not
# repeated for each effect (docs 7.2).
ctx_for : U32 -> Ctx(Model)
ctx_for = |block| {
	send!: |q|
		match q {
			Reply(e, reply) => {
				r = Box.box(|{ model, env, status, headers, body, time, value }| apply(model, reply({ status, headers, body, time, value }), env))
				match e {
					Http(m, u, h, b, t) => Host.http!(block, m, u, h, b, t, r)
					HttpFile(m, u, h, f) => Host.http_file!(block, m, u, h, f, r)
					Timer(k, ms) => Host.timer!(block, k, ms, r)
					Digest(alg, b) => Host.digest!(block, alg, b, r)
					DigestFile(alg, f) => Host.digest_file!(block, alg, f, r)
					Url => Host.url!(block, r)
				}
			}
			# Experimental: the task runs in a JSPI call and gives the reply.
			Task(task!) => Host.task!(block, Box.box(|_| Box.box(after_task(task!(await_for({}))))))
		},
	say!: |kind, a, b|
		match kind {
			1 => Host.cancel!(a)
			2 => Host.log!(a)
			3 => Host.navigate!(a)
			4 => Host.push_url!(a)
			5 => Host.replace_url!(a)
			6 => Host.port!(a, b)
			7 => Host.show_modal!(a)
			8 => Host.close_modal!(a)
			# An edit report (W5): the host applies it to the lists the handler names with `=`.
			10 => Host.edit!(a, b)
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
	got = Host.access!(mode, Box.box(after_task(r)))
	(Box.unbox(got.model), got.env)
}

# The direct-style capability of a task (Await.roc).
await_for : {} -> Await
await_for = |{}| Await.new(|k, n, a, b, c| Host.wait!(k, n, a, b, c))

after_task : Out.Reply(Model) -> ({ model : Box(Model), env : List(U64) } -> Box(Model))
after_task = |reply| |r| apply(r.model, reply, r.env)

## The view as template ops. The host compiles them (platforms/web/host/compile.zig).
view_for_host : {} -> Template(Model)
view_for_host = |{}| Template.lower_await(view, ctx_for, settle_for!, Law.settle_roots)

## The static render of the model, for the render law check. "" in a release build.
render_for_host : Box(Model) -> Str
render_for_host = |b| Law.render(view, Box.unbox(b))

## The page render of the model (`Html.render`, with the region markers of hydration), for
## scripts/prerender.mjs. "" in a release build; only the check host exports it (`render_page`).
page_for_host : Box(Model) -> Str
page_for_host = |b| Law.page(view, Box.unbox(b))

# Dev mode level 3 (docs/DEV-MODEL-KEEP.md 7.1): the model kept over a rebuild. This
# flavor has no `keep`, so both say so; the `keep` flavor (keep.roc, made from this file
# by build.zig) calls the app's `keep`. The check flavors provide them,
# as the check host calls them; the release flavors (build.zig) leave them out, so a
# release wasm does not change.
keep_save_for_host : Box(Model) -> Try(Str, Str)
keep_save_for_host = |_| Err("no keep")

keep_load_for_host : Str, Box(Model) -> Try(Box(Model), Str)
keep_load_for_host = |_, _| Err("no keep")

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

# The host does not call it. Its type makes the glue emit the layout of `Template.Pair` (a gate
# call). Only in the gates flavor (gates.roc, made by build.zig), whose host has the gate engine;
# the glue (host/roc_platform_abi.zig) is the one of that flavor.
# drop_diff_for_host (gates flavor)
