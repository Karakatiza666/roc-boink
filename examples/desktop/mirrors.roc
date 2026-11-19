app [Model, init!, view] {
	pf: platform "../../platforms/desktop/main.roc",
	core: "../../packages/core/main.roc",
	dvui: "../../packages/dvui/main.roc",
}

import core.Io
import core.Ctx
import core.View
import dvui.Dvui
import pf.Task
import core.TestHost

# Package sizes from two mirrors. Each package races the mirrors (the first
# to answer wins, the other request is canceled) with a 2 s deadline; all
# packages load at once beside the mirrors' notice. Every `all!` and `race!`
# here takes a list of different closures, in the shapes that crashed the Roc
# compiler at `--opt=speed` before `Task.spawn!` erased its child
# (docs/gpu/roc-compiler-bugs.md, bug 1): a `race!` in each closure that
# `List.map` makes, a `race!` in an `all!` child, a `race!` in a `timeout!`.
Model : { base : Str, names : List(Str), sizes : Str, notice : Str, round : U64 }

## The first argument is the base URL of the mirrors (tests point it at a
## local server).
init! : Str, Ctx(Model) => Model
init! = |args, _ctx| init(arg_or(args, "https://pkg.example.com"))

init : Str -> Model
init = |base| { base, names: ["roc", "zig", "dvui"], sizes: "", notice: "", round: 0 }

## The first command-line argument, or `default`.
arg_or : Str, Str -> Str
arg_or = |args, default|
	match args.split_on("\n") {
		[first, ..] if first != "" => first
		_ => default
	}

## The body of `url`, any failure but `Canceled` as a message.
text! : Io(Model), Str => Try(Str, [Canceled])
text! = |io, url|
	match io.get_text!(url) {
		Ok(body) => Ok(body.trim())
		Err(Canceled) => Err(Canceled)
		Err(other) => Ok("failed (${Str.inspect(other)})")
	}

## One package: the faster mirror (the second starts 50 ms later), or
## "timed out" after 2 s.
size! : Io(Model), Str, Str => Try(Str, [Canceled])
size! = |io, base, name| {
	got =
		Task.timeout!(
			io,
			2_000,
			|c|
				Task.race!(
					c,
					[
						|d| text!(d, "${base}/a/${name}"),
						|d| {
							d.sleep!(50)?
							text!(d, "${base}/b/${name}")
						},
					],
				),
		)
	match got {
		Ok(text) => Ok("${name}: ${text}")
		Err(TimedOut) => Ok("${name}: timed out")
		Err(Canceled) => Err(Canceled)
	}
}

## Every package and the notice at once.
load! : Io(Model) => Try({}, [Canceled])
load! = |io| {
	(base, names) = io.read!(|m| (m.base, m.names))
	io.write!(|m| { ..m, sizes: "loading...", notice: "" })
	got =
		Task.all!(
			io,
			[
				|c| Task.all!(c, names.map(|name| |d| size!(d, base, name))),
				|c| Task.race!(c, [|d| text!(d, "${base}/notice"), |_| Ok("no notice")]).map_ok(|n| [n]),
			],
		)?
	(sizes, notice) =
		match got {
			[s, [n, ..]] => (Str.join_with(s, "\n"), n)
			_ => ("", "")
		}
	io.write!(|m| { ..m, sizes, notice })
	Ok({})
}

view : View(Model)
view =
	Dvui.window(
		[Dvui.title("Mirrors"), Dvui.size(420, 260)],
		[
			Dvui.column(
				[Dvui.pad(16), Dvui.gap(8)],
				[
					# Keyed by the round: "Reload" cancels the running load and starts one.
					Dvui.task_of(|m| m.round.to_str(), |_, io| load!(io)),
					Dvui.button([Dvui.id("reload"), Dvui.on_click(|m| { ..m, round: m.round + 1 })], [Dvui.text("Reload")]),
					Dvui.label([Dvui.wrap(Words)], [Dvui.text_of(|m| m.sizes)]),
					Dvui.text_of(|m| m.notice),
				],
			),
		],
	)

# One load round runs, keyed by the round; "Reload" replaces it.
expect {
	h0 = TestHost.start(view, init("http://a.test"))
	h1 = h0.fire_on("button#reload", 0, "click", "")
	h0.tasks() == [" 0"] and h1.tasks() == [" 1"] and h1.lawful()
}
