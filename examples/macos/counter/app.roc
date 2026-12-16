app [Model, main] {
	core: "../../../packages/core/main.roc",
	macos: "../../../packages/macos/main.roc",
	pf: platform "../../../platforms/macos/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import macos.Mac

# The counter of roc-native-macos (examples/counter) in the L3 form: a view written by
# hand with the `Mac.roc` builders, no `.boink` (docs/BOINK_MACOS_HANDOVER.md 3.2).
# counter_tpl/ is the same app as a template.
Model : { count : I64 }

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { count: 0 }

view : View(Model)
view =
	Mac.vstack(
		[Mac.spacing(12), Mac.padding(All(20)), Mac.align_x(Center)],
		[
			Mac.text([Mac.text_style(LargeTitle), Mac.design(MonospacedDigits)], [View.text_of(|m| m.count.to_str())]),
			Mac.hstack(
				[Mac.spacing(8)],
				[
					Mac.button([Mac.on_click(|m| { count: m.count - 1 })], [View.text("-")]),
					Mac.button([Mac.on_click(|_| { count: 0 })], [View.text("Reset")]),
					Mac.button([Mac.role(Default), Mac.on_click(|m| { count: m.count + 1 })], [View.text("+")]),
				],
			),
		],
	)

# An L3 app lowers its view at run time; a template app exposes the op list of boink.
ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = |ctx_for, _settle!| Template.lower_checked(view, ctx_for)

expect View.render(view, { count: 2 }) == "<vstack spacing=\"12\" padding=\"20 20 20 20\" align=\"center\"><text text-style=\"large-title\" design=\"monospaced-digits\">2</text><hstack spacing=\"8\"><button>-</button><button>Reset</button><button role=\"default\">+</button></hstack></vstack>"
