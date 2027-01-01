import GpuDevice

## The command list of the GPU: bytes that a host replays in order (contract 1). Little-endian
## 32-bit words; the first word is the contract. Each record is a header word and its arguments:
## the op in the low 16 bits and the record length in words (header included) in the high 16.
## A record of more than 65535 words has the long form: the high half is 0 and the next word is
## the length (both words of the header included). 64-bit values are two words, low word first.
## Handles are one word. Every method appends in place to the list that the value holds.
##
## The host checks the whole list first: a bad record gives `CommandInvalid` and nothing runs.
## A render pass in the list of an arrival turn (`Frame.Input.turn`) is a bad record.
## `Gpu.submit!` and `Gpu.send!` send a list from a task; a frame loop returns one as
## `Frame.Out.commands`. `fold` reads the records back, for a CPU fake of a GPU handle.
##
## A dispatch is followed by its `n` entries, in binding order: `bind` after `dispatch` and
## `dispatch_grid`, `bind_at` after `dispatch_groups` and `dispatch_indirect`. `write_header` and `post_header` are
## followed by their `count` bytes (`u32`, `f32`, or `padded` once). The encoder checks neither.
Encoder :: { bytes : List(U8) }.{

	## A compute pipeline; `Gpu.Pipeline` is this type.
	Pipeline := { id : U64 }

	## A render pipeline; `Render.Pipeline` is this type.
	RenderPipeline := { id : U64 }

	## A bind group; `Render.BindGroup` is this type.
	BindGroup := { id : U64 }

	## What a render pass draws into: a surface from `GpuDevice.target!`, or a texture with the
	## `Target` usage.
	Target : [Screen(GpuDevice.Surface), Image(GpuDevice.Texture)]

	## `Clear` fills the target (and the depth texture) first; `Keep` draws over what is there.
	Load : [Clear({ r : F32, g : F32, b : F32, a : F32 }), Keep]

	## The depth texture of a pass and the value that `Clear` writes into it.
	Depth : [NoDepth, Depth(GpuDevice.Texture, F32)]

	## One record of a list, as `fold` gives it. Handles are their `id`. `Dispatch`: a `dispatch`
	## (`y` and `z` are 1) or a `dispatch_grid`; `x`, `y`, `z` count invocations. In
	## `DispatchGroups` they count workgroups. `Other`: the op of every other record (render,
	## `mark`, `post`).
	Record : [
		WriteBuffer({ buffer : U64, offset : U64, data : List(U8) }),
		Dispatch({ pipeline : U64, x : U32, y : U32, z : U32, binds : List(U64) }),
		DispatchGroups({ pipeline : U64, x : U32, y : U32, z : U32, binds : List(Encoder.Window) }),
		DispatchIndirect({ pipeline : U64, args : U64, offset : U64, binds : List(Encoder.Window) }),
		CopyBuffer({ source : U64, source_offset : U64, target : U64, target_offset : U64, count : U64 }),
		ClearBuffer({ buffer : U64, offset : U64, count : U64 }),
		ReadBuffer({ buffer : U64, offset : U64, count : U32, tag : U32, stamp : U64 }),
		Other(U32),
	]

	## An entry of `bind_at`.
	Window : { id : U64, offset : U64, size : U64 }

	## The records of the list in order. A record that does not fit in the list ends the fold. It
	## checks no more than that: the host checks a list.
	fold : Encoder, a, (a, Encoder.Record -> a) -> a
	fold = |e, init, f| {
		b = e.bytes
		var $acc = init
		var $at = 4.U64
		var $on = Bool.True
		while $on and $at + 4 <= b.len() {
			head = read_u32(b, $at)
			short = head.shr_zf_wrap(16).to_u64()
			(len, args) = if (short == 0) (read_u32(b, $at + 4).to_u64(), $at + 8) else (short, $at + 4)
			end = $at + 4 * len
			if len == 0 or end > b.len() or end < args {
				$on = Bool.False
			} else {
				$acc = f($acc, record_of(b, head.bitwise_and(0xFFFF), args, end))
				$at = end
			}
		}
		$acc
	}

	## A list with the contract word only.
	new : {} -> Encoder
	new = |{}| { bytes: [1, 0, 0, 0] }

	## `new` with room for `size` bytes, so that a list that is reset and written again does not grow below that.
	with_capacity : U64 -> Encoder
	with_capacity = |size| Encoder.u32({ bytes: List.with_capacity(size) }, 1)

	## The list with the contract word only; it keeps its capacity, so the next frame allocates nothing.
	reset : Encoder -> Encoder
	reset = |e| Encoder.u32({ bytes: e.bytes.clear() }, 1)

	## The bytes of the list.
	bytes : Encoder -> List(U8)
	bytes = |e| e.bytes

	## One word.
	u32 : Encoder, U32 -> Encoder
	u32 = |e, w| {
		# One bulk append. The fallback must not name `e.bytes`: that keeps a second reference
		# to the list, and each append copies it. `Err` is only for a count over 8.
		bytes: w.to_u64().append_le_bytes_to(e.bytes, 4) ?? [],
	}

	## One word with the bits of the number.
	f32 : Encoder, F32 -> Encoder
	f32 = |e, x| e.u32(x.to_bits())

	## The bytes, then zero bytes to the next word boundary of the list.
	padded : Encoder, List(U8) -> Encoder
	padded = |e, data| {
		var $out = e.bytes.concat(data)
		while $out.len() % 4 != 0 {
			$out = $out.append(0)
		}
		{ bytes: $out }
	}

	## A render pass. Without `colour` the pass writes depth only. `resolve` is the target with
	## one sample that gets the samples of `colour` at the end of the pass. `load` is for the
	## colour, and its `Clear` also clears the depth unless `keep_depth` is true. `drop` names the
	## contents that nothing reads after the pass, so the GPU does not store them.
	Pass : { colour ?: Encoder.Target, resolve ?: Encoder.Target, load : Encoder.Load, depth ?: Encoder.Depth, keep_depth ?: Bool, drop ?: [Colour, DepthOnly, Both] }

	## `begin` with one colour target and no resolve. `Keep` keeps the colour and the depth.
	begin_pass : Encoder, Encoder.Target, Encoder.Load, Encoder.Depth -> Encoder
	begin_pass = |e, target, load, depth| {
		keep = match load {
			Keep => True
			Clear(_) => False
		}
		e.begin({ colour: target, load, depth, keep_depth: keep })
	}

	## `BeginPass` (0x0101). The records up to `end_pass` draw into the targets of the pass. A
	## depth texture of another size than the colour gives `PassInvalid`, and the pass is skipped.
	## The words after the header:
	##
	## | Word | Content |
	## | --- | --- |
	## | 0 | colour: a surface or a texture, 0 for none |
	## | 1 | resolve: a surface or a texture, 0 for none |
	## | 2 | flags: 1 keep the colour, 2 keep the depth, 4 drop the colour, 8 drop the depth |
	## | 3 to 6 | clear colour r, g, b, a (F32) |
	## | 7 | depth texture, 0 for none |
	## | 8 | clear value of the depth (F32) |
	begin : Encoder, Encoder.Pass -> Encoder
	begin = |e, p| {
		id = |t| match t {
			Ok(Screen(s)) => s.id.to_u32_wrap()
			Ok(Image(x)) => x.id.to_u32_wrap()
			Err(_) => 0
		}
		(keep, r, g, b, a) = match p.load {
			Keep => (1.U32, 0.F32, 0.F32, 0.F32, 0.F32)
			Clear(c) => (0.U32, c.r, c.g, c.b, c.a)
		}
		(texture, clear) = match p.?depth {
			Ok(Depth(t, v)) => (t.id.to_u32_wrap(), v)
			_ => (0.U32, 0.F32)
		}
		drop = match p.?drop {
			Ok(Colour) => 4
			Ok(DepthOnly) => 8
			Ok(Both) => 12
			Err(_) => 0
		}
		header(e, 0x0101, 9)
			.u32(id(p.?colour))
			.u32(id(p.?resolve))
			.u32(keep + (if (p.?keep_depth ?? False) 2 else 0) + drop)
			.f32(r)
			.f32(g)
			.f32(b)
			.f32(a)
			.u32(texture)
			.f32(clear)
	}

	## `TimeSections` (0x0402): the GPU time of each section of this list, as one readback with
	## this `tag` and `stamp`. A section is a render pass, or a run of dispatches that ends at the
	## next `mark`, the next render pass or the end of the list. The words after the header are
	## the tag and the stamp (2 words). The answer has one U64 of nanoseconds for each section, in
	## list order, and 0 for a pass that the host skipped. A device without timestamps answers
	## with 0 bytes.
	time_sections : Encoder, { tag : U32, stamp : U64 } -> Encoder
	time_sections = |e, r| header(e, 0x0402, 3).u32(r.tag).wide(r.stamp)

	## `EndPass` (0x0102).
	end_pass : Encoder -> Encoder
	end_pass = |e| header(e, 0x0102, 0)

	## `SetPipeline` (0x0103).
	pipeline : Encoder, Encoder.RenderPipeline -> Encoder
	pipeline = |e, p| header(e, 0x0103, 1).u32(p.id.to_u32_wrap())

	## `SetBindGroup` (0x0104): the group index, the group and the dynamic offsets, in binding order.
	bind_group : Encoder, U32, Encoder.BindGroup, List(U32) -> Encoder
	bind_group = |e, index, group, offsets|
		offsets.fold(
			header(e, 0x0104, 3 + offsets.len())
				.u32(index)
				.u32(group.id.to_u32_wrap())
				.u32(offsets.len().to_u32_wrap()),
			|list, offset| list.u32(offset),
		)

	## `SetVertexBuffer` (0x0105): slot, buffer, offset.
	vertex_buffer : Encoder, U32, GpuDevice.Buffer, U64 -> Encoder
	vertex_buffer = |e, slot, buffer, offset|
		header(e, 0x0105, 4)
			.u32(slot)
			.u32(buffer.id.to_u32_wrap())
			.wide(offset)

	## `SetIndexBuffer` (0x0106): buffer, format, offset.
	index_buffer : Encoder, GpuDevice.Buffer, [Index16, Index32], U64 -> Encoder
	index_buffer = |e, buffer, format, offset|
		header(e, 0x0106, 4)
			.u32(buffer.id.to_u32_wrap())
			.u32(
				match format {
					Index16 => 16
					Index32 => 32
				},
			)
			.wide(offset)

	## `Draw` (0x0107). Defaults: `instances` 1, `first_vertex` 0, `first_instance` 0.
	draw : Encoder, { vertices : U32, instances ?: U32, first_vertex ?: U32, first_instance ?: U32 } -> Encoder
	draw = |e, d|
		header(e, 0x0107, 4)
			.u32(d.vertices)
			.u32(d.?instances ?? 1)
			.u32(d.?first_vertex ?? 0)
			.u32(d.?first_instance ?? 0)

	## `DrawIndexed` (0x0108). Defaults: `instances` 1, `first_index` 0, `base_vertex` 0,
	## `first_instance` 0.
	draw_indexed : Encoder, { indices : U32, instances ?: U32, first_index ?: U32, base_vertex ?: I32, first_instance ?: U32 } -> Encoder
	draw_indexed = |e, d|
		header(e, 0x0108, 5)
			.u32(d.indices)
			.u32(d.?instances ?? 1)
			.u32(d.?first_index ?? 0)
			.u32((d.?base_vertex ?? 0).to_u32_wrap())
			.u32(d.?first_instance ?? 0)

	## `SetViewport` (0x0109): x, y, width, height and the depth range.
	viewport : Encoder, { x : F32, y : F32, width : F32, height : F32, min_depth ?: F32, max_depth ?: F32 } -> Encoder
	viewport = |e, v|
		header(e, 0x0109, 6)
			.f32(v.x)
			.f32(v.y)
			.f32(v.width)
			.f32(v.height)
			.f32(v.?min_depth ?? 0)
			.f32(v.?max_depth ?? 1)

	## `SetScissor` (0x010A): x, y, width and height in pixels.
	scissor : Encoder, { x : U32, y : U32, width : U32, height : U32 } -> Encoder
	scissor = |e, r|
		header(e, 0x010A, 4)
			.u32(r.x)
			.u32(r.y)
			.u32(r.width)
			.u32(r.height)

	## `DrawIndirect` (0x010B): the `draw` whose four numbers (vertices, instances, first vertex,
	## first instance) are the words of `args` at `offset`. It goes inside a pass. `args` needs the
	## `Indirect` usage and `offset` is a multiple of 4. On the web a first instance that is not 0
	## needs a WebGPU feature that the host does not ask for, so write 0.
	draw_indirect : Encoder, GpuDevice.Buffer, U64 -> Encoder
	draw_indirect = |e, args, offset|
		header(e, 0x010B, 3)
			.u32(args.id.to_u32_wrap())
			.wide(offset)

	## `DrawIndexedIndirect` (0x010C): the `draw_indexed` whose five words (indices, instances,
	## first index, base vertex as `I32`, first instance) are at `offset` of `args`. The rules of
	## `draw_indirect` hold.
	draw_indexed_indirect : Encoder, GpuDevice.Buffer, U64 -> Encoder
	draw_indexed_indirect = |e, args, offset|
		header(e, 0x010C, 3)
			.u32(args.id.to_u32_wrap())
			.wide(offset)

	## `WriteTexture` (0x0202): the rows of a part of one level (default 0) of one layer (default
	## 0), `bytes_per_row` bytes apart. The texture needs the `CopyDst` usage. For a compressed
	## format the rect is a multiple of 4 texels, and `bytes_per_row` counts one row of blocks.
	## The words after the header: texture, x, y, width, height, bytes per row, byte count,
	## level, layer, then the bytes, padded to a word.
	write_texture : Encoder, GpuDevice.Texture, { x : U32, y : U32, width : U32, height : U32, bytes_per_row : U32, level ?: U32, layer ?: U32 }, List(U8) -> Encoder
	write_texture = |e, texture, at, data| {
		count = data.len().to_u32_wrap()
		header(e, 0x0202, 9 + words_of(count))
			.u32(texture.id.to_u32_wrap())
			.u32(at.x)
			.u32(at.y)
			.u32(at.width)
			.u32(at.height)
			.u32(at.bytes_per_row)
			.u32(count)
			.u32(at.?level ?? 0)
			.u32(at.?layer ?? 0)
			.padded(data)
	}

	## One word for each number, in order: a matrix or the fields of a uniform block.
	f32s : Encoder, List(F32) -> Encoder
	f32s = |e, xs| xs.fold(e, |list, x| list.f32(x))

	## `WriteBuffer` (0x0201) without its data: buffer, offset, byte count. `count` bytes follow.
	write_header : Encoder, GpuDevice.Buffer, U64, U32 -> Encoder
	write_header = |e, buffer, offset, count|
		header(e, 0x0201, 4 + words_of(count))
			.u32(buffer.id.to_u32_wrap())
			.wide(offset)
			.u32(count)

	## `WriteBuffer` (0x0201) with its data.
	write_buffer : Encoder, GpuDevice.Buffer, U64, List(U8) -> Encoder
	write_buffer = |e, buffer, offset, data|
		e.write_header(buffer, offset, data.len().to_u32_wrap()).padded(data)

	## `Dispatch` (0x0203): pipeline, items (as kind 125), `n` entries of `bind`.
	dispatch : Encoder, Encoder.Pipeline, U32, U32 -> Encoder
	dispatch = |e, p, items, n|
		header(e, 0x0203, 3 + n.to_u64())
			.u32(p.id.to_u32_wrap())
			.u32(items)
			.u32(n)

	## `DispatchGrid` (0x0204): pipeline, invocations in x, y and z, `n` entries of `bind`.
	dispatch_grid : Encoder, Encoder.Pipeline, { x : U32, y : U32, z : U32 }, U32 -> Encoder
	dispatch_grid = |e, p, grid, n|
		header(e, 0x0204, 5 + n.to_u64())
			.u32(p.id.to_u32_wrap())
			.u32(grid.x)
			.u32(grid.y)
			.u32(grid.z)
			.u32(n)

	## `DispatchGroups` (0x0205): pipeline, workgroups in x, y and z, `n` entries of `bind_at`.
	dispatch_groups : Encoder, Encoder.Pipeline, { x : U32, y : U32, z : U32 }, U32 -> Encoder
	dispatch_groups = |e, p, groups, n|
		header(e, 0x0205, 5 + 5 * n.to_u64())
			.u32(p.id.to_u32_wrap())
			.u32(groups.x)
			.u32(groups.y)
			.u32(groups.z)
			.u32(n)

	## `DispatchIndirect` (0x0209): pipeline, a buffer whose three words at `offset` are the
	## workgroups in x, y and z, `n` entries of `bind_at`. The buffer needs the `Indirect` usage,
	## `offset` is a multiple of 4, and no entry of the dispatch writes into it. A count over the
	## limit of the device runs nothing.
	dispatch_indirect : Encoder, Encoder.Pipeline, GpuDevice.Buffer, U64, U32 -> Encoder
	dispatch_indirect = |e, p, args, offset, n|
		header(e, 0x0209, 5 + 5 * n.to_u64())
			.u32(p.id.to_u32_wrap())
			.u32(args.id.to_u32_wrap())
			.wide(offset)
			.u32(n)

	## An entry of `dispatch` and `dispatch_grid`: the handle of a buffer, texture or surface.
	bind : Encoder, U64 -> Encoder
	bind = |e, id| e.u32(id.to_u32_wrap())

	## An entry of `dispatch_groups` and `dispatch_indirect`: handle, offset, size in bytes (0: to the end). A texture or
	## surface has offset 0 and size 0.
	bind_at : Encoder, U64, U64, U64 -> Encoder
	bind_at = |e, id, offset, size|
		e.u32(id.to_u32_wrap()).wide(offset).wide(size)

	## `CopyBuffer` (0x0206): source, its offset, target, its offset, byte count.
	copy_buffer : Encoder, GpuDevice.Buffer, U64, GpuDevice.Buffer, U64, U64 -> Encoder
	copy_buffer = |e, source, source_offset, target, target_offset, count|
		header(e, 0x0206, 8)
			.u32(source.id.to_u32_wrap())
			.wide(source_offset)
			.u32(target.id.to_u32_wrap())
			.wide(target_offset)
			.wide(count)

	## `ClearBuffer` (0x0207): zero bytes from the offset; a byte count of 0 means to the end.
	clear_buffer : Encoder, GpuDevice.Buffer, U64, U64 -> Encoder
	clear_buffer = |e, buffer, offset, count|
		header(e, 0x0207, 5)
			.u32(buffer.id.to_u32_wrap())
			.wide(offset)
			.wide(count)

	## `ReadBuffer` (0x0208): buffer, offset, byte count, `tag`, `stamp`. The bytes come back in
	## a later frame (`Frame.Input.readbacks`) or in the answer of `Gpu.submit!`.
	read_buffer : Encoder, GpuDevice.Buffer, U64, U32, { tag : U32, stamp : U64 } -> Encoder
	read_buffer = |e, buffer, offset, count, read|
		header(e, 0x0208, 7)
			.u32(buffer.id.to_u32_wrap())
			.wide(offset)
			.u32(count)
			.u32(read.tag)
			.wide(read.stamp)

	## `Mark` (0x0401): a label for the debug tools of the host: byte count, the UTF-8 bytes.
	mark : Encoder, Str -> Encoder
	mark = |e, label| {
		data = label.to_utf8()
		count = data.len().to_u32_wrap()
		header(e, 0x0401, 1 + words_of(count))
			.u32(count)
			.padded(data)
	}

	## `Post` (0x0601) without its data: port, stamp, byte count. `count` bytes follow.
	post_header : Encoder, U32, U64, U32 -> Encoder
	post_header = |e, port, stamp, count|
		header(e, 0x0601, 4 + words_of(count))
			.u32(port)
			.wide(stamp)
			.u32(count)

	## `Post` (0x0601): the bytes for the service of a port.
	post : Encoder, U32, U64, List(U8) -> Encoder
	post = |e, port, stamp, data|
		e.post_header(port, stamp, data.len().to_u32_wrap()).padded(data)

	# A 64-bit value: the low word first.
	wide : Encoder, U64 -> Encoder
	wide = |e, x| {
		bytes: x.append_le_bytes_to(e.bytes, 8) ?? [],
	}
}

# The word at byte `at`; 0 past the end.
read_u32 : List(U8), U64 -> U32
read_u32 = |b, at| U32.from_le_bytes(b, at) ?? 0

# The record of `op`, whose arguments are the bytes from `args` to `end`.
record_of : List(U8), U32, U64, U64 -> Encoder.Record
record_of = |b, op, args, end| {
	# Argument word `i`, the 64-bit value from word `i`, the bytes from word `i`.
	arg = |i| if (args + 4 * i < end) read_u32(b, args + 4 * i) else 0
	id = |i| arg(i).to_u64()
	wide_at = |i| id(i) + id(i + 1).shl_wrap(32)
	data = |i, count| b.sublist({ start: args + 4 * i, len: count.to_u64().min(end - args.min(end)) })
	# The entries from word `first`, at most `n`, of `size` words each.
	entries = |first, n, size| {
		var $out = []
		var $i = 0.U64
		while $i < n and args + 4 * (first + size * ($i + 1)) <= end {
			$out = $out.append(first + size * $i)
			$i = $i + 1
		}
		$out
	}
	windows = |first, n| entries(first, n, 5).map(|w| { id: id(w), offset: wide_at(w + 1), size: wide_at(w + 3) })
	match op {
		0x0201 => WriteBuffer({ buffer: id(0), offset: wide_at(1), data: data(4, arg(3)) })
		0x0203 => Dispatch({ pipeline: id(0), x: arg(1), y: 1, z: 1, binds: entries(3, id(2), 1).map(id) })
		0x0204 => Dispatch({ pipeline: id(0), x: arg(1), y: arg(2), z: arg(3), binds: entries(5, id(4), 1).map(id) })
		0x0205 => DispatchGroups({ pipeline: id(0), x: arg(1), y: arg(2), z: arg(3), binds: windows(5, id(4)) })
		0x0206 => CopyBuffer({ source: id(0), source_offset: wide_at(1), target: id(3), target_offset: wide_at(4), count: wide_at(6) })
		0x0207 => ClearBuffer({ buffer: id(0), offset: wide_at(1), count: wide_at(3) })
		0x0208 => ReadBuffer({ buffer: id(0), offset: wide_at(1), count: arg(3), tag: arg(4), stamp: wide_at(5) })
		0x0209 => DispatchIndirect({ pipeline: id(0), args: id(1), offset: wide_at(2), binds: windows(5, id(4)) })
		_ => Other(op)
	}
}

# The words of `count` bytes.
words_of : U32 -> U64
words_of = |count| (count.to_u64() + 3) // 4

# The header of a record with `args` argument words: the short form up to 65535 words in all,
# else the long form, whose length also counts the length word.
header : Encoder, U32, U64 -> Encoder
header = |e, op, args| {
	len = args + 1
	if len <= 65535 {
		e.u32(op + 65536 * len.to_u32_wrap())
	} else {
		e.u32(op).u32((len + 1).to_u32_wrap())
	}
}

# ------------------------------------------------------------ tests: the words of each record

# The words of a list after the contract word.
words : Encoder -> List(U32)
words = |e| {
	b = e.bytes()
	var $out = []
	var $at = 4.U64
	while $at < b.len() {
		$out = $out.append(U32.from_le_bytes(b, $at) ?? 0xDEADBEEF)
		$at = $at + 4
	}
	$out
}

buf : GpuDevice.Buffer
buf = { id: 7, len: 1024 }

other : GpuDevice.Buffer
other = { id: 9, len: 64 }

pipe : Encoder.Pipeline
pipe = { id: 3 }

# 64-bit values with both words set.
big : U64
big = 0x1_0000_0002

expect Encoder.new({}).bytes() == [1, 0, 0, 0]

expect Encoder.with_capacity(64).bytes() == [1, 0, 0, 0]

expect Encoder.new({}).u32(0x04030201).bytes() == [1, 0, 0, 0, 1, 2, 3, 4]

expect Encoder.new({}).u32(0).u32(0xFFFFFFFF).bytes() == [1, 0, 0, 0, 0, 0, 0, 0, 255, 255, 255, 255]

expect Encoder.new({}).wide(0).wide(0xFFFFFFFFFFFFFFFF).wide(0x0807060504030201).bytes() == [1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 255, 255, 255, 255, 255, 255, 255, 255, 1, 2, 3, 4, 5, 6, 7, 8]

# Negative numbers, negative zero, infinity and the smallest subnormal keep their bits.
expect words(Encoder.new({}).f32s([-1.0, -0.0, F32.from_bits(0xFF800000), F32.from_bits(0x00000001)])) == [0xBF800000, 0x80000000, 0xFF800000, 0x00000001]

# A NaN is written with the bits that `to_bits` gives for it.
expect {
	nan = F32.from_bits(0x7FC00001)
	words(Encoder.new({}).f32(nan)) == [nan.to_bits()]
}

# Many words. An append that copies the list makes this test very slow.
expect {
	n = 100_000.U32
	var $e = Encoder.new({})
	var $i = 0.U32
	while $i < n {
		$e = $e.u32($i)
		$i = $i + 1
	}
	b = $e.bytes()
	b.len() == 400_004 and U32.from_le_bytes(b, 4) == Ok(0) and U32.from_le_bytes(b, 400_000) == Ok(n - 1)
}

expect words(Encoder.new({}).f32(1.0)) == [0x3F800000]

expect Encoder.new({}).padded([1, 2, 3, 4, 5]).bytes() == [1, 0, 0, 0, 1, 2, 3, 4, 5, 0, 0, 0]

expect Encoder.new({}).u32(5).mark("x").reset().bytes() == [1, 0, 0, 0]

expect words(Encoder.new({}).write_header(buf, big, 8).u32(11).u32(12)) == [0x0007_0201, 7, 2, 1, 8, 11, 12]

expect words(Encoder.new({}).write_buffer(buf, 16, [1, 2, 3, 4, 5])) == [0x0007_0201, 7, 16, 0, 5, 0x04030201, 5]

expect words(Encoder.new({}).dispatch(pipe, 100, 2).bind(7).bind(9)) == [0x0006_0203, 3, 100, 2, 7, 9]

expect words(Encoder.new({}).dispatch_grid(pipe, { x: 4, y: 5, z: 6 }, 1).bind(7)) == [0x0007_0204, 3, 4, 5, 6, 1, 7]

expect words(Encoder.new({}).dispatch_groups(pipe, { x: 4, y: 5, z: 6 }, 2).bind_at(7, 256, 512).bind_at(9, big, big + 1)) == [0x0010_0205, 3, 4, 5, 6, 2, 7, 256, 0, 512, 0, 9, 2, 1, 3, 1]

expect words(Encoder.new({}).dispatch_indirect(pipe, buf, big, 1).bind_at(9, 256, 4)) == [0x000B_0209, 3, 7, 2, 1, 1, 9, 256, 0, 4, 0]

expect words(Encoder.new({}).draw_indirect(buf, big)) == [0x0004_010B, 7, 2, 1]

expect words(Encoder.new({}).draw_indexed_indirect(other, 20)) == [0x0004_010C, 9, 20, 0]

expect words(Encoder.new({}).copy_buffer(buf, 4, other, big, 32)) == [0x0009_0206, 7, 4, 0, 9, 2, 1, 32, 0]

expect words(Encoder.new({}).clear_buffer(buf, big, 8)) == [0x0006_0207, 7, 2, 1, 8, 0]

expect words(Encoder.new({}).read_buffer(buf, 4, 12, { tag: 5, stamp: big })) == [0x0008_0208, 7, 4, 0, 12, 5, 2, 1]

expect words(Encoder.new({}).mark("abcde")) == [0x0004_0401, 5, 0x64636261, 0x65]

expect words(Encoder.new({}).post_header(2, big, 4).u32(1)) == [0x0006_0601, 2, 2, 1, 4, 1]

expect words(Encoder.new({}).post(2, 8, [9])) == [0x0006_0601, 2, 8, 0, 1, 9]

expect words(Encoder.new({}).post(2, 8, [])) == [0x0005_0601, 2, 8, 0, 0]

screen : GpuDevice.Surface
screen = { id: 11, width: 4, height: 4, mode: Target }

depth_texture : GpuDevice.Texture
depth_texture = { id: 12, width: 4, height: 4, format: Depth32 }

expect words(Encoder.new({}).begin_pass(Screen(screen), Clear({ r: 1, g: 0.5, b: 0, a: 1 }), Depth(depth_texture, 0.5))) == [0x000A_0101, 11, 0, 0, 0x3F80_0000, 0x3F00_0000, 0, 0x3F80_0000, 12, 0x3F00_0000]

expect words(Encoder.new({}).begin_pass(Image(depth_texture), Keep, NoDepth)) == [0x000A_0101, 12, 0, 3, 0, 0, 0, 0, 0, 0]

expect words(Encoder.new({}).begin({ load: Clear({ r: 0, g: 0, b: 0, a: 0 }), depth: Depth(depth_texture, 1) })) == [0x000A_0101, 0, 0, 0, 0, 0, 0, 0, 12, 0x3F80_0000]

# The depth has its own keep flag.
expect words(Encoder.new({}).begin({ colour: Screen(screen), load: Clear({ r: 0, g: 0, b: 0, a: 0 }), depth: Depth(depth_texture, 0), keep_depth: Bool.True, drop: DepthOnly })) == [0x000A_0101, 11, 0, 10, 0, 0, 0, 0, 12, 0]

expect words(Encoder.new({}).begin({ colour: Screen(screen), load: Keep, drop: Colour })) == [0x000A_0101, 11, 0, 5, 0, 0, 0, 0, 0, 0]

expect words(Encoder.new({}).time_sections({ tag: 5, stamp: big })) == [0x0004_0402, 5, 2, 1]

expect words(Encoder.new({}).begin({ colour: Image(depth_texture), resolve: Screen(screen), load: Keep, drop: Both })) == [0x000A_0101, 12, 11, 13, 0, 0, 0, 0, 0, 0]

expect words(Encoder.new({}).end_pass()) == [0x0001_0102]

expect words(Encoder.new({}).pipeline({ id: 13 })) == [0x0002_0103, 13]

expect words(Encoder.new({}).bind_group(1, { id: 14 }, [256, 512])) == [0x0006_0104, 1, 14, 2, 256, 512]

expect words(Encoder.new({}).vertex_buffer(2, buf, big)) == [0x0005_0105, 2, 7, 2, 1]

expect words(Encoder.new({}).index_buffer(buf, Index16, 4).index_buffer(other, Index32, 0)) == [0x0005_0106, 7, 16, 4, 0, 0x0005_0106, 9, 32, 0, 0]

expect words(Encoder.new({}).draw({ vertices: 3 })) == [0x0005_0107, 3, 1, 0, 0]

expect words(Encoder.new({}).draw({ vertices: 3, instances: 2, first_vertex: 4, first_instance: 5 })) == [0x0005_0107, 3, 2, 4, 5]

expect words(Encoder.new({}).draw_indexed({ indices: 36 })) == [0x0006_0108, 36, 1, 0, 0, 0]

expect words(Encoder.new({}).draw_indexed({ indices: 36, instances: 2, first_index: 3, base_vertex: -1, first_instance: 4 })) == [0x0006_0108, 36, 2, 3, 0xFFFF_FFFF, 4]

expect words(Encoder.new({}).viewport({ x: 1, y: 2, width: 4, height: 8 })) == [0x0007_0109, 0x3F80_0000, 0x4000_0000, 0x4080_0000, 0x4100_0000, 0, 0x3F80_0000]

expect words(Encoder.new({}).viewport({ x: 0, y: 0, width: 1, height: 1, min_depth: 0.5, max_depth: 0.5 })) == [0x0007_0109, 0, 0, 0x3F80_0000, 0x3F80_0000, 0x3F00_0000, 0x3F00_0000]

expect words(Encoder.new({}).scissor({ x: 1, y: 2, width: 3, height: 4 })) == [0x0005_010A, 1, 2, 3, 4]

expect words(Encoder.new({}).write_texture(depth_texture, { x: 1, y: 2, width: 3, height: 4, bytes_per_row: 12 }, [1, 2, 3, 4, 5])) == [0x000C_0202, 12, 1, 2, 3, 4, 12, 5, 0, 0, 0x04030201, 5]

expect words(Encoder.new({}).write_texture(depth_texture, { x: 0, y: 0, width: 4, height: 4, bytes_per_row: 16, level: 1, layer: 2 }, [])) == [0x000A_0202, 12, 0, 0, 4, 4, 16, 0, 1, 2]

expect words(Encoder.new({}).f32s([1, 2])) == [0x3F80_0000, 0x4000_0000]

# The long form: a record of 65535 words is short, one word more is long.
expect words(Encoder.new({}).write_header(buf, 0, 262120)) == [0xFFFF_0201, 7, 0, 0, 262120]

expect words(Encoder.new({}).write_header(buf, 0, 262121)) == [0x0201, 65537, 7, 0, 0, 262121]

expect words(Encoder.new({}).write_header(buf, 0, 262124)) == [0x0201, 65537, 7, 0, 0, 262124]

expect words(Encoder.new({}).post_header(1, 0, 262120)) == [0xFFFF_0601, 1, 0, 0, 262120]

expect words(Encoder.new({}).dispatch_groups(pipe, { x: 1, y: 1, z: 1 }, 13105)) == [0xFFFB_0205, 3, 1, 1, 1, 13105]

expect words(Encoder.new({}).dispatch_groups(pipe, { x: 1, y: 1, z: 1 }, 13106)) == [0x0205, 65537, 3, 1, 1, 1, 13106]

# ------------------------------------------------------------ tests: `fold`

records : Encoder -> List(Encoder.Record)
records = |e| e.fold([], |acc, r| acc.append(r))

expect records(Encoder.new({})) == []

expect records(Encoder.new({}).write_buffer(buf, big, [1, 2, 3, 4, 5]).mark("x")) == [WriteBuffer({ buffer: 7, offset: big, data: [1, 2, 3, 4, 5] }), Other(0x0401)]

expect records(Encoder.new({}).dispatch(pipe, 100, 2).bind(7).bind(9)) == [Dispatch({ pipeline: 3, x: 100, y: 1, z: 1, binds: [7, 9] })]

expect records(Encoder.new({}).dispatch_grid(pipe, { x: 4, y: 5, z: 6 }, 1).bind(7)) == [Dispatch({ pipeline: 3, x: 4, y: 5, z: 6, binds: [7] })]

expect records(Encoder.new({}).dispatch_groups(pipe, { x: 4, y: 5, z: 6 }, 2).bind_at(7, 256, 512).bind_at(9, big, big + 1)) == [DispatchGroups({ pipeline: 3, x: 4, y: 5, z: 6, binds: [{ id: 7, offset: 256, size: 512 }, { id: 9, offset: big, size: big + 1 }] })]

expect records(Encoder.new({}).dispatch_indirect(pipe, buf, big, 1).bind_at(9, 256, 4)) == [DispatchIndirect({ pipeline: 3, args: 7, offset: big, binds: [{ id: 9, offset: 256, size: 4 }] })]

expect records(Encoder.new({}).copy_buffer(buf, 4, other, big, big + 8)) == [CopyBuffer({ source: 7, source_offset: 4, target: 9, target_offset: big, count: big + 8 })]

expect records(Encoder.new({}).clear_buffer(buf, big, 8).read_buffer(other, 4, 12, { tag: 5, stamp: big })) == [ClearBuffer({ buffer: 7, offset: big, count: 8 }), ReadBuffer({ buffer: 9, offset: 4, count: 12, tag: 5, stamp: big })]

# The long form of a record.
expect
	records(Encoder.new({}).write_buffer(buf, 0, List.repeat(3, 262121)).end_pass())
		== [WriteBuffer({ buffer: 7, offset: 0, data: List.repeat(3, 262121) }), Other(0x0102)]

# More entries than the record holds, and a record past the end of the list.
expect records(Encoder.new({}).dispatch(pipe, 1, 3).bind(7).end_pass()).len() <= 2

expect records(Encoder.new({}).u32(0x0009_0206).u32(1)) == []
