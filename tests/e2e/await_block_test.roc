# Await blocks (`Html.await`, docs/BOINK_TASK_WRITES.md 4) in the test backend, with no
# browser: `TestHost` mounts the pending part, and `TestHost.settle!` runs a block's task
# with `Await.scripted` and swaps in the part of its result. Roc has no mutable cell, so
# the steps after a settle go in its continuation; a failed check crashes the program.
# This is a program, not an `expect`: an `expect` cannot call an effectful function.
app [main!] {
	pf: platform "https://github.com/niclas-ahden/basic-cli/releases/download/0.32.0/3MnQnCrtfe6XS5qx58MnAGU6iWk8i1N24MYfoejcWeax.tar.zst",
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
}

import pf.Stdout
import html.Html exposing [attr, el, text, text_of, on_click]
import core.View
import core.Await
import core.Io
import core.Lens
import core.TestHost

Row : { id : Str, note : Str }

Model : { id : Str, count : U64, picked : Str, prefs : { lang : Str }, rows : List(Row) }

User : { id : Str, name : Str }

fetch_user! : Str, Io({}) => Try(User, [Canceled, HttpErr([Timeout, Network(Str)]), Status(U16), BadUtf8])
fetch_user! = |uid, io| {
	body = io.get_text!("/user/${uid}")?
	Ok({ id: uid, name: body })
}

# The part of a lens: an await inside `focus` (its key and its parts read the part).
prefs_view : View({ lang : Str })
prefs_view =
	Html.await(
		|p| p.lang,
		|k, io| io.get_text!("/hello/${k}"),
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
				|k, io| io.get_text!("/row/${k}"),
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
							step!(h8, "8 404: the catch part", "<p class=\"error\">Status(404)</p>")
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
	Ok({})
}
