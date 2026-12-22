platform ""
	requires {
		run! : () => Str
	}
	exposes [Host]
	packages {
		roc: "nightly-2026-12-16-0107675",
	}
	provides {
		"roc_spec_main": main_for_host!,
	}
	hosted {
		"roc_arg": Host.arg!,
		"roc_cell_put": Host.cell_put!,
		"roc_cell_take": Host.cell_take!,
		"roc_print": Host.print!,
	}
	targets: {
		inputs_dir: "targets/",
		x64glibc: {
			inputs: [app],
			output: Archive,
		},
	}

import Host

# A test-only platform for the GPU tests on the CPU (scripts/gpu-packages-test.sh): the app's
# effectful `run!` gives the report, and the host's cells hold the state of a fake GPU. The
# host is platforms/spec/host/main.zig.
main_for_host! : U32 => I32
main_for_host! = |_count| {
	Host.print!(run!())
	0
}
