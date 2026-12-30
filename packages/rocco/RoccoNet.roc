import core.Ctx
import core.Frame
import core.Io
import net.Relay
import net.Room

## The line of a game with several players (`net.Room`) to its relay. `Kit` calls it: give the spec
## the field `net`, and call `Kit.online!`.
##
## What the relay says goes to the frame loop as a text of the page (`Frame.tell!`). So a `Tape` has
## it, and it needs no refresh of the view. What the room says waits in the room, and a turn wakes the
## task that sends it.
RoccoNet :: [].{

	## What the frame does with the clock of the game, as `Lockstep.drive` says it: a speed in percent,
	## 0 for a pause, or so many steps at once.
	Drive : [Speed(U32), Skip(U32)]

	## The room in the world, and what each frame does before its steps with its time.
	Line(w) : {
		room : w -> Room,
		over_room : w, (Room -> Room) -> w,
		frame : w, U64 -> (w, RoccoNet.Drive),
	}

	## The field `net` of the spec, which `part` makes.
	Part(w) : {
		line : RoccoNet.Line(w),
		turn : RoccoNet.Line(w), w, Frame.Input -> { world : w, any : Bool, drive : RoccoNet.Drive },
		asks : RoccoNet.Line(w), w -> Bool,
		is_own : Str -> Bool,
	}

	part : RoccoNet.Line(w) -> RoccoNet.Part(w)
	part = |line| {
		line,
		turn: |l, world, i| {
			heard = RoccoNet.arrive(l, world, i.mail)
			(framed, drive) = (l.frame)(heard.world, i.now_ns)
			{ world: framed, any: heard.any, drive }
		},
		asks: |l, world| {
			room = (l.room)(world)
			room.is_joined() and room.has_outgoing()
		},
		is_own: |text| RoccoNet.read(text) != Other,
	}

	## The texts of a turn for the room. `any`: the line ended, which a task waits for.
	arrive : RoccoNet.Line(w), w, Frame.Arrivals -> { world : w, any : Bool }
	arrive = |line, world, mail|
		mail.told(
			{ world, any: False },
			|s, text|
				match RoccoNet.read(text) {
					Bytes(bytes) => { world: (line.over_room)(s.world, |r| r.arrive(bytes)), any: s.any }
					Lost => { world: (line.over_room)(s.world, |r| r.line_lost()), any: True }
					GaveUp => { world: (line.over_room)(s.world, |r| r.give_up()), any: True }
					Other => s
				},
		)

	## What a text of the page is for the room. `Other`: a text of the game.
	read : Str -> [Bytes(List(U8)), Lost, GaveUp, Other]
	read = |text| {
		bytes = text.to_utf8()
		if !bytes.starts_with(prefix) {
			Other
		} else {
			match bytes.get(prefix.len()) {
				Ok('m') => Bytes(unhex(bytes, prefix.len() + 1))
				Ok('l') => Lost
				Ok('g') => GaveUp
				_ => Other
			}
		}
	}

	## The text for bytes of the relay.
	write : List(U8) -> Str
	write = |bytes| Str.from_utf8_lossy(bytes.fold(List.with_capacity(prefix.len() + 1 + 2 * bytes.len()).concat(prefix).append('m'), |out, b| out.append(digit(b // 16)).append(digit(b % 16))))

	## Keep a line whenever the room needs one, until the task is canceled. `url`: the address of the
	## relay. `open!`: `|io, url| WebSocket.connect!(io, { url: url })` of the platform.
	keep! : Io(s), Ctx(m), { room : s -> Room, over_room : s, (Room -> Room) -> s, url : s -> Str }, (Io(s), Str => Try({ conn : conn, ..o }, e)) => Try({}, [Canceled])
		where [
			conn.send! : conn, [Text(Str), Binary(List(U8))] => Try(conn, e),
			conn.receive_within! : conn, U64 => Try((conn, [Message([Text(Str), Binary(List(U8))]), TimedOut]), e),
			conn.close! : conn, U16, Str => Try(conn, e),
		]
	keep! = |io, ctx, at, open!| {
		visit = io.when!(
			|s| {
				room = (at.room)(s)
				if (room.needs_line()) Ok(room.visit()) else Err(Quiet)
			},
		)?
		tries!(io, ctx, at, open!, visit, 0)?
		RoccoNet.keep!(io, ctx, at, open!)
	}
}

At(s) : { room : s -> Room, over_room : s, (Room -> Room) -> s, url : s -> Str }

needs : At(s), s, U64 -> Bool
needs = |at, s, visit| {
	room = (at.room)(s)
	room.visit() == visit and room.needs_line()
}

# One room, until it needs no line. `failed`: the tries in a row that gave no line.
tries! : Io(s), Ctx(m), At(s), (Io(s), Str => Try({ conn : conn, ..o }, e)), U64, U64 => Try({}, [Canceled])
	where [
		conn.send! : conn, [Text(Str), Binary(List(U8))] => Try(conn, e),
		conn.receive_within! : conn, U64 => Try((conn, [Message([Text(Str), Binary(List(U8))]), TimedOut]), e),
		conn.close! : conn, U16, Str => Try(conn, e),
	]
tries! = |io, ctx, at, open!, visit, failed| {
	if !io.read!(|s| needs(at, s, visit)) {
		return Ok({})
	}
	(url, hello) = io.read!(|s| ((at.url)(s), (at.room)(s).hello()))
	was_up = match open!(io, url) {
		Ok({ conn, .. }) =>
			match conn.send!(Binary(hello)) {
				Ok(_) => {
					io.latest!(send_key, |own| send_all!(own, at, conn, visit))
					heard = hear_all!(io, ctx, at, conn, visit, False)
					_ = conn.close!(1000, left)
					heard
				}
				Err(_) => False
			}
		Err(_) => False
	}
	if !io.read!(|s| needs(at, s, visit)) {
		return Ok({})
	}
	Frame.tell!(ctx, lost)
	count = if (was_up) 0 else failed + 1
	match waits_ms.get(count) {
		Ok(ms) => {
			io.sleep!(ms)?
			# The room has to know that the line was lost before a new one says hello.
			io.when!(|s| if (needs(at, s, visit) and (at.room)(s).is_joined()) Err(Joined) else Ok({}))?
			tries!(io, ctx, at, open!, visit, count)
		}
		Err(_) => {
			Frame.tell!(ctx, gave_up)
			io.when!(|s| if (needs(at, s, visit)) Err(Early) else Ok({}))
		}
	}
}

# Until the line ends, or the room is another one. True when the relay said something.
hear_all! : Io(s), Ctx(m), At(s), conn, U64, Bool => Bool where [conn.receive_within! : conn, U64 => Try((conn, [Message([Text(Str), Binary(List(U8))]), TimedOut]), e)]
hear_all! = |io, ctx, at, conn, visit, any|
	match conn.receive_within!(silent_ms) {
		Ok((next, Message(Binary(bytes)))) => {
			# A message for an earlier room is not for this one.
			if !io.read!(|s| (at.room)(s).visit() == visit) {
				return any
			}
			Frame.tell!(ctx, RoccoNet.write(bytes))
			hear_all!(io, ctx, at, next, visit, True)
		}
		_ => any
	}

# Send what the room says. When the room needs no line, or is another one, leave and end the line.
send_all! : Io(s), At(s), conn, U64 => Try({}, [Canceled])
	where [
		conn.send! : conn, [Text(Str), Binary(List(U8))] => Try(conn, e),
		conn.close! : conn, U16, Str => Try(conn, e),
	]
send_all! = |io, at, conn, visit| {
	next = io.when!(
		|s| {
			room = (at.room)(s)
			if room.visit() != visit {
				Ok(Leave)
			} else if room.is_joined() and room.has_outgoing() {
				Ok(Send)
			} else if room.needs_line() {
				Err(Nothing)
			} else {
				Ok(Close)
			}
		},
	)?
	match next {
		Send => {
			# No turn runs between the wait, the read and the write.
			out = io.read!(
				|s| {
					(_, all) = (at.room)(s).outgoing()
					all
				},
			)
			io.write!(
				|s|
					(at.over_room)(
						s,
						|r| {
							(sent, _) = r.outgoing()
							sent
						},
					),
			)
			if (send_each!(conn, out, 0)) send_all!(io, at, conn, visit) else Ok({})
		}
		Leave => {
			_ = conn.send!(Binary(Relay.leave))
			_ = conn.close!(1000, left)
			Ok({})
		}
		Close => {
			_ = conn.close!(1000, left)
			Ok({})
		}
	}
}

send_each! : conn, List(List(U8)), U64 => Bool where [conn.send! : conn, [Text(Str), Binary(List(U8))] => Try(conn, e)]
send_each! = |conn, out, i|
	match out.get(i) {
		Ok(bytes) =>
			match conn.send!(Binary(bytes)) {
				Ok(next) => send_each!(next, out, i + 1)
				Err(_) => False
			}
		Err(_) => True
	}

# The reason of the close. tests/rocco/web.sh looks for it in a game without `net`.
left : Str
left = "the game left the room of the relay"

send_key : Str
send_key = "rocco.net.send"

lost : Str
lost = "boink.net:l"

gave_up : Str
gave_up = "boink.net:g"

prefix : List(U8)
prefix = "boink.net:".to_utf8()

# The relay sends something every 4 s, so a line with no message for this time is lost.
silent_ms : U64
silent_ms = 12000

# The waits between two tries. After the last one the seat is gone at the relay (30 s) for sure.
waits_ms : List(U64)
waits_ms = [250, 500, 1000, 2000, 4000, 4000, 4000, 4000, 4000, 4000, 4000, 4000, 4000]

digit : U8 -> U8
digit = |n| if (n < 10) '0' + n else 'a' + n - 10

value : U8 -> U8
value = |c| if (c >= 'a' and c <= 'f') c - 'a' + 10 else if (c >= '0' and c <= '9') c - '0' else 0

unhex : List(U8), U64 -> List(U8)
unhex = |text, from| {
	n = if (text.len() > from) (text.len() - from) // 2 else 0
	var $out = List.with_capacity(n)
	var $i = 0.U64
	while $i < n {
		$out = $out.append(value(text.get(from + 2 * $i) ?? '0') * 16 + value(text.get(from + 2 * $i + 1) ?? '0'))
		$i = $i + 1
	}
	$out
}

# ------------------------------------------------------------ tests

# All bytes go through the text and come back.
expect {
	all = List.repeat({}, 256).map_with_index(|_, i| i.to_u8_wrap())
	RoccoNet.read(RoccoNet.write(all)) == Bytes(all) and RoccoNet.read(RoccoNet.write([])) == Bytes([]) and RoccoNet.write([0, 255]) == "boink.net:m00ff"
}

expect RoccoNet.read(lost) == Lost and RoccoNet.read(gave_up) == GaveUp and RoccoNet.read("start") == Other and RoccoNet.read("boink.net:") == Other and RoccoNet.read("") == Other

# The texts of a turn reach the room in their order, and those of the game do not.
expect {
	room = Room.new({ rules: 1 }).enter({ room: "a", how: Join }, { name: "", ready: True, pick: 0 })
	line = { room: |r| r, over_room: |r, f| f(r), frame: |r, _| (r, Speed(100)) }
	mail = |texts| texts.fold(Frame.Arrivals.empty({}), |m, text| m.answer({ tag: 0x8000_0003, stamp: 0, bytes: text.to_utf8() }))
	quiet = RoccoNet.arrive(line, room, mail(["start"]))
	over = RoccoNet.arrive(line, room, mail([gave_up]))
	!quiet.any and over.any and quiet.world.stage() == Joining and over.world.stage() == Over(LineLost)
}

# What a room says without a line waits for the next line, and wakes no task until then.
expect {
	room = Room.new({ rules: 1 }).enter({ room: "a", how: Join }, { name: "", ready: True, pick: 0 })
	joined = room.arrive(Relay.welcome({ seat: 0, seats: 2, taken: 1, shut: False, key: List.repeat(9, 16), next: 0 })).hear(1).0.outgoing().0
	line = { room: |r| r, over_room: |r, f| f(r), frame: |r, _| (r, Speed(100)) }
	{ asks, .. } = RoccoNet.part(line)
	!asks(line, joined) and asks(line, joined.say([20])) and !asks(line, joined.line_lost().say([20]))
}
