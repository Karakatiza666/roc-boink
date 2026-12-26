import core.Encoder
import core.Frame
import core.Io
import core.Lens
import core.View
import core.Worker

## `Post` and `Frame.Raw.mail` (tests/spec/specs/service_frame.scm): the frame loop posts to two
## services and logs what comes back. It needs no GPU library. app.roc (web) and app_dvui.roc
## (DVUI) start it.
Frames := [].{

	Todo : [One(U64, U8), Many(U64, U8), Pass(U64)]

	Game : {
		ports : List(U32),
		todo : List(Todo),
		eager : Bool,
		stamp : U64,
		commands : List(U8),
		log : List(Str),
	}

	Model : { game : Game, shown : Str }

	# The sum of the bytes so far, answered as one byte; the byte 200 takes long.
	adder : Worker.Service
	adder = Worker.service(
		"adder",
		|_| Ok(0.U64),
		|n, msg| {
			if msg == [200] {
				var $i = 0.U64
				var $x = 0.U64
				while $i < 1_000_000_000 {
					$x = ($x + $i) % 1000003
					$i = $i + 1
				}
				if $x == 1 {
					crash "never"
				}
			}
			next = msg.fold(n, |a, b| a + b.to_u64())
			(next, [next.to_u8_wrap()])
		},
	)

	# Answers the length of a message; crashes on the message [7].
	boom : Worker.Service
	boom = Worker.service(
		"boom",
		|_| Ok({}),
		|s, msg| {
			if msg == [7] {
				crash "boom in a service"
			}
			(s, [msg.len().to_u8_wrap()])
		},
	)

	# The records of `todo`: a port is the n-th open service (0 and 1), or one that is not open.
	post : Encoder, Game, U64, U8 -> Encoder
	post = |e, g, at, byte| {
		port = g.ports.get(at) ?? 99
		e.post(port, g.stamp, [byte])
	}

	encode : Game -> { commands : List(U8), stamp : U64 }
	encode = |g| {
		var $e = Encoder.new({})
		var $stamp = g.stamp
		var $any = Bool.False
		for t in g.todo {
			$any = Bool.True
			match t {
				One(at, byte) => {
					$stamp = $stamp + 1
					$e = post($e, { ..g, stamp: $stamp }, at, byte)
				}
				Many(at, n) => {
					var $i = 0
					while $i < n {
						$stamp = $stamp + 1
						$e = post($e, { ..g, stamp: $stamp }, at, 1)
						$i = $i + 1
					}
				}
				Pass(at) => {
					$stamp = $stamp + 1
					$e = post($e, { ..g, stamp: $stamp }, at, 1).u32(0x00010101)
				}
			}
		}
		{ commands: if ($any) $e.bytes() else [], stamp: $stamp }
	}

	# `PORT:STAMP=BYTE@FRAME`, or `PORT:STAMP!STATUS@FRAME TEXT`.
	answers : Frame.Arrivals -> List(Str)
	answers = |a|
		a.fold(
			[],
			|l, r| {
				head = "${r.tag.to_str()}:${r.stamp.to_str()}"
				what = if (r.status == 200) {
					"=${a.u32_at(r.at).to_str()}"
				} else {
					"!${r.status.to_str()}"
				}
				l.append("${head}${what}@${r.frame.to_str()}")
			},
		)

	# Whether a report says that something went wrong: `FrameStats` (the spec host) does not.
	wrong : Frame.Report -> Bool
	wrong = |r|
		match r {
			FrameStats(_) => Bool.False
			_ => Bool.True
		}

	report : Frame.Report -> Str
	report = |r|
		match r {
			ServiceLost(p, why) => "lost ${p.to_str()} ${why}"
			ServiceBehind(p, n) => "behind ${p.to_str()} ${n.to_str()}"
			Unsupported(why) => "unsupported ${why}"
			_ => "another report"
		}

	# An arrival turn posts `Pass` only: its list has a render pass, so nothing of it is sent.
	step : Game, Frame.Input -> Game
	step = |g, input| {
		n = match input.turn {
			Vsync => 0
			Arrival(k) => k
		}
		lines = answers(input.mail).concat(input.reports.keep_if(wrong).map(report))
		log = if (lines.is_empty()) g.log else g.log.append("${input.frame.to_str()}.${n.to_str()} ${Str.join_with(lines, " ")}")
		passes = g.todo.keep_if(
			|t|
				match t {
					Pass(_) => Bool.True
					_ => Bool.False
				},
		)
		now = if (n == 0) g.todo.keep_if(
			|t|
				match t {
					Pass(_) => Bool.False
					_ => Bool.True
				},
		) else passes
		later = if (n == 0) passes else []
		list = encode({ ..g, todo: now })
		{ ..g, log, commands: list.commands, stamp: list.stamp, todo: later }
	}

	out : Game -> Frame.Out
	out = |g| { commands: g.commands, changed: 0, run: Continue, on_arrival: g.eager }

	game : Frame.Loop(Model)
	game = Frame.loop(
		{ surface: "", at: "game", labels: [], ui_every_ns: 0 },
		Lens.new(|m| m.game, |m, f| { ..m, game: f(m.game) }),
		step,
		out,
	)

	open! : Io(Model) => Try({}, [Canceled])
	open! = |io| {
		for s in [adder, boom] {
			match Worker.open!(io, s, []) {
				Ok(p) => io.write!(|m| { ..m, game: { ..m.game, ports: m.game.ports.append(Worker.port_id(p)) } })
				Err(e) => io.write!(|m| { ..m, shown: Worker.message(e) })
			}
		}
		io.write!(|m| { ..m, shown: "open" })
		Ok({})
	}

	close! : Io(Model) => Try({}, [Canceled])
	close! = |io| {
		io.write!(
			|m| {
				port = m.game.ports.get(0) ?? 99
				{ ..m, shown: "close ${port.to_str()}" }
			},
		)
		p = io.read!(|m| m.game.ports.get(0) ?? 99)
		a = io.op!(151, p.to_u64(), "", [])
		io.write!(|m| { ..m, shown: "closed ${a.status.to_str()}" })
		Ok({})
	}

	push : Model, Todo -> Model
	push = |m, t| { ..m, game: { ..m.game, todo: m.game.todo.append(t) } }

	click : Str, (Model -> Model) -> View(Model)
	click = |id, f|
		View.el(
			"button",
			[Static("id", id), On("click", 0, With(|s, _, _, _, _| f(s)))],
			[View.text(id)],
		)

	run : Str, (Io(Model) => Try({}, [Canceled])) -> View(Model)
	run = |id, task!|
		View.el(
			"button",
			[
				Static("id", id),
				On(
					"click",
					0,
					With(
						|s, _, _, _, ctx| {
							ctx.run!(task!)
							s
						},
					),
				),
			],
			[View.text(id)],
		)

	summary : Model -> Model
	summary = |m| { ..m, shown: Str.join_with(m.game.log, "; "), game: { ..m.game, log: [] } }

	view : View(Model)
	view =
		View.el(
			"column",
			[],
			[
				run("open", open!),
				run("close", close!),
				click("post", |m| push(m, One(0, 2))),
				click("slow", |m| push(m, One(0, 200))),
				click("unknown", |m| push(m, One(9, 1))),
				click("many", |m| push(m, Many(0, 10))),
				click("boom", |m| push(m, One(1, 7))),
				click("after", |m| push(m, One(1, 3))),
				click("pass", |m| push(m, Pass(0))),
				click("eager", |m| { ..m, game: { ..m.game, eager: Bool.not(m.game.eager) } }),
				click("show", summary),
				View.el("label", [Static("id", "shown")], [View.text_of(|m| m.shown)]),
			],
		)

	## The model at the start.
	init : {} -> Frames.Model
	init = |{}| {
		game: { ports: [], todo: [], eager: Bool.False, stamp: 0, commands: [], log: [] },
		shown: "",
	}

	entries : List(Worker.Service)
	entries = [adder, boom]
}
