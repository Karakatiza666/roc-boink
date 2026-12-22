platform ""
	requires {
		run : Str -> Str
	}
	exposes []
	packages {
		roc: "nightly-2026-12-16-0107675",
	}
	provides {
		"roc_spec_main": main_for_host!,
	}
	hosted {
		"roc_arg": Host.arg!,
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

# A test-only platform for timings (tests/numeric/timing.sh): the app's `run` gets the first
# command-line argument and its text is printed. The host is platforms/spec/host/main.zig.
main_for_host! : U32 => I32
main_for_host! = |_count| {
	Host.print!(run(Host.arg!(0)))
	0
}
