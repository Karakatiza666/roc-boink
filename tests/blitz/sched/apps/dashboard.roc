app [Model, main] {
	core: "../../../../packages/core/main.roc",
	html: "../../../../packages/html/main.roc",
	pf: platform "../../../../platforms/blitz/main.roc",
}

import core.App
import core.Io
import core.Http
import core.Ctx
import core.View
import html.Html exposing [attr, el, text, text_of]
import pf.Args
import pf.Task
import core.TestHost

# examples/dvui/dashboard_l3/dashboard.roc with an html view (tests/dvui/sched/dashboard.scm); the
# task logic is the DVUI example's, unchanged. View: lines -> label (joined by "\n").
# Five sources load at once. Each panel shows as soon as its source
# answers; the total shows when all have answered. "Reload" restarts the whole
# load: the running one is canceled with its requests.
State : [Waiting, Loaded(U64), Failed(Str)]

Panel : { url : Str, state : State }

Model : { panels : List(Panel), total : Str, round : U64 }

regions : List(Str)
regions = ["eu", "us", "asia", "africa", "oceania"]

main = App.{ init!, view }

## The first argument is the base URL of the sources (tests point it at a
## local server).
init! : Str, Ctx(Model) => Model
init! = |args, _ctx| init(Args.first_or(args, "https://stats.example.com"))

init : Str -> Model
init = |base| { panels: regions.map(|r| { url: "${base}/${r}", state: Waiting }), total: "", round: 0 }

set_state : Model, Str, State -> Model
set_state = |m, url, state| { ..m, panels: m.panels.map(|p| if (p.url == url) { ..p, state } else p) }

## One source, with its own 5 s deadline. It writes its panel when it ends
## and gives its count (0 when it failed), so one failure costs one panel.
panel! : Io(Model), Str => Try(U64, [Canceled])
panel! = |io, url| {
	got = Task.timeout!(io, 5_000, |c| Http.get(url).send!(c, Http.as_text))
	(state, count) =
		match got {
			Ok(body) =>
				match U64.from_str(body.trim()) {
					Ok(n) => (Loaded(n), n)
					Err(_) => (Failed("not a number"), 0)
				}
			Err(Canceled) => return Err(Canceled)
			Err(TimedOut) => (Failed("timed out"), 0)
			Err(HttpErr(Status(r))) => (Failed("Status(${r.status.to_str()})"), 0)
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
	el(
		"main",
		[],
		[
			el(
				"div",
				[],
				[
					# Keyed by the round: a new round cancels the running load and starts one.
					Html.effect(|m| m.round.to_str(), |_, io| load_all!(io)),
					el("button", [attr("id", "reload"), Html.on_click(|m| { ..m, round: m.round + 1 })], [text("Reload")]),
					el("label", [], [text_of(|m| Str.join_with(m.panels.map(line), "\n"))]),
					text_of(|m| m.total),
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
