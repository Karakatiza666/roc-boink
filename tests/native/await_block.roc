# Await blocks (`Html.await`, docs/BOINK_TASK_WRITES.md 4) in the test backend, with no
# browser: `TestHost` mounts the pending part, and `TestHost.settle!` runs a block's task
# with `Await.scripted` and swaps in the part of its result. Roc has no mutable cell, so
# the steps after a settle go in its continuation; a failed check crashes the program.
# This is a program, not an `expect`: an `expect` cannot call an effectful function.
app [main!] {
	pf: platform "https://github.com/Karakatiza666/basic-cli/releases/download/0.32.0-boink.1/CbqrJzn3RpXkHWXfzy7ypHX1B9VMYdBNa38L7SnaxrME.tar.zst",
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
}

import pf.Stdout
import html.Html exposing [attr, el, text, text_of, on_click]
import core.View
import core.Await
import core.Io
import core.Http
import core.Lens
import core.TestHost

Row : { id : Str, note : Str }

Model : { id : Str, count : U64, picked : Str, prefs : { lang : Str }, rows : List(Row) }

User : { id : Str, name : Str }

fetch_user! : Str, Io({}) => Try(User, Http.Error)
fetch_user! = |uid, io| {
	body = Http.get("/user/${uid}").send!(io, Http.as_text)?
	Ok({ id: uid, name: body })
}

# The part of a lens: an await inside `focus` (its key and its parts read the part).
prefs_view : View({ lang : Str })
prefs_view =
	Html.await(
		|p| p.lang,
		|k, io| Http.get("/hello/${k}").send!(io, Http.as_text),
		el("i", [], [text("...")]),
		|hi| el("b", [], [text(hi), text_of(|p| " [${p.lang}]")]),
		|_| text("no greeting"),
	)

# An await in each item: its key is the item's id, its part reads the item.
row_view : View(Row)
row_view =
	el(
		"li",
		[],
		[
			Html.await(
				|r| r.id,
				|k, io| Http.get("/row/${k}").send!(io, Http.as_text),
				text("row..."),
				|t| el("span", [], [text(t), text_of(|r| " ${r.note}")]),
				|e| text(Str.inspect(e)),
			),
		],
	)

view : View(Model)
view =
	el(
		"div",
		[],
		[
			Html.await(
				|m| m.id,
				|k, io| fetch_user!(k, io),
				el("p", [attr("id", "pending")], [text("Loading..."), text_of(|m| " (${m.id})")]),
				|u|
					el(
						"div",
						[attr("id", "user")],
						[
							el("p", [], [text("${u.name} has "), text_of(|m| m.count.to_str()), text(" items")]),
							el("button", [attr("id", "pick"), on_click(|m| { ..m, picked: u.id })], [text("Pick")]),
						],
					),
				|e| el("p", [attr("class", "error")], [text(Str.inspect(e))]),
			),
			Html.focus(Lens.new(|m| m.prefs, |m, f| { ..m, prefs: f(m.prefs) }), prefs_view),
			el("ul", [], [Html.each(Lens.new(|m| m.rows, |m, f| { ..m, rows: f(m.rows) }), |r| r.id, row_view)]),
			el("p", [attr("id", "count")], [text_of(|m| "count ${m.count.to_str()}, picked ${m.picked}")]),
		],
	)

# AW9.1: a raw `View.Await` whose start reads its item from the model, env and depth of
# its call (as a handler does), not from its key: `Html.each` lifts it, so the start gets
# the whole model and its item's env, and `Lift`'s arm zooms it at the item's depth.
Grid : { rows : List(Row), groups : List({ id : Str, rows : List(Row) }) }

raw_row : View(Row)
raw_row =
	el(
		"li",
		[],
		[
			Await(
				View.str_fn(|r| r.id),
				text("raw..."),
				|r, _env, _d, _k, ctx, settle!|
					ctx.run!(
						|_io| {
							settle!(text("raw ${r.note}"))
							Ok({})
						},
					),
			),
		],
	)

rows_lens = Lens.new(|g| g.rows, |g, f| { ..g, rows: f(g.rows) })

# A flat each, then an each in an each: the inner item is at depth 1 of the env.
grid_view : View(Grid)
grid_view =
	el(
		"div",
		[],
		[
			el("ul", [attr("id", "flat")], [Html.each(rows_lens, |r| r.id, raw_row)]),
			el(
				"ol",
				[],
				[
					Html.each(
						Lens.new(|g| g.groups, |g, f| { ..g, groups: f(g.groups) }),
						|gr| gr.id,
						el("ul", [], [Html.each(Lens.new(|gr| gr.rows, |gr, f| { ..gr, rows: f(gr.rows) }), |r| r.id, raw_row)]),
					),
				],
			),
		],
	)

grid_check! : Bool, Str, TestHost(Grid) => {}
grid_check! = |ok, label, h|
	if !ok {
		crash "await_block: ${label} failed: ${h.html()}"
	}

grid_step! : TestHost(Grid), Str, Str => {}
grid_step! = |h, label, want| {
	grid_check!(h.html().contains(want), "${label} (shows ${want})", h)
	grid_check!(h.lawful(), "${label} (render law)", h)
}

# The raw starts: await 1 is item 1 of the flat each; await 3 is item 1 of group 0 (env
# [0, 1]), await 4 item 0 of group 1 (env [1, 0]): a zoom at the wrong depth reads
# another item (or traps on a stale index).
grid_steps! : {} => {}
grid_steps! = |{}| {
	g0 = {
		rows: [{ id: "x", note: "X" }, { id: "y", note: "Y" }],
		groups: [{ id: "g", rows: [{ id: "p", note: "P" }, { id: "q", note: "Q" }] }, { id: "h", rows: [{ id: "r", note: "R" }, { id: "s", note: "S" }] }],
	}
	h = TestHost.start(grid_view, g0)
	grid_check!(View.render(grid_view, g0) == h.html(), "15 static render", h)
	grid_check!(h.awaits() == ["x", "y", "p", "q", "r", "s"], "15 awaits", h)
	TestHost.settle!(
		h,
		1,
		script,
		|h1| {
			grid_step!(h1, "16 raw start reads item 1 of the flat each", "<li>raw Y</li>")
			grid_check!(!h1.html().contains("raw X"), "16 only item 1 settled", h1)
			TestHost.settle!(
				h1,
				3,
				script,
				|h2| {
					grid_step!(h2, "17 nested each: group 0, item 1", "<li>raw Q</li>")
					TestHost.settle!(
						h2,
						4,
						script,
						|h3| {
							grid_step!(h3, "18 nested each: group 1, item 0", "<li>raw R</li>")
							grid_check!(h3.awaits() == ["x", "y settled", "p", "q settled", "r settled", "s"], "18 awaits", h3)
							_ = Stdout.line!("await block: raw starts, 4 steps passed, render law at each")
							{}
						},
					)
				},
			)
		},
	)
}

script : Await
script =
	Await.scripted(
		[
			{ method: "GET", url: "/user/1", status: 200, body: "Ada" },
			{ method: "GET", url: "/user/2", status: 404, body: "" },
			# Status 2: the host canceled the request, so the task sees `Canceled`.
			{ method: "GET", url: "/user/3", status: 2, body: "" },
			{ method: "GET", url: "/hello/en", status: 200, body: "hello" },
			{ method: "GET", url: "/hello/fr", status: 200, body: "salut" },
			{ method: "GET", url: "/row/b", status: 200, body: "bee" },
		],
	)

check! : Bool, Str, TestHost(Model) => {}
check! = |ok, label, h|
	if !ok {
		crash "await_block: ${label} failed: ${h.html()}"
	}

# A step's checks: the live DOM contains `want`, and the render law holds.
step! : TestHost(Model), Str, Str => {}
step! = |h, label, want| {
	check!(h.html().contains(want), "${label} (shows ${want})", h)
	check!(h.lawful(), "${label} (render law)", h)
}

main! = |_args| {
	m0 = { id: "1", count: 0, picked: "", prefs: { lang: "en" }, rows: [{ id: "a", note: "A" }, { id: "b", note: "B" }] }
	h = TestHost.start(view, m0)
	# The static render is the pending parts.
	check!(View.render(view, m0) == h.html(), "static render", h)
	step!(h, "1 mount", "Loading... (1)")
	check!(h.awaits() == ["1", "en", "a", "b"], "1 awaits", h)
	h2 = TestHost.write(h, |m| { ..m, count: m.count + 1 })
	step!(h2, "2 count+1 (pending)", "count 1")
	TestHost.settle!(
		h2,
		0,
		script,
		|h3| {
			step!(h3, "3 settle block 0", "Ada has 1 items")
			check!(h3.awaits() == ["1 settled", "en", "a", "b"], "3 awaits", h3)
			h4 = TestHost.write(h3, |m| { ..m, count: m.count + 1 })
			step!(h4, "4 count+1 (the part reads count)", "Ada has 2 items")
			h5 = TestHost.fire_on(h4, "#pick", 0, "click", "")
			step!(h5, "5 click Pick (the handler captured u)", "picked 1")
			TestHost.settle!(
				h5,
				1,
				script,
				|h6| {
					step!(h6, "6 settle block 1 (under focus)", "<b>hello [en]</b>")
					h7 = TestHost.write(h6, |m| { ..m, id: "2" })
					step!(h7, "7 id 1 -> 2: pending again", "Loading... (2)")
					check!(h7.awaits() == ["2", "en settled", "a", "b"], "7 awaits", h7)
					TestHost.settle!(
						h7,
						0,
						script,
						|h8| {
							step!(h8, "8 404: the catch part", "<p class=\"error\">HttpErr(Status({ body: [], headers: [], status: 404, url: \"\" }))</p>")
							h9 = TestHost.write(h8, |m| { ..m, id: "3", prefs: { lang: "fr" } })
							step!(h9, "9 id 2 -> 3, lang en -> fr", "<i>...</i>")
							# A task that ends `Canceled` settles nothing: `next!` is not called.
							TestHost.settle!(h9, 0, script, |hx| check!(Bool.False, "10 a canceled task settled", hx))
							step!(h9, "10 canceled", "Loading... (3)")
							TestHost.settle!(
								h9,
								1,
								script,
								|h11| {
									step!(h11, "11 settle block 1 again (fr)", "<b>salut [fr]</b>")
									# Item b's await (await 3): its part reads the item.
									TestHost.settle!(
										h11,
										3,
										script,
										|h12| {
											step!(h12, "12 settle in item b", "<li><span>bee B</span></li>")
											h13 = TestHost.write(h12, |m| { ..m, rows: m.rows.map(|r| if r.id == "b" { ..r, note: "B2" } else r) })
											step!(h13, "13 item b's note (the part reads the item)", "<span>bee B2</span>")
											# Item a has no script entry: a network error, the catch part.
											TestHost.settle!(
												h13,
												2,
												script,
												|h14| {
													step!(h14, "14 settle in item a", "HttpErr(Network(\"no script entry\"))")
													_ = Stdout.line!("await block: 14 steps passed, render law at each")
													{}
												},
											)
										},
									)
								},
							)
						},
					)
				},
			)
		},
	)
	grid_steps!({})
	Ok({})
}
