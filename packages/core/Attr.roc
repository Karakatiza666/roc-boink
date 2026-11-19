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
	## skips the kept items that are not around the handler (4.6).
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
]
