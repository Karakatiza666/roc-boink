# The CPU twins of the cases of tests/wgsl/gpu/cases: each kernel run by `Interp` on the inputs
# of its case, printed as hex lines (tests/wgsl/gpu/gen.sh with the reify compiler). A line is
# `//@@ CASE in|out BINDING HEX`; `//!!` lines say what failed. The inputs are the ones the
# manifests give as `init`, and gen.sh checks them. `double`, `escape`, `flags`, `searched` and the
# output-kind kernels (`place`, `touches`, `binned`, `contacts`) are
# the functions of tests/wgsl/main.roc; the mandelbrot kernels are `mandelbrot.Math` (scripts/mandelbrot-kernels.sh).
# The twin of the scan is `Scan.exclusive` (tests/wgsl/skeleton), not `Interp`.
app [main!] { mandelbrot: "../../../packages/mandelbrot/main.roc", wgsl: "../../../packages/wgsl/main.roc", scan: "../skeleton/main.roc" }

import wgsl.Wgsl
import wgsl.Interp
import mandelbrot.Math
import scan.Scan

Value : Interp.Value

ids : U64 -> List(U32)
ids = |n| List.repeat(0, n).map_with_index(|_, i| i.to_u32_wrap())

reduce : Wgsl.Id, { params : Wgsl.Buffer(Math.ReduceParams), words : Wgsl.Buffer(U32) } -> U32
reduce = |id, inputs| Math.reduce(id.index, inputs)

direct : Wgsl.Id, { params : Wgsl.Buffer(Math.DirectParams), state : Wgsl.Buffer(Math.DirectState) } -> Math.DirectState
direct = |id, inputs| Math.direct(id.index, inputs)

double : Wgsl.Id, { xs : Wgsl.Buffer(F32) } -> F32
double = |id, inputs| inputs.xs.at(id.index) * 2

escape : Wgsl.Id, { xs : Wgsl.Buffer({ v : F32, n : U32 }), params : Wgsl.Buffer({ limit : U32 }) } -> { out : F32, i : U32 }
escape = |id, inputs| {
	x = inputs.xs.at(id.index)
	limit = inputs.params.at(0).limit
	var $z = x.v
	var $i = 0
	while $i < limit {
		$z = $z * $z + 0.25
		if $z > 4.0 {
			break
		}
		$i = $i.plus_wrap(1)
	}
	{ out: $z, i: $i }
}

Vec2 := { x : F32, y : F32 }

Point := { at : Vec2, w : F32, live : Bool }

Wrapped := { point : Point, pair : (U32, Bool), seen : Bool }

flip : Point -> Point
flip = |p| { at: { x: p.at.y, y: p.at.x }, w: p.w, live: !p.live }

flags : Wgsl.Id, { items : Wgsl.Buffer(Wrapped), extra : Wgsl.Buffer((F32, Bool)) } -> Wrapped
flags = |id, inputs| {
	item = inputs.items.at(id.index)
	(add, take) = inputs.extra.at(id.index)
	(count, odd) = item.pair
	moved = flip(item.point)
	w = if (take) moved.w + add else moved.w
	point = { at: moved.at, w, live: moved.live }
	{ point, pair: (count.plus_wrap(1), !odd), seen: item.seen or take }
}

searched : Wgsl.Id, { xs : Wgsl.Buffer(U32) } -> { found : Wgsl.Own(U32), turns : Wgsl.Own(U32) }
searched = |id, inputs| {
	x = inputs.xs.at(id.index)
	for k in 0.U32..<4 {
		if x == k {
			return { found: Wgsl.own(1), turns: Wgsl.own(k) }
		}
	}
	{ found: Wgsl.own(0), turns: Wgsl.own(4) }
}

# ---- output kinds: the kernels of tests/wgsl/main.roc ----

Ranked : { key : U32, rank : U32 }

PlaceIn : { ranked : Wgsl.Buffer(Ranked), params : Wgsl.Buffer({ n : U32 }) }

place : Wgsl.Id, PlaceIn -> Wgsl.Scatter(U32)
place = |id, inputs| {
	if id.index >= inputs.params.at(0).n {
		return Skip
	}
	e = inputs.ranked.at(id.index)
	Write(e.rank, e.key)
}

Touch := { body : U32, deep : Bool, depth : F32 }

Ball : { y : F32, r : F32 }

TouchIn : { balls : Wgsl.Buffer(Ball), params : Wgsl.Buffer({ n : U32, floor : F32 }) }

touches : Wgsl.Id, TouchIn -> Wgsl.Append(Touch)
touches = |id, inputs| {
	p = inputs.params.at(0)
	if id.index >= p.n {
		return Skip
	}
	b = inputs.balls.at(id.index)
	depth = p.floor - (b.y - b.r)
	if (depth > 0) Push(Touch.({ body: id.index, deep: depth > 1, depth })) else Skip
}

BinOut : { count : Wgsl.Sum(U32), high : Wgsl.Max(I32), low : Wgsl.Min(I32), mask : Wgsl.Or(U32), seen : Wgsl.Own(U32), total : Wgsl.SumWrap(U32) }

binned : Wgsl.Id, { xs : Wgsl.Buffer(I32) } -> BinOut
binned = |id, inputs| {
	x = inputs.xs.at(id.index)
	bin = x.to_u32_wrap().bitwise_and(3)
	{
		count: Bin(bin, 1),
		high: Bin(bin, x),
		low: if (x == 0) Skip else Bin(bin, x),
		mask: Bin(bin, x.to_u32_wrap()),
		seen: Wgsl.own(bin),
		total: Bin(0, x.to_u32_wrap()),
	}
}

ContactOut : { deep : Wgsl.Sum(U32), hits : Wgsl.Append(U32), marks : Wgsl.Scatter(F32) }

contacts : Wgsl.Id, TouchIn -> ContactOut
contacts = |id, inputs| {
	p = inputs.params.at(0)
	if id.index >= p.n {
		return { deep: Skip, hits: Skip, marks: Skip }
	}
	b = inputs.balls.at(id.index)
	depth = p.floor - (b.y - b.r)
	{
		deep: if (depth > 1) Bin(0, 1) else Skip,
		hits: if (depth > 0) Push(id.index) else Skip,
		marks: Write(p.n - 1 - id.index, depth),
	}
}

# ---- bytes ----

digits : List(Str)
digits = ["0", "1", "2", "3", "4", "5", "6", "7", "8", "9", "a", "b", "c", "d", "e", "f"]

hex : List(U8) -> Str
hex = |bytes| Str.join_with(
	bytes.map(|b| "${digits.get((b.div_trunc_by(16)).to_u64()) ?? "0"}${digits.get((b.rem_by(16)).to_u64()) ?? "0"}"),
	"",
)

# The layout slot `n` of a compiled kernel.
slot_of : Try(Wgsl.Compiled, Wgsl.Error), U32 -> Try(Wgsl.Slot, [NoSlot])
slot_of = |compiled, n| match compiled {
	Ok(c) => match List.find_first(c.layout, |s| s.slot == n) {
		Ok(found) => Ok(found)
		Err(_) => Err(NoSlot)
	}
	Err(_) => Err(NoSlot)
}

# The line of one input buffer, packed by its layout slot.
in_line : Str, U32, Try(Wgsl.Slot, [NoSlot]), List(Value) -> Str
in_line = |name, binding, slot, items| match slot {
	Ok(s) => match Interp.pack(s, items) {
		Ok(bytes) => "//@@ ${name} in ${binding.to_str()} ${hex(bytes)}"
		Err(e) => "//!! ${name} in ${binding.to_str()}: ${e.to_str()}"
	}
	Err(_) => "//!! ${name} in ${binding.to_str()}: no layout slot"
}

# The line of one output buffer: the items of `Interp.dispatch`, packed by its layout slot.
out_line : Str, U32, Try(Wgsl.Slot, [NoSlot]), Try(List(Value), Interp.Error) -> Str
out_line = |name, binding, slot, result| match result {
	Ok(items) => match slot {
		Ok(s) => match Interp.pack(s, items) {
			Ok(bytes) => "//@@ ${name} out ${binding.to_str()} ${hex(bytes)}"
			Err(e) => "//!! ${name} out ${binding.to_str()}: ${e.to_str()}"
		}
		Err(_) => "//!! ${name} out ${binding.to_str()}: no layout slot"
	}
	Err(e) => "//!! ${name} out ${binding.to_str()}: ${e.to_str()}"
}

# ---- the cases ----

field : Str, Value -> { name : Str, value : Value }
field = |name, value| { name, value }

mandelbrot_reduce_count : List(Str)
mandelbrot_reduce_count = {
	name = "mandelbrot_reduce_count"
	compiled = Wgsl.compile(reduce)
	params = [Value.Fields([field("block", Value.U32(1)), field("len", Value.U32(40)), field("mode", Value.U32(0)), field("stride", Value.U32(1)), field("width", Value.U32(40))])]
	words = ids(40).map(|i| Value.U32(if i.rem_by(3) == 0 0 else i + 1))
	buffers = [{ name: "params", items: params }, { name: "words", items: words }]
	result = Interp.dispatch(Wgsl.describe(reduce), buffers, 3)
	[
		in_line(name, 0, slot_of(compiled, 0), params),
		in_line(name, 1, slot_of(compiled, 1), words),
		out_line(name, 2, slot_of(compiled, 2), result),
	]
}

mandelbrot_reduce_sum : List(Str)
mandelbrot_reduce_sum = {
	name = "mandelbrot_reduce_sum"
	compiled = Wgsl.compile(reduce)
	params = [Value.Fields([field("block", Value.U32(1)), field("len", Value.U32(40)), field("mode", Value.U32(1)), field("stride", Value.U32(2)), field("width", Value.U32(40))])]
	words = ids(80).map(|i| Value.U32((i * 7).rem_by(11) + 1))
	buffers = [{ name: "params", items: params }, { name: "words", items: words }]
	result = Interp.dispatch(Wgsl.describe(reduce), buffers, 3)
	[
		in_line(name, 0, slot_of(compiled, 0), params),
		in_line(name, 1, slot_of(compiled, 1), words),
		out_line(name, 2, slot_of(compiled, 2), result),
	]
}

mandelbrot_direct : List(Str)
mandelbrot_direct = {
	# Outside the two parts that `Math.interior` proves: pixels that leave, and pixels that run to the limit.
	name = "mandelbrot_direct"
	compiled = Wgsl.compile(direct)
	params = [
		Value.Fields([
			field("block", Value.U32(1)),
			field("chunk", Value.U32(20)),
			field("ci", Value.F32(0.5)),
			field("cr", Value.F32(-0.5)),
			field("fresh", Value.U32(0)),
			field("height", Value.U32(2)),
			field("limit", Value.U32(20)),
			field("off_x", Value.F32(0.0)),
			field("off_y", Value.F32(0.0)),
			field("step", Value.F32(0.25)),
			field("width", Value.U32(4)),
		]),
	]
	state = ids(8).map(|_| Value.Fields([field("done", Value.U32(0)), field("n", Value.U32(0)), field("zi", Value.F32(0.0)), field("zr", Value.F32(0.0))]))
	buffers = [{ name: "params", items: params }, { name: "state", items: state }]
	result = Interp.dispatch(Wgsl.describe(direct), buffers, 8)
	[
		in_line(name, 0, slot_of(compiled, 0), params),
		in_line(name, 1, slot_of(compiled, 1), state),
		out_line(name, 2, slot_of(compiled, 2), result),
	]
}

wgsl_double : List(Str)
wgsl_double = {
	name = "wgsl_double"
	compiled = Wgsl.compile(double)
	xs = [0, 1.5, -2.25, 1e-30, 3.4e38].map(|x| Value.F32(x))
	buffers = [{ name: "xs", items: xs }]
	result = Interp.dispatch(Wgsl.describe(double), buffers, 5)
	[
		in_line(name, 0, slot_of(compiled, 0), xs),
		out_line(name, 1, slot_of(compiled, 1), result),
	]
}

wgsl_escape : List(Str)
wgsl_escape = {
	name = "wgsl_escape"
	compiled = Wgsl.compile(escape)
	params = [Value.Fields([field("limit", Value.U32(50))])]
	xs = [{ v: 0, n: 0 }, { v: 0.4, n: 1 }, { v: 0.6, n: 2 }, { v: 1.5, n: 3 }, { v: -2.5, n: 4 }].map(
		|x| Value.Fields([field("n", Value.U32(x.n)), field("v", Value.F32(x.v))]),
	)
	buffers = [{ name: "params", items: params }, { name: "xs", items: xs }]
	result = Interp.dispatch(Wgsl.describe(escape), buffers, 5)
	[
		in_line(name, 0, slot_of(compiled, 0), params),
		in_line(name, 1, slot_of(compiled, 1), xs),
		out_line(name, 2, slot_of(compiled, 2), result),
	]
}

# One item of `flags`: the pair, the point and the flag of its result.
wrapped : U32, Bool, F32, F32, F32, Bool, Bool -> Value
wrapped = |n, odd, x, y, w, live, seen| Value.Fields([
	field("pair", Value.Tuple([Value.U32(n), Value.Boolean(odd)])),
	field("point", Value.Fields([field("at", Value.Fields([field("x", Value.F32(x)), field("y", Value.F32(y))])), field("live", Value.Boolean(live)), field("w", Value.F32(w))])),
	field("seen", Value.Boolean(seen)),
])

wgsl_flags : List(Str)
wgsl_flags = {
	name = "wgsl_flags"
	compiled = Wgsl.compile(flags)
	extra = [(10, Bool.True), (20, Bool.False), (30, Bool.False)].map(|(x, take)| Value.Tuple([Value.F32(x), Value.Boolean(take)]))
	items = [wrapped(4, Bool.False, 1, 2, 3, Bool.True, Bool.False), wrapped(0, Bool.True, -1, 0.5, 0, Bool.False, Bool.True), wrapped(7, Bool.True, 8, -8, 2, Bool.True, Bool.False)]
	buffers = [{ name: "extra", items: extra }, { name: "items", items }]
	result = Interp.dispatch(Wgsl.describe(flags), buffers, 3)
	[
		in_line(name, 0, slot_of(compiled, 0), extra),
		in_line(name, 1, slot_of(compiled, 1), items),
		out_line(name, 2, slot_of(compiled, 2), result),
	]
}

u32_proxy : Code.Proxy(U32)
u32_proxy = Code.proxy()

# 700 items are three blocks. The second block has only zeros, so its scan is the total of
# the first, whose last item is not 0.
wgsl_scan : List(Str)
wgsl_scan = {
	name = "wgsl_scan"
	items = ids(700).map(
		|i| match i {
			3 => 11
			100 => 22
			255 => 33
			515 => 44
			520 => 55
			699 => 66
			_ => 0
		},
	)
	slot = Wgsl.layout_of(Code.ty_of(u32_proxy)).map_err(|_| NoSlot)
	input = items.map(|x| Value.U32(x))
	twin = Scan.exclusive(items, Scan.latest, 0).map(|x| Value.U32(x))
	[in_line(name, 0, slot, input), out_line(name, 1, slot, Ok(twin))]
}

## Two outputs: the lines of each come from `Interp.run_outputs`.
wgsl_searched : List(Str)
wgsl_searched = {
	name = "wgsl_searched"
	compiled = Wgsl.compile(searched)
	xs = [0, 2, 3, 9].map(|x| Value.U32(x))
	result = Interp.run_outputs(Wgsl.describe(searched), [{ name: "xs", items: xs }], { count: 4, padded: Bool.False, outputs: [{ name: "found", init: Own }, { name: "turns", init: Own }] })
	[
		in_line(name, 0, slot_of(compiled, 0), xs),
		out_line(name, 1, slot_of(compiled, 1), got_of(result, "found", Items)),
		out_line(name, 2, slot_of(compiled, 2), got_of(result, "turns", Items)),
	]
}

## The items of the output `wanted` of a run as its binding holds them: an Append has its
## counter (`Count`) and its items (`Items`).
got_of : Try(List({ name : Str, got : Interp.Got }), Interp.Error), Str, [Items, Count] -> Try(List(Value), Interp.Error)
got_of = |result, wanted, part| {
	outputs = result?
	found = match outputs.find_first(|o| o.name == wanted) {
		Ok(o) => o
		Err(_) => return Err(Unbound("output ${wanted}"))
	}
	match (found.got, part) {
		(Own(items), Items) => Ok(items)
		(Scatter(items), Items) => Ok(items)
		(Bins(items), Items) => Ok(items)
		(Append(list), Count) => Ok([Value.U32(list.count)])
		(Append(list), Items) => Ok(list.items)
		_ => Err(Unbound("the counter of ${wanted}"))
	}
}

## The line of the items of an Append: the pushes, then zero bytes up to `capacity` items.
list_line : Str, U32, Try(Wgsl.Slot, [NoSlot]), Try(List(Value), Interp.Error), U32 -> Str
list_line = |name, binding, slot, result, capacity| match (result, slot) {
	(Ok(items), Ok(s)) => match Interp.pack(s, items) {
		Ok(bytes) => "//@@ ${name} out ${binding.to_str()} ${hex(bytes.concat(List.repeat(0, (capacity * s.stride).to_u64() - bytes.len())))}"
		Err(e) => "//!! ${name} out ${binding.to_str()}: ${e.to_str()}"
	}
	(Err(e), _) => "//!! ${name} out ${binding.to_str()}: ${e.to_str()}"
	(_, Err(_)) => "//!! ${name} out ${binding.to_str()}: no layout slot"
}

ball_items : List(Value)
ball_items = [0, 2, 0.25, 3, 1, 1.4, 0.2, 5, -1, 2.5].map(|y| Value.Fields([field("r", Value.F32(0.5)), field("y", Value.F32(y))]))

ball_params : List(Value)
ball_params = [Value.Fields([field("floor", Value.F32(1)), field("n", Value.U32(10))])]

## A Scatter: entry 5 is past `n`, so its index keeps the 7 of the init.
wgsl_place : List(Str)
wgsl_place = {
	name = "wgsl_place"
	compiled = Wgsl.compile(place)
	params = [Value.Fields([field("n", Value.U32(5))])]
	ranked = [(10, 3), (11, 0), (12, 5), (13, 1), (14, 2), (99, 4)].map(|(key, rank)| Value.Fields([field("key", Value.U32(key)), field("rank", Value.U32(rank))]))
	target = List.repeat(Value.U32(7), 6)
	result = Interp.run_outputs(Wgsl.describe(place), [{ name: "params", items: params }, { name: "ranked", items: ranked }], { count: 6, padded: Bool.True, outputs: [{ name: "result", init: Scatter(target) }] })
	[
		in_line(name, 0, slot_of(compiled, 0), params),
		in_line(name, 1, slot_of(compiled, 1), ranked),
		in_line(name, 2, slot_of(compiled, 2), target),
		out_line(name, 2, slot_of(compiled, 2), got_of(result, "result", Items)),
	]
}

## An Append of 6 touches in a list of 16, with a Bool in each item.
wgsl_touches : List(Str)
wgsl_touches = {
	name = "wgsl_touches"
	compiled = Wgsl.compile(touches)
	buffers = [{ name: "balls", items: ball_items }, { name: "params", items: ball_params }]
	result = Interp.run_outputs(Wgsl.describe(touches), buffers, { count: 10, padded: Bool.True, outputs: [{ name: "result", init: Append({ start: 0, capacity: 16 }) }] })
	[
		in_line(name, 0, slot_of(compiled, 0), ball_items),
		in_line(name, 1, slot_of(compiled, 1), ball_params),
		out_line(name, 2, slot_of(compiled, 2), got_of(result, "result", Count)),
		list_line(name, 3, slot_of(compiled, 3), got_of(result, "result", Items), 16),
	]
}

## Every combining kind, with bins that start from their inits, and an Own output.
wgsl_binned : List(Str)
wgsl_binned = {
	name = "wgsl_binned"
	compiled = Wgsl.compile(binned)
	xs = [5, -3, 8, 2, -7, 13, 0, 6].map(|x| Value.I32(x))
	count = List.repeat(Value.U32(0), 4)
	high = List.repeat(Value.I32(-100), 4)
	low = List.repeat(Value.I32(100), 4)
	mask = [Value.U32(0), Value.U32(0), Value.U32(0x100), Value.U32(0)]
	total = [Value.U32(0xFFFFFFF0)]
	inits = [{ name: "count", init: Bins(count) }, { name: "high", init: Bins(high) }, { name: "low", init: Bins(low) }, { name: "mask", init: Bins(mask) }, { name: "seen", init: Own }, { name: "total", init: Bins(total) }]
	result = Interp.run_outputs(Wgsl.describe(binned), [{ name: "xs", items: xs }], { count: 8, padded: Bool.True, outputs: inits })
	[
		in_line(name, 0, slot_of(compiled, 0), xs),
		in_line(name, 1, slot_of(compiled, 1), count),
		out_line(name, 1, slot_of(compiled, 1), got_of(result, "count", Items)),
		in_line(name, 2, slot_of(compiled, 2), high),
		out_line(name, 2, slot_of(compiled, 2), got_of(result, "high", Items)),
		in_line(name, 3, slot_of(compiled, 3), low),
		out_line(name, 3, slot_of(compiled, 3), got_of(result, "low", Items)),
		in_line(name, 4, slot_of(compiled, 4), mask),
		out_line(name, 4, slot_of(compiled, 4), got_of(result, "mask", Items)),
		out_line(name, 5, slot_of(compiled, 5), got_of(result, "seen", Items)),
		in_line(name, 6, slot_of(compiled, 6), total),
		out_line(name, 6, slot_of(compiled, 6), got_of(result, "total", Items)),
	]
}

## A Sum, an Append and a Scatter in one kernel with no Own output.
wgsl_contacts : List(Str)
wgsl_contacts = {
	name = "wgsl_contacts"
	compiled = Wgsl.compile(contacts)
	buffers = [{ name: "balls", items: ball_items }, { name: "params", items: ball_params }]
	marks = List.repeat(Value.F32(0), 10)
	inits = [{ name: "deep", init: Bins([Value.U32(0)]) }, { name: "hits", init: Append({ start: 0, capacity: 16 }) }, { name: "marks", init: Scatter(marks) }]
	result = Interp.run_outputs(Wgsl.describe(contacts), buffers, { count: 10, padded: Bool.True, outputs: inits })
	[
		in_line(name, 0, slot_of(compiled, 0), ball_items),
		in_line(name, 1, slot_of(compiled, 1), ball_params),
		out_line(name, 2, slot_of(compiled, 2), got_of(result, "deep", Items)),
		out_line(name, 3, slot_of(compiled, 3), got_of(result, "hits", Count)),
		list_line(name, 4, slot_of(compiled, 4), got_of(result, "hits", Items), 16),
		out_line(name, 5, slot_of(compiled, 5), got_of(result, "marks", Items)),
	]
}

main! = |_args| {
	lines = List.join([mandelbrot_reduce_count, mandelbrot_reduce_sum, mandelbrot_direct, wgsl_double, wgsl_escape, wgsl_flags, wgsl_scan, wgsl_searched, wgsl_place, wgsl_touches, wgsl_binned, wgsl_contacts])
	for line in lines {
		echo!("${line}\n")
	}
	Ok({})
}
