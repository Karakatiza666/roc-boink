platform ""
	requires {
		main! : {} => {}
	}
	exposes []
	packages {
		roc: "nightly-2026-11-30-67e986d",
	}
	provides {
		"roc_boink_tool_main": main_for_host!,
	}
	targets: {
		inputs_dir: "targets/",
		# The host (`libhost.a`, `zig build boink-tool-host`) is boink itself, with Zig's own
		# start code, so `roc build` of the app gives the boink executable (a static PIE).
		x64musl: {
			inputs: ["libhost.a", app],
			output: Exe,
		},
		arm64musl: {
			inputs: ["libhost.a", app],
			output: Exe,
		},
		x64mac: {
			inputs: ["libhost.a", app],
			output: Exe,
		},
		arm64mac: {
			inputs: ["libhost.a", app],
			output: Exe,
		},
		# x64win links with lld-link /nodefaultlib: the import libraries of the two DLLs that
		# boink calls come after the app (scripts/boink-tool-win-libs.sh).
		x64win: {
			inputs: ["libhost.a", app, "kernel32.lib", "ntdll.lib"],
			output: Exe,
		},
	}

# The boink tool platform (TL1): `tln tool install Karakatiza666/roc-boink/boink` builds the
# app bundle `boink-<hash>.tar.zst` (platforms/boink-tool/app/main.roc) on this platform. The
# app's `main!` does nothing; the host runs boink's command line.

main_for_host! : U32 => I32
main_for_host! = |_version| {
	main!({})
	0
}
