import core.Ctx
import core.Io
import core.Saves
import core.View
import html.Html exposing [attr, el, on_click_with, on_input, text, text_of]

# The app of tests/spec/specs/saves_*.scm and tests/e2e/saves_web.mjs: core Saves (kind 159). The
# fields give the name, the text of the value and a length. With a length above 0 the value is
# that many copies of the first byte of the text, else it is the text. `#out` shows the last answer.
# A read value of more than 40 bytes shows as `N x C` when all its bytes are C.
SavesPage :: [].{
	Model : { name : Str, value : Str, size : Str, out : Str }

	init! : Str, Ctx(Model) => Model
	init! = |_flags, _ctx| { name: "", value: "", size: "", out: "" }

	show_value : List(U8) -> Str
	show_value = |bytes|
		if bytes.len() <= 40 {
			Str.from_utf8_lossy(bytes)
		} else {
			first = bytes.first() ?? 0
			if (bytes.all(|b| b == first)) "${bytes.len().to_str()} x ${Str.from_utf8_lossy([first])}" else "mixed bytes"
		}

	value_of : Model -> List(U8)
	value_of = |m| {
		bytes = m.value.to_utf8()
		size = U64.from_str(m.size) ?? 0
		if (size == 0) bytes else List.repeat(bytes.first() ?? 0, size)
	}

	entry_line : Saves.Entry -> Str
	entry_line = |e| {
		# A time after 2020 shows that the host gave milliseconds.
		when = if (e.saved_ms > 1577836800000) "now" else "bad time ${e.saved_ms.to_str()}"
		"${e.name} ${e.bytes.to_str()} ${when}"
	}

	report! : Io(Model), Str => Try({}, [Canceled])
	report! = |io, out| {
		io.write!(|m| { ..m, out })
		Ok({})
	}

	done : Try({}, Saves.Error), Str -> Str
	done = |r, word|
		match r {
			Ok({}) => word
			Err(e) => failed(e)
		}

	failed : Saves.Error -> Str
	failed = |e|
		match e {
			Missing => "missing"
			Quota => "quota"
			Canceled => "canceled"
			Failed(why) => "failed ${why}"
			Unsupported(_) => "unsupported"
		}

	# The fields are read in the task, so that no handler captures the model.
	button : Str, (Io(Model) => Try({}, [Canceled])) -> View(Model)
	button = |label, task!|
		el(
			"button",
			[
				on_click_with(
					|m, ctx| {
						ctx.run!(task!)
						{ ..m, out: "" }
					},
				),
			],
			[text(label)],
		)

	name_of! : Io(Model) => Str
	name_of! = |io| io.read!(|m| m.name)

	write! : Io(Model) => Try({}, [Canceled])
	write! = |io| {
		bytes = io.read!(value_of)
		report!(io, done(Saves.write!(io, name_of!(io), bytes), "written"))
	}

	field : Tags, Str, (Str, Model -> Model) -> View(Model)
	field = |tags, id, set| el(tags.input, [attr("id", id), attr(tags.label, id), on_input(set)], [])

	# The tags that differ by host: DVUI has its own.
	Tags : { root : Str, input : Str, line : Str, label : Str }

	view_in : Tags -> View(Model)
	view_in = |tags|
		el(
			tags.root,
			[],
			[
				field(tags, "name", |name, m| { ..m, name }),
				field(tags, "value", |value, m| { ..m, value }),
				field(tags, "size", |size, m| { ..m, size }),
				el(tags.line, [attr("id", "out")], [text_of(|m| m.out)]),
				button("Write", write!),
				# Two tasks write at the same time: the one that was asked last must win.
				el(
					"button",
					[
						on_click_with(
							|m, ctx| {
								ctx.run!(|io| Saves.write!(io, name_of!(io), "first".to_utf8()).map_err(|_| Canceled))
								ctx.run!(write!)
								{ ..m, out: "" }
							},
						),
					],
					[text("Write twice")],
				),
				# The task of the write is canceled right after it asked for the write.
				el(
					"button",
					[
						on_click_with(
							|m, ctx| {
								ctx.latest!("canceled", write!)
								ctx.cancel!("canceled")
								{ ..m, out: "asked" }
							},
						),
					],
					[text("Write and cancel")],
				),
				button(
					"Read",
					|io| {
						out = match Saves.read!(io, name_of!(io)) {
							Ok(bytes) => "read ${show_value(bytes)}"
							Err(e) => failed(e)
						}
						report!(io, out)
					},
				),
				button("Remove", |io| report!(io, done(Saves.remove!(io, name_of!(io)), "removed"))),
				button(
					"List",
					|io| {
						out = match Saves.list!(io) {
							Ok(entries) => "list: ${Str.join_with(entries.map(entry_line), ", ")}"
							Err(e) => failed(e)
						}
						report!(io, out)
					},
				),
			],
		)
}
