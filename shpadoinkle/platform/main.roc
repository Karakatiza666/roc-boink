platform ""
	requires {
		[Model : model] for init! : Str, Ctx(Model) => Model,
		view : Html(Model)
	}
	exposes []
	packages {
		# The static render for the render law check. A release build replaces
		# it with ../law/release/main.roc (scripts/roc-build-app.sh).
		law: "../law/check/main.roc",
		# Apps add this same path and `import shp.Html`, so the app and the
		# platform see one nominal `Html` type.
		shp: "../../package/core.roc",
	}
	provides {
		"roc_drop_hole": drop_hole_for_host,
		"roc_drop_keys": drop_keys_for_host,
		"roc_drop_model": drop_model_for_host,
		"roc_drop_str": drop_str_for_host,
		"roc_init": init_for_host!,
		"roc_render": render_for_host,
		"roc_view": view_for_host,
	}
	hosted {
		"roc_await_http": Host.await_http!,
		"roc_await_sleep": Host.await_sleep!,
		"roc_cancel": Host.cancel!,
		"roc_close_modal": Host.close_modal!,
		"roc_digest": Host.digest!,
		"roc_digest_file": Host.digest_file!,
		"roc_http": Host.http!,
		"roc_http_file": Host.http_file!,
		"roc_log": Host.log!,
		"roc_navigate": Host.navigate!,
		"roc_port": Host.port!,
		"roc_push_url": Host.push_url!,
		"roc_replace_url": Host.replace_url!,
		"roc_show_modal": Host.show_modal!,
		"roc_task": Host.task!,
		"roc_timer": Host.timer!,
		"roc_url": Host.url!,
	}
	targets: {
		inputs_dir: "targets/",
		wasm32: {
			inputs: ["host.wasm", app],
			output: Shared,
			exports: ["debug_on", "debug_report", "heap_live", "start", "dispatch", "render_static", "fire", "reply_http", "reply_time", "reply_bytes", "reply_str", "run_task", "finish_task", "drop_reply", "effects_ptr", "effects_len", "effects_clear", "cmd_ptr", "cmd_len", "log_ptr", "log_len", "log_clear", "js_alloc", "stack_canary_ok", "heap_used", "dealloc_miss", "stat_calls", "stat_ops", "stat_dropped", "stat_write", "live_blocks"],
		},
	}

import shp.Html
import law.Law
import shp.Ctx
import shp.Out
import shp.Await
import Template
import Host

# The host keeps the model as an opaque `Box(Model)`. It calls holes,
# handlers, branches and replies as boxed functions (Template.roc), so it
# never sees the model layout. A boxed function takes one record and consumes
# it: the host adds a reference to the model first when it keeps the model.

# The root block has handle 0, so replies of `init!` go to the root.
init_for_host! : Str => Box(Model)
init_for_host! = |flags| Box.box(init!(flags, ctx_for(0)))

# The Ctx of a block: the hosted functions. A reply carries the block handle.
# The host calls the boxed reply with the model, the env of the block at reply time and the payload.
ctx_for : U32 -> Ctx(Model)
ctx_for = |block| {
	send_http!: |m, u, h, b, t, reply| Host.http!(block, m, u, h, b, t, Box.box(|r| apply(r.model, reply(http_response(r)), r.env))),
	send_http_file!: |m, u, h, f, reply| Host.http_file!(block, m, u, h, f, Box.box(|r| apply(r.model, reply(http_response(r)), r.env))),
	send_timer!: |k, ms, reply| Host.timer!(block, k, ms, Box.box(|r| apply(r.model, reply(r.time), r.env))),
	send_cancel!: |k| Host.cancel!(k),
	send_digest!: |a, b, reply| Host.digest!(block, a, b, Box.box(|r| apply(r.model, reply(r.bytes), r.env))),
	send_digest_file!: |a, f, reply| Host.digest_file!(block, a, f, Box.box(|r| apply(r.model, reply(r.bytes), r.env))),
	send_url!: |reply| Host.url!(block, Box.box(|r| apply(r.model, reply(r.value), r.env))),
	send_log!: |m| Host.log!(m),
	send_navigate!: |u| Host.navigate!(u),
	send_push_url!: |u| Host.push_url!(u),
	send_replace_url!: |u| Host.replace_url!(u),
	send_port!: |n, v| Host.port!(n, v),
	send_show_modal!: |sel| Host.show_modal!(sel),
	send_close_modal!: |sel| Host.close_modal!(sel),
	# Experimental: the task runs in a JSPI call and gives the reply.
	send_task!: |task!| Host.task!(block, Box.box(|_| Box.box(after_task(task!(await_for({})))))),
}

# The direct-style capability of a task (Await.roc).
await_for : {} -> Await
await_for = |{}| Await.new(|m, u, b| Host.await_http!(m, u, b), |ms| Host.await_sleep!(ms))

after_task : Out.Reply(Model) -> ({ model : Box(Model), env : List(U64) } -> Box(Model))
after_task = |reply| |r| apply(r.model, reply, r.env)

## The view as template ops. The host compiles them (shpadoinkle/host/compile.zig).
view_for_host : {} -> Template(Model)
view_for_host = |{}| Template.lower(view, ctx_for)

## The static render of the model, for the render law check. "" in a release build.
render_for_host : Box(Model) -> Str
render_for_host = |b| Law.render(view, Box.unbox(b))

# Apply a reply. The model box is consumed, so the write is in place.
apply : Box(Model), Out.Reply(Model), List(U64) -> Box(Model)
apply = |b, f, env| Box.box(f(Box.unbox(b), env, 0))

# The HTTP payload from the host: headers come as "name\tvalue" lines.
http_response : { model : Box(Model), env : List(U64), status : U16, headers : Str, body : List(U8) } -> { status : U16, headers : List({ name : Str, value : Str }), body : List(U8) }
http_response = |r| { status: r.status, headers: header_list(r.headers), body: r.body }

header_list : Str -> List({ name : Str, value : Str })
header_list = |text|
	text.split_on("\n").keep_oks(
		|line|
			match line.split_first("\t") {
				Ok({ before, after }) => Ok({ name: before, value: after })
				Err(_) => Err(NoHeader)
			},
	)

expect header_list("a\t1\nb\tx\ty") == [{ name: "a", value: "1" }, { name: "b", value: "x\ty" }]

expect header_list("") == []

drop_str_for_host : Str -> {}
drop_str_for_host = |_| {}

drop_keys_for_host : List(Str) -> {}
drop_keys_for_host = |_| {}

drop_model_for_host : Box(Model) -> {}
drop_model_for_host = |_| {}

# The host does not call it. Its type makes the glue emit the layout of `Template.Call`.
drop_hole_for_host : Box((Template.Call(Model) -> Str)) -> {}
drop_hole_for_host = |_| {}
