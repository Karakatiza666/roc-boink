## The macOS platform (docs/TEMPLATE_TARGETS.md 3.5, step T12): a native AppKit app.
## The host is the Zig engine adapter (`engine/`, T13: `hostlib/engine` with the
## `.tree` output and the C ABI `boink_engine_*`) and the Swift backend (`host/`, T14:
## an applier of the op list over the AppKit views of roc-native-macos). The views
## come from `packages/macos` (`Mac.roc`, layer 3).
##
## The app gives its view as template ops (`ops`, decision D7): the host compiles
## them, and the `View` tree is not built for it. A `.boink` app exposes the module's
## `ops` (`ops = Counter.ops`); an L3 app lowers its view
## (`ops = |ctx_for, _settle!| Template.lower_checked(view, ctx_for)`). `view` stays for
## the static render (`roc_render`), which the replay tests compare with. The second
## argument of `ops` is the settle of an await part; this host has no await yet (AW2 is
## web, desktop and DVUI), so it settles nothing and an await stays pending.
##
## Effects, stage 1: timers (`Host.roc`). No `Io` tasks yet (T4f, T17). Apps import
## the platform as `pf`.
platform ""
	requires {
		[Model : model] for init! : Str, Ctx(Model) => Model,
		ops : (U32 -> Ctx(Model)), (U32, View(Model) => {}) -> Template(Model),
		view : View(Model)
	}
	exposes []
	packages {
		# The core package (layer 2). Apps add this same path, so the app,
		# `packages/macos` and the platform see one nominal `View`, `Ctx` and `Template`.
		core: "../../packages/core/main.roc",
		# The Roc nightly that this platform is built and tested with.
		roc: "nightly-2026-11-15-f25da45",
	}
	provides {
		"roc_drop_diff": drop_diff_for_host,
		"roc_drop_hole": drop_hole_for_host,
		"roc_drop_keys": drop_keys_for_host,
		"roc_drop_model": drop_model_for_host,
		"roc_drop_str": drop_str_for_host,
		"roc_init": init_for_host!,
		"roc_inspect": inspect_for_host,
		"roc_render": render_for_host,
		"roc_view": view_for_host,
	}
	hosted {
		"roc_cancel": Host.cancel!,
		"roc_edit": Host.edit!,
		"roc_fail": Host.fail!,
		"roc_log": Host.log!,
		"roc_timer": Host.timer!,
	}
	targets: {
		inputs_dir: "targets/",
		# The host (`libhost.a`: the Swift host with the Zig engine adapter, made by
		# `scripts/macos.sh host` on the Mac), then libobjc, the Swift runtime libraries
		# and the frameworks of AppKit, whose .tbd stubs come from the Mac's own SDK
		# (never downloaded, never shipped; docs/BOINK_MACOS_HANDOVER.md O3).
		arm64mac: {
			inputs: ["libhost.a", app, "libobjc.tbd", "libswiftCore.tbd", "libswiftFoundation.tbd", "libswiftDispatch.tbd", "libswiftObjectiveC.tbd", "AppKit.tbd", "CoreFoundation.tbd", "CoreGraphics.tbd", "Foundation.tbd", "QuartzCore.tbd"],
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

import core.View
import core.Ctx
import core.Out
import core.Template
import Host

# The host keeps the model as an opaque `Box(Model)`. It calls holes, handlers,
# branches and replies as boxed functions (core.Template), so it never sees the
# model layout. A boxed function takes one record and consumes it: the host adds
# a reference to the model first when it keeps the model.

# The root block has handle 0, so replies of `init!` go to the root.
init_for_host! : Str => Box(Model)
init_for_host! = |flags| Box.box(init!(flags, ctx_for(0)))

## The view as template ops (D7). The engine adapter compiles them (T13).
view_for_host : {} -> Template(Model)
view_for_host = |{}| ops(ctx_for, |_, _| {})

## The static render of the model: the node tree as markup (`View.render`), for
## the replay tests (T13) and the scripted runs.
render_for_host : Box(Model) -> Str
render_for_host = |b| View.render(view, Box.unbox(b))

# The model as text (`Str.inspect`), for `expect model` in test scripts.
inspect_for_host : Box(Model) -> Str
inspect_for_host = |b| Str.inspect(Box.unbox(b))

# The Ctx of a block: the hosted functions. A reply carries the block handle.
# One box for all effects, so the reply code is not repeated for each effect.
ctx_for : U32 -> Ctx(Model)
ctx_for = |block| {
	send!: |q|
		match q {
			Reply(e, reply) => {
				r = Box.box(|{ model, env, status, headers, body, time, value }| apply(model, reply({ status, headers, body, time, value }), env))
				match e {
					Timer(k, ms) => Host.timer!(block, k, ms, r)
					# Effects stage 2 (T17): until then, a failed reply.
					Http(_, _, _, _, _) | HttpFile(_, _, _, _) | Digest(_, _) | DigestFile(_, _) | Url => Host.fail!(block, r)
				}
			}
			Task(_) => crash "macOS platform: no tasks in stage 1 (docs/TEMPLATE_TARGETS.md T4f, T17)"
		},
	say!: |kind, a, b|
		match kind {
			1 => Host.cancel!(a)
			2 => Host.log!(a)
			# An edit report (W5): the host passes it to the engine during the handler.
			10 => Host.edit!(a, b)
			# Navigation, ports, modals and focus by selector have no macOS meaning yet.
			_ => {}
		},
	# No `Io` tasks in stage 1, so nothing calls it (Ctx.access!: a platform without
	# tasks gives a function that crashes).
	access!: |_, _| crash "macOS platform: no tasks in stage 1 (docs/TEMPLATE_TARGETS.md T4f, T17)",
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
