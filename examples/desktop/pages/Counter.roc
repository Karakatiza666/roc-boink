import dvui.Dvui
import core.View

## A component: its state type, its actions and its view in one namespace. It
## knows nothing about the model it is mounted in. Actions are plain functions,
## so `expect` tests call them with no view and no host (below), and the
## parent routes no messages. The view is not named `view` (that would shadow
## the app's `view`).
Counter :: [].{
	Model : { label : Str, count : I64 }

	init : Str -> Counter.Model
	init = |label| { label, count: 0 }

	inc : Counter.Model -> Counter.Model
	inc = |c| { ..c, count: c.count + 1 }

	dec : Counter.Model -> Counter.Model
	dec = |c| { ..c, count: c.count - 1 }

	ui : View(Counter.Model)
	ui =
		Dvui.row(
			[Dvui.gap(8), Dvui.align(Center)],
			[
				Dvui.button([Dvui.class("dec"), Dvui.on_click(Counter.dec)], [Dvui.text("-")]),
				Dvui.label([Dvui.class("count")], [Dvui.text_of(|c| "${c.label}: ${c.count.to_str()}")]),
				Dvui.button([Dvui.class("inc"), Dvui.on_click(Counter.inc)], [Dvui.text("+")]),
			],
		)
}

expect Counter.inc(Counter.init("a")) == { label: "a", count: 1 }
expect Counter.dec(Counter.inc(Counter.init("a"))).count == 0
