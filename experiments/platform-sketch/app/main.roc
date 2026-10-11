app [Model, init, view] { pf: platform "../platform/main.roc" }

import pf.Node

Model : { count : I64, body : Str }

init : Model
init = { count: 0, body: "" }

view : Model -> Node.Node(Model)
view = |m|
	Node.many([
		Node.text(m.count.to_str()),
		Node.button("+1", |_| |s| { ..s, count: s.count + 1 }),
		Node.button("fetch", |ctx| {
			ctx.get!("/x", |body| |s| { ..s, body })
			|s| { ..s, body: "loading" }
		}),
	])
