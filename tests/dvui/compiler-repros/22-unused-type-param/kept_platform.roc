platform ""
	requires {
		main : { handles : Types.Handles, parts : Types.Parts, view : Types.Handles -> Str, part_view : Types.Parts -> Str }
	}
	exposes [Types]
	packages { core: "../../../../packages/core/main.roc", devmode: "../../../../packages/devmode/main.roc" }
	provides { "roc_app": app_for_host! }
	targets: {
		inputs_dir: "targets/",
		x64musl: {
			inputs: [app],
			output: Archive,
		},
	}

import Types

app_for_host! : {} => { handles : Types.Handles, parts : Types.Parts, view : Box((Types.Handles -> Str)), part_view : Box((Types.Parts -> Str)) }
app_for_host! = |_| { handles: main.handles, parts: main.parts, view: Box.box(main.view), part_view: Box.box(main.part_view) }
