app [Model, main] {
	core: "../../../packages/core/main.roc",
	dvui: "../../../packages/dvui/main.roc",
	pf: platform "../../../platforms/dvui/main.roc",
}

import core.App
import dvui.Dvui
import core.View
import core.Ctx
import core.Lens
import Counter

# Composition without messages: pages as a tag union picked with `switch_on` (a
# misspelled case is a type error), the state of one page through `Lens.case` and
# `focus_try`, a component module (`Counter.roc`) mounted twice with `focus_policy`:
# after every write from inside a counter the parent's `cap` keeps the sum at most
# `limit` (the parent decides, the component stays reusable). The named handlers and
# the policy are tested with `expect` below, with no view and no host.
Pair : { left : Counter.Model, right : Counter.Model, vetoes : I64 }

Page : [Home, Counters(Pair), About]

PageId : [HomeId, CountersId, AboutId]

Model : { page : Page }

limit : I64
limit = 5

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { page: Home }

view : View(Model)
view =
	Dvui.window(
		[Dvui.title("Pages"), Dvui.size(360, 240)],
		[
			Dvui.column(
				[Dvui.pad(16), Dvui.gap(8)],
				[
					Dvui.row(
						[Dvui.gap(8)],
						[
							Dvui.button([Dvui.id("home"), Dvui.on_click(go_home)], [Dvui.text("Home")]),
							Dvui.button([Dvui.id("counters"), Dvui.on_click(go_counters)], [Dvui.text("Counters")]),
							Dvui.button([Dvui.id("about"), Dvui.on_click(|_| { page: About })], [Dvui.text("About")]),
						],
					),
					Dvui.switch_on(page_id, [HomeId, CountersId, AboutId], page_view),
				],
			),
		],
	)

page_id : Model -> PageId
page_id = |m|
	match m.page {
		Home => HomeId
		Counters(_) => CountersId
		About => AboutId
	}

page_view : PageId -> View(Model)
page_view = |id|
	match id {
		HomeId => Dvui.label([], [Dvui.text("Welcome")])
		CountersId =>
			Dvui.focus_try(
				pair_lens,
				Dvui.column(
					[Dvui.gap(4)],
					[
						Dvui.focus_policy(left_lens, cap, Counter.ui),
						Dvui.focus_policy(right_lens, cap, Counter.ui),
						Dvui.label([Dvui.id("vetoes")], [Dvui.text_of(|p| "vetoes: ${p.vetoes.to_str()}")]),
					],
				),
			)
		AboutId => Dvui.label([], [Dvui.text("Pages, components and policies")])
	}

go_home : Model -> Model
go_home = |_| { page: Home }

go_counters : Model -> Model
go_counters = |m|
	match m.page {
		Counters(_) => m
		_ => { page: Counters({ left: Counter.init("left"), right: Counter.init("right"), vetoes: 0 }) }
	}

# The parent's rule, after every write from inside a counter: the sum stays at most
# `limit`. A change over it is vetoed: both counters step back toward zero.
cap : Pair -> Pair
cap = |p|
	if p.left.count + p.right.count > limit {
		{ left: clamp(p.left), right: clamp(p.right), vetoes: p.vetoes + 1 }
	} else {
		p
	}

clamp : Counter.Model -> Counter.Model
clamp = |c| if (c.count > 0) Counter.dec(c) else c

# The pair of counters: one case of the page union.
pair_lens : Lens(Model, Try(Pair, [Other]))
pair_lens = Lens.new(|m| m.page, |m, f| { page: f(m.page) }).compose(
	Lens.case(
		|p| match p {
			Counters(c) => Is(c)
			other => Isnt(other)
		},
		|c| Counters(c),
	),
)

left_lens : Lens(Pair, Counter.Model)
left_lens = Lens.new(|p| p.left, |p, f| { ..p, left: f(p.left) })

right_lens : Lens(Pair, Counter.Model)
right_lens = Lens.new(|p| p.right, |p, f| { ..p, right: f(p.right) })

expect go_counters(go_home({ page: About })).page == Counters({ left: Counter.init("left"), right: Counter.init("right"), vetoes: 0 })

expect {
	p = { left: { label: "l", count: 3 }, right: { label: "r", count: 2 }, vetoes: 0 }
	over = cap({ ..p, left: Counter.inc(p.left) })
	cap(p) == p and over.vetoes == 1 and over.left.count + over.right.count <= limit
}

expect Lens.lawful(left_lens, { left: Counter.init("l"), right: Counter.init("r"), vetoes: 0 }, Counter.inc)
