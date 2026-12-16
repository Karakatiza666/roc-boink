# Task logic in the test backend, with no browser (docs 5.3). A direct-style
# task runs with `Await.scripted`, an `Await` that answers from a script, and
# `TestHost.run_task!` applies its write; an HTTP task runs on `Io.scripted`. This is a program, not an `expect`:
# an `expect` cannot call an effectful function, and a task is one.
app [main!] {
	pf: platform "https://github.com/Karakatiza666/basic-cli/releases/download/0.32.0-boink.1/CbqrJzn3RpXkHWXfzy7ypHX1B9VMYdBNa38L7SnaxrME.tar.zst",
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
}

import pf.Stdout
import html.Html exposing [attr, each, el, text_of]
import core.View
import core.Await
import core.Ctx
import core.Io
import core.Http
import core.Codec
import core.Lens
import core.TestHost

Model : { count : I64, chain : Str }

# The chain task of examples/await/app.roc: the second request sends the first body. It runs in a
# `Ctx` task that holds an `Io`; here `Io.scripted` answers its requests and the test applies its write.
chain_task! : Io(Model) => Try(Str, [Canceled])
chain_task! = |io| {
	first = Http.get("/quote").send!(io, Http.as_text) ?? "none"
	io.sleep!(100)?
	match Http.post("/echo").body(Codec.text, first).send!(io, Http.response) {
		Ok(r) => Ok("${r.status.to_str()} ${Str.from_utf8_lossy(r.body)}")
		Err(Canceled) => Err(Canceled)
		Err(_) => Ok("error")
	}
}

view : View(Model)
view = el("p", [attr("id", "chained")], [text_of(|m| m.chain)])

main! = |_args| {
	h = TestHost.start(view, { count: 7, chain: "" })
	script = [
		{ method: "GET", url: "/quote", status: 200, body: "q" },
		{ method: "POST", url: "/echo", status: 201, body: "echoed" },
	]
	got2 = chain_task!(Io.scripted({ count: 7, chain: "" }, script))?
	h2 = TestHost.write(h, |s| { ..s, chain: "${got2} at ${s.count.to_str()}" })
	expect_eq!(h2.html(), "<p id=\"chained\">201 echoed at 7</p>", Chain)?
	if !h2.lawful() {
		Err(RenderLaw(h2.html()))
	}?
	# No entry for a request: a network error, so the task goes on with its default.
	got3 = chain_task!(Io.scripted({ count: 7, chain: "" }, []))?
	h3 = TestHost.write(h, |s| { ..s, chain: "${got3} at ${s.count.to_str()}" })
	expect_eq!(h3.html(), "<p id=\"chained\">error at 7</p>", NoScript)?
	# The other waits, in a task of an `each` item, through the lens to that item.
	w = TestHost.start(waits_view, { items: [{ id: "a", text: "" }, { id: "b", text: "" }] })
	waits = [
		{ method: "DIGEST", url: "SHA-256", status: 200, body: "hash" },
		{ method: "DIGEST_FILE", url: "SHA-1", status: 200, body: "file" },
		{ method: "NOW", url: "", status: 200, body: "1700000000000" },
		{ method: "URL", url: "", status: 200, body: "/here" },
		{ method: "PORT", url: "double", status: 200, body: "42" },
	]
	w2 = TestHost.run_task_in!(w, item_lens("b"), waits_task!, Await.scripted(waits))
	expect_eq!(w2.html(), "<ul><li>a: </li><li>b: 68617368 66696c65 1700000000000 /here 42 none</li></ul>", Waits)?
	if !w2.lawful() {
		Err(RenderLaw(w2.html()))
	}?
	# The start modes (F4): each op and say! of the tasks below prints a line.
	modes!({})
	Stdout.line!("task logic: 4 checks passed")
}

expect_eq! = |got, want, label| if got == want Ok({}) else Err(Mismatch(label, got))

Item : { id : Str, text : Str }

waits_view : View({ items : List(Item) })
waits_view = el("ul", [], [each(Lens.new(|m| m.items, |m, f| { ..m, items: f(m.items) }), |i| i.id, el("li", [], [text_of(|i| "${i.id}: ${i.text}")]))])

# The lens to the item with key `id`.
item_lens : Str -> Lens({ items : List(Item) }, Item)
item_lens = |id|
	Lens.new(
		|m| m.items.find_first(|i| i.id == id) ?? { id, text: "" },
		|m, f| { ..m, items: m.items.map(|i| if i.id == id f(i) else i) },
	)

# A task with each wait of Await but HTTP and sleep. "missing" has no script entry.
waits_task! : Await => (Item -> Item)
waits_task! = |aw| {
	h = Ctx.to_hex(aw.digest!(Sha256, [1, 2]))
	f = Ctx.to_hex(aw.digest_file!(Sha1, 3))
	t = aw.now!()
	u = aw.current_url!()
	p = aw.port_call!("double", "21") ?? "none"
	q = aw.port_call!("missing", "1") ?? "none"
	|i| { ..i, text: "${h} ${f} ${t.to_str()} ${u} ${p} ${q}" }
}

# A host for the start modes: kind 117 (`io.op!(17, ...)`, take the key) answers 7, held,
# for the key "held" and 200 for any other; a task runs at once.
modes_aw : Await
modes_aw = Await.new(
	|kind, num, a, _, _| {
		_ = Stdout.line!("op ${kind.to_str()} ${num.to_str()} ${a}")
		{ status: if (a == "held") 7 else 200, body: [] }
	},
)

modes_ctx : Ctx(Model)
modes_ctx = {
	send!: |q|
		match q {
			Task(task!) => {
				_ = task!(modes_aw)
				{}
			}
			Reply(_, _) => {}
		},
	say!: |kind, a, _| {
		_ = Stdout.line!("say ${kind.to_str()} ${a}")
		{}
	},
	access!: |_, _| ({ count: 0, chain: "" }, []),
}

ran! : Str => (Io(Model) => Try({}, [Canceled]))
ran! = |name| |_io| {
	_ = Stdout.line!("ran ${name}")
	Ok({})
}

# `first!` takes its key in first-wins mode (num 1) and runs only on 200; `latest!` cancels
# (say 1) and takes it in newest-wins mode (num 0); `root()` says 11 before a task start and
# makes a cancel the root's (say 12); `io.first!` starts a child in first-wins mode.
modes! : {} => {}
modes! = |{}| {
	modes_ctx.first!("free", ran!("first free"))
	modes_ctx.first!("held", ran!("first held"))
	modes_ctx.latest!("k", ran!("latest"))
	modes_ctx.root().run!(ran!("root run"))
	modes_ctx.root().first!("held", ran!("root first held"))
	modes_ctx.root().cancel!("k")
	modes_ctx.run!(
		|io| {
			io.first!("held", ran!("io first held"))
			io.first!("free", ran!("io first free"))
			Ok({})
		},
	)
}
