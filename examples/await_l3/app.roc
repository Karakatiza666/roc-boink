app [Model, main] {
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
	pf: platform "../../platforms/web/main.roc",
}

import core.App
import html.Html exposing [attr, class, each, el, on_click, on_click_await, on_click_run, text, text_of]
import core.View
import core.Lens
import core.Ctx
import core.Io
import core.Http
import core.Codec

# Tasks that wait in place, tested by examples/await_l3/specs/await.scm. A request runs in an
# `Io` task (`Http.get(url).send!(io, Http.as_text)`); the timer wait is an experimental
# direct-style `Await` task (docs 11.8), which gives its write at the end and does not hold
# the model, so other events run while it waits.
Item : { id : Str, text : Str }

Model : { count : I64, status : Str, quote : Str, chain : Str, nap : Str, items : List(Item) }

# The requests run in `Ctx` tasks that hold an `Io` (`Html.on_click_run`) and send with `Http`;
# the timer wait stays on `Await`.
load! : Io(Item) => Try({}, [Canceled])
load! = |io| {
	body = Http.get("/slow").send!(io, Http.as_text) ?? "error"
	io.write!(|i| { ..i, text: "${i.id}: ${body}" })
	Ok({})
}

slow! : Io(Model) => Try({}, [Canceled])
slow! = |io| {
	body = Http.get("/slow").send!(io, Http.as_text) ?? "error"
	io.write!(|s| { ..s, status: "done", quote: body })
	Ok({})
}

# Two waits in one task: the second request sends the first body.
chain! : Io(Model) => Try({}, [Canceled])
chain! = |io| {
	first = Http.get("/quote").send!(io, Http.as_text) ?? "none"
	r = Http.post("/echo").body(Codec.text, first).send!(io, Http.response)
	got =
		match r {
			Ok(res) => "${res.status.to_str()} ${Str.from_utf8_lossy(res.body)}"
			Err(Canceled) => return Err(Canceled)
			Err(_) => "error"
		}
	io.write!(|s| { ..s, chain: got })
	Ok({})
}

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| { count: 0, status: "idle", quote: "", chain: "", nap: "", items: [{ id: "i0", text: "i0" }, { id: "i1", text: "i1" }] }

items_lens : Lens(Model, List(Item))
items_lens = Lens.new(|m| m.items, |m, f| { ..m, items: f(m.items) })

# A task in an item: the write goes to that item, also after it moved.
item_view : View(Item)
item_view =
	el(
		"li",
		[],
		[
			text_of(|i| i.text),
			el(
				"button",
				[
					class("load"),
					on_click_run(|i| i, load!),
				],
				[text("load")],
			),
		],
	)

view : View(Model)
view =
	el(
		"div",
		[],
		[
			el("button", [attr("id", "inc"), on_click(|m| { ..m, count: m.count + 1 })], [text_of(|m| "count ${m.count.to_str()}")]),
			# A handler with a Ctx writes "loading" now and starts a task for the rest.
			el(
				"button",
				[
					attr("id", "slow"),
					on_click_run(|m| { ..m, status: "loading" }, slow!),
				],
				[text("slow")],
			),
			# Two waits in one task: the second request sends the first body.
			el(
				"button",
				[
					attr("id", "chain"),
					on_click_run(|m| m, chain!),
				],
				[text("chain")],
			),
			# A timer wait: the task sleeps, then writes with the count of that time.
			el(
				"button",
				[
					attr("id", "nap"),
					on_click_await(
						|aw| {
							aw.sleep!(400)
							aw.sleep!(100)
							|s| { ..s, nap: "woke at count ${s.count.to_str()}" }
						},
					),
				],
				[text("nap")],
			),
			el("p", [attr("id", "napped")], [text_of(|m| m.nap)]),
			el("button", [attr("id", "reverse"), on_click(|m| { ..m, items: m.items.rev() })], [text("reverse")]),
			el("p", [attr("id", "status")], [text_of(|m| m.status)]),
			el("p", [attr("id", "quote")], [text_of(|m| m.quote)]),
			el("p", [attr("id", "chained")], [text_of(|m| m.chain)]),
			el("ul", [], [each(items_lens, |i| i.id, item_view)]),
		],
	)
