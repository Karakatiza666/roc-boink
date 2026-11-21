platform ""
	requires { main! : Task.Io => U64 }
	exposes [Task]
	packages {}
	provides { "roc_main": main_for_host! }
	hosted {
		"roc_spawn": Host.spawn!,
	}
	targets: {
		inputs_dir: "targets/",
		x64glibc: { inputs: [app], output: Archive },
	}

import Host
import Task

main_for_host! : U64 => U64
main_for_host! = |n| main!(|k| k + n)
