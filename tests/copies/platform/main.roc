platform ""
	requires {
		[Model : model] for main : App(model)
	}
	exposes [App]
	packages {
	}
	provides {
		"roc_copies_cases": cases_for_host,
		"roc_copies_drop": drop_for_host,
		"roc_copies_init": init_for_host,
		"roc_copies_turn": turn_for_host,
	}
	hosted {
	}
	targets: {
		inputs_dir: "targets/",
		# The hosts (host/host.zig), built by run.sh: no C library.
		x64musl: {
			inputs: ["libhost.a", app],
			output: Exe,
		},
		wasm32: {
			inputs: ["host.wasm", app],
			output: Shared,
			exports: ["copies_run"],
		},
	}

import App

# The platform of the copy check (tests/copies). The host keeps the model in a box, as the
# frame loop of a roc-boink host does: one call of `roc_copies_turn` is one turn. The host
# counts the Roc allocations of each turn, less the new box of the model.

cases_for_host : U64 -> U64
cases_for_host = |_| main.cases

init_for_host : U64, U64 -> Box(Model)
init_for_host = |case, n| Box.box((main.init)(case, n))

turn_for_host : Box(Model), U64, List(U8) -> Box(Model)
turn_for_host = |b, case, fixed| Box.box((main.turn)(Box.unbox(b), case, fixed))

drop_for_host : Box(Model) -> {}
drop_for_host = |_| {}
