import Out
import Ctx

## An attribute, property, style or event of an element. Declared before
## `Html` (roc-lang/roc#12237).
Attr(s) := [
	Static(Str, Str),
	AttrOf(Str, Out.Text(s)),
	PropOf(Str, Out.Text(s)),
	BoolOf(Str, Out.Flag(s)),
	StyleOf(Str, Out.Text(s)),

	## A handler: event, mode, function. Mode bits: 1, the write is the list
	## around its item (the scope of the list refreshes); 2, the write is quiet:
	## it changes no list an `each` shows (`Html.on_at`, `on_select`), so the
	## refresh skips the items that are not around the handler; 4, the write
	## changes no item that stays in a list (`Html.on_shape`), so the refresh
	## skips the kept items that are not around the handler (4.6).
	On(Str, U8, Out.Fn(s)),
	OnWith(Str, Ctx.Act(s)),

	## Remove the nearest `each` item when the test is true.
	RemoveIf(Str, Out.Pred(s)),

	## In an item of an `each`: write the list. It gets the event data, the
	## index of the item and the list. `each` makes it an `On` with mode 1.
	OnList(Str, (Str, U64, List(s) -> List(s))),

	## In an item of an `each_sel`: select this item. `each_sel` makes it an
	## `On` with mode 3 that writes the selection.
	Select(Str),
]
