import Http
import Io
import Writer

## `Form`: a form, the data object its fields bind to
## (`draft`) and what the form knows about it. The draft's type checks itself with
## a method `check : i -> Form.Report(o, c)`; `o` is what a submit sends. Client
## issues are derived on every read; only what an effect found is kept (`found`).
Form(i, c) := {
	draft : i,
	initial : i,
	touched : List(Str),
	found : List({ path : Str, code : c }),
	checking : List(Str),
	since : List(Str),
	submits : U64,
	focus : U64,
	state : [Editing, Sending, Sent, Failed(Http.Problem)],
}.{

	## One issue: the field's path (`email`, `address.city`, `rows.k7.label`) and why.
	Issue(c) : { path : Str, code : c }

	## What a field's rules say to the platform (native attributes, the server's index
	## paths): `index` is the path by list index (`rows.1.label`) when `path` uses row keys.
	Hint : { path : Str, index : Str, required : Bool, min_len : U64, max_len : U64, min : Str, max : Str, step : Str }

	## What `check` gives: the output or every issue, and the hints of every field.
	Report(o, c) : { output : Try(o, List(Form.Issue(c))), hints : List(Form.Hint) }

	## An effectful check of the field `path`, `wait` ms after its last edit.
	Later(i, c) : { path : Str, wait : U64, run! : i, Io({}) => Try({}, c) }

	## What a submit does with a checked value, and the effectful checks.
	Spec(i, o, c) : { send! : o, Io({}) => Try({}, Http.Error), later : List(Form.Later(i, c)) }

	## The codec of a kept model (dev mode, `Ctx.Keep`). A form that is read back has no task: it
	## is not sending and checks nothing, and `focus` 0 moves no focus.
	encoder_for : _
	parser_for = |format| {
		parse = Saved.parser_for(format)
		|input| parse(input).map_ok(|r| { value: read_back(r.value), rest: r.rest })
	}

	new : i -> Form(i, c)
	new = |d| { draft: d, initial: d, touched: [], found: [], checking: [], since: [], submits: 0, focus: 0, state: Editing }

	# ------------------------------------------------------------ events (handlers)

	## The field or group at `path` was visited (`""`: the whole form): its issues show.
	touch : Form(i, c), Str -> Form(i, c)
	touch = |f, path| if (f.touched.contains(path)) f else { ..f, touched: f.touched.append(path) }

	## The field at `path` changed: what an effect found there is gone, and a 422 that
	## answers a send in flight does not come back to it.
	edit : Form(i, c), Str -> Form(i, c)
	edit = |f, path| {
		since = if (f.state == Sending and !f.since.contains(path)) f.since.append(path) else f.since
		{ ..f, found: f.found.drop_if(|x| covers(path, x.path)), since }
	}

	# ------------------------------------------------------------ reads (holes)

	## The issues that show under `prefix` (`""` all, `"email"`, `"address"`), in order:
	## those of a visited field or group.
	issues : Form(i, c), Str -> List(Form.Issue(c)) where [i.check : i -> Form.Report(_o, c)]
	issues = |f, prefix| {
		own = match f.draft.check().output {
			Ok(_) => []
			Err(is) => is
		}
		own.concat(f.found).keep_if(|x| covers(prefix, x.path) and f.touched.any(|t| covers(t, x.path)))
	}

	## The hint of the field at `path` (native attributes).
	## It runs `check()` on each call: one check per attribute (0.0.5 follow-up: once per draft change).
	hint : Form(i, c), Str -> Try(Form.Hint, [None]) where [i.check : i -> Form.Report(_o, c)]
	hint = |f, path| f.draft.check().hints.find_first(|h| h.path == path).map_err(|_| None)

	# ------------------------------------------------------------ steps (pure)

	begin : Form(i, c) -> Try(Form(i, c), [Busy])
	begin = |f| if (f.state == Sending) Err(Busy) else Ok({ ..f.touch(""), submits: f.submits + 1, since: [], state: Sending })

	refused : Form(i, c) -> Form(i, c)
	refused = |f| { ..f, state: Editing, focus: f.focus + 1 }

	## The outcome of a send of `d` (whose hints map the server's index paths).
	sent : Form(i, [Server(Str), ..c]), i, List(Form.Hint), Try({}, Http.Error) -> Form(i, [Server(Str), ..c])
	sent = |f, d, hints, r|
		match r {
			Ok({}) => { ..f, initial: d, found: [], state: Sent }
			Err(HttpErr(Status(res))) if res.status == 422 and !server_issues(res).is_empty() => {
				keyed = server_issues(res).map(
					|x| {
						path = (hints.find_first(|h| h.index == x.path)).map_ok(|h| h.path) ?? x.path
						{ path, code: Server(x.text) }
					},
				)
				fresh = keyed.drop_if(|x| f.since.any(|p| covers(p, x.path)))
				{ ..f, found: f.found.concat(fresh), state: Editing, focus: f.focus + 1 }
			}
			Err(HttpErr(p)) => { ..f, state: Failed(p) }
			Err(Canceled) => { ..f, state: Editing }
		}

	# ------------------------------------------------------------ effects (tasks)

	## Check, run the async checks, send, keep the outcome in the form (`state`, `found`).
	submit! : Writer(Form(i, [Server(Str), ..c])), Io({}), Form.Spec(i, o, [Server(Str), ..c]) => Try({}, [Canceled])
		where [i.check : i -> Form.Report(o, [Server(Str), ..c])]
	submit! = |w, io, sp|
		match Form.begin(w.read!(|f| f)) {
			Err(Busy) => Ok({})
			Ok(f1) => {
				w.write!(|_| f1)
				w.defer!(|f| if (f.state == Sending) { ..f, state: Editing } else f)
				d = f1.draft
				report = d.check()
				match report.output {
					Err(_) => {
						w.write!(Form.refused)
						Ok({})
					}
					Ok(out) => {
						var $bad = []
						for l in sp.later {
							match (l.run!)(d, io) {
								Ok({}) => {}
								Err(code) => {
									$bad = $bad.append({ path: l.path, code })
								}
							}
						}
						io.yield!()?
						if $bad.is_empty() {
							r = (sp.send!)(out, io)
							w.write!(|f| Form.sent(f, d, report.hints, r))
							match r {
								Err(Canceled) => Err(Canceled)
								_ => Ok({})
							}
						} else {
							bad = $bad
							# A path found again replaces what it had (a check that ran while typing).
							w.write!(|f| Form.refused({ ..f, found: f.found.drop_if(|x| bad.any(|b| b.path == x.path)).concat(bad) }))
							Ok({})
						}
					}
				}
			}
		}

	## Send the draft as it is, with no check (a "save draft", an autosave).
	save! : Writer(Form(i, [Server(Str), ..c])), Io({}), (i, Io({}) => Try({}, Http.Error)) => Try({}, [Canceled])
	save! = |w, io, send!| {
		f0 = w.read!(|f| f)
		match Form.begin(f0) {
			Err(Busy) => Ok({})
			Ok(f1) => {
				# A save shows nothing new: keep the touched paths of before.
				w.write!(|_| { ..f1, touched: f0.touched })
				w.defer!(|f| if (f.state == Sending) { ..f, state: Editing } else f)
				r = send!(f1.draft, io)
				w.write!(|f| Form.sent(f, f1.draft, [], r))
				match r {
					Err(Canceled) => Err(Canceled)
					_ => Ok({})
				}
			}
		}
	}

	## The async check of `path`: start it with `ctx.at(f).latest!(path, ...)`.
	check_later! : Writer(Form(i, c)), Io({}), Form.Spec(i, o, c), Str => Try({}, [Canceled])
		where [i.check : i -> Form.Report(o, c)]
	check_later! = |w, io, sp, path|
		match sp.later.find_first(|l| l.path == path) {
			Err(_) => Ok({})
			Ok(l) => {
				io.sleep!(l.wait)?
				d = w.read!(|f| f.draft)
				own = match d.check().output {
					Ok(_) => []
					Err(is) => is.keep_if(|x| x.path == path)
				}
				if own.is_empty() {
					w.write!(|f| { ..f, checking: f.checking.append(path) })
					w.defer!(|f| { ..f, checking: f.checking.drop_if(|p| p == path) })
					r = (l.run!)(d, io)
					io.yield!()?
					w.write!(
						|f| {
							rest = f.found.drop_if(|x| x.path == path)
							match r {
								Ok({}) => { ..f, found: rest }
								Err(code) => { ..f.touch(path), found: rest.append({ path, code }) }
							}
						},
					)
				}
				Ok({})
			}
		}
}

# The fields of a saved `Form`, which its `parser_for` reads.
Saved(i, c) := {
	draft : i,
	initial : i,
	touched : List(Str),
	found : List({ path : Str, code : c }),
	checking : List(Str),
	since : List(Str),
	submits : U64,
	focus : U64,
	state : [Editing, Sending, Sent, Failed(Http.Problem)],
}.{
	parser_for : _
}

read_back : Saved(i, c) -> Form(i, c)
read_back = |f| {
	state = match f.state {
		Sending => Editing
		other => other
	}
	Form.{ draft: f.draft, initial: f.initial, touched: f.touched, found: f.found, checking: [], since: [], submits: f.submits, focus: 0, state }
}

# `prefix` covers `path`: the whole form, the path itself, or a group above it.
covers : Str, Str -> Bool
covers = |prefix, path| prefix == "" or path == prefix or path.starts_with("${prefix}.")

## The field errors of a 422 body: `{"errors":[{"path":"email","message":"..."}]}`, or
## RFC 9457 style `{"errors":[{"pointer":"#/email","detail":"..."}]}`.
server_issues : Http.Response -> List({ path : Str, text : Str })
server_issues = |res| {
	Body : { errors : List({ path ?: Str, pointer ?: Str, message ?: Str, detail ?: Str }) }
	body : Try(Body, _)
	body = Json.parse(Str.from_utf8_lossy(res.body))
	match body {
		Ok(b) => b.errors.map(|e| { path: e.?path ?? pointer_path(e.?pointer ?? ""), text: e.?message ?? (e.?detail ?? "") })
		Err(_) => []
	}
}

pointer_path : Str -> Str
pointer_path = |p| {
	rest = p.drop_prefix("#").drop_prefix("/")
	Str.join_with(rest.split_on("/").map(|s| s.replace_each("~1", "/").replace_each("~0", "~")), ".")
}

expect pointer_path("#/items/0/name") == "items.0.name"
expect covers("address", "address.city") and !covers("address", "addressee") and covers("", "x")

Probe := { name : Str, rows : List({ id : Str, label : Str }) }.{
	encoder_for : _
	parser_for : _

	check : Probe -> Form.Report({ name : Str }, [Required, Server(Str)])
	check = |p| {
		row_issues = p.rows.keep_if(|r| r.label.is_empty()).map(|r| { path: "rows.${r.id}.label", code: Required })
		name_issues = if (p.name.is_empty()) [{ path: "name", code: Required }] else []
		hints = p.rows.map_with_index(|r, n| { path: "rows.${r.id}.label", index: "rows.${n.to_str()}.label", required: Bool.True, min_len: 0, max_len: 0, min: "", max: "", step: "" })
		all = name_issues.concat(row_issues)
		{ output: if (all.is_empty()) Ok({ name: p.name }) else Err(all), hints }
	}
	is_eq : _
}

expect {
	f0 : Form(Probe, [Required, Server(Str)])
	f0 = Form.new({ name: "", rows: [{ id: "k7", label: "" }] })
	hidden = f0.issues("").is_empty()
	f1 = f0.touch("rows")
	only_rows = f1.issues("").map(|x| x.path) == ["rows.k7.label"]
	all = (Form.begin(f1) ?? f1).issues("").len() == 2
	hidden and only_rows and all
}

expect {
	f0 : Form(Probe, [Required, Server(Str)])
	f0 = Form.new({ name: "ann", rows: [{ id: "a", label: "x" }, { id: "k7", label: "y" }] })
	f1 = Form.begin(f0) ?? f0
	again = Form.begin(f1).is_err()
	f2 = f1.edit("name")
	res = { status: 422, url: "", headers: [], body: "{\"errors\":[{\"path\":\"name\",\"message\":\"taken\"},{\"pointer\":\"#/rows/1/label\",\"detail\":\"bad\"}]}".to_utf8() }
	f3 = Form.sent(f2, f1.draft, f1.draft.check().hints, Err(HttpErr(Status(res))))
	# `name` was edited while the send was in flight: its 422 issue is dropped.
	again and f3.issues("").map(|x| x.path) == ["rows.k7.label"] and f3.state == Editing and f3.focus == 1
}

# A form read back from a kept model: nothing is under way.
expect {
	f0 : Form(Probe, [Required, Server(Str)])
	f0 = Form.new({ name: "", rows: [{ id: "k7", label: "" }] })
	sending = { ..Form.begin(f0.touch("name")) ?? f0, checking: ["name"], since: ["name"], focus: 2, found: [{ path: "name", code: Server("taken") }] }
	kept : Try(Form(Probe, [Required, Server(Str)]), _)
	kept = Json.parse(Json.to_str(sending))
	match kept {
		Ok(f) => f.state == Editing and f.checking.is_empty() and f.since.is_empty() and f.focus == 0 and f.submits == 1 and f.touched == ["name", ""] and f.draft == f0.draft and f.found.len() == 1
		Err(_) => Bool.False
	}
}
