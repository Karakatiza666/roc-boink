app [Model, main] {
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
	pf: platform "../../platforms/web/main.roc",
}

import core.App
import html.Html exposing [attr, el, on_click, on_click_with, text, text_of]
import core.Ctx
import core.Io
import core.View
import core.Stored
import core.Codec

# `io.exclusive!` on the web (docs/gpu/DESIGN.md 5.3, kinds 78 and 79; the add-on locks.js), tested by
# tests/e2e/locks_l3_test.roc with two pages of one browser context.
# - `#inc`: a task that adds 1 to the key "cnt" 20 times, each a read, a wait of 3 ms and a write
#   inside the lock "cnt". Two pages that do it give 40: the lock lets no page read between
#   another's read and write.
# - `#hold` shows a task node that takes the lock "h" and keeps it; `#wait` shows one that takes "h"
#   when it can and says so (`#out` "got"); `#release` and `#unwait` hide them. A task hidden
#   while it holds or waits gives the lock up: the hold belongs to the task.
Model : { out : Str, holding : Bool, waiting : Bool }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| { out: "", holding: Bool.False, waiting: Bool.False }

cnt_key : Stored(U64)
cnt_key = Stored.local("cnt", Codec.json({}))

# One increment of "cnt" inside the lock, with a wait between the read and the write.
bump! : Io(Model) => Try({}, [Canceled, Failed(Str)])
bump! = |io|
	io.exclusive!(
		"cnt",
		|held| {
			n =
				match held.load!(cnt_key) {
					Ok(v) => v
					Err(Canceled) => return Err(Canceled)
					Err(_) => 0
				}
			held.sleep!(3)?
			_ = held.store!(cnt_key, n + 1)
			Ok({})
		},
	)

repeat! : Io(Model), U64 => Try({}, [Canceled, Failed(Str)])
repeat! = |io, times| {
	var $result = Ok({})
	for _ in List.repeat({}, times) {
		if $result.is_ok() {
			$result = bump!(io)
		}
	}
	$result
}

inc! : Io(Model) => Try({}, [Canceled, Failed(Str)])
inc! = |io| {
	repeat!(io, 20)?
	io.write!(|m| { ..m, out: "inc done" })
	Ok({})
}

# Take "h" and keep it until the task goes.
hold! : Io(Model) => Try({}, [Canceled, Failed(Str)])
hold! = |io|
	io.exclusive!(
		"h",
		|held| {
			held.write!(|m| { ..m, out: "holding" })
			held.sleep!(600000)?
			Ok({})
		},
	)

# Take "h" when it is free.
wait_for! : Io(Model) => Try({}, [Canceled, Failed(Str)])
wait_for! = |io|
	io.exclusive!(
		"h",
		|held| {
			held.write!(|m| { ..m, out: "got" })
			Ok({})
		},
	)

button : Str, Str, (Model -> Model) -> View(Model)
button = |id, label, f| el("button", [attr("id", id), on_click(f)], [text(label)])

view : View(Model)
view =
	el(
		"div",
		[],
		[
			el("p", [attr("id", "out")], [text_of(|m| m.out)]),
			el(
				"button",
				[
					attr("id", "inc"),
					on_click_with(
						|m, ctx| {
							ctx.run!(inc!)
							m
						},
					),
				],
				[text("Inc")],
			),
			button("hold", "Hold", |m| { ..m, holding: Bool.True }),
			button("release", "Release", |m| { ..m, holding: Bool.False }),
			button("wait", "Wait", |m| { ..m, waiting: Bool.True, out: "" }),
			button("unwait", "Unwait", |m| { ..m, waiting: Bool.False }),
			Html.show(|m| m.holding, Html.task("hold", hold!)),
			Html.show(|m| m.waiting, Html.task("wait", wait_for!)),
		],
	)
