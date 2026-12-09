app [Model, main] {
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
	pf: platform "../../../platforms/blitz/main.roc",
}

import core.App
import html.Html exposing [attr, el, text]
import core.Io
import core.View
import core.Ctx
import pf.Desktop

# Milestone M4: images and the network (images.txt). The decision: the platform never
# downloads a remote URL for `<img>`, CSS `url()` or `<link>` at run time; such a URL is
# refused and reported once on standard error. Images are embedded (`Desktop.add_assets!`,
# `asset:NAME`). Image bytes the app gets at run time (its own HTTP call, a file) are shown
# the same way: a task adds them as an asset, then points the `src` at it.
Model : { src : Str }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { src: "" }

## An asset from bytes (`Desktop.add_assets!` takes anything with `name` and `bytes`).
Image := { name : Str, bytes : List(U8) }.{
	name : Image -> Str
	name = |Image.{ name: n, .. }| n

	bytes : Image -> List(U8)
	bytes = |Image.{ bytes: b, .. }| b
}

## Bytes the app got at run time (here made in place; a real app would `io.request!` them).
dot : Str
dot = "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"40\" height=\"20\"><rect width=\"40\" height=\"20\" fill=\"#c03\"/></svg>"

load! : Io(Model) => Try({}, [Canceled])
load! = |io| {
	io.sleep!(10)?
	Desktop.add_assets!([Image.{ name: "dot.svg", bytes: Str.to_utf8(dot) }])
	io.write!(|_| { src: "asset:dot.svg" })
	Ok({})
}

view : View(Model)
view =
	el(
		"main",
		[],
		[
			Html.task("load", load!),
			el("p", [], [text("remote:")]),
			el("img", [attr("id", "remote"), attr("src", "https://example.com/logo.png")], []),
			el("p", [], [text("from data:")]),
			el("img", [attr("id", "data"), Html.attr_of("src", |m| m.src)], []),
		],
	)
