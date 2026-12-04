platform ""
	requires {
		[Model : model] for init! : Str => model,
		view : View(Model)
	}
	exposes [View]
	packages {}
	provides {
		"roc_render": render_for_host!,
	}
	targets: {
		inputs_dir: "targets/",
		wasm32: {
			inputs: ["host.wasm", app],
			output: Shared,
			exports: [],
		},
	}

import View

render_for_host! : Str => Str
render_for_host! = |flags| View.render(view, init!(flags))
