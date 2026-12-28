import Frame

## A recording of the turns of a frame loop, made by the spec runner. It holds what the host gave
## each turn, so a replay gives the step the same input. The answers of tasks (files, saves,
## labels, facts) are not in it.
##
## ```roc
## model = Tape.fold(tape, model, |m, raw, _| step(m, Frame.decode(raw)))?
## ```
##
## The layout is words, little-endian. The head:
##
## | Word | Content |
## | --- | --- |
## | 0 | 0x65706174 ("tape") |
## | 1 | contract 1 |
## | 2 | the byte where the turns start, a multiple of 4 |
## | 3 | byte count of the flags |
## | 4 and up | the flags of the page in UTF-8, padded to a word |
##
## A turn:
##
## | Word | Content |
## | --- | --- |
## | 0 | byte count of the turn, a multiple of 4 |
## | 1 | count n of the changed words of `Frame.Raw.fixed` |
## | 2, 3, 4 | byte counts of `events`, `readbacks` and `mail` |
## | 5 | hash of the command list that the turn gave |
## | 6 | number of the turn, from 0 |
## | 7 and up | n pairs of index (0 to 199) and value, then `events`, `readbacks` and `mail`, each padded to a word |
##
## `fixed` is 200 words of 0 before the first turn. The hash is FNV-1a with 32 bits.
Tape :: { bytes : List(U8), body : U64 }.{

	from_bytes : List(U8) -> Try(Tape, [BadTape, OtherContract(U32)])
	from_bytes = |b| {
		body = word(b, 8).to_u64()
		if word(b, 0) != 0x65706174 {
			Err(BadTape)
		} else if word(b, 4) != 1 {
			Err(OtherContract(word(b, 4)))
		} else if body < 16 or body > b.len() {
			Err(BadTape)
		} else {
			Ok({ bytes: b, body })
		}
	}

	## The flags that the page gave `init!`.
	flags : Tape -> Str
	flags = |t| Str.from_utf8_lossy(t.bytes.sublist({ start: 16, len: word(t.bytes, 12).to_u64().min(t.body - 16) }))

	## The turns in order: the input of the turn and the hash of its command list. A tape that ends
	## in a turn that is cut or broken gives `CutTurn` with the number of whole turns before it. A tape
	## that is cut between two turns is a whole, shorter tape: the head holds no count of turns.
	fold : Tape, a, (a, Frame.Raw, U32 -> a) -> Try(a, [CutTurn(U64)])
	fold = |t, init, f| {
		b = t.bytes
		var $acc = init
		var $at = t.body
		var $fixed = List.repeat(0.U8, fixed_bytes)
		var $turns = 0.U64
		var $on = True
		# A turn shorter than its head has a size past the end, so the test of the size stops it.
		while $on and $at < b.len() {
			# No closure over `$at` here: roc nightly-2026-12-16 compiles one wrongly in a function
			# that is used with two types of `a` (with --opt=speed or --specialize=yes).
			changes = count_at(b, $at + 4)
			events = count_at(b, $at + 8)
			readbacks = count_at(b, $at + 12)
			mail = count_at(b, $at + 16)
			lists = $at + head_bytes + 8 * changes
			size = head_bytes + 8 * changes + padded(events) + padded(readbacks) + padded(mail)
			if count_at(b, $at) != size or $at + size > b.len() {
				$on = False
			} else {
				var $i = 0.U64
				while $i < changes {
					pair = $at + head_bytes + 8 * $i
					$fixed = set_word($fixed, 4 * word(b, pair).to_u64(), word(b, pair + 4))
					$i = $i + 1
				}
				raw = {
					fixed: $fixed,
					events: b.sublist({ start: lists, len: events }),
					readbacks: b.sublist({ start: lists + padded(events), len: readbacks }),
					mail: b.sublist({ start: lists + padded(events) + padded(readbacks), len: mail }),
				}
				$acc = f($acc, raw, word(b, $at + 20))
				$at = $at + size
				$turns = $turns + 1
			}
		}
		if ($on) Ok($acc) else Err(CutTurn($turns))
	}
}

fixed_bytes : U64
fixed_bytes = 800

# The 7 words before the changes of a turn.
head_bytes : U64
head_bytes = 28

# A byte count, up to a whole word.
padded : U64 -> U64
padded = |n| (n + 3) // 4 * 4

word : List(U8), U64 -> U32
word = |b, at| U32.from_le_bytes(b, at) ?? 0

count_at : List(U8), U64 -> U64
count_at = |b, at| word(b, at).to_u64()

# A word past the end changes nothing.
set_word : List(U8), U64, U32 -> List(U8)
set_word = |b, at, w|
	if at + 4 > fixed_bytes {
		b
	} else {
		var $b = b
		var $k = 0.U64
		while $k < 4 {
			# `at + $k` is in the list, so `?? []` is never used. `?? $b` would copy the list.
			$b = $b.set(at + $k, w.shr_zf_wrap((8 * $k).to_u8_wrap()).to_u8_wrap()) ?? []
			$k = $k + 1
		}
		$b
	}

# ------------------------------------------------------------ tests

le : List(U32) -> List(U8)
le = |ws| ws.fold([], |b, w| w.to_u64().append_le_bytes_to(b, 4) ?? [])

head_of : List(U32)
head_of = [0x65706174, 1, 20, 3, 0x00632F61]

# Turn 0 sets the frame and the width, and has 5 bytes of events and one word of mail.
turn0 : List(U32)
turn0 = [28 + 16 + 8 + 4, 2, 5, 0, 4, 77, 0, 2, 5, 10, 640, 0x04030201, 0x05, 9]

# Turn 1 changes the frame only and has one word of readbacks.
turn1 : List(U32)
turn1 = [28 + 8 + 4, 1, 0, 4, 0, 78, 1, 2, 6, 8]

Seen : { frame : U64, width : U32, hash : U32, lists : List(List(U8)) }

seen_of : List(U32) -> Try(List(Seen), [CutTurn(U64), NotTape])
seen_of = |ws| seen_in(le(ws))

seen_in : List(U8) -> Try(List(Seen), [CutTurn(U64), NotTape])
seen_in = |bytes|
	match Tape.from_bytes(bytes) {
		Ok(t) => {
			folded = t.fold(
				[],
				|l, raw, hash| {
					i = Frame.decode(raw)
					l.append({ frame: i.frame, width: i.surface.width, hash, lists: [raw.events, raw.readbacks, raw.mail] })
				},
			)
			match folded {
				Ok(l) => Ok(l)
				Err(CutTurn(n)) => Err(CutTurn(n))
			}
		}
		Err(_) => Err(NotTape)
	}

first : Seen
first = { frame: 5, width: 640, hash: 77, lists: [[1, 2, 3, 4, 5], [], [9, 0, 0, 0]] }

expect seen_of(head_of.concat(turn0).concat(turn1)) == Ok([first, { frame: 6, width: 640, hash: 78, lists: [[], [8, 0, 0, 0], []] }])

# Three lists of one byte, each at the start of its own word.
expect seen_of(head_of.concat([40, 0, 1, 1, 1, 79, 0, 1, 2, 3])) == Ok([{ frame: 0, width: 0, hash: 79, lists: [[1], [2], [3]] }])

# A cut turn, and a turn whose length does not match its counts.
expect seen_of(head_of.concat(turn0).concat(turn1.drop_last(1))) == Err(CutTurn(1))

expect seen_of(head_of.concat(turn0).concat([32]).concat(turn1.drop_first(1))) == Err(CutTurn(1))

# A cut in the head of a turn, down to one byte.
expect seen_of(head_of.concat(turn0).concat(turn1.take_first(3))) == Err(CutTurn(1))

expect seen_in(le(head_of.concat(turn0)).append(40)) == Err(CutTurn(1))

expect seen_in(le(head_of).append(0)) == Err(CutTurn(0))

# Cut between two turns: a whole tape.
expect seen_of(head_of.concat(turn0)) == Ok([first])

# An index past the 200 words changes nothing.
expect seen_of(head_of.concat([36, 1, 0, 0, 0, 5, 0, 200, 9])) == Ok([{ frame: 0, width: 0, hash: 5, lists: [[], [], []] }])

expect
	match Tape.from_bytes(le(head_of)) {
		Ok(t) => t.flags() == "a/c" and t.fold(7, |n, _, _| n + 1) == Ok(7)
		Err(_) => False
	}

expect Tape.from_bytes([1]).is_err() and Tape.from_bytes([]).is_err()

expect {
	contract = |n, body| match Tape.from_bytes(le([0x65706174, n, body, 0])) {
		Ok(_) => "ok"
		Err(BadTape) => "bad"
		Err(OtherContract(k)) => "contract ${k.to_str()}"
	}
	contract(1, 16) == "ok" and contract(2, 16) == "contract 2" and contract(1, 17) == "bad" and contract(1, 12) == "bad"
}
