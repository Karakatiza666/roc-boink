app [Model, main] {
	pf: platform "../../../platforms/web/main.roc",
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
}

import core.App
import html.Html exposing [attr_of, el, text, text_of, on_click]
import core.View
import core.Ctx
import core.Lens
import core.Template
import html.Anim
import Rows

# Compile check of the golden Rows.roc (step D5, docs/ANIMATION_DESIGN.md 8.6): `animate:flip` with
# options and with `|always` on the root element of a keyed each item, against the L3 twin below.
Model : Rows.Model

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Rows.init!(flags, ctx)

view : View(Model)
view = Rows.view

items : Lens(Model, List(Rows.Item))
items = Lens.new(|m| m.items, |m, f| { ..m, items: f(m.items) })

# The L3 form of the same view.
l3 : View(Model)
l3 = el(
	"main",
	[],
	[
		el("button", [on_click(|m| { ..m, items: m.items.rev() })], [text("rev")]),
		el("ul", [], [Html.each(items, |t| t.id, el("li", [attr_of("id", |t| t.id), Html.animate(Anim.flip({ duration: 200, easing: "linear" })), Html.outro(Anim.fade({}))], [text_of(|t| t.id)]))]),
		el("ol", [], [Html.each(items, |t| t.id, el("li", [Html.animate(Anim.flip({}).always())], [text_of(|t| t.id)]))]),
	],
)

statics : List(Template.Op(Model)) -> List((Str, Str))
statics = |ops| ops.keep_if(|o| o.code == 10).map(|o| (o.a, o.b))

cx = |_| Ctx.none({})

# The marks of the two eaches, in order.
expect {
	got = statics(Template.ops_of(Template.lower(view, cx)))
	got == statics(Template.ops_of(Template.lower(l3, cx))) and got == [("data-boink-animate", "keyframes duration=200 delay=0 easing=linear frames=0%25{transform:translate(var(--boink-dx),var(--boink-dy))%20scale(var(--boink-sx),var(--boink-sy))}"), ("data-boink-out", "keyframes duration=400 delay=0 easing=linear frames=0%25{opacity:0}"), ("data-boink-animate", "keyframes duration=400 delay=0 easing=cubic-bezier(0.33,1,0.68,1) frames=0%25{transform:translate(var(--boink-dx),var(--boink-dy))%20scale(var(--boink-sx),var(--boink-sy))} always")]
}

# The op list boink emits has the static ops of its L3 twin.
expect {
	shape = |ops| ops.keep_if(|o| o.code != 7).map(|o| (o.code, o.a))
	shape(Template.ops_of(Rows.ops(cx, |_, _| {}))) == shape(Template.ops_of(Template.lower(l3, cx))) and statics(Template.ops_of(Rows.ops(cx, |_, _| {}))) == statics(Template.ops_of(Template.lower(l3, cx)))
}
