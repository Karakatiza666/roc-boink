platform ""
	requires { main! : U64 => U64 }
	exposes [Task]
	packages {}
	provides { "roc_main": main_for_host! }
	hosted {
		"roc_spawn": Host.spawn!,
		"roc_join": Host.join!,
		"roc_take": Host.take!,
		"roc_spawn_box": Host.spawn_box!,
		"roc_take_box": Host.take_box!,
		"roc_sleep": Host.sleep!,
		"roc_log": Host.log!,
	}
	targets: {
		inputs_dir: "targets/",
		x64glibc: { inputs: [app], output: Archive },
		# Milestone M7: the other hosts' targets (scripts/desktop.sh fiberpf builds the
		# app for the target of the machine it runs on).
		arm64glibc: { inputs: [app], output: Archive },
		arm64mac: { inputs: [app], output: Archive },
		x64mac: { inputs: [app], output: Archive },
	}

import Host
import Task

main_for_host! : U64 => U64
main_for_host! = |n| main!(n)
