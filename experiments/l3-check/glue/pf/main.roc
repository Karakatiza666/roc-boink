platform ""
	requires { main! : {} => {} }
	exposes []
	packages {}
	provides { "roc_main": main_for_host! }
	hosted {
		"roc_dump": Host.dump!,
		"roc_dump_extra": Host.dump_extra!,
	}
	targets: {
		inputs_dir: "targets/",
		x64glibc: { inputs: [app], output: Archive },
	}

import Host

main_for_host! : {} => {}
main_for_host! = |{}| main!({})
