import core.TestHost
import core.View
import core.Attr
import core.Ctx
import core.Out
import core.Await
import Scm
import Step
import Emit
import Dom
import React

## The native runner (docs/BOINK_SPECS.md 5): runs a spec's steps for the
## `native` host on `TestHost`, with no browser, and gives one verdict line
## per step (docs/BOINK_SPECS.md 3.4). Every runner prints the same lines for
## a passing spec:
##
## ```
## test "NAME"
## ok 1 click role button "+"
## fail 2 expect-text css "div" "+2-" # 7:5: got "+1-"
## skip 3 expect-law
## failed at step 2 of 3
## ```
##
## A step line is the step's canonical line (`Emit.step`). A failure ends the
## run: its reason follows ` # ` with the step's line and column in the
## spec, and the steps after it are `skip` lines. The last line is
## `passed N of N` or `failed at step K of N`. A spec that does not parse, or
## that has a core step this runner refuses (`Step.for_host`), gives
## `error LINE:COLUMN: message` in place of the step lines.
## A spec whose setup's `(hosts ...)` does not name `native` gives one line,
## `skip "NAME" only HOST...` (`Emit.skip`), and passes.
##
## The page: `Dom` (roles, accessible names, visibility) over `TestHost.dom`,
## with the state a browser keeps beside the DOM: the value and checked state
## of each field (what the user typed or checked until the app writes a new
## value to the property; an element the app removed keeps its state), the focus,
## the location and its history (the router's port `boink.nav`: the stack of
## `Router`, `navigate`, `back` and `forward` as the host's `push` and `pop` events),
## the document title (`<boink:title>`), virtual time (`advance`, `tick-interval`),
## marked nodes, and staged HTTP stubs.
##
## Events go through `TestHost.dispatch_given`, with the data the web host
## sends (`runtime.js` `onEvent`): the value of a field, "true"/"false" for a
## checkbox, the key name, for a submit the form's first text field. An
## action fires what a browser fires: `click` moves the focus (`blur`, then
## `focus`), toggles a checkbox (then `input` and `change`), and submits the
## form of a submit button; `fill` focuses and fires `input`; leaving a text
## field whose value changed fires `change`; `press` fires `keydown`, its
## default (typing a character, Backspace, Enter submits or clicks, Space
## clicks) and `keyup`, and the document key and window subscriptions.
##
## Two entry points share the steps. `check` is pure, for `roc test`: a step
## that reaches a handler with a Ctx fails with that reason, and the effect
## steps are refused (`Step.refusal`). `run!` runs on the spec platform
## (`platforms/spec`, `zig build spec-native`, docs/BOINK_SPECS.md 16): the
## handlers with a Ctx run with a recording Ctx, and what they send is the
## effect layer: a task's request is answered at once by its stub, timers wait for `advance`, port
## sends go to an outbox, the commands on `boink.nav` move the location and
## are answered with their event, tasks run to their end after the step.
Native := [].{

	## The verdict lines of one run, and whether every step passed.
	Report : { ok : Bool, lines : List(Str) }

	## The cell a platform gives `run!`: the sends not yet taken, and the
	## runner's state while a task runs (a task's writes reach it through the
	## recording Ctx's `access!`). Its slots are hosted memory: a Roc value
	## cannot carry state out of a `Ctx` call, which gives `{}`.
	## Why a run stopped before its end: it waits for a stub's time, or for a value of a JS
	## stream (stream 0: for ever, a held JS call).
	Blocked : [Not, Until(U64), OnStream(U64)]

	Cell(s) : {
		record! : TestHost.Sent(s) => {},
		drain! : {} => List(TestHost.Sent(s)),
		hold! : Native.Held(s) => {},
		release! : {} => Native.Held(s),
	}

	## What the cell holds while a task runs: the host, the task's deferred
	## writes (`Io.defer!`, applied when it ends, last first), the port calls
	## answered so far, and the writer of each write (`access!` mode >> 8,
	## docs/BOINK_TASK_WRITES.md; kept for a check after X2, 16.10 Q4). Also the
	## requests the run sent, its waits so far (`log`, in order: a run that waits
	## for a stub's `:after` is run again from its start with the log), the
	## writes now (`wrote`) and of the runs before (`skip`) that a run again does
	## not make twice, and the time the run waits until (`blocked`).
	Held(s) : { host : TestHost(s), defer : List(Out.Reply(s)), port_calls : U64, writers : List(U64), sent : List(SentReq), log : List(LogEntry), wrote : U64, skip : U64, blocked : Native.Blocked, js : JsHost }

	## Parse `source` (a `.scm` spec) and run it on `view` mounted on `model`.
	check : Str, View(s), s -> Native.Report
	check = |source, view, model|
		match Step.parse(source) {
			Ok(spec) => Native.run(spec, view, model)
			Err(problem) => { ok: Bool.False, lines: ["error ${Scm.describe(problem)}"] }
		}

	## Run a parsed spec on `view` mounted on `model`, with no effect.
	run : Step.Spec, View(s), s -> Native.Report
	run = |spec, view, model| {
		match Emit.skip(spec, Native) {
			Ok(line) => return { ok: Bool.True, lines: [line] }
			Err(Runs) => {}
		}
		head = "test ${Emit.quote(spec.name)}"
		placed = match Step.for_host(spec, Native) {
			Ok(ps) => ps
			Err(problem) => return { ok: Bool.False, lines: [head, "error ${Scm.describe(problem)}"] }
		}
		var $st = with_setup(start(view, model, initial_location(spec)), spec)
		var $out = { lines: [head], failed: 0, n: 0 }
		# The counts before the last action step (`expect-react`'s window; the mount first).
		var $base = React.zero
		for p in placed {
			refusal = if ($out.failed == 0) task_refusal($st, p) else Err(NoTasks)
			if $out.failed == 0 and Step.is_action(p.step) {
				$base = react_counts($st)
			}
			$out = match ($out.failed, p.step) {
				(0, ExpectReact(cp)) => {
					(result, said) = checkpoint($st, $base, cp)
					verdict($out, p, result) |> also(said)
				}
				(0, _) =>
					match step($st, p.step) {
						Ok(next) => {
							$st = next
							verdict($out, p, Ok({}))
						}
						Err(Fail(why)) => verdict($out, p, Err(why))
						Err(Halt(call)) => verdict($out, p, Err("a handler of ${call.event} takes a Ctx; Native.check runs pure handlers only, Native.run! on the spec platform runs them (docs/BOINK_SPECS.md 16)"))
					}
				_ => verdict($out, p, Ok({}))
			}
			if $out.failed != 0 {
				match refusal {
					Ok(line) => return { ok: Bool.False, lines: [head, line] }
					Err(NoTasks) => {}
				}
			}
		}
		report($out, placed.len())
	}

	## Parse `source` and run it on `view` on the spec platform: `init!` gets a
	## recording Ctx, so the sends of `init!` are seen; every step that runs app
	## code runs the handlers with a Ctx (`settle!`), then the tasks they
	## started (`run_tasks!`). `cell` is the platform's (docs/BOINK_SPECS.md 16.4).
	run! : Str, View(s), (Ctx(s) => s), Native.Cell(s) => Native.Report
	run! = |source, view, init!, cell| {
		spec = match Step.parse(source) {
			Ok(sp) => sp
			Err(problem) => return { ok: Bool.False, lines: ["error ${Scm.describe(problem)}"] }
		}
		match Emit.skip(spec, Native) {
			Ok(line) => return { ok: Bool.True, lines: [line] }
			Err(Runs) => {}
		}
		head = "test ${Emit.quote(spec.name)}"
		placed = match Step.for_runner(spec, Native, Native.with_effects) {
			Ok(ps) => ps
			Err(problem) => return { ok: Bool.False, lines: [head, "error ${Scm.describe(problem)}"] }
		}
		_ = (cell.drain!)({})
		model = init!(TestHost.recorder(cell.record!, access_of(cell, TestHost.root), TestHost.root))
		# The answers of JS effects that the calls of `init!` can take.
		leading = Step.leading_js_answers(placed)
		var $staged = leading.len()
		set_up = with_setup(start(view, model, initial_location(spec)), spec)
		mounted = absorb({ ..set_up, js: { ..js_none, answers: leading } }, (cell.drain!)({}))
		var $out = { lines: [head], failed: 0, n: 0 }
		var $st = match run_tasks!(cell, mounted) {
			Ok(st) => st
			Err(why) => return { ok: Bool.False, lines: [head, "error init!: ${why}"] }
		}
		# The counts before the last action step (`expect-react`'s window; the mount first).
		var $base = React.zero
		for p in placed {
			refusal = if ($out.failed == 0) task_refusal($st, p) else Err(NoTasks)
			if $out.failed == 0 and Step.is_action(p.step) {
				$base = react_counts($st)
			}
			if $out.failed == 0 and p.step == Reload {
				# A fresh start with the same store (upstream `reload`): `init!` and the mount
				# again; picked files, timers, requests and tasks are gone.
				_ = (cell.drain!)({})
				model2 = init!(TestHost.recorder(cell.record!, access_of(cell, TestHost.root), TestHost.root))
				old = $st
				fresh = { ..start(view, model2, old.location), js: { ..js_none, answers: leading }, storage: old.storage, session: old.session, setup_files: old.setup_files, next_file: old.next_file, saved: old.saved, stubs: old.stubs }
				match run_tasks!(cell, absorb(fresh, (cell.drain!)({}))) {
					Ok(st) => {
						$st = st
						# A new host: the window is its mount.
						$base = React.zero
						$out = verdict($out, p, Ok({}))
					}
					Err(why) => {
						$out = verdict($out, p, Err("init!: ${why}"))
					}
				}
			} else if $out.failed == 0 and $staged > 0 {
				# A leading `answer-js`: staged before the app started.
				$staged = $staged - 1
				$out = verdict($out, p, Ok({}))
			} else if $out.failed == 0 and Step.is_checkpoint(p.step) {
				match p.step {
					ExpectReact(cp) => {
						(result, said) = checkpoint($st, $base, cp)
						$out = verdict($out, p, result) |> also(said)
					}
					_ => {}
				}
			} else if $out.failed == 0 {
				match settle!(cell, $st, |st| step(st, p.step)) {
					Ok(st1) =>
						match run_tasks!(cell, st1) {
							Ok(st2) => {
								$st = st2
								$out = verdict($out, p, Ok({}))
							}
							Err(why) => {
								$out = verdict($out, p, Err(why))
							}
						}
					Err(why) => {
						$out = verdict($out, p, Err(why))
					}
				}
			} else {
				$out = verdict($out, p, Ok({}))
			}
			if $out.failed != 0 {
				match refusal {
					Ok(line) => return { ok: Bool.False, lines: [head, line] }
					Err(NoTasks) => {}
				}
			}
		}
		report($out, placed.len())
	}

	## The core steps `run!` runs that `check` refuses: the effect steps.
	with_effects : Step -> Bool
	with_effects = |s|
		match s {
			RunEffect(_) | ExpectPendingEffects(_) | ExpectRequest(_) | AnswerPort(_) | ExpectPortSent(_) => Bool.True
			AnswerJs(_) | EmitJs(_) | ExpectJsCall(_) | ExpectJsListening(_) => Bool.True
			_ => Bool.False
		}

	## The lines of a report, each ended by a newline.
	text : Native.Report -> Str
	text = |r| Str.join_with(r.lines, "\n").concat("\n")
}

# ---------------------------------------------------------------- verdicts

# The lines so far, the step that failed (0: none) and the steps so far.
Lines : { lines : List(Str), failed : U64, n : U64 }

initial_location : Step.Spec -> Str
initial_location = |spec|
	spec.setup.fold(
		"/",
		|acc, s|
			match s {
				InitialLocation(l) => l
				_ => acc
			},
	)

# NT1: a step that fails while a task node (`View.task`, `View.effect`,
# `<boink:effect>`) was mounted before it refuses the spec with one `error`
# line, as a static refusal does (`Step.for_runner`); a spec whose steps pass
# with task nodes mounted (they check nothing a task writes) still runs. The
# native runner runs a task to its end at once (`run_tasks!`, a sleep answered
# at once), so it cannot start a task node that waits for virtual time as the
# web, Blitz, DVUI and macOS task layers do, and the failure would have no reason.
task_refusal : State(s), Step.Placed -> Try(Str, [NoTasks])
task_refusal = |st, p|
	match TestHost.tasks(st.host).keep_if(|t| !is_persist(t)) {
		[] => Err(NoTasks)
		[first, .. as rest] => {
			more = if (rest.is_empty()) "" else " and ${rest.len().to_str()} more"
			why = "the native runner mounts task nodes and starts none (\"${first}\"${more} mounted): it runs a task to its end at once, so a task that waits for virtual time cannot give the other hosts' values; give the spec (hosts ...) without native"
			Ok("error ${Scm.describe({ pos: p.pos, message: "${Step.name(p.step)} does not run on native: ${why}" })}")
		}
	}

# The line of step `p` (number: the lines so far): ok, fail with its reason, or skip after a failure.
verdict : Lines, Step.Placed, Try({}, Str) -> Lines
verdict = |out, p, result| {
	n = out.n + 1
	line = Emit.step(p.step)
	if out.failed != 0 {
		{ ..out, lines: out.lines.append("skip ${n.to_str()} ${line}"), n }
	} else {
		match result {
			Ok({}) => { ..out, lines: out.lines.append("ok ${n.to_str()} ${line}"), n }
			Err(why) => { lines: out.lines.append("fail ${n.to_str()} ${line} # ${Scm.describe({ pos: p.pos, message: why })}"), failed: n, n }
		}
	}
}

# The `react` lines of a checkpoint, after its verdict line.
also : Lines, List(Str) -> Lines
also = |out, said| { ..out, lines: out.lines.concat(said) }

# ---------------------------------------------------------------- expect-react

# What TestHost counts (docs/BOINK_SPECS.md 17.4): its hole calls and DOM writes since the
# start; the engine's and the task layer's counters, the blocks and the hole buckets it has
# not (no read sets: every reachable scope refreshes, so its numbers are the model's own).
react_counts : State(s) -> React.Counts
react_counts = |st| {
	engine = "TestHost has no engine counters (keys, index passes, awaits, settles, updates)"
	tasks = "the native runner counts no tasks"
	{
		kinds: [("calls", TestHost.total_evals(st.host)), ("writes", TestHost.total_writes(st.host))],
		holes: NoBuckets("TestHost has no read sets"),
		refused: [("keys", engine), ("ix", engine), ("awaits", engine), ("settles", engine), ("updates", engine), ("starts", tasks), ("cancels", tasks), ("ends", tasks), ("running", tasks), ("blocks", "TestHost has no blocks")],
	}
}

# A checkpoint: the render law (its failure fails the step), then the counts of the window
# from `base` to now.
checkpoint : State(s), React.Counts, { name : Str, at_most : List(Str), skip : List(Str) } -> (Try({}, Str), List(Str))
checkpoint = |st, base, cp| {
	law = TestHost.lawful(st.host)
	said = React.lines(cp, React.window(base, react_counts(st)), { law, check: Err("TestHost has no debug check") })
	(if (law) Ok({}) else Err(law_broken(st)), said)
}

# Why the render law does not hold.
law_broken : State(s) -> Str
law_broken = |st| "the live DOM ${Emit.quote(TestHost.html(st.host))} is not the render ${Emit.quote(View.render(st.view, TestHost.model(st.host)))}"

report : Lines, U64 -> Native.Report
report = |out, count| {
	total = count.to_str()
	last = if (out.failed == 0) "passed ${total} of ${total}" else "failed at step ${out.failed.to_str()} of ${total}"
	{ ok: out.failed == 0, lines: out.lines.append(last) }
}

# ---------------------------------------------------------------- state

# What a browser keeps beside the DOM. `values` and `checks`: the value or
# checked state of each field the user changed (a browser's dirty value or
# checkedness), with the app's value at the last look (`given`; `rehost`
# brings both up to each new page). The effect layer (`run!`):
# `given` the models of the Ctx handlers this step reached, with what each sent
# (`used` of them taken so far); the requests in send order; the timers; the
# port outbox; the staged port answers; the tasks to run after the step.
State(s) : {
	view : View(s),
	host : TestHost(s),
	values : Dict(U64, { typed : Str, given : Str }),
	checks : Dict(U64, { typed : Bool, given : Bool }),
	focus : Try(U64, [NoFocus]),
	focus_value : Str,
	marks : Dict(Str, U64),
	now : U64,
	location : Str,
	back : List(Str),
	forward : List(Str),
	stubs : List(Step),
	sent : List(SentReq),
	waiting : List({ run : Run(s), due : U64 }),
	given : List(Given(s)),
	used : U64,
	requests : List(Request(s)),
	timers : List(Timer(s)),
	outbox : List({ port : Str, value : Str }),
	port_answers : List({ occurrence : U64, answer : [Reply(Str), Throw(Str), TooLarge, Timeout] }),
	port_calls : U64,
	js : JsHost,
	parked : List({ run : Run(s), stream : U64 }),
	pending : List(Str),
	runs : List(Run(s)),
	log : List(Str),
	writers : List(U64),
	storage : Dict(Str, Str),
	session : Dict(Str, Str),
	setup_files : List({ name : Str, mime : Str, text : Str }),
	files : List({ id : U32, name : Str, mime : Str, bytes : List(U8) }),
	next_file : U32,
	saved : List({ name : Str, bytes : List(U8) }),
	hover : List(U64),
	held : List(PtrHeld),
	started : List((U64, Str)),
	nav_held : Str,
	close_held : Str,
}

# Why a step stopped: it failed, or it reached a handler with a Ctx (`run!`
# calls it and replays the step, `check` fails).
Stop(s) : [Fail(Str), Halt(TestHost.CtxCall(s))]

# The model a Ctx handler gave and what it sent.
Given(s) : { model : s, sent : List(TestHost.Sent(s)) }

# A request waiting for `run-effect` until `done`.
Request(s) : { method : Str, url : Str, reply : (Ctx.Payload -> Out.Reply(s)), block : TestHost.Block, done : Bool }

# A timer (`after!`, `debounce!` with its key), due at virtual time `due`.
Timer(s) : { key : Str, due : U64, reply : (Ctx.Payload -> Out.Reply(s)), block : TestHost.Block }

# A task started by a handler or by `init!`, run after the step. A run that waited for a
# stub's `:after` keeps its waits so far (`log`) and the writes it made (`wrote`): it runs
# again from its start with them (`await_of`, `access_of`) when the time comes.
Run(s) : { task : (Await => Out.Reply(s)), block : TestHost.Block, log : List(LogEntry), wrote : U64 }

# A request a task sent, as `expect-request` sees it: the `boink-` directive lines are not headers.
SentReq : { method : Str, url : Str, headers : List({ name : Str, value : Str }), body : Str }

# One wait of a task and its answer; `num` is the stream a wait reads, `url` the request's.
LogEntry : { kind : U32, num : U64, url : Str, ans : { status : U16, body : List(U8) } }

start : View(s), s, Str -> State(s)
start = |view, model, location| {
	view,
	host: TestHost.start(view, model),
	values: Dict.empty(),
	checks: Dict.empty(),
	focus: Err(NoFocus),
	focus_value: "",
	marks: Dict.empty(),
	now: 0,
	location,
	back: [],
	forward: [],
	stubs: [],
	sent: [],
	waiting: [],
	given: [],
	used: 0,
	requests: [],
	timers: [],
	outbox: [],
	port_answers: [],
	port_calls: 0,
	js: js_none,
	parked: [],
	pending: [],
	runs: [],
	log: [],
	writers: [],
	storage: Dict.empty(),
	session: Dict.empty(),
	setup_files: [],
	files: [],
	next_file: 1,
	saved: [],
	hover: [],
	held: [],
	started: [],
	nav_held: "",
	close_held: "none",
}

# The setup's seeded store and its files (`local-storage`, `session-storage`, `file`).
with_setup : State(s), Step.Spec -> State(s)
with_setup = |st, spec|
	spec.setup.fold(
		st,
		|acc, x|
			match x {
				Storage({ area: Local, key, value }) => { ..acc, storage: acc.storage.insert(key, value) }
				Storage({ area: Session, key, value }) => { ..acc, session: acc.session.insert(key, value) }
				File(f) => { ..acc, setup_files: acc.setup_files.append(f) }
				_ => acc
			},
	)

# The most picked files a host keeps (as upstream); picks past it are refused.
max_files : U64
max_files = 64

# The most ticks and timers one `advance` fires: a bound on the loop.
max_ticks : U64
max_ticks = 100000

# The most handlers with a Ctx one step reaches, and tasks one step starts: bounds on `run!`.
max_calls : U64
max_calls = 10000

# ---------------------------------------------------------------- fields

app_value : Dom, Dom.Elem -> Str
app_value = |d, e|
	if e.tag == "select" {
		options = Dom.descendants(d, e).keep_if(|o| o.tag == "option")
		chosen = options.find_first(|o| Dom.has_attr(o, "selected")) ?? (options.first() ?? e)
		if (chosen.tag == "option") option_value(chosen) else ""
	} else if e.tag == "textarea" {
		Dom.attr(e, "value") ?? Dom.text(e)
	} else {
		Dom.attr(e, "value") ?? ""
	}

option_value : Dom.Elem -> Str
option_value = |o| Dom.attr(o, "value") ?? Dom.normalize(Dom.text(o))

# The value of a field: what the user typed, else the app's value.
value_of : State(s), Dom, Dom.Elem -> Str
value_of = |st, d, e|
	match st.values.get(e.node) {
		Ok(v) => v.typed
		Err(_) => app_value(d, e)
	}

checked_of : State(s), Dom.Elem -> Bool
checked_of = |st, e|
	match st.checks.get(e.node) {
		Ok(c) => c.typed
		Err(_) => Dom.has_attr(e, "checked")
	}

# The checked state of the element `node` after a step, also when the step
# removed it: a removed element keeps its state (the web runner reads
# `el.checked` of the element it clicked, detached or not).
checked_at : State(s), U64 -> Try(Bool, [Gone])
checked_at = |st, node|
	match again(st, node) {
		Ok((_, e)) => Ok(checked_of(st, e))
		Err(_) => st.checks.get(node).map_ok(|c| c.typed).map_err(|_| Gone)
	}

# The page after a change: `host`, with the state of each field the user
# changed brought up to it. A new app value that the app writes as a DOM
# property (`TestHost.Node` `props`: `Html.prop_of`, `Html.bool_of`; a
# select's options) replaces the state, as the web host's property write
# (`runtime.js` PROP, BOOL) does; a re-render that leaves the value as it was
# keeps it, and a new value written as an attribute only (`Html.attr_of`) moves
# `given`: a browser's dirty field keeps its value. A field that is gone keeps
# its state, as a detached element.
rehost : State(s), TestHost(s) -> State(s)
rehost = |st, host|
	if st.values.is_empty() and st.checks.is_empty() {
		{ ..st, host }
	} else {
		d = Dom.of(host)
		values = st.values.map(
			|node, v|
				match Dom.get(d, node) {
					Ok(e) => follow(v, app_value(d, e), e.tag == "select" or e.props.contains("value"))
					Err(_) => v
				},
		)
		checks = st.checks.map(
			|node, c|
				match Dom.get(d, node) {
					Ok(e) => follow(c, Dom.has_attr(e, "checked"), e.props.contains("checked"))
					Err(_) => c
				},
		)
		{ ..st, host, values, checks }
	}

# A field's state after the app's value became `now`: a property write
# replaces it, an attribute write keeps it.
follow : { typed : a, given : a }, a, Bool -> { typed : a, given : a } where [a.is_eq : a, a -> Bool]
follow = |v, now, prop|
	if now == v.given {
		v
	} else if prop {
		{ typed: now, given: now }
	} else {
		{ ..v, given: now }
	}

set_value : State(s), Dom, Dom.Elem, Str -> State(s)
set_value = |st, d, e, v| { ..st, values: st.values.insert(e.node, { typed: v, given: app_value(d, e) }) }

set_checked : State(s), Dom.Elem, Bool -> State(s)
set_checked = |st, e, v| { ..st, checks: st.checks.insert(e.node, { typed: v, given: Dom.has_attr(e, "checked") }) }

# A click on a checkbox flips it; on a radio button it checks it and
# unchecks the others of its name.
toggle : State(s), Dom, Dom.Elem -> State(s)
toggle = |st, d, e|
	if Dom.input_type(e) == "radio" {
		group = match Dom.attr(e, "name") {
			Ok(n) => d.all().keep_if(|o| o.node != e.node and Dom.input_type(o) == "radio" and o.tag == "input" and Dom.attr(o, "name") == Ok(n))
			Err(_) => []
		}
		group.fold(set_checked(st, e, Bool.True), |s1, o| set_checked(s1, o, Bool.False))
	} else {
		set_checked(st, e, !checked_of(st, e))
	}

# The event data the web host sends for `event` at `e` (`runtime.js` `onEvent`).
data_of : State(s), Dom, Dom.Elem, Str -> Str
data_of = |st, d, e, event|
	if event == "submit" {
		form_text(st, d, e)
	} else if Dom.is_toggle(e) {
		if (checked_of(st, e)) "true" else "false"
	} else if ["input", "textarea", "select", "button", "option", "output", "data"].contains(e.tag) {
		value_of(st, d, e)
	} else if e.tag == "li" {
		Dom.attr(e, "value") ?? "0"
	} else {
		""
	}

# The value of the first text field of a form.
form_text : State(s), Dom, Dom.Elem -> Str
form_text = |st, d, form|
	match Dom.descendants(d, form).find_first(|f| Dom.is_text_field(f)) {
		Ok(f) => value_of(st, d, f)
		Err(_) => ""
	}

# ---------------------------------------------------------------- events

# Dispatch at one element or subscription.
fire : State(s), U64, Str, Str -> Try(State(s), Stop(s))
fire = |st, node, event, data| {
	ahead = st.given.drop_first(st.used)
	match TestHost.dispatch_given(st.host, node, event, data, ahead.map(|g| g.model)) {
		# The sends of each Ctx handler, after its write (as the web host).
		Ok((h, n)) => Ok(ahead.take_first(n).fold(rehost({ ..st, used: st.used + n }, h), |s1, g| absorb(s1, g.sent)))
		Err(NeedsCtx(call)) => Err(Halt(call))
		Err(NotModeled) => Err(Fail("a handler of ${event} is a list mode (remove_if, on_list, on_select), which TestHost does not run"))
		# A handler before it removed the element: nothing more happens there.
		Err(NoNode) => Ok(st)
	}
}

# A DOM event at `node` with the data of its target, then the window subscriptions of it.
event_at : State(s), U64, Str -> Try(State(s), Stop(s))
event_at = |st, node, event| {
	d = Dom.of(st.host)
	data = match Dom.get(d, node) {
		Ok(e) => data_of(st, d, e, event)
		Err(_) => ""
	}
	event_with(st, node, event, data)
}

event_with : State(s), U64, Str, Str -> Try(State(s), Stop(s))
event_with = |st, node, event, data| {
	st1 = fire(st, node, event, data)?
	window(st1, event, if (event.starts_with("key")) data else "")
}

# Fire the subscriptions of `kind` whose argument passes `want`, as `event`
# with `data`. Gives the state and how many there were.
subs : State(s), Str, (Str -> Bool), Str, Str -> Try((State(s), U64), Stop(s))
subs = |st, kind, want, event, data| {
	found = Dom.of(st.host).subscriptions().keep_if(|x| x.kind == kind and want(x.arg))
	var $st = st
	for x in found {
		$st = fire($st, x.node, event, data)?
	}
	Ok(($st, found.len()))
}

window : State(s), Str, Str -> Try(State(s), Stop(s))
window = |st, event, data| {
	(st1, _) = subs(st, "window", |a| a == event, event, data)?
	Ok(st1)
}

# Move the focus. Leaving a text field whose value changed fires `change`,
# then `blur`; the new element gets `focus`.
move_focus : State(s), Try(U64, [NoFocus]) -> Try(State(s), Stop(s))
move_focus = |st, to|
	if to == st.focus {
		Ok(st)
	} else {
		left = match st.focus {
			Ok(old) => {
				d = Dom.of(st.host)
				match Dom.get(d, old) {
					Ok(e) => {
						changed = Dom.is_text_field(e) and value_of(st, d, e) != st.focus_value
						s1 = if (changed) event_at(st, old, "change")? else st
						event_at({ ..s1, focus: Err(NoFocus) }, old, "blur")?
					}
					Err(_) => { ..st, focus: Err(NoFocus) }
				}
			}
			Err(_) => st
		}
		match to {
			Ok(n) => {
				d = Dom.of(left.host)
				fv = Dom.get(d, n).map_ok(|e| value_of(left, d, e)) ?? ""
				event_at({ ..left, focus: to, focus_value: fv }, n, "focus")
			}
			Err(_) => Ok({ ..left, focus: Err(NoFocus) })
		}
	}

# The element a locator names, ready for an action: visible and enabled.
actionable : State(s), Step.Loc -> Try((Dom, Dom.Elem), Stop(s))
actionable = |st, loc| {
	d = Dom.of(st.host)
	e = Dom.resolve(d, loc) ? Fail
	if !Dom.visible(d, e) {
		Err(Fail("the element is not visible"))
	} else if Dom.disabled(d, e) {
		Err(Fail("the element is disabled"))
	} else {
		Ok((d, e))
	}
}

# The element again after a step changed the page; `Err` when it is gone.
again : State(s), U64 -> Try((Dom, Dom.Elem), [Gone])
again = |st, node| {
	d = Dom.of(st.host)
	e = Dom.get(d, node)?
	Ok((d, e))
}

# A click from the keyboard (Enter or Space on a button, Space on a toggle): the click alone,
# `kind` Keyboard.
click : State(s), Dom, Dom.Elem -> Try(State(s), Stop(s))
click = |st, _d, e| activate(st, e.node, Step.ptr0, 1, Bool.True)

# ------------------------------------------------------- pointers (row EV4)

# The pointers that are down: the pointer id, the W3C bit of its button and, for `|capture`,
# the element that took it (the nearest `onpointerdown|capture` on the path of the press).
PtrHeld : { id : U64, bits : I64, capture : Try(U64, [None]) }

# The pointer id of a step: its `:id`, else one per kind (a mouse 1, a pen 2, a finger 3).
ptr_id : Step.Ptr -> U64
ptr_id = |o|
	if o.id != 0 {
		o.id
	} else {
		match o.kind {
			Mouse => 1
			Pen => 2
			Touch => 3
		}
	}

# The modifier bits of the wire (`Input.mods_of`): the spec runner is not on Apple, so `Control`
# is the primary modifier and `Meta` the secondary, as `key_data` has them.
ptr_mods : Step.Ptr -> I64
ptr_mods = |o| {
	named = |m| o.mods.contains(m)
	(if (named("Primary") or named("Control")) 1 else 0) + (if (named("Shift")) 2 else 0) + (if (named("Alt")) 4 else 0) + (if (named("Meta")) 8 else 0)
}

# The W3C button number of a button (the wire's `B` is that + 1), and its bit in `buttons`.
button_index : [Auto, Primary, Middle, Secondary, Back, Forward] -> I64
button_index = |b|
	match b {
		Auto | Primary => 0
		Middle => 1
		Secondary => 2
		Back => 3
		Forward => 4
	}

button_bit : [Auto, Primary, Middle, Secondary, Back, Forward] -> I64
button_bit = |b|
	match b {
		Auto | Primary => 1
		Secondary => 2
		Middle => 4
		Back => 8
		Forward => 16
	}

# The pressure in thousandths: the step's `:pressure`, else `default`.
ptr_pressure : Step.Ptr, I64 -> I64
ptr_pressure = |o, default|
	match o.pressure {
		Set(p) => (p * 1000).to_i64_wrap()
		Auto => default
	}

# What differs between the events of a pointer: the button (`B`), the buttons held (`BS`), the
# click count, the pressure, a keyboard event, and whether it is a move (it carries its own
# sample after `;`).
Datum : { b : I64, bs : I64, cl : U64, p : I64, key : Bool, moved : Bool }

# The wire of a pointer event (`Input.pointer`, ev-events 7). The native runner has no layout:
# every element is a box of 100 x 100 CSS px at the origin, and the point is its centre, so
# `x`, `y` and `local` are 50 and `local.width` and `height` 100 on every element. The time is
# the virtual clock in microseconds.
pointer_data : State(s), Step.Ptr, Datum -> Str
pointer_data = |st, o, x| {
	k = if (x.key) 3 else match o.kind {
		Mouse => 0
		Pen => 1
		Touch => 2
	}
	id = ptr_id(o)
	primary = match st.held.first() {
		Ok(h) => h.id == id
		Err(_) => Bool.True
	}
	f = ptr_mods(o) + (if (primary) 16 else 0)
	t = (st.now * 1000).to_i64_wrap()
	nums = [5000, 5000, 5000, 5000, 10000, 10000, 0, 0, x.b, x.bs, f, k, id.to_i64_wrap(), x.cl.to_i64_wrap(), t, x.p, 0, 0, 0, 0, 100, 100]
	head = Str.join_with(nums.map(|n| n.to_str()), " ")
	if (x.moved) "${head};5000 5000 5000 5000 ${x.p.to_str()} ${t.to_str()}" else head
}

# The node a pointer event of the step goes to: the element that captured the pointer while
# it is still mounted, else `node` (G7).
route : State(s), Step.Ptr, U64 -> U64
route = |st, o, node|
	match st.held.find_first(|h| h.id == ptr_id(o)) {
		Ok(h) =>
			match h.capture {
				Ok(c) if Dom.get(Dom.of(st.host), c).is_ok() => c
				_ => node
			}
		Err(_) => node
	}

# Move the pointer onto `e`: the elements it left get `hover` false (innermost first), the ones
# it entered `hover` true (outermost first), each once; `hover` does not bubble.
hover_to : State(s), Dom, Dom.Elem -> Try(State(s), Stop(s))
hover_to = |st, d, e| {
	now = Dom.ancestors(d, e).rev().append(e).map(|x| x.node)
	left = st.hover.keep_if(|n| !now.contains(n)).rev()
	entered = now.keep_if(|n| !st.hover.contains(n))
	var $s = st
	for n in left {
		$s = fire($s, n, "hover", "false")?
	}
	for n in entered {
		$s = fire($s, n, "hover", "true")?
	}
	Ok({ ..$s, hover: now })
}

# A press: the pointer is down (it takes the element that asks for `|capture`) and `pointerdown`.
pointer_down : State(s), Step.Ptr, U64 -> Try(State(s), Stop(s))
pointer_down = |st, o, node| {
	id = ptr_id(o)
	bit = button_bit(o.button)
	held = st.held.keep_if(|h| h.id != id).append({ id, bits: bit, capture: TestHost.flagged(st.host, node, "pointerdown", 128) })
	data = pointer_data(st, o, { b: button_index(o.button) + 1, bs: bit, cl: 0, p: ptr_pressure(o, 500), key: Bool.False, moved: Bool.False })
	event_with({ ..st, held }, node, "pointerdown", data)
}

# The end of a press, `pointerup` or `pointercancel`: it goes to the capturing element, and the
# pointer is up after it.
pointer_end : State(s), Step.Ptr, U64, Str -> Try(State(s), Stop(s))
pointer_end = |st, o, node, event| {
	target = route(st, o, node)
	b = if (event == "pointerup") button_index(o.button) + 1 else 0
	data = pointer_data(st, o, { b, bs: 0, cl: 0, p: ptr_pressure(o, 0), key: Bool.False, moved: Bool.False })
	st1 = event_with(st, target, event, data)?
	Ok({ ..st1, held: st1.held.keep_if(|h| h.id != ptr_id(o)) })
}

# A click as a mouse, pen or finger makes it: the pointer moves onto the element (no hover for a
# finger), goes down (the focus moves, as a press does), a secondary button asks for the context
# menu, the pointer goes up, then the click (`click`), or the `auxclick` of another button.
pointer_click : State(s), Dom, Dom.Elem, Step.Ptr, U64 -> Try(State(s), Stop(s))
pointer_click = |st, d, e, o, clicks| {
	st0 = if (o.kind == Touch) st else hover_to(st, d, e)?
	st1 = pointer_down(st0, o, e.node)?
	st2 = move_focus(st1, if (Dom.focusable(d, e)) Ok(e.node) else Err(NoFocus))?
	st3 = if o.button == Secondary {
		menu = pointer_data(st2, o, { b: 3, bs: 0, cl: 0, p: 0, key: Bool.False, moved: Bool.False })
		event_with(st2, e.node, "contextmenu", menu)?
	} else {
		st2
	}
	st4 = pointer_end(st3, o, e.node, "pointerup")?
	match o.button {
		Auto | Primary => activate(st4, e.node, o, clicks, Bool.False)
		_ => {
			aux = pointer_data(st4, o, { b: button_index(o.button) + 1, bs: 0, cl: 1, p: 0, key: Bool.False, moved: Bool.False })
			event_with(st4, e.node, "auxclick", aux)
		}
	}
}

# The click of an action on `node`, in the order of G4 to G6 on every host. A click on a label
# of a field runs no handler: the field's click follows, once. On a checkbox or radio button the
# click toggles it unless a `|prevent` handler is on its path (G5), and then its `input` and
# `change` handlers run before the `click` handlers (G4); an element that a handler of the
# change removed gets no click, the ones around it that stay do. A submit button then submits.
activate : State(s), U64, Step.Ptr, U64, Bool -> Try(State(s), Stop(s))
activate = |st, node, o, clicks, keyboard| {
	d = Dom.of(st.host)
	e = match Dom.get(d, node) {
		Ok(x) => x
		Err(_) => return Ok(st)
	}
	data = pointer_data(st, o, { b: 1, bs: 0, cl: clicks, p: 0, key: keyboard, moved: Bool.False })
	prevented = TestHost.flagged(st.host, node, "click", 32).is_ok()
	field = if (e.tag == "label") Dom.labelled(d, e) else Err(NoField)
	match field {
		Ok(f) if !Dom.disabled(d, f) => {
			st1 = move_focus(st, if (Dom.focusable(d, f)) Ok(f.node) else Err(NoFocus))?
			activate(st1, f.node, o, clicks, keyboard)
		}
		_ => {
			already = Dom.input_type(e) == "radio" and checked_of(st, e)
			if Dom.is_toggle(e) and !prevented and !already {
				st1 = toggle(st, d, e)
				st2 = event_at(event_at(st1, node, "input")?, node, "change")?
				click_at(st2, [node].concat(e.up.rev()), data)
			} else {
				st1 = event_with(st, node, "click", data)?
				match again(st1, node) {
					Ok((d1, e1)) if Dom.is_submit(e1) and !prevented =>
						match Dom.form_of(d1, e1) {
							Ok(f) => event_at(st1, f.node, "submit")
							Err(_) => Ok(st1)
						}
					_ => Ok(st1)
				}
			}
		}
	}
}

# The click at the first of `nodes` (the element, then the ones around it, nearest first) that is
# still mounted: a handler of the change may have removed the element.
click_at : State(s), List(U64), Str -> Try(State(s), Stop(s))
click_at = |st, nodes, data| {
	d = Dom.of(st.host)
	match nodes.find_first(|n| Dom.get(d, n).is_ok()) {
		Ok(n) => event_with(st, n, "click", data)
		Err(_) => Ok(st)
	}
}

# The virtual time a finger must stay down for a long press (the contextmenu of touch hosts).
long_press_ms : U64
long_press_ms = 500

# A touch held for `ms`: `pointerdown`, the virtual clock runs, and at the threshold the
# `contextmenu` of a long press, then `pointerup`; a shorter touch is a tap and clicks.
long_press : State(s), Dom, Dom.Elem, U64 -> Try(State(s), Stop(s))
long_press = |st, d, e, ms| {
	o = { ..Step.ptr0, kind: Touch }
	st1 = pointer_down(st, o, e.node)?
	st2 = move_focus(st1, if (Dom.focusable(d, e)) Ok(e.node) else Err(NoFocus))?
	st3 = advance(st2, ms)?
	if ms >= long_press_ms {
		menu = pointer_data(st3, o, { b: 0, bs: 0, cl: 0, p: 0, key: Bool.False, moved: Bool.False })
		st4 = event_with(st3, e.node, "contextmenu", menu)?
		pointer_end(st4, o, e.node, "pointerup")
	} else {
		st4 = pointer_end(st3, o, e.node, "pointerup")?
		activate(st4, e.node, o, 1, Bool.False)
	}
}

# Check or uncheck: a click when the state differs, then the state must be `want`.
set_check : State(s), Step.Loc, Bool -> Try(State(s), Stop(s))
set_check = |st, loc, want| {
	(d, e) = actionable(st, loc)?
	if Dom.is_toggle(e) {
		if !want and Dom.input_type(e) == "radio" {
			Err(Fail("a radio button cannot be unchecked"))
		} else if checked_of(st, e) == want {
			Ok(st)
		} else {
			st1 = pointer_click(st, d, e, Step.ptr0, 1)?
			# The clicked element, also when the click removed it (a todo under a filter).
			if (checked_at(st1, e.node) == Ok(want)) Ok(st1) else Err(Fail("the click did not change the checked state"))
		}
	} else if ["checkbox", "radio", "switch", "menuitemcheckbox", "menuitemradio"].contains(Dom.role_of(d, e)) {
		aria = |s1, n| match again(s1, n) {
			Ok((_, x)) => Dom.attr(x, "aria-checked") == Ok("true")
			Err(_) => !want
		}
		if aria(st, e.node) == want {
			Ok(st)
		} else {
			st1 = pointer_click(st, d, e, Step.ptr0, 1)?
			if (aria(st1, e.node) == want) Ok(st1) else Err(Fail("the click did not change aria-checked"))
		}
	} else {
		Err(Fail("check needs a checkbox or radio button, got <${e.tag}>"))
	}
}

# A key with its modifiers, as `keydown` and `keyup` handlers and key subscriptions get
# it: the wire KE1 (`Html.key_data`) with the host key rule of keyshape 8.1. The spec runner
# is not Apple, so `Primary+` and `Control+` are primary and `Meta+` is secondary (row KE0);
# `:code` is the physical key, else the US place of the key (`Step.key_code`); `:altgraph`
# clears primary and alt. `:composing` drops the event (`press`).
key_name : Str -> Str
key_name = Step.key_value

key_data : Step.Chord, Str, Bool -> Str
key_data = |c, code0, altgraph| {
	key0 = key_name(c.key)
	code = if (code0 == "") Step.key_code(key0) else code0
	primary = !altgraph and (c.ctrl or c.primary)
	alt = !altgraph and c.alt
	key = if (primary or c.meta) shortcut_key(key0, code, c.shift) else key0
	flags = (if (primary) 1.U8 else 0) + (if (c.shift) 2 else 0) + (if (alt) 4 else 0) + (if (c.meta) 8 else 0)
	"${key}\t${code}\t${Str.from_utf8_lossy([64 + flags])}"
}

# `key` while primary or secondary is down: a non-Latin letter on a letter key is the US
# letter of `code`, the digit row with Shift up is its digit, an upper-case Latin letter
# (ASCII, U+00C0 to U+00DE but U+00D7) is lower case; anything else stays.
shortcut_key : Str, Str, Bool -> Str
shortcut_key = |key, code, shift| {
	non_latin = match one_scalar(key.to_utf8()) {
		Ok(c) => c >= 0x370 and !latin_block(c)
		Err(_) => Bool.False
	}
	match code.to_utf8() {
		['K', 'e', 'y', l] if non_latin and l >= 'A' and l <= 'Z' => Str.from_utf8_lossy([l + 32])
		['D', 'i', 'g', 'i', 't', d] if !shift and d >= '0' and d <= '9' => Str.from_utf8_lossy([d])
		_ =>
			match key.to_utf8() {
				[b] if b >= 'A' and b <= 'Z' => Str.from_utf8_lossy([b + 32])
				[0xC3, b] if b >= 0x80 and b <= 0x9E and b != 0x97 => Str.from_utf8_lossy([0xC3, b + 0x20])
				_ => key
			}
	}
}

# The code point of a text of exactly one Unicode scalar, from its UTF-8 lead byte.
one_scalar : List(U8) -> Try(U32, [NotOne])
one_scalar = |bytes| {
	low = |b| U8.bitwise_and(b, 0x3F).to_u32()
	match bytes {
		[a] if a < 0x80 => Ok(a.to_u32())
		[a, b] if a >= 0xC0 and a <= 0xDF => Ok(U8.bitwise_and(a, 0x1F).to_u32() * 64 + low(b))
		[a, b, c] if a >= 0xE0 and a <= 0xEF => Ok(U8.bitwise_and(a, 0x0F).to_u32() * 4096 + low(b) * 64 + low(c))
		[a, b, c, d] if a >= 0xF0 and a <= 0xF7 => Ok(U8.bitwise_and(a, 0x07).to_u32() * 262144 + low(b) * 4096 + low(c) * 64 + low(d))
		_ => Err(NotOne)
	}
}

# The Latin blocks at or above U+0370 (Unicode Blocks.txt).
latin_block : U32 -> Bool
latin_block = |c|
	(c >= 0x1E00 and c <= 0x1EFF)
		or (c >= 0x2C60 and c <= 0x2C7F)
		or (c >= 0xA720 and c <= 0xA7FF)
		or (c >= 0xAB30 and c <= 0xAB6F)
		or (c >= 0xFF00 and c <= 0xFFEF)
		or (c >= 0x10780 and c <= 0x107BF)
		or (c >= 0x1DF00 and c <= 0x1DFFF)

expect shortcut_key("ы", "KeyS", Bool.False) == "s" and shortcut_key("Ы", "KeyS", Bool.True) == "s"
expect shortcut_key("&", "Digit1", Bool.False) == "1" and shortcut_key("!", "Digit1", Bool.True) == "!"
expect shortcut_key("S", "KeyS", Bool.False) == "s" and shortcut_key("É", "KeyE", Bool.False) == "é" and shortcut_key("×", "Minus", Bool.False) == "×"
expect shortcut_key("z", "KeyW", Bool.False) == "z" and shortcut_key("ñ", "Semicolon", Bool.False) == "ñ" and shortcut_key("ẞ", "KeyS", Bool.False) == "ẞ"
expect key_data({ ctrl: Bool.True, alt: Bool.True, shift: Bool.False, meta: Bool.False, primary: Bool.False, key: "@" }, "KeyQ", Bool.True) == "@\tKeyQ\t@"
expect key_data({ ctrl: Bool.False, alt: Bool.False, shift: Bool.True, meta: Bool.False, primary: Bool.True, key: "s" }, "", Bool.False) == "s\tKeyS\tC"

# The document key subscriptions of `event`: argument "event\nprevent\nkeys...". A key of the
# list is compared with the key of the event data.
key_subs : State(s), Str, Str -> Try(State(s), Stop(s))
key_subs = |st, event, data| {
	key = match data.split_first("\t") {
		Ok(p) => p.before
		Err(_) => data
	}
	want = |arg|
		match arg.split_on("\n") {
			[ev, _, .. as keys] => ev == event and (keys.is_empty() or keys.contains(key))
			_ => Bool.False
		}
	(st1, _) = subs(st, "key", want, "key", data)?
	Ok(st1)
}

# One key event at the focus (or the window alone when nothing has the focus). The window
# subscriptions get the key name; `:composing` drops the element, window and key subscription events.
key_event : State(s), Str, Step.Chord, Str, Bool, Bool -> Try(State(s), Stop(s))
key_event = |st, event, chord, code, composing, altgraph| {
	key = key_name(chord.key)
	data = key_data(chord, code, altgraph)
	st1 = match st.focus {
		Ok(n) if !composing => fire(st, n, event, data)?
		_ => st
	}
	if (composing) Ok(st1) else key_subs(window(st1, event, key)?, event, data)
}

# What a key does at the focused element after its `keydown`.
key_default : State(s), Step.Chord -> Try(State(s), Stop(s))
key_default = |st, chord| {
	key = key_name(chord.key)
	plain = !chord.ctrl and !chord.meta and !chord.alt and !chord.primary
	match st.focus {
		Err(_) => Ok(st)
		Ok(n) =>
			match again(st, n) {
				Err(_) => Ok(st)
				Ok((d, e)) =>
					if Dom.is_text_field(e) and plain and key.count_utf8_bytes() == 1 {
						v = Str.concat(value_of(st, d, e), key)
						event_with(set_value(st, d, e, v), n, "input", v)
					} else if Dom.is_text_field(e) and key == "Backspace" {
						old = value_of(st, d, e).to_utf8()
						v = Str.from_utf8_lossy(old.drop_last(1))
						event_with(set_value(st, d, e, v), n, "input", v)
					} else if key == "Enter" and e.tag == "input" and Dom.is_text_field(e) {
						match Dom.form_of(d, e) {
							Ok(f) => event_at(st, f.node, "submit")
							Err(_) => Ok(st)
						}
					} else if (key == "Enter" and (e.tag == "button" or e.tag == "a")) or (key == " " and (e.tag == "button" or Dom.is_toggle(e))) {
						click(st, d, e)
					} else {
						Ok(st)
					}
			}
	}
}

press : State(s), [Focused, At(Step.Loc)], Step.Chord, Str, Bool, Bool -> Try(State(s), Stop(s))
press = |st, at, chord, code, composing, altgraph| {
	st1 = match at {
		At(loc) => {
			(_, e) = actionable(st, loc)?
			move_focus(st, Ok(e.node))?
		}
		Focused => st
	}
	st2 = key_event(st1, "keydown", chord, code, composing, altgraph)?
	# A key of a composition types no text (the composition's commit does).
	st3 = if (composing) st2 else key_default(st2, chord)?
	key_event(st3, "keyup", chord, code, composing, altgraph)
}

# The host's answer to a navigation: its event, `push\nINDEX\nURL` and the others
# (`Router.event`), on the port `boink.nav`.
nav_fire : State(s), Str -> Try(State(s), Stop(s))
nav_fire = |st, event| {
	(st1, _) = subs(st, "port", |a| a == "boink.nav", "port", event)?
	Ok(st1)
}

# The entry index of the location: the entries before it.
nav_at : State(s) -> U64
nav_at = |st| st.back.len()

# The title of the document: the text of the last `title` subscription (`<boink:title>`) in
# document order, "" with none (the host keeps its own).
title_of : State(s) -> Str
title_of = |st|
	match Dom.of(st.host).subscriptions().keep_if(|x| x.kind == "title").last() {
		Ok(x) => x.arg
		Err(_) => ""
	}

# The levels of the mounted leave guards (`<boink:leave>`, RT11): 0 Path, 1 Query, 2 Fragment.
leave_levels : State(s) -> List(U64)
leave_levels = |st| Dom.of(st.host).subscriptions().keep_if(|x| x.kind == "leave").map(|x| U64.from_str(x.arg) ?? 0)

# A move from the location to `to` is held: it changes the path (0), else the query (1), else the
# fragment (2), and a guard of that level or a finer one is mounted.
nav_holds : State(s), Str -> Bool
nav_holds = |st, to| {
	cut = |u, sep| u.split_on(sep).first() ?? u
	part =
		if cut(cut(to, "#"), "?") != cut(cut(st.location, "#"), "?") {
			0
		} else if cut(to, "#") != cut(st.location, "#") {
			1
		} else if to != st.location {
			2
		} else {
			3
		}
	leave_levels(st).any(|l| l >= part)
}

# A command of the port `boink.nav` (`Router.push!` and the others): the stack moves as the host's
# does, and the event the host answers with waits in `pending` (`run_tasks!` delivers it). `start`
# is only recorded (in the outbox). A `go` past either end does nothing. A move that a leave guard
# holds (`nav_holds`) is not made: the host answers `held\nKIND\nINDEX\nURL` and keeps it;
# `proceed` makes it once without the guard, `stay` drops it and answers `stay`.
nav_command : State(s), Str -> State(s)
nav_command = |st, command|
	match command {
		"proceed" => if (st.nav_held == "") st else nav_move({ ..st, nav_held: "" }, st.nav_held, Bool.True)
		"stay" => { ..st, nav_held: "", pending: st.pending.append("stay") }
		_ => nav_move(st, command, Bool.False)
	}

nav_move : State(s), Str, Bool -> State(s)
nav_move = |st, command, free| {
	(verb, arg) = match command.split_first("\n") {
		Ok(p) => (p.before, p.after)
		Err(_) => (command, "")
	}
	at = nav_at(st)
	hold = |kind, i, url| { ..st, nav_held: command, pending: st.pending.append("held\n${kind}\n${i.to_str()}\n${url}") }
	match verb {
		"push" if !free and nav_holds(st, arg) => hold("push", at + 1, arg)
		"replace" if !free and nav_holds(st, arg) => hold("replace", at, arg)
		"push" => {
			s1 = { ..st, location: arg, back: st.back.append(st.location), forward: [] }
			{ ..s1, pending: s1.pending.append("push\n${nav_at(s1).to_str()}\n${arg}") }
		}
		"replace" => { ..st, location: arg, pending: st.pending.append("replace\n${at.to_str()}\n${arg}") }
		"load" => { ..st, location: arg, back: st.back.append(st.location), forward: [] }
		"reset" => nav_reset(st, arg.split_on("\n"), free, hold)
		"go" => {
			entries = st.back.append(st.location).concat(st.forward.rev())
			target = match I64.from_str(arg) {
				Ok(n) => (at.to_i64_wrap() + n).to_u64_try() ?? entries.len()
				Err(_) => entries.len()
			}
			match entries.get(target) {
				Ok(l) if target != at and !free and nav_holds(st, l) => hold("pop", target, l)
				Ok(l) if target != at => { ..st, location: l, back: entries.sublist({ start: 0, len: target }), forward: entries.drop_first(target + 1).rev(), pending: st.pending.append("pop\n${target.to_str()}\n${l}") }
				_ => st
			}
		}
		_ => st
	}
}

# `Router.reset!`, as the hosts make it (platforms/macos/engine/nav.zig `resetTo`): the entries at
# the start that are the same stay; then a `pop`, a `replace` and the pushes up to the last URL.
nav_reset : State(s), List(Str), Bool, (Str, U64, Str -> State(s)) -> State(s)
nav_reset = |st, urls, free, hold| {
	old = st.back.append(st.location)
	last = urls.last() ?? ""
	var $same = 0.U64
	while $same < old.len() and $same < urls.len() and old.get($same) == urls.get($same) {
		$same = $same + 1
	}
	if last == "" {
		st
	} else if $same == old.len() and $same == urls.len() {
		{ ..st, forward: [] }
	} else if !free and nav_holds(st, last) {
		hold(if ($same == urls.len()) "pop" else "replace", urls.len() - 1, last)
	} else {
		at = old.len() - 1
		keep = if ($same < urls.len()) $same else urls.len() - 1
		popped = if (at > keep) ["pop\n${keep.to_str()}\n${old.get(keep) ?? ""}"] else []
		var $events = st.pending.concat(popped)
		var $i = $same
		while $i < urls.len() {
			kind = if ($i == $same and $i < old.len()) "replace" else "push"
			$events = $events.append("${kind}\n${$i.to_str()}\n${urls.get($i) ?? ""}")
			$i = $i + 1
		}
		{ ..st, location: last, back: urls.drop_last(1), forward: [], pending: $events }
	}
}

# Virtual time: the `every` subscriptions tick at the multiples of their period.
# Virtual time: the `every` subscriptions tick at the multiples of their
# period, and the timers fire when due (ticks first at the same time; timers
# in the order they were set).
advance : State(s), U64 -> Try(State(s), Stop(s))
advance = |st, ms| {
	stop = st.now + ms
	var $st = st
	var $ticks = 0.U64
	while $st.now < stop {
		periods = Dom.of($st.host).subscriptions().keep_if(|x| x.kind == "every").keep_oks(|x| U64.from_str(x.arg)).keep_if(|p| p > 0)
		now = $st.now
		tick = periods.fold(
			stop + 1,
			|m, p| {
				t = (now // p + 1) * p
				if (t < m) t else m
			},
		)
		timer = $st.timers.fold(stop + 1, |m, t| if (t.due < m) t.due else m)
		wait = $st.waiting.fold(stop + 1, |m, w| if (w.due < m) w.due else m)
		first = if (timer < tick) timer else tick
		next = if (wait < first) wait else first
		if next > stop {
			$st = { ..$st, now: stop }
		} else {
			$ticks = $ticks + 1
			if $ticks > max_ticks {
				return Err(Fail("more than ${max_ticks.to_str()} ticks and timers in one advance"))
			}
			at = { ..$st, now: next }
			ticked = if tick == next {
				(s1, _) = subs(at, "every", |a| (U64.from_str(a) ?? 0) > 0 and next % (U64.from_str(a) ?? 1) == 0, "every", next.to_str())?
				s1
			} else {
				at
			}
			$st = resume_waiting(fire_timers(ticked))
		}
	}
	Ok($st)
}

# The runs that waited for a stub's `:after` and are due now start again, after the timers, in
# the order they waited (`run_tasks!` runs them after the step).
resume_waiting : State(s) -> State(s)
resume_waiting = |st| {
	due = st.waiting.keep_if(|w| w.due <= st.now)
	{ ..st, waiting: st.waiting.keep_if(|w| w.due > st.now), runs: st.runs.concat(due.map(|w| w.run)) }
}

# The timers due now, each replied with the time, in the order they were set.
fire_timers : State(s) -> State(s)
fire_timers = |st| {
	due = st.timers.keep_if(|t| t.due <= st.now)
	due.fold({ ..st, timers: st.timers.keep_if(|t| t.due > st.now) }, |s1, t| rehost(s1, TestHost.reply(s1.host, (t.reply)(time_payload(s1.now)), t.block)))
}

# ---------------------------------------------------------------- effects

time_payload : U64 -> Ctx.Payload
time_payload = |now| { status: 200, headers: [], body: [], time: now.to_i64_wrap(), value: "" }

# What a request gets: a staged response, or a rejection. The last stub for a
# URL wins; `stub-http-reject` names that stub's label, or the URL itself.
Answer : [Respond({ status : U16, headers : List({ name : Str, value : Str }), body : Str }), Reject([Network, Timeout])]

stub_for : List(Step), Str -> Try(Answer, [NoStub])
stub_for = |stubs, url| {
	var $found = Err(NoStub)
	var $label = url
	for s in stubs {
		match s {
			StubHttp(x) if x.url == url => {
				$found = Ok(Respond({ status: x.status.to_u16_wrap(), headers: x.headers, body: x.body }))
				$label = x.label
			}
			StubHttpReject(x) if x.label == $label or x.label == url => {
				$found = Ok(Reject(x.kind))
			}
			_ => {}
		}
	}
	$found
}

# A response as a stub gives it: status 0 a network error, 1 a timeout.
http_payload : Answer, U64 -> Ctx.Payload
http_payload = |answer, now|
	match answer {
		Respond(r) => { status: r.status, headers: r.headers, body: r.body.to_utf8(), time: now.to_i64_wrap(), value: "" }
		Reject(Network) => { status: 0, headers: [], body: [], time: now.to_i64_wrap(), value: "" }
		Reject(Timeout) => { status: 1, headers: [], body: [], time: now.to_i64_wrap(), value: "" }
	}

# A digest: from a stub with the URL `DIGEST` (its body), else SHA-256 of the
# bytes (the one hash Roc has built in; other algorithms give no bytes, as a
# failed digest) (docs/BOINK_SPECS.md 16.10 Q2).
digest : List(Step), Str, List(U8) -> List(U8)
digest = |stubs, alg, bytes|
	match stub_for(stubs, "DIGEST") {
		Ok(Respond(r)) => r.body.to_utf8()
		_ => if (alg == "SHA-256") Crypto.SHA256.hash(bytes).to_bytes() else []
	}

# The answer to a `Call` effect, at once (`TestHost.call_op` names the kinds): the URL
# is the location; a digest is `digest`'s; storage reads and writes the spec-local store;
# a picked file is one the `files` or `drop` step gave (a save is recorded, as every
# runner in spec mode: it goes to its suggested name); any other kind answers 4.
call_answer : State(s), U32, U64, Str, List(U8) -> (State(s), Ctx.Payload)
call_answer = |st, kind, num, text, bytes| {
	# `time` 0, as the web host (it answers a `Call` with no number).
	ok = time_payload(0)
	no = { ..ok, status: 4 }
	file = st.files.find_first(|f| f.id.to_u64() == num)
	match TestHost.call_op(kind, num, text, bytes) {
		CurrentUrl => (st, { ..ok, value: st.location })
		Digest(alg, b) => (st, { ..ok, body: digest(st.stubs, alg, b) })
		DigestFile(alg, _) =>
			match file {
				Ok(f) => (st, { ..ok, body: digest(st.stubs, alg, f.bytes) })
				Err(_) => (st, no)
			}
		StoredGet(which, key) =>
			match stored_in(st, which).get(key) {
				Ok(v) => (st, { ..ok, value: v })
				Err(_) => (st, { ..ok, status: 7 })
			}
		StoredSet(which, key, v) => (with_stored(st, which, stored_in(st, which).insert(key, v)), ok)
		StoredGetBytes(which, key) =>
			match stored_in(st, which).get(key) {
				Ok(v) =>
					match b64_decode(v) {
						Ok(raw) => (st, { ..ok, body: raw })
						Err(_) => (st, { ..ok, status: 6, value: "not base64" })
					}
				Err(_) => (st, { ..ok, status: 7 })
			}
		StoredSetBytes(which, key, raw) => (with_stored(st, which, stored_in(st, which).insert(key, b64_encode(raw))), ok)
		StoredRemove(which, key) => (with_stored(st, which, stored_in(st, which).remove(key)), ok)
		StoredKeys(which) => (st, { ..ok, body: Str.join_with(sorted(stored_in(st, which).keys()), "\n").to_utf8() })
		StoredClear(which) => (with_stored(st, which, Dict.empty()), ok)
		# Durable storage is granted (`time` 1); a lock is taken at once (the lock table of
		# `io.exclusive!` is a task's, `io_answer`).
		StoredDurable => (st, { ..ok, time: 1 })
		StoredLock(_) => (st, { ..ok, time: 1 })
		StoredUnlock(_) => (st, ok)
		ReadFile(_) =>
			match file {
				Ok(f) => (st, { ..ok, body: f.bytes })
				Err(_) => (st, no)
			}
		ReadRange(_, from, len) =>
			match file {
				Ok(f) => (st, { ..ok, body: f.bytes.sublist({ start: from, len }) })
				Err(_) => (st, no)
			}
		SaveFile(name, b) => ({ ..st, saved: st.saved.append({ name, bytes: b }) }, { ..ok, value: name })
		SaveCopy(_, name) =>
			match file {
				Ok(f) => ({ ..st, saved: st.saved.append({ name, bytes: f.bytes }) }, { ..ok, value: name })
				Err(_) => (st, no)
			}
		ReleaseFile(_) =>
			match file {
				Ok(_) => ({ ..st, files: st.files.keep_if(|f| f.id.to_u64() != num) }, ok)
				Err(_) => (st, no)
			}
		FileUrl(_) =>
			match file {
				Ok(f) => (st, { ..ok, value: "file://<spec>/${f.name}" })
				Err(_) => (st, no)
			}
		Other(_, _, _, _) => (st, no)
	}
}

# The store of an area (text; a bytes value is its base64, as the web host's `localStorage`).
stored_in : State(s), [Local, Session] -> Dict(Str, Str)
stored_in = |st, which|
	match which {
		Local => st.storage
		Session => st.session
	}

with_stored : State(s), [Local, Session], Dict(Str, Str) -> State(s)
with_stored = |st, which, store|
	match which {
		Local => { ..st, storage: store }
		Session => { ..st, session: store }
	}

b64_alphabet : List(U8)
b64_alphabet = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/".to_utf8()

# Standard padded base64 (test code: the hosts do it for the apps).
b64_encode : List(U8) -> Str
b64_encode = |raw| {
	var $out = []
	var $i = 0.U64
	while $i < raw.len() {
		left = raw.len() - $i
		n = (raw.get($i) ?? 0).to_u32() * 65536 + (raw.get($i + 1) ?? 0).to_u32() * 256 + (raw.get($i + 2) ?? 0).to_u32()
		sextet = |shift| b64_alphabet.get((n // shift % 64).to_u64()) ?? 0
		$out = $out.append(sextet(262144)).append(sextet(4096))
		$out = $out.append(if (left > 1) sextet(64) else 61)
		$out = $out.append(if (left > 2) sextet(1) else 61)
		$i = $i + 3
	}
	Str.from_utf8_lossy($out)
}

b64_val : U8 -> Try(U32, [BadBase64])
b64_val = |c| {
	if c >= 65 and c <= 90 {
		Ok((c - 65).to_u32())
	} else if c >= 97 and c <= 122 {
		Ok((c - 71).to_u32())
	} else if c >= 48 and c <= 57 {
		Ok((c + 4).to_u32())
	} else if c == 43 {
		Ok(62)
	} else if c == 47 {
		Ok(63)
	} else {
		Err(BadBase64)
	}
}

b64_decode : Str -> Try(List(U8), [BadBase64])
b64_decode = |src| {
	chars = src.to_utf8()
	n = chars.len()
	if n % 4 != 0 {
		return Err(BadBase64)
	}
	var $out = []
	var $i = 0.U64
	while $i < n {
		at = $i
		last = at + 4 == n
		val = |k| {
			ch = chars.get(at + k) ?? 0
			if ch == 61 and last and k >= 2 {
				Ok(0)
			} else {
				b64_val(ch)
			}
		}
		v = val(0)? * 262144 + val(1)? * 4096 + val(2)? * 64 + val(3)?
		pads = if last and (chars.get(at + 2) ?? 0) == 61 {
			2
		} else if last and (chars.get(at + 3) ?? 0) == 61 {
			1
		} else {
			0
		}
		$out = $out.append((v // 65536 % 256).to_u8_wrap())
		if pads < 2 {
			$out = $out.append((v // 256 % 256).to_u8_wrap())
		}
		if pads < 1 {
			$out = $out.append((v % 256).to_u8_wrap())
		}
		$i = $i + 4
	}
	Ok($out)
}

# Strings in byte order (storage keys).
sorted : List(Str) -> List(Str)
sorted = |xs| xs.sort_with(|a, b| byte_order(a.to_utf8(), b.to_utf8()))

byte_order : List(U8), List(U8) -> [Before, Same, After]
byte_order = |x, y| {
	var $i = 0.U64
	while $i < x.len() and $i < y.len() {
		a = x.get($i) ?? 0
		b = y.get($i) ?? 0
		if a < b {
			return Before
		}
		if a > b {
			return After
		}
		$i = $i + 1
	}
	if (x.len() < y.len()) Before else if (x.len() > y.len()) After else Same
}

# `files` and `drop`: the setup's files by name get handles (at most `max_files` live;
# the rest are refused) and the element gets them: a file button its `files` event, a
# drop zone (`drop`) its `files` event, a web file input its `change` with the first file.
# A drop on a file input is the web runner's (BOINK_SPECS 6.17): the input's `drop`
# handlers run first, then its `change` (no handler cancels a drop: runtime.js calls
# `preventDefault` only for `submit` and the key subscriptions).
pick : State(s), Step.Loc, List(Str), Bool -> Try(State(s), Stop(s))
pick = |st, loc, names, dropped| {
	(_, e) = actionable(st, loc)?
	want = if (dropped) ["drop-zone", "input"] else ["file-button", "input"]
	if !want.contains(e.tag) {
		return Err(Fail("${if (dropped) "drop" else "files"} needs ${Str.join_with(want.map(|w| "<${w}>"), " or ")}, got <${e.tag}>"))
	}
	var $st = st
	var $lines = []
	var $refused = 0.U64
	for n in names {
		f = st.setup_files.find_first(|x| x.name == n) ? |_| Fail("no file \"${n}\" in the setup")
		if $st.files.len() >= max_files {
			$refused = $refused + 1
		} else {
			id = $st.next_file
			bytes = f.text.to_utf8()
			$st = { ..$st, files: $st.files.append({ id, name: f.name, mime: f.mime, bytes }), next_file: id + 1 }
			$lines = $lines.append("${id.to_str()}\t${bytes.len().to_str()}\t${f.mime}\t${f.name}")
		}
	}
	if e.tag == "input" {
		st1 = if (dropped) event_with($st, e.node, "drop", "")? else $st
		event_with(st1, e.node, "change", $lines.first() ?? "")
	} else {
		event_with($st, e.node, "files", Str.join_with([$refused.to_str()].concat($lines), "\n"))
	}
}

# Take what handlers sent, in send order (docs/BOINK_SPECS.md 16.5): a timer waits for `advance` (a key replaces the timer
# with that key; 0 ms, `now!`, is answered now with the virtual clock); the
# URL and digests are answered now; tasks run after the step; a cancel drops
# the timer with its key; port sends go to the outbox, and a command on `boink.nav` moves the
# location and queues the host's event (`nav_command`); a log line is kept. Dialogs, focus requests (7, 8, 9) and edit reports (10)
# are not modeled.
absorb : State(s), List(TestHost.Sent(s)) -> State(s)
absorb = |st, sent|
	sent.fold(
		st,
		|s1, x|
			match x {
				Sent(Reply(Timer(key, ms), reply), block) =>
					if ms == 0 {
						rehost(s1, TestHost.reply(s1.host, reply(time_payload(s1.now)), block))
					} else {
						kept = if (key == "") s1.timers else s1.timers.keep_if(|t| t.key != key)
						{ ..s1, timers: kept.append({ key, due: s1.now + ms, reply, block }) }
					}
				Sent(Reply(Call(kind, num, text, bytes), reply), block) => {
					(s2, payload) = call_answer(s1, kind, num, text, bytes)
					rehost(s2, TestHost.reply(s2.host, reply(payload), block))
				}
				Sent(Task(task), block) => { ..s1, runs: s1.runs.append({ task, block, log: [], wrote: 0 }) }
				Said(1, key, _) => { ..s1, timers: s1.timers.keep_if(|t| t.key != key) }
				Said(2, msg, _) => { ..s1, log: s1.log.append(msg) }
				# `ctx.scroll_to!` (kind 3): a host with no layout moves the slice of the lazy each.
				Said(3, selector, target) => rehost(s1, TestHost.scroll_to(s1.host, selector, target))
				Said(6, port, value) => {
					noted = { ..s1, outbox: s1.outbox.append({ port, value }) }
					if (port == "boink.nav") nav_command(noted, value) else noted
				}
				Said(_, _, _) => s1
			},
	)

# `run-effect N`: request N (in send order) gets its stub.
run_effect : State(s), U64 -> Try(State(s), Stop(s))
run_effect = |st, n|
	match st.requests.get(n - 1) {
		Err(_) => Err(Fail("no effect ${n.to_str()}: ${st.requests.len().to_str()} sent"))
		Ok(r) if r.done => Err(Fail("effect ${n.to_str()} (${r.method} ${r.url}) already ran"))
		Ok(r) =>
			match stub_for(st.stubs, r.url) {
				Err(NoStub) => Err(Fail("no stub for ${r.method} ${r.url}"))
				Ok(answer) => {
					host = TestHost.reply(st.host, (r.reply)(http_payload(answer, st.now)), r.block)
					Ok(rehost({ ..st, requests: st.requests.set(n - 1, { ..r, done: Bool.True }) ?? st.requests }, host))
				}
			}
	}

# Whether a request is the one `expect-request` describes: the URL and the method exactly, each
# header (its name in any case, its value exactly) among the request's, the body when given.
request_matches : { url : Str, method : Str, headers : List({ name : Str, value : Str }), body : [Any, Is(Str)], count : U64 }, SentReq -> Bool
request_matches = |want, r|
	r.url == want.url
		and r.method == want.method
		and want.headers.all(|h| r.headers.any(|g| g.name.with_ascii_lowercased() == h.name.with_ascii_lowercased() and g.value == h.value))
		and match want.body {
			Any => Bool.True
			Is(b) => r.body == b
		}

# Run `f` (one step) until it ends: each handler with a Ctx it reaches runs once
# with a recording Ctx, and the step runs again from `st` with that handler's
# model (`TestHost.dispatch_given`). The step is pure, so the replay reaches the
# same handler with the same model; the sends are taken right after each call.
settle! : Native.Cell(s), State(s), (State(s) -> Try(State(s), Stop(s))) => Try(State(s), Str)
settle! = |cell, st, f| {
	var $given = []
	while $given.len() <= max_calls {
		match f({ ..st, given: $given, used: 0 }) {
			Ok(done) => return Ok({ ..done, given: [], used: 0 })
			Err(Fail(why)) => return Err(why)
			Err(Halt(call)) => {
				ctx = TestHost.recorder(cell.record!, access_of(cell, call.block), call.block)
				model = (call.act)(call.model, call.env, 0, call.ev, ctx)
				$given = $given.append({ model, sent: (cell.drain!)({}) })
			}
		}
	}
	Err("more than ${max_calls.to_str()} handlers with a Ctx in one step")
}

# The persist task nodes mounted whose start no step has called yet (by node and label: a node
# that mounts again has a new identity, and a new change a new label).
unstarted : State(s) -> List({ node : U64, label : Str, act : Ctx.Act(s), env : List(U64) })
unstarted = |st| TestHost.task_starts(st.host).keep_if(|t| is_persist(t.label) and !st.started.contains((t.node, t.label)))

is_persist : Str -> Bool
is_persist = |label| label.starts_with("persist ")

# Run the started tasks to their end, in order; a task's own starts run after it. The events the
# host answers navigation commands with (`pending`) are delivered to the port `boink.nav` after
# the tasks, each as its own step (a handler of it may send more commands).
# A task gets the spec's staged answers (`await_of`); its writes go through the
# cell (`access_of`); its deferred writes apply when it ends, last first, then
# its end write.
run_tasks! : Native.Cell(s), State(s) => Try(State(s), Str)
run_tasks! = |cell, st| {
	var $st = st
	var $n = 0.U64
	while !$st.runs.is_empty() or !$st.pending.is_empty() or !unstarted($st).is_empty() or !js_new_subs($st).is_empty() {
		if $n >= max_calls {
			return Err("more than ${max_calls.to_str()} tasks and navigations after one step")
		}
		$n = $n + 1
		match $st.runs {
			[] if !js_new_subs($st).is_empty() => {
				match js_new_subs($st) {
					[sub, ..] => {
						(st1, event) = js_start_sub($st, sub)
						$st = match event {
							Ok(e) => settle!(cell, st1, |s| fire(s, sub.node, "js", e))?
							Err(NoEvent) => st1
						}
					}
					[] => {}
				}
			}
			[] => {
				match unstarted($st) {
					# A task node of `View.persist`, as a host starts it when the node mounts (a handler that
					# sends replies only): its sends go the way a handler's do.
					[a, ..] => {
						$st = { ..$st, started: $st.started.append((a.node, a.label)) }
						ctx = TestHost.recorder(cell.record!, access_of(cell, TestHost.root), TestHost.root)
						_ = (a.act)(TestHost.model($st.host), a.env, 0, "", ctx)
						$st = absorb($st, (cell.drain!)({}))
					}
					[] =>
						match $st.pending {
							[event, .. as later] => {
								$st = settle!(cell, { ..$st, pending: later }, |s| nav_fire(s, event))?
							}
							[] => {}
						}
				}
			}
			[r, .. as rest] => {
				now = { ..$st, runs: rest }
				(cell.hold!)({ host: now.host, defer: [], port_calls: now.port_calls, writers: [], sent: [], log: [], wrote: 0, skip: r.wrote, blocked: Not, js: now.js })
				end = (r.task)(await_of(cell, now, r.log))
				held = (cell.release!)({})
				match held.js.unanswered {
					Ok(name) => return Err("${name} was called and the spec has no answer-js for it")
					Err(None) => {}
				}
				seen = { ..now, port_calls: held.port_calls, js: held.js, writers: now.writers.concat(held.writers), sent: now.sent.concat(held.sent) }
				$st = match held.blocked {
					# The run waits for a stub's `:after`: what it wrote before stays, the rest of it (and its end) is run again at the time.
					Until(due) => absorb(rehost({ ..seen, waiting: seen.waiting.append({ run: { ..r, log: held.log, wrote: held.wrote }, due }) }, held.host), (cell.drain!)({}))
					OnStream(stream) => absorb(rehost({ ..seen, parked: seen.parked.append({ run: { ..r, log: held.log, wrote: held.wrote }, stream }) }, held.host), (cell.drain!)({}))
					Not => {
						deferred = held.defer.rev().fold(held.host, |h, d| TestHost.reply(h, d, r.block))
						ended = { ..seen, js: js_close(seen.js, held.log) }
						absorb(rehost(ended, TestHost.reply(deferred, end, r.block)), (cell.drain!)({}))
					}
				}
			}
		}
	}
	Ok(js_prune($st))
}

# The recording Ctx's `access!` for a task of `block`: mode 0 writes now, 1
# keeps the write for the task's end, 2 reads; the high bits name the writer
# (docs/BOINK_TASK_WRITES.md). Gives the model and the block's env now.
access_of : Native.Cell(s), TestHost.Block -> (U32, Out.Reply(s) => (s, List(U64)))
access_of = |cell, block|
	|mode, r| {
		held = (cell.release!)({})
		kind = U32.bitwise_and(mode, 255)
		writer = (mode // 256).to_u64()
		next = match held.blocked {
			# A run that waits writes nothing more: it runs again from its start.
			Until(_) | OnStream(_) => held
			Not =>
				if kind == 0 and held.wrote < held.skip {
					# A write of the run before: made already.
					{ ..held, wrote: held.wrote + 1 }
				} else if kind == 0 {
					{ ..held, host: TestHost.reply(held.host, r, block), writers: held.writers.append(writer), wrote: held.wrote + 1 }
				} else if kind == 1 {
					{ ..held, defer: held.defer.append(r), writers: held.writers.append(writer) }
				} else {
					held
				}
		}
		(cell.hold!)(next)
		(TestHost.model(next.host), TestHost.env_of(next.host, block) ?? [])
	}

# The `Await` of a task: the spec's staged answers (docs/BOINK_SPECS.md 16.5).
# Kind 1 a request by URL from the stubs, 2 sleep at once (16.10 Q3), 3 and 4
# digests, 5 the virtual clock, 6 the location, 7 the next `answer-port`;
# 100 + k the `Io` kinds, packed as `Io.of_task` reads them, with
# `Io.scripted`'s answers (0: scripted, so `pf.Task` runs children in order;
# 13: canceled, so a `when!` that is not true at once ends the task).
await_of : Native.Cell(s), State(s), List(LogEntry) -> Await
await_of = |cell, st, replay|
	Await.new(
		|kind, num, a, b, c| {
			held = (cell.release!)({})
			match held.blocked {
				Until(_) | OnStream(_) => {
					(cell.hold!)(held)
					canceled_answer(kind)
				}
				Not =>
					match replay.get(held.log.len()) {
						Ok(e) => {
							(cell.hold!)({ ..held, log: held.log.append(e) })
							e.ans
						}
						Err(_) => {
							(cell.hold!)(held)
							fresh_wait!(cell, st, kind, num, a, b, c)
						}
					}
			}
		},
	)

# What a run gets after it must wait for a stub: canceled, and the run is run again.
canceled_answer : U32 -> { status : U16, body : List(U8) }
canceled_answer = |kind| if (kind >= 100) pack(2, 0, "", []) else { status: 0, body: [] }

# A wait the run has not made before. A request (kind 1, `Io` 1 and the open of a transfer, 105) is
# written down for `expect-request`; one whose stub has `:after` (a stream's chunk, `:every`)
# blocks the run until that time, and its answer is the log's for the run again.
fresh_wait! : Native.Cell(s), State(s), U32, U64, Str, Str, List(U8) => { status : U16, body : List(U8) }
fresh_wait! = |cell, st, kind, num, a, b, c| {
	# `Io` kinds 230 to 234, the JS effects.
	if kind >= 330 and kind <= 334 {
		return js_wait!(cell, kind, num, a)
	}
	req = request_of(kind, a, b, c)
	# The lock a take (kind 178) names stands in the entry's `url`: `lock_wait` reads it back.
	url = match req {
		Ok(r) => r.url
		Err(_) => if (kind == 178) a else ""
	}
	before = (cell.release!)({})
	(cell.hold!)(before)
	(ans, delay) = match lock_wait(before.log, kind, num, url) {
		Ok(got) => (got, 0)
		Err(_) =>
			match stream_wait(st, before.log, kind, num, url) {
				Ok(got) => got
				Err(_) => (raw_wait!(cell, st, kind, a, b, c), request_delay(st.stubs, kind, url))
			}
	}
	held = (cell.release!)({})
	entry = { kind, num, url, ans }
	sent = match req {
		Ok(r) => held.sent.append(r)
		Err(_) => held.sent
	}
	if delay > 0 {
		(cell.hold!)({ ..held, sent, log: held.log.append(entry), blocked: Until(st.now + delay) })
		canceled_answer(kind)
	} else {
		(cell.hold!)({ ..held, sent, log: held.log.append(entry) })
		ans
	}
}

# The request a wait makes, if it is one: kind 1 (method, URL, body), `Io` 1 and 105 (the text is
# `METHOD URL` and a line `name<TAB>value` for each header, the host's own `boink-` ones too).
request_of : U32, Str, Str, List(U8) -> Try(SentReq, [None])
request_of = |kind, a, b, c|
	if kind == 1 {
		Ok({ method: a, url: b, headers: [], body: Str.from_utf8(c) ?? "" })
	} else if kind == 101 or kind == 205 {
		lines = a.split_on("\n")
		first = lines.first() ?? ""
		(method, url) = match first.split_first(" ") {
			Ok({ before, after }) => (before, after)
			Err(_) => ("GET", first)
		}
		headers = lines.drop_first(1).keep_oks(
			|l|
				match l.split_first("\t") {
					Ok({ before, after }) if !before.starts_with("boink-") => Ok({ name: before, value: after })
					_ => Err(None)
				},
		)
		Ok({ method, url, headers, body: Str.from_utf8(c) ?? "" })
	} else {
		Err(None)
	}

# The last stub for a URL (the one `stub_for` answers from).
stub_at : List(Step), Str -> Try({ status : U64, headers : List({ name : Str, value : Str }), body : Str, after : U64, chunks : List(Str), every : U64 }, [NoStub])
stub_at = |stubs, url| {
	var $found = Err(NoStub)
	for s in stubs {
		match s {
			StubHttp(x) if x.url == url => {
				$found = Ok({ status: x.status, headers: x.headers, body: x.body, after: x.after, chunks: x.chunks, every: x.every })
			}
			_ => {}
		}
	}
	$found
}

# How long a request waits (the stub's `:after`): of a request, not of a stream's reads.
request_delay : List(Step), U32, Str -> U64
request_delay = |stubs, kind, url|
	if kind == 1 or kind == 101 {
		match stub_at(stubs, url) {
			Ok(x) => x.after
			Err(_) => 0
		}
	} else {
		0
	}

# `Io` kinds 105 and 106 (an `Http.open!` transfer): the open gives the transfer's number (the opens before it
# in this run, plus one); each read gives the next event of the stub for the URL it was opened
# on: its head (after `:after`), its chunks (each `:every` after the one before; a stub with no
# `:chunks` has its body for one), then the end. A rejected stub gives the failure.
stream_wait : State(s), List(LogEntry), U32, U64, Str -> Try(({ status : U16, body : List(U8) }, U64), [NotStream])
stream_wait = |st, log, kind, num, url|
	if kind == 205 {
		id = log.count_if(|e| e.kind == 205) + 1
		match stub_for(st.stubs, url) {
			Ok(_) => Ok((pack(200, id, "", []), 0))
			Err(_) => Ok((pack(0, 0, "no stub for ${url}", []), 0))
		}
	} else if kind == 206 {
		open_url = log.keep_if(|e| e.kind == 205).map(|e| e.url).get(num - 1) ?? ""
		k = log.count_if(|e| e.kind == 206 and e.num == num)
		# After `cancel!` (kind 109) a read gives the end.
		canceled = log.any(|e| e.kind == 209 and e.num == num)
		match (stub_for(st.stubs, open_url), stub_at(st.stubs, open_url)) {
			_ if canceled => Ok((pack(200, 4, "", []), 0))
			(Ok(Reject(Timeout)), _) => Ok((pack(1, 0, "", []), 0))
			(Ok(Reject(Network)), _) => Ok((pack(0, 0, "rejected", []), 0))
			(_, Ok(x)) => {
				chunks = if (x.chunks.is_empty() and x.body != "") [x.body] else x.chunks
				head = "${x.status.to_str()}\n${Str.join_with(x.headers.map(|h| "${h.name}\t${h.value}"), "\n")}"
				if k == 0 {
					Ok((pack(200, 2, head, []), x.after))
				} else {
					match chunks.get(k - 1) {
						Ok(chunk) => Ok((pack(200, 3, "", chunk.to_utf8()), x.every))
						Err(_) => Ok((pack(200, 4, "", []), 0))
					}
				}
			}
			_ => Ok((pack(0, 0, "no stub for ${open_url}", []), 0))
		}
	} else {
		Err(NotStream)
	}

# `Io` kinds 178 and 179 (`io.exclusive!`): a run is one task, so its locks are its own. A take
# of a name the run holds already is the nested case the host reports at once (6); any other take
# is granted (a run has no other holder to wait for) with the next hold number; a release of a hold
# the run has gives 200, any other number 4. A hold ends with the run (its log is gone with it).
lock_wait : List(LogEntry), U32, U64, Str -> Try({ status : U16, body : List(U8) }, [NotLock])
lock_wait = |log, kind, num, name|
	if kind == 178 {
		held = live_holds(log)
		if held.any(|h| h.name == name) {
			Ok(pack(6, 0, "exclusive: already held by this task", []))
		} else {
			Ok(pack(200, log.count_if(|e| e.kind == 178).to_u64() + 1, "", []))
		}
	} else if kind == 179 {
		Ok(pack(if (live_holds(log).any(|h| h.id == num)) 200 else 4, 0, "", []))
	} else {
		Err(NotLock)
	}

# The locks a run holds: each granted take (kind 178) by its number, not yet released (179).
live_holds : List(LogEntry) -> List({ id : U64, name : Str })
live_holds = |log| {
	var $n = 0.U64
	var $out = []
	for e in log {
		if e.kind == 178 {
			$n = $n + 1
			if e.ans.status == 200 {
				$out = $out.append({ id: $n, name: e.url })
			}
		} else if e.kind == 179 {
			$out = $out.keep_if(|h| h.id != e.num)
		}
	}
	$out
}

# One wait that is not a stream's: kind 1 a request by URL from the stubs, 2 sleep at once
# (16.10 Q3), 3 and 4 digests, 5 the virtual clock, 6 the location, 7 the next `answer-port`;
# 100 + k the `Io` kinds, packed as `Io.of_task` reads them, with `Io.scripted`'s answers (0:
# scripted, so `pf.Task` runs children in order; 13: canceled, so a `when!` that is not true at
# once ends the task).
raw_wait! : Native.Cell(s), State(s), U32, Str, Str, List(U8) => { status : U16, body : List(U8) }
raw_wait! = |cell, st, kind, a, b, c|
	if kind == 1 {
		match stub_for(st.stubs, b) {
			Ok(answer) => {
				p = http_payload(answer, st.now)
				{ status: p.status, body: p.body }
			}
			Err(_) => { status: 0, body: [] }
		}
	} else if kind == 2 {
		{ status: 200, body: [] }
	} else if kind == 3 or kind == 4 {
		{ status: 200, body: digest(st.stubs, a, c) }
	} else if kind == 5 {
		{ status: 200, body: st.now.to_str().to_utf8() }
	} else if kind == 6 {
		{ status: 200, body: st.location.to_utf8() }
	} else if kind == 7 {
		held = (cell.release!)({})
		k = held.port_calls + 1
		(cell.hold!)({ ..held, port_calls: k })
		match st.port_answers.find_last(|x| x.occurrence == k) {
			Ok({ answer: Reply(json), occurrence: _ }) => { status: 200, body: json.to_utf8() }
			_ => { status: 0, body: [] }
		}
	} else {
		io_answer(st, kind - 100, a, c)
	}

# An `Io` operation of a task, packed: body, text, number (8 bytes) and text length (4 bytes), little endian.
io_answer : State(s), U32, Str, List(U8) -> { status : U16, body : List(U8) }
io_answer = |st, kind, text, _|
	if kind == 0 {
		pack(7, 0, "", [])
	} else if kind == 1 {
		first = text.split_on("\n").first() ?? ""
		url = match first.split_first(" ") {
			Ok({ before: _, after }) => after
			Err(_) => first
		}
		match stub_for(st.stubs, url) {
			Ok(Respond(r)) => pack(r.status, 0, Str.join_with(r.headers.map(|h| "${h.name}\t${h.value}"), "\n"), r.body.to_utf8())
			Ok(Reject(Timeout)) => pack(1, 0, "", [])
			Ok(Reject(Network)) => pack(0, 0, "rejected", [])
			Err(_) => pack(0, 0, "no stub for ${first}", [])
		}
	} else if kind == 5 {
		pack(200, st.now, "", [])
	} else if kind == 10 {
		pack(0, 0, "", [])
	} else if kind == 13 {
		pack(2, 0, "", [])
	} else if kind == 70 or kind == 74 {
		# A task's storage is not modeled: nothing is stored.
		pack(7, 0, "", [])
	} else if kind == 77 {
		pack(200, 1, "", [])
	} else {
		pack(200, 0, "", [])
	}

pack : U16, U64, Str, List(U8) -> { status : U16, body : List(U8) }
pack = |status, num, text, body| {
	t = text.to_utf8()
	{ status, body: body.concat(t).concat(le(num, 8)).concat(le(t.len(), 4)) }
}

le : U64, U64 -> List(U8)
le = |n, width| {
	var $out = []
	var $v = n
	while $out.len() < width {
		$out = $out.append(($v % 256).to_u8_wrap())
		$v = $v // 256
	}
	$out
}

# ---------------------------------------------------------------- JS effects

# The host of core `Js`: the staged answers in order, the calls (and stream starts) made, the
# streams of tasks, the streams of `<boink:listen>` (by node and argument, so a change of the
# argument is a new one), and the first call that found no answer.
JsHost : {
	answers : List({ name : Str, answer : [Reply(Str), Fail(Str), Throw(Str), Hold, Handle] }),
	calls : List({ name : Str, input : Str }),
	handles : U64,
	opened : U64,
	streams : List(JsStream),
	subs : List(JsSub),
	unanswered : Try(Str, [None]),
}

# A stream of a task and what `next!` reads of it; an end or a failure stays last.
JsStream : { id : U64, name : Str, queue : List({ status : U16, text : Str }) }

JsSub : { node : U64, arg : Str, name : Str, live : Bool }

js_none : JsHost
js_none = { answers: [], calls: [], handles: 0, opened: 0, streams: [], subs: [], unanswered: Err(None) }

js_open : JsStream -> Bool
js_open = |stream| stream.queue.all(|x| x.status == 200)

# The name and the input of the text of kinds 230 and 232 (`boink:core.Js\tNAME\nJSON`).
js_call_of : Str -> { name : Str, input : Str }
js_call_of = |text| {
	rest = text.drop_prefix("boink:core.Js\t")
	match rest.split_first("\n") {
		Ok({ before, after }) => { name: before, input: after }
		Err(_) => { name: rest, input: "" }
	}
}

# Record a call and take its staged answer, the first of its name.
js_take : JsHost, Str -> (JsHost, Str, Try([Reply(Str), Fail(Str), Throw(Str), Hold, Handle], [NoAnswer]))
js_take = |js, text| {
	call = js_call_of(text)
	noted = { ..js, calls: js.calls.append(call) }
	var $i = 0
	while $i < js.answers.len() {
		match js.answers.get($i) {
			Ok(x) if x.name == call.name => return ({ ..noted, answers: js.answers.drop_at($i) }, call.name, Ok(x.answer))
			_ => {}
		}
		$i = $i + 1
	}
	(noted, call.name, Err(NoAnswer))
}

# One wait of kinds 330 to 334 (`Io` 230 to 234): its answer, or the stream the run waits for.
js_answer : JsHost, U32, U64, Str -> (JsHost, [Answered({ status : U16, num : U64, text : Str }), Park(U64)])
js_answer = |js, kind, num, text| {
	answered = |status, n, t| Answered({ status, num: n, text: t })
	if kind == 330 {
		(js1, name, staged) = js_take(js, text)
		match staged {
			Ok(Reply(json)) => (js1, answered(200, 0, json))
			Ok(Fail(json)) => (js1, answered(6, 0, json))
			Ok(Throw(message)) => (js1, answered(7, 0, message))
			Ok(Handle) => ({ ..js1, handles: js1.handles + 1 }, answered(200, 0, "{\"boink_handle\":${(js1.handles + 1).to_str()}}"))
			Ok(Hold) => (js1, Park(0))
			Err(NoAnswer) => ({ ..js1, unanswered: Ok(name) }, Park(0))
		}
	} else if kind == 332 {
		(js1, name, staged) = js_take(js, text)
		match staged {
			Ok(Fail(json)) => (js1, answered(6, 0, json))
			Ok(Throw(message)) => (js1, answered(7, 0, message))
			Ok(Hold) => (js1, Park(0))
			# `ok` and `handle` start it, and no answer too: `emit-js` drives a stream.
			_ => {
				id = js1.opened + 1
				({ ..js1, opened: id, streams: js1.streams.append({ id, name, queue: [] }) }, answered(200, id, ""))
			}
		}
	} else if kind == 333 {
		match js.streams.find_first(|x| x.id == num) {
			Ok(stream) =>
				match stream.queue {
					[first, ..] if first.status == 200 => {
						streams = js.streams.map(|x| if (x.id == num) { ..x, queue: x.queue.drop_first(1) } else x)
						({ ..js, streams }, answered(200, 0, first.text))
					}
					[last, ..] => (js, answered(last.status, 0, last.text))
					[] => (js, Park(num))
				}
			Err(_) => (js, answered(4, 0, "listener ${num.to_str()}"))
		}
	} else if kind == 334 {
		({ ..js, streams: js.streams.keep_if(|x| x.id != num) }, answered(200, 0, ""))
	} else {
		# 331, free a handle: the runner keeps no JS objects.
		(js, answered(200, 0, ""))
	}
}

js_wait! : Native.Cell(s), U32, U64, Str => { status : U16, body : List(U8) }
js_wait! = |cell, kind, num, text| {
	held = (cell.release!)({})
	(js, got) = js_answer(held.js, kind, num, text)
	match got {
		Answered(a) => {
			ans = pack(a.status, a.num, a.text, [])
			# The entry of a start keeps the stream's number, which `js_close` stops.
			entry = { kind, num: if (kind == 332) a.num else num, url: "", ans }
			(cell.hold!)({ ..held, js, log: held.log.append(entry) })
			ans
		}
		Park(stream) => {
			(cell.hold!)({ ..held, js, blocked: OnStream(stream) })
			canceled_answer(kind)
		}
	}
}

# A task ended: the streams it started stop with its scope.
js_close : JsHost, List(LogEntry) -> JsHost
js_close = |js, log| {
	ids = log.keep_if(|e| e.kind == 332 and e.ans.status == 200).map(|e| e.num)
	{ ..js, streams: js.streams.keep_if(|x| !ids.contains(x.id)) }
}

# A block that went takes its parked runs and their streams, and the streams of
# `<boink:listen>` that are no longer mounted go.
js_prune : State(s) -> State(s)
js_prune = |st| {
	gone = |p| TestHost.env_of(st.host, p.run.block).is_err()
	mounted = js_mounted(st)
	js = st.parked.keep_if(gone).fold(st.js, |acc, p| js_close(acc, p.run.log))
	still = js.subs.keep_if(|x| mounted.any(|m| m.node == x.node and m.arg == x.arg))
	{ ..st, parked: st.parked.drop_if(gone), js: { ..js, subs: still } }
}

js_mounted : State(s) -> List({ node : U64, arg : Str })
js_mounted = |st| Dom.of(st.host).subscriptions().keep_if(|x| x.kind == "js").map(|x| { node: x.node, arg: x.arg })

# The mounted `<boink:listen>` streams that have not started.
js_new_subs : State(s) -> List({ node : U64, arg : Str })
js_new_subs = |st| js_mounted(st).drop_if(|m| st.js.subs.any(|x| x.node == m.node and x.arg == m.arg))

# Start the stream of a `<boink:listen>`; a failed start gives the event that says so.
js_start_sub : State(s), { node : U64, arg : Str } -> (State(s), Try(Str, [NoEvent]))
js_start_sub = |st, sub| {
	(js, name, staged) = js_take(st.js, sub.arg)
	(live, event) = match staged {
		Ok(Fail(json)) => (Bool.False, Ok("f\t${json}"))
		Ok(Throw(message)) => (Bool.False, Ok("t\t${message}"))
		_ => (Bool.True, Err(NoEvent))
	}
	({ ..st, js: { ..js, subs: js.subs.append({ node: sub.node, arg: sub.arg, name, live }) } }, event)
}

# `emit-js`: the event on each running stream of the name. The tasks that wait for one of
# them run after the step.
js_emit : State(s), Str, [Value(Str), End, Fail(Str)] -> Try(State(s), Stop(s))
js_emit = |st, name, event| {
	(status, text, sub_event) = match event {
		Value(json) => (200.U16, json, "v\t${json}")
		End => (8, "", "e\t")
		Fail(json) => (6, json, "f\t${json}")
	}
	ids = st.js.streams.keep_if(|x| x.name == name and js_open(x)).map(|x| x.id)
	heard = st.js.subs.keep_if(|x| x.name == name and x.live)
	if ids.is_empty() and heard.is_empty() {
		return Err(Fail("no stream of ${Emit.quote(name)} runs"))
	}
	streams = st.js.streams.map(|x| if (ids.contains(x.id)) { ..x, queue: x.queue.append({ status, text }) } else x)
	woken = st.parked.keep_if(|p| ids.contains(p.stream))
	var $st = { ..st, js: { ..st.js, streams }, parked: st.parked.drop_if(|p| ids.contains(p.stream)), runs: st.runs.concat(woken.map(|p| p.run)) }
	for sub in heard {
		$st = fire($st, sub.node, "js", sub_event)?
		if status != 200 {
			over = $st.js.subs.map(|x| if (x.node == sub.node and x.arg == sub.arg) { ..x, live: Bool.False } else x)
			$st = { ..$st, js: { ..$st.js, subs: over } }
		}
	}
	Ok($st)
}

# `emit-component`: what `send({ NAME: JSON })` of each `<Component>` fires, the `js` event of
# its binds and the `js-NAME` event of a handler (js.js `#send`).
emit_component : State(s), Str, Str, Str -> Try(State(s), Stop(s))
emit_component = |st, component, name, json| {
	nodes = Dom.find(Dom.of(st.host), Css("[data-js]"))
		.keep_if(|e| (Dom.attr(e, "data-js") ?? "").ends_with("/${component}.js"))
		.map(|e| e.node)
	if nodes.is_empty() {
		return Err(Fail("no <${component}> is on the page"))
	}
	var $st = st
	for node in nodes {
		$st = fire($st, node, "js", "${name} ${json}")?
		$st = fire($st, node, "js-${Str.join_with(name.split_on("_"), "-")}", json)?
	}
	Ok($st)
}

# ---------------------------------------------------------------- steps

expect_true : Bool, Str -> Try({}, [Fail(Str)])
expect_true = |ok, why| if (ok) Ok({}) else Err(Fail(why))

show_list : List(Str) -> Str
show_list = |xs| "[${Str.join_with(xs.map(Emit.quote), " ")}]"

# The element a check reads (no visibility needed).
read : State(s), Step.Loc -> Try((Dom, Dom.Elem), Stop(s))
read = |st, loc| {
	d = Dom.of(st.host)
	e = Dom.resolve(d, loc) ? Fail
	Ok((d, e))
}

step : State(s), Step -> Try(State(s), Stop(s))
step = |st, s|
	match s {
		Click(loc, o) => {
			(d, e) = actionable(st, loc)?
			pointer_click(st, d, e, o, if (o.clicks == 0) 1 else o.clicks)
		}
		ContextClick(loc, o) => {
			(d, e) = actionable(st, loc)?
			pointer_click(st, d, e, { ..o, button: Secondary }, 1)
		}
		LongPress(loc, ms) => {
			(d, e) = actionable(st, loc)?
			long_press(st, d, e, ms)
		}
		# As a browser: two clicks (the second one counts 2), then `dblclick`, each while the
		# element is still there.
		DblClick(loc) => {
			(d, e) = actionable(st, loc)?
			st1 = pointer_click(st, d, e, Step.ptr0, 1)?
			match again(st1, e.node) {
				Ok((d1, e1)) => {
					st2 = pointer_click(st1, d1, e1, Step.ptr0, 2)?
					match again(st2, e.node) {
						Ok(_) => event_at(st2, e.node, "dblclick")
						Err(_) => Ok(st2)
					}
				}
				Err(_) => Ok(st1)
			}
		}
		Fill(loc, text) => {
			(_, e) = actionable(st, loc)?
			if !(Dom.is_text_field(e) or Dom.has_attr(e, "contenteditable")) {
				return Err(Fail("fill needs a text field, textarea or contenteditable element, got <${e.tag}>"))
			}
			if Dom.has_attr(e, "readonly") {
				return Err(Fail("the field is read-only"))
			}
			st1 = move_focus(st, Ok(e.node))?
			match again(st1, e.node) {
				Ok((d1, e1)) => event_with(set_value(st1, d1, e1, text), e.node, "input", text)
				Err(_) => Err(Fail("the field went away when it got the focus"))
			}
		}
		Check(loc) => set_check(st, loc, Bool.True)
		Uncheck(loc) => set_check(st, loc, Bool.False)
		SelectOption(loc, want) => {
			(d, e) = actionable(st, loc)?
			if e.tag != "select" {
				return Err(Fail("select-option needs a <select>, got <${e.tag}>"))
			}
			options = Dom.descendants(d, e).keep_if(|o| o.tag == "option")
			match options.find_first(|o| option_value(o) == want or Dom.normalize(Dom.text(o)) == Dom.normalize(want)) {
				Ok(o) => {
					v = option_value(o)
					st1 = event_with(set_value(st, d, e, v), e.node, "input", v)?
					event_with(st1, e.node, "change", v)
				}
				Err(_) => Err(Fail("no option \"${want}\""))
			}
		}
		Press({ target: at, chord, code, composing, altgraph }) => press(st, at, chord, code, composing, altgraph)
		Focus(loc) => {
			(d, e) = read(st, loc)?
			if (Dom.focusable(d, e)) move_focus(st, Ok(e.node)) else Ok(st)
		}
		Blur(loc) => {
			(_, e) = read(st, loc)?
			if (st.focus == Ok(e.node)) move_focus(st, Err(NoFocus)) else Ok(st)
		}
		Submit(loc) => {
			(d, e) = read(st, loc)?
			match Dom.form_of(d, e) {
				Ok(f) => event_at(st, f.node, "submit")
				Err(_) => Err(Fail("the element is not in a form"))
			}
		}
		# A move the host makes (a link, Back, Forward) that a leave guard holds is not made: the
		# app gets `held` and the move waits for `proceed` (`nav_command`).
		Navigate(location) =>
			if nav_holds(st, location) {
				nav_fire({ ..st, nav_held: "push\n${location}" }, "held\npush\n${(nav_at(st) + 1).to_str()}\n${location}")
			} else {
				moved = { ..st, location, back: st.back.append(st.location), forward: [] }
				nav_fire(moved, "push\n${nav_at(moved).to_str()}\n${location}")
			}
		Back =>
			match st.back.last() {
				Ok(l) if nav_holds(st, l) => nav_fire({ ..st, nav_held: "go\n-1" }, "held\npop\n${(nav_at(st) - 1).to_str()}\n${l}")
				Ok(l) => {
					moved = { ..st, location: l, back: st.back.drop_last(1), forward: st.forward.append(st.location) }
					nav_fire(moved, "pop\n${nav_at(moved).to_str()}\n${l}")
				}
				Err(_) => Err(Fail("there is no page to go back to"))
			}
		Forward =>
			match st.forward.last() {
				Ok(l) if nav_holds(st, l) => nav_fire({ ..st, nav_held: "go\n1" }, "held\npop\n${(nav_at(st) + 1).to_str()}\n${l}")
				Ok(l) => {
					moved = { ..st, location: l, back: st.back.append(st.location), forward: st.forward.drop_last(1) }
					nav_fire(moved, "pop\n${nav_at(moved).to_str()}\n${l}")
				}
				Err(_) => Err(Fail("there is no page to go forward to"))
			}
		# The user closes the window: a mounted leave guard holds the close (the dialog's answer is
		# Cancel), and the app runs on; else the window would close (recorded; the run goes on).
		CloseWindow => Ok({ ..st, close_held: if (leave_levels(st).is_empty()) "none" else "close" })
		ExpectHeld(want) => {
			expect_true(st.close_held == want, "the close is ${Emit.quote(st.close_held)}")?
			Ok(st)
		}
		# A move: the hover chain (none for a finger, or while the pointer is captured), then the
		# `pointermove` of the pointer, at the element that captured it, else the target.
		PointerMove(loc, o) => {
			(d, e) = actionable(st, loc)?
			held = st.held.find_first(|h| h.id == ptr_id(o))
			captured = match held {
				Ok(h) => h.capture.is_ok()
				Err(_) => Bool.False
			}
			st1 = if (o.kind == Touch or captured) st else hover_to(st, d, e)?
			bits = match held {
				Ok(h) => h.bits
				Err(_) => 0
			}
			data = pointer_data(st1, o, { b: 0, bs: bits, cl: 0, p: ptr_pressure(o, if (bits != 0) 500 else 0), key: Bool.False, moved: Bool.True })
			event_with(st1, route(st1, o, e.node), "pointermove", data)
		}
		PointerDown(loc, o) => {
			(_, e) = actionable(st, loc)?
			pointer_down(st, o, e.node)
		}
		PointerUp(loc, o) => {
			(_, e) = actionable(st, loc)?
			pointer_end(st, o, e.node, "pointerup")
		}
		PointerCancel(loc, o) => {
			(_, e) = actionable(st, loc)?
			pointer_end(st, o, e.node, "pointercancel")
		}
		Wheel(loc, dy, o) => {
			(_, e) = actionable(st, loc)?
			event_with(st, e.node, "wheel", "5000 5000 0 ${(dy * 100).to_str()} 0 ${if (o.zoom) "1" else "0"} ${ptr_mods(o).to_str()}")
		}
		ExpectText(loc, want) => {
			(_, e) = read(st, loc)?
			got = Dom.normalize(Dom.text(e))
			expect_true(got == Dom.normalize(want), "got ${Emit.quote(got)}")?
			Ok(st)
		}
		ExpectValue(loc, want) => {
			(d, e) = read(st, loc)?
			got = value_of(st, d, e)
			expect_true(got == want, "got ${Emit.quote(got)}")?
			Ok(st)
		}
		ExpectVisible(loc) => {
			(d, e) = read(st, loc)?
			expect_true(Dom.visible(d, e), "the element is hidden")?
			Ok(st)
		}
		ExpectAbsent(loc) => {
			d = Dom.of(st.host)
			shown = Dom.find(d, loc.by).keep_if(|e| Dom.visible(d, e))
			left = match loc.nth {
				Unique => shown.len()
				Nth(k) => if (Dom.find(d, loc.by).get(k).map_ok(|e| Dom.visible(d, e)) ?? Bool.False) 1 else 0
			}
			expect_true(left == 0, "${left.to_str()} visible element(s) match")?
			Ok(st)
		}
		ExpectAttr({ target: loc, name, value }) => {
			(_, e) = read(st, loc)?
			match Dom.attr(e, name) {
				Ok(v) if v == value => Ok(st)
				Ok(v) => Err(Fail("${name} is ${Emit.quote(v)}"))
				Err(_) => Err(Fail("no attribute ${name}"))
			}
		}
		ExpectNoAttr({ target: loc, name }) => {
			(_, e) = read(st, loc)?
			match Dom.attr(e, name) {
				Ok(v) => Err(Fail("${name} is ${Emit.quote(v)}"))
				Err(_) => Ok(st)
			}
		}
		ExpectChecked(loc, want) => {
			(d, e) = read(st, loc)?
			got = if (Dom.is_toggle(e)) checked_of(st, e) else Dom.attr(e, "aria-checked") == Ok("true")
			_ = d
			expect_true(got == want, if (got) "it is checked" else "it is not checked")?
			Ok(st)
		}
		ExpectDisabled(loc, want) => {
			(d, e) = read(st, loc)?
			got = Dom.disabled(d, e) or Dom.attr(e, "aria-disabled") == Ok("true")
			expect_true(got == want, if (got) "it is disabled" else "it is enabled")?
			Ok(st)
		}
		# A lazy each (WN): TestHost has no layout, so `scroll` makes the places [FIRST, FIRST + COUNT)
		# and `expect-range` reads the rows in view (the places it mounts).
		Scroll({ target, first, count }) =>
			match target.by {
				Css(sel) => Ok(rehost(st, TestHost.scroll(st.host, sel, first, count)))
				_ => Err(Fail("scroll takes a css locator"))
			}
		ExpectRange({ target, start: first, end, len }) =>
			match target.by {
				Css(sel) =>
					match TestHost.range(st.host, sel) {
						Ok(r) => {
							expect_true(r.start == first and r.end == end and r.len == len, "the rows in view are ${r.start.to_str()} to ${r.end.to_str()} of ${r.len.to_str()}")?
							Ok(st)
						}
						Err(NoLazy) => Err(Fail("no lazy each in the element"))
					}
				_ => Err(Fail("expect-range takes a css locator"))
			}
		ExpectFocused(loc) => {
			(_, e) = read(st, loc)?
			expect_true(st.focus == Ok(e.node), "it does not have the focus")?
			Ok(st)
		}
		ExpectLocation(want) => {
			expect_true(st.location == want, "the location is ${Emit.quote(st.location)}")?
			Ok(st)
		}
		ExpectTitle(want) => {
			expect_true(title_of(st) == want, "the title is ${Emit.quote(title_of(st))}")?
			Ok(st)
		}
		ExpectCount(loc, want) => {
			got = Dom.find(Dom.of(st.host), loc.by).len()
			expect_true(got == want, "${got.to_str()} element(s) match")?
			Ok(st)
		}
		StubHttp(_) | StubHttpReject(_) => Ok({ ..st, stubs: st.stubs.append(s) })
		TickInterval(period) => {
			(st1, n) = subs(st, "every", |a| a == period.to_str(), "every", st.now.to_str())?
			expect_true(n > 0, "no interval of ${period.to_str()} ms is mounted")?
			Ok(st1)
		}
		EmitPort({ port, json }) => {
			(st1, n) = subs(st, "port", |a| a == port, "port", json)?
			expect_true(n > 0, "nothing listens to port ${Emit.quote(port)}")?
			Ok(st1)
		}
		ExpectLaw =>
			if TestHost.lawful(st.host) {
				Ok(st)
			} else {
				Err(Fail(law_broken(st)))
			}
		ExpectCalls(want) => {
			got = TestHost.evals(st.host)
			expect_true(got == want, "got ${got.to_str()}")?
			Ok(st)
		}
		ExpectWrites(want) => {
			got = TestHost.writes(st.host)
			expect_true(got == want, "got ${got.to_str()}")?
			Ok(st)
		}
		ExpectSubs(want) => {
			got = Dom.of(st.host).subscriptions().len()
			expect_true(got == want, "got ${got.to_str()}")?
			Ok(st)
		}
		ExpectTasks(want) => {
			got = TestHost.tasks(st.host)
			expect_true(got == want, "got ${show_list(got)}")?
			Ok(st)
		}
		MarkNode(loc, name) => {
			(_, e) = read(st, loc)?
			Ok({ ..st, marks: st.marks.insert(name, e.node) })
		}
		ExpectSameNode(loc, name) => {
			(_, e) = read(st, loc)?
			match st.marks.get(name) {
				Ok(n) if n == e.node => Ok(st)
				Ok(_) => Err(Fail("it is another element than the one marked ${Emit.quote(name)}"))
				Err(_) => Err(Fail("no node is marked ${Emit.quote(name)}"))
			}
		}
		Advance(ms) => advance(st, ms)
		RunEffect(n) => run_effect(st, n)
		ExpectPendingEffects(want) => {
			got = st.requests.count_if(|r| !r.done)
			expect_true(got == want, "${got.to_str()} pending")?
			Ok(st)
		}
		ExpectRequest(want) => {
			got = st.sent.keep_if(|r| request_matches(want, r)).len()
			sent = if (st.sent.is_empty()) "none" else Str.join_with(st.sent.map(|r| "${r.method} ${r.url}"), ", ")
			expect_true(got == want.count, "${got.to_str()} of the app's requests are ${want.method} ${want.url} (${want.count.to_str()} expected; it sent ${sent})")?
			Ok(st)
		}
		AnswerPort(a) => Ok({ ..st, port_answers: st.port_answers.append(a) })
		AnswerJs(a) => Ok({ ..st, js: { ..st.js, answers: st.js.answers.append(a) } })
		EmitJs({ name, event }) => js_emit(st, name, event)
		ExpectJsCall({ name, index, json }) => {
			calls = st.js.calls.keep_if(|x| x.name == name)
			match calls.get(index - 1) {
				Ok(x) if Step.same_json(x.input, json) => Ok(st)
				Ok(x) => Err(Fail("call ${index.to_str()} of ${Emit.quote(name)} has ${Emit.quote(x.input)}"))
				Err(_) => Err(Fail("${calls.len().to_str()} call(s) of ${Emit.quote(name)}"))
			}
		}
		ExpectJsListening({ name, count }) => {
			got = st.js.streams.count_if(|x| x.name == name and js_open(x)) + st.js.subs.count_if(|x| x.name == name and x.live)
			expect_true(got == count, "${got.to_str()} stream(s) of ${Emit.quote(name)}")?
			Ok(st)
		}
		EmitComponent({ component, name, json }) => emit_component(st, component, name, json)
		ExpectPortSent({ port, index, json }) => {
			sent = st.outbox.keep_if(|o| o.port == port)
			match sent.get(index - 1) {
				Ok(o) if o.value == json => Ok(st)
				Ok(o) => Err(Fail("send ${index.to_str()} on ${Emit.quote(port)} is ${Emit.quote(o.value)}"))
				Err(_) => Err(Fail("${sent.len().to_str()} send(s) on ${Emit.quote(port)}"))
			}
		}
		# Another tab changed a key: the store has it, and the subscriptions of the key fire (none
		# is not an error: the app does not keep that key).
		StorageChanged({ key, value }) => {
			store = match value {
				Ok(v) => st.storage.insert(key, v)
				Err(Removed) => st.storage.remove(key)
			}
			(st1, _) = subs({ ..st, storage: store }, "storage", |a| a == "0\t${key}", "storage", "")?
			Ok(st1)
		}
		Files({ target, names }) => pick(st, target, names, Bool.False)
		Drop({ target, names }) => pick(st, target, names, Bool.True)
		ExpectStorage(key, want) =>
			match st.storage.get(key) {
				Ok(v) if v == want => Ok(st)
				Ok(v) => Err(Fail("${Emit.quote(key)} is ${Emit.quote(v)}"))
				Err(_) => Err(Fail("no ${Emit.quote(key)} in storage"))
			}
		ExpectNoStorage(key) =>
			match st.storage.get(key) {
				Ok(v) => Err(Fail("${Emit.quote(key)} is ${Emit.quote(v)}"))
				Err(_) => Ok(st)
			}
		ExpectSaved(name, want) =>
			match st.saved.find_first(|x| x.name == name) {
				Ok(x) if x.bytes == want.to_utf8() => Ok(st)
				Ok(x) => Err(Fail("${Emit.quote(name)} has ${Emit.quote(Str.from_utf8_lossy(x.bytes))}"))
				Err(_) => Err(Fail("no save to ${Emit.quote(name)}; saved: ${Str.join_with(st.saved.map(|x| Emit.quote(x.name)), ", ")}"))
			}
		Reload => Err(Fail("reload starts the app again: Native.run! runs it, Native.check has no init!"))
		# Refused for native by `Step.refusal`, or host steps of other runners.
		_ => Err(Fail("${Step.name(s)} does not run on native"))
	}

# ---------------------------------------------------------------- tests

Form : { text : Str, done : Bool, sent : Str, log : Str }

form_view : View(Form)
form_view =
	View.el(
		"form",
		[On("submit", 0, Pure(|m, _, _, ev| { ..m, sent: ev }))],
		[
			View.el("label", [Static("for", "t")], [View.text("Title")]),
			View.el("input", [Static("id", "t"), On("input", 0, Pure(|m, _, _, ev| { ..m, text: ev })), On("blur", 0, Pure(|m, _, _, _| { ..m, log: Str.concat(m.log, "b") }))], []),
			View.el("input", [Static("type", "checkbox"), Static("aria-label", "Done"), On("change", 0, Pure(|m, _, _, ev| { ..m, done: ev == "true" }))], []),
			View.el("div", [On("click", 0, Pure(|m, _, _, _| { ..m, log: Str.concat(m.log, "d") }))], [View.el("button", [Static("type", "button")], [View.el("b", [], [View.text("Go")])])]),
			View.el("p", [Static("hidden", "")], [View.text("Saved")]),
			View.el("button", [], [View.text("Send")]),
			View.el("output", [], [View.text_of(|m| "${m.text}|${if (m.done) "y" else "n"}|${m.sent}|${m.log}")]),
		],
	)

form_check : Str -> Native.Report
form_check = |steps| Native.check("(test \"form\" (steps ${steps}))", form_view, { text: "", done: Bool.False, sent: "", log: "" })

# Fill by label, a checkbox, bubbling from a button to its div, a submit
# button with the form's first text field, blur on a focus move, visibility.
expect {
	r = form_check(
		\\(fill (label "Title") "hi")
		\\(check (label "Done"))
		\\(expect-checked (role checkbox :name "Done") true)
		\\(click (role button :name "Go"))
		\\(click (role button :name "Send"))
		\\(expect-text (css "output") "hi|y|hi|bd")
		\\(expect-value (label "Title") "hi")
		\\(expect-absent (text "Saved"))
		\\(expect-count (role button :name "Go") 1)
		\\(expect-law)
	)
	r.ok and r.lines.last() == Ok("passed 10 of 10")
}

# A spec for the web runner only: one skip line, and it passes.
expect {
	r = Native.check("(test \"w\" (setup (page \"/a/\") (hosts web)) (steps (expect-hydrated)))", form_view, { text: "", done: Bool.False, sent: "", log: "" })
	r.ok and r.lines == ["skip \"w\" only web"]
}

# A failing check: its verdict line, then skips.
expect {
	r = form_check("(expect-text (css \"output\") \"x\")\n(expect-law)")
	r.lines == ["test \"form\"", "fail 1 expect-text css \"output\" \"x\" # 1:21: got \"|n||\"", "skip 2 expect-law", "failed at step 1 of 2"]
}

# Locator errors: none, two, and a refused step.
expect form_check("(click (role button :name \"Nope\"))").lines.get(1) == Ok("fail 1 click role button \"Nope\" # 1:21: no element matches")
expect form_check("(click (css \"button\"))").lines.get(1) == Ok("fail 1 click css \"button\" # 1:21: 2 elements match; add :nth K")
expect form_check("(run-effect 1)").lines.get(1) == Ok("error 1:21: run-effect does not run on native: Native.check runs no effect (roc test); Native.run! on the spec platform does (zig build spec-native); put it in (only ...) for the other hosts")

# A checkpoint (RT1b): its verdict line, then its counts since the start of the last action
# (the fill; the check between does not start a window), the kinds TestHost cannot count
# refused, a skipped kind left out, the mode last. Before any action the window is the mount.
expect {
	r = form_check("(expect-react \"mount\" :skip keys ix awaits settles updates starts cancels ends running blocks)\n(fill (label \"Title\") \"hi\")\n(expect-value (label \"Title\") \"hi\")\n(expect-react \"fill\" :at-most calls :skip ix awaits settles updates cancels)")
	r.lines
		== [
			"test \"form\"",
			"ok 1 expect-react \"mount\" :skip keys ix awaits settles updates starts cancels ends running blocks",
			"react \"mount\" calls 1",
			"react \"mount\" writes 15",
			"react \"mount\" law ok",
			"react \"mount\" refused check # TestHost has no debug check",
			"react \"mount\" refused holes # TestHost has no read sets",
			"ok 2 fill label \"Title\" \"hi\"",
			"ok 3 expect-value label \"Title\" \"hi\"",
			"ok 4 expect-react \"fill\" :at-most calls :skip ix awaits settles updates cancels",
			"react \"fill\" calls 1",
			"react \"fill\" refused keys # TestHost has no engine counters (keys, index passes, awaits, settles, updates)",
			"react \"fill\" writes 1",
			"react \"fill\" refused starts # the native runner counts no tasks",
			"react \"fill\" refused ends # the native runner counts no tasks",
			"react \"fill\" refused running # the native runner counts no tasks",
			"react \"fill\" refused blocks # TestHost has no blocks",
			"react \"fill\" law ok",
			"react \"fill\" refused check # TestHost has no debug check",
			"react \"fill\" refused holes # TestHost has no read sets",
			"react \"fill\" mode at-most calls",
			"passed 4 of 4",
		]
}

# Typing a key in the focused field, Enter submits.
expect {
	r = form_check("(fill (label \"Title\") \"a\")\n(press \"b\")\n(press (label \"Title\") \"Enter\")\n(expect-text (css \"output\") \"ab|n|ab|\")")
	r.ok
}

# The app's writes to a field the user changed (NF1, NF2): a value property it
# writes replaces the typed text, a re-render that keeps the property keeps it,
# and a value attribute (`Html.attr_of`) does not replace it; a checked flag it
# writes replaces the checked state; a checkbox the check removes is checked.
Fields : { prop : Str, attr : Str, n : U64, on : Bool, done : Bool }

fields_view : View(Fields)
fields_view =
	View.el(
		"div",
		[],
		[
			View.el("input", [Static("aria-label", "P"), Hole(12, "value", View.str_fn(|m| m.prop))], []),
			View.el("input", [Static("aria-label", "A"), Hole(11, "value", View.str_fn(|m| m.attr))], []),
			View.el("input", [Static("type", "checkbox"), Static("aria-label", "On"), Hole(13, "checked", View.flag_fn(|m| m.on))], []),
			View.show(|m| !m.done, View.el("input", [Static("type", "checkbox"), Static("aria-label", "Done"), On("change", 0, Pure(|m, _, _, ev| { ..m, done: ev == "true" }))], [])),
			View.el("button", [On("click", 0, Pure(|m, _, _, _| { ..m, n: m.n + 1 }))], [View.text("Bump")]),
			View.el("button", [On("click", 0, Pure(|m, _, _, _| { ..m, prop: "p", attr: "a", on: Bool.False }))], [View.text("Set")]),
			View.el("button", [On("click", 0, Pure(|m, _, _, _| { ..m, on: Bool.True }))], [View.text("Turn on")]),
			View.el("output", [], [View.text_of(|m| m.n.to_str())]),
		],
	)

fields_check : Str -> Native.Report
fields_check = |steps| Native.check("(test \"fields\" (steps ${steps}))", fields_view, { prop: "", attr: "", n: 0, on: Bool.False, done: Bool.False })

expect {
	r = fields_check(
		\\(fill (label "P") "typed")
		\\(fill (label "A") "typed")
		\\(check (label "On"))
		\\(click (role button :name "Bump"))
		\\(expect-value (label "P") "typed")
		\\(expect-checked (label "On") true)
		\\(click (role button :name "Set"))
		\\(expect-value (label "P") "p")
		\\(expect-value (label "A") "typed")
		\\(uncheck (label "On"))
		\\(click (role button :name "Turn on"))
		\\(expect-checked (label "On") true)
		\\(check (label "Done"))
		\\(expect-absent (label "Done"))
	)
	r.ok and r.lines.last() == Ok("passed 14 of 14")
}

# Run `steps` from `st`; the reason of the first that stops.
steps_on : State(s), List(Step) -> Try(State(s), Str)
steps_on = |st, steps| {
	var $st = st
	for s in steps {
		match step($st, s) {
			Ok(next) => {
				$st = next
			}
			Err(Fail(why)) => return Err(why)
			Err(Halt(call)) => return Err("halt at ${call.event}")
		}
	}
	Ok($st)
}

reason : Try(State(s), Str) -> Str
reason = |r|
	match r {
		Ok(_) => "ok"
		Err(why) => why
	}

# The effect layer on sends made by hand (`run!` takes them from a recording
# Ctx): a port send reaches the outbox, a command on `boink.nav` moves the location, a
# debounced timer fires once on `advance`, and `run-effect` of a request that was never sent fails.
expect {
	view : View({ got : Str, ticks : U64 })
	view = View.el("p", [], [View.text_of(|m| "${m.got} ${m.ticks.to_str()}")])
	tick : TestHost.Sent({ got : Str, ticks : U64 })
	tick = Sent(Reply(Timer("k", 100), |_| |m, _, _| { ..m, ticks: m.ticks + 1 }), TestHost.root)
	st0 = absorb(start(view, { got: "", ticks: 0 }, "/"), [Said(6, "out", "1"), Said(6, "boink.nav", "push\n/x"), tick, tick])
	run = |steps| steps_on(st0, steps)
	done = run([ExpectPendingEffects(0), ExpectPortSent({ port: "out", index: 1, json: "1" }), Advance(150)])
	no_stub = run([RunEffect(1)])
	match done {
		Ok(st) => st.host.html() == "<p> 1</p>" and st.location == "/x" and st.back == ["/"] and reason(no_stub) == "no effect 1: 0 sent"
		Err(_) => Bool.False
	}
}

# The router's host (`boink.nav`): `navigate`, `back` and `forward` answer with `push` and `pop`
# events that carry the entry's index; a `replace` keeps the stack and a `push` adds to it;
# `go` moves along it and does nothing past either end; `start` is only recorded. The commands
# queue their event in `pending` (`run_tasks!` delivers it).
expect {
	view : View(Str)
	view = View.Sub("port", "boink.nav", On("boink.nav", 0, Pure(|_, _, _, ev| ev)))
	st0 = start(view, "", "/")
	steps = |list| steps_on(st0, list)
	last = |r|
		match r {
			Ok(st) => st.host.model()
			Err(_) => "error"
		}
	at = |r|
		match r {
			Ok(st) => (st.location, st.back, st.forward)
			Err(_) => ("", [], [])
		}
	run = |cmds| cmds.fold(st0, |s, c| nav_command(s, c))
	pushed = steps([Navigate("/a")])
	popped = steps([Navigate("/a"), Navigate("/b"), Back])
	forwarded = steps([Navigate("/a"), Back, Forward])
	moved = run(["push\n/a", "push\n/b", "replace\n/c", "go\n-1"])
	past = run(["push\n/a", "go\n-5", "go\n3", "go\n0", "start\n\nfalse", "load\n/z"])
	last(pushed) == "push\n1\n/a" and last(popped) == "pop\n1\n/a" and last(forwarded) == "pop\n1\n/a" and at(popped) == ("/a", ["/"], ["/b"]) and at(steps([Back])) == ("", [], []) and moved.pending == ["push\n1\n/a", "push\n2\n/b", "replace\n2\n/c", "pop\n1\n/a"] and moved.location == "/a" and moved.forward == ["/c"] and moved.back == ["/"] and past.pending == ["push\n1\n/a"] and past.location == "/z"
}

# `reset` keeps the entries at the start that are the same, and tells the rest as a pop, a replace
# and pushes; a guard holds it.
expect {
	view : View(Str)
	view = View.Sub("port", "boink.nav", On("boink.nav", 0, Pure(|_, _, _, ev| ev)))
	st0 = start(view, "", "/")
	run = |cmds| cmds.fold(st0, |s, c| nav_command(s, c))
	moved = run(["push\n/a", "push\n/b", "push\n/c", "reset\n/\n/a\n/d"])
	shorter = run(["push\n/a", "push\n/b", "reset\n/\n/a"])
	moved.location == "/d" and moved.back == ["/", "/a"] and moved.pending.drop_first(3) == ["pop\n2\n/b", "replace\n2\n/d"] and shorter.pending.drop_first(2) == ["pop\n1\n/a"] and shorter.back == ["/"]
}

expect {
	view : View(Str)
	view = View.el("div", [], [View.Sub("port", "boink.nav", On("boink.nav", 0, Pure(|_, _, _, ev| ev))), View.leave(Path, |_| Bool.True)])
	held = nav_command(start(view, "", "/"), "reset\n/\n/a")
	held.location == "/" and held.pending == ["held\nreplace\n1\n/a"] and nav_command(held, "proceed").location == "/a"
}

# The title is the last `title` subscription in document order, "" with none.
expect {
	one = |t| View.title(|_| t)
	view : View(Str)
	view = View.el("main", [], [one("First"), View.el("p", [], [one("Second")])])
	st = start(view, "", "/")
	title_of(st) == "Second" and title_of(start(View.el("p", [], []), "", "/")) == "" and reason(steps_on(st, [ExpectTitle("Second")])) == "ok" and reason(steps_on(st, [ExpectTitle("First")])) == "the title is \"Second\""
}

# Base64 as the web host keeps bytes (RFC 4648 vectors), and the bytes kinds 74 and 75 round trip
# through the spec-local store as base64 text, readable as text by kind 70.
expect {
	b64_encode([]) == "" and b64_encode("f".to_utf8()) == "Zg==" and b64_encode("fo".to_utf8()) == "Zm8=" and b64_encode("foo".to_utf8()) == "Zm9v" and b64_encode("foob".to_utf8()) == "Zm9vYg==" and b64_encode([0, 255, 254, 253]) == "AP/+/Q=="
}

expect {
	b64_decode("") == Ok([]) and b64_decode("Zg==") == Ok("f".to_utf8()) and b64_decode("Zm8=") == Ok("fo".to_utf8()) and b64_decode("Zm9vYg==") == Ok("foob".to_utf8()) and b64_decode("AP/+/Q==") == Ok([0, 255, 254, 253]) and b64_decode("Zg=") == Err(BadBase64) and b64_decode("Z!==") == Err(BadBase64)
}

expect {
	view : View({})
	view = View.el("p", [], [])
	st0 = start(view, {}, "/")
	(st1, set) = call_answer(st0, 75, 0, "b", [1, 2, 3, 250])
	(st2, got) = call_answer(st1, 74, 0, "b", [])
	(_, text) = call_answer(st2, 70, 0, "b", [])
	(_, other) = call_answer(st2, 74, 1, "b", [])
	(st3, _) = call_answer(st2, 75, 1, "s", [9])
	(_, keys) = call_answer(st3, 73, 1, "", [])
	(st4, _) = call_answer(st3, 76, 1, "", [])
	(_, keys4) = call_answer(st4, 73, 1, "", [])
	(_, keys0) = call_answer(st4, 73, 0, "", [])
	(_, durable) = call_answer(st0, 77, 0, "", [])
	set.status == 200 and got.status == 200 and got.body == [1, 2, 3, 250] and text.value == "AQID+g==" and other.status == 7 and keys.body == "s".to_utf8() and keys4.body == [] and keys0.body == "b".to_utf8() and durable.time == 1
}
