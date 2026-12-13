app [Model, main] {
	pf: platform "../../platforms/web/main.roc",
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
}

import core.App
import html.Html exposing [attr, class, each, el, on_click, on_click_await, on_click_with, text, text_of]
import core.View
import core.Lens
import core.Ctx
import core.Await

# Experimental direct-style tasks (docs 11.8), tested by
# examples/await/specs/await.scm. A task waits in place for a response
# (`await_get!(aw, url)`) and gives the write at the end. It does not hold the
# model, so other events run while it waits.
Item : { id : Str, text : Str }

Model : { count : I64, status : Str, quote : Str, chain : Str, nap : Str, items : List(Item) }

# `Await` has no `Io` (an `Io` is made from a `Ctx` task by `Io.of_task`), so `Http.send!` cannot run in
# an `Await` task; a request there is kind 1 of `wait!` (status 0: no response).
await_send! : Await, Str, Str, List(U8) => { status : U16, body : List(U8) }
await_send! = |aw, method, url, body| aw.op!(1, 0, method, url, body)

# The body of a GET as text, or `NetworkError`.
await_get! : Await, Str => Try(Str, [NetworkError])
await_get! = |aw, url| {
	r = await_send!(aw, "GET", url, [])
	if r.status == 0 Err(NetworkError) else Ok(Str.from_utf8_lossy(r.body))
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
					on_click_await(
						|aw| {
							body = await_get!(aw, "/slow") ?? "error"
							|i| { ..i, text: "${i.id}: ${body}" }
						},
					),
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
					on_click_with(
						|m, ctx| {
							ctx.spawn!(
								|aw| {
									body = await_get!(aw, "/slow") ?? "error"
									|s| { ..s, status: "done", quote: body }
								},
							)
							{ ..m, status: "loading" }
						},
					),
				],
				[text("slow")],
			),
			# Two waits in one task: the second request sends the first body.
			el(
				"button",
				[
					attr("id", "chain"),
					on_click_await(
						|aw| {
							first = await_get!(aw, "/quote") ?? "none"
							r = await_send!(aw, "POST", "/echo", first.to_utf8())
							|s| { ..s, chain: "${r.status.to_str()} ${Str.from_utf8_lossy(r.body)}" }
						},
					),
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
