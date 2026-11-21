# `when!` under `Io.scripted`: `Ok` when true at once, else `Canceled` (no
# writes happen in the scripted host). Output: whentest.expected.
app [main!] { core: "../../../packages/core/main.roc" }

import core.Io

main! = |_args| {
	io = Io.scripted({ items: [1, 2, 3], busy: Bool.False }, [])
	a = io.when!(|m| if m.busy Err(Busy) else Ok(m.items.len()))
	b = io.when!(|m| if m.busy Ok({}) else Err(Idle))
	io.defer!(|m| { ..m, busy: Bool.False })
	echo!("${Str.inspect(a)} | ${Str.inspect(b)}\n")
	Ok({})
}
