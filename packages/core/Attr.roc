import Out
import Ctx

## An attribute, property, style or event of an element. Declared before
## `View` (roc-lang/roc#12237).
Attr(s) := [
	Static(Str, Str),

	## A hole: kind, name, text. Kinds: 11 property (an HTML attribute), 12 live
	## widget state (an HTML property: a value the user edits, such as the text
	## of an input, written only when it differs from the widget's own), 13 flag
	## (an HTML boolean attribute; "" is false), 14 style property. The names
	## are a contract between a frontend and its platform. One variant for all
	## kinds: each variant costs code in each lift (docs 7.2).
	Hole(U8, Str, Out.Text(s)),

	## A handler: event, mode, function. Mode bits: 1, the write is the list
	## around its item (the scope of the list refreshes); 2, the write is quiet:
	## it changes no list an `each` shows (`Html.on_at`, `on_select`), so the
	## refresh skips the items that are not around the handler; 4, the write
	## changes no item that stays in a list (`Html.on_shape`), so the refresh
	## skips the kept items that are not around the handler (4.6); 8, drop self:
	## a `remove_if` in a stored list, which removes its own item or nothing
	## (`Ctx.Zoom.drop_self`; the op has it as `n` 1, docs/SHPADOINKLE_WRITES.md 3.3).
	## Event names are a contract between a frontend and its platform.
	## The function is `Pure(Out.Fn(s))`, or `With(Ctx.Act(s))` for a handler
	## that gets a Ctx. One variant for both: each variant costs code in each lift.
	On(Str, U8, [Pure(Out.Fn(s)), With(Ctx.Act(s))]),

	## Remove the nearest `each` item when the test is true.
	RemoveIf(Str, Out.Pred(s)),

	## In an item of an `each`: write the list. It gets the event data, the
	## index of the item and the list. `each` makes it an `On` with mode 1.
	OnList(Str, (Str, U64, List(s) -> List(s))),

	## In an item of an `each_sel`: select this item. `each_sel` makes it an
	## `On` with mode 3 that writes the selection.
	Select(Str),
].{

	## A performance hint on a handler: its write changes no list that an
	## `each` shows (mode bit 2), so the refresh does not call the keys holes
	## and skips the items that are not around the handler. With gated lists
	## (`Lift.each_eq`, the `Dvui.each` default) a plain handler is already
	## cheap: the hint only saves the O(n) compare of a very large list. A wrong
	## hint leaves the view stale; the check host reports it. On an attribute
	## that is not a handler it does nothing. `Html.on_input_at(lens, f)` is
	## `Html.on_input(|v, m| lens.modify(m, |a| f(v, a))).quiet()`.
	quiet : Attr(s) -> Attr(s)
	quiet = |a| with_mode(a, 2)

	## A performance hint on a handler: its write changes no item that stays in
	## a list (it adds, removes or moves items), so kept items are not compared
	## or refreshed (mode bit 4). The check host reports a wrong hint.
	## `Html.on_click_shape(f)` is `Html.on_click(f).keeps_items()`.
	keeps_items : Attr(s) -> Attr(s)
	keeps_items = |a| with_mode(a, 4)

	## The places a handler writes, as labels (docs/SHPADOINKLE_WRITES.md 3.1):
	## paths of the model split by a space, relative to the `Lift.scope` around it.
	## `on_keydown(add).writes("draft todos")`. A host with read sets then skips the
	## holes whose labels these miss; without labels a handler writes its scope, or
	## all at the root. A promise: the check host reports a hole that a write
	## changed but its labels missed. The labels follow the event after a space;
	## the host splits them off. On an attribute that is not a handler it does nothing.
	writes : Attr(s), Str -> Attr(s)
	writes = |a, labels|
		match a {
			On(e, m, f) => On("${e} ${labels}", m, f)
			_ => a
		}
}

# Set a mode bit of a handler. The op code is 20 + the mode, so codes stay in 20 to 27.
with_mode : Attr(s), U8 -> Attr(s)
with_mode = |a, bit|
	match a {
		On(e, m, f) => On(e, m.bitwise_or(bit), f)
		_ => a
	}
