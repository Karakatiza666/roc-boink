app [Model, main] {
	core: "../../../packages/core/main.roc",
	pf: platform "../../../platforms/macos/main.roc",
}

import core.App
import core.Codec
import core.Ctx
import core.Http
import core.Io
import core.Lens
import core.Query
import core.Stored
import core.Template
import core.View

# The platform features of 0.0.5 on the macOS platform, one app for the specs and the release checks.
# It is a core-vocabulary app (`View.persist` and `View.query`: a template has no `<boink:persist>` or
# `<boink:query>` on macOS), lowered at run time like the hidden-item apps of tests/spec.
# - `View.persist` (ST9): the keys "a" and "b" of the app's local store, the UserDefaults dictionary
#   `boink.storage`. Another process's write of the suite reaches the node of its key.
# - `io.exclusive!` (ST10): "Section" takes the lock "l" and takes it again inside and after its hold;
#   "Hold" takes "k" and keeps it until "Release"; "Wait" takes "k" when it is free ("Stop waiting"
#   cancels it while it polls). The lock files are real `flock` files under the app's Application Support
#   folder.
# - A block that is removed and mounted again (BL1): the button "Inner" and the persist node of "b" are in a
#   `View.show`; "Hide inner" and "Show inner" mount it again with a new handle.
# - `View.query` (F11): the page Home has two nodes of the key u/ID: one request for both. The load
#   belongs to the root, so it lands after the page went. The answers come from the spec's stubs. The
#   Debounce buttons change the key after a pause of 300 ms, as a search box does.
Err : [Canceled, Failed(Str)]

Model : { a : Str, b : Str, problem : Str, log : List(Str), home : Bool, id : Str, users : Query(Str, Err), inner : Bool, taps : U64 }

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { a: "", b: "", problem: "", log: [], home: Bool.False, id: "1", users: Query.empty(10), inner: Bool.True, taps: 0 }

a_key : Stored(Str)
a_key = Stored.local("a", Codec.text)

b_key : Stored(Str)
b_key = Stored.local("b", Codec.text)

a_lens : Lens(Model, Str)
a_lens = Lens.new(|m| m.a, |m, f| { ..m, a: f(m.a) })

b_lens : Lens(Model, Str)
b_lens = Lens.new(|m| m.b, |m, f| { ..m, b: f(m.b) })

users_lens : Lens(Model, Query(Str, Err))
users_lens = Lens.new(|m| m.users, |m, f| { ..m, users: f(m.users) })

problem : Stored.Problem, Model -> Model
problem = |p, m| { ..m, problem: Stored.describe(p) }

note! : Io(Model), Str => {}
note! = |io, line| io.write!(|m| { ..m, log: m.log.append(line) })

shown : Try({}, [Canceled, Failed(Str)]) -> Str
shown = |r|
	match r {
		Ok({}) => "ok"
		Err(Canceled) => "canceled"
		Err(Failed(why)) => "failed ${why}"
	}

# One task takes "l", takes it again inside (answered at once: waiting would never end) and after the
# first section ended.
section! : Io(Model) => Try({}, [Canceled])
section! = |io| {
	nested = io.exclusive!(
		"l",
		|held| {
			note!(held, "held")
			held.exclusive!("l", |_| Ok({}))
		},
	)
	note!(io, "nested: ${shown(nested)}")
	again = io.exclusive!("l", |_| Ok({}))
	note!(io, "again: ${shown(again)}")
	Ok({})
}

# A task that keeps "k" until it is canceled, and one that waits for "k".
hold! : Io(Model) => Try({}, [Canceled, Failed(Str)])
hold! = |io|
	io.exclusive!(
		"k",
		|held| {
			note!(held, "holding")
			held.sleep!(600000)?
			Ok({})
		},
	)

wait_for! : Io(Model) => Try({}, [Canceled, Failed(Str)])
wait_for! = |io|
	io.exclusive!(
		"k",
		|held| {
			note!(held, "got")
			Ok({})
		},
	)

load_user! : Str, Io(Model) => Try(Str, Err)
load_user! = |k, io|
	Http.get("/${k}").send!(io, Http.as_text).map_err(
		|e|
			match e {
				Canceled => Canceled
				HttpErr(p) => Failed(Http.message(HttpErr(p)))
			},
	)

key_of : Model -> Str
key_of = |m| "u/${m.id}"

state : Model -> Str
state = |m|
	match m.users.get(key_of(m)) {
		Idle => "idle"
		Loading => "loading"
		Ready(v) => v
		Failed(_) => "failed"
	}

text_line : Str, (Model -> Str) -> View(Model)
text_line = |name, f| View.el("text", [], [View.text_of(|m| "${name}: ${f(m)}")])

press : Str, (Model -> Model) -> View(Model)
press = |name, f| View.el("button", [On("click", 0, Pure(|s, _, _, _| f(s)))], [View.text(name)])

press_with : Str, (Model, Ctx(Model) => Model) -> View(Model)
press_with = |name, f!| View.el("button", [On("click", 0, With(|s, _, _, _, ctx| f!(s, ctx)))], [View.text(name)])

# A button that starts or cancels a task.
act : Str, (Ctx(Model) => {}) -> View(Model)
act = |name, f!| press_with(name, |m, ctx| {
	f!(ctx)
	m
})

node : View(Model)
node = View.query(key_of, users_lens, 60_000, load_user!)

view : View(Model)
view =
	View.el(
		"vstack",
		[],
		[
			View.persist(a_key, a_lens, problem),
			# A block that is removed and mounted again (a new generation of its handle): its button and its
			# `storage` subscription (the key "b") still work.
			View.show(|m| m.inner, View.el("vstack", [], [View.persist(b_key, b_lens, problem), press("Inner", |m| { ..m, taps: m.taps + 1 })])),
			View.show(|m| m.home, View.el("vstack", [], [node, node])),
			text_line("a", |m| m.a),
			text_line("b", |m| m.b),
			text_line("problem", |m| m.problem),
			text_line("taps", |m| m.taps.to_str()),
			text_line("log", |m| Str.join_with(m.log, ",")),
			text_line("user", state),
			text_line("load", |m| if m.users.loading(key_of(m)) "loading" else "idle"),
			View.el(
				"hstack",
				[],
				[
					press("Set a", |m| { ..m, a: "one" }),
					press("Set b", |m| { ..m, b: "two" }),
					press("Hide inner", |m| { ..m, inner: Bool.False }),
					press("Show inner", |m| { ..m, inner: Bool.True }),
					act("Section", |ctx| ctx.run!(section!)),
					act("Hold", |ctx| ctx.latest!("h", hold!)),
					act("Wait", |ctx| ctx.latest!("w", wait_for!)),
					act("Stop waiting", |ctx| ctx.cancel!("w")),
					act("Release", |ctx| ctx.cancel!("h")),
				],
			),
			View.el(
				"hstack",
				[],
				[
					press("Home", |m| { ..m, home: Bool.True }),
					press("Other", |m| { ..m, home: Bool.False }),
					press("Next", |m| { ..m, id: "2" }),
					act("Debounce 3", |ctx| ctx.debounce!("q", 300, |x| { ..x, id: "3" })),
					act("Debounce 4", |ctx| ctx.debounce!("q", 300, |x| { ..x, id: "4" })),
					press("Invalidate", |m| { ..m, users: m.users.invalidate(key_of(m)) }),
					press("Recheck", |m| { ..m, users: m.users.recheck() }),
				],
			),
		],
	)

# An L3 app lowers its view at run time.
ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = |ctx_for, _settle!| Template.lower_checked(view, ctx_for)
