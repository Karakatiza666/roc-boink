app [Model, main] {
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
	pf: platform "../../platforms/web/main.roc",
}

import core.App
import html.Html exposing [attr, class, class_of, each, each_sel, el, focus, focus_try, on_blur, on_click, on_click_select, on_click_with, on_list, scope, show, text, text_of]
import core.View
import core.Lens
import core.Ctx

# Reproductions of the bugs found in the review of the block host
# (tests/e2e/review_l3_test.roc, docs 11.10).
#
# 1. Nested selection: the selected group shows its entries, an `each_sel`
#    with its own selection. A click on a group selects it: the old group must
#    lose its class and its entries.
Entry : { id : Str }

Group : { id : Str, entries : List(Entry), pick : Str }

# 2. A sorted list of names. Typing in a name sorts the list, so the focused
#    input moves. A move of a focused element fires `blur` while the runtime
#    applies the ops.
Name : { id : Str, name : Str, blurs : U64 }

# 3. A `blur` handler on a box with an input in it. `blur` does not bubble:
#    the box never has the focus, so its handler never runs.
#
# 4. Two label scopes, "ra" and "rb", with a `focus` of the same lens: their labels
#    miss what they read, a broken promise on purpose.
#    The write in "ra" makes the `focus_try` in "rb" an `Err`. The check mode
#    must tell the broken promise, not crash in the hidden part.
#
# 5. A late reply after the block slot of its item was used 4096 times: an
#    item of "left" starts a timer, the item goes, a `show` uses its block
#    slot again and again, then an item of "right" gets the slot.
Late : { id : Str, n : I64 }

#
# 6. A form in a `show` closes itself on send and starts a timer. The reply
#    writes the model around the form, which is still there.
Model : { groups : List(Group), sel : Str, names : List(Name), box_blurs : U64, r : Try(I64, [None]), left : List(Late), right : List(Late), flip : Bool, form : Bool, saved : U64 }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| { groups: ["g1", "g2", "g3"].map(new_group), sel: "g3", names: [("n1", "a"), ("n2", "b"), ("n3", "c")].map(|(id, name)| { id, name, blurs: 0 }), box_blurs: 0, r: Ok(5), left: [{ id: "a", n: 0 }], right: [], flip: False, form: True, saved: 0 }

new_group : Str -> Group
new_group = |id| { id, entries: [{ id: "${id}a" }, { id: "${id}b" }], pick: "${id}a" }

groups_lens : Lens(Model, List(Group))
groups_lens = Lens.new(|m| m.groups, |m, f| { ..m, groups: f(m.groups) })

sel_lens : Lens(Model, Str)
sel_lens = Lens.new(|m| m.sel, |m, f| { ..m, sel: f(m.sel) })

entries_lens : Lens(Html.Sel(Group), List(Entry))
entries_lens = Html.Sel.lens({}).compose(Lens.new(|g| g.entries, |g, f| { ..g, entries: f(g.entries) }))

pick_lens : Lens(Html.Sel(Group), Str)
pick_lens = Html.Sel.lens({}).compose(Lens.new(|g| g.pick, |g, f| { ..g, pick: f(g.pick) }))

entry_view : View(Html.Sel(Entry))
entry_view = el("i", [class_of(|w| if (w.selected()) "on" else "off"), on_click_select({})], [text_of(|w| w.item().id)])

group_view : View(Html.Sel(Group))
group_view =
	el(
		"li",
		[attr("id", "x"), class_of(|w| if (w.selected()) "on" else "off")],
		[
			el("button", [class("pick"), on_click_select({})], [text_of(|w| w.item().id)]),
			show(|w| w.selected(), el("span", [], [each_sel(entries_lens, |e| e.id, pick_lens, entry_view)])),
		],
	)

names_lens : Lens(Model, List(Name))
names_lens = Lens.new(|m| m.names, |m, f| { ..m, names: f(m.names) })

# Set the name of item `i`, then sort by the first letter of the name.
rename : Str, U64, List(Name) -> List(Name)
rename = |v, i, xs| (xs.update(i, |x| { ..x, name: v }) ?? xs).sort_with(|a, b| order(first_byte(a.name), first_byte(b.name)))

first_byte : Str -> U8
first_byte = |t| t.to_utf8().first() ?? 0

order : U8, U8 -> [Before, Same, After]
order = |a, b| if (a < b) Before else if (a > b) After else Same

name_view : View(Name)
name_view =
	el(
		"li",
		[],
		[
			el("input", [attr("class", "name"), on_list("input", rename), on_blur(|x| { ..x, blurs: x.blurs + 1 })], []),
			text_of(|x| "${x.id}=${x.name}:${x.blurs.to_str()}"),
		],
	)

r_lens : Lens(Model, Try(I64, [None]))
r_lens = Lens.new(|m| m.r, |m, f| { ..m, r: f(m.r) })

same : {} -> Lens(a, a)
same = |{}| Lens.new(|a| a, |a, f| f(a))

left_lens : Lens(Model, List(Late))
left_lens = Lens.new(|m| m.left, |m, f| { ..m, left: f(m.left) })

right_lens : Lens(Model, List(Late))
right_lens = Lens.new(|m| m.right, |m, f| { ..m, right: f(m.right) })

late_view : View(Late)
late_view =
	el(
		"b",
		[],
		[
			text_of(|x| "${x.id}:${x.n.to_str()}"),
			el(
				"button",
				[
					class("later"),
					on_click_with(
						|x, ctx| {
							ctx.after!(300, |y| { ..y, n: y.n + 1 })
							x
						},
					),
				],
				[text("later")],
			),
		],
	)

button : Str, (Model -> Model) -> View(Model)
button = |id, f| el("button", [attr("id", id), on_click(f)], [text(id)])

view : View(Model)
view =
	el(
		"div",
		[],
		[
			el("ul", [attr("id", "groups")], [each_sel(groups_lens, |g| g.id, sel_lens, group_view)]),
			el("ol", [attr("id", "names")], [each(names_lens, |x| x.id, name_view)]),
			el("div", [attr("id", "box"), on_blur(|m| { ..m, box_blurs: m.box_blurs + 1 })], [el("input", [attr("id", "inner")], []), text_of(|m| m.box_blurs.to_str())]),
			el("button", [attr("id", "other")], [text("other")]),
			scope("ra", focus(r_lens, el("button", [attr("id", "rclear"), on_click(|_| Err(None))], [text("clear")]))),
			el("p", [attr("id", "left")], [each(left_lens, |x| x.id, late_view)]),
			el("p", [attr("id", "right")], [each(right_lens, |x| x.id, late_view)]),
			button("dropleft", |m| { ..m, left: [] }),
			button("addright", |m| { ..m, right: [{ id: "b", n: 0 }] }),
			button("flip", |m| { ..m, flip: !m.flip }),
			show(|m| m.flip, el("i", [], [text("flip")])),
			show(
				|m| m.form,
				el(
					"button",
					[
						attr("id", "send"),
						on_click_with(
							|m, ctx| {
								ctx.after!(50, |x| { ..x, saved: x.saved + 1 })
								{ ..m, form: False }
							},
						),
					],
					[text("send")],
				),
			),
			el("p", [attr("id", "saved")], [text_of(|m| m.saved.to_str())]),
			scope("rb", focus(r_lens, el("p", [attr("id", "rshow")], [focus_try(same({}), text_of(|n| n.to_str()))]))),
			text("end"),
		],
	)
