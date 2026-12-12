import html.Html
import core.View
import core.Lens
import core.Ctx
import core.Remote
import core.Http

## Compile check: a reply is typed on the part it is registered in, through
## `each` and `focus`. A wrong reply type is a type error (see the doc, section 10).
CtxTyping :: [].{
	Item : { id : Str, body : Str }

	Model : { items : List(CtxTyping.Item), page : { title : Str } }

	view : View(CtxTyping.Model)
	view =
		Html.el(
			"div",
			[],
			[
				# The reply gets the body and changes this item.
				Html.each(
					items_lens,
					|i| i.id,
					Html.el(
						"button",
						[
							Html.on_click_with(
								|i, ctx| {
									ctx.run!(Http.get("/item/${i.id}").task(Http.response, |r| |it| { ..it, body: body_of(r) }))
									{ ..i, body: "loading" }
								},
							),
						],
						[Html.text_of(|i| i.body)],
					),
				),
				# The reply changes the focused part.
				Html.focus(
					page_lens,
					Html.el(
						"button",
						[
							Html.on_click_with(
								|p, ctx| {
									ctx.after!(100, |pp| { ..pp, title: "later" })
									p
								},
							),
						],
						[Html.text_of(|p| p.title)],
					),
				),
			],
		)
}

body_of : Try(Http.Response, Http.Problem) -> Str
body_of = |r|
	match r {
		Ok(resp) => Str.from_utf8_lossy(resp.body)
		Err(_) => "error"
	}

items_lens : Lens(CtxTyping.Model, List(CtxTyping.Item))
items_lens = Lens.new(|m| m.items, |m, f| { ..m, items: f(m.items) })

page_lens : Lens(CtxTyping.Model, { title : Str })
page_lens = Lens.new(|m| m.page, |m, f| { ..m, page: f(m.page) })

expect Html.render(CtxTyping.view, { items: [{ id: "a", body: "x" }], page: { title: "t" } }) == "<div><!--boink:each--><button>x</button><!--/boink:each--><button>t</button></div>"

## `Remote.of`: `Ok` is `Ready`, `Err` is `Failed`.
expect {
	ok : Remote(Str, [Oops])
	ok = Remote.of(Ok("x"))
	bad : Remote(Str, [Oops])
	bad = Remote.of(Err(Oops))
	ok == Ready("x") and bad == Failed(Oops)
}
