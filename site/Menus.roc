## The two menus of the header: which one is open, and what a mouse or a pen over a button does. A tap
## and the keyboard only click. `pending` is a change that waits for its timer (SiteHeader.boink).
import core.Input

Menus :: {}.{
	## `button`: the one that opened the menu. `PlatformName`, over the list of pages, is a second button
	## of the Docs menu (PlatformButton.boink). `by_hover`: the pointer opened it, so its first click keeps
	## it open. `still`: the menu comes with no slide. `enter`: the focus goes to its first row.
	State : { shown : [Closed, Docs, Tutorial], button : [DocsName, TutorialName, PlatformName], pending : [Idle, Opening([DocsName, TutorialName, PlatformName]), Leaving], by_hover : Bool, still : Bool, enter : Bool }

	closed : State
	closed = { shown: Closed, button: DocsName, pending: Idle, by_hover: Bool.False, still: Bool.False, enter: Bool.False }

	click : State, [DocsName, TutorialName, PlatformName], [Mouse, Pen, Touch, Keyboard] -> State
	click = |s, button, kind|
		if shows(s, button) {
			if (s.by_hover and (kind == Mouse or kind == Pen)) { ..s, by_hover: Bool.False, pending: Idle } else Menus.closed
		} else {
			# A menu that slides is still invisible when it gets the focus, and would not take it.
			enter = button == PlatformName
			{ ..open(s, button), still: enter or s.shown != Closed, enter }
		}

	## The pointer came over `button` (`over`) or left it. A menu opens, or takes the place of the other
	## one, when the time of `pending` is over. So a pointer that only crosses a button, as on the way
	## from "Docs" down to a row far to the right, changes nothing.
	hover_button : State, [DocsName, TutorialName, PlatformName], Bool -> State
	hover_button = |s, button, over|
		if (!over) {
			leave(s)
		} else if shows(s, button) {
			{ ..s, pending: Idle }
		} else {
			{ ..s, pending: Opening(button) }
		}

	## The pointer came over the open menu or left it.
	hover_menu : State, Bool -> State
	hover_menu = |s, over| if over { ..s, pending: Idle } else leave(s)

	## The time of `pending` is over.
	elapse : State -> State
	elapse = |s|
		match s.pending {
			Idle => s
			Opening(button) => { ..open(s, button), by_hover: Bool.True }
			Leaving => Menus.closed
		}

	## The selector of the button that opened the menu: Escape gives the focus back to it.
	opener : State -> Str
	opener = |s|
		match s.button {
			DocsName => "#docs-button"
			TutorialName => "#tutorial-button"
			PlatformName => "#platform-button"
		}
}

## The menu of a button.
menu_of : [DocsName, TutorialName, PlatformName] -> [Closed, Docs, Tutorial]
menu_of = |button|
	match button {
		DocsName => Docs
		TutorialName => Tutorial
		PlatformName => Docs
	}

shows : Menus.State, [DocsName, TutorialName, PlatformName] -> Bool
shows = |s, button| s.shown == menu_of(button)

open : Menus.State, [DocsName, TutorialName, PlatformName] -> Menus.State
open = |s, button| { shown: menu_of(button), button, pending: Idle, by_hover: Bool.False, still: s.shown != Closed, enter: Bool.False }

leave : Menus.State -> Menus.State
leave = |s| { ..s, pending: if (s.shown == Closed) Idle else Leaving }

hovered : Menus.State
hovered = Menus.elapse(Menus.hover_button(Menus.closed, DocsName, Bool.True))

expect hovered.shown == Docs
expect Menus.click(hovered, DocsName, Mouse).shown == Docs
expect Menus.click(Menus.click(hovered, DocsName, Mouse), DocsName, Mouse).shown == Closed
expect Menus.click(hovered, DocsName, Keyboard).shown == Closed
expect Menus.elapse(Menus.hover_button(Menus.hover_button(Menus.closed, DocsName, Bool.True), DocsName, Bool.False)).shown == Closed
expect Menus.elapse(Menus.hover_button(hovered, DocsName, Bool.False)).shown == Closed

## From the button of the open menu onto the other one.
crossing : Menus.State
crossing = Menus.hover_button(Menus.hover_button(hovered, DocsName, Bool.False), TutorialName, Bool.True)

expect crossing.shown == Docs
expect Menus.elapse(crossing).shown == Tutorial
expect Menus.elapse(crossing).still
expect Menus.elapse(Menus.hover_menu(Menus.hover_button(crossing, TutorialName, Bool.False), Bool.True)).shown == Docs
expect Menus.click(crossing, TutorialName, Mouse).shown == Tutorial

## The platform name opens the Docs menu. Only its click takes the focus along.
named : Menus.State
named = Menus.elapse(Menus.hover_button(Menus.closed, PlatformName, Bool.True))

expect named.shown == Docs and !named.enter and !named.still
expect Menus.opener(named) == "#platform-button"
expect Menus.click(named, PlatformName, Mouse).shown == Docs
expect Menus.click(named, DocsName, Keyboard).shown == Closed
expect Menus.click(Menus.closed, PlatformName, Touch).enter
expect Menus.click(Menus.closed, PlatformName, Touch).still
expect !Menus.click(Menus.closed, DocsName, Keyboard).enter
expect Menus.elapse(Menus.hover_button(Menus.elapse(crossing), PlatformName, Bool.True)).shown == Docs
