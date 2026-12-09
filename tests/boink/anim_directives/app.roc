app [Model, main] {
	pf: platform "../../../platforms/web/main.roc",
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
}

import core.App
import html.Html exposing [attr, el, text, on_click, show]
import core.View
import core.Ctx
import core.Template
import html.Anim
import Dialog

# Compile check of the golden Dialog.roc: the animation directives of the html schema
# (packages/html/boink.zon, docs/BOINK_SCHEMA.md 12 and 19), and their L3 twin below.
Model : Dialog.Model

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Dialog.init!(flags, ctx)

view : View(Model)
view = Dialog.view

# The L3 form of the same view: `Html.transition`, `intro`, `outro` with `html.Anim` values (the
# directives lower to `Anim.transition` etc. of the engine; the `Html` names are aliases).
l3 : View(Model)
l3 = el(
	"main",
	[],
	[
		el("button", [on_click(|m| { ..m, open: !m.open })], [text("toggle")]),
		show(
			|m| m.open,
			el(
				"div",
				[attr("id", "box")],
				[
					el("div", [attr("id", "dlg"), Html.transition(Anim.css({}))], [text("dialog")]),
					el("p", [attr("id", "a"), Html.intro(Anim.css({}).global()), Html.outro(Anim.css({}))], [text("a")]),
					el("p", [attr("id", "b"), Html.intro(Anim.css({})), Html.outro(Anim.css({}).global())], [text("b")]),
				],
			),
		),
	],
)

statics : List(Template.Op(Model)) -> List((Str, Str))
statics = |ops| ops.keep_if(|o| o.code == 10).map(|o| (o.a, o.b))

cx = |_| Ctx.none({})

# The static ops of the view are those of its L3 twin.
expect {
	got = statics(Template.ops_of(Template.lower(view, cx)))
	got == statics(Template.ops_of(Template.lower(l3, cx))) and got == [("id", "box"), ("id", "dlg"), ("data-boink-t", "css"), ("id", "a"), ("data-boink-in", "css global"), ("data-boink-out", "css"), ("id", "b"), ("data-boink-in", "css"), ("data-boink-out", "css global")]
}

# The op list boink emits (`Dialog.ops`, through `boink_static_spec`) has the static ops of
# its L3 twin, in the same places: the codes and names (boink adds its label table, op 7,
# and its read and write sets in `b` of the hole and handler ops).
expect {
	shape = |ops| ops.keep_if(|o| o.code != 7).map(|o| (o.code, o.a))
	shape(Template.ops_of(Dialog.ops(cx, |_, _| {}))) == shape(Template.ops_of(Template.lower(l3, cx))) and statics(Template.ops_of(Dialog.ops(cx, |_, _| {}))) == statics(Template.ops_of(Template.lower(l3, cx)))
}

# The static render keeps the attributes.
expect Html.render(view, { open: Bool.True }).contains("<p id=\"a\" data-boink-in=\"css global\" data-boink-out=\"css\">a</p>")
