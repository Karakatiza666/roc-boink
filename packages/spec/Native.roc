import core.TestHost
import core.View
import core.Attr
import Scm
import Step
import Emit
import Dom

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
##
## The page: `Dom` (roles, accessible names, visibility) over `TestHost.dom`,
## with the state a browser keeps beside the DOM: the value and checked state
## of each field (the typed value until the app writes a new one), the focus,
## the location and its history, virtual time (`advance`, `tick-interval`),
## marked nodes, and staged HTTP stubs.
##
## Events go through `TestHost.dispatch`, with the data the web host sends
## (`runtime.js` `onEvent`): the value of a field, "true"/"false" for a
## checkbox, the key name, for a submit the form's first text field. An
## action fires what a browser fires: `click` moves the focus (`blur`, then
## `focus`), toggles a checkbox (then `input` and `change`), and submits the
## form of a submit button; `fill` focuses and fires `input`; leaving a text
## field whose value changed fires `change`; `press` fires `keydown`, its
## default (typing a character, Backspace, Enter submits or clicks, Space
## clicks) and `keyup`, and the document key and window subscriptions.
##
## Limits (docs/BOINK_SPECS.md 5): a handler that takes a Ctx cannot run in a
## pure step, so a step that reaches one fails with that reason; the runner
## starts no task, so HTTP stubs are staged only, and the steps that need an
## effect the app started are refused for `native` (`Step.refusal`).
Native := [].{

	## The verdict lines of one run, and whether every step passed.
	Report : { ok : Bool, lines : List(Str) }

	## Parse `source` (a `.scm` spec) and run it on `view` mounted on `model`.
	check : Str, View(s), s -> Native.Report
	check = |source, view, model|
		match Step.parse(source) {
			Ok(spec) => Native.run(spec, view, model)
			Err(problem) => { ok: Bool.False, lines: ["error ${Scm.describe(problem)}"] }
		}

	## Run a parsed spec on `view` mounted on `model`.
	run : Step.Spec, View(s), s -> Native.Report
	run = |spec, view, model| {
		head = "test ${Emit.quote(spec.name)}"
		placed = match Step.for_host(spec, Native) {
			Ok(ps) => ps
			Err(problem) => return { ok: Bool.False, lines: [head, "error ${Scm.describe(problem)}"] }
		}
		location = spec.setup.fold(
			"/",
			|acc, s|
				match s {
					InitialLocation(l) => l
					_ => acc
				},
		)
		var $st = start(view, model, location)
		var $lines = [head]
		var $failed = 0.U64
		var $n = 0.U64
		for p in placed {
			$n = $n + 1
			line = Emit.step(p.step)
			if $failed != 0 {
				$lines = $lines.append("skip ${$n.to_str()} ${line}")
			} else {
				match step($st, p.step) {
					Ok(next) => {
						$st = next
						$lines = $lines.append("ok ${$n.to_str()} ${line}")
					}
					Err(why) => {
						$failed = $n
						$lines = $lines.append("fail ${$n.to_str()} ${line} # ${Scm.describe({ pos: p.pos, message: why })}")
					}
				}
			}
		}
		total = placed.len().to_str()
		last = if ($failed == 0) "passed ${total} of ${total}" else "failed at step ${$failed.to_str()} of ${total}"
		{ ok: $failed == 0, lines: $lines.append(last) }
	}

	## The lines of a report, each ended by a newline.
	text : Native.Report -> Str
	text = |r| Str.join_with(r.lines, "\n").concat("\n")
}

# ---------------------------------------------------------------- state

# What a browser keeps beside the DOM. `values` and `checks`: the typed value
# or checked state of a field with the app's value when it was set (`given`);
# the app's value wins once the app writes a new one.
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
}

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
}

# The most ticks one `advance` fires: a bound on the loop.
max_ticks : U64
max_ticks = 100000

# ---------------------------------------------------------------- fields

app_value : Dom, Dom.Elem -> Str
app_value = |d, e|
	if e.tag == "select" {
		options = Dom.descendants(d, e).keep_if(|o| o.tag == "option")
		chosen = options.find_first(|o| Dom.has_attr(o, "selected")) ?? (options.first() ?? e)
		if chosen.tag == "option" option_value(chosen) else ""
	} else if e.tag == "textarea" {
		Dom.attr(e, "value") ?? Dom.text(e)
	} else {
		Dom.attr(e, "value") ?? ""
	}

option_value : Dom.Elem -> Str
option_value = |o| Dom.attr(o, "value") ?? Dom.normalize(Dom.text(o))

value_of : State(s), Dom, Dom.Elem -> Str
value_of = |st, d, e| {
	given = app_value(d, e)
	match st.values.get(e.node) {
		Ok(v) if v.given == given => v.typed
		_ => given
	}
}

checked_of : State(s), Dom.Elem -> Bool
checked_of = |st, e| {
	given = Dom.has_attr(e, "checked")
	match st.checks.get(e.node) {
		Ok(c) if c.given == given => c.typed
		_ => given
	}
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
fire : State(s), U64, Str, Str -> Try(State(s), Str)
fire = |st, node, event, data|
	match TestHost.dispatch(st.host, node, event, data) {
		Ok(h) => Ok({ ..st, host: h })
		Err(NeedsCtx) => Err("a handler of ${event} takes a Ctx; the native runner runs pure handlers only (docs/BOINK_SPECS.md 5)")
		Err(NotModeled) => Err("a handler of ${event} is a list mode (remove_if, on_list, on_select), which TestHost does not run")
		# A handler before it removed the element: nothing more happens there.
		Err(NoNode) => Ok(st)
	}

# A DOM event at `node` with the data of its target, then the window subscriptions of it.
event_at : State(s), U64, Str -> Try(State(s), Str)
event_at = |st, node, event| {
	d = Dom.of(st.host)
	data = match Dom.get(d, node) {
		Ok(e) => data_of(st, d, e, event)
		Err(_) => ""
	}
	event_with(st, node, event, data)
}

event_with : State(s), U64, Str, Str -> Try(State(s), Str)
event_with = |st, node, event, data| {
	st1 = fire(st, node, event, data)?
	window(st1, event, if (event.starts_with("key")) data else "")
}

# Fire the subscriptions of `kind` whose argument passes `want`, as `event`
# with `data`. Gives the state and how many there were.
subs : State(s), Str, (Str -> Bool), Str, Str -> Try((State(s), U64), Str)
subs = |st, kind, want, event, data| {
	found = Dom.of(st.host).subscriptions().keep_if(|x| x.kind == kind and want(x.arg))
	var $st = st
	for x in found {
		$st = fire($st, x.node, event, data)?
	}
	Ok(($st, found.len()))
}

window : State(s), Str, Str -> Try(State(s), Str)
window = |st, event, data| {
	(st1, _) = subs(st, "window", |a| a == event, event, data)?
	Ok(st1)
}

# Move the focus. Leaving a text field whose value changed fires `change`,
# then `blur`; the new element gets `focus`.
move_focus : State(s), Try(U64, [NoFocus]) -> Try(State(s), Str)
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
actionable : State(s), Step.Loc -> Try((Dom, Dom.Elem), Str)
actionable = |st, loc| {
	d = Dom.of(st.host)
	e = Dom.resolve(d, loc)?
	if !Dom.visible(d, e) {
		Err("the element is not visible")
	} else if Dom.disabled(d, e) {
		Err("the element is disabled")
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

click : State(s), Dom, Dom.Elem -> Try(State(s), Str)
click = |st, d, e| {
	st1 = move_focus(st, if (Dom.focusable(d, e)) Ok(e.node) else Err(NoFocus))?
	st2 = match again(st1, e.node) {
		Ok((d2, e2)) if Dom.is_toggle(e2) => toggle(st1, d2, e2)
		_ => st1
	}
	st3 = event_at(st2, e.node, "click")?
	st4 = if (Dom.is_toggle(e)) event_at(event_at(st3, e.node, "input")?, e.node, "change")? else st3
	match again(st4, e.node) {
		# A click on a label clicks its field.
		Ok((d4, e4)) if e4.tag == "label" =>
			match Dom.labelled(d4, e4) {
				Ok(f) if !Dom.disabled(d4, f) => click(st4, d4, f)
				_ => Ok(st4)
			}
		# A submit button submits its form.
		Ok((d4, e4)) if Dom.is_submit(e4) =>
			match Dom.form_of(d4, e4) {
				Ok(f) => event_at(st4, f.node, "submit")
				Err(_) => Ok(st4)
			}
		_ => Ok(st4)
	}
}

# Check or uncheck: a click when the state differs, then the state must be `want`.
set_check : State(s), Step.Loc, Bool -> Try(State(s), Str)
set_check = |st, loc, want| {
	(d, e) = actionable(st, loc)?
	if Dom.is_toggle(e) {
		if !want and Dom.input_type(e) == "radio" {
			Err("a radio button cannot be unchecked")
		} else if checked_of(st, e) == want {
			Ok(st)
		} else {
			st1 = click(st, d, e)?
			now = match again(st1, e.node) {
				Ok((_, e1)) => checked_of(st1, e1)
				Err(_) => !want
			}
			if (now == want) Ok(st1) else Err("the click did not change the checked state")
		}
	} else if ["checkbox", "radio", "switch", "menuitemcheckbox", "menuitemradio"].contains(Dom.role_of(d, e)) {
		aria = |s1, n| match again(s1, n) {
			Ok((_, x)) => Dom.attr(x, "aria-checked") == Ok("true")
			Err(_) => !want
		}
		if aria(st, e.node) == want {
			Ok(st)
		} else {
			st1 = click(st, d, e)?
			if (aria(st1, e.node) == want) Ok(st1) else Err("the click did not change aria-checked")
		}
	} else {
		Err("check needs a checkbox or radio button, got <${e.tag}>")
	}
}

# A key with its modifiers, as `keydown` handlers and key subscriptions get it.
key_name : Str -> Str
key_name = |k| if (k == "Space") " " else k

key_code : Str -> Str
key_code = |k| {
	bytes = k.to_utf8()
	match bytes {
		[b] if b >= 'a' and b <= 'z' => "Key${Str.from_utf8_lossy([b - 32])}"
		[b] if b >= 'A' and b <= 'Z' => "Key${k}"
		[b] if b >= '0' and b <= '9' => "Digit${k}"
		[' '] => "Space"
		_ => k
	}
}

key_data : Step.Chord -> Str
key_data = |c| {
	flags = (if (c.ctrl) 1.U64 else 0) + (if (c.shift) 2 else 0) + (if (c.alt) 4 else 0) + (if (c.meta) 8 else 0)
	key = key_name(c.key)
	"${key}\t${key_code(key)}\t${flags.to_str()}"
}

# The document key subscriptions of `event`: argument "event\nprevent\nkeys...".
key_subs : State(s), Str, Step.Chord -> Try(State(s), Str)
key_subs = |st, event, chord| {
	key = key_name(chord.key)
	want = |arg|
		match arg.split_on("\n") {
			[ev, _, .. as keys] => ev == event and (keys.is_empty() or keys.contains(key))
			_ => Bool.False
		}
	(st1, _) = subs(st, "key", want, "key", key_data(chord))?
	Ok(st1)
}

# One key event at the focus (or the window alone when nothing has the focus).
key_event : State(s), Str, Step.Chord -> Try(State(s), Str)
key_event = |st, event, chord| {
	key = key_name(chord.key)
	st1 = match st.focus {
		Ok(n) => event_with(st, n, event, key)?
		Err(_) => window(st, event, key)?
	}
	key_subs(st1, event, chord)
}

# What a key does at the focused element after its `keydown`.
key_default : State(s), Step.Chord -> Try(State(s), Str)
key_default = |st, chord| {
	key = key_name(chord.key)
	plain = !chord.ctrl and !chord.meta and !chord.alt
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

press : State(s), [Focused, At(Step.Loc)], Step.Chord -> Try(State(s), Str)
press = |st, at, chord| {
	st1 = match at {
		At(loc) => {
			(_, e) = actionable(st, loc)?
			move_focus(st, Ok(e.node))?
		}
		Focused => st
	}
	st2 = key_event(st1, "keydown", chord)?
	st3 = key_default(st2, chord)?
	key_event(st3, "keyup", chord)
}

# Fire the url subscriptions with the new location.
go : State(s), Str, List(Str), List(Str) -> Try(State(s), Str)
go = |st, location, back, forward| {
	(st1, _) = subs({ ..st, location, back, forward }, "url", |_| Bool.True, "url", location)?
	Ok(st1)
}

# Virtual time: the `every` subscriptions tick at the multiples of their period.
advance : State(s), U64 -> Try(State(s), Str)
advance = |st, ms| {
	stop = st.now + ms
	var $st = st
	var $ticks = 0.U64
	while $st.now < stop {
		periods = Dom.of($st.host).subscriptions().keep_if(|x| x.kind == "every").keep_oks(|x| U64.from_str(x.arg)).keep_if(|p| p > 0)
		next = periods.fold(stop + 1, |m, p| {
			t = ($st.now // p + 1) * p
			if (t < m) t else m
		})
		if next > stop {
			$st = { ..$st, now: stop }
		} else {
			$ticks = $ticks + 1
			if $ticks > max_ticks {
				return Err("more than ${max_ticks.to_str()} ticks in one advance")
			}
			at = { ..$st, now: next }
			(s1, _) = subs(at, "every", |a| (U64.from_str(a) ?? 0) > 0 and next % (U64.from_str(a) ?? 1) == 0, "every", next.to_str())?
			$st = s1
		}
	}
	Ok($st)
}

# ---------------------------------------------------------------- steps

expect_true : Bool, Str -> Try({}, Str)
expect_true = |ok, why| if (ok) Ok({}) else Err(why)

show_list : List(Str) -> Str
show_list = |xs| "[${Str.join_with(xs.map(Emit.quote), " ")}]"

# The element a check reads (no visibility needed).
read : State(s), Step.Loc -> Try((Dom, Dom.Elem), Str)
read = |st, loc| {
	d = Dom.of(st.host)
	e = Dom.resolve(d, loc)?
	Ok((d, e))
}

step : State(s), Step -> Try(State(s), Str)
step = |st, s|
	match s {
		Click(loc) => {
			(d, e) = actionable(st, loc)?
			click(st, d, e)
		}
		Fill(loc, text) => {
			(_, e) = actionable(st, loc)?
			if !(Dom.is_text_field(e) or Dom.has_attr(e, "contenteditable")) {
				return Err("fill needs a text field, textarea or contenteditable element, got <${e.tag}>")
			}
			if Dom.has_attr(e, "readonly") {
				return Err("the field is read-only")
			}
			st1 = move_focus(st, Ok(e.node))?
			match again(st1, e.node) {
				Ok((d1, e1)) => event_with(set_value(st1, d1, e1, text), e.node, "input", text)
				Err(_) => Err("the field went away when it got the focus")
			}
		}
		Check(loc) => set_check(st, loc, Bool.True)
		Uncheck(loc) => set_check(st, loc, Bool.False)
		SelectOption(loc, want) => {
			(d, e) = actionable(st, loc)?
			if e.tag != "select" {
				return Err("select-option needs a <select>, got <${e.tag}>")
			}
			options = Dom.descendants(d, e).keep_if(|o| o.tag == "option")
			match options.find_first(|o| option_value(o) == want or Dom.normalize(Dom.text(o)) == Dom.normalize(want)) {
				Ok(o) => {
					v = option_value(o)
					st1 = event_with(set_value(st, d, e, v), e.node, "input", v)?
					event_with(st1, e.node, "change", v)
				}
				Err(_) => Err("no option \"${want}\"")
			}
		}
		Press({ target: at, chord }) => press(st, at, chord)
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
				Err(_) => Err("the element is not in a form")
			}
		}
		Navigate(location) => go(st, location, st.back.append(st.location), [])
		Back =>
			match st.back.last() {
				Ok(l) => go(st, l, st.back.drop_last(1), st.forward.append(st.location))
				Err(_) => Err("there is no page to go back to")
			}
		Forward =>
			match st.forward.last() {
				Ok(l) => go(st, l, st.back.append(st.location), st.forward.drop_last(1))
				Err(_) => Err("there is no page to go forward to")
			}
		PointerMove(loc) => {
			(_, e) = actionable(st, loc)?
			event_with(st, e.node, "pointermove", "0 0 0 0 0 0")
		}
		PointerDown(loc) => {
			(_, e) = actionable(st, loc)?
			event_with(st, e.node, "pointerdown", "0 0 0 0 0 0")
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
				Ok(v) => Err("${name} is ${Emit.quote(v)}")
				Err(_) => Err("no attribute ${name}")
			}
		}
		ExpectNoAttr({ target: loc, name }) => {
			(_, e) = read(st, loc)?
			match Dom.attr(e, name) {
				Ok(v) => Err("${name} is ${Emit.quote(v)}")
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
		ExpectFocused(loc) => {
			(_, e) = read(st, loc)?
			expect_true(st.focus == Ok(e.node), "it does not have the focus")?
			Ok(st)
		}
		ExpectLocation(want) => {
			expect_true(st.location == want, "the location is ${Emit.quote(st.location)}")?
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
				Err("the live DOM ${Emit.quote(TestHost.html(st.host))} is not the render ${Emit.quote(View.render(st.view, TestHost.model(st.host)))}")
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
				Ok(_) => Err("it is another element than the one marked ${Emit.quote(name)}")
				Err(_) => Err("no node is marked ${Emit.quote(name)}")
			}
		}
		Advance(ms) => advance(st, ms)
		# Refused for native by `Step.refusal`, or host steps of other runners.
		_ => Err("${Step.name(s)} does not run on native")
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

# A failing check: its verdict line, then skips.
expect {
	r = form_check("(expect-text (css \"output\") \"x\")\n(expect-law)")
	r.lines == ["test \"form\"", "fail 1 expect-text css \"output\" \"x\" # 1:21: got \"|n||\"", "skip 2 expect-law", "failed at step 1 of 2"]
}

# Locator errors: none, two, and a refused step.
expect form_check("(click (role button :name \"Nope\"))").lines.get(1) == Ok("fail 1 click role button \"Nope\" # 1:21: no element matches")
expect form_check("(click (css \"button\"))").lines.get(1) == Ok("fail 1 click css \"button\" # 1:21: 2 elements match; add :nth K")
expect form_check("(run-effect 1)").lines.get(1) == Ok("error 1:21: run-effect does not run on native: the native runner starts no effect: a handler with a Ctx cannot run in a pure step; put it in (only ...) for the other hosts")

# Typing a key in the focused field, Enter submits.
expect {
	r = form_check("(fill (label \"Title\") \"a\")\n(press \"b\")\n(press (label \"Title\") \"Enter\")\n(expect-text (css \"output\") \"ab|n|ab|\")")
	r.ok
}
