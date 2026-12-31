import Frame
import Io

## A recording of all that a game reads from outside: the input of each turn of its frame loop, and
## the answers that its tasks got, in one order. A replay on any host gives the same command lists,
## from the first turn on.
##
## ## Record
##
## A game that calls `take!` records from its first turn on the web. It sends the bytes with a report
## of the player, or saves them as a file:
##
## ```roc
## tape = Tape.take!(io)?
## io.save_file!("report.tape", tape)
## ```
##
## A game without `take!` has no recorder in its site. Native hosts do not record (`NoRecorder`). Ten
## minutes take about half a megabyte of memory.
##
## **Private data.** Show the player a notice before you send a tape. `holds` says what is in it: the
## keys that the player pressed in the game, texts of `Frame.tell!`, and answers from saves, storage,
## the network and picked files. The keys of a text field are never in it.
##
## ## Input from the page
##
## A button of the page that changes the game must send a text with `Frame.tell!`, which arrives in
## `mail` of the next turn. A handler that writes into the game is not on the tape, so a replay differs
## after it. The message of the replay then names the turn.
##
## ## Play
##
## The spec hosts play a tape (`host tape play` on the web, `BOINK_TAPE` elsewhere). They say which turn
## differs first, and whether an asset is not that of the recording. The web refuses a tape that
## another build of the game recorded on the web. `fold` here gives the turns to a test that has no
## host.
##
## ## The layout
##
## `v` is an unsigned LEB128 number of at most 10 bytes, `str` a `v` byte count and the bytes in UTF-8.
## The head: "tape", the word 3 (the contract), `str` host, `str` code (the build of the
## program, compared on the same host only: "app:" and the hash of the wasm of the game), `v` holds
## (1 keys, 2 texts, 4 answers), `str` flags of the page.
## Then records, each with a first byte:
##
## | Byte | Record | Then |
## | --- | --- | --- |
## | 0 to 63 | turn | the bits: 1 an arrival turn, 2 a block of 200 words (else 37), 4 changed words, 8 `events`, 16 `readbacks`, 32 `mail`. `v` gap in ns. With changed words `v` count, and for each `v` the words between it and the one before, and `v` the zigzag code of its difference (32 bits). For `events` and `readbacks` `v` count and the bytes, for `mail` as below. U32 hash |
## | 128 | call | `v` kind of `Io.op!` |
## | 129 | answer | `v` the calls made after its own, `v` status, a byte: 0 the replay takes its own answer, then U32 hash of that of the recording. 1 the replay makes the call and takes the answer of the tape, 2 it does not make the call. Then `v` num, `str` text, `v` count and the body |
## | 130 | page | a handler of the page ran |
## | 131 | end | `v` count of the turns. A tape without it is of a game that stopped |
##
## A packet of the network is in the body of an answer, and a task often tells it to the game as hex
## text. `mail` refers to that body, and to the `mail` before it for equal bytes:
##
## | Part | Then |
## | --- | --- |
## | references | `v` count, and for each `v` the own bytes between it and the one before, and `v` the calls made after the call whose answer has the body. The body is there in hex of lower case. At most one reference for each answer |
## | own bytes | `v` count, and until they are complete: `v` how many are equal to the own bytes of the last `mail` at the same place, `v` how many are new, and the new ones |
##
## Contract 2, of older recorders, has `mail` as `v` count and the bytes. All readers play it too.
##
## The words of `Frame.Raw.fixed` are 0 before the first turn. Before the changes of a turn: word 0 is
## 1, word 1 is 37 or 200, `now_ns` grows by the gap, `gap_ns` is the gap, and `present_ns` is `now_ns`
## and the gap of the last vsync turn that had one (16,666,667 before that). A vsync turn adds 1 to
## `frame` and sets the turn word to 0. An arrival turn adds 1 to the turn word.
##
## The hash is FNV-1a with 32 bits: of the command list of the turn, or of the body and the text of the
## answer. tests/unit/tapes has tapes that each reader must read alike.
Tape :: { bytes : List(U8), refers : Bool, body : U64, holds : U64, flags : { start : U64, len : U64 } }.{

	from_bytes : List(U8) -> Try(Tape, [BadTape, OtherContract(U32)])
	from_bytes = |b|
		if word(b, 0) != 0x65706174 or b.len() < 8 {
			Err(BadTape)
		} else if word(b, 4) != 2 and word(b, 4) != 3 {
			Err(OtherContract(word(b, 4)))
		} else {
			host = list_at(b, 8)
			code = list_at(b, host.next)
			held = number(b, code.next)
			page = list_at(b, held.next)
			if (page.next > b.len()) Err(BadTape) else Ok({ bytes: b, refers: word(b, 4) == 3, body: page.next, holds: held.value, flags: { start: page.start, len: page.len } })
		}

	## The flags that the page gave `init!`.
	flags : Tape -> Str
	flags = |t| Str.from_utf8_lossy(t.bytes.sublist(t.flags))

	## What of the player is on the tape, for a notice.
	holds : Tape -> { keys : Bool, texts : Bool, answers : Bool }
	holds = |t| { keys: t.holds % 2 == 1, texts: t.holds // 2 % 2 == 1, answers: t.holds // 4 % 2 == 1 }

	## The tape of this game up to now. The recording goes on.
	take! : Io(s) => Try(List(U8), [Canceled, NoRecorder])
	take! = |io| taken(io.op!(163, 0, mark, []))

	## The tape of the game before it stopped with an error and started again in the same page.
	## `NoRecorder` also when it did not.
	take_crashed! : Io(s) => Try(List(U8), [Canceled, NoRecorder])
	take_crashed! = |io| taken(io.op!(163, 1, mark, []))

	## The turns in order: the input of the turn and the hash of its command list. `CutTurn` and
	## `BadRecord` have the number of whole turns before a tape that is cut or damaged.
	fold : Tape, a, (a, Frame.Raw, U32 -> a) -> Try(a, [CutTurn(U64), BadRecord(U64)])
	fold = |t, init, f| {
		b = t.bytes
		var $acc = init
		var $at = t.body
		var $fixed = List.repeat(0.U8, fixed_bytes)
		var $vsync = 0.U64
		var $turns = 0.U64
		var $calls = 0.U64
		# The body of the answer of each call, until a `mail` refers to it, and the own bytes of the last `mail`.
		var $bodies = []
		var $old = []
		var $state = Reads
		while $state == Reads and $at < b.len() {
			# No closure over a `var` here: roc nightly-2026-12-16 compiles one wrongly in a function
			# that is used with two types of `a` (with --opt=speed or --specialize=yes).
			tag = b.get($at) ?? 0
			at = $at + 1
			if tag < 64 {
				gap = number(b, at)
				arrival = tag % 2 == 1
				if !arrival and gap.value > 0 {
					$vsync = gap.value
				}
				$fixed = stepped($fixed, if (tag // 2 % 2 == 1) 200 else 37, gap.value, if ($vsync > 0) $vsync else 16666667, arrival)
				count = if (tag // 4 % 2 == 1) number(b, gap.next) else { value: 0, next: gap.next, bad: False }
				var $next = count.next
				var $left = count.value
				var $index = 0.U64
				var $bad = gap.bad or count.bad
				# The end of the bytes stops a count that is too large.
				while $left > 0 and !$bad and $next < b.len() {
					skip = number(b, $next)
					change = number(b, skip.next)
					index = $index.plus_wrap(skip.value)
					$bad = skip.bad or change.bad or skip.value >= 200 or index >= 200 or change.value > 0xFFFFFFFF
					if !$bad {
						$fixed = add_word($fixed, 4 * index, unzigzag(change.value.to_u32_wrap()))
					}
					$index = index + 1
					$left = $left - 1
					$next = change.next
				}
				events = if (tag // 8 % 2 == 1) list_at(b, $next) else none_at($next)
				readbacks = if (tag // 16 % 2 == 1) list_at(b, events.next) else none_at(events.next)
				mail = if tag // 32 != 1 {
					{ bytes: [], own: $old, bodies: $bodies, next: readbacks.next, bad: False }
				} else if t.refers {
					mail_at(b, readbacks.next, $bodies, $old)
				} else {
					list = list_at(b, readbacks.next)
					{ bytes: b.sublist({ start: list.start, len: list.len }), own: [], bodies: [], next: list.next, bad: list.bad }
				}
				if $bad or events.bad or readbacks.bad or mail.bad {
					$state = Bad
				} else if $left > 0 or mail.next + 4 > b.len() {
					$state = Cut
				} else {
					raw = {
						# As the host of the recording gave it.
						fixed: if (tag // 2 % 2 == 1) $fixed else $fixed.sublist({ start: 0, len: 148 }),
						events: b.sublist({ start: events.start, len: events.len }),
						readbacks: b.sublist({ start: readbacks.start, len: readbacks.len }),
						mail: mail.bytes,
					}
					$acc = f($acc, raw, word(b, mail.next))
					$at = mail.next + 4
					$bodies = mail.bodies
					$old = mail.own
					$turns = $turns + 1
				}
			} else {
				rest = other(b, tag, at, $calls, $turns)
				if rest.bad {
					$state = Bad
				} else if rest.next > b.len() {
					$state = Cut
				} else {
					$at = rest.next
					if tag == 128 {
						$calls = $calls + 1
						$bodies = $bodies.append(NoBody)
					} else if tag == 129 {
						$bodies = $bodies.set(rest.call, rest.body) ?? []
					}
				}
			}
		}
		match $state {
			Reads => Ok($acc)
			Cut => Err(CutTurn($turns))
			Bad => Err(BadRecord($turns))
		}
	}
}

# `boink build` (zig/boink/src/site.zig) puts tape.js in the web site of an app whose wasm holds it.
mark : Str
mark = "boink:core.Tape.take!"

taken : Io.Answer -> Try(List(U8), [Canceled, NoRecorder])
taken = |a|
	match a.status {
		200 => Ok(a.body)
		2 => Err(Canceled)
		_ => Err(NoRecorder)
	}

fixed_bytes : U64
fixed_bytes = 800

# A list that ends past the bytes has its `next` there, and so has a number that is cut.
Listed : { start : U64, len : U64, next : U64, bad : Bool }

Number : { value : U64, next : U64, bad : Bool }

# The record with the first byte `tag` that is no turn: where the next one starts.
# An answer also has its call and its body.
other : List(U8), U8, U64, U64, U64 -> { next : U64, bad : Bool, call : U64, body : Body }
other = |b, tag, at, calls, turns|
	if tag == 128 {
		kind = number(b, at)
		{ next: kind.next, bad: kind.bad, call: 0, body: NoBody }
	} else if tag == 129 {
		after = number(b, at)
		status = number(b, after.next)
		form = b.get(status.next) ?? 0
		body = if (form == 0) none_at(status.next + 5) else answer_at(b, status.next + 1)
		{
			next: body.next,
			bad: after.bad or status.bad or (after.next <= b.len() and after.value >= calls) or form > 2 or body.bad,
			call: calls.minus_wrap(1).minus_wrap(after.value),
			body: if (form == 0) NoBody else Body({ start: body.start, len: body.len }),
		}
	} else if tag == 130 {
		{ next: at, bad: False, call: 0, body: NoBody }
	} else if tag == 131 {
		count = number(b, at)
		{ next: count.next, bad: count.bad or count.next < b.len() or (count.next == b.len() and count.value != turns), call: 0, body: NoBody }
	} else {
		{ next: at, bad: True, call: 0, body: NoBody }
	}

Body : [NoBody, Body({ start : U64, len : U64 })]

Mail : { bytes : List(U8), own : List(U8), bodies : List(Body), next : U64, bad : Bool }

# `mail` of contract 3 at `at`. `old`: the own bytes of the last one.
mail_at : List(U8), U64, List(Body), List(U8) -> Mail
mail_at = |b, at, bodies, old| {
	count = number(b, at)
	var $bodies = bodies
	var $refs = []
	var $next = count.next
	var $left = count.value
	var $bad = count.bad
	while $left > 0 and !$bad and $next <= b.len() {
		place = number(b, $next)
		after = number(b, place.next)
		if after.next <= b.len() {
			call = $bodies.len().minus_wrap(1).minus_wrap(after.value)
			match if (after.value < $bodies.len()) ($bodies.get(call) ?? NoBody) else NoBody {
				Body(body) => {
					$refs = $refs.append({ place: place.value, body })
					$bodies = $bodies.set(call, NoBody) ?? []
				}
				NoBody => {
					$bad = True
				}
			}
		}
		$bad = $bad or place.bad or after.bad
		$left = $left - 1
		$next = after.next
	}
	size = number(b, $next)
	$next = size.next
	$bad = $bad or size.bad
	var $own = []
	while !$bad and $next <= b.len() and $own.len() < size.value {
		have = $own.len()
		same = number(b, $next)
		$bad = same.bad or same.value > size.value.min(old.len()).minus_saturated(have)
		if !$bad {
			$own = $own.concat(old.sublist({ start: have, len: same.value }))
			more = number(b, same.next)
			$bad = more.bad or (more.next <= b.len() and more.value > size.value - $own.len())
			if !$bad {
				if more.next > b.len() or more.value > b.len() - more.next {
					$next = b.len() + 1
				} else {
					$own = $own.concat(b.sublist({ start: more.next, len: more.value }))
					$next = more.next + more.value
				}
			}
		}
	}
	var $out = []
	var $from = 0.U64
	if !$bad and $next <= b.len() {
		for ref in $refs {
			if ref.place > $own.len() - $from {
				$bad = True
			} else {
				$out = $out.concat($own.sublist({ start: $from, len: ref.place }))
				$from = $from + ref.place
				for byte in b.sublist(ref.body) {
					$out = $out.append(digit(byte // 16)).append(digit(byte % 16))
				}
			}
		}
	}
	{ bytes: if ($refs.is_empty()) $own else $out.concat($own.drop_first($from)), own: $own, bodies: $bodies, next: $next, bad: $bad }
}

digit : U8 -> U8
digit = |n| if (n < 10) '0' + n else 'a' + n - 10

# The number, the text and the body of an answer.
answer_at : List(U8), U64 -> Listed
answer_at = |b, at| {
	num = number(b, at)
	text = list_at(b, num.next)
	body = list_at(b, text.next)
	{ ..body, bad: num.bad or text.bad or body.bad }
}

number : List(U8), U64 -> Number
number = |b, start| {
	var $value = 0.U64
	var $at = start
	var $shift = 0.U8
	var $more = True
	while $more and $shift < 70 {
		match b.get($at) {
			Ok(byte) => {
				if $shift < 64 {
					$value = $value.bitwise_or((byte % 128).to_u64().shl_wrap($shift))
				}
				$more = byte > 127
				$at = $at + 1
				$shift = $shift + 7
			}
			Err(_) => {
				return { value: 0, next: b.len() + 1, bad: False }
			}
		}
	}
	{ value: $value, next: $at, bad: $more }
}

list_at : List(U8), U64 -> Listed
list_at = |b, at| {
	count = number(b, at)
	if count.next > b.len() or count.value > b.len() - count.next {
		{ start: 0, len: 0, next: b.len() + 1, bad: count.bad }
	} else {
		{ start: count.next, len: count.value, next: count.next + count.value, bad: count.bad }
	}
}

none_at : U64 -> Listed
none_at = |at| { start: 0, len: 0, next: at, bad: False }

word : List(U8), U64 -> U32
word = |b, at| U32.from_le_bytes(b, at) ?? 0

wide : List(U8), U64 -> U64
wide = |b, at| word(b, at).to_u64() + word(b, at + 4).to_u64() * 4294967296

unzigzag : U32 -> U32
unzigzag = |n| if (n % 2 == 1) (n // 2).bitwise_xor(0xFFFFFFFF) else n // 2

# The words of a turn that follow from the turn before.
stepped : List(U8), U32, U64, U64, Bool -> List(U8)
stepped = |b, words, gap, interval, arrival| {
	now = wide(b, 16).plus_wrap(gap)
	frame = if (arrival) wide(b, 8) else wide(b, 8).plus_wrap(1)
	turn = if (arrival) word(b, 52).plus_wrap(1) else 0
	b
		|> set_word(0, 1)
		|> set_word(4, words)
		|> set_wide(8, frame)
		|> set_wide(16, now)
		|> set_wide(24, now.plus_wrap(interval))
		|> set_wide(32, gap)
		|> set_word(52, turn)
}

set_wide : List(U8), U64, U64 -> List(U8)
set_wide = |b, at, n| set_word(set_word(b, at, n.to_u32_wrap()), at + 4, n.shr_zf_wrap(32).to_u32_wrap())

add_word : List(U8), U64, U32 -> List(U8)
add_word = |b, at, n| {
	sum = word(b, at).plus_wrap(n)
	set_word(b, at, sum)
}

# `at + 4` is at most the length of `b`.
set_word : List(U8), U64, U32 -> List(U8)
set_word = |b, at, w| {
	var $b = b
	var $k = 0.U64
	while $k < 4 {
		# `?? []` is never used. `?? $b` would copy the list.
		$b = $b.set(at + $k, w.shr_zf_wrap((8 * $k).to_u8_wrap()).to_u8_wrap()) ?? []
		$k = $k + 1
	}
	$b
}

# ------------------------------------------------------------ tests

# tests/unit/tapes/read.roc reads the shared tapes. Here is the way from the bytes to `Frame.Input`.

# The host "web", the code "c", holds 5, the flags "a/c".
head_of : List(U8)
head_of = [116, 97, 112, 101, 2, 0, 0, 0, 3, 119, 101, 98, 1, 99, 5, 3, 97, 47, 99]

# 200 words, a gap of 300 ns, a width of 640, and 3 bytes of mail.
turn0 : List(U8)
turn0 = [2 + 4 + 32, 172, 2, 1, 10, 128, 10, 3, 7, 8, 9, 77, 0, 0, 0]

# A call and its answer, then an arrival turn after 100 ns, with a width of 641 and 1 byte of events.
turn1 : List(U8)
turn1 = [128, 5, 129, 0, 200, 1, 2, 9, 1, 65, 0, 1 + 2 + 4 + 8, 100, 1, 10, 2, 1, 4, 78, 0, 0, 0]

Seen : { frame : U64, now : U64, width : U32, hash : U32, lists : List(List(U8)) }

seen_of : List(U8) -> Try(List(Seen), [CutTurn(U64), BadRecord(U64), NotTape])
seen_of = |bytes|
	match Tape.from_bytes(bytes) {
		Ok(t) => {
			folded = t.fold(
				[],
				|l, raw, hash| {
					i = Frame.decode(raw)
					l.append({ frame: i.frame, now: i.now_ns, width: i.surface.width, hash, lists: [raw.events, raw.readbacks, raw.mail] })
				},
			)
			match folded {
				Ok(l) => Ok(l)
				Err(CutTurn(n)) => Err(CutTurn(n))
				Err(BadRecord(n)) => Err(BadRecord(n))
			}
		}
		Err(_) => Err(NotTape)
	}

first : Seen
first = { frame: 1, now: 300, width: 640, hash: 77, lists: [[], [], [7, 8, 9]] }

expect seen_of(head_of.concat(turn0).concat(turn1)) == Ok([first, { frame: 1, now: 400, width: 641, hash: 78, lists: [[4], [], []] }])

# Every shorter tape is cut, but for those that end after a record.
expect {
	tape = head_of.concat(turn0).concat(turn1)
	whole = [head_of.len(), head_of.len() + turn0.len(), head_of.len() + turn0.len() + 2, head_of.len() + turn0.len() + 11]
	(head_of.len()..<tape.len()).iter().fold(True, |good, n| good and seen_of(tape.take_first(n)).is_ok() == whole.contains(n))
}

expect (0..<head_of.len()).iter().fold(True, |good, n| good and Tape.from_bytes(head_of.take_first(n)).is_err())

# The end of the tape has the count of the turns, and nothing follows it.
expect seen_of(head_of.concat(turn0).concat([131, 1])) == Ok([first])

expect seen_of(head_of.concat(turn0).concat([131, 2])) == Err(BadRecord(1)) and seen_of(head_of.concat(turn0).concat([131, 1, 130])) == Err(BadRecord(1))

# A list with the largest count.
expect seen_of(head_of.concat(turn0).concat([2 + 32, 0, 255, 255, 255, 255, 255, 255, 255, 255, 255, 1])) == Err(CutTurn(1))

expect seen_of(head_of.concat([64])) == Err(BadRecord(0)) and seen_of(head_of.concat([129, 0, 2, 0, 0, 0, 0, 0])) == Err(BadRecord(0))

expect
	match Tape.from_bytes(head_of) {
		Ok(t) => t.flags() == "a/c" and t.holds() == { keys: True, texts: False, answers: True } and t.fold(7, |n, _, _| n + 1) == Ok(7)
		Err(_) => False
	}

expect {
	kind = |bytes| match Tape.from_bytes(bytes) {
		Ok(_) => "ok"
		Err(BadTape) => "bad"
		Err(OtherContract(n)) => "contract ${n.to_str()}"
	}
	kind([]) == "bad" and kind([116, 97, 112, 101, 1, 0, 0, 0, 16]) == "contract 1" and kind([116, 97, 112, 100, 2, 0, 0, 0]) == "bad"
}

expect [0.U32, 1, 2, 0xFFFFFFFF].map(unzigzag) == [0, 0xFFFFFFFF, 1, 0x80000000]

expect taken({ status: 200, num: 0, text: "", body: [1] }) == Ok([1]) and taken({ status: 3, num: 0, text: "", body: [] }) == Err(NoRecorder)
