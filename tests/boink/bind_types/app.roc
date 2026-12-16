app [Model, main] {
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
	pf: platform "../../../platforms/web/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import core.TestHost
import Typed

# Typed binds (FM10): the golden Typed.roc, run on TestHost.
Model : Typed.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Typed.init!(flags, ctx)

view : View(Model)
view = Typed.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Typed.ops

start : Model
start = {
	age: Err(Empty),
	qty: Ok(3),
	level: 5,
	gain: 0.5,
	tint: Typed.Color.from_str("#336699") ?? crash "color",
	plan: Pro,
	tiers: [{ name: "small team", plan: Team(5) }, { name: "big team", plan: Team(50) }],
	plans: [Free],
	tags: [],
	on: Bool.False,
	picked: Bool.False,
	n: 0,
}

# A text-entry input on `Bind.Entry(U8)`: a number, empty, and text that is no `U8` (kept).
expect {
	h0 = TestHost.start(view, start).fire_on("#age", 0, "input", "42")
	h1 = h0.fire_on("#age", 0, "input", "")
	h2 = h1.fire_on("#age", 0, "input", "4x")
	h0.model().age == Ok(42) and h1.model().age == Err(Empty) and h2.model().age == Err(Bad("4x")) and h2.html().contains("value=\"4x\"") and h2.lawful()
}

# A number input: the web runtime's bad-input marker is `Bad("")`, not `Empty`; the field shows "".
expect {
	page = TestHost.start(view, start).html()
	h = TestHost.start(view, start).fire_on("#qty", 0, "input", "\u(15)")
	page.contains("value=\"3\"") and h.model().qty == Err(Bad("")) and h.lawful()
}

# Ranges read their number type; a text the type does not read keeps the old value.
expect {
	h = TestHost.start(view, start).fire_on("#level", 0, "input", "7").fire_on("#gain", 0, "input", "0.75")
	bad = h.fire_on("#level", 0, "input", "x")
	h.model().level == 7 and h.model().gain == 0.75 and bad.model().level == 7 and h.lawful()
}

# A color on a type with `from_str` and `to_str`.
expect {
	h = TestHost.start(view, start).fire_on("#tint", 0, "input", "#ff0000")
	h.model().tint.to_str() == "#ff0000" and h.html().contains("value=\"#ff0000\"") and h.lawful()
}

# A select of typed options: each option's DOM value is its place (template order, through the
# optgroup and the each); the select's value is the place of the field's option.
expect {
	page = TestHost.start(view, start).html()
	h = TestHost.start(view, start).fire_on("#plan", 0, "input", "3")
	places = page.contains("<option value=\"0\">Free") and page.contains("<option value=\"1\" selected>Pro") and page.contains("<option value=\"2\">small team") and page.contains("<option value=\"3\">big team")
	places and h.model().plan == Team(50) and h.html().contains("<option value=\"3\" selected>big team") and h.lawful()
}

# A select multiple: each option selected when the list has its value; a change gives the
# chosen places in option order.
expect {
	page = TestHost.start(view, start).html()
	h = TestHost.start(view, start).fire_on("#plans", 0, "input", "0,2").fire_on("#tags", 0, "input", "0,1")
	page.contains("<option value=\"0\" selected>Free") and page.contains("<option value=\"1\">Pro") and h.model().plans == [Free, Team(5)] and h.model().tags == ["new", "old"] and h.lawful()
}

# A checkbox's `onchange` and a radio's `oninput` with no bind: the parameter is a `Bool`.
expect {
	h = TestHost.start(view, start).fire_on("#on", 0, "change", "true").fire_on("#pick", 0, "input", "true")
	h.model().on and h.model().picked and h.model().n == 1 and h.lawful()
}
