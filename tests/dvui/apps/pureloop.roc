app [Model, main] {
	core: "../../../packages/core/main.roc",
	dvui: "../../../packages/dvui/main.roc",
	pf: platform "../../../platforms/dvui/main.roc",
}

import core.App
import core.Io
import core.Ctx
import core.View
import dvui.Dvui

# The pure-loop stop (batch 3C, `zig build dvui-test-real`): with `--boink-check` a task
# whose Roc code runs 5 s without a host call is abandoned as a crash (R14), and the rest
# of the app goes on: the other task's sleep ends after the stop and exits 0.
# With the argument `crash`: no spin; a task's write makes a text hole crash on the main
# stack, a fatal error: the log file gets the line and a crash file is written.
Model : { spins : U64, boom : Bool }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |args, _ctx| { spins: 0, boom: args == "crash" }

spin! : Io(Model) => Try({}, [Canceled])
spin! = |io| {
	if io.read!(|m| m.boom) {
		io.sleep!(50)?
		io.write!(|m| { ..m, spins: 99 })
		return Ok({})
	}
	io.print!("spinning")
	var $n = 1
	while $n != 0 {
		$n = ($n * 7 + 1) % 1_000_003 + 1
	}
	n = $n
	io.write!(|m| { ..m, spins: m.spins + n })
	Ok({})
}

later! : Io(Model) => Try({}, [Canceled])
later! = |io| {
	io.sleep!(200)?
	io.print!("alive after the stop")
	io.exit!(0)
	Ok({})
}

view : View(Model)
view =
	Dvui.window(
		[Dvui.title("pureloop")],
		[
			Dvui.column(
				[],
				[
					Dvui.task("spin", spin!),
					Dvui.task("later", later!),
					Dvui.text_of(|m| if (m.spins == 99) crash "a hole crashed on purpose" else m.spins.to_str()),
				],
			),
		],
	)
