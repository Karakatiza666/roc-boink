## The two menus of the header: which one is open, and what a mouse or a pen over it does. A tap and
## the keyboard only click. `pending` is a change that waits for its timer (SiteHeader.boink).
import core.Input

Menus :: {}.{
	Menu : [Docs, Tutorial]

	## `by_hover`: the pointer opened it, so its first click keeps it open. `swapped`: it took the place
	## of the other one, so neither of the two slides.
	State : { shown : [Closed, Docs, Tutorial], pending : [Idle, Opening([Docs, Tutorial]), Leaving], by_hover : Bool, swapped : Bool }

	closed : State
	closed = { shown: Closed, pending: Idle, by_hover: Bool.False, swapped: Bool.False }

	click : State, [Docs, Tutorial], [Mouse, Pen, Touch, Keyboard] -> State
	click = |s, menu, kind|
		if shows(s, menu) {
			if (s.by_hover and (kind == Mouse or kind == Pen)) { ..s, by_hover: Bool.False, pending: Idle } else Menus.closed
		} else {
			{ shown: widen(menu), pending: Idle, by_hover: Bool.False, swapped: s.shown != Closed }
		}

	## The pointer came over the button of `menu` (`over`) or left it. A menu opens, or takes the place
	## of the other one, when the time of `pending` is over. So a pointer that only crosses a button, as
	## on the way from "Docs" down to a row far to the right, changes nothing.
	hover_button : State, [Docs, Tutorial], Bool -> State
	hover_button = |s, menu, over|
		if (!over) {
			leave(s)
		} else if shows(s, menu) {
			{ ..s, pending: Idle }
		} else {
			{ ..s, pending: Opening(menu) }
		}

	## The pointer came over the open menu or left it.
	hover_menu : State, Bool -> State
	hover_menu = |s, over| if over { ..s, pending: Idle } else leave(s)

	## The time of `pending` is over.
	elapse : State -> State
	elapse = |s|
		match s.pending {
			Idle => s
			Opening(menu) => { shown: widen(menu), pending: Idle, by_hover: Bool.True, swapped: s.shown != Closed }
			Leaving => Menus.closed
		}
}

shows : Menus.State, [Docs, Tutorial] -> Bool
shows = |s, menu| s.shown == widen(menu)

widen : [Docs, Tutorial] -> [Closed, Docs, Tutorial]
widen = |menu|
	match menu {
		Docs => Docs
		Tutorial => Tutorial
	}

leave : Menus.State -> Menus.State
leave = |s| { ..s, pending: if (s.shown == Closed) Idle else Leaving }

hovered : Menus.State
hovered = Menus.elapse(Menus.hover_button(Menus.closed, Docs, Bool.True))

expect hovered.shown == Docs
expect Menus.click(hovered, Docs, Mouse).shown == Docs
expect Menus.click(Menus.click(hovered, Docs, Mouse), Docs, Mouse).shown == Closed
expect Menus.click(hovered, Docs, Keyboard).shown == Closed
expect Menus.elapse(Menus.hover_button(Menus.hover_button(Menus.closed, Docs, Bool.True), Docs, Bool.False)).shown == Closed
expect Menus.elapse(Menus.hover_button(hovered, Docs, Bool.False)).shown == Closed

## From the button of the open menu onto the other one.
crossing : Menus.State
crossing = Menus.hover_button(Menus.hover_button(hovered, Docs, Bool.False), Tutorial, Bool.True)

expect crossing.shown == Docs
expect Menus.elapse(crossing).shown == Tutorial
expect Menus.elapse(crossing).swapped
expect Menus.elapse(Menus.hover_menu(Menus.hover_button(crossing, Tutorial, Bool.False), Bool.True)).shown == Docs
expect Menus.click(crossing, Tutorial, Mouse).shown == Tutorial
