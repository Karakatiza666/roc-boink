import core.Codec
import core.Ctx
import core.Io
import core.View
import core.Worker

## Streams and file folds of core `Worker` in the core vocabulary only, for app.roc (web) and
## app_macos.roc (the macOS Linux test host): tests/spec/specs/worker_stream.scm.
Streams := [].{

	Model : { log : List(Str) }

	init : {} -> Streams.Model
	init = |{}| { log: [] }

	entries : List(Worker.Service)
	entries = [Worker.stream_service(words), Worker.stream_service(forever), tally]

	## The buttons, the file picker `picker` (its event goes to `fold_picked!`) and the log, in a
	## `column` element with the log in a `line` element.
	view_of : Str, Str, View(Streams.Model) -> View(Streams.Model)
	view_of = |column, line, picker|
		View.el(
			column,
			[],
			[
				button("words", |ctx| ctx.run!(words!)),
				button("forever", |ctx| ctx.latest!("stream", forever!)),
				button("stop", |ctx| ctx.cancel!("stream")),
				picker,
				View.el(line, [Static("id", "log")], [View.text_of(|m| Str.join_with(m.log, ", "))]),
			],
		)

	## The handler of the picker's event: fold the first file.
	fold_picked! : Streams.Model, Ctx(Streams.Model), Str => Streams.Model
	fold_picked! = |m, ctx, event| {
		match Ctx.picked(event).files.first() {
			Ok(file) => ctx.run!(|io| fold!(io, file.id))
			Err(_) => {}
		}
		m
	}
}

# The length of each word, then several at once, with progress between them.
words : Worker.Unfold(Str, U64)
words = Worker.unfold(
	"words",
	Codec.msgpack({}),
	Codec.msgpack({}),
	|text| { rest: text.split_on(" "), total: text.split_on(" ").len(), done: 0 },
	|st|
		match st.rest {
			[] => End
			[first, .. as rest] =>
				if st.done == 1 {
					Progress({ done: st.done, total: st.total }, { ..st, done: st.done + 1 })
				} else if st.done == 3 {
					Items(st.rest.map(|w| w.count_utf8_bytes()), { ..st, rest: [] })
				} else {
					Item(first.count_utf8_bytes(), { ..st, rest, done: st.done + 1 })
				}
		},
)

# Never ends: only a cancel stops it.
forever : Worker.Unfold({}, U64)
forever = Worker.unfold("forever", Codec.msgpack({}), Codec.msgpack({}), |{}| 0.U64, |n| Item(n, n + 1))

# The bytes, lines and messages of a file; the empty message asks for them.
tally : Worker.Service
tally = Worker.service(
	"tally",
	|_| Ok({ bytes: 0.U64, lines: 0.U64, pieces: 0.U64 }),
	|t, msg|
		if msg.is_empty() {
			(t, "${t.bytes.to_str()} bytes, ${t.lines.to_str()} lines, ${t.pieces.to_str()} pieces".to_utf8())
		} else {
			lines = msg.fold(t.lines, |n, b| if (b == '\n') n + 1 else n)
			({ bytes: t.bytes + msg.len(), lines, pieces: t.pieces + 1 }, [])
		},
)

say! : Io(Streams.Model), Str => {}
say! = |io, line| io.write!(|m| { ..m, log: m.log.append(line) })

words! : Io(Streams.Model) => Try({}, [Canceled])
words! = |io| {
	r = Worker.stream!(
		io,
		{},
		words,
		"one three five seven eleven",
		|event, io2| {
			match event {
				Item(n) => say!(io2, n.to_str())
				Progress(p) => say!(io2, "${p.done.to_str()}/${p.total.to_str()}")
			}
			Ok({})
		},
	)
	say!(io, match r {
		Ok({}) => "end"
		Err(e) => Worker.message(e)
	})
	Ok({})
}

# Shows one item, then sleeps: the cancel of the spec lands in the sleep.
forever! : Io(Streams.Model) => Try({}, [Canceled])
forever! = |io| {
	r = Worker.stream!(
		io,
		{},
		forever,
		{},
		|event, io2| {
			match event {
				Item(n) => say!(io2, "item ${n.to_str()}")
				Progress(_) => {}
			}
			io2.sleep!(1000)
		},
	)
	match r {
		Err(Canceled) => Err(Canceled)
		_ => {
			say!(io, "forever ended")
			Ok({})
		}
	}
}

fold! : Io(Streams.Model), U32 => Try({}, [Canceled])
fold! = |io, file| {
	match Worker.fold_file!(io, {}, tally, file, []) {
		Ok(out) => say!(io, Str.from_utf8(out) ?? "not text")
		Err(Canceled) => return Err(Canceled)
		Err(e) => say!(io, Str.inspect(e))
	}
	Ok({})
}

button : Str, (Ctx(Streams.Model) => {}) -> View(Streams.Model)
button = |id, press!|
	View.el(
		"button",
		[
			Static("id", id),
			On(
				"click",
				0,
				With(
					|s, _, _, _, ctx| {
						press!(ctx)
						s
					},
				),
			),
		],
		[View.text(id)],
	)
