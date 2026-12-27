platform ""
	requires { main : { fns : List(U64 -> (U64 -> U64)) } }
	exposes []
	packages {}
	provides { "roc_len": len_for_host, "roc_call": call_for_host }
	targets: { x64glibc: { inputs: [app], output: Archive } }

len_for_host : U64 -> U64
len_for_host = |_| main.fns.len()

call_for_host : U64 -> U64
call_for_host = |x|
	match main.fns.first() {
		Ok(f) => Box.unbox(Box.box(f(x)))(x)
		Err(_) => 0
	}
