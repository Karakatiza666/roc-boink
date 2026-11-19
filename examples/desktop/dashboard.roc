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

# Five sources load at once. Each panel shows as soon as its source
# answers; the total shows when all have answered. "Reload" restarts the whole
# load: the running one is canceled with its requests.
State : [Waiting, Loaded(U64), Failed(Str)]

Panel : { url : Str, state : State }

Model : { panels : List(Panel), total : Str, round : U64 }

regions : List(Str)
regions = ["eu", "us", "asia", "africa", "oceania"]

## The first argument is the base URL of the sources (tests point it at a
## local server).
init! : Str, Ctx(Model) => Model
init! = |args, _ctx| init(arg_or(args, "https://stats.example.com"))

init : Str -> Model
init = |base| { panels: regions.map(|r| { url: "${base}/${r}", state: Waiting }), total: "", round: 0 }

## The first command-line argument, or `default`.
arg_or : Str, Str -> Str
arg_or = |args, default|
	match args.split_on("\n") {
		[first, ..] if first != "" => first
		_ => default
	}

set_state : Model, Str, State -> Model
set_state = |m, url, state| { ..m, panels: m.panels.map(|p| if (p.url == url) { ..p, state } else p) }

## One source, with its own 5 s deadline. It writes its panel when it ends
## and gives its count (0 when it failed), so one failure costs one panel.
panel! : Io(Model), Str => Try(U64, [Canceled])
panel! = |io, url| {
	got = Task.timeout!(io, 5_000, |c| c.get_text!(url))
	(state, count) =
		match got {
			Ok(body) =>
				match U64.from_str(body.trim()) {
					Ok(n) => (Loaded(n), n)
					Err(_) => (Failed("not a number"), 0)
				}
			Err(Canceled) => return Err(Canceled)
			Err(TimedOut) => (Failed("timed out"), 0)
			Err(other) => (Failed(Str.inspect(other)), 0)
		}
	io.write!(|m| set_state(m, url, state))
	Ok(count)
}

## All five at once, then the total.
load_all! : Io(Model) => Try({}, [Canceled])
load_all! = |io| {
	io.write!(|m| { ..m, panels: m.panels.map(|p| { ..p, state: Waiting }), total: "loading..." })
	urls = io.read!(|m| m.panels.map(|p| p.url))
	counts = Task.all!(io, urls.map(|url| |c| panel!(c, url)))?
	sum = counts.fold(0.U64, |a, b| a + b)
	io.write!(|m| { ..m, total: "total: ${sum.to_str()} visits" })
	Ok({})
}

line : Panel -> Str
line = |p|
	match p.state {
		Waiting => "${p.url}: ..."
		Loaded(n) => "${p.url}: ${n.to_str()}"
		Failed(why) => "${p.url}: failed (${why})"
	}

view : View(Model)
view =
	Dvui.window(
		[Dvui.title("Dashboard"), Dvui.size(480, 320)],
		[
			Dvui.column(
				[Dvui.pad(16), Dvui.gap(8)],
				[
					# Keyed by the round: a new round cancels the running load and starts one.
					Dvui.task_of(|m| m.round.to_str(), |_, io| load_all!(io)),
					Dvui.button([Dvui.id("reload"), Dvui.on_click(|m| { ..m, round: m.round + 1 })], [Dvui.text("Reload")]),
					lines(|m| m.panels.map(line)),
					Dvui.text_of(|m| m.total),
				],
			),
		],
	)

## A list of lines, one text.
lines : (s -> List(Str)) -> View(s)
lines = |f| Dvui.label([Dvui.wrap(Words)], [Dvui.text_of(|m| Str.join_with(f(m), "\n"))])

# One load round runs, keyed by the round; "Reload" replaces it.
expect {
	h0 = TestHost.start(view, init("http://a.test"))
	h1 = h0.fire_on("button#reload", 0, "click", "")
	h0.tasks() == [" 0"] and h1.tasks() == [" 1"] and h1.lawful()
}
