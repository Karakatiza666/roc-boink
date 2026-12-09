app [Model, main] {
	core: "@CORE@",
	html: "@HTML@",
	pf: platform "@PLATFORM@",
	ui: "@UI@",
}

import core.App
import html.Html exposing [attr, el, on_click, on_input, prop_of, text, text_of]
import core.Ctx
import core.Lens
import core.TestHost
import core.View
import ui.Ui

# A guest list for a table with a fixed number of seats: a hand-written view on the release
# bundles (scripts/release-apps.sh writes their URLs into the header).
Guest : { seat : U64, name : Str }

Model : { seats : U64, name : Str, guests : List(Guest), news : Ui.Toasts }

## The model of the flags: the number of seats (3 when it is not a number).
start : Str -> Model
start = |flags| { seats: U64.from_str(flags) ?? 3, name: "", guests: [], news: Ui.toasts_state }

## Seat the typed guest, if there is a name and a free seat.
seat : Model -> Model
seat = |m|
	if m.name == "" or m.guests.len() >= m.seats {
		m
	} else {
		{ ..m, name: "", guests: m.guests.append({ seat: m.guests.len() + 1, name: m.name }), news: Ui.toast(m.news, "${m.name} sits down") }
	}

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |flags, _ctx| start(flags)

view : View(Model)
view =
	el(
		"main",
		[attr("id", "party")],
		[
			el("input", [attr("id", "name"), prop_of("value", |m| m.name), on_input(|s, m| { ..m, name: s })], []),
			el("button", [attr("id", "seat"), on_click(seat)], [text("Seat")]),
			el("p", [attr("id", "free")], [text_of(|m| "${(m.seats - m.guests.len()).to_str()} free")]),
			el(
				"ol",
				[attr("id", "guests")],
				[Html.each(Lens.new(|m| m.guests, |m, f| { ..m, guests: f(m.guests) }), |g| g.seat.to_str(), el("li", [], [text_of(|g| g.name)]))],
			),
			Ui.toasts("news", Lens.new(|m| m.news, |m, f| { ..m, news: f(m.news) })),
			el("style", [], [text(Ui.css)]),
			Html.show(|m| m.guests.len() >= m.seats, el("b", [attr("id", "full")], [text("The table is full")])),
		],
	)

expect start("5").seats == 5
expect start("").seats == 3
expect {
	h = TestHost.start(view, { ..start("2"), name: "Ada" }).fire_on("button", 0, "click", "")
	h.lawful() and h.html().contains("<li>Ada</li>") and h.html().contains("1 free") and !h.html().contains("full")
}
expect {
	h = TestHost.start(view, start("1")).fire_on("input", 0, "input", "Bo").fire_on("button", 0, "click", "")
	h.lawful() and h.html().contains("The table is full") and h.html().contains("Bo sits down")
}
