app [Model, main] {
	core: "../../../packages/core/main.roc",
	dvui: "../../../packages/dvui/main.roc",
	pf: platform "../../../platforms/dvui/main.roc",
}

import core.App
import core.Io
import core.Ctx
import core.Timeline
import core.View
import dvui.Dvui

# Input steps in a window that never goes quiet (`zig build dvui-test-walk -Ddvui`, script
# tests/dvui/window/ticking.txt): a Forever time line is stepped on each frame, and `go`
# starts a task that stays runnable over many frames.
Model : { line : Timeline, ticks : U64, go : Bool, done : Bool, count : U64 }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { line: Timeline.new({ repeat: Forever }).play(), ticks: 0, go: Bool.False, done: Bool.False, count: 0 }

work! : Io(Model) => Try({}, [Canceled])
work! = |io| {
	var $n = 0
	while $n < 500000 {
		io.yield!()?
		$n = $n + 1
	}
	io.write!(|m| { ..m, done: Bool.True })
	Ok({})
}

view : View(Model)
view =
	Dvui.window(
		[Dvui.title("ticking")],
		[
			Dvui.column(
				[],
				[
					Dvui.on_frame(|t, m| { ..m, line: m.line.step(t), ticks: m.ticks + 1 }),
					Dvui.button([Dvui.id("go"), Dvui.on_click(|m| { ..m, go: Bool.True })], [Dvui.text("go")]),
					Dvui.button([Dvui.id("add"), Dvui.on_click(|m| { ..m, count: m.count + 1 })], [Dvui.text("add")]),
					Dvui.show(|m| m.go, Dvui.task("work", work!)),
					Dvui.label([Dvui.id("state")], [Dvui.text_of(|m| if (m.done) "done" else "waiting")]),
					Dvui.label([Dvui.id("count")], [Dvui.text_of(|m| m.count.to_str())]),
					Dvui.label([Dvui.id("ticking")], [Dvui.text_of(|m| if (m.ticks > 20 and m.line.moving()) "yes" else "no")]),
				],
			),
		],
	)
