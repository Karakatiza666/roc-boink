app [main!] { pf: platform "./pf/main.roc" }

import pf.Task

# A function that takes a list of closures and spawns one,
first! = |io, children|
	match children {
		[child!] => Task.spawn!(io, child!)
		_ => 0
	}

# called from closures that List.map makes.
main! = |io| {
	fs = [1].map(|url| |c| first!(c, [|_| url]))
	for f! in fs {
		_ = f!(io)
	}
	0
}
