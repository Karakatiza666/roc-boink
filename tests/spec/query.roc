app [Model, main] {
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
	pf: platform "../../platforms/web/main.roc",
}

import core.App
import html.Html exposing [attr, el, on_click, text, text_of]
import core.Ctx
import core.Http
import core.Io
import core.Lens
import core.Loaded
import core.View

# `View.load` on a `Loaded` cache (tests/spec/specs/query.scm). It starts on the page Other. Two
# nodes of one key on the page Home share one load; the load is the root's, so it lands also when
# the page goes first, and a node that mounts again while it runs joins it. A value younger than
# the max age is not loaded again; `invalidate` loads again and shows the old value meanwhile;
# `recheck` loads a value older than the max age; a failure is shown and not loaded again by itself.
Err : [Canceled, Failed(Str)]

Model : { page : [Home, Other], id : Str, users : Loaded(Str, Str, Err) }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| { page: Other, id: "1", users: Loaded.empty({ keep: 10, max_age: 60_000 }) }

key_of : Model -> Str
key_of = |m| "u/${m.id}"

users : Lens(Model, Loaded(Str, Str, Err))
users = Lens.new(|m| m.users, |m, f| { ..m, users: f(m.users) })

load_user! : Str, Io({}) => Try(Str, Err)
load_user! = |k, io|
	Http.get("/${k}").send!(io, Http.as_text).map_err(
		|e|
			match e {
				Canceled => Canceled
				HttpErr(p) => Failed(Http.message(HttpErr(p)))
			},
	)

state : Model -> Str
state = |m|
	match m.users.at(key_of(m)) {
		Idle => "idle"
		Loading => "loading"
		Ready(v) => v
		Failed(_) => "failed"
	}

button : Str, (Model -> Model) -> View(Model)
button = |id, f| el("button", [attr("id", id), on_click(f)], [text(id)])

node : View(Model)
node = View.load(users, |m| m.users.entry(key_of(m)).from(load_user!))

view : View(Model)
view =
	el(
		"main",
		[],
		[
			button("home", |m| { ..m, page: Home }),
			button("other", |m| { ..m, page: Other }),
			button("next", |m| { ..m, id: "2" }),
			button("invalidate", |m| { ..m, users: m.users.invalidate(key_of(m)) }),
			button("recheck", |m| { ..m, users: m.users.recheck() }),
			el("p", [attr("id", "state")], [text_of(state)]),
			el("p", [attr("id", "loading")], [text_of(|m| if (m.users.loading(key_of(m))) "loading" else "idle")]),
			View.switch_on(
				|m| m.page,
				[Home, Other],
				|page|
					match page {
						Home => el("div", [attr("id", "home-page")], [node, node])
						Other => el("div", [attr("id", "other-page")], [])
					},
			),
		],
	)
