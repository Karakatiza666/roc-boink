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
## `Gpu.submit!` sends a list from a task; a frame loop returns one as `Frame.Out.commands`.
##
## A dispatch is followed by its `n` entries, in binding order: `bind` after `dispatch` and
## `dispatch_grid`, `bind_at` after `dispatch_groups`. `write_header` and `post_header` are
## followed by their `count` bytes (`u32`, `f32`, or `padded` once). The encoder checks neither.
Encoder :: { bytes : List(U8) }.{

	## A compute pipeline; `Gpu.Pipeline` is this type.
	Pipeline := { id : U64 }

	## A list with the contract word only.
	new : {} -> Encoder
	new = |{}| { bytes: [1, 0, 0, 0] }

	## The list with the contract word only; it keeps its capacity, so the next frame allocates nothing.
	reset : Encoder -> Encoder
	reset = |e| Encoder.u32({ bytes: e.bytes.clear() }, 1)

	## The bytes of the list.
	bytes : Encoder -> List(U8)
	bytes = |e| e.bytes

	## One word.
	u32 : Encoder, U32 -> Encoder
	u32 = |e, w| {
		bytes: e.bytes
			.append(w.to_u8_wrap())
			.append(w.shr_zf_wrap(8).to_u8_wrap())
			.append(w.shr_zf_wrap(16).to_u8_wrap())
			.append(w.shr_zf_wrap(24).to_u8_wrap()),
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

	## An entry of `dispatch` and `dispatch_grid`: the handle of a buffer, texture or surface.
	bind : Encoder, U64 -> Encoder
	bind = |e, id| e.u32(id.to_u32_wrap())

	## An entry of `dispatch_groups`: handle, offset, size in bytes (0: to the end). A texture or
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
	wide = |e, x|
		e.u32(x.to_u32_wrap()).u32(x.shr_zf_wrap(32).to_u32_wrap())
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

expect Encoder.new({}).u32(0x04030201).bytes() == [1, 0, 0, 0, 1, 2, 3, 4]

expect words(Encoder.new({}).f32(1.0)) == [0x3F800000]

expect Encoder.new({}).padded([1, 2, 3, 4, 5]).bytes() == [1, 0, 0, 0, 1, 2, 3, 4, 5, 0, 0, 0]

expect Encoder.new({}).u32(5).mark("x").reset().bytes() == [1, 0, 0, 0]

expect words(Encoder.new({}).write_header(buf, big, 8).u32(11).u32(12)) == [0x0007_0201, 7, 2, 1, 8, 11, 12]

expect words(Encoder.new({}).write_buffer(buf, 16, [1, 2, 3, 4, 5])) == [0x0007_0201, 7, 16, 0, 5, 0x04030201, 5]

expect words(Encoder.new({}).dispatch(pipe, 100, 2).bind(7).bind(9)) == [0x0006_0203, 3, 100, 2, 7, 9]

expect words(Encoder.new({}).dispatch_grid(pipe, { x: 4, y: 5, z: 6 }, 1).bind(7)) == [0x0007_0204, 3, 4, 5, 6, 1, 7]

expect words(Encoder.new({}).dispatch_groups(pipe, { x: 4, y: 5, z: 6 }, 2).bind_at(7, 256, 512).bind_at(9, big, big + 1)) == [0x0010_0205, 3, 4, 5, 6, 2, 7, 256, 0, 512, 0, 9, 2, 1, 3, 1]

expect words(Encoder.new({}).copy_buffer(buf, 4, other, big, 32)) == [0x0009_0206, 7, 4, 0, 9, 2, 1, 32, 0]

expect words(Encoder.new({}).clear_buffer(buf, big, 8)) == [0x0006_0207, 7, 2, 1, 8, 0]

expect words(Encoder.new({}).read_buffer(buf, 4, 12, { tag: 5, stamp: big })) == [0x0008_0208, 7, 4, 0, 12, 5, 2, 1]

expect words(Encoder.new({}).mark("abcde")) == [0x0004_0401, 5, 0x64636261, 0x65]

expect words(Encoder.new({}).post_header(2, big, 4).u32(1)) == [0x0006_0601, 2, 2, 1, 4, 1]

expect words(Encoder.new({}).post(2, 8, [9])) == [0x0006_0601, 2, 8, 0, 1, 9]

expect words(Encoder.new({}).post(2, 8, [])) == [0x0005_0601, 2, 8, 0, 0]

# The long form: a record of 65535 words is short, one word more is long.
expect words(Encoder.new({}).write_header(buf, 0, 262120)) == [0xFFFF_0201, 7, 0, 0, 262120]

expect words(Encoder.new({}).write_header(buf, 0, 262121)) == [0x0201, 65537, 7, 0, 0, 262121]

expect words(Encoder.new({}).write_header(buf, 0, 262124)) == [0x0201, 65537, 7, 0, 0, 262124]

expect words(Encoder.new({}).post_header(1, 0, 262120)) == [0xFFFF_0601, 1, 0, 0, 262120]

expect words(Encoder.new({}).dispatch_groups(pipe, { x: 1, y: 1, z: 1 }, 13105)) == [0xFFFB_0205, 3, 1, 1, 1, 13105]

expect words(Encoder.new({}).dispatch_groups(pipe, { x: 1, y: 1, z: 1 }, 13106)) == [0x0205, 65537, 3, 1, 1, 1, 13106]
