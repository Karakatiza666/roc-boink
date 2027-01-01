## Checks of the JS effects of core (`Js`, kinds 230 to 239, `Io.restrict`). The pure ones are
## expects (`roc test`). The calls are effects, which an expect cannot run: `main!` runs them on
## an `Io` whose host is a function (`roc tests/unit/JsEffectTests.roc`), and exits 1 with the
## names of the checks that fail. A call that has no answer (`free!`, `stop!`) is recorded in a
## file in the current directory.
app [main!] {
	core: "../../packages/core/main.roc",
	pf: platform "https://github.com/niclas-ahden/basic-cli/releases/download/0.33.0/Fq5bDZLSFweKhmVmrg3pQQykCJmvqZsmijkN9fLwARv2.tar.zst",
}

import pf.Path
import pf.Stdout
import core.Await
import core.Ctx
import core.Io
import core.Js
import core.TestHost
import core.View

Map : [Map]

text : Js.Call({ file : U32 }, { pages : U32 }, [Encrypted, NotPdf(Str)])
text = Js.call("Pdf.text")

# An input that can have no JSON form.
ratio : Js.Call({ n : F64 }, {}, [Never])
ratio = Js.call("Calc.ratio")

fly : Js.Call({ map : Js.Handle(Map), pins : List(Js.Handle(Map)) }, Js.Handle(Map), [Never])
fly = Js.call("Maps.fly")

moves : Js.Events({ n : F64 }, { zoom : F64 }, [Lost])
moves = Js.events("Maps.moves")

main! = |_args| {
	results = [
		("wire_text", wire_text!({})),
		("statuses", statuses!({})),
		("answers", answers!({})),
		("undecodable", undecodable!({})),
		("unencodable_input", unencodable_input!({})),
		("handles", handles!({})),
		("free_and_stop", free_and_stop!({})),
		("listen", listen!({})),
		("next", next!({})),
		("restrict", restrict!({})),
		("task_writes", task_writes!({})),
		("fire", fire!({})),
		("faked_calls", faked_calls!({})),
		("faked_streams", faked_streams!({})),
		("faked_other_kinds", faked_other_kinds!({})),
		("faked_child_task", faked_child_task!({})),
		("faked_await", faked_await!({})),
	]
	_ = Path.delete!(record_path)
	failed = results.keep_if(|(_, passed)| !passed).map(|(name, _)| name)
	if failed.is_empty() {
		Stdout.line!("${results.len().to_str()} checks passed")?
		Ok({})
	} else {
		Stdout.line!("failed: ${Str.join_with(failed, ", ")}")?
		Err(Exit(1))
	}
}

# ------------------------------------------------------------ hosts

# An `Io` whose host operations are `call`. It has no model and starts no tasks.
host : (U32, U64, Str -> Io.Answer) -> Io({})
host = |call|
	Io.new({
		call!: |kind, num, wire, _| call(kind, num, wire),
		write!: |_, _| {},
		model!: |{}| ({}, []),
		start!: |_, _| {},
	})

answering : U16, Str -> Io({})
answering = |status, reply| host(|_, _, _| { status, num: 0, text: reply, body: [] })

# A host that answers every operation by throwing what it got: the kind, the number and the text.
echo : {} -> Io({})
echo = |{}| host(|kind, num, wire| { status: 7, num: 0, text: "${kind.to_str()}|${num.to_str()}|${wire}", body: [] })

# A stream of id 4: kind 232 succeeds, the others answer `status` and `reply`.
stream : U16, Str -> Io({})
stream = |status, reply|
	host(
		|kind, _, _|
			if kind == 232 {
				{ status: 200, num: 4, text: "", body: [] }
			} else {
				{ status, num: 0, text: reply, body: [] }
			},
	)

record_path : Path
record_path = Path.utf8("js-effect-record.tmp")

record! : Str => {}
record! = |line| {
	before = Path.read_utf8!(record_path) ?? ""
	_ = Path.write_utf8!(record_path, "${before}${line}\n")
	{}
}

# What was recorded since the last call.
recorded! : {} => Str
recorded! = |{}| {
	lines = Path.read_utf8!(record_path) ?? ""
	_ = Path.delete!(record_path)
	lines
}

# A host that records each operation and succeeds.
recording : {} -> Io({})
recording = |{}|
	Io.new({
		call!: |kind, num, wire, _| {
			record!("${kind.to_str()} ${num.to_str()} ${wire}")
			{ status: 200, num: 4, text: "", body: [] }
		},
		write!: |_, _| {},
		model!: |{}| ({}, []),
		start!: |_, _| {},
	})

# ------------------------------------------------------------ calls
wire_text! : {} => Bool
wire_text! = |{}| {
	text.ask!(echo({}), { file: 3 }) == Err(JsErr(Thrown("230|0|boink:core.Js\tPdf.text\n{\"file\":3}")))
}

# Each status of kind 230 but 200 and a bad failure.
statuses! : {} => Bool
statuses! = |{}| {
	ask! = |status, reply| text.ask!(answering(status, reply), { file: 1 })
	ask!(2, "") == Err(Canceled)
		and ask!(3, "denied: 230") == Err(JsErr(NotHere("denied: 230")))
		and ask!(4, "handle 4") == Err(JsErr(Gone("Pdf.text: handle 4")))
		and ask!(5, "Pdf") == Err(JsErr(Missing("Pdf.text")))
		and ask!(6, "\"Encrypted\"") == Err(Failed(Encrypted))
		and ask!(6, "{\"NotPdf\":\"no header\"}") == Err(Failed(NotPdf("no header")))
		and ask!(7, "boom") == Err(JsErr(Thrown("boom")))
		and ask!(9, "a BigInt") == Err(JsErr(Unencodable("Pdf.text: a BigInt")))
		and ask!(8, "unknown") == Err(JsErr(NotHere("unknown")))
}

# An answer, extra fields, and `{}` from `{}` and from nothing.
answers! : {} => Bool
answers! = |{}| {
	empty! = |reply| ratio.ask!(answering(200, reply), { n: 1 })
	text.ask!(answering(200, "{\"pages\":2,\"extra\":true}"), { file: 1 }) == Ok({ pages: 2 }) and empty!("") == Ok({}) and empty!("{}") == Ok({})
}

undecodable! : {} => Bool
undecodable! = |{}| {
	names = |result, prefix|
		match result {
			Err(JsErr(Undecodable(why))) => why.starts_with(prefix) and why.count_utf8_bytes() > prefix.count_utf8_bytes()
			_ => Bool.False
		}
	ask! = |status, reply| text.ask!(answering(status, reply), { file: 1 })
	names(ask!(200, "{\"pages\":\"two\"}"), "Pdf.text: ") and names(ask!(200, "null"), "Pdf.text: ") and names(ask!(200, ""), "Pdf.text: ") and names(ask!(6, "\"Other\""), "Pdf.text: the failure: ")
}

# No host call: a host would answer `Thrown`.
unencodable_input! : {} => Bool
unencodable_input! = |{}| {
	nan = 0.0 / 0.0
	refused = |result|
		match result {
			Err(JsErr(Unencodable(why))) => why.starts_with("Calc.ratio: ")
			_ => Bool.False
		}
	refused(ratio.ask!(echo({}), { n: nan })) and match moves.listen!(echo({}), { n: nan }) {
		Err(JsErr(Unencodable(_))) => Bool.True
		_ => Bool.False
	}
}

# A handle goes in as `{"boink_handle":N}`, in a list too, and comes back as itself.
handles! : {} => Bool
handles! = |{}| {
	map : Js.Handle(Map)
	map = { boink_handle: 7 }
	sent = fly.ask!(echo({}), { map, pins: [map] })
	got = fly.ask!(answering(200, "{\"boink_handle\":7}"), { map, pins: [] })
	sent == Err(JsErr(Thrown("230|0|boink:core.Js\tMaps.fly\n{\"map\":{\"boink_handle\":7},\"pins\":[{\"boink_handle\":7}]}"))) and got == Ok(map)
}

free_and_stop! : {} => Bool
free_and_stop! = |{}| {
	_ = recorded!({})
	map : Js.Handle(Map)
	map = { boink_handle: 7 }
	Js.free!(recording({}), map)
	freed = recorded!({}) == "231 7 \n"
	stopped = match moves.listen!(recording({}), { n: 1 }) {
		Ok(listener) => {
			listener.stop!()
			recorded!({}) == "232 0 boink:core.Js\tMaps.moves\n{\"n\":1}\n234 4 \n"
		}
		Err(_) => Bool.False
	}
	freed and stopped
}

# ------------------------------------------------------------ streams
listen! : {} => Bool
listen! = |{}| {
	listen_error! = |status, reply|
		match moves.listen!(answering(status, reply), { n: 1 }) {
			Ok(_) => Err(Started)
			Err(e) => Ok(e)
		}
	listen_error!(2, "") == Ok(Canceled) and listen_error!(6, "\"Lost\"") == Ok(Failed(Lost)) and listen_error!(7, "x") == Ok(JsErr(Thrown("x"))) and listen_error!(5, "") == Ok(JsErr(Missing("Maps.moves")))
}

next! : {} => Bool
next! = |{}| {
	read! = |status, reply|
		match moves.listen!(stream(status, reply), { n: 1 }) {
			Ok(listener) => listener.next!()
			Err(_) => Err(Ended)
		}
	bad = match read!(200, "{}") {
		Err(JsErr(Undecodable(why))) => why.starts_with("Maps.moves: ")
		_ => Bool.False
	}
	bad
		and read!(200, "{\"zoom\":12}") == Ok({ zoom: 12 })
		and read!(8, "") == Err(Ended)
		and read!(2, "") == Err(Canceled)
		and read!(6, "\"Lost\"") == Err(Failed(Lost))
		and read!(7, "x") == Err(JsErr(Thrown("x")))
		and read!(9, "a cycle") == Err(JsErr(Unencodable("Maps.moves: a cycle")))
		and read!(4, "listener 4") == Err(JsErr(Gone("Maps.moves: listener 4")))
}

# ------------------------------------------------------------ restrict
# 230 to 239 need all six groups.
restrict! : {} => Bool
restrict! = |{}| {
	all = { net: Bool.True, stdio: Bool.True, files: Bool.True, storage: Bool.True, processes: Bool.True, desktop: Bool.True }
	narrowed = [
		{ ..all, net: Bool.False },
		{ ..all, stdio: Bool.False },
		{ ..all, files: Bool.False },
		{ ..all, storage: Bool.False },
		{ ..all, processes: Bool.False },
		{ ..all, desktop: Bool.False },
	]
	status! = |allow, kind| answering(200, "").restrict(allow).op!(kind, 0, "", []).status
	var $ok = status!(all, 230) == 200 and status!(all, 239) == 200
	for allow in narrowed {
		$ok = $ok and status!(allow, 230) == 3 and status!(allow, 234) == 3 and status!(allow, 239) == 3 and status!(allow, 229) == 200 and status!(allow, 240) == 200
	}
	$ok and text.ask!(echo({}).restrict({ ..all, net: Bool.False }), { file: 1 }) == Err(JsErr(NotHere("denied: 230")))
}

# ------------------------------------------------------------ tasks and handlers
# A host of a task over a `Str` model that records each write.
writing : U16, Str -> Io(Str)
writing = |status, reply|
	Io.new({
		call!: |_, _, _, _| { status, num: 0, text: reply, body: [] },
		write!: |_, f| record!(f("", [])),
		model!: |{}| ("", []),
		start!: |_, _| {},
	})

task_writes! : {} => Bool
task_writes! = |{}| {
	_ = recorded!({})
	task = text.task(
		{ file: 1 },
		|r| |_| match r {
			Ok(t) => "pages ${t.pages.to_str()}"
			Err(Failed(e)) => "failed ${Str.inspect(e)}"
			Err(JsErr(p)) => "js ${Str.inspect(p)}"
		},
	)
	run! = |status, reply| {
		result = task(writing(status, reply))
		(result, recorded!({}))
	}
	run!(200, "{\"pages\":2}") == (Ok({}), "pages 2\n")
		and run!(6, "\"Encrypted\"") == (Ok({}), "failed Encrypted\n")
		and run!(7, "boom") == (Ok({}), "js Thrown(\"boom\")\n")
		and run!(2, "") == (Err(Canceled), "")
}

# A handler's Ctx that runs a task at once on `aw`.
ctx : Await -> Ctx({})
ctx = |aw| {
	send!: |q|
		match q {
			Task(task!) => {
				_ = task!(aw)
				{}
			}
			Reply(_, _) => {}
		},
	say!: |_, _, _| {},
	access!: |_, _| ({}, []),
}

# Records the standard error of a task (kind 100 + 11); the JS effects answer from `fakes`.
errors_to_record : List(Js.Fake) -> Await
errors_to_record = |fakes|
	Js.faked_await(
		Await.new(
			|kind, _, a, _, _| {
				if kind == 111 {
					record!(a)
				}
				{ status: 200, body: [] }
			},
		),
		fakes,
	)

# A success says nothing; a failure goes to standard error with the endpoint.
fire! : {} => Bool
fire! = |{}| {
	_ = recorded!({})
	text.fire!(ctx(errors_to_record([text.fake(Ok({ pages: 1 }))])), { file: 1 })
	quiet = recorded!({}) == ""
	text.fire!(ctx(errors_to_record([text.fake(Err(Encrypted))])), { file: 1 })
	failed = recorded!({}) == "boink: Pdf.text: Failed: Encrypted.\n"
	text.fire!(ctx(errors_to_record([])), { file: 1 })
	missing = recorded!({}) == "boink: Pdf.text: There is no JavaScript for Pdf.text. Build the app again.\n"
	quiet and failed and missing
}

# ------------------------------------------------------------ fakes
faked_calls! : {} => Bool
faked_calls! = |{}| {
	io = |fakes| Js.faked(echo({}), fakes)
	ask! = |fakes| text.ask!(io(fakes), { file: 5 })
	doubled = text.fake_with(|input| Ok({ pages: input.file * 2 }))
	ask!([text.fake(Ok({ pages: 1 }))]) == Ok({ pages: 1 })
		and ask!([text.fake(Err(NotPdf("x")))]) == Err(Failed(NotPdf("x")))
		and ask!([doubled]) == Ok({ pages: 10 })
		and ask!([text.fake_throw("crash")]) == Err(JsErr(Thrown("crash")))
		and ask!([]) == Err(JsErr(Missing("Pdf.text")))
		and ask!([ratio.fake(Ok({})), doubled, text.fake(Ok({ pages: 1 }))]) == Ok({ pages: 10 })
}

faked_streams! : {} => Bool
faked_streams! = |{}| {
	read! = |fakes|
		match moves.listen!(Js.faked(echo({}), fakes), { n: 1 }) {
			Ok(listener) => {
				listener.stop!()
				Ok(listener.next!())
			}
			Err(e) => Err(e)
		}
	read!([text.fake(Ok({ pages: 1 })), moves.fake(Ended)]) == Ok(Err(Ended))
		and read!([moves.fake(Failed(Lost))]) == Ok(Err(Failed(Lost)))
		and read!([]) == Err(JsErr(Missing("Maps.moves")))
}

# Kinds outside 230 to 234 go to the wrapped `Io`; 231 does not.
faked_other_kinds! : {} => Bool
faked_other_kinds! = |{}| {
	io = Js.faked(echo({}), [])
	io.op!(229, 1, "a", []).text == "229|1|a" and io.op!(235, 2, "b", []).text == "235|2|b" and io.op!(231, 7, "", []).status == 200
}

# A task that a faked `Io` starts has the fakes too.
faked_child_task! : {} => Bool
faked_child_task! = |{}| {
	_ = recorded!({})
	parent : Io({})
	parent = Io.new({
		call!: |_, _, _, _| { status: 3, num: 0, text: "no host", body: [] },
		write!: |_, _| {},
		model!: |{}| ({}, []),
		start!: |_, child!| child!(echo({})),
	})
	Js.faked(parent, [text.fake(Ok({ pages: 8 }))]).run!(
		|io| {
			record!(Str.inspect(text.ask!(io, { file: 1 })))
			Ok({})
		},
	)
	recorded!({}) == "Ok({ pages: 8 })\n"
}

# A task on `faked_await` in the test host: a call and a stream, whose id (the number of the
# answer) is not 0.
faked_await! : {} => Bool
faked_await! = |{}| {
	view : View(Str)
	view = View.el("p", [], [View.text_of(|m| m)])
	task! : Await => (Str -> Str)
	task! = |aw| {
		io : Io({})
		io = Io.of_task(aw, |_, _| ({}, []), |_, _| {})
		pages = match text.ask!(io, { file: 1 }) {
			Ok(t) => t.pages.to_str()
			Err(e) => Js.message(e)
		}
		end = match moves.listen!(io, { n: 1 }) {
			Ok(listener) => Str.inspect(listener.next!())
			Err(e) => Js.message(e)
		}
		|_| "${pages} ${end}"
	}
	fakes = [text.fake(Ok({ pages: 6 })), moves.fake(Failed(Lost))]
	h = TestHost.run_task!(TestHost.start(view, ""), task!, Js.faked_await(Await.scripted([]), fakes))
	h.model() == "6 Err(Failed(Lost))"
}

# ------------------------------------------------------------ pure
expect moves.sub_arg({ n: 2 }) == "boink:core.Js\tMaps.moves\n{\"n\":2.0}" or moves.sub_arg({ n: 2 }) == "boink:core.Js\tMaps.moves\n{\"n\":2}"

expect moves.sub_arg({ n: 0.0 / 0.0 }) == "boink:core.Js\tMaps.moves\n"

expect moves.read_event("v\t{\"zoom\":3}") == Value({ zoom: 3 })

expect moves.read_event("e\t") == Stopped(Ok({}))

expect moves.read_event("f\t\"Lost\"") == Stopped(Err(Failed(Lost)))

# A message can hold a tab.
expect moves.read_event("t\ta\tb") == Stopped(Err(JsErr(Thrown("a\tb"))))

expect {
	undecodable = |event, prefix|
		match moves.read_event(event) {
			Stopped(Err(JsErr(Undecodable(why)))) => why.starts_with(prefix)
			_ => Bool.False
		}
	undecodable("v\t{}", "Maps.moves: ") and undecodable("f\t\"Other\"", "Maps.moves: the failure: ") and undecodable("x", "Maps.moves: the event ") and undecodable("", "Maps.moves: the event ")
}

expect {
	lines = [
		Js.message(Canceled),
		Js.message(Failed(Lost)),
		Js.message(JsErr(Thrown("a"))),
		Js.message(JsErr(Undecodable("b"))),
		Js.message(JsErr(Unencodable("c"))),
		Js.message(JsErr(Gone("d"))),
		Js.message(JsErr(Missing("e"))),
		Js.message(JsErr(NotHere("f"))),
	]
	lines == [
		"Canceled.",
		"Failed: Lost.",
		"The JavaScript threw: a",
		"The answer does not fit its type: b",
		"A value has no JSON form: c",
		"The object was freed: d",
		"There is no JavaScript for e. Build the app again.",
		"JavaScript does not run here: f",
	]
}
