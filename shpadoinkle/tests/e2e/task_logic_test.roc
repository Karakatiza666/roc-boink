# Task logic in the test backend, with no browser (docs 11.9). A direct-style
# task runs with `Await.scripted`, an `Await` that answers from a script, and
# `TestHost.run_task!` applies its write. This is a program, not an `expect`:
# an `expect` cannot call an effectful function, and a task is one.
app [main!] {
	pf: platform "https://github.com/niclas-ahden/basic-cli/releases/download/0.29.0/GrSTLEKd6yw8orQ5ByQQVY3Htg59vZYaoHBvQELueiMB.tar.zst",
	shp: "../../../package/core.roc",
}

import pf.Stdout
import shp.Html exposing [attr, el, text_of]
import shp.Await
import shp.TestHost

Model : { count : I64, chain : Str }

# The chain task of shpadoinkle/examples/await.roc: the second request sends the first body.
chain_task! : Await => (Model -> Model)
chain_task! = |aw| {
	first = aw.fetch!("/quote") ?? "none"
	aw.sleep!(100)
	r = aw.request!("POST", "/echo", first.to_utf8())
	|s| { ..s, chain: "${r.status.to_str()} ${Str.from_utf8_lossy(r.body)} at ${s.count.to_str()}" }
}

view : Html(Model)
view = el("p", [attr("id", "chained")], [text_of(|m| m.chain)])

main! = |_args| {
	h = TestHost.start(view, { count: 7, chain: "" })
	script = [
		{ method: "GET", url: "/quote", status: 200, body: "q" },
		{ method: "POST", url: "/echo", status: 201, body: "echoed" },
	]
	h2 = TestHost.run_task!(h, chain_task!, Await.scripted(script))
	expect_eq!(h2.html(), "<p id=\"chained\">201 echoed at 7</p>", Chain)?
	if !h2.lawful() {
		Err(RenderLaw(h2.html()))
	}?
	# No entry for a request: status 0, so `fetch!` gives an error and the task goes on.
	h3 = TestHost.run_task!(h, chain_task!, Await.scripted([]))
	expect_eq!(h3.html(), "<p id=\"chained\">0  at 7</p>", NoScript)?
	Stdout.line!("task logic: 2 checks passed")
}

expect_eq! = |got, want, label| if got == want Ok({}) else Err(Mismatch(label, got))
