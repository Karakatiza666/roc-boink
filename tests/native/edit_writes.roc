# TH2: a template handler with an edit statement takes a Ctx (it reports its edit with
# `Ctx.edit!`), so the pure `TestHost.fire_on` refuses it. `fire_on_with!` runs it: the
# model it leaves is compared, and the reports it sent are printed. The handlers are the
# ones boink makes for `#swap` and `#add` of tests/boink/edits/Edits.boink (Edits.roc,
# `boink_acts_with!`). An `expect` cannot run a handler with a Ctx (an effect), so this
# is a program.
app [main!] {
	core: "../../packages/core/main.roc",
	pf: platform "https://github.com/Karakatiza666/basic-cli/releases/download/0.32.0-boink.1/CbqrJzn3RpXkHWXfzy7ypHX1B9VMYdBNa38L7SnaxrME.tar.zst",
}

import pf.Stdout
import core.Attr
import core.Ctx
import core.TestHost
import core.View

Row : { id : U64, label : Str }

Model : { rows : List(Row), next : U64 }

row : U64 -> Row
row = |id| { id, label: "row ${id.to_str()}" }

start : Model
start = { rows: [row(1), row(2), row(3)], next: 4 }

# `rows = rows.swap(0, 2)`: the bounds check, the report, then the write.
swap : Attr(Model)
swap = On(
	"click =rows",
	4,
	With(
		|m, _env, _d, _ev, ctx| {
			if 0 < m.rows.len() and 2 < m.rows.len() {
				Ctx.edit!(ctx, "swap", "0 2")
				{ ..m, rows: m.rows.swap(0, 2) ?? m.rows }
			} else {
				m
			}
		},
	),
)

# `rows = rows.append(row(next)); next = next + 1`.
add : Attr(Model)
add = On(
	"click =rows next",
	0,
	With(
		|m, _env, _d, _ev, ctx| {
			Ctx.edit!(ctx, "append", "1")
			{ rows: m.rows.append(row(m.next)), next: m.next + 1 }
		},
	),
)

view : View(Model)
view =
	View.el(
		"main",
		[],
		[
			View.el("button", [Static("id", "swap"), swap], [View.text("swap")]),
			View.el("button", [Static("id", "add"), add], [View.text("add")]),
			View.el("ul", [], [Each(|m, _, _| m.rows.map(|r| r.id.to_str()), View.el("li", [], []))]),
		],
	)

# A Ctx that prints each report a handler sends.
printer : Ctx(Model)
printer = TestHost.recorder(
	|sent|
		match sent {
			Said(kind, a, b) => Stdout.line!("report ${kind.to_str()} ${a} ${b}") ?? {}
			Sent(_, _) => Stdout.line!("send") ?? {}
		},
	|_, _| crash "edit_writes runs no tasks",
	TestHost.root,
)

ids : TestHost(Model) -> List(U64)
ids = |h| h.model().rows.map(|r| r.id)

main! = |_args| {
	h = TestHost.start(view, start)
	sw = h.fire_on_with!("#swap", 0, "click", "", printer)
	check!(ids(sw) == [3, 2, 1] and sw.model().next == 4 and sw.lawful(), "swap", sw)?
	ad = h.fire_on_with!("#add", 0, "click", "", printer)
	check!(ids(ad) == [1, 2, 3, 4] and ad.model().next == 5 and ad.lawful(), "add", ad)?
	Stdout.line!("edit writes: 2 models")
}

check! = |ok, label, h| if (ok) Ok({}) else Err(WrongModel(label, Str.inspect(h.model())))
