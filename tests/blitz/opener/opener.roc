app [Model, main] {
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
	pf: platform "../../../platforms/blitz/main.roc",
}

import core.App
import core.Ctx
import core.Io
import core.View
import html.Html exposing [attr, el, on_click, text, text_of]
import pf.Desktop
import pf.Process

# What `Desktop.open!` and `Desktop.notify!` start is on its own (OP3; check.py): fake tools on
# PATH run on, write a lot or fail, while the app goes on, leaves the view or ends. Each button
# is one call, whose answer goes to the log. With the argument `exit` the app opens one and
# exits (R17) while it waits for the answer.
Model : { page : Str, log : List(Str) }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |args, ctx| {
	if args == "exit" {
		ctx.run!(|io| open!("quiet", io))
		ctx.run!(
			|io| {
				io.sleep!(1000)?
				io.exit!(4)
				Ok({})
			},
		)
	}
	{ page: "one", log: [] }
}

show : Try({}, [OpenFailed(Str), NotGranted, Canceled]) -> Str
show = |r|
	match r {
		Ok(_) => "ok"
		Err(OpenFailed(why)) => "failed(${why})"
		Err(NotGranted) => "not granted"
		Err(Canceled) => "canceled"
	}

said! : Io(Model), Str => {}
said! = |io, line| io.write!(|m| { ..m, log: m.log.append(line) })

open! : Str, Io(Model) => Try({}, [Canceled])
open! = |mode, io| {
	r = Desktop.open!(io, "https://a.example/${mode}")
	said!(io, "${mode} ${show(r)}")
	Ok({})
}

notify! : Str, Io(Model) => Try({}, [Canceled])
notify! = |mode, io| {
	r = Desktop.notify!(io, "Title", mode)
	said!(io, "notify-${mode} ${show(r)}")
	Ok({})
}

# A pool job.
probe! : Io(Model) => Try({}, [Canceled])
probe! = |io| {
	said!(io, if (Process.run!(io, { program: "/usr/bin/true", args: [] }).is_ok()) "probe ok" else "probe failed")
	Ok({})
}

button : Str, (Io(Model) => Try({}, [Canceled])) -> View(Model)
button = |id, task!| el("button", [attr("id", id), Html.on_click_run(|m| m, task!)], [text(id)])

page : Str -> View(Model)
page = |p|
	if p == "one" {
		el(
			"div",
			[],
			[
				button("fast", |io| open!("fast", io)),
				button("fail", |io| open!("fail", io)),
				button("big", |io| open!("big", io)),
				button("quiet", |io| open!("quiet", io)),
				button("stubborn", |io| open!("stubborn", io)),
				button("bg", |io| open!("bg", io)),
				button("n-slow", |io| notify!("slow", io)),
				button("n-long", |io| notify!("long", io)),
				button("n-fail", |io| notify!("fail", io)),
				el("button", [attr("id", "latest"), Html.on_click_latest("k", |m| m, |io| open!("quiet", io))], [text("latest")]),
			],
		)
	} else {
		el("p", [], [text("page two")])
	}

view : View(Model)
view =
	el(
		"main",
		[],
		[
			el("button", [attr("id", "leave"), on_click(|m| { ..m, page: "two" })], [text("leave")]),
			button("probe", probe!),
			el("p", [attr("id", "log")], [text_of(|m| Str.join_with(m.log, ", "))]),
			Html.switch(|m| m.page, page),
		],
	)
