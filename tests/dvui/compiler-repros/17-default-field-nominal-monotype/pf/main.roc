platform ""
	requires {
		[Model : model] for main : App(model)
	}
	exposes [App]
	packages {
		core: "../../../../../packages/core/main.roc",
	}
	provides {
		"roc_init": init_for_host!,
		"roc_load": load_for_host,
		"roc_save": save_for_host,
		"roc_view": view_for_host,
	}
	hosted {
		"roc_log": Host.log!,
	}
	targets: {
		inputs_dir: "targets/",
		x64glibc: {
			inputs: [app],
			output: Archive,
		},
	}

import Host
import App
import core.Ctx
import core.View

init_for_host! : Str => Box(Model)
init_for_host! = |flags| Box.box((main.init!)(flags, Ctx.none({})))

save_for_host : Box(Model) -> Try(Str, Str)
save_for_host = |b| (main.keep.save)(Box.unbox(b))

load_for_host : Str, Box(Model) -> Try(Box(Model), Str)
load_for_host = |text, b| (main.keep.load)(text, Box.unbox(b)).map_ok(|m| Box.box(m))

view_for_host : Box(Model) -> Str
view_for_host = |b|
	match main.?ops {
		Ok(ops) => ops(7)
		Err(MissingField) => View.render(main.view, Box.unbox(b))
	}
