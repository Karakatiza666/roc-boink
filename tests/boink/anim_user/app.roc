app [Model, main] {
	pf: platform "../../../platforms/web/main.roc",
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
}

import core.App
import html.Html exposing [attr, el, text, text_of, on_click, show]
import core.View
import core.Ctx
import core.Lens
import core.Template
import html.Anim
import Spin
import User

# Compile check of the golden User.roc (step E5, docs/ANIMATION_ENGINES.md 5.1): the arg of an
# animation directive is a `<script>` name (`in:spin`, `transition:fade`, which shadows the
# built-in), a `<script module>` name (`animate:wobble`), a qualified name (`out:Spin.spin`), an
# import's name (`in:twirl`), else the engine's built-in (`out:fly`). The L3 twin below calls
# the same functions.
Model : User.Model

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| User.init!(flags, ctx)

view : View(Model)
view = User.view

items : Lens(Model, List(User.Item))
items = Lens.new(|m| m.items, |m, f| { ..m, items: f(m.items) })

# The L3 form of the same view: the user functions, then the built-in.
l3 : View(Model)
l3 = el(
	"main",
	[],
	[
		el("button", [attr("id", "toggle"), on_click(|m| { ..m, open: !m.open })], [text("toggle")]),
		el("button", [attr("id", "rev"), on_click(|m| { ..m, items: m.items.rev() })], [text("rev")]),
		show(
			|m| m.open,
			el(
				"div",
				[attr("id", "box")],
				[
					el("p", [attr("id", "a"), Html.intro(spin_twin({})), Html.outro(Spin.spin({}).global())], [text("spin")]),
					el("p", [attr("id", "b"), Html.transition(Anim.fly({ y: 8, duration: 150 }).global())], [text("a script fade")]),
					el("p", [attr("id", "c"), Html.intro(Spin.twirl({})), Html.outro(Anim.fly({ y: 20 }))], [text("an import, a built-in")]),
				],
			),
		),
		el("ul", [], [Html.each(items, |t| t.id, el("li", [Html.animate(Anim.move_between({ duration: 250, closed: |d| "transform: translate(${d.dx}, calc(${d.dy} * 0.5))" }).always())], [text_of(|t| t.id)]))]),
	],
)

# The template's `spin`, written again: the twin must not share its code.
spin_twin : {} -> Anim
spin_twin = |{}| Anim.keyframes({ duration: 300, frames: [(0, "transform: rotate(-90deg); opacity: 0"), (0.6, "transform: rotate(10deg)"), (1, "transform: rotate(0deg)")] })

statics : List(Template.Op(Model)) -> List((Str, Str))
statics = |ops| ops.keep_if(|o| o.code == 10).map(|o| (o.a, o.b))

cx = |_| Ctx.none({})

shown : Model
shown = { open: Bool.True, items: [{ id: "a" }] }

# The static ops of the view are those of its L3 twin (the view with `open` true).
expect {
	got = statics(Template.ops_of(Template.lower(view, cx)))
	got == statics(Template.ops_of(Template.lower(l3, cx)))
}

# The specs: the user functions' texts, the shadowing `fade` is a fly, `out:fly` the built-in.
expect {
	got = statics(Template.ops_of(Template.lower(view, cx)))
	got.contains(("data-boink-t", "keyframes duration=150 delay=0 easing=cubic-bezier(0.33,1,0.68,1) frames=0%25{transform:translate(0px,8px);opacity:0} global"))
	and got.contains(("data-boink-in", "keyframes duration=120 delay=0 easing=cubic-bezier(0.33,1,0.68,1) frames=0%25{transform:scale(0.5);opacity:0}"))
	and got.contains(("data-boink-out", "keyframes duration=400 delay=0 easing=cubic-bezier(0.33,1,0.68,1) frames=0%25{transform:translate(0px,20px);opacity:0}"))
	and got.contains(("data-boink-animate", "keyframes duration=250 delay=0 easing=linear frames=0%25{transform:translate(var(--boink-dx),calc(var(--boink-dy)%20*%200.5))} always"))
	and got.contains(("data-boink-in", "keyframes duration=300 delay=0 easing=linear frames=0%25{transform:rotate(-90deg);opacity:0}60%25{transform:rotate(10deg)}100%25{transform:rotate(0deg)}"))
	and got.contains(("data-boink-out", "keyframes duration=200 delay=0 easing=linear frames=0%25{transform:rotate(-90deg)} global"))
	and got.contains(("data-boink-in", spin_twin({}).text()))
}

# The op list boink emits (`User.ops`, through `boink_static_spec`) has the static ops of its
# L3 twin, in the same places: the codes and names (boink adds its label table, op 7).
expect {
	shape = |ops| ops.keep_if(|o| o.code != 7).map(|o| (o.code, o.a))
	shape(Template.ops_of(User.ops(cx, |_, _| {}))) == shape(Template.ops_of(Template.lower(l3, cx))) and statics(Template.ops_of(User.ops(cx, |_, _| {}))) == statics(Template.ops_of(Template.lower(l3, cx)))
}

# The static render keeps the attributes.
expect Html.render(view, shown).contains("<p id=\"b\" data-boink-t=\"keyframes duration=150 delay=0 easing=cubic-bezier(0.33,1,0.68,1) frames=0%25{transform:translate(0px,8px);opacity:0} global\">a script fade</p>")
