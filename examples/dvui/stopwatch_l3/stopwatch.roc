app [Model, main] {
	core: "../../../packages/core/main.roc",
	dvui: "../../../packages/dvui/main.roc",
	pf: platform "../../../platforms/dvui/main.roc",
}

import core.App
import dvui.Dvui exposing [button, column, each, every, label, on_click, on_click_with, row, show, text, text_of, window]
import core.View
import core.Lens
import core.Ctx
import core.Stored
import core.Codec

# The stopwatch of examples/stopwatch_l3/app.roc (the web) and examples/macos/stopwatch in the
# DVUI vocabulary, for the specs of examples/stopwatch_l3/specs on the dvui and dvui-walk
# runners (ST1b): `#clock` for the time, the same buttons and texts. `every` counts
# hundredths of a second while it runs. The laps are kept in local storage under "laps", one
# time a line (`Ctx.store!`; on DVUI the app's `boink-storage.json`): `init!` reads
# them back, so a reload (a new start) keeps them. Reset clears them.
# A lap: its number (1 the first) and its time.
Lap : { n : U64, cs : U64 }

# The laps as one value of the app's storage: text, one time a line.
laps_store : Stored(Str)
laps_store = Stored.local("laps", Codec.text)

Model : { cs : U64, running : Bool, laps : List(Lap) }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_flags, ctx| {
	ctx.load!(laps_store, |r| |m| { ..m, laps: r.map_ok(decode) ?? [] })
	{ cs: 0, running: Bool.False, laps: [] }
}

# Hundredths of a second as M:SS.CC.
clock : U64 -> Str
clock = |cs| {
	s = (cs // 100) % 60
	c = cs % 100
	"${(cs // 6000).to_str()}:${if (s < 10) "0" else ""}${s.to_str()}.${if (c < 10) "0" else ""}${c.to_str()}"
}

# The laps as the store keeps them, and back.
encode : List(Lap) -> Str
encode = |laps| Str.join_with(laps.map(|l| l.cs.to_str()), "\n")

decode : Str -> List(Lap)
decode = |stored| stored.split_on("\n").keep_oks(|l| U64.from_str(l)).map_with_index(|cs, i| { n: i + 1, cs })

# The laps with one more at `cs`.
lapped : List(Lap), U64 -> List(Lap)
lapped = |laps, cs| laps.append({ n: laps.len() + 1, cs })

laps_label : List(Lap) -> Str
laps_label = |laps|
	match laps.len() {
		0 => ""
		1 => "1 lap"
		n => "${n.to_str()} laps"
	}

laps_lens : Lens(Model, List(Lap))
laps_lens = Lens.new(|m| m.laps, |m, f| { ..m, laps: f(m.laps) })

view : View(Model)
view =
	window(
		[Dvui.title("Stopwatch")],
		[
			column(
				[Dvui.gap(6)],
				[
					label([Dvui.id("clock")], [text_of(|m| clock(m.cs))]),
					row(
						[Dvui.gap(6)],
						[
							button(
								[
									on_click_with(
										|_m, ctx| {
											ctx.forget!(laps_store, |_| |s| s)
											{ cs: 0, running: Bool.False, laps: [] }
										},
									),
								],
								[text("Reset")],
							),
							button(
								[
									Dvui.disabled_of(|m| !m.running),
									on_click_with(
										|m, ctx| {
											laps = lapped(m.laps, m.cs)
											ctx.store!(laps_store, encode(laps), |_| |s| s)
											{ ..m, laps }
										},
									),
								],
								[text("Lap")],
							),
							button([on_click(|m| { ..m, running: !m.running })], [text_of(|m| if (m.running) "Stop" else "Start")]),
						],
					),
					label([], [text("Laps")]),
					label([], [text_of(|m| laps_label(m.laps))]),
					show(|m| m.laps.is_empty(), label([], [text("Press Lap while the watch runs.")])),
					each(laps_lens, |l| l.n.to_str(), label([], [text_of(|l| "Lap ${l.n.to_str()}: ${clock(l.cs)}")])),
					show(|m| m.running, every(10, |_t, m| { ..m, cs: m.cs + 1 })),
				],
			),
		],
	)
