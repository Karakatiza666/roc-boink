app [main!] { pf: platform "./pf/main.roc" }

import pf.Task
import Big

# The fiber test platform's app (docs/gpu/DESIGN.md 8.1, phase 6; from the round-3
# spike). Modes: 1 generics, 2 deep recursion overflow in a child, 3 big-frame
# recursion overflow in a child, 4 crash in a child, 5 a recursion that allocates
# at every level (canary), 6 a never-taken Box(a), 7 10,000 children.
main! : U64 => U64
main! = |mode|
	match mode {
		1 => generics!({})
		2 => overflow!(mode)
		3 => overflow!(mode)
		4 => crashes!(mode)
		5 => overflow!(mode)
		6 => box_leak!({})
		7 => many!(10_000)
		_ => 0
	}

numbers : U64 -> List(U64)
numbers = |n| {
	var $l = []
	var $i = 1
	while $i <= n {
		$l = $l.append($i)
		$i = $i + 1
	}
	$l
}

expected_str : Str
expected_str = "child one: a string long enough to be on the heap"

# Two children with different result types, a third never awaited, a
# fourth with the Box variant; one awaited twice.
generics! : {} => U64
generics! = |{}| {
	f_str = Task.spawn!(|{}| {
		Task.sleep!(20)
		Str.concat("child one: ", "a string long enough to be on the heap")
	})
	f_list = Task.spawn!(|{}| {
		Task.sleep!(5)
		numbers(1000)
	})
	_never = Task.spawn!(|{}| {
		Task.sleep!(1)
		Str.concat("never awaited: the host drops this result ", "at the end")
	})
	f_box = Task.spawn_box!(|{}| {
		Task.sleep!(3)
		{ name: Str.concat("box variant ", "with a heap string inside"), xs: numbers(10) }
	})
	f_rec = Task.spawn!(|{}| { tag: Ok(numbers(3)), s: "x" })
	s = f_str.await!() ?? "crashed"
	s_again = f_str.await!() ?? "crashed"
	l = f_list.await!() ?? []
	b = f_box.await!() ?? { name: "", xs: [] }
	r = f_rec.await!() ?? { tag: Err(Bad), s: "" }
	sum = l.fold(0, |acc, x| acc + x)
	r_ok = match r.tag {
		Ok(xs) => xs == [1, 2, 3]
		Err(_) => Bool.False
	}
	Task.log!("str: ${s}")
	Task.log!("list: ${l.len().to_str()} items, sum ${sum.to_str()}")
	Task.log!("box: ${b.name}, ${b.xs.len().to_str()} items")
	if s == expected_str and s_again == s and l.len() == 1000 and sum == 500500 and b.xs.len() == 10 and r_ok {
		1
	} else {
		0
	}
}

# Non-tail recursion: each level keeps a heap string alive.
deep : U64, Str -> U64
deep = |n, s|
	if n == 0 {
		s.count_utf8_bytes()
	} else {
		mine = Str.concat(s, "!")
		deep(n - 1, s) + mine.count_utf8_bytes()
	}

overflow! : U64 => U64
overflow! = |mode| {
	sibling = Task.spawn!(|{}| {
		Task.sleep!(30)
		Task.log!("sibling: still running after the overflow")
		numbers(100).len()
	})
	bad = Task.spawn!(|{}| {
		Task.sleep!(5)
		Task.log!("child: recursing until the stack overflows")
		if mode == 2 deep(100_000_000, "abc") else if mode == 5 deep(100_000_000, "a string longer than twenty-three bytes") else Big.big(100_000_000, 7)
	})
	ok_after = Task.spawn!(|{}| {
		Task.sleep!(40)
		"started before, finished after"
	})
	r_bad = bad.await!()
	r_sib = sibling.await!()
	r_after = ok_after.await!()
	Task.log!("bad: ${Str.inspect(r_bad)}, sibling: ${Str.inspect(r_sib)}, after: ${Str.inspect(r_after)}")
	match (r_bad, r_sib, r_after) {
		(Err(Crashed), Ok(100), Ok(_)) => 1
		_ => 0
	}
}

crashes! : U64 => U64
crashes! = |mode| {
	a = Task.spawn!(|{}| {
		Task.sleep!(10)
		numbers(50).len()
	})
	c = Task.spawn!(|{}| {
		Task.sleep!(5)
		held = numbers(mode * 5) # 20, known only at run time
		if held.len() > 10 crash "child crashes on purpose" else held.len()
	})
	d = Task.spawn!(|{}| {
		Task.sleep!(20)
		Str.concat("after the crash ", "this child still finishes")
	})
	r = (c.await!(), a.await!(), d.await!())
	Task.log!("crash test: ${Str.inspect(r)}")
	match r {
		(Err(Crashed), Ok(50), Ok(_)) => 1
		_ => 0
	}
}

# A Box-variant child that is never awaited: the host cannot drop a Box(a).
box_leak! : {} => U64
box_leak! = |{}| {
	_never = Task.spawn_box!(|{}| Str.concat("a heap string that nobody ", "takes from the host"))
	_never_thunk = Task.spawn!(|{}| Str.concat("a heap string that nobody ", "takes from the host"))
	Task.sleep!(5)
	1
}

# Spawn n children at once, then await them all in order.
many! : U64 => U64
many! = |n| {
	var $futs = []
	var $i = 0
	while $i < n {
		k = $i
		$futs = $futs.append(Task.spawn!(|{}| Str.concat("child number ", k.to_str())))
		$i = $i + 1
	}
	var $total = 0
	for fut in $futs {
		s = fut.await!() ?? ""
		$total = $total + s.count_utf8_bytes()
	}
	$total
}
