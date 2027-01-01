import Await
import Bind
import Codec
import Ctx
import Io

## Two things that cross to JavaScript.
##
## The values that cross between a template and a custom element (`<sl-input value={name}>`,
## docs/TEMPLATES_DESIGN.md "Values of custom elements"). boink writes the calls. A value goes to the element as
## JSON, or as `'` and a text: an app whose values are text, `Bool` and numbers links no JSON.
##
## JS effects (site/content/web/javascript-effects.md): a Roc module declares typed endpoints and
## the JS file of the same name beside it implements them. `Pdf.roc` and `Pdf.js`:
##
## ```roc
## text : Js.Call({ file : U32 }, { text : Str }, [Encrypted])
## text = Js.call("Pdf.text")
## ```
##
## A task then calls `Pdf.text.ask!(io, { file })`. Kinds 230 to 234 (docs/gpu/DESIGN.md 5.3);
## JS runs on the web only.
Js :: [].{

	## A text.
	text : Str -> Str
	text = |t| "'${t}"

	flag : Bool -> Str
	flag = |b| if (b) "true" else "false"

	## The text of a field that is a `Bind.Entry(t)`.
	entry : Bind.Entry(t) -> Str where [t.to_str : t -> Str]
	entry = |e| Js.text(Bind.entry_text(e))

	## Any value that JSON can hold; "" for one that it cannot, such as `NaN`: the runtime then
	## reports it and leaves the element as it is.
	json : a -> Str where [a.Json.Encodable(err)]
	json = |v| Json.to_str_try(v) ?? ""

	## A value of an element, of the type that the template uses.
	read : Str -> Try(a, [InvalidJson(Str)]) where [a.Json.Parseable([InvalidJson(Str)])]
	read = |json_text| Json.parse(json_text)

	## The value that `send({ picked: v })` of a `.js` component gives for `name`. `wire` is a line `name JSON`
	## for each value.
	sent : Str, Str -> Try(a, [InvalidJson(Str), NotSent]) where [a.Json.Parseable([InvalidJson(Str)])]
	sent = |wire, name|
		match wire.split_on("\n").find_first(|l| l.starts_with("${name} ")) {
			Ok(l) =>
				match Json.parse(l.drop_prefix("${name} ")) {
					Ok(v) => Ok(v)
					Err(InvalidJson(why)) => Err(InvalidJson(why))
				}
			Err(_) => Err(NotSent)
		}

	read_flag : Str -> Try(Bool, [InvalidJson(Str)])
	read_flag = |json_text|
		match json_text {
			"true" => Ok(Bool.True)
			"false" => Ok(Bool.False)
			_ => Err(InvalidJson("${json_text} is no Bool"))
		}

	## A field for text has a number as a string.
	read_number : Str -> Try(n, [InvalidJson(Str)]) where [n.from_str : Str -> Try(n, _e)]
	read_number = |json_text| {
		N : n
		N.from_str(json_text.drop_prefix("\"").drop_suffix("\"")).map_err(|_| InvalidJson("${json_text} is no number of the field's type"))
	}

	## The attribute that the static render of a page has for the value: a text or a number as it is,
	## `True` as an attribute without a value. A list or a record has none.
	attribute : Str -> [Value(Str), Present, Absent]
	attribute = |wire|
		match wire.to_utf8() {
			['\'', .. as rest] => Value(Str.from_utf8_lossy(rest))
			['"', ..] => Value(Json.parse(wire) ?? "")
			[c, ..] if (c == '-' or (c >= '0' and c <= '9')) => Value(wire)
			_ => if (wire == "true") Present else Absent
		}

	# ------------------------------------------------------------ JS effects

	## Why a JS effect gave no answer, other than its own typed error.
	## `Thrown`: the JS threw something that is not `fx.fail` (the message).
	## `Undecodable`: the answer or the failure does not decode to the Roc type (the endpoint and
	## the reason). `Unencodable`: the input has no JSON form, or the JS gave a value with no JSON
	## form. `Gone`: a handle in the input was freed. `Missing`: no JS module or no export of that
	## name (the build check stops this; it can happen with a stale page in dev). `NotHere`: no JS
	## on this host, or a restricted `Io` (`Io.restrict`).
	Problem : [Thrown(Str), Undecodable(Str), Unencodable(Str), Gone(Str), Missing(Str), NotHere(Str)]

	## The error of `ask!` and `listen!`. `Canceled` is a tag of its own, so it joins the
	## `[Canceled, ..e]` of every task.
	Error(e) : [Canceled, Failed(e), JsErr(Js.Problem)]

	## One endpoint with one answer: input `i`, answer `a`, typed error `e`.
	Call(i, a, e) :: { name : Str, input : Codec(i), answer : Codec(a), error : Codec(e) }.{

		## Ask the JS and wait for the answer. A cancellation point: a cancel aborts `fx.signal`.
		ask! : Js.Call(i, a, e), Io(s), i => Try(a, Js.Error(e))
		ask! = |endpoint, io, input| {
			wire = wire_text(endpoint.name, endpoint.input, input)?
			reply = io.op!(230, 0, wire, [])
			if reply.status == 200 {
				decode_answer(endpoint.name, endpoint.answer, reply.text)
			} else {
				Err(failure(endpoint.name, endpoint.error, reply))
			}
		}

		## The task that asks and applies `reply` of the outcome in one write, for `ctx.run!`,
		## `latest!`, `first!` and `ctx.root()`. A cancel applies nothing.
		task : Js.Call(i, a, e), i, (Try(a, [Failed(e), JsErr(Js.Problem)]) -> (s -> s)) -> (Io(s) => Try({}, [Canceled]))
		task = |endpoint, input, reply|
			|io| {
				outcome = match Js.Call.ask!(endpoint, io, input) {
					Ok(v) => Ok(v)
					Err(Canceled) => return Err(Canceled)
					Err(Failed(e)) => Err(Failed(e))
					Err(JsErr(p)) => Err(JsErr(p))
				}
				io.write!(reply(outcome))
				Ok({})
			}

		## Call from a handler, with no reply: analytics, a log. A failure goes to standard
		## error (the console on the web).
		fire! : Js.Call(i, a, e), Ctx(s), i => {}
		fire! = |endpoint, ctx, input|
			ctx.run!(
				|io|
					match Js.Call.ask!(endpoint, io, input) {
						Ok(_) => Ok({})
						Err(Canceled) => Err(Canceled)
						Err(problem) => {
							io.eprint!("boink: ${endpoint.name}: ${Js.message(problem)}")
							Ok({})
						}
					},
			)

		## For tests: this endpoint answers `r` (`faked`).
		fake : Js.Call(i, a, e), Try(a, e) -> Js.Fake
		fake = |endpoint, r| Js.Call.fake_with(endpoint, |_| r)

		## For tests: the answer is `answer` of the input.
		fake_with : Js.Call(i, a, e), (i -> Try(a, e)) -> Js.Fake
		fake_with = |endpoint, answer| {
			name: endpoint.name,
			answer: Reply(
				|input_json|
					match endpoint.input.decode(input_json.to_utf8()) {
						Ok(input) =>
							match answer(input) {
								Ok(v) => encoded_answer(200, endpoint.answer, v)
								Err(e) => encoded_answer(6, endpoint.error, e)
							}
						Err(Invalid(why)) => text_answer(7, "the fake cannot decode the input: ${why}")
					},
			),
		}

		## For tests: the JS throws `message`.
		fake_throw : Js.Call(i, a, e), Str -> Js.Fake
		fake_throw = |endpoint, why| { name: endpoint.name, answer: Reply(|_| text_answer(7, why)) }
	}

	## One stream of values: arguments `i`, values `v`, typed error `e`.
	Events(i, v, e) :: { name : Str, input : Codec(i), value : Codec(v), error : Codec(e) }.{

		## Start the stream with `args`. It belongs to the current scope: it stops when the scope
		## ends.
		listen! : Js.Events(i, v, e), Io(s), i => Try(Js.Listener(v, e), Js.Error(e))
		listen! = |stream, io, args| {
			wire = wire_text(stream.name, stream.input, args)?
			reply = io.op!(232, 0, wire, [])
			if reply.status == 200 {
				Ok(
					Js.Listener.{
						id: reply.num,
						name: stream.name,
						value: stream.value,
						error: stream.error,
						op!: |kind, num| io.op!(kind, num, "", []),
					},
				)
			} else {
				Err(failure(stream.name, stream.error, reply))
			}
		}

		## The text of the `js` subscription of `<boink:listen>` (boink writes the call). It is
		## the text of kind 232. Arguments with no JSON form give no JSON after the name, and the
		## runtime stops the stream with a `t` event.
		sub_arg : Js.Events(i, v, e), i -> Str
		sub_arg = |stream, args|
			wire_text(stream.name, stream.input, args) ?? "${mark}\t${stream.name}\n"

		## An event of the `js` subscription: `v` and a value, `f` and a failure, `t` and the
		## message of a throw, `e` for the end, each with a tab after the letter.
		read_event : Js.Events(i, v, e), Str -> [Value(v), Stopped(Try({}, [Failed(e), JsErr(Js.Problem)]))]
		read_event = |stream, event|
			if event.starts_with("v\t") {
				match stream.value.decode(event.drop_prefix("v\t").to_utf8()) {
					Ok(v) => Value(v)
					Err(Invalid(why)) => Stopped(Err(JsErr(Undecodable("${stream.name}: ${why}"))))
				}
			} else if event.starts_with("f\t") {
				match stream.error.decode(event.drop_prefix("f\t").to_utf8()) {
					Ok(e) => Stopped(Err(Failed(e)))
					Err(Invalid(why)) => Stopped(Err(JsErr(Undecodable("${stream.name}: the failure: ${why}"))))
				}
			} else if event.starts_with("t\t") {
				Stopped(Err(JsErr(Thrown(event.drop_prefix("t\t")))))
			} else if event.starts_with("e\t") {
				Stopped(Ok({}))
			} else {
				Stopped(Err(JsErr(Undecodable("${stream.name}: the event ${event}"))))
			}

		## For tests: the stream starts and has no values; its first `next!` ends it as `end`
		## says. For values, send the event texts of `read_event` to the subscription.
		fake : Js.Events(i, v, e), [Ended, Failed(e)] -> Js.Fake
		fake = |stream, end| {
			last = match end {
				Ended => text_answer(8, "")
				Failed(e) => encoded_answer(6, stream.error, e)
			}
			{ name: stream.name, answer: Stream(last) }
		}
	}

	## A running stream that a task reads.
	Listener(v, e) :: { id : U64, name : Str, value : Codec(v), error : Codec(e), op! : U32, U64 => Io.Answer }.{

		## The next value; it waits for it. `Ended`: the JS called `fx.end()`.
		next! : Js.Listener(v, e) => Try(v, [Canceled, Ended, Failed(e), JsErr(Js.Problem)])
		next! = |listener| {
			reply = (listener.op!)(233, listener.id)
			if reply.status == 200 {
				match decode_answer(listener.name, listener.value, reply.text) {
					Ok(v) => Ok(v)
					Err(JsErr(p)) => Err(JsErr(p))
				}
			} else if reply.status == 8 {
				Err(Ended)
			} else {
				match failure(listener.name, listener.error, reply) {
					Canceled => Err(Canceled)
					Failed(e) => Err(Failed(e))
					JsErr(p) => Err(JsErr(p))
				}
			}
		}

		## Stop now. The scope end also stops it.
		stop! : Js.Listener(v, e) => {}
		stop! = |listener| {
			_ = (listener.op!)(234, listener.id)
			{}
		}
	}

	## A JS object that Roc holds. `t` names its kind, so a map handle is not a marker handle. It
	## belongs to the scope that got it. JSON form: `{"boink_handle":N}`.
	Handle(t) := { boink_handle : U64 }.{
		is_eq : _
		encoder_for : _
		parser_for : _
	}

	## Free a handle now: the JS `free` function of `fx.own` runs. A later use gives `Gone`.
	free! : Io(s), Js.Handle(t) => {}
	free! = |io, handle| {
		_ = io.op!(231, handle.boink_handle, "", [])
		{}
	}

	## Declare an endpoint. `name` is a literal "Module.export": `Pdf.js` beside this Roc file
	## exports `text`. boink checks it.
	call : Str -> Js.Call(i, a, e)
		where [
			i.Json.Encodable(x),
			i.Json.Parseable([InvalidJson(Str)]),
			a.Json.Encodable(y),
			a.Json.Parseable([InvalidJson(Str)]),
			e.Json.Encodable(z),
			e.Json.Parseable([InvalidJson(Str)]),
		]
	call = |name| Js.Call.{ name, input: Codec.json({}), answer: Codec.json({}), error: Codec.json({}) }

	## Declare a stream endpoint, as `call`.
	events : Str -> Js.Events(i, v, e)
		where [
			i.Json.Encodable(x),
			i.Json.Parseable([InvalidJson(Str)]),
			v.Json.Encodable(y),
			v.Json.Parseable([InvalidJson(Str)]),
			e.Json.Encodable(z),
			e.Json.Parseable([InvalidJson(Str)]),
		]
	events = |name| Js.Events.{ name, input: Codec.json({}), value: Codec.json({}), error: Codec.json({}) }

	## An English line for a banner or a log.
	message : Js.Error(e) -> Str
	message = |problem|
		match problem {
			Canceled => "Canceled."
			Failed(e) => "Failed: ${Str.inspect(e)}."
			JsErr(Thrown(why)) => "The JavaScript threw: ${why}"
			JsErr(Undecodable(why)) => "The answer does not fit its type: ${why}"
			JsErr(Unencodable(why)) => "A value has no JSON form: ${why}"
			JsErr(Gone(what)) => "The object was freed: ${what}"
			JsErr(Missing(name)) => "There is no JavaScript for ${name}. Build the app again."
			JsErr(NotHere(why)) => "JavaScript does not run here: ${why}"
		}

	## What a faked endpoint answers.
	FakeAnswer : [Reply(Str -> Io.Answer), Stream(Io.Answer)]

	## One faked endpoint (`Js.Call.fake`, `Js.Events.fake`).
	Fake : { name : Str, answer : Js.FakeAnswer }

	## For tests: an `Io` whose JS effect kinds (230 to 234) answer from `fakes`; the other kinds
	## go to `io`. An endpoint with no fake is `Missing`. The first fake of a name wins.
	faked : Io(s), List(Js.Fake) -> Io(s)
	faked = |io, fakes|
		io.intercept(
			|kind, num, wire|
				if kind >= 230 and kind <= 234 {
					Ok(fake_op(fakes, kind, num, wire))
				} else {
					Err(Pass)
				},
		)

	## The same for an `Await` (`TestHost.settle!`, `TestHost.run_task!`).
	faked_await : Await, List(Js.Fake) -> Await
	faked_await = |aw, fakes|
		Await.new(
			|kind, num, a, b, bytes|
				# `Io.of_task` waits for kind 100 + k.
				if kind >= 330 and kind <= 334 {
					reply = fake_op(fakes, kind - 100, num, a)
					Await.packed(reply.status, reply.body, reply.text, reply.num)
				} else {
					aw.op!(kind, num, a, b, bytes)
				},
		)
}

expect Js.attribute(Js.text("a\"b")) == Value("a\"b")
expect Js.attribute(Js.json("a\"b\n")) == Value("a\"b\n")
expect Js.attribute(Js.json(-3.I64)) == Value("-3") and Js.attribute((2.5.Dec).to_str()) == Value("2.5")
expect Js.attribute(Js.flag(Bool.True)) == Present and Js.attribute(Js.json(Bool.False)) == Absent
expect Js.attribute(Js.json([1.U8])) == Absent and Js.attribute(Js.json({ a: 1.U8 })) == Absent and Js.attribute("") == Absent
expect Js.json(F64.from_str("NaN") ?? 0) == ""
expect Js.read_number("3.5") == Ok(3.5.F64)
expect Js.read_number("\"12\"") == Ok(12.U8)
expect {
	n : Try(U8, [InvalidJson(Str)])
	n = Js.read_number("\"\"")
	n.is_err()
}
expect {
	n : Try(U8, [InvalidJson(Str)])
	n = Js.read_number("300")
	n.is_err()
}
expect Js.read("[{\"name\":\"a\",\"extra\":1}]") == Ok([{ name: "a" }])
expect Js.sent("zoom 2\npicked {\"Point\":3}", "picked") == Ok(Point(3.U64))
expect Js.sent("zoom 2\npicked 3", "zoom") == Ok(2.U8)
expect {
	n : Try(U8, [InvalidJson(Str), NotSent])
	n = Js.sent("zoom 2.5", "zoom")
	n != Err(NotSent) and n.is_err()
}
expect {
	n : Try(U8, [InvalidJson(Str), NotSent])
	n = Js.sent("zoomed 2", "zoom")
	n == Err(NotSent)
}

# The mark in the text of a call: `boink build` (zig/boink/src/site.zig) puts effects.js in a
# web site only when the wasm holds it. Longer than 11 bytes, so that it is not a small string.
mark : Str
mark = "boink:core.Js"

# The text of kinds 230 and 232: the mark, the endpoint, a line break and the input as JSON.
wire_text : Str, Codec(i), i -> Try(Str, [JsErr(Js.Problem)])
wire_text = |name, codec, input|
	match codec.encode(input) {
		Ok(json) => Ok("${mark}\t${name}\n${Str.from_utf8_lossy(json)}")
		Err(Unencodable(why)) => Err(JsErr(Unencodable("${name}: ${why}")))
	}

# The value of the JSON of an answer; a JS function that returns nothing answers `{}`.
decode_answer : Str, Codec(a), Str -> Try(a, [JsErr(Js.Problem)])
decode_answer = |name, codec, json|
	match codec.decode((if (json == "") "{}" else json).to_utf8()) {
		Ok(v) => Ok(v)
		Err(Invalid(why)) => Err(JsErr(Undecodable("${name}: ${why}")))
	}

# The error of an answer that is not a success (kinds 230, 232 and 233).
failure : Str, Codec(e), Io.Answer -> Js.Error(e)
failure = |name, codec, reply|
	match reply.status {
		2 => Canceled
		4 => JsErr(Gone("${name}: ${reply.text}"))
		5 => JsErr(Missing(name))
		6 =>
			match codec.decode(reply.text.to_utf8()) {
				Ok(e) => Failed(e)
				Err(Invalid(why)) => JsErr(Undecodable("${name}: the failure: ${why}"))
			}
		7 => JsErr(Thrown(reply.text))
		9 => JsErr(Unencodable("${name}: ${reply.text}"))
		_ => JsErr(NotHere(reply.text))
	}

text_answer : U16, Str -> Io.Answer
text_answer = |status, text| { status, num: 0, text, body: [] }

# An answer of a fake that carries `value` as JSON.
encoded_answer : U16, Codec(a), a -> Io.Answer
encoded_answer = |status, codec, value|
	match codec.encode(value) {
		Ok(json) => text_answer(status, Str.from_utf8_lossy(json))
		Err(Unencodable(why)) => text_answer(9, why)
	}

# The fake host of kinds 230 to 234. The id of a stream is the place of its fake in the list.
fake_op : List(Js.Fake), U32, U64, Str -> Io.Answer
fake_op = |fakes, kind, num, text| {
	if kind == 231 or kind == 234 {
		text_answer(200, "")
	} else if kind == 233 {
		match fakes.get(num) {
			Ok({ answer: Stream(last), name: _ }) => last
			_ => text_answer(4, "listener ${num.to_str()}")
		}
	} else {
		(name, json) = match text.drop_prefix("${mark}\t").split_on("\n") {
			[n, .. as rest] => (n, Str.join_with(rest, "\n"))
			[] => ("", "")
		}
		var $i = 0
		while $i < fakes.len() {
			match fakes.get($i) {
				Ok(f) if f.name == name =>
					match f.answer {
						Reply(reply) if kind == 230 => return reply(json)
						Stream(_) if kind == 232 => return { status: 200, num: $i, text: "", body: [] }
						_ => {}
					}
				_ => {}
			}
			$i = $i + 1
		}
		text_answer(5, name)
	}
}
