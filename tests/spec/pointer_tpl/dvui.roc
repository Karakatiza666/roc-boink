app [Model, main] {
	core: "../../../packages/core/main.roc",
	dvui: "../../../packages/dvui/main.roc",
	pf: platform "../../../platforms/dvui/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Input
import dvui.Dvui
import dvui.Prop

# The DVUI app of tests/spec/specs/pointer.scm and pointer_values.scm (row EV8): the elements of
# Pointer.boink with the same ids and texts, on the DVUI walk. The hover chain's outer box is
# taller than the box inside it, so its centre is outside that box (on a real layout the centre
# of an element is in its child when the child fills it). The DVUI host sends an event to one
# handler (no bubbling, no `|prevent`), so the rows of the values test that need either are the
# html app's only. tests/dvui/specs/pointer_dvui.scm uses the canvas and the lock below.
Model : { hov : Str, down : Str, up : Str, click : Str, aux : Str, menu : Str, seq : Str, kb : Str, lp : Str, taps : I64, wheel : Str, drag : Str, moves : I64, away : I64, ta : I64, tb : I64, a : Bool, b : Bool, l1 : Str, l2 : Str, ink : Str, lock : Str, at : Str, outs : Str }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { hov: "", down: "", up: "", click: "", aux: "", menu: "", seq: "", kb: "", lp: "", taps: 0, wheel: "", drag: "", moves: 0, away: 0, ta: 0, tb: 0, a: Bool.False, b: Bool.False, l1: "", l2: "", ink: "", lock: "", at: "", outs: "" }

sign : Bool -> Str
sign = |on| if (on) "+" else "-"

mods_text : Input.Mods -> Str
mods_text = |m| Str.join_with([(m.primary, " primary"), (m.shift, " shift"), (m.alt, " alt"), (m.secondary, " secondary")].keep_if(|(on, _)| on).map(|(_, w)| w), "")

about : Input.PointerEvent -> Str
about = |e| "${Str.inspect(e.button)} ${Str.inspect(e.kind)}${mods_text(e.mods)} id${e.id.to_str()} pr${e.pressure.to_str()} cl${e.clicks.to_str()}"

flag : Bool -> Str
flag = |on| if (on) "T" else "F"

# A point in CSS px, whole (truncated).
pt : F64, F64 -> Str
pt = |x, y| "${x.to_i64_wrap().to_str()},${y.to_i64_wrap().to_str()}"

out : Str, (Model -> Str) -> View(Model)
out = |id, f| Dvui.label([Dvui.id(id)], [Dvui.text_of(f)])

pad : Str, List(Prop(Model, Dvui.Container)) -> View(Model)
pad = |id, props| Dvui.column([Dvui.id(id), Dvui.width(Px(160)), Dvui.height(Px(28))].concat(props), [Dvui.text(id)])

view : View(Model)
view =
	Dvui.window(
		[Dvui.title("Pointer"), Dvui.size(640, 900)],
		[
			Dvui.column(
				[Dvui.gap(2), Dvui.pad(4)],
				[
					# hover: the chain of the pointer; it does not bubble, and a finger has none
					Dvui.column(
						[Dvui.id("outer"), Dvui.width(Px(300)), Dvui.height(Px(90)), Dvui.on_hover(|on, m| { ..m, hov: "${m.hov}O${sign(on)} " })],
						[
							Dvui.row(
								[Dvui.id("mid"), Dvui.on_hover(|on, m| { ..m, hov: "${m.hov}M${sign(on)} " })],
								[Dvui.button([Dvui.id("inner"), Dvui.on_hover(|on, m| { ..m, hov: "${m.hov}I${sign(on)} " }), Dvui.on_pointer(Click, |e, m| { ..m, click: about(e) })], [Dvui.text("go")])],
							),
						],
					),
					out("hov", |m| m.hov),
					# the event of every pointer handler
					pad(
						"pad",
						[
							Dvui.on_pointer(Down, |e, m| { ..m, down: about(e) }),
							Dvui.on_pointer(Up, |e, m| { ..m, up: about(e) }),
							Dvui.on_pointer(Click, |e, m| { ..m, click: about(e) }),
							Dvui.on_pointer(AuxClick, |e, m| { ..m, aux: about(e) }),
							Dvui.on_pointer(ContextMenu, |e, m| { ..m, menu: about(e) }),
						],
					),
					out("down", |m| m.down),
					out("up", |m| m.up),
					out("click", |m| m.click),
					out("aux", |m| m.aux),
					out("menu", |m| m.menu),
					# the order of one action's events
					pad(
						"ctx",
						[
							Dvui.on_pointer(Down, |_, m| { ..m, seq: "${m.seq}down " }),
							Dvui.on_pointer(Up, |_, m| { ..m, seq: "${m.seq}up " }),
							Dvui.on_pointer(Click, |_, m| { ..m, seq: "${m.seq}click " }),
							Dvui.on_pointer(AuxClick, |_, m| { ..m, seq: "${m.seq}aux " }),
							Dvui.on_pointer(ContextMenu, |_, m| { ..m, seq: "${m.seq}menu " }),
						],
					),
					out("seq", |m| m.seq),
					# a key press that clicks
					Dvui.button([Dvui.id("kb"), Dvui.on_pointer(Click, |e, m| { ..m, kb: Str.inspect(e.kind) })], [Dvui.text("kb")]),
					out("kbout", |m| m.kb),
					# a long press and a tap
					pad("lp", [Dvui.on_pointer(ContextMenu, |e, m| { ..m, lp: about(e) }), Dvui.on_click(|m| { ..m, taps: m.taps + 1 })]),
					out("lpout", |m| m.lp),
					out("taps", |m| m.taps.to_str()),
					# the wheel and its zoom
					pad("wh", [Dvui.on_wheel(|w, m| { ..m, wheel: "${w.dy.to_str()} ${if (w.zoom) "zoom" else "scroll"}${mods_text(w.mods)}" })]),
					out("wheel", |m| m.wheel),
					# capture: the drag gets the moves and the end wherever the pointer goes (G7)
					pad(
						"drag",
						[
							Dvui.on_pointer_down({ capture: Bool.True, lock: Bool.False, samples: Bool.False }, |_, m| { ..m, drag: "down" }),
							Dvui.on_pointer(Move, |_, m| { ..m, moves: m.moves + 1 }),
							Dvui.on_pointer(Up, |_, m| { ..m, drag: "up" }),
							Dvui.on_pointer(Cancel, |_, m| { ..m, drag: "cancel" }),
						],
					),
					pad("away", [Dvui.on_pointer(Move, |_, m| { ..m, away: m.away + 1 })]),
					out("dragout", |m| "${m.drag} ${m.moves.to_str()} ${m.away.to_str()}"),
					# no capture: a finger's moves reach the next element
					pad("ta", [Dvui.on_pointer(Move, |_, m| { ..m, ta: m.ta + 1 })]),
					pad("tb", [Dvui.on_pointer(Move, |_, m| { ..m, tb: m.tb + 1 })]),
					out("touch", |m| "${m.ta.to_str()} ${m.tb.to_str()}"),
					# G4: the row's click runs after the checkbox's change, and sees its value
					Dvui.row(
						[Dvui.id("r1"), Dvui.on_click(|m| { ..m, l1: "${m.l1}c${flag(m.a)} " })],
						[Dvui.checkbox([Dvui.id("c1"), Dvui.checked_of(|m| m.a), Dvui.on_toggle(|v, m| { ..m, a: v, l1: "${m.l1}h${flag(v)} " })], [Dvui.text("one")])],
					),
					out("l1", |m| m.l1),
					# the same with a change handler only: the row sees its write
					Dvui.row(
						[Dvui.id("r2"), Dvui.on_click(|m| { ..m, l2: "${m.l2}c${flag(m.b)} " })],
						[Dvui.checkbox([Dvui.id("c2"), Dvui.checked_of(|m| m.b), Dvui.on_toggle(|v, m| { ..m, b: v, l2: "${m.l2}h " })], [Dvui.text("two")])],
					),
					out("l2", |m| m.l2),
					# pointer_dvui.scm: ink with samples, the local point, the lock
					Dvui.canvas(
						[
							Dvui.id("ink"),
							Dvui.width(Px(200)),
							Dvui.height(Px(100)),
							Dvui.on_pointer_down({ capture: Bool.True, lock: Bool.False, samples: Bool.False }, |e, m| { ..m, at: pt(e.local.x, e.local.y) }),
							Dvui.on_pointer_samples(|e, m| if (e.buttons.primary) { ..m, ink: "${m.ink}${e.samples.len().to_str()}@${pt(e.local.x, e.local.y)} " } else m),
						],
						|_| [],
					),
					out("inkout", |m| "${m.at} ${m.ink}"),
					pad("lk", [Dvui.on_pointer_down({ capture: Bool.False, lock: Bool.True, samples: Bool.False }, |e, m| { ..m, lock: "${m.lock}d${e.movement.x.to_i64_wrap().to_str()} " }), Dvui.on_lock(|on, m| { ..m, lock: "${m.lock}lock${sign(on)} " }), Dvui.on_pointer(Move, |e, m| { ..m, lock: "${m.lock}m${if (e.movement.y < 0) "up" else "down"} " })]),
					out("lockout", |m| m.lock),
					Dvui.button(
						[
							Dvui.id("unlock"),
							Dvui.on_click_with(
								|m, ctx| {
									ctx.unlock_pointer!()
									m
								},
							),
						],
						[Dvui.text("unlock")],
					),
				],
			),
		],
	)
