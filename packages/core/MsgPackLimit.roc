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
	## and `end` is the offset after the last entry.
	Long : { head : U64, is_map : Bool, entries : U64, cuts : List(U64), end : U64 }

	## `parse(bytes)`, but input whose long list or dict has a bad entry is refused first. The
	## error's offset is where that list or dict starts.
	decode : List(U8), (List(U8) -> Try(a, MsgPack.Err)) -> Try(a, MsgPack.Err)
	decode = |bytes, parse| {
		docs = copies(bytes)?
		# One call of `parse` for the copies and for the input, so an app holds the parser once.
		var $i = 0
		while Bool.True {
			next = docs.get($i) ?? { doc: bytes, head: 0 }
			result = parse(next.doc)
			if $i == docs.len() {
				return result
			}
			if result.is_err() {
				return Err(InvalidMsgPack(next.head))
			}
			$i = $i + 1
		}
	}

	## The copies of `bytes` that check the chunks of its long lists and dicts, each with the
	## offset of its long one. No long one, no copy.
	copies : List(U8) -> Try(List({ doc : List(U8), head : U64 }), MsgPack.Err)
	copies = |bytes| {
		longs = find_long(bytes)?
		var $docs = []
		for long in longs {
			for chunk in 0.U64..<long.cuts.len() {
				doc = cut(bytes, longs, long.head, chunk, 0, bytes.len(), [])
				$docs = $docs.append({ doc, head: long.head })
			}
		}
		Ok($docs)
	}

	## The value or header that starts at `at`. `next` is the offset after it, and for a list or a
	## dict (`is_map`) the offset of its first entry.
	token : List(U8), U64 -> Try({ next : U64, entries : U64, is_map : Bool }, MsgPack.Err)
	token = |bytes, at| {
		b = MsgPack.byte_at(bytes, at)?
		is_map = (b >= 0x80 and b < 0x90) or b == 0xde or b == 0xdf
		if is_map or (b >= 0x90 and b < 0xa0) or b == 0xdc or b == 0xdd {
			header =
				if is_map {
					MsgPack.len_in(bytes, at, 0x80, 0x0f, 0, 0xde, 0xdf)?
				} else {
					MsgPack.len_in(bytes, at, 0x90, 0x0f, 0, 0xdc, 0xdd)?
				}
			Ok({ next: header.rest, entries: header.len, is_map })
		} else {
			Ok({ next: MsgPack.skip_value(bytes, at)?, entries: 0, is_map })
		}
	}

	## The long lists and dicts of `bytes`, each before the ones inside it. Bytes that are not
	## one MessagePack value, as the declared-count form of boink 0.0.7, have no entry offsets
	## to cut at, so they are an error when a header declares a long count. Without one, the
	## parser judges them.
	find_long : List(U8) -> Try(List(MsgPackLimit.Long), MsgPack.Err)
	find_long = |bytes| {
		var $longs = []
		var $at = 0
		# The read of headers stops at the first byte that is not MessagePack, where the parser
		# stops too.
		while $at < bytes.len() {
			match token(bytes, $at) {
				Ok(t) => {
					if is_long(t.entries) {
						var $end = t.next
						var $cuts = []
						for entry in 0.U64..<t.entries {
							if entry % max_unchecked == 0 {
								$cuts = $cuts.append($end)
							}
							$end = MsgPack.skip_value(bytes, $end)?
							if t.is_map {
								$end = MsgPack.skip_value(bytes, $end)?
							}
						}
						$longs = $longs.append({ head: $at, is_map: t.is_map, entries: t.entries, cuts: $cuts, end: $end })
					}
					$at = t.next
				}
				Err(_) => break
			}
		}
		if !$longs.is_empty() {
			end = MsgPack.skip_value(bytes, 0)?
			if end != bytes.len() {
				return Err(InvalidMsgPack(end))
			}
		}
		Ok($longs)
	}

	## Appends to `out` the bytes from `from` to `to`, with each long list or dict in them cut to
	## one chunk: the one at `target` to its chunk `target_chunk`, the ones around it to the
	## chunk that holds it, and all others to their first.
	cut : List(U8), List(MsgPackLimit.Long), U64, U64, U64, U64, List(U8) -> List(U8)
	cut = |bytes, longs, target, target_chunk, from, to, out| {
		var $out = out
		var $at = from
		for long in longs {
			# A long one before `$at` is inside one that is already copied.
			if long.head >= $at and long.head < to {
				chunk =
					if long.head == target {
						target_chunk
					} else if long.head < target and target < long.end {
						long.cuts.count_if(|first| first <= target) - 1
					} else {
						0
					}
				first = long.cuts.get(chunk) ?? long.end
				last = long.cuts.get(chunk + 1) ?? long.end
				count = (long.entries - chunk * max_unchecked).min(max_unchecked)
				$out = $out.concat(bytes.sublist({ start: $at, len: long.head - $at }))
				$out = MsgPack.be_out($out.append(if (long.is_map) 0xdf else 0xdd), count, 4)
				$out = cut(bytes, longs, target, target_chunk, first, last, $out)
				$at = long.end
			}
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

# A long list is found inside each form of list and dict: here inside a list of 16 lists and a
# dict of 16 entries, whose headers hold their count in 2 bytes.
expect {
	bytes = [0xdc, 0, 16].concat(List.repeat(0x90, 15)).concat(nils(65537))
	MsgPackLimit.decode(bytes, parse_nested) == Err(InvalidMsgPack(18))
}

parse_lists_by_key : List(U8) -> Try(Dict(U8, List(U8)), MsgPack.Err)
parse_lists_by_key = |bytes| MsgPack.parse(bytes)

expect {
	others = indexes(15).fold([0xde, 0, 16], |out, key| out.append(key.to_u8_wrap()).append(0x90))
	bytes = others.append(15).concat(nils(65537))
	MsgPackLimit.decode(bytes, parse_lists_by_key) == Err(InvalidMsgPack(34))
}
