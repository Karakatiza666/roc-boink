platform ""
	requires {
		main : { handles : Kept.Handles, parts : Kept.Parts, view : Kept.Handles -> Str, part_view : Kept.Parts -> Str }
	}
	exposes [Kept]
	packages { core: "../../../../packages/core/main.roc", devmode: "../../../../packages/devmode/main.roc" }
	provides { "roc_app": app_for_host! }
	targets: {
		inputs_dir: "targets/",
		x64musl: {
			inputs: [app],
			output: Archive,
		},
	}

import Kept

app_for_host! : {} => { handles : Kept.Handles, parts : Kept.Parts, view : Box((Kept.Handles -> Str)), part_view : Box((Kept.Parts -> Str)) }
app_for_host! = |_| { handles: main.handles, parts: main.parts, view: Box.box(main.view), part_view: Box.box(main.part_view) }
