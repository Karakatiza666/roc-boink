platform ""
	requires {
		main : M
	}
	exposes [W, M]
	packages {}
	provides {
		"roc_fork_join": fork_join_for_host,
		"roc_kernel": kernel_for_host,
		"roc_service": service_for_host,
	}
	targets: {
		inputs_dir: "targets/",
		x64glibc: {
			inputs: [app],
			output: Archive,
		},
	}

import W
import M

kernel_for_host : U32, U32, Try(Box(W.Lane), {}), List(U8), List(U8) -> (Try(Box(W.Lane), {}), List(U8))
kernel_for_host = |si, ki, lane, bytes, chunk|
	match main.?services {
		Ok(services) => W.kernel_step(services, si, ki, lane, bytes, chunk)
		Err(MissingField) => crash "no services"
	}


service_for_host : Try(Box(W.Run), {}), List(U8) -> W.HostTurn
service_for_host = |run, msg|
	match main.?services {
		Ok(services) => W.serve(services, run, msg)
		Err(MissingField) => crash "no services"
	}

fork_join_for_host : Box(W.Join), List(List(U8)), List(U8) -> W.HostTurn
fork_join_for_host = |join, results, shared|
	match main.?services {
		Ok(_) => W.fork_join(join, results, shared)
		Err(MissingField) => crash "no services"
	}
