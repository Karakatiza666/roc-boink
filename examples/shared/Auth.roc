import html.Html exposing [attr, el, on_click, text_of]
import core.View

## A composable: the login state, its actions and its views. It works on any
## model or part that has `shared.auth` (`Auth.In`): the root model, or the
## part of a `focus` of `local.with_shared(Lens.shared({}))` or an `each_with` item. A component imports it; its
## parent does not pass it down.
Auth :: [].{
	State : { user : Str }

	## A model or part with the login state.
	In(q, r) : { shared : { auth : Auth.State, ..q }, ..r }

	init : Auth.State
	init = { user: "" }

	user : Auth.In(q, r) -> Str
	user = |m| m.shared.auth.user

	logged_in : Auth.In(q, r) -> Bool
	logged_in = |m| m.shared.auth.user != ""

	log_in : Str, Auth.In(q, r) -> Auth.In(q, r)
	log_in = |name, m| { ..m, shared: { ..m.shared, auth: { user: name } } }

	log_out : Auth.In(q, r) -> Auth.In(q, r)
	log_out = |m| { ..m, shared: { ..m.shared, auth: { user: "" } } }

	## "ann" or "guest".
	badge : {} -> View(Auth.In(q, r))
	badge = |{}| el("span", [attr("class", "badge")], [text_of(|m| if (Auth.logged_in(m)) Auth.user(m) else "guest")])

	## Log in as "ann", or log out.
	toggle : {} -> View(Auth.In(q, r))
	toggle = |{}|
		el(
			"button",
			[attr("class", "auth-toggle"), on_click(|m| if (Auth.logged_in(m)) Auth.log_out(m) else Auth.log_in("ann", m))],
			[text_of(|m| if (Auth.logged_in(m)) "log out" else "log in")],
		)
}

expect {
	m = { shared: { auth: Auth.init, other: 1 }, local: "x" }
	Auth.user(Auth.log_in("ann", m)) == "ann" and !Auth.logged_in(Auth.log_out(Auth.log_in("ann", m)))
}

expect Html.render(Auth.badge({}), { shared: { auth: { user: "ann" } } }) == "<span class=\"badge\">ann</span>"

expect Html.render(Auth.toggle({}), { shared: { auth: Auth.init } }) == "<button class=\"auth-toggle\">log in</button>"
