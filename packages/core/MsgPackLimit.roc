import msgpack.MsgPack

## A limit on the memory that MessagePack from outside can reserve. The derived list and dict
## parsers make room for the declared count before they read an entry. `MsgPack` only refuses a
## count above the bytes left, so 1 MB of `nil` bytes reserves 256 MB for 256-byte items.
##
## A list or dict of more than `max_unchecked` entries is "long". `decode` first parses a long one
## in chunks of `max_unchecked` entries, each in a copy of the input that cuts every other long one
## to one chunk. A bad entry then fails before the parser reserves room for the whole count.
## Valid input with a long list or dict is parsed twice.
##
## A list inside a list reserves its own room, so a recursive type can reserve one chunk for each
## level of the input.
MsgPackLimit := [].{

	## The most entries whose room the parser can reserve for input that is not yet checked.
	max_unchecked : U64
	max_unchecked = 65536

	is_long : U64 -> Bool
	is_long = |entries| entries > max_unchecked

	## A long list or dict of the input. `cuts` has the offset of the first entry of each chunk,
	## and `end` is the offset after the last entry. `parent` is the index of the long one around
	## it, in its chunk `parent_chunk`, or `none`.
	Long : {
		head : U64,
		is_map : Bool,
		entries : U64,
		cuts : List(U64),
		end : U64,
		parent : U64,
		parent_chunk : U64,
	}

	## `parse(bytes)`, but input whose long list or dict has a bad entry is refused first. The
	## error's offset is where that list or dict starts.
	decode : List(U8), (List(U8) -> Try(a, MsgPack.Err)) -> Try(a, MsgPack.Err)
	decode = |bytes, parse|
		if !has_long(bytes) {
			parse(bytes)
		} else {
			# Bytes that are not MessagePack, as the declared-count form of boink 0.0.7, have no
			# entry offsets to cut at, so they are refused when a header declares a long count.
			longs = walk(bytes) ? |BadToken(at)| InvalidMsgPack(at)
			var $i = 0
			for long in longs {
				for chunk in 0.U64..<long.cuts.len() {
					doc = cut(bytes, longs, chosen(longs, $i, chunk), 0, bytes.len(), [])
					if parse(doc).is_err() {
						return Err(InvalidMsgPack(long.head))
					}
				}
				$i = $i + 1
			}
			parse(bytes)
		}

	## The value or header that starts at `at`. `next` is the offset after it, and for a list or a
	## dict (`is_map`) the offset of its first entry.
	token : List(U8), U64 -> Try({ next : U64, entries : U64, is_map : Bool }, [BadToken(U64)])
	token = |bytes, at| {
		b = bytes.get(at) ? |_| BadToken(at)
		be = |width| MsgPack.be_in(bytes, at + 1, width).map_err(|_| BadToken(at))
		leaf = |size| Ok({ next: at + size, entries: 0, is_map: Bool.False })
		list = |size, entries| Ok({ next: at + size, entries, is_map: Bool.False })
		map = |size, entries| Ok({ next: at + size, entries, is_map: Bool.True })
		found =
			if b < 0x80 or b >= 0xe0 or b == 0xc0 or b == 0xc2 or b == 0xc3 {
				leaf(1)
			} else if b < 0x90 {
				map(1, (b - 0x80).to_u64())
			} else if b < 0xa0 {
				list(1, (b - 0x90).to_u64())
			} else if b < 0xc0 {
				leaf(1 + (b - 0xa0).to_u64())
			} else if b == 0xc4 or b == 0xd9 {
				leaf(2 + be(1)?)
			} else if b == 0xc5 or b == 0xda {
				leaf(3 + be(2)?)
			} else if b == 0xc6 or b == 0xdb {
				leaf(5 + be(4)?)
			} else if b == 0xc7 {
				leaf(3 + be(1)?)
			} else if b == 0xc8 {
				leaf(4 + be(2)?)
			} else if b == 0xc9 {
				leaf(6 + be(4)?)
			} else if b == 0xca or b == 0xce or b == 0xd2 {
				leaf(5)
			} else if b == 0xcb or b == 0xcf or b == 0xd3 {
				leaf(9)
			} else if b == 0xcc or b == 0xd0 {
				leaf(2)
			} else if b == 0xcd or b == 0xd1 {
				leaf(3)
			} else if b >= 0xd4 and b <= 0xd8 {
				leaf(2 + (1.U64).shl_wrap(b - 0xd4))
			} else if b == 0xdc {
				list(3, be(2)?)
			} else if b == 0xdd {
				list(5, be(4)?)
			} else if b == 0xde {
				map(3, be(2)?)
			} else if b == 0xdf {
				map(5, be(4)?)
			} else {
				Err(BadToken(at))
			}
		t = found?
		if (t.next > bytes.len()) Err(BadToken(at)) else Ok(t)
	}

	## Whether a header declares a long count. The read stops at the first byte that is not
	## MessagePack, where the parser stops too.
	has_long : List(U8) -> Bool
	has_long = |bytes| {
		var $at = 0
		while $at < bytes.len() {
			t = match token(bytes, $at) {
				Ok(found) => found
				Err(_) => return Bool.False
			}
			if is_long(t.entries) {
				return Bool.True
			}
			$at = t.next
		}
		Bool.False
	}

	## The long lists and dicts of one MessagePack value that fills `bytes`, each before the ones
	## inside it.
	walk : List(U8) -> Try(List(MsgPackLimit.Long), [BadToken(U64)])
	walk = |bytes| {
		none = U64.highest
		var $longs = []
		# One frame for each open list or dict: the values left in it, its index in `$longs` if it
		# is long, and the index of the nearest long one at or around it.
		var $stack = [{ left: 1, total: 1, long: none, within: none }]
		var $at = 0
		while !$stack.is_empty() {
			top = $stack.len() - 1
			frame = $stack.get(top) ?? { left: 0, total: 0, long: none, within: none }
			if frame.left == 0 {
				$stack = $stack.drop_last(1)
				if frame.long != none {
					end = $at
					$longs = $longs.update(frame.long, |l| { ..l, end }) ?? $longs
				}
			} else {
				if frame.long != none {
					read = frame.total - frame.left
					values_per_chunk = max_unchecked * (frame.total // entries_of($longs, frame.long))
					if read % values_per_chunk == 0 {
						cut_at = $at
						$longs = $longs.update(frame.long, |l| { ..l, cuts: l.cuts.append(cut_at) }) ?? $longs
					}
				}
				$stack = $stack.set(top, { ..frame, left: frame.left - 1 }) ?? $stack
				t = token(bytes, $at)?
				if t.entries > 0 {
					values = if (t.is_map) 2 * t.entries else t.entries
					var $long = none
					if is_long(t.entries) {
						$long = $longs.len()
						parent_chunk =
							match $longs.get(frame.within) {
								Ok(parent) => parent.cuts.len() - 1
								Err(_) => 0
							}
						$longs = $longs.append({ head: $at, is_map: t.is_map, entries: t.entries, cuts: [], end: 0, parent: frame.within, parent_chunk })
					}
					within = if ($long == none) frame.within else $long
					$stack = $stack.append({ left: values, total: values, long: $long, within })
				}
				$at = t.next
			}
		}
		if ($at == bytes.len()) Ok($longs) else Err(BadToken($at))
	}

	entries_of : List(MsgPackLimit.Long), U64 -> U64
	entries_of = |longs, i|
		match longs.get(i) {
			Ok(l) => l.entries
			Err(_) => 1
		}

	## The chunk of each long list or dict in the copy that checks chunk `chunk` of the one at `i`:
	## the ones around it keep the chunk that holds it, and all others keep their first.
	chosen : List(MsgPackLimit.Long), U64, U64 -> List(U64)
	chosen = |longs, i, chunk| {
		var $chosen = List.repeat(0, longs.len())
		var $i = i
		var $chunk = chunk
		while $i < longs.len() {
			$chosen = $chosen.set($i, $chunk) ?? $chosen
			match longs.get($i) {
				Ok(l) => {
					$i = l.parent
					$chunk = l.parent_chunk
				}
				Err(_) => break
			}
		}
		$chosen
	}

	## Appends to `out` the bytes from `from` to `to`, with each long list or dict in them cut to
	## its chunk in `chosen`.
	cut : List(U8), List(MsgPackLimit.Long), List(U64), U64, U64, List(U8) -> List(U8)
	cut = |bytes, longs, chosen_chunks, from, to, out| {
		var $out = out
		var $at = from
		var $i = 0
		for long in longs {
			# A long one before `$at` is inside one that is already copied.
			if long.head >= $at and long.head < to {
				chunk = chosen_chunks.get($i) ?? 0
				first = long.cuts.get(chunk) ?? long.end
				last = long.cuts.get(chunk + 1) ?? long.end
				count = (long.entries - chunk * max_unchecked).min(max_unchecked)
				$out = $out.concat(bytes.sublist({ start: $at, len: long.head - $at }))
				$out = MsgPack.be_out($out.append(if (long.is_map) 0xdf else 0xdd), count, 4)
				$out = cut(bytes, longs, chosen_chunks, first, last, $out)
				$at = long.end
			}
			$i = $i + 1
		}
		$out.concat(bytes.sublist({ start: $at, len: to - $at }))
	}
}

# ------------------------------------------------------------------ tests

# A list header for `count` entries, then `entries`.
array32 : U64, List(U8) -> List(U8)
array32 = |count, entries| MsgPack.be_out([0xdd], count, 4).concat(entries)

nils : U64 -> List(U8)
nils = |count| array32(count, List.repeat(0xc0, count))

parse_bytes_list : List(U8) -> Try(List(U8), MsgPack.Err)
parse_bytes_list = |bytes| MsgPack.parse(bytes)

indexes : U64 -> List(U64)
indexes = |count| List.repeat(0, count).map_with_index(|_, i| i)

# The entry at `bad` is `nil`, the others are 7.
with_bad_entry : U64, U64 -> List(U8)
with_bad_entry = |count, bad| array32(count, List.repeat(7, bad).append(0xc0).concat(List.repeat(7, count - bad - 1)))

# Up to the limit, the parser's own error: the offset of the bad entry.
expect MsgPackLimit.decode(nils(65536), parse_bytes_list) == Err(InvalidMsgPack(5))

# Above it, the offset of the long list.
expect MsgPackLimit.decode(nils(65537), parse_bytes_list) == Err(InvalidMsgPack(0))

# A bad entry in a later chunk, and in the last place of the last chunk.
expect MsgPackLimit.decode(with_bad_entry(140000, 70000), parse_bytes_list) == Err(InvalidMsgPack(0))

expect MsgPackLimit.decode(with_bad_entry(131073, 131072), parse_bytes_list) == Err(InvalidMsgPack(0))

# Valid lists of each length about the chunk size keep their value.
expect [65535, 65536, 65537, 131072, 131073].all(
	|count| {
		list = List.repeat(7, count)
		MsgPackLimit.decode(MsgPack.encode(list), parse_bytes_list) == Ok(list)
	},
)

# A valid long list between the fields of a record, and two of them.
Two : { a : List(U16), b : U8, c : List(Bool) }

parse_two : List(U8) -> Try(Two, MsgPack.Err)
parse_two = |bytes| MsgPack.parse(bytes)

expect {
	value : Two
	value = { a: List.repeat(300, 65537), b: 9, c: List.repeat(Bool.True, 70000) }
	MsgPackLimit.decode(MsgPack.encode(value), parse_two) == Ok(value)
}

# A record whose required field is absent from a long list's entry.
parse_points : List(U8) -> Try(List({ x : U8 }), MsgPack.Err)
parse_points = |bytes| MsgPack.parse(bytes)

expect MsgPackLimit.decode(array32(65537, List.repeat(0x80, 65537)), parse_points) == Err(InvalidMsgPack(0))

# A long list inside the second chunk of a long list.
parse_nested : List(U8) -> Try(List(List(U8)), MsgPack.Err)
parse_nested = |bytes| MsgPack.parse(bytes)

nested : List(List(U8))
nested = List.repeat([], 65536).append(List.repeat(1, 65537))

expect MsgPackLimit.decode(MsgPack.encode(nested), parse_nested) == Ok(nested)

# A bad entry in the second chunk of the inner one, whose offset is after the outer header
# and 65,536 empty lists.
expect {
	bytes = array32(65537, List.repeat(0x90, 65536).concat(with_bad_entry(65537, 65536)))
	MsgPackLimit.decode(bytes, parse_nested) == Err(InvalidMsgPack(65541))
}

# A long dict, valid and with `nil` for its keys and values.
parse_dict : List(U8) -> Try(Dict(U32, Bool), MsgPack.Err)
parse_dict = |bytes| MsgPack.parse(bytes)

expect {
	dict = Dict.from_list(indexes(65537).map(|i| (i.to_u32_wrap(), Bool.True)))
	MsgPackLimit.decode(MsgPack.encode(dict), parse_dict) == Ok(dict)
}

expect MsgPackLimit.decode(MsgPack.be_out([0xdf], 65537, 4).concat(List.repeat(0xc0, 131074)), parse_dict) == Err(InvalidMsgPack(0))

# Bytes that are not MessagePack are refused when a header declares a long count: a count past
# the end, and trailing bytes.
expect MsgPackLimit.decode(array32(65537, [1, 2]), parse_bytes_list) == Err(InvalidMsgPack(7))

expect MsgPackLimit.decode(MsgPack.encode(List.repeat(1.U8, 65537)).append(1), parse_bytes_list) == Err(InvalidMsgPack(65542))

# `token` ends each kind of value where the parser's skip does. The bytes after the first make
# each length small. 0xC1 is not MessagePack.
expect indexes(256).all(
	|first| {
		bytes = List.repeat(0, 3).prepend(first.to_u8_wrap()).concat(List.repeat(0, 70000))
		skipped = MsgPack.skip_value(bytes, 0)
		var $at = 0
		var $left = 1
		while $left > 0 {
			match MsgPackLimit.token(bytes, $at) {
				Ok(t) => {
					$left = $left - 1 + (if (t.is_map) 2 * t.entries else t.entries)
					$at = t.next
				}
				Err(_) => return skipped.is_err()
			}
		}
		skipped == Ok($at)
	},
)
