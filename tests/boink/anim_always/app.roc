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
import Sheet

# Compile check of the golden Sheet.roc (step D4b, docs/ANIMATION_DESIGN.md 8.5.7): the modifier
# `|always` before or after `|global`, and the kind `custom` with a script constant, against the
# L3 twin below.
Model : Sheet.Model

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Sheet.init!(flags, ctx)

view : View(Model)
view = Sheet.view

spin : Anim.Custom
spin = { duration: 300, css: |t, _u| "transform: rotate(${(t * 90).to_str()}deg)" }

# The L3 form of the same view.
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
					el("p", [attr("id", "a"), Html.intro(Anim.fade({}).always()), Html.outro(Anim.fly({ y: 20 }).always().global())], [text("a")]),
					el("p", [attr("id", "b"), Html.transition(Anim.scale({}).global().always())], [text("b")]),
					el("p", [attr("id", "c"), Html.intro(Anim.custom(spin)), Html.outro(Anim.css({}))], [text("c")]),
					el("p", [attr("id", "d"), Html.outro(Anim.custom({ duration: 200, css: |t, u| "opacity: ${t.to_str()}; scale: ${u.to_str()}" }).always())], [text("d")]),
				],
			),
		),
	],
)

statics : List(Template.Op(Model)) -> List((Str, Str))
statics = |ops| ops.keep_if(|o| o.code == 10).map(|o| (o.a, o.b))

cx = |_| Ctx.none({})

# `always` comes before `global` in either order of the modifiers; `css` takes no `always`.
expect {
	got = statics(Template.ops_of(Template.lower(view, cx)))
	got == statics(Template.ops_of(Template.lower(l3, cx))) and got.take_first(7) == [("id", "box"), ("id", "a"), ("data-boink-in", "keyframes duration=400 delay=0 easing=linear frames=0%25{opacity:0} always"), ("data-boink-out", "keyframes duration=400 delay=0 easing=cubic-bezier(0.33,1,0.68,1) frames=0%25{transform:translate(0px,20px);opacity:0} always global"), ("id", "b"), ("data-boink-t", "keyframes duration=400 delay=0 easing=cubic-bezier(0.33,1,0.68,1) frames=0%25{transform:scale(0);opacity:0} always global"), ("id", "c")]
}

# The custom spec: 26 frames from the script constant, one token.
expect {
	got = statics(Template.ops_of(Template.lower(view, cx)))
	match got.get(7) {
		Ok(("data-boink-in", s)) => s.starts_with("custom duration=300 delay=0 easing=linear frames=0%25{transform:%20rotate(0.0deg)}4%25{transform:%20rotate(3.6deg)}") and s.ends_with("100%25{transform:%20rotate(90.0deg)}") and !s.contains(" always")
		_ => Bool.False
	}
}

# A custom kind with its options in the template, and `|always`.
expect {
	got = statics(Template.ops_of(Template.lower(view, cx)))
	match got.last() {
		Ok(("data-boink-out", s)) => s.starts_with("custom duration=200 delay=0 easing=linear frames=0%25{opacity:%200.0;%20scale:%201.0}") and s.ends_with("100%25{opacity:%201.0;%20scale:%200.0} always")
		_ => Bool.False
	}
}

# The op list boink emits has the static ops of its L3 twin.
expect {
	shape = |ops| ops.keep_if(|o| o.code != 7).map(|o| (o.code, o.a))
	shape(Template.ops_of(Sheet.ops(cx, |_, _| {}))) == shape(Template.ops_of(Template.lower(l3, cx))) and statics(Template.ops_of(Sheet.ops(cx, |_, _| {}))) == statics(Template.ops_of(Template.lower(l3, cx)))
}
