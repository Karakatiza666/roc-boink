app [Model, main] {
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
	pf: platform "../../../platforms/blitz/main.roc",
}

import core.App
import html.Html exposing [attr, attr_of, el, on_click, show, text, text_of]
import core.Ctx
import core.Io
import core.View
import pf.Desktop

# Links and the OS opener (DF5, OP2): an `<a href>` opens http, https and mailto, and nothing
# else. links.scm clicks them on the Blitz spec driver, whose opener records its arguments, and
# enter.scm presses Enter on them (LK1);
# check.py clicks some in a real window with a fake `xdg-open` (scripts/blitz.sh window).
Model : { clicks : U64, dyn : Str, guard : Bool, said : Str }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { clicks: 0, dyn: "/start", guard: False, said: "nothing" }

link : Str, Str -> View(Model)
link = |id, href| el("div", [], [el("a", [attr("id", id), attr("href", href)], [text(id)])])

opened! : Str, Try({}, [OpenFailed(Str), NotGranted, Canceled]), Io(Model) => Try({}, [Canceled])
opened! = |what, r, io| {
	said =
		match r {
			Ok(_) => "ok"
			Err(OpenFailed(why)) => "failed: ${why}"
			Err(NotGranted) => "not granted"
			Err(Canceled) => "canceled"
		}
	io.write!(|m| { ..m, said: "${what} ${said}" })
	Ok({})
}

button : Str, (Io(Model) => Try({}, [Canceled])) -> View(Model)
button = |id, task!| el("button", [attr("id", id), Html.on_click_run(|m| m, task!)], [text(id)])

view : View(Model)
view =
	el(
		"main",
		[],
		[
			link("http", "http://a.example/p?q=1#f"),
			link("https", "https://a.example"),
			link("mailto", "mailto:ada@a.example"),
			link("upper", "HTTPS://A.EXAMPLE/X"),
			link("tabbed", "\u(1) ht\ttp\ns://a.example/\u(1f)"),
			link("shell", "https://a.example/$(touch x);`touch y`"),
			link("file", "file:///etc/hostname"),
			link("js", "javascript:alert(1)"),
			link("js-tab", "\tJava\nScript:alert(1)"),
			link("smb", "smb://host/share"),
			link("ms", "ms-settings:display"),
			link("tel", "tel:1"),
			link("data", "data:text/html,a"),
			link("vbscript", "vbscript:a"),
			link("ftp", "ftp://a.example/"),
			link("custom", "my-app+x.y:run"),
			link("option", "--help"),
			link("internal", "/about?x=1#y"),
			link("asset", "asset:logo.png"),
			link("fragment", "#end"),
			el("div", [], [el("a", [attr("id", "outer"), attr("href", "https://a.example/outer")], [el("b", [attr("id", "inner")], [text("inner")])])]),
			el("div", [], [el("a", [attr("id", "clicks"), attr("href", "https://a.example/clicks"), on_click(|m| { ..m, clicks: m.clicks + 1 })], [text_of(|m| "clicks ${m.clicks.to_str()}")])]),
			el("div", [], [el("a", [attr("id", "dyn"), attr_of("href", |m| m.dyn)], [text("dyn")])]),
			el("div", [], [el("a", [attr("id", "none")], [text("none")])]),
			el("button", [attr("id", "to-https"), on_click(|m| { ..m, dyn: "https://a.example/dyn" })], [text("to-https")]),
			el("button", [attr("id", "to-js"), on_click(|m| { ..m, dyn: "javascript:dyn" })], [text("to-js")]),
			button("open", |io| opened!("open", Desktop.open!(io, "my-app:x;$(y)"), io)),
			button("open-option", |io| opened!("open", Desktop.open!(io, "--help"), io)),
			button("notify", |io| opened!("notify", Desktop.notify!(io, "--help", "-b"), io)),
			el("div", [], [el("a", [attr("id", "tabbed-none"), attr("tabindex", "0"), on_click(|m| { ..m, clicks: m.clicks + 1 })], [text("tabbed-none")])]),
			el("div", [], [el("a", [attr("id", "parent"), attr("href", "https://a.example/parent")], [el("span", [attr("id", "child"), attr("tabindex", "0")], [text("child")]), el("button", [attr("id", "child-button"), attr("type", "button")], [text("child-button")])])]),
			el("button", [attr("id", "guard"), on_click(|m| { ..m, guard: !m.guard })], [text_of(|m| if m.guard "Enter is prevented" else "Enter is not prevented")]),
			show(|m| m.guard, Html.keyboard("keydown", ["Enter"], True, |_, m| { ..m, said: "Enter" })),
			el("p", [attr("id", "said")], [text_of(|m| m.said)]),
			el("p", [attr("id", "end")], [text("end "), el("a", [attr("id", "bad"), attr("href", "https://")], [text("bad")])]),
		],
	)
